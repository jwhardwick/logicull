import AppKit
import LogicullCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let devices = DeviceManager()
    private var mapping = Mapping.defaults
    private var gesture = GestureRecognizer()

    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "Looking for MX Master…", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ note: Notification) {
        setUpMenu()
        gesture.threshold = mapping.gestureThreshold

        devices.onButton = { [weak self] button, pressed in self?.button(button, pressed) }
        devices.onRawXY = { [weak self] dx, dy in self?.moved(dx, dy) }
        devices.onStatusChange = { [weak self] in self?.updateStatusLine() }
        devices.apply(mapping)
        devices.start()
    }

    func applicationWillTerminate(_ note: Notification) {
        // Hand the buttons back so the mouse behaves normally while we're not running.
        devices.undivertAll()
        Thread.sleep(forTimeInterval: 0.1)
    }

    // MARK: Events

    private func button(_ button: MouseButton, _ pressed: Bool) {
        if button == .thumb {
            if pressed {
                gesture.press()
            } else if let g = gesture.release() {
                perform(g)
            }
        } else if pressed {
            perform(mapping.action(for: button), label: button.title)
        }
    }

    private func moved(_ dx: Int, _ dy: Int) {
        if let g = gesture.move(dx: dx, dy: dy) { perform(g) }
    }

    private func perform(_ g: ThumbGesture) {
        perform(mapping.action(for: g), label: "Thumb \(g.title.lowercased())")
    }

    private func perform(_ action: Action, label: String) {
        Log.info("\(label) → \(action.title)")
    }

    // MARK: Menu

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "Logicull")

        let menu = NSMenu()
        menu.delegate = self
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Re-apply", action: #selector(reapply), keyEquivalent: "r").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Logicull", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        devices.refreshStatus()
        updateStatusLine()
    }

    private func updateStatusLine() {
        let s = devices.status
        if !s.inputMonitoringGranted {
            statusLine.title = "Needs Input Monitoring permission"
        } else if let name = s.name {
            let transport = s.transport.map { $0.contains("Bluetooth") ? "Bluetooth" : "receiver" } ?? ""
            statusLine.title = "\(name) — connected (\(transport))"
        } else {
            statusLine.title = "Looking for MX Master…"
        }
    }

    @objc private func reapply() {
        Log.info("Re-apply requested")
        devices.reapply()
    }
}
