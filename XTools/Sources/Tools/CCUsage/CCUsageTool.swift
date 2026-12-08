import SwiftUI

/// The CCUsage tool module: tracks daily and cumulative AI coding agent token usage
/// and cost (`ccusage daily --json --by-agent`).
final class CCUsageTool: XToolModule {
    static let info = ToolInfo(id: "ccusage", titleKey: "tool.ccusage.title", symbol: "chart.bar.xaxis", color: .orange, group: .liveActivity)

    let store = CCUsageStore()

    // No app-lifetime work: refreshing and the ccusage auto-update run only while the page is on
    // screen (the store tracks its view and window itself).

    func makeRootView() -> AnyView {
        AnyView(CCUsageView(store: store))
    }
}
