import AppKit
import ApplicationServices
import Carbon

@MainActor
final class WindowSpecificInputMemory: NSObject {
    var onStatusChanged: ((String?) -> Void)?

    private let inputSources = WindowInputSourceController()
    private var pollTimer: Timer?
    private var focusObserver: AXObserver?
    private var observedPID: pid_t?
    private var retryObservationAfter: TimeInterval = 0
    private var focusCheck: DispatchWorkItem?
    private var isPaused = false
    private var focusedWindowKey: WindowMemoryKey?
    private var pendingRestore: PendingRestore?
    private var windowInputSources: [WindowMemoryKey: String] = [:]
    private var lastStatus: String?
    private var isRunning: Bool { pollTimer != nil }

    private final class PendingRestore {
        let key: WindowMemoryKey
        let previous: String
        let target: String

        init(key: WindowMemoryKey, previous: String, target: String) {
            self.key = key
            self.previous = previous
            self.target = target
        }
    }

    func start() {
        guard !isRunning else { return }
        installObservers()
        // Some apps don't publish AXFocusedWindowChanged. Keep a fallback for them.
        let timer = Timer(timeInterval: 0.15, target: self, selector: #selector(handlePollTimer),
                          userInfo: nil, repeats: true)
        pollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        refreshFocusedWindow()
    }

    func stop() {
        guard isRunning else { return }
        pollTimer?.invalidate()
        pollTimer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        focusCheck?.cancel()
        focusCheck = nil
        observeWindows(of: nil)
        pendingRestore = nil
        focusedWindowKey = nil
        windowInputSources.removeAll()
        updateStatus()
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        if paused { saveCurrentFocusedWindowSource() }
        isPaused = paused
        pendingRestore = nil
        focusedWindowKey = nil
        refreshFocusedWindow()
    }

    @objc private func handlePollTimer(_ timer: Timer) {
        if focusCheck == nil { refreshFocusedWindow() }
    }

    private func scheduleFocusCheck() {
        // Querying AX/TIS inside a focus change can block apps that are already
        // restoring an input source for the new text field. Let AppKit finish first.
        focusCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            self?.focusCheck = nil
            self?.refreshFocusedWindow()
        }
        focusCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045, execute: check)
    }

    private func refreshFocusedWindow() {
        guard isRunning else { return }
        guard !isPaused else {
            updateStatus("Window-specific input memory is paused while Caps mode is ON.")
            return
        }
        guard AXIsProcessTrusted() else {
            observeWindows(of: nil)
            focusedWindowKey = nil
            updateStatus("Window-specific input memory needs Accessibility permission.")
            return
        }

        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        observeWindows(of: pid)
        updateStatus()
        guard let key = WindowMemoryKey.current(), key.pid == pid else {
            focusedWindowKey = nil
            return
        }
        guard focusedWindowKey != key else { return }
        // The system may already have selected the incoming window's source.
        // Never save it against the window that just lost focus.
        focusedWindowKey = key
        pendingRestore = nil
        guard let current = inputSources.currentSourceID() else { return }
        if let target = windowInputSources[key] {
            guard current != target else { return }
            let request = PendingRestore(key: key, previous: current, target: target)
            pendingRestore = request
            restore(request, retry: false)
        } else {
            windowInputSources[key] = current
        }
    }

    private func restore(_ request: PendingRestore, retry: Bool) {
        guard inputSources.selectSource(id: request.target),
              inputSources.currentSourceID() != request.target else {
            pendingRestore = nil
            return
        }
        // During app activation TIS can acknowledge the change while still returning
        // the outgoing source. Only retry an unconfirmed selection in the same window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
            guard let self, self.pendingRestore === request else { return }
            guard !retry, self.focusedWindowKey == request.key,
                  self.isRunning, !self.isPaused,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == request.key.pid,
                  WindowMemoryKey.current() == request.key,
                  self.inputSources.currentSourceID() == request.previous else {
                self.pendingRestore = nil
                return
            }
            self.restore(request, retry: true)
        }
    }

    private func saveCurrentFocusedWindowSource() {
        guard isRunning, !isPaused, let key = WindowMemoryKey.current(),
              key.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        // Source notifications and focus notifications can arrive in either order.
        guard key == focusedWindowKey else {
            refreshFocusedWindow()
            return
        }
        guard let currentID = inputSources.currentSourceID() else { return }
        if let request = pendingRestore, request.key == key {
            guard currentID != request.previous else { return }
            pendingRestore = nil
        }
        windowInputSources[key] = currentID
    }

    private func observeWindows(of pid: pid_t?) {
        let now = ProcessInfo.processInfo.systemUptime
        guard observedPID != pid || (focusObserver == nil && now >= retryObservationAfter) else { return }
        if let focusObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(focusObserver), .commonModes)
        }
        focusObserver = nil
        observedPID = pid
        retryObservationAfter = .infinity
        guard let pid, pid != ProcessInfo.processInfo.processIdentifier else { return }

        // The first activation can precede the app's accessibility service.
        retryObservationAfter = now + 0.5
        var observer: AXObserver?
        let result = AXObserverCreate(pid, { _, _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<WindowSpecificInputMemory>.fromOpaque(context).takeUnretainedValue().scheduleFocusCheck()
            }
        }, &observer)
        guard result == .success, let observer else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.05)
        let registration = AXObserverAddNotification(observer, app, kAXFocusedWindowChangedNotification as CFString,
                                                     Unmanaged.passUnretained(self).toOpaque())
        guard registration == .success else {
            if registration == .notificationUnsupported { retryObservationAfter = .infinity }
            return
        }
        focusObserver = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    private func installObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(appTerminated), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        guard let name = WindowInputSourceController.selectedSourceChangedNotificationName else { return }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(handleInputSourceChanged), name: name, object: nil
        )
    }

    @objc private func appActivated(_ notification: Notification) {
        scheduleFocusCheck()
    }

    @objc private func appTerminated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let pid = app.processIdentifier
        windowInputSources = windowInputSources.filter { $0.key.pid != pid }
        if pid == observedPID { observeWindows(of: nil) }
        if pid == focusedWindowKey?.pid { focusedWindowKey = nil }
    }

    @objc private func handleInputSourceChanged(_ notification: Notification) {
        // A text field may report its source before the window change arrives.
        // Let the focus check handle that transition instead of saving it twice.
        guard isRunning, !isPaused, focusCheck == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.020) { [weak self] in
            guard let self, self.focusCheck == nil else { return }
            self.saveCurrentFocusedWindowSource()
        }
    }

    private func updateStatus(_ explicitStatus: String? = nil) {
        let status: String?
        if let explicitStatus {
            status = explicitStatus
        } else if isRunning {
            status = "Window-specific input memory is active for normal typing."
        } else {
            status = nil
        }

        guard status != lastStatus else { return }
        lastStatus = status
        onStatusChanged?(status)
    }
}

