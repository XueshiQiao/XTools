import SwiftUI

/// System Doctor (`system-doctor`): read-only inspection tool for WindowServer CPU,
/// Mach port leak detection, full-screen high-layer overlay windows, and runaway
/// background orphan processes.
///
/// Strictly read-only by design: never terminates, signals, or restarts any process.
final class SystemDoctorTool: XToolModule {

    static let info = ToolInfo(id: "system-doctor", titleKey: "tool.sysdoc.title", symbol: "stethoscope", color: .mint)

    private let store = SystemDoctorStore()

    func activate() {
        store.startBackgroundSchedule()
    }

    func shutdown() {
        store.stopBackgroundSchedule()
    }

    func makeRootView() -> AnyView {
        AnyView(SystemDoctorView(store: store))
    }
}
