import SwiftUI
import AppKit
import IOKit.hid

/// UI-facing state for the Naga tool.
///
/// Side-button mappings live in the mouse's on-board memory (the approach of
/// XTools-Win): this store reads and writes them over Razer's HID feature-report
/// protocol. Once written, the mouse emits the chosen keystroke by itself, so the
/// app never sits in the keyboard path — no global event tap, nothing that can
/// stall typing if the app's main thread is busy.
///
/// Threading: every HID exchange runs on `queue` (it polls the mouse with short
/// sleeps). Published state is only ever assigned on the main thread.
final class NagaStore: ObservableObject {

    enum Connection: Equatable {
        case searching
        case disconnected(NagaError)
        case connected
    }

    @Published private(set) var connection: Connection = .searching
    @Published private(set) var state: NagaDeviceState?
    @Published private(set) var isBusy = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var recordingButtonID: UInt8?
    @Published var plateLayout: NagaPlateLayout {
        didSet {
            guard plateLayout != oldValue else { return }
            UserDefaults.standard.set(plateLayout.rawValue, forKey: Self.layoutKey)
            let layout = plateLayout
            queue.async { [weak self] in
                self?.queueLayout = layout
                self?.pollOnQueue()
            }
        }
    }

    /// Keys pressed while the Naga page is open — lets you check what a side button
    /// now sends. App-local monitor only (sees nothing outside XTools' window).
    @Published private(set) var testKeys: [TestKey] = []

    struct TestKey: Identifiable {
        let id = UUID()
        let display: String
        let time: Date
    }

    private static let layoutKey = "naga.plateLayout"
    private static let batteryPollSeconds = 60.0

    private let queue = DispatchQueue(label: "me.xueshi.xtools.naga.hid", qos: .userInitiated)
    private let log = FileLog("Naga.Store")
    private var hotplug: IOHIDManager?
    private var pollTimer: DispatchSourceTimer?
    private var pendingRefresh: DispatchWorkItem?
    /// Set by `stop()`; only touched on `queue`. Work queued earlier is dropped.
    private var stopped = false
    /// `plateLayout` as seen by `queue` (only touched on `queue`).
    private var queueLayout: NagaPlateLayout

