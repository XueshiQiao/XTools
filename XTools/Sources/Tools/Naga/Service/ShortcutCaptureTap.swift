import CoreGraphics
import Foundation

/// Captures one key combo for the shortcut recorder — and exists only while
/// recording.
///
/// Why a tap at all: a window-local key monitor never sees combos the system or
/// another app has already claimed (⌃←, ⌘Space…), and those are exactly the ones
/// people want on a side button. Why it is safe: the tap is created when the user
/// clicks "record", runs on its own thread (never the main thread, so a busy UI
/// can't stall typing system-wide), and is torn down after one key, on Esc, or
/// when `NagaStore`'s timeout fires.
final class ShortcutCaptureTap {

    private static let log = FileLog("Naga.CaptureTap")

    /// Called on the tap's thread; hop to main yourself.
    private let onCapture: (CGKeyCode, CGEventFlags) -> Void
    private let onCancel: () -> Void

    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private var tap: CFMachPort?
    private let lock = NSLock()
    private var done = false

    init(onCapture: @escaping (CGKeyCode, CGEventFlags) -> Void, onCancel: @escaping () -> Void) {
        self.onCapture = onCapture
        self.onCancel = onCancel
    }

    /// Returns false when the tap can't be created (Accessibility not granted).
    func start() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        var ok = false
        let t = Thread { [self] in
            let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            let ctx = Unmanaged.passUnretained(self).toOpaque()
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, ctx in
                    guard let ctx else { return Unmanaged.passUnretained(event) }
                    return Unmanaged<ShortcutCaptureTap>.fromOpaque(ctx).takeUnretainedValue().handle(type, event)
                },
                userInfo: ctx
            ) else {
                ready.signal()
                return
            }
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            self.lock.lock()
            self.tap = tap
            self.runLoop = CFRunLoopGetCurrent()
            self.lock.unlock()
            ok = true
            ready.signal()
            // Short slices instead of CFRunLoopRun(): a stop() that lands before the
            // loop starts running would otherwise be lost and the thread never exit.
            while !self.isDone {
                CFRunLoopRunInMode(.defaultMode, 0.25, false)
            }
            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), src, .commonModes)
            CFMachPortInvalidate(tap)
        }
        t.name = "XTools.Naga.CaptureTap"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
        ready.wait()
        if !ok { Self.log.error("tapCreate failed — is Accessibility granted?") }
        return ok
    }

    private var isDone: Bool {
        lock.lock(); defer { lock.unlock() }
        return done
    }

    /// Tear the tap down. Safe from any thread, safe to call twice.
    func stop() {
        lock.lock()
        done = true
        let rl = runLoop
        runLoop = nil
        tap = nil
        lock.unlock()
        if let rl { CFRunLoopStop(rl) }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Don't fight the system: a disabled recorder simply ends.
            stop()
            onCancel()
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }

        lock.lock()
        let alreadyDone = done
        done = true
        lock.unlock()
        if alreadyDone { return Unmanaged.passUnretained(event) }

        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
        stop()
        if code == 53 /* kVK_Escape */ && flags.isEmpty {
            onCancel()
        } else {
            onCapture(code, flags)
        }
        return nil   // the recorded combo must not also fire whatever it's bound to
    }
}
