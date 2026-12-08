import SwiftUI

/// Auto-refresh for a page: runs `action` every `seconds`, but only while the XTools window is
/// really on screen (`AppState.mainWindowOnScreen`).
///
/// ```
/// 页面出现时: 如果 窗口在屏幕上：马上刷新一次，然后每 seconds 秒刷新一次；否则：什么都不做
/// 窗口离开屏幕（关掉、最小化、被挡住、显示器睡了）: 停掉计时器
/// 窗口回到屏幕上: 马上刷新一次，再接着按间隔刷新
/// 页面消失（切到别的页面）: 停掉计时器
/// ```
///
/// Replaces the `Timer.publish(...).autoconnect()` + `.onReceive` pattern: closing the window only
/// orders it out, so the page stays mounted and such a timer kept firing with nobody looking.
private struct RefreshWhileOnScreen: ViewModifier {
    @EnvironmentObject private var appState: AppState
    @StateObject private var ticker = PageTicker()
    let seconds: TimeInterval
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { apply(onScreen: appState.mainWindowOnScreen) }
            .onDisappear { ticker.stop() }
            .onChange(of: appState.mainWindowOnScreen) { apply(onScreen: $0) }
    }

    private func apply(onScreen: Bool) {
        guard onScreen else { ticker.stop(); return }
        action()
        ticker.run(every: seconds, action)
    }
}

private final class PageTicker: ObservableObject {
    private var timer: Timer?

    func run(every seconds: TimeInterval, _ action: @escaping () -> Void) {
        stop()
        let t = Timer(timeInterval: seconds, repeats: true) { _ in action() }
        t.tolerance = seconds * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    deinit { timer?.invalidate() }
}

extension View {
    /// See `RefreshWhileOnScreen`.
    func refreshWhileOnScreen(every seconds: TimeInterval, _ action: @escaping () -> Void) -> some View {
        modifier(RefreshWhileOnScreen(seconds: seconds, action: action))
    }
}
