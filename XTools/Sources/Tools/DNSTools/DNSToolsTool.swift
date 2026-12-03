import SwiftUI

/// The DNS & hosts tool: shows the current DNS resolvers / search domains
/// (`scutil --dns`, read-only), flushes the DNS cache (root, via PrivilegedRunner),
/// and views / edits `/etc/hosts` (read free; saving is root and backs the file
/// up to `/etc/hosts.bak` first).
///
/// Self-contained in `Sources/Tools/DNSTools/`. On-demand reader + user-initiated
/// privileged actions, so no app-lifetime background work (no `activate()`).
final class DNSToolsTool: XToolModule {

    static let info = ToolInfo(id: "dns-tools", titleKey: "tool.dns.title", symbol: "network", color: .teal)

    private lazy var store = DNSToolsStore()

    func makeRootView() -> AnyView { AnyView(DNSToolsView(store: store)) }
}
