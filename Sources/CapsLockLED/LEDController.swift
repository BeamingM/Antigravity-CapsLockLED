import Foundation
import IOKit
import IOKit.hid
import os

enum HIDAccessStatus {
    case granted
    case denied
    case unknown
}

/// Talks directly to the keyboard's HID LED element so the Caps Lock light
/// can be toggled without touching the actual Caps Lock modifier state.
final class LEDController {
    private let logger = Logger(subsystem: "com.furkansenturk.capslockled", category: "hid")
    private var manager: IOHIDManager?
    private var isManagerOpen = false
    private(set) var lastWriteResult: IOReturn = kIOReturnSuccess
    private var capsLockElements: [(device: IOHIDDevice, element: IOHIDElement)] = []

    var onDevicesChanged: (() -> Void)?

    init() {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Keyboard
        ]
        IOHIDManagerSetDeviceMatching(mgr, matching as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        let deviceCallback: IOHIDDeviceCallback = { ctx, _, _, _ in
            guard let ctx = ctx else { return }
            let controller = Unmanaged<LEDController>.fromOpaque(ctx).takeUnretainedValue()
            controller.handleDeviceListChanged()
        }
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, deviceCallback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, deviceCallback, context)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        isManagerOpen = (IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess)
        manager = mgr
        refreshCapsLockElements()
        let access = String(describing: Self.checkAccess())
        let devices = deviceDescriptions.joined(separator: ", ")
        logger.notice("HID init: access=\(access, privacy: .public) open=\(self.isManagerOpen, privacy: .public) devices=\(devices, privacy: .public)")
    }

    deinit {
        if let mgr = manager {
            IOHIDManagerRegisterDeviceMatchingCallback(mgr, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(mgr, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            if isManagerOpen {
                IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            }
        }
    }

    private func handleDeviceListChanged() {
        refreshCapsLockElements()
        DispatchQueue.main.async { [weak self] in
            self?.onDevicesChanged?()
        }
    }

    func refreshDevices() {
        if !isManagerOpen, let mgr = manager {
            isManagerOpen = (IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess)
        }
        refreshCapsLockElements()
    }

    private func refreshCapsLockElements() {
        capsLockElements.removeAll()
        guard let mgr = manager,
              let deviceSet = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> else { return }

        let elementMatching: [String: Any] = [
            kIOHIDElementUsagePageKey as String: kHIDPage_LEDs,
            kIOHIDElementUsageKey as String: kHIDUsage_LED_CapsLock
        ]

        for device in deviceSet {
            guard let elements = IOHIDDeviceCopyMatchingElements(
                device, elementMatching as CFDictionary, IOOptionBits(kIOHIDOptionsTypeNone)
            ) as? [IOHIDElement] else { continue }

            for element in elements {
                capsLockElements.append((device, element))
            }
        }
    }

    /// Sets the caps lock LED on/off across every matching keyboard device.
    /// Returns true if at least one device accepted the write.
    @discardableResult
    func setLED(on: Bool) -> Bool {
        if capsLockElements.isEmpty {
            refreshCapsLockElements()
        }
        guard !capsLockElements.isEmpty else { return false }

        if writeLEDValue(on: on) {
            return true
        }

        // Retry once after refreshing in case a keyboard slept or reconnected with stale handles.
        refreshCapsLockElements()
        guard !capsLockElements.isEmpty else { return false }
        return writeLEDValue(on: on)
    }

    private func writeLEDValue(on: Bool) -> Bool {
        var success = false
        var lastResult: IOReturn = kIOReturnNotFound
        for (device, element) in capsLockElements {
            let value = IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, element, 0, on ? 1 : 0)
            let result = IOHIDDeviceSetValue(device, element, value)
            if result == kIOReturnSuccess {
                success = true
                lastWriteResult = kIOReturnSuccess
            } else {
                lastResult = result
            }
        }
        if !success {
            lastWriteResult = lastResult
            logger.error("HID write failed: IOReturn=\(lastResult, privacy: .public) devices=\(self.capsLockElements.count, privacy: .public)")
        }
        return success
    }

    var hasCapsLockDevice: Bool {
        if capsLockElements.isEmpty {
            refreshCapsLockElements()
        }
        return !capsLockElements.isEmpty
    }

    var deviceDescriptions: [String] {
        if capsLockElements.isEmpty {
            refreshCapsLockElements()
        }
        var seen = Set<String>()
        var names: [String] = []
        for (device, _) in capsLockElements {
            let name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "Unknown Keyboard"
            if seen.insert(name).inserted {
                names.append(name)
            }
        }
        return names
    }

    static func checkAccess() -> HIDAccessStatus {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted:
            return .granted
        case kIOHIDAccessTypeDenied:
            return .denied
        default:
            return .unknown
        }
    }

    @discardableResult
    static func requestAccess() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    func diagnose() -> String {
        let access = Self.checkAccess()
        let accessLabel: String
        switch access {
        case .granted: accessLabel = "granted"
        case .denied: accessLabel = "denied"
        case .unknown: accessLabel = "unknown"
        }

        let openLabel = isManagerOpen ? "ok" : "failed"
        let devices = deviceDescriptions
        let deviceLabel = devices.isEmpty ? "none" : devices.joined(separator: ", ")
        let writeOK = setLED(on: false)
        let writeLabel = writeOK ? "success" : "failed (IOReturn \(lastWriteResult))"

        return """
        HID Access: \(accessLabel)
        IOHIDManagerOpen: \(openLabel)
        Caps Lock LED devices (\(devices.count)): \(deviceLabel)
        Test LED write: \(writeLabel)
        """
    }
}
