import SwiftUI

/// The Device Tree tool: everything attached to this Mac, and how it is attached.
///
/// Nothing here is specific to one machine. Each section is filled in by asking
/// the framework that owns that domain, and the physical nesting comes from the
/// IOKit registry, so a Mac with a dock, a Mac with a single keyboard, and a Mac
/// with nothing plugged in all render through the same code.
final class DeviceTreeTool: XToolModule {

    static let info = ToolInfo(id: "device-tree", titleKey: "tool.devicetree.title", symbol: "point.3.connected.trianglepath.dotted", color: .teal, group: .devices)

    let store = DeviceTreeStore()

    // No app-lifetime work: the store watches and scans only while the page is on screen.
    func pageVisibilityChanged(_ visible: Bool) { store.setPageVisible(visible) }
    func shutdown() { store.setPageVisible(false) }

    func makeRootView() -> AnyView { AnyView(DeviceTreeView(store: store)) }
}
