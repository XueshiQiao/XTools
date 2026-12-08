import SwiftUI
import Combine

/// The root model for the XTools window. Owns the tool registry, the current
/// sidebar selection, and the shared `UpdateController`. Created once at app
/// launch (in `AppDelegate`) so tools' background work starts immediately and
/// survives the window being closed.
///
/// Main-thread only (SwiftUI bindings + `.main` notification observers).
final class AppState: ObservableObject {

    let updateController: UpdateController

    /// The app-level shared LLM service. Created once at launch and injected into
    /// any tool that needs a model (e.g. Process Insight). One Source of Truth for LLM
    /// config; also backs the AI Models settings page.
    let llm: LLMService

    /// The tools the user has added, created and running, in catalog order.
    /// A tool that isn't added has no instance at all — nothing of it runs.
    @Published private(set) var tools: [any XToolModule] = []

    private let selectionStore = ToolSelection(knownIDs: ToolRegistry.all.map(\.info.id))

    @Published var selection: SidebarItem {
        didSet {
            guard oldValue != selection else { return }
            if case .tool(let id) = selection { Analytics.trackToolOpened(id) }
            updateVisiblePage()
        }
    }

    /// Whether the XTools window is really on screen: ordered in, not minimised, not fully covered,
    /// display awake, login session active. Set by `MainWindowController`. Pages' auto-refresh
    /// (`refreshWhileOnScreen`) and tools' `pageVisibilityChanged` follow it.
    @Published private(set) var mainWindowOnScreen = false

    /// The tool whose page is on screen right now, if any (last value told to the tools).
    private var visibleToolID: String?

    func setMainWindowOnScreen(_ onScreen: Bool) {
        guard onScreen != mainWindowOnScreen else { return }
        mainWindowOnScreen = onScreen
        updateVisiblePage()
    }

    /// ```
    /// 正在显示的工具 = 如果 窗口在屏幕上 并且 侧边栏选中的是某个工具：那个工具；否则：没有
    /// 如果 跟上次不一样：先告诉上次那个工具「页面不显示了」，再告诉新的工具「页面显示了」
    /// ```
    private func updateVisiblePage() {
        var now: String?
        if mainWindowOnScreen, case .tool(let id) = selection, isAdded(id) { now = id }
        guard now != visibleToolID else { return }
        let old = visibleToolID
        visibleToolID = now
        FileLog("AppState").debug("page on screen: \(old ?? "none") → \(now ?? "none")")
        if let old { tool(for: old)?.pageVisibilityChanged(false) }
        if let now { tool(for: now)?.pageVisibilityChanged(true) }
    }

    /// Bumped on an in-app language change so the SwiftUI tree re-reads every
    /// `NSLocalizedString`. The selection is store-backed, so it survives the rebuild.
    @Published private(set) var languageRevision = 0

    private var languageObserver: NSObjectProtocol?

    init(updateController: UpdateController) {
        self.updateController = updateController
        let llm = LLMService()
        self.llm = llm
        let added = Set(selectionStore.load())
        let tools = ToolRegistry.all
            .filter { added.contains($0.info.id) }
            .map { $0.make(ToolContext(llm: llm)) }
        // Default to the Dashboard overview; a launch override can pre-select a
        // tab (dev/screenshot affordance, inert in normal use). Accept it from
        // either `open … --args --tab <id>` (so screenshots go through `open`,
        // never a raw-binary/nohup launch) or the legacy `XTOOLS_TAB` env var.
        // `--tab dashboard` / `XTOOLS_TAB=dashboard` is honored explicitly.
        let launchTab = Self.launchArgument("--tab")
            ?? ProcessInfo.processInfo.environment["XTOOLS_TAB"]
        if launchTab == "dashboard" {
            self.selection = .dashboard
        } else if let launchTab, tools.contains(where: { $0.id == launchTab }) {
            self.selection = .tool(launchTab)
        } else {
            self.selection = .dashboard
        }

        // Start each added tool's app-lifetime background work.
        self.tools = tools
        tools.forEach { $0.activate() }
        FileLog("AppState").info("tools added: \(tools.map(\.id).joined(separator: ", "))")

        languageObserver = NotificationCenter.default.addObserver(
            forName: .xtoolsLanguageChanged, object: nil, queue: .main
        ) { [weak self] _ in
            self?.languageRevision &+= 1
        }
    }

    deinit {
        if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) }
    }

    func tool(for id: String) -> (any XToolModule)? {
        tools.first { $0.id == id }
    }

    func isAdded(_ id: String) -> Bool { tool(for: id) != nil }

    /// Add or remove a tool at runtime (Settings › Tools).
    ///
    /// ```
    /// 如果 添加：创建这个功能的对象 → activate() → 按目录顺序插进侧边栏
    /// 如果 移除：shutdown() 停掉它所有的后台工作 → 从列表里拿掉，对象随之释放
    ///           如果 正停在这个功能的页面上：跳回仪表盘
    /// ```
    func setAdded(_ id: String, _ added: Bool) {
        guard let entry = ToolRegistry.entry(for: id), added != isAdded(id) else { return }
        let order = selectionStore.set(id, enabled: added)
        if added {
            let tool = entry.make(ToolContext(llm: llm))
            var next = tools + [tool]
            next.sort { (order.firstIndex(of: $0.id) ?? .max) < (order.firstIndex(of: $1.id) ?? .max) }
            tools = next
            tool.activate()
        } else {
            if selection == .tool(id) { selection = .dashboard }
            tool(for: id)?.shutdown()
            tools.removeAll { $0.id == id }
        }
        Analytics.trackPreferenceChanged(key: "tool.\(id)", value: String(added))
        FileLog("AppState").info("tool \(id) \(added ? "added" : "removed")")
    }

    /// Tools split into their sidebar blocks, registry order preserved inside
    /// each. Empty groups drop out, so removing the last tool of a group can't
    /// leave a stray divider behind.
    var toolGroups: [(group: ToolGroup, tools: [any XToolModule])] {
        ToolGroup.allCases.compactMap { group in
            let members = tools.filter { $0.group == group }
            return members.isEmpty ? nil : (group, members)
        }
    }

    /// The value following a `--flag` in the process launch arguments (as passed
    /// by `open … --args --flag <value>`), or nil if absent.
    private static func launchArgument(_ flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        let value = args[i + 1]
        return value.hasPrefix("-") ? nil : value
    }

    /// Stop all tools' background work (called from `applicationWillTerminate`).
    func shutdown() {
        tools.forEach { $0.shutdown() }
    }
}
