import AppKit

/// Watches for Option being held *by itself*.
/// - Option down alone → onPress
/// - Option released → onRelease
/// - Any other key, modifier or mouse click while held → onCancel
///   (so Option+key shortcuts and Option-drag keep working normally)
@MainActor
final class HotkeyMonitor {
    var trigger: TriggerKey = .either
    var onPress: (@MainActor () -> Void)?
    var onRelease: (@MainActor () -> Void)?
    var onCancel: (@MainActor () -> Void)?

    private var monitors: [Any] = []
    private var isDown = false

    private static let leftOption: UInt16 = 58
    private static let rightOption: UInt16 = 61

    func install() {
        remove()
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) {
            monitors.append(m)
        }
    }

    func remove() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        isDown = false
    }

    private func matches(_ keyCode: UInt16) -> Bool {
        switch trigger {
        case .either: return keyCode == Self.leftOption || keyCode == Self.rightOption
        case .left: return keyCode == Self.leftOption
        case .right: return keyCode == Self.rightOption
        }
    }

    private func handle(_ event: NSEvent) {
        guard event.type == .flagsChanged else {
            // A real key or click while Option is held → it's a shortcut, not dictation.
            if isDown { isDown = false; onCancel?() }
            return
        }
        let flags = event.modifierFlags.intersection([.command, .control, .shift, .option, .function])
        if !isDown {
            if flags == .option && matches(event.keyCode) {
                isDown = true
                onPress?()
            }
        } else if !flags.contains(.option) {
            isDown = false
            onRelease?()
        } else if flags != .option {
            isDown = false
            onCancel?()
        }
    }
}
