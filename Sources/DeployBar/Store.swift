import Foundation
import SwiftUI

@MainActor
final class DeployStore: ObservableObject {
    @Published private(set) var current: [Deployment] = []
    @Published private(set) var history: [Deployment] = []
    @Published private(set) var metadata: [String: [String]] = [:]
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var problem: String?
    @Published private(set) var historyProblem: String?
    @Published private(set) var origin: URL?
    @Published private(set) var isDemo = false
    @Published private(set) var polling = false
    @Published private(set) var loadingHistory = false
    private var generation = 0
    private var historyByApp: [String: [Deployment]] = [:]
    private var contextExpires: Date?
    private struct EnvironmentContext {
        let projectUUID: String
        let environmentUUID: String?
        let labels: [String]
    }
    @Published private var environmentsByID: [String: EnvironmentContext] = [:]
    @Published private var appsByID: [String: CoolifyApplication] = [:]
    @Published private var appsByUUID: [String: CoolifyApplication] = [:]
    private var historyAppByDeploymentID: [String: String] = [:]
    private var poller: Task<Void, Never>?
    private var historyPoller: Task<Void, Never>?
    private var client: (any CoolifyServing)?
    private let refreshInterval: Duration
    private let defaults = UserDefaults.standard

    init(client injected: (any CoolifyServing)? = nil, refreshInterval: Duration = .seconds(20)) {
        self.refreshInterval = refreshInterval
        if let injected {
            client = injected
            return
        }
        guard let address = defaults.string(forKey: "panelOrigin"),
              let saved = try? CoolifyClient.validatedOrigin(address) else { return }
        origin = saved
        do {
            guard let token = try Keychain.read(saved) else { throw CoolifyError.noToken }
            client = CoolifyClient(origin: saved, token: token)
        } catch { problem = error.localizedDescription }
    }

