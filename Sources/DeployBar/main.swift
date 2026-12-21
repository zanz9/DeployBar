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
        print("PASS: API fixtures, history, ID deduplication, status labels and HTTPS validation")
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
