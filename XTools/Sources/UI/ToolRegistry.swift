import Foundation

/// App-level shared services handed to tools when they are created — preferred
/// over global singletons so `AppState` stays the single owner of both.
struct ToolContext {
    let llm: LLMService
}

/// One tool the app knows about: its static description plus how to build it.
/// Building is deferred — a tool the user hasn't added is never instantiated.
struct ToolEntry {
    let type: any XToolModule.Type
    let make: (ToolContext) -> any XToolModule

    var info: ToolInfo { type.info }

    init<T: XToolModule>(_ type: T.Type, make: @escaping (ToolContext) -> T) {
        self.type = type
        self.make = { make($0) }
    }
}

/// The catalog of every built-in tool. This is the ONE place that knows which
/// tools exist — adding a tool is a one-entry change here. Which of them actually
/// run is the user's choice (Settings › Tools, persisted by `ToolSelection`).
///
/// Order here = order in the sidebar and in Settings (above the built-in rows).
enum ToolRegistry {
    static let all: [ToolEntry] = [
        // .selection
        ToolEntry(PopBarTool.self) { _ in PopBarTool() },
        // .liveActivity
        ToolEntry(CCUsageTool.self) { _ in CCUsageTool() },
        ToolEntry(NowPlayingTool.self) { _ in NowPlayingTool() },
        ToolEntry(WakeLocksTool.self) { _ in WakeLocksTool() },
        // .system
        ToolEntry(SystemDoctorTool.self) { _ in SystemDoctorTool() },
        ToolEntry(PowerInsightsTool.self) { _ in PowerInsightsTool() },
        ToolEntry(DNSToolsTool.self) { _ in DNSToolsTool() },
        ToolEntry(DefaultAppsTool.self) { _ in DefaultAppsTool() },
        ToolEntry(PortsTool.self) { _ in PortsTool() },
        ToolEntry(ProcessesTool.self) { ProcessesTool(llm: $0.llm) },
        ToolEntry(MemoryTool.self) { _ in MemoryTool() },
        // .background
        ToolEntry(LaunchManagerTool.self) { _ in LaunchManagerTool() },
        ToolEntry(TmuxTool.self) { _ in TmuxTool() },
        // .devices
        ToolEntry(NagaTool.self) { _ in NagaTool() },
        ToolEntry(ROGKeyboardTool.self) { _ in ROGKeyboardTool() },
        ToolEntry(DeviceTreeTool.self) { _ in DeviceTreeTool() },
        // Add future tools here.
    ]

    static func entry(for id: String) -> ToolEntry? {
        all.first { $0.info.id == id }
    }
}
