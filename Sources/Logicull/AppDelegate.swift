import AppKit
import LogicullCore
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let devices = DeviceManager()
    private let store = MappingStore()
    private let statusModel = StatusModel()
    private var gesture = GestureRecognizer()
    private let cursor = CursorTracker()

    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "Looking for MX Master…", action: nil, keyEquivalent: "")
    private let accessibilityItem = NSMenuItem(title: "⚠ Accessibility not granted…", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")
    private var settingsWindow: NSWindow?
    private var pairingWindow: NSWindow?
    private let pairing = PairingModel()
    private let pairItem = NSMenuItem(title: "Pair Mouse with USB Receiver…", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ note: Notification) {
        setUpMenu()
        gesture.threshold = store.mapping.gestureThreshold

        store.onChange = { [weak self] mapping in
            self?.gesture.threshold = mapping.gestureThreshold
            self?.devices.apply(mapping)
        }
        devices.onButton = { [weak self] button, pressed, reportsMovement in
            self?.button(button, pressed, reportsMovement)
        }
        cursor.onMove = { [weak self] dx, dy in self?.moved(dx, dy) }
        devices.onRawXY = { [weak self] dx, dy in self?.moved(dx, dy) }
        devices.onStatusChange = { [weak self] in self?.refreshStatus() }
        devices.onPairing = { [weak self] event in self?.pairing.handle(event) }
        pairing.start = { [weak self] in
            guard let self else { return }
            self.pairing.state = self.devices.startPairing() ? .waiting : .failed("No USB receiver found.")
        }
        pairing.cancel = { [weak self] in
            self?.devices.cancelPairing()
            self?.pairing.state = .idle
        }
        devices.apply(store.mapping)
        devices.start()
        Log.info("Input Monitoring \(devices.status.inputMonitoringGranted ? "granted" : "not granted"), Accessibility \(ActionRunner.accessibilityGranted ? "granted" : "not granted")")

        if store.usesAccessibility && !ActionRunner.accessibilityGranted { ActionRunner.requestAccessibility() }
        refreshStatus()
    }

    func applicationWillTerminate(_ note: Notification) {
        // Hand the buttons back so the mouse behaves normally while we're not running.
        devices.undivertAll()
        Thread.sleep(forTimeInterval: 0.1)
    }

    /// Opening the app again (e.g. from Finder) shows settings, since there's no Dock icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    // MARK: Events

    private func button(_ button: MouseButton, _ pressed: Bool, _ reportsMovement: Bool) {
        if button == .thumb {
            if pressed {
                gesture.press()
                if !reportsMovement { cursor.start() }
            } else {
                cursor.stop()
                if let g = gesture.release() { perform(g) }
            }
        } else if pressed {
            perform(store.mapping.action(for: button), label: button.title)
        }
    }

    private func moved(_ dx: Int, _ dy: Int) {
        if let g = gesture.move(dx: dx, dy: dy) { perform(g) }
    }

    private func perform(_ g: ThumbGesture) {
        perform(store.mapping.action(for: g), label: "Thumb \(g.title.lowercased())")
    }

    private func perform(_ action: Action, label: String) {
        Log.info("\(label) → \(action.title)")
        ActionRunner.run(action)
    }

    // MARK: Status

    private func refreshStatus() {
        statusModel.device = devices.status
        statusModel.accessibilityGranted = ActionRunner.accessibilityGranted

        let s = devices.status
        if !s.readyButtons.contains(.thumb) { cursor.stop() }   // disconnected mid-hold
        if !s.inputMonitoringGranted {
            statusLine.title = "Needs Input Monitoring permission"
        } else if let name = s.name {
            let transport = (s.transport ?? "").contains("Bluetooth") ? "Bluetooth" : "receiver"
            statusLine.title = "● \(name) — connected (\(transport))"
        } else {
            statusLine.title = "Looking for MX Master…"
        }
        accessibilityItem.isHidden = statusModel.accessibilityGranted || !store.usesAccessibility
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        pairItem.isHidden = !devices.hasReceiver
    }

    // MARK: Menu

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "Logicull")

        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        accessibilityItem.target = self
        accessibilityItem.action = #selector(openAccessibility)
        menu.addItem(accessibilityItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Re-apply", action: #selector(reapply), keyEquivalent: "r").target = self
        pairItem.target = self
        pairItem.action = #selector(showPairing)
        menu.addItem(pairItem)
        loginItem.target = self
        loginItem.action = #selector(toggleLogin)
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Logicull", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        devices.refreshStatus()
        refreshStatus()
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(store: store, status: statusModel))
            let window = NSWindow(contentViewController: host)
            window.title = "Logicull"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                self?.devices.refreshStatus()
                self?.refreshStatus()
            }
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showPairing() {
        if pairingWindow == nil {
            let view = PairingView(model: pairing) { [weak self] in self?.pairingWindow?.close() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Pair Mouse"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                if self.pairing.state == .waiting { self.pairing.cancel() }
                self.pairing.state = .idle
            }
            pairingWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        pairingWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func reapply() {
        Log.info("Re-apply requested")
        devices.reapply()
    }

    @objc private func openAccessibility() {
        ActionRunner.requestAccessibility()
        ActionRunner.openPrivacyPane(.accessibility)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            Log.info("Login item change failed: \(error)")
        }
        refreshStatus()
    }
}
