import Foundation

/// How a hardware action reads in the UI, e.g. "⌃⌥→", "Mouse: Back", "DPI +".
enum NagaActionText {

    /// Menu order, like macOS menus: ⌃ ⌥ ⇧ ⌘.
    static func modifierGlyphs(_ m: NagaModifiers) -> String {
        var s = ""
        if m.contains(.control) { s += "⌃" }
        if m.contains(.option)  { s += "⌥" }
        if m.contains(.shift)   { s += "⇧" }
        if m.contains(.command) { s += "⌘" }
        return s
    }

    static func keyName(_ usage: UInt8) -> String { HIDKeyName.name(UInt32(usage)) }

    static func mouseButton(_ b: NagaMouseButton) -> String {
        switch b {
        case .left: return L("naga.mouse.left")
        case .right: return L("naga.mouse.right")
        case .middle: return L("naga.mouse.middle")
        case .back: return L("naga.mouse.back")
        case .forward: return L("naga.mouse.forward")
        case .scrollUp: return L("naga.mouse.scrollUp")
        case .scrollDown: return L("naga.mouse.scrollDown")
        }
    }

    static func describe(_ a: NagaHardwareAction) -> String {
        switch a {
        case .disabled: return L("naga.action.disabled")
        case .keyboard(let usage, let mods): return modifierGlyphs(mods) + keyName(usage)
        case .mouse(let b): return mouseButton(b)
        case .dpi(let op):
            switch op {
            case .up: return "DPI +"
            case .down: return "DPI −"
            case .cycleUp: return "DPI ↻ +"
            case .cycleDown: return "DPI ↻ −"
            }
        case .profile(let op): return String(format: L("naga.action.profile"), op)
        case .media(let usage): return String(format: L("naga.action.media"), String(format: "0x%04X", usage))
        case .hypershift: return "HyperShift"
        case .raw(let type, let data):
            return String(format: "raw 0x%02X ", type) + data.map { String(format: "%02X", $0) }.joined(separator: " ")
        }
    }
}
