import AppKit
import ServiceManagement
import SwiftUI

struct LoginItemSettings: View {
    @StateObject private var model = LoginItemModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Запускать при входе", isOn: Binding(
                get: { model.requested },
                set: { model.setEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)

            if model.status == .requiresApproval {
                Text("Для автозапуска разреши DeployBar в настройках macOS.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Открыть «Объекты входа»") {
                    SMAppService.openSystemSettingsLoginItems()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            if let problem = model.problem {
                Text(problem).font(.caption).foregroundStyle(.orange)
            }
        }
        .onAppear { model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
    }
}

@MainActor
final class LoginItemModel: ObservableObject {
    @Published private(set) var status: SMAppService.Status = .notRegistered
    @Published private(set) var problem: String?
    private let service = SMAppService.mainApp

    var requested: Bool { status == .enabled || status == .requiresApproval }

    func refresh() { status = service.status }

    func setEnabled(_ enabled: Bool) {
        problem = nil
        refresh()
        guard enabled != requested else { return }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            refresh()
        } catch {
            refresh()
            if enabled && status == .requiresApproval { return }
            problem = enabled
                ? "Не удалось включить: \(error.localizedDescription)"
                : "Не удалось выключить: \(error.localizedDescription)"
        }
    }
}
