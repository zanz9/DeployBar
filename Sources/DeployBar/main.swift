import AppKit
import Foundation
import ServiceManagement
import Darwin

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
DeployBarApp.main()
