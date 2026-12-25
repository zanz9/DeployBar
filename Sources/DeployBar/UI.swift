import SwiftUI
import AppKit
import Combine

/// Native status item keeps the left-click popover and exposes a real
/// contextual menu for secondary click / Control-click.
@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store: DeployStore
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var subscriptions = Set<AnyCancellable>()

    init(store: DeployStore) {
        self.store = store
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(statusClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

        let hosting = NSHostingController(rootView: Popover(store: store))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        store.$current.combineLatest(store.$problem).sink { [weak self] current, problem in
            self?.updateStatus(count: current.count, problem: problem)
        }.store(in: &subscriptions)
        store.start()
    }

    private func updateStatus(count: Int, problem: String?) {
        guard let button = statusItem?.button else { return }
        let name = count > 0 ? "circle.dotted" : problem == nil ? "shippingbox" : "exclamationmark.circle"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image?.isTemplate = true
        button.image = image
        button.title = count > 0 ? String(count) : ""
        button.setAccessibilityLabel(count > 0 ? "DeployBar: \(count) активных" : "DeployBar")
        button.toolTip = "DeployBar"
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            let menu = NSMenu()
            let open = NSMenuItem(title: "Открыть DeployBar", action: #selector(openPopover), keyEquivalent: "")
            open.target = self
            menu.addItem(open)
            menu.addItem(.separator())
            let quit = NSMenuItem(title: "Выйти", action: #selector(quitApp), keyEquivalent: "q")
            quit.target = self
            menu.addItem(quit)
            if let event {
                NSMenu.popUpContextMenu(menu, with: event, for: sender)
            } else {
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.minY), in: sender)
            }
            return
        }
        if popover.isShown { popover.performClose(nil) }
        else { openPopover() }
    }

    @objc private func openPopover() {
        guard let button = statusItem?.button, !popover.isShown else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stop()
        subscriptions.removeAll()
        popover.close()
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }
}

private final class PopoverState: ObservableObject {
    @Published var settings = false
}

