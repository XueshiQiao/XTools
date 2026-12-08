import SwiftUI
import AppKit

/// UI model for the Device Tree tool. Scans off the main thread and republishes
/// on main; a scan touches several frameworks and forks `system_profiler`, so it
/// must never run where it can stall the interface.
final class DeviceTreeStore: ObservableObject {

    private static let log = FileLog("DeviceTree")

    @Published private(set) var roots: [DeviceNode] = []
    @Published private(set) var isScanning = false
    @Published private(set) var lastScan: Date?
    @Published private(set) var hostSummary = ""
    @Published var autoRefresh: Bool {
        didSet {
            UserDefaults.standard.set(autoRefresh, forKey: Self.autoRefreshKey)
            guard pageVisible else { return }
            autoRefresh ? watcher.start() : watcher.stop()
        }
    }
    /// Set briefly after a copy so the button can confirm it did something.
    @Published private(set) var didCopy = false

    private static let autoRefreshKey = "deviceTree.autoRefresh"
    private let watcher = DeviceWatcher()
    private let queue = DispatchQueue(label: "me.xueshi.xtools.devicetree", qos: .userInitiated)
    private var scanGeneration = 0
    /// Whether the Device Tree page is on screen (`DeviceTreeTool.pageVisibilityChanged`).
    private var pageVisible = false

    init() {
        autoRefresh = UserDefaults.standard.object(forKey: Self.autoRefreshKey) as? Bool ?? true
        watcher.onChange = { [weak self] in
            Self.log.info("hardware changed — rescanning")
            self?.scan()
        }
    }

    /// Nothing runs while the page is off screen: no IOKit / display watching, no scans. A scan
    /// touches every USB, audio and camera device and forks `system_profiler`; on 2026-12-08 the
    /// watcher rescanned 11 times in 90 s for a phone flapping on USB, with the window closed, shortly
    /// before an IOUSBHostFamily kernel panic.
    ///
    /// ```
    /// 页面显示: 如果 开着「自动刷新」：开始监听 USB/PCI 设备和显示器的变化；然后扫描一次（隐藏期间硬件可能变了）
    /// 页面不显示: 停止监听（正在进行的那次扫描做完就算了，不再有新的）
    /// ```
    func setPageVisible(_ visible: Bool) {
        guard visible != pageVisible else { return }
        pageVisible = visible
        if visible {
            if autoRefresh { watcher.start() }
            scan()
        } else {
            watcher.stop()
        }
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        scanGeneration += 1
        let generation = scanGeneration
        queue.async { [weak self] in
            let started = Date()
            let roots = DeviceTreeBuilder.build()
            let host = DeviceTreeBuilder.hostSummary()
            let elapsed = Date().timeIntervalSince(started)
            DispatchQueue.main.async {
                guard let self, generation == self.scanGeneration else { return }
                self.roots = roots
                self.hostSummary = host
                self.lastScan = Date()
                self.isScanning = false
                Self.log.debug("scan finished in \(Int(elapsed * 1000))ms, \(roots.reduce(0) { $0 + $1.descendantCount }) node(s)")
            }
        }
    }

    /// The whole tree as plain text, ready to paste into a message or an issue.
    func copyAsText() {
        let text = DeviceTreeTextRenderer.render(roots, title: hostSummary)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        didCopy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.didCopy = false }
    }
}