    func start() {
        guard poller == nil, historyPoller == nil else { return }
        let interval = refreshInterval
        poller = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshCurrent()
                try? await Task.sleep(for: interval)
            }
        }
        // Independent loop: slow history must never delay the current-deployment counter.
        // The loop belongs to the store, not the popover's cancellable view task.
        historyPoller = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshHistory()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        poller?.cancel()
        historyPoller?.cancel()
        poller = nil
        historyPoller = nil
    }

    func refreshAll() async {
        async let active: Void = refreshCurrent()
        async let recent: Void = refreshHistory()
        _ = await (active, recent)
    }

    // The secure field is populated only for the exact saved HTTPS origin.
    func savedToken(for address: String) -> String? {
        guard let server = try? CoolifyClient.validatedOrigin(address),
              server == origin else { return nil }
        return try? Keychain.read(server)
    }

    func connect(address: String, token: String) async throws {
        let server = try CoolifyClient.validatedOrigin(address)
        let supplied = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = supplied.isEmpty ? try Keychain.read(server) ?? "" : supplied
        guard !secret.isEmpty, !secret.contains(where: { $0.isNewline }) else { throw CoolifyError.noToken }
        let candidate = CoolifyClient(origin: server, token: secret)
        let seed = try await candidate.current()
        if !supplied.isEmpty { try Keychain.save(secret, for: server) }
        reset()
        defaults.set(server.absoluteString, forKey: "panelOrigin")
        origin = server
        client = candidate
        current = Self.unique(seed)
        lastUpdated = Date()
        Task { await refreshHistory() }
    }

    func enableDemo() {
        reset()
        isDemo = true
        current = Fixtures.current
        history = Fixtures.history
        metadata = ["1": ["Demo project", "development"], "2": ["Example project", "production"]]
        lastUpdated = Date()
    }

    private func reset() {
        generation += 1
        current = []
        history = []
        metadata = [:]
        lastUpdated = nil
        problem = nil
        historyProblem = nil
        polling = false
        loadingHistory = false
        historyByApp = [:]
        contextExpires = nil
        environmentsByID = [:]
        appsByID = [:]
        appsByUUID = [:]
        historyAppByDeploymentID = [:]
        isDemo = false
    }

    func dashboardURL(for deployment: Deployment) -> URL? {
        guard !isDemo, let origin else { return nil }
        let app = application(for: deployment)
        let environment = (app?.environmentID ?? deployment.environmentID).flatMap { environmentsByID[$0] }
        return deployment.dashboardURL(origin: origin, applicationUUID: app?.uuid,
                                       environmentUUID: environment?.environmentUUID,
                                       projectUUID: environment?.projectUUID)
    }

    func refreshCurrent() async {
        guard !isDemo, let client, !polling else { return }
        let token = generation
        polling = true
        defer { if token == generation { polling = false } }
        do {
            let rows = try await client.current()
            guard token == generation else { return }
            current = Self.unique(rows)
            publishHistory()
            problem = nil
            lastUpdated = Date()
        } catch {
            guard token == generation, !(error is CancellationError) else { return }
            problem = error.localizedDescription
        }
    }

    func refreshHistory() async {
        guard !isDemo, let client, !loadingHistory else { return }
        let token = generation
        loadingHistory = true
        defer { if token == generation { loadingHistory = false } }
        do {
            let apps = try await client.applications()
            guard token == generation, !Task.isCancelled else { return }
            appsByID = Dictionary(apps.compactMap { app in app.id.map { ($0, app) } },
                                  uniquingKeysWith: { first, _ in first })
            appsByUUID = Dictionary(apps.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
            // Project lookup runs concurrently, and existing labels are retained while refreshing.
            updateMetadata(apps)
            async let context: Void = refreshContext(client, apps: apps, generation: token)

            let appIDs = Set(apps.map(\.uuid))
            historyByApp = historyByApp.filter { appIDs.contains($0.key) }
            publishHistory()
            // Prioritize apps with currently running deployments, then most recently active apps.
            let activeIDs = Set(current.compactMap(\.applicationID))
            let ordered = apps.sorted {
                let left = $0.id.map { activeIDs.contains($0) } ?? false
                let right = $1.id.map { activeIDs.contains($0) } ?? false
                if left != right { return left }
                let l = historyByApp[$0.uuid]?.first?.date ?? .distantPast
                let r = historyByApp[$1.uuid]?.first?.date ?? .distantPast
                return l == r ? $0.uuid < $1.uuid : l > r
            }
            var failures = 0
            for start in stride(from: 0, to: ordered.count, by: 4) {
                let batch = ordered[start..<min(start + 4, ordered.count)]
                await withTaskGroup(of: (String, [Deployment]?).self) { group in
                    for app in batch {
                        group.addTask { (app.uuid, try? await client.history(of: app)) }
                    }
                    for await (id, result) in group {
                        guard token == generation, !Task.isCancelled else {
                            group.cancelAll()
                            return
                        }
                        if let result {
                            historyByApp[id] = Self.unique(result.filter { !$0.active })
                            publishHistory()
                        } else {
                            failures += 1 // Keep the last successful response for this app.
                        }
                    }
                }
                guard token == generation, !Task.isCancelled else { return }
            }
            await context
            guard token == generation, !Task.isCancelled else { return }
            historyProblem = failures == 0 ? nil : "Не удалось получить историю для \(failures) из \(apps.count) приложений."
        } catch {
            guard token == generation, !(error is CancellationError) else { return }
            historyProblem = error.localizedDescription
        }
    }

    private func refreshContext(_ client: any CoolifyServing, apps: [CoolifyApplication], generation token: Int) async {
        guard contextExpires.map({ $0 <= Date() }) ?? true else { return }
        guard let index = await Self.environmentIndex(client), token == generation, !Task.isCancelled else { return }
        environmentsByID.merge(index) { _, new in new }
        contextExpires = Date().addingTimeInterval(300)
        updateMetadata(apps)
    }

    private func publishHistory() {
        let active = Set(current.map(\.id))
        // Each history endpoint identifies its app even on servers omitting application_id.
        historyAppByDeploymentID = Dictionary(historyByApp.flatMap { appUUID, deployments in
            deployments.map { ($0.id, appUUID) }
        }, uniquingKeysWith: { first, _ in first })
        history = Array(Self.unique(historyByApp.values.flatMap { $0 }.filter { !active.contains($0.id) }).prefix(25))
    }

    private func updateMetadata(_ apps: [CoolifyApplication]) {
        var context: [String: [String]] = [:]
        for app in apps {
            guard let id = app.id else { continue }
            let labels = environmentsByID[app.environmentID ?? ""]?.labels
                ?? [app.projectName, app.environmentName].compactMap { $0 }
            if !labels.isEmpty { context[id] = labels }
        }
        metadata = context
    }

    private func application(for deployment: Deployment) -> CoolifyApplication? {
        if let id = deployment.applicationID, let app = appsByID[id] ?? appsByUUID[id] { return app }
        if let uuid = deployment.applicationUUID ?? historyAppByDeploymentID[deployment.id], let app = appsByUUID[uuid] { return app }
        // A deployment URL validated against this server can also identify its app.
        if let origin, let url = deployment.dashboardURL(origin: origin),
           let index = url.pathComponents.lastIndex(of: "application"), url.pathComponents.indices.contains(index + 1) {
            return appsByUUID[url.pathComponents[index + 1]]
        }
        // Never override an explicit but unmatched ID, or guess between duplicate names (dev/prod).
        guard deployment.applicationID == nil, deployment.applicationUUID == nil else { return nil }
        let matches = appsByUUID.values.filter { $0.name != nil && $0.name == deployment.applicationName }
        return matches.count == 1 ? matches.first : nil
    }

    func deploymentContext(_ deployment: Deployment) -> String? {
        let app = application(for: deployment)
        let environment = (app?.environmentID ?? deployment.environmentID).flatMap { environmentsByID[$0] }
        let labels = environment?.labels
            ?? metadata[deployment.applicationID ?? ""]
            ?? [app?.projectName ?? deployment.projectName, app?.environmentName ?? deployment.environmentName].compactMap { $0 }
        let value = labels.joined(separator: " / ")
        return value.isEmpty ? nil : value
    }

    private static func environmentIndex(_ client: any CoolifyServing) async -> [String: EnvironmentContext]? {
        guard let projects = try? await client.projects() else { return nil }
        var namespace: [String: EnvironmentContext] = [:]
        for start in stride(from: 0, to: projects.count, by: 4) {
            if Task.isCancelled { break }
            let batch = Array(projects[start..<min(start + 4, projects.count)])
            let values = await withTaskGroup(of: (CoolifyProject, [CoolifyProject.EnvironmentEntry]).self) { group in
                for project in batch {
                    group.addTask {
                        if let embedded = project.environments { return (project, embedded) }
                        if let entries = try? await client.environments(in: project), !entries.isEmpty {
                            return (project, entries)
                        }
                        // Older self-hosted releases can expose environments on the project detail instead.
                        return (project, (try? await client.projectDetails(project))?.environments ?? [])
                    }
                }
                var values: [(CoolifyProject, [CoolifyProject.EnvironmentEntry])] = []
                for await value in group { values.append(value) }
                return values
            }
            for (project, entries) in values {
                for entry in entries {
                    let context = EnvironmentContext(projectUUID: project.uuid, environmentUUID: entry.uuid,
                                                     labels: [project.name, entry.name].compactMap { $0 })
                    if let id = entry.id { namespace[id] = context }
                    if let uuid = entry.uuid { namespace[uuid] = context }
                }
            }
        }
        return namespace
    }

    nonisolated static func unique(_ rows: [Deployment]) -> [Deployment] {
        var seen = Set<String>()
        let dated = rows.map { ($0, $0.date ?? .distantPast) }
        return dated.sorted { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 > $1.1 }
            .compactMap { seen.insert($0.0.id).inserted ? $0.0 : nil }
    }
}

enum Fixtures {
    static let currentJSON = """
    [{"deployment_uuid":"demo-active","application_id":1,"application_name":"mini-app","server_name":"Demo server","status":"in_progress","created_at":"2026-12-21T08:00:00.000Z"}]
    """
    static let historyJSON = """
    {"count":2,"deployments":[
      {"deployment_uuid":"demo-ok","application_id":"1","application_name":"backend","server_name":"Demo server","status":"finished","created_at":"2026-12-21T07:08:01Z","commit_message":"Update API configuration"},
      {"deployment_uuid":"demo-fail","application_id":2,"application_name":"web","server_name":"Demo server","status":"failed","created_at":"2026-12-20 18:22:15","commit_message":"Build terminal setup"}
    ]}
    """
    static var current: [Deployment] { (try? JSONDecoder().decode([Deployment].self, from: Data(currentJSON.utf8))) ?? [] }
    static var history: [Deployment] { (try? JSONDecoder().decode(CoolifyClient.HistoryEnvelope.self, from: Data(historyJSON.utf8)).deployments) ?? [] }
}