struct Popover: View {
    @ObservedObject var store: DeployStore
    @Environment(\.openURL) private var openURL
    @StateObject private var local = PopoverState()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "shippingbox").foregroundStyle(.purple)
                Text("DeployBar").font(.headline)
                if store.isDemo { Text("ДЕМО").font(.caption2.bold()).foregroundStyle(.purple) }
                Spacer()
                Button { Task { await store.refreshAll() } } label: {
                    Image(systemName: "arrow.clockwise")
                }.help("Обновить").disabled(store.isDemo || store.polling)
                Button { local.settings.toggle() } label: {
                    Image(systemName: local.settings ? "checkmark" : "gearshape")
                }.help("Настройки")
            }
            .buttonStyle(.borderless)
            if local.settings || (store.origin == nil && !store.isDemo) {
                ConnectionForm(store: store) { local.settings = false }
                Divider()
                LoginItemSettings()
            } else {
                overview
            }
            Divider()
            HStack {
                if let origin = store.origin, !store.isDemo {
                    Button("Открыть Coolify ↗") { openURL(origin) }.buttonStyle(.link)
                }
                Spacer()
                Button("Выйти") { NSApplication.shared.terminate(nil) }.buttonStyle(.borderless)
            }.font(.caption)
        }
        .padding(14)
        .frame(width: 365)
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let problem = store.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text("Текущие").font(.subheadline.bold())
                if store.current.isEmpty {
                    Text(store.polling ? "Проверяем Coolify…" : store.problem == nil ? "Нет активных деплоев" : "Текущий статус неизвестен")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(store.current) { row($0, running: true) }
                Divider().padding(.vertical, 3)
                HStack {
                    Text("Последние").font(.subheadline.bold())
                    if store.loadingHistory { ProgressView().controlSize(.small) }
                }
                if let error = store.historyProblem { Text(error).font(.caption).foregroundStyle(.orange) }
                if store.history.isEmpty && !store.loadingHistory && store.historyProblem == nil {
                    Text("Завершённых деплоев пока нет").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(store.history) { row($0, running: false) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 430)
    }

    @ViewBuilder
    private func row(_ deploy: Deployment, running: Bool) -> some View {
        if let url = store.dashboardURL(for: deploy) {
            Button { openURL(url) } label: {
                deploymentCard(deploy, running: running, linked: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Открыть деплой в Coolify")
        } else {
            deploymentCard(deploy, running: running, linked: false)
        }
    }

    private func deploymentCard(_ deploy: Deployment, running: Bool, linked: Bool) -> some View {
        let active = running && deploy.statusLabel != "В очереди"
        return HStack(alignment: .top, spacing: 9) {
            Group {
                if active { ProgressView().controlSize(.small) }
                else { Image(systemName: symbol(for: deploy)).foregroundStyle(color(for: deploy)) }
            }.frame(width: 17, height: 17)
            VStack(alignment: .leading, spacing: 3) {
                Text(deploy.applicationName ?? "Приложение").font(.callout.weight(.semibold)).lineLimit(1)
                let context = store.deploymentContext(deploy)
                if let context, !context.isEmpty { Text(context).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if !running, let commit = deploy.commitMessage, !commit.isEmpty {
                    Text(commit).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 5)
            VStack(alignment: .trailing, spacing: 3) {
                Text(deploy.statusLabel).font(.caption)
                if let date = deploy.date {
                    Text(date, format: .dateTime.day().month(.abbreviated).hour().minute())
                        .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .padding(9)
        .background(.quaternary.opacity(0.40), in: RoundedRectangle(cornerRadius: 9))
    }

    private func symbol(for deployment: Deployment) -> String {
        switch deployment.statusLabel {
        case "Успешно": "checkmark.circle.fill"
        case "Ошибка": "xmark.circle.fill"
        case "Отменён": "minus.circle"
        default: deployment.active ? "clock" : "circle"
        }
    }
    private func color(for deployment: Deployment) -> Color {
        switch deployment.statusLabel {
        case "Успешно": .green
        case "Ошибка": .red
        default: .secondary
        }
    }
}

private final class FormState: ObservableObject {
    @Published var address = "" {
        didSet {
            // Never carry an existing secret to a different server.
            if (try? CoolifyClient.validatedOrigin(oldValue)) != (try? CoolifyClient.validatedOrigin(address)) {
                token = ""
            }
        }
    }
    @Published var token = ""
    @Published var error: String?
    @Published var busy = false
}

private struct ConnectionForm: View {
    @ObservedObject var store: DeployStore
    let done: () -> Void
    @StateObject private var form = FormState()

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Подключить Coolify").font(.subheadline.bold())
            TextField("HTTPS-адрес панели", text: $form.address).textFieldStyle(.roundedBorder)
            SecureField("API-токен с правом read", text: $form.token).textFieldStyle(.roundedBorder)
            if let problem = form.error ?? store.problem {
                Text(problem).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button("Посмотреть демо") { store.enableDemo(); done() }.disabled(form.busy)
                Spacer()
                if form.busy { ProgressView().controlSize(.small) }
                Button("Подключить") {
                    form.busy = true
                    form.error = nil
                    Task {
                        defer { form.busy = false }
                        do {
                            try await store.connect(address: form.address, token: form.token)
                            form.token = ""
                            done()
                        } catch { form.error = error.localizedDescription }
                    }
                }.buttonStyle(.borderedProminent).disabled(form.busy || form.address.isEmpty)
            }
            Text("Токен хранится в Keychain. Приложение не запускает и не отменяет деплои.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            form.address = store.origin?.absoluteString ?? ""
            form.token = store.savedToken(for: form.address) ?? ""
        }
        .onChange(of: form.address) { _, address in
            if form.token.isEmpty {
                form.token = store.savedToken(for: address) ?? ""
            }
        }
    }
}
