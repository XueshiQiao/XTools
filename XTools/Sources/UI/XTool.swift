import SwiftUI

/// A single XTools tool: one sidebar tab, one isolated `Sources/Tools/<Name>/`
/// folder. This is the contract every tool implements so the shell can list it,
/// route to it, and start its background work — the shell never needs to know a
/// tool's internals.
///
/// Add a new tool by: creating `Sources/Tools/<Name>/`, implementing this
/// protocol on a `<Name>Tool` class (with a `static let info`), and adding one
/// entry to `ToolRegistry`. The user then adds it in Settings › Tools.
///
/// Main-thread only by convention (like the rest of the SwiftUI/AppKit layer);
/// not actor-isolated so it composes with AppKit controllers on macOS 13.
/// Which sidebar block a tool sits in. Cases are listed in the order the blocks
/// appear, and each block is separated the way macOS System Settings separates
/// its groups — by a gap, with no header.
enum ToolGroup: CaseIterable {
    /// Tools you reach for while working in *another* app — they act on whatever
    /// you have selected, and their real UI is a popup, not this window.
    case selection
    /// "What is going on right this second" — something is making noise, something
    /// is stopping the Mac from sleeping. Short-lived answers you check and leave.
    case liveActivity
    /// Tools that inspect or manage this Mac. The default group.
    case system
    /// Long-lived things that outlive the window that started them: launchd items
    /// and tmux sessions.
    case background
    /// Tools that drive a specific piece of hardware plugged into it. These are
    /// only useful to someone who owns that device, so they read better set apart
    /// from the ones that apply to every Mac.
    case devices
}

/// Everything the shell needs to list a tool WITHOUT creating it: the settings
/// page shows every tool (added or not), but a tool that isn't added must never
/// be instantiated — its store, timers and system hooks don't exist at all.
struct ToolInfo {
    /// Stable, language-independent id — used for routing, persistence of the
    /// added-tools list, accessibility ids, and analytics. Never localize this.
    let id: String
    /// Key of the localized sidebar label (read through `L(_:)` at display time,
    /// so an in-app language change takes effect).
    let titleKey: String
    /// SF Symbol shown in the sidebar tile.
    let symbol: String
    /// Accent color of the sidebar tile.
    let color: Color
    /// Which sidebar block the tool belongs to.
    var group: ToolGroup = .system

    var title: String { L(titleKey) }
}

protocol XToolModule: AnyObject {
    /// Static description of the tool, readable without an instance.
    static var info: ToolInfo { get }

    /// Called once right after the tool is created — at launch for tools that are
    /// added, or when the user adds the tool in Settings. Start any app-lifetime
    /// background work here (e.g. the Launch Manager's Guardian reaper) so it runs
    /// even with the window closed. Default: no-op.
    func activate()

    /// Called at app termination, AND when the user removes the tool in Settings
    /// (the instance is released right after). Must stop every timer, observer
    /// and system callback the tool started — nothing may outlive it. Default: no-op.
    func shutdown()

    /// The tool's page went on screen (`true`) or off it (`false`). "On screen" = this tool is the
    /// selected sidebar item AND the XTools window is actually visible (not closed, minimised, fully
    /// covered, on a sleeping display or in an inactive login session) — see `AppState.updateVisiblePage`.
    ///
    /// The rule for every tool: work that only feeds the page (scans, polling, hardware watching)
    /// starts on `true` and stops on `false`. Only a tool whose job is NOT the page (ROG Keyboard
    /// keeping the profile in step, the Tmux hotkey, Guardian rules) keeps work running in `activate()`.
    /// Closing the window only orders it out, so a page's own `onDisappear` does not fire then —
    /// rely on this instead. Default: no-op.
    func pageVisibilityChanged(_ visible: Bool)

    /// The tool's root SwiftUI page. Built lazily when first shown; the tool
    /// owns its (stable) store, so rebuilding the view is cheap.
    func makeRootView() -> AnyView

    /// Extra window width this page needs beyond the shared default. Most tools are
    /// a single narrow column and return 0; a tool with an extra side panel (the
    /// process list's detail column) returns its width, and the shell grows the
    /// window by that much while this tool is selected, restoring it on the way out.
    var preferredExtraWidth: CGFloat { get }
}

extension XToolModule {
    var id: String { Self.info.id }
    var title: String { Self.info.title }
    var symbol: String { Self.info.symbol }
    var color: Color { Self.info.color }
    var group: ToolGroup { Self.info.group }

    func activate() {}
    func shutdown() {}
    func pageVisibilityChanged(_ visible: Bool) {}
    var preferredExtraWidth: CGFloat { 0 }
}

/// What the sidebar can select: the dashboard, a tool (by id), or one of the
/// built-in pages.
enum SidebarItem: Hashable {
    case dashboard
    case tool(String)
    case models
    case general
    case about

    /// Stable id stem for accessibility identifiers.
    var axID: String {
        switch self {
        case .dashboard:    return "dashboard"
        case .tool(let id): return "tool_\(id)"
        case .models:       return "models"
        case .general:      return "general"
        case .about:        return "about"
        }
    }
}