private struct WindowMemoryKey: Hashable {
    let pid: pid_t
    let window: AXUIElement

    @MainActor
    static func current() -> WindowMemoryKey? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        // Query only the frontmost app. A system-wide focus query can stall mid-switch.
        let focusedApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(focusedApp, 0.025)
        var focusedWindowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            focusedApp,
            kAXFocusedWindowAttribute as CFString,
            &focusedWindowValue
        ) == .success, let focusedWindowValue else {
            return nil
        }

        return WindowMemoryKey(pid: pid, window: focusedWindowValue as! AXUIElement)
    }
}

@MainActor
private final class WindowInputSourceController {
    static var selectedSourceChangedNotificationName: Notification.Name? {
        guard let value = kTISNotifySelectedKeyboardInputSourceChanged else { return nil }
        return Notification.Name(rawValue: value as String)
    }

    func currentSourceID() -> String? {
        guard let unmanagedCurrent = TISCopyCurrentKeyboardInputSource() else { return nil }
        let current = unmanagedCurrent.takeRetainedValue()
        return stringProperty(current, key: kTISPropertyInputSourceID)
    }

    func selectSource(id: String) -> Bool {
        guard let source = inputSource(for: id),
              boolProperty(source, key: kTISPropertyInputSourceIsEnabled),
              boolProperty(source, key: kTISPropertyInputSourceIsSelectCapable) else { return false }
        return TISSelectInputSource(source) == noErr
    }

    private func inputSource(for id: String) -> TISInputSource? {
        let filter: [String: Any] = [kTISPropertyInputSourceID as String: id]
        guard let unmanagedList = TISCreateInputSourceList(filter as CFDictionary, false) else { return nil }
        let list = unmanagedList.takeRetainedValue()
        return (list as? [TISInputSource])?.first
    }

    private func propertyValue(_ source: TISInputSource, key: CFString) -> AnyObject? {
        guard let rawPointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(rawPointer).takeUnretainedValue()
    }

    private func stringProperty(_ source: TISInputSource, key: CFString) -> String? {
        if let string = propertyValue(source, key: key) as? String { return string }
        if let nsString = propertyValue(source, key: key) as? NSString { return nsString as String }
        return nil
    }

    private func boolProperty(_ source: TISInputSource, key: CFString) -> Bool {
        if let value = propertyValue(source, key: key) as? Bool { return value }
        if let number = propertyValue(source, key: key) as? NSNumber { return number.boolValue }
        return false
    }
}