    private var captureTap: ShortcutCaptureTap?
    private var localRecorder: Any?
    private var recordTimeout: DispatchWorkItem?
    private var testMonitor: Any?

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.layoutKey)
        let layout = saved.flatMap(NagaPlateLayout.init(rawValue:)) ?? .sixButton
        plateLayout = layout
        queueLayout = layout
        // The old software remapper's settings; nothing reads them any more.
        UserDefaults.standard.removeObject(forKey: "naga.mapping.v1")
    }

    // MARK: Lifecycle

    func start() {
        queue.async { [weak self] in self?.startOnQueue() }
    }

    func stop() {
        cancelRecording()
        stopKeyTest()
        // Strong capture on purpose: the HID manager's callbacks hold an unretained
        // pointer to this store, so the store must outlive the cancel. (When the
        // tool is removed in Settings, the store is released right after stop().)
        queue.async { [self] in
            stopped = true
            pendingRefresh?.cancel(); pendingRefresh = nil
            pollTimer?.cancel(); pollTimer = nil
            if let mgr = hotplug {
                IOHIDManagerCancel(mgr)
                hotplug = nil
            }
        }
    }

    private func startOnQueue() {
        // Started again after a stop (the page came back on screen).
        stopped = false
        guard hotplug == nil else { pollOnQueue(); return }
        // Opening the mouse's interfaces needs Input Monitoring on macOS.
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }

        // Hotplug: callbacks are delivered on our own queue, never the main thread.
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: NagaModel.vendorID] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, _ in
            guard let ctx else { return }
            Unmanaged<NagaStore>.fromOpaque(ctx).takeUnretainedValue().scheduleRefresh()
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, _ in
            guard let ctx else { return }
            Unmanaged<NagaStore>.fromOpaque(ctx).takeUnretainedValue().scheduleRefresh()
        }, ctx)
        IOHIDManagerSetDispatchQueue(mgr, queue)
        IOHIDManagerActivate(mgr)
        hotplug = mgr

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.batteryPollSeconds, repeating: Self.batteryPollSeconds)
        timer.setEventHandler { [weak self] in self?.pollOnQueue() }
        timer.resume()
        pollTimer = timer

        pollOnQueue()
    }

    /// A Razer device came or went. The interfaces of one mouse arrive as a burst,
    /// and the firmware needs a moment after enumeration — wait, then read once.
    private func scheduleRefresh() {
        guard !stopped else { return }
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.pollOnQueue() }
        pendingRefresh = work
        queue.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func refresh() {
        queue.async { [weak self] in self?.pollOnQueue() }
    }

    // MARK: Reading

    private func pollOnQueue() {
        guard !stopped else { return }
        let layout = queueLayout
        publish { $0.isBusy = true }
        let result = Result { try NagaHIDDevice.openActive().readState(layout: layout) }
        publish { store in
            store.isBusy = false
            switch result {
            case .success(let s):
                store.state = s
                store.connection = .connected
            case .failure(let e as NagaError):
                store.state = nil
                store.connection = .disconnected(e)
            case .failure(let e):
                store.state = nil
                store.connection = .disconnected(.invalid("\(e)"))
            }
        }
    }

    // MARK: Writing

    /// Run one write against the mouse, then re-read its state for the UI.
    private func mutate(success: String?, _ op: @escaping (NagaHIDDevice) throws -> Void) {
        let layout = plateLayout
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        queue.async { [weak self] in
            guard let self else { return }
            let result = Result { () -> NagaDeviceState in
                let dev = try NagaHIDDevice.openActive()
                try op(dev)
                return try dev.readState(layout: layout)
            }
            self.publish { store in
                store.isBusy = false
                switch result {
                case .success(let s):
                    store.state = s
                    store.connection = .connected
                    store.statusMessage = success
                case .failure(let e):
                    let err = (e as? NagaError) ?? .invalid("\(e)")
                    store.errorMessage = err.message
                    if err == .notFound || err == .offline {
                        store.state = nil
                        store.connection = .disconnected(err)
                    }
                    self.log.error("write failed: \(err)")
                }
            }
        }
    }

    func setAction(_ action: NagaHardwareAction, forButton id: UInt8) {
        mutate(success: L("naga.status.saved")) { try $0.setButton(id, action: action) }
    }

    func resetToFactoryDefaults() {
        let layout = plateLayout
        mutate(success: L("naga.status.reset")) { dev in
            for id in layout.buttonIDs { try dev.setButton(id, action: layout.factoryDefault(id)) }
        }
    }

    func setActiveProfile(_ profile: UInt8) {
        mutate(success: String(format: L("naga.status.profile"), profile)) { try $0.setActiveProfile(profile) }
    }

    func setPollingRate(_ hz: Int) {
        mutate(success: String(format: L("naga.status.polling"), hz)) { try $0.setPollingRate(hz) }
    }

    // MARK: Recording a shortcut for one button

    func toggleRecording(button id: UInt8) {
        if recordingButtonID == id { cancelRecording(); return }
        cancelRecording()
        recordingButtonID = id
        errorMessage = nil

        let tap = ShortcutCaptureTap(
            onCapture: { [weak self] code, flags in
                DispatchQueue.main.async { self?.finishRecording(keyCode: Int(code), flags: flags) }
            },
            onCancel: { [weak self] in
                DispatchQueue.main.async { self?.cancelRecording() }
            }
        )
        if tap.start() {
            captureTap = tap
        } else {
            // No Accessibility: fall back to keys typed into XTools' own window.
            localRecorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self else { return e }
                if e.keyCode == 53 && e.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                    self.cancelRecording()
                } else {
                    self.finishRecording(keyCode: Int(e.keyCode), flags: Self.cgFlags(e.modifierFlags))
                }
                return nil
            }
        }

        // Never leave a recorder (and its tap) hanging around.
        let work = DispatchWorkItem { [weak self] in self?.cancelRecording() }
        recordTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    func cancelRecording() {
        recordTimeout?.cancel(); recordTimeout = nil
        captureTap?.stop(); captureTap = nil
        if let m = localRecorder { NSEvent.removeMonitor(m); localRecorder = nil }
        recordingButtonID = nil
    }

    private func finishRecording(keyCode: Int, flags: CGEventFlags) {
        guard let id = recordingButtonID else { return }
        cancelRecording()
        guard let usage = MacKeyHID.hidUsage(forKeyCode: keyCode) else {
            errorMessage = L("naga.error.unmappableKey")
            return
        }
        var mods = NagaModifiers()
        if flags.contains(.maskControl)   { mods.insert(.control) }
        if flags.contains(.maskShift)     { mods.insert(.shift) }
        if flags.contains(.maskAlternate) { mods.insert(.option) }
        if flags.contains(.maskCommand)   { mods.insert(.command) }
        setAction(.keyboard(hidUsage: usage, modifiers: mods), forButton: id)
    }

    private static func cgFlags(_ f: NSEvent.ModifierFlags) -> CGEventFlags {
        var c = CGEventFlags()
        if f.contains(.command) { c.insert(.maskCommand) }
        if f.contains(.option)  { c.insert(.maskAlternate) }
        if f.contains(.control) { c.insert(.maskControl) }
        if f.contains(.shift)   { c.insert(.maskShift) }
        return c
    }

    // MARK: Key test area (window-local)

    func startKeyTest() {
        guard testMonitor == nil else { return }
        testMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.recordingButtonID == nil else { return e }
            let mods = NagaModifiers.from(e.modifierFlags)
            let usage = MacKeyHID.hidUsage(forKeyCode: Int(e.keyCode))
            let name = usage.map { NagaActionText.keyName($0) } ?? "key\(e.keyCode)"
            self.testKeys.insert(TestKey(display: NagaActionText.modifierGlyphs(mods) + name, time: Date()), at: 0)
            if self.testKeys.count > 20 { self.testKeys.removeLast() }
            return e
        }
    }

    func stopKeyTest() {
        if let m = testMonitor { NSEvent.removeMonitor(m); testMonitor = nil }
    }

    func clearKeyTest() { testKeys.removeAll() }

    // MARK: Helpers

    private func publish(_ apply: @escaping (NagaStore) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            apply(self)
        }
    }
}

extension NagaModifiers {
    static func from(_ f: NSEvent.ModifierFlags) -> NagaModifiers {
        var m = NagaModifiers()
        if f.contains(.control) { m.insert(.control) }
        if f.contains(.shift)   { m.insert(.shift) }
        if f.contains(.option)  { m.insert(.option) }
        if f.contains(.command) { m.insert(.command) }
        return m
    }
}
