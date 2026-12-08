import SwiftUI

/// The Naga tool: reads and writes the Razer Naga's side-button mappings in the
/// mouse's own on-board memory, over Razer's HID feature-report protocol (ported
/// from XTools-Win). Self-contained in `Sources/Tools/Naga/`.
///
/// Because the mapping lives in the mouse, the mouse sends the chosen keystroke
/// by itself — on this Mac, another computer, or with XTools quit. XTools does not
/// intercept or rewrite any keys, so it never sits in the system's keyboard path.
final class NagaTool: XToolModule {

    static let info = ToolInfo(id: "naga", titleKey: "tool.naga.title", symbol: "square.grid.3x3.fill", color: .green, group: .devices)

    let store = NagaStore()

    // The mapping lives in the mouse, so nothing needs to run for it to work: hotplug watching and
    // the battery poll only feed the page, and run only while the page is on screen.
    func pageVisibilityChanged(_ visible: Bool) { visible ? store.start() : store.stop() }
    func shutdown() { store.stop() }

    func makeRootView() -> AnyView { AnyView(NagaView(store: store)) }
}
