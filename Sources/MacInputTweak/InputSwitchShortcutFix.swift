import AppKit
import Carbon.HIToolbox

struct InputSwitchShortcut: Equatable {
    let key: Int
    let modifiers: CGEventFlags

    static let modifierMask: CGEventFlags = [.maskAlternate, .maskControl, .maskCommand, .maskShift, .maskSecondaryFn]

    static func configured() -> [Self] {
        let domain = UserDefaults.standard.persistentDomain(forName: "com.apple.symbolichotkeys")
        return parse(domain?["AppleSymbolicHotKeys"] as? [String: Any] ?? [:])
    }

    static func parse(_ keys: [String: Any]) -> [Self] {
        // macOS Keyboard Shortcuts > Input Sources: previous and next, respectively.
        ["60", "61"].compactMap { id in
            guard let shortcut = keys[id] as? [String: Any], shortcut["enabled"] as? Bool == true,
                  let value = shortcut["value"] as? [String: Any],
                  let parameters = value["parameters"] as? [Int], parameters.count == 3,
                  (0...127).contains(parameters[1]), parameters[2] >= 0 else { return nil }
            let modifiers = CGEventFlags(rawValue: UInt64(parameters[2])).intersection(modifierMask)
            // A single unmodified key has no pair of releases to separate.
            guard !modifiers.isEmpty else { return nil }
            return Self(key: parameters[1], modifiers: modifiers)
        }
    }
}

struct InputSwitchReleases {
    private var active: InputSwitchShortcut?
    private var firstRelease: (key: Bool, time: TimeInterval)?

    mutating func delay(for event: CGEvent, now: TimeInterval, shortcuts: [InputSwitchShortcut]) -> TimeInterval {
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.intersection(InputSwitchShortcut.modifierMask)
        if event.type == .keyDown {
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                active = shortcuts.first { $0.key == code && $0.modifiers == flags }
                firstRelease = nil
            }
            return 0
        }
        guard let active else { return 0 }
        let keyUp = event.type == .keyUp && code == active.key
        if event.type == .flagsChanged {
            guard flags.isStrictSubset(of: active.modifiers) else {
                self.active = nil
                return 0
            }
        } else if !keyUp {
            return 0
        }

        guard let firstRelease, firstRelease.key != keyUp else {
            self.firstRelease = (keyUp, now)
            return 0
        }
        self.active = nil
        // Keep both releases out of the same macOS input-switching batch.
        return max(0, 0.025 - (now - firstRelease.time))
    }
}

final class InputSwitchShortcutFix: NSObject {
    private var releases = InputSwitchReleases()
    private var shortcuts = InputSwitchShortcut.configured()
    private var nextRefresh: TimeInterval = 0
    private var tap: CFMachPort?
    private let ready = DispatchSemaphore(value: 0)
    private lazy var worker = Thread(target: self, selector: #selector(run), object: nil)

    static func start() -> InputSwitchShortcutFix? {
        let fix = InputSwitchShortcutFix()
        let events: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: events.reduce(0) { $0 | (1 << $1.rawValue) },
            callback: { _, type, event, context in
                if let context {
                    let fix = Unmanaged<InputSwitchShortcutFix>.fromOpaque(context).takeUnretainedValue()
                    fix.handle(type, event)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(fix).toOpaque()
        ) else { return nil }
        fix.tap = tap
        fix.worker.name = "Input switch shortcuts"
        fix.worker.start()
        fix.ready.wait()
        return fix.tap == nil ? nil : fix
    }

    @objc private func run() {
        guard let tap, let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            self.tap = nil
            ready.signal()
            return
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
        ready.signal()
        CFRunLoopRun()
    }

    func stop() {
        perform(#selector(shutDown), on: worker, with: nil, waitUntilDone: true)
    }

    @objc private func shutDown() {
        if let tap { CFMachPortInvalidate(tap) }
        CFRunLoopStop(CFRunLoopGetCurrent())
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            releases = InputSwitchReleases()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if type == .keyDown, now >= nextRefresh {
            shortcuts = autoreleasepool { InputSwitchShortcut.configured() }
            nextRefresh = now + 1
        }
        let delay = releases.delay(for: event, now: now, shortcuts: shortcuts)
        // Preserve event order without blocking AppKit or posting synthetic keystrokes.
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
    }
}
