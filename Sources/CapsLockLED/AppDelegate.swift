import Cocoa
import ServiceManagement
import os

/// Menu bar controller: owns the LED/blink engine, listens for state-change
/// signals from `caps-signal`, and exposes manual testing + permission setup.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let logger = Logger(subsystem: "com.furkansenturk.capslockled", category: "app")
    private let ledController = LEDController()
    private lazy var blinkEngine = BlinkEngine(
        led: ledController,
        idleLEDState: { NSEvent.modifierFlags.contains(.capsLock) }
    )
    private var statusItem: NSStatusItem!
    private let signalNotificationName = Notification.Name("com.furkansenturk.capslockled.signal")
    private var diagnosticMessage: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard so duplicate launches never fight over the HID LED.
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.count > 1 {
                NSApp.terminate(nil)
                return
            }
        }

        setupStatusItem()
        blinkEngine.onStateChange = { [weak self] state in
            self?.updateStatusItemTitle(for: state)
        }
        ledController.onDevicesChanged = { [weak self] in
            self?.refreshDiagnostics()
        }
        updateStatusItemTitle(for: .idle)

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleSignal(_:)),
            name: signalNotificationName,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        // Never block launch on a modal alert here: an .accessory app that
        // hasn't been user-activated can show a dialog that never becomes
        // key/visible, which looks exactly like the app hanging. Diagnostics
        // are surfaced in the menu instead, non-blocking.
        refreshDiagnostics()
    }

    @objc private func handleSystemWake(_ notification: Notification) {
        ledController.refreshDevices()
        refreshDiagnostics()
        blinkEngine.resyncLED()
        // Allow USB / 2.4GHz wireless keyboards (e.g. Keychron) time to re-enumerate.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self else { return }
            self.ledController.refreshDevices()
            self.refreshDiagnostics()
            self.blinkEngine.resyncLED()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        blinkEngine.stop()
        ledController.setLED(on: NSEvent.modifierFlags.contains(.capsLock))
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.isVisible = true
        statusItem.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self

        let stateItem = NSMenuItem(title: "State: idle", action: nil, keyEquivalent: "")
        stateItem.tag = 100
        stateItem.isEnabled = false
        menu.addItem(stateItem)
        menu.addItem(.separator())

        let testItem = NSMenuItem(title: "Test Blink", action: nil, keyEquivalent: "")
        let testMenu = NSMenu()
        for (title, selector) in [
            ("Active (Slow Blink)", #selector(testActive)),
            ("Waiting (Fast Blink)", #selector(testWaiting)),
            ("Done (Double Flash)", #selector(testDone)),
            ("Off (Idle)", #selector(testIdle))
        ] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            testMenu.addItem(item)
        }
        menu.setSubmenu(testMenu, for: testItem)
        menu.addItem(testItem)

        menu.addItem(.separator())

        let setupHooksItem = NSMenuItem(
            title: "Set Up Agent Hooks (Antigravity & Codex)",
            action: #selector(setUpHooks),
            keyEquivalent: ""
        )
        setupHooksItem.target = self
        menu.addItem(setupHooksItem)

        let removeHooksItem = NSMenuItem(
            title: "Remove Agent Hooks",
            action: #selector(removeHooks),
            keyEquivalent: ""
        )
        removeHooksItem.target = self
        menu.addItem(removeHooksItem)

        menu.addItem(.separator())

        let diagnosticItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        diagnosticItem.tag = 101
        diagnosticItem.isHidden = true
        diagnosticItem.isEnabled = false
        menu.addItem(diagnosticItem)

        let recheckItem = NSMenuItem(
            title: "Recheck Permission",
            action: #selector(recheckDiagnostics),
            keyEquivalent: ""
        )
        recheckItem.target = self
        menu.addItem(recheckItem)

        let permItem = NSMenuItem(
            title: "Open Input Monitoring Settings…",
            action: #selector(openInputMonitoringSettings),
            keyEquivalent: ""
        )
        permItem.target = self
        menu.addItem(permItem)

        let loginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin(_:)),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.tag = 102
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        return menu
    }

    @objc private func testActive() { blinkEngine.setState(.active) }
    @objc private func testWaiting() { blinkEngine.setState(.waiting) }
    @objc private func testDone() { blinkEngine.setState(.done) }
    @objc private func testIdle() { blinkEngine.setState(.idle) }

    @objc private func setUpHooks() {
        do {
            let message = try HookInstaller.run(remove: false)
            showAlert(title: "Hooks Installed", message: message, style: .informational)
        } catch {
            showAlert(title: "Couldn't Install Hooks", message: error.localizedDescription)
        }
    }

    @objc private func removeHooks() {
        do {
            let message = try HookInstaller.run(remove: true)
            showAlert(title: "Hooks Removed", message: message, style: .informational)
        } catch {
            showAlert(title: "Couldn't Remove Hooks", message: error.localizedDescription)
        }
    }

    @objc private func openInputMonitoringSettings() {
        _ = LEDController.requestAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                sender.state = .off
            } else {
                try SMAppService.mainApp.register()
                sender.state = .on
            }
        } catch {
            showAlert(title: "Couldn't update Launch at Login", message: error.localizedDescription)
        }
    }

    @objc private func handleSignal(_ note: Notification) {
        guard let raw = note.object as? String, let state = LEDState(rawValue: raw) else { return }
        logger.notice("Received signal: \(raw, privacy: .public)")
        blinkEngine.setState(state)
    }

    private func updateStatusItemTitle(for state: LEDState) {
        let symbolName: String
        let color: NSColor
        if diagnosticMessage != nil {
            symbolName = "exclamationmark.triangle.fill"
            color = .systemYellow
        } else {
            switch state {
            case .idle: symbolName = "circle"; color = .secondaryLabelColor
            case .active: symbolName = "circle.fill"; color = .systemBlue
            case .waiting: symbolName = "circle.fill"; color = .systemOrange
            case .done: symbolName = "circle.fill"; color = .systemGreen
            }
        }
        let displayTitle = state.rawValue
        statusItem.button?.title = ""
        statusItem.button?.image = symbolImage(name: symbolName, color: color)
        statusItem.menu?.item(withTag: 100)?.title = "State: \(displayTitle)"
    }

    private func symbolImage(name: String, color: NSColor) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let colored = base.withSymbolConfiguration(config)
        colored?.isTemplate = false
        return colored
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.item(withTag: 102)?.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        refreshDiagnostics()
    }

    @objc private func recheckDiagnostics() {
        ledController.refreshDevices()
        refreshDiagnostics()
    }

    /// Non-blocking: never shows a modal dialog. Surfaces problems as a
    /// disabled line in the menu and a warning icon in the menu bar instead.
    private func refreshDiagnostics() {
        let access = LEDController.checkAccess()
        if access != .granted {
            diagnosticMessage = "Input Monitoring permission not granted"
        } else if !ledController.hasCapsLockDevice {
            diagnosticMessage = "No Caps Lock LED found on this keyboard"
        } else if ledController.lastWriteResult != kIOReturnSuccess {
            diagnosticMessage = "HID LED write failed (code \(ledController.lastWriteResult))"
        } else {
            diagnosticMessage = nil
        }

        let hasDevice = ledController.hasCapsLockDevice
        let lastWrite = ledController.lastWriteResult
        let msg = diagnosticMessage ?? "ok"
        logger.notice("Diagnostics: access=\(String(describing: access), privacy: .public) hasDevice=\(hasDevice, privacy: .public) lastWrite=\(lastWrite, privacy: .public) msg=\(msg, privacy: .public)")

        if let diagnosticItem = statusItem.menu?.item(withTag: 101) {
            diagnosticItem.isHidden = diagnosticMessage == nil
            diagnosticItem.title = diagnosticMessage.map { "⚠️ \($0)" } ?? ""
        }
        updateStatusItemTitle(for: blinkEngine.state)
    }

    /// Only ever called from a menu action the user just clicked, so the app
    /// already has activation context and the alert can safely become key.
    private func showAlert(title: String, message: String, style: NSAlert.Style = .warning) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.runModal()
    }
}
