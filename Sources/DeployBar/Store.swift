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
    private var lastHistoryFetch: Date?
    private var contextExpires: Date?
    private struct EnvironmentContext {
        let projectUUID: String
        let environmentUUID: String?
        let labels: [String]
    }
    @Published private var environmentsByID: [String: EnvironmentContext] = [:]
    @Published private var appsByID: [String: CoolifyApplication] = [:]
    private var poller: Task<Void, Never>?
    private var client: CoolifyClient?
    private let defaults = UserDefaults.standard

    init() {
        guard let address = defaults.string(forKey: "panelOrigin"),
              let saved = try? CoolifyClient.validatedOrigin(address) else { return }
        origin = saved
        do {
            guard let token = try Keychain.read(saved) else { throw CoolifyError.noToken }
            client = CoolifyClient(origin: saved, token: token)
        } catch { problem = error.localizedDescription }
    }

    func start() {
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshCurrent()
                try? await Task.sleep(for: .seconds(20))
            }
        }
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
        await refreshHistory()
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
        lastHistoryFetch = nil
        contextExpires = nil
        environmentsByID = [:]
        appsByID = [:]
        isDemo = false
    }

    func dashboardURL(for deployment: Deployment) -> URL? {
        guard !isDemo, let origin else { return nil }
        let app = deployment.applicationID.flatMap { appsByID[$0] }
        let environment = app?.environmentID.flatMap { environmentsByID[$0] }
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
            if Set(rows.map(\.id)) != Set(current.map(\.id)) { lastHistoryFetch = nil }
            current = Self.unique(rows)
            problem = nil
            lastUpdated = Date()
        } catch {
            guard token == generation, !(error is CancellationError) else { return }
            problem = error.localizedDescription
        }
    }

    func refreshHistory(force: Bool = false) async {
        guard !isDemo, let client, !loadingHistory else { return }
        if !force, let lastHistoryFetch, Date().timeIntervalSince(lastHistoryFetch) < 45 { return }
        let token = generation
        loadingHistory = true
        defer { if token == generation { loadingHistory = false } }
        do {
            let apps = try await client.applications()
            guard token == generation else { return }
            appsByID = Dictionary(apps.compactMap { app in app.id.map { ($0, app) } },
                                  uniquingKeysWith: { first, _ in first })
            if contextExpires.map({ $0 <= Date() }) ?? true {
                let index = await Self.environmentIndex(client)
                guard token == generation, !Task.isCancelled else { return }
                environmentsByID = index
                contextExpires = Date().addingTimeInterval(300)
            }
            var context: [String: [String]] = [:]
            for app in apps {
                guard let id = app.id else { continue }
                let labels = environmentsByID[app.environmentID ?? ""]?.labels ?? [app.projectName, app.environmentName].compactMap { $0 }
                if !labels.isEmpty { context[id] = labels }
            }
            metadata = context
            var accumulated: [Deployment] = []
            var failures = 0
            for start in stride(from: 0, to: apps.count, by: 4) {
                let batch = Array(apps[start..<min(start + 4, apps.count)])
                let output = await withTaskGroup(of: [Deployment]?.self) { group in
                    for app in batch { group.addTask { try? await client.history(of: app) } }
                    var parts: [[Deployment]?] = []
                    for await result in group { parts.append(result) }
                    return parts
                }
                guard token == generation, !Task.isCancelled else { return }
                for result in output {
                    if let result { accumulated.append(contentsOf: result) } else { failures += 1 }
                }
            }
            if failures == 0 || !accumulated.isEmpty {
                history = Array(Self.unique(accumulated.filter { !$0.active }).prefix(25))
            }
            historyProblem = failures == 0 ? nil : "Не удалось получить историю для \(failures) из \(apps.count) приложений."
            lastHistoryFetch = Date()
        } catch {
            guard token == generation, !(error is CancellationError) else { return }
            historyProblem = error.localizedDescription
        }
    }

    private static func environmentIndex(_ client: CoolifyClient) async -> [String: EnvironmentContext] {
        guard let projects = try? await client.projects() else { return [:] }
        var namespace: [String: EnvironmentContext] = [:]
        for start in stride(from: 0, to: projects.count, by: 4) {
            if Task.isCancelled { break }
            let batch = Array(projects[start..<min(start + 4, projects.count)])
            let values = await withTaskGroup(of: (CoolifyProject, [CoolifyProject.EnvironmentEntry]).self) { group in
                for project in batch {
                    group.addTask {
                        if let embedded = project.environments { return (project, embedded) }
                        return (project, (try? await client.environments(in: project)) ?? [])
                    }
                }
                var values: [(CoolifyProject, [CoolifyProject.EnvironmentEntry])] = []
                for await value in group { values.append(value) }
                return values
            }
            for (project, entries) in values {
                for entry in entries {
                    if let id = entry.id {
                        namespace[id] = EnvironmentContext(projectUUID: project.uuid, environmentUUID: entry.uuid,
                                                           labels: [project.name, entry.name].compactMap { $0 })
                    }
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
