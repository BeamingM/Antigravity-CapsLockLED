import Foundation

enum LEDState: String {
    case idle
    case active
    case waiting
    case done
}

/// Drives the physical LED patterns for each agent status.
final class BlinkEngine {
    private let led: LEDController
    private let idleLEDState: () -> Bool
    private var timer: DispatchSourceTimer?
    private var pendingWorkItems: [DispatchWorkItem] = []
    private var watchdogWorkItem: DispatchWorkItem?
    private let activeWatchdogTimeout: TimeInterval = 15 * 60
    private let waitingAutoClearTimeout: TimeInterval = 15
    private var activityToken: NSObjectProtocol?
    private var isOn = false
    private(set) var state: LEDState = .idle

    var onStateChange: ((LEDState) -> Void)?

    init(led: LEDController, idleLEDState: @escaping () -> Bool = { false }) {
        self.led = led
        self.idleLEDState = idleLEDState
    }

    func setState(_ newState: LEDState) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.setState(newState)
            }
            return
        }

        // Deduplicate repeated active/waiting signals so the blink rhythm stays smooth.
        if newState == state && (newState == .active || newState == .waiting) {
            resetWatchdog(after: newState == .waiting ? waitingAutoClearTimeout : activeWatchdogTimeout)
            return
        }
        if newState == .idle && state == .idle {
            setLED(idleLEDState())
            return
        }

        cancelPendingWork()
        cancelWatchdog()
        state = newState
        onStateChange?(newState)

        switch newState {
        case .idle:
            endActivityIfNeeded()
            setLED(idleLEDState())
        case .active:
            beginActivityIfNeeded()
            resetWatchdog(after: activeWatchdogTimeout)
            startBlinking(interval: 0.5)
        case .waiting:
            beginActivityIfNeeded()
            resetWatchdog(after: waitingAutoClearTimeout)
            startBlinking(interval: 0.15)
        case .done:
            beginActivityIfNeeded()
            playDoneSequence()
        }
    }

    /// Cancels any running blink, pending work, and watchdog without touching
    /// the LED, so the caller can set a specific final state (used on quit to
    /// restore the real Caps Lock modifier state).
    func stop() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.stop()
            }
            return
        }
        cancelPendingWork()
        cancelWatchdog()
        endActivityIfNeeded()
        state = .idle
    }

    /// Re-applies the current LED output (e.g. after waking from sleep).
    func resyncLED() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.resyncLED()
            }
            return
        }
        switch state {
        case .idle:
            setLED(idleLEDState())
        case .active, .waiting:
            setLED(isOn)
        case .done:
            break
        }
    }

    private func resetWatchdog(after timeout: TimeInterval) {
        cancelWatchdog()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.state == .active || self.state == .waiting {
                self.setState(.idle)
            }
        }
        watchdogWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: item)
    }

    private func cancelWatchdog() {
        watchdogWorkItem?.cancel()
        watchdogWorkItem = nil
    }

    private func beginActivityIfNeeded() {
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Blinking keyboard Caps Lock LED"
        )
    }

    private func endActivityIfNeeded() {
        guard let token = activityToken else { return }
        ProcessInfo.processInfo.endActivity(token)
        activityToken = nil
    }

    private func startBlinking(interval: TimeInterval) {
        isOn = true
        setLED(true)
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + interval, repeating: interval)
        t.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.isOn.toggle()
            self.setLED(self.isOn)
        }
        t.resume()
        timer = t
    }

    /// Two quick flashes, then back to idle (restoring the real Caps Lock state).
    /// Uses cancellable work items on the main queue so a state change arriving
    /// mid-sequence cleanly interrupts it.
    private func playDoneSequence() {
        setLED(false)
        let schedule: [(delay: TimeInterval, on: Bool)] = [
            (0.00, true), (0.15, false), (0.30, true), (0.45, false)
        ]
        for (index, step) in schedule.enumerated() {
            let workItem = DispatchWorkItem { [weak self] in
                guard let self = self, self.state == .done else { return }
                if index == schedule.count - 1 {
                    self.setLED(self.idleLEDState())
                    self.pendingWorkItems.removeAll()
                    self.endActivityIfNeeded()
                    self.state = .idle
                    self.onStateChange?(.idle)
                } else {
                    self.setLED(step.on)
                }
            }
            pendingWorkItems.append(workItem)
            DispatchQueue.main.asyncAfter(deadline: .now() + step.delay, execute: workItem)
        }
    }

    private func cancelPendingWork() {
        timer?.cancel()
        timer = nil
        for item in pendingWorkItems {
            item.cancel()
        }
        pendingWorkItems.removeAll()
    }

    private func setLED(_ on: Bool) {
        led.setLED(on: on)
    }
}
