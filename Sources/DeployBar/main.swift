import AppKit
import Foundation
import ServiceManagement
import Darwin

// No network or saved credentials: this exercises the actual store/poller entry point.
private actor PollingFixtureClient: CoolifyServing {
    private var currentCalls = 0
    private var firstAppCalls = 0
    private var secondAppCalls = 0

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    func current() async throws -> [Deployment] {
        currentCalls += 1
        return currentCalls == 1 ? Fixtures.current : []
    }
    func applications() async throws -> [CoolifyApplication] {
        try decode([CoolifyApplication].self, #"[{"id":1,"uuid":"app1","environment_id":7},{"id":2,"uuid":"app2","environment_id":8}]"#)
    }
    func projects() async throws -> [CoolifyProject] {
        try decode([CoolifyProject].self, #"[{"uuid":"p1","name":"SWARM","environments":[{"id":7,"uuid":"dev","name":"development"},{"id":8,"uuid":"prod","name":"production"}]}]"#)
    }
    func environments(in project: CoolifyProject) async throws -> [CoolifyProject.EnvironmentEntry] { [] }
    func history(of app: CoolifyApplication) async throws -> [Deployment] {
        if app.uuid == "app1" {
            firstAppCalls += 1
            let call = firstAppCalls
            try await Task.sleep(for: .milliseconds(140))
            if call == 1 {
                return try decode([Deployment].self, #"[{"deployment_uuid":"old-a","application_id":1,"status":"finished","created_at":"2026-12-21T08:00:00Z"}]"#)
            }
            return try decode([Deployment].self, #"[{"deployment_uuid":"demo-active","application_id":1,"status":"finished","created_at":"2026-12-21T09:00:00Z"}]"#)
        }
        secondAppCalls += 1
        if secondAppCalls > 1 { throw CoolifyError.http(429) }
        return try decode([Deployment].self, #"[{"deployment_uuid":"old-b","status":"finished","created_at":"2026-12-21T07:00:00Z"}]"#)
    }
    func counts() -> (Int, Int, Int) { (currentCalls, firstAppCalls, secondAppCalls) }
}

@MainActor
private func testBackgroundPolling() async throws {
    let fake = PollingFixtureClient()
    let store = DeployStore(client: fake, refreshInterval: .milliseconds(30))
    store.start()
    defer { store.stop() }
    // While the slow app is still loading, the other app and project labels should be visible.
    let deadline = Date().addingTimeInterval(2)
    while Date() < deadline {
        if store.loadingHistory, store.history.contains(where: { $0.id == "old-b" }),
           store.metadata["1"] == ["SWARM", "development"] { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    precondition(store.history.contains { $0.id == "old-b" }, "History must appear progressively")
    precondition(store.metadata["1"] == ["SWARM", "development"] && store.metadata["2"] == ["SWARM", "production"])
    if let row = store.history.first(where: { $0.id == "old-b" }) {
        precondition(store.deploymentContext(row) == "SWARM / production")
    } else { preconditionFailure("Missing history fixture") }
    // No menu was opened. A current refresh must continue during the slower history sweep.
    while Date() < deadline {
        let counts = await fake.counts()
        if counts.0 >= 3 && counts.1 >= 2 && store.history.contains(where: { $0.id == "demo-active" }) && store.historyProblem != nil { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let counts = await fake.counts()
    precondition(counts.0 >= 3 && counts.1 >= 2 && counts.2 >= 2)
    precondition(store.history.map(\.id).contains("old-b"), "Failed app history must stay cached")
    precondition(store.history.map(\.id).contains("demo-active"), "Finished deploy must appear in history")
    precondition(store.current.isEmpty)
    precondition(store.historyProblem != nil)
    print("PASS: independent background history/current polling, progressive history, cached failures and project/environment")
}

if CommandLine.arguments.contains("--self-test") {
    do {
        let current = Fixtures.current
        let history = Fixtures.history
        precondition(current.count == 1 && current[0].active && current[0].applicationID == "1")
        precondition(history.count == 2 && history.allSatisfy { !$0.active && $0.date != nil })
        precondition(history[0].statusLabel == "Успешно" && history[1].statusLabel == "Ошибка")
        precondition(DeployStore.unique(current + history + current).map(\.id) == ["demo-active", "demo-ok", "demo-fail"])
        let origin = try CoolifyClient.validatedOrigin(" https://example.com/api/v1/ ")
        precondition(origin.absoluteString == "https://example.com")
        for input in ["http://example.com", "https://user@example.com", "https://example.com/?x=1", "https://example.com/#x", "example.com"] {
            precondition((try? CoolifyClient.validatedOrigin(input)) == nil)
        }
        let statuses = try JSONDecoder().decode([Deployment].self, from: Data("""
        [{"id":12,"status":"queued"},{"id":13,"status":"in progress"},{"id":14,"status":"cancelled-by-user"}]
        """.utf8))
        precondition(statuses.map(\.active) == [true, true, false])
        precondition(statuses[2].statusLabel == "Отменён")
        let route = "/project/project1/environment/env1/application/app1/deployment/deploy1"
        func deployment(path: String? = nil, uuid: String? = "deploy1") throws -> Deployment {
            var json: [String: Any] = ["id": 21, "status": "finished"]
            if let path { json["deployment_url"] = path }
            if let uuid { json["deployment_uuid"] = uuid }
            return try JSONDecoder().decode(Deployment.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let activeLink = try deployment(path: route)
        precondition(activeLink.dashboardURL(origin: origin)?.absoluteString == "https://example.com" + route)
        let absoluteLink = try deployment(path: "https://example.com:443" + route)
        precondition(absoluteLink.dashboardURL(origin: origin)?.absoluteString == "https://example.com" + route)
        let prefixed = try CoolifyClient.validatedOrigin("https://example.com:8443/coolify")
        let prefixedLink = try deployment(path: "/coolify" + route)
        precondition(prefixedLink.dashboardURL(origin: prefixed)?.absoluteString == "https://example.com:8443/coolify" + route)
        let historyLink = try deployment()
        precondition(historyLink.dashboardURL(origin: origin, applicationUUID: "app1", environmentUUID: "env1",
                                             projectUUID: "project1")?.absoluteString == "https://example.com" + route)
        precondition(historyLink.dashboardURL(origin: origin, applicationUUID: "app1", projectUUID: "project1") == nil)
        precondition(activeLink.dashboardURL(origin: origin, applicationUUID: "wrong") == nil)
        let numericOnly = try deployment(path: route, uuid: nil)
        precondition(numericOnly.dashboardURL(origin: origin) == nil)
        for invalid in ["https://elsewhere.example" + route, "//elsewhere.example" + route,
                        "http://example.com" + route, "https://example.com:444" + route,
                        route + "?token=fake", route + "#logs", route + "/../other",
                        route.replacingOccurrences(of: "project1", with: "%2E%2E"),
                        route.replacingOccurrences(of: "deploy1", with: "other"), "/login"] {
            let untrusted = try deployment(path: invalid)
            precondition(untrusted.dashboardURL(origin: origin) == nil, invalid)
            precondition(untrusted.dashboardURL(origin: origin, applicationUUID: "app1", environmentUUID: "env1",
                                               projectUUID: "project1")?.absoluteString == "https://example.com" + route)
        }
        let env = try JSONDecoder().decode(CoolifyProject.EnvironmentEntry.self,
                                          from: Data(#"{"id":42,"uuid":"env1","name":"Production"}"#.utf8))
        precondition(env.id == "42" && env.uuid == "env1")
        let lockDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: lockDirectory) }
        do {
            let held = try SingleInstanceLock.acquire(in: lockDirectory)
            precondition(held != nil)
            withExtendedLifetime(held) {
                precondition((try? SingleInstanceLock.acquire(in: lockDirectory)) == nil, "A second instance must not acquire the lock")
            }
        }
        let reacquired = try SingleInstanceLock.acquire(in: lockDirectory)
        precondition(reacquired != nil, "The lock must release on exit")
        print("PASS: single-instance lock")
        try await testBackgroundPolling()
        print("PASS: API fixtures, history, statuses, HTTPS validation and deployment dashboard links")
        exit(0)
    } catch {
        fputs("\(error)\n", stderr)
        exit(1)
    }
}
if CommandLine.arguments.contains("--login-status") {
    switch SMAppService.mainApp.status {
    case .enabled: print("enabled")
    case .notRegistered: print("not registered")
    case .requiresApproval: print("requires approval")
    case .notFound: print("not found")
    @unknown default: print("unknown")
    }
    exit(0)
}
// A filesystem lock also covers direct executable launches or two copied
// bundles racing to launch. It is held until process exit.
guard let instance = try? SingleInstanceLock.acquire() else {
    exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let store = DeployStore()
if CommandLine.arguments.contains("--demo") { store.enableDemo() }
let controller = MenuBarController(store: store)
app.delegate = controller
withExtendedLifetime(instance) {
    withExtendedLifetime(controller) { app.run() }
}
