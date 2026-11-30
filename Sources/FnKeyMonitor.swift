import AppKit
import ApplicationServices
import CoreGraphics

/// Watches the hardware fn (globe) key through a HID-level event tap.
///
/// fn alone produces no characters, which makes it the perfect push-to-talk key —
/// but macOS likes to bind it to the emoji picker, so the flagsChanged events are
/// swallowed here. Any other key pressed while fn is held cancels the recording,
/// which keeps fn+arrow / fn+F3 style shortcuts usable.
final class FnKeyMonitor {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onCancel: (() -> Void)?
    /// fn+Space was pressed: start a hands-free recording.
    var onHandsFreeStart: (() -> Void)?
    /// fn+Space again, or Escape: stop it.
    var onHandsFreeStop: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var fnHeld = false
    /// True while a hands-free recording runs: fn is no longer required.
    private(set) var handsFreeActive = false

    private static let fnKeyCode: Int64 = 63
    private static let spaceKeyCode: Int64 = 49
    private static let escapeKeyCode: Int64 = 53

    func setHandsFree(_ active: Bool) {
        handsFreeActive = active
        if active { fnHeld = false }
    }

    var isRunning: Bool { tap != nil }

    var isEnabled: Bool {
        guard let tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func reenable() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        guard AXIsProcessTrusted() else {
            Diagnostics.log("tap: NOT installed (no Accessibility permission)")
            return false
        }

        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: fnEventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Diagnostics.log("tap: CGEvent.tapCreate returned nil")
            return false
        }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        Diagnostics.log("tap: installed successfully")
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        tap = nil
        source = nil
        fnHeld = false
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            Diagnostics.log("tap: disabled (\(type == .tapDisabledByTimeout ? "timeout" : "user input")), retrying")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            if fnHeld {
                fnHeld = false
                DispatchQueue.main.async { [weak self] in self?.onCancel?() }
            }
            return Unmanaged.passUnretained(event)

        case .flagsChanged:
            let holding = event.flags.contains(.maskSecondaryFn)
            if holding && !fnHeld {
                fnHeld = true
                // Never do real work inside the tap callback: a slow callback makes
                // macOS disable the tap ("tapDisabledByTimeout") and the hotkey dies.
                DispatchQueue.main.async { [weak self] in self?.onPress?() }
                return nil // swallow so macOS does not open the emoji picker
            }
            if !holding && fnHeld {
                fnHeld = false
                // In hands-free mode the release is expected and irrelevant.
                if !handsFreeActive {
                    DispatchQueue.main.async { [weak self] in self?.onRelease?() }
                }
                return nil
            }
            return Unmanaged.passUnretained(event)

        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)

            // Escape always ends a hands-free session.
            if handsFreeActive, code == Self.escapeKeyCode {
                DispatchQueue.main.async { [weak self] in self?.onHandsFreeStop?() }
                return nil
            }

            if fnHeld {
                if code == Self.spaceKeyCode {
                    // fn+Space: switch to hands-free. Swallow the space so it does
                    // not type a character into the document.
                    fnHeld = false
                    DispatchQueue.main.async { [weak self] in self?.onHandsFreeStart?() }
                    return nil
                }
                if code != Self.fnKeyCode {
                    fnHeld = false
                    DispatchQueue.main.async { [weak self] in self?.onCancel?() }
                }
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }
}

private let fnEventCallback: CGEventTapCallBack = { _, type, event, refcon in
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<FnKeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
    return monitor.handle(type: type, event: event)
}
