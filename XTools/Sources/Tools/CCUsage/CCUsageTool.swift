import SwiftUI

/// The CCUsage tool module: tracks daily and cumulative AI coding agent token usage
/// and cost (`ccusage daily --json --by-agent`).
final class CCUsageTool: XToolModule {
    static let info = ToolInfo(id: "ccusage", titleKey: "tool.ccusage.title", symbol: "chart.bar.xaxis", color: .orange, group: .liveActivity)

    let store = CCUsageStore()

    func activate() {
        store.startAutoUpdates()
    }

    func shutdown() {
        store.stopAutoUpdates()
    }

    func makeRootView() -> AnyView {
        AnyView(CCUsageView(store: store))
    }
}
