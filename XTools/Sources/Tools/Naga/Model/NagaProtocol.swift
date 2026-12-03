import Foundation
import Carbon.HIToolbox

// The Razer Naga's on-board-memory protocol, ported from XTools-Win
// (`src-tauri/src/tools/razer_naga/protocol.rs` + `config.rs`).
//
// Why this exists: a side button's mapping is written into the mouse itself, so the
// mouse emits the chosen keystroke on its own. Nothing on the Mac has to intercept
// and rewrite keys — no global event tap sits in the path of every keystroke.
//
// Pure calculation only (no IOKit, no UI): this file is compiled straight into the
// unit-test bundle, see `project.yml`.

enum NagaModel {
    static let vendorID = 0x1532
    static let pidWired = 0x00E7
    static let pidWireless = 0x00E8
    static let supportedProductIDs: [Int] = [pidWired, pidWireless]
    static let displayName = "Razer Naga V3 Pro"

    /// The Razer control payload. On Windows the feature report is 91 bytes because
    /// the buffer carries a leading report-id byte; on macOS the report id is passed
    /// separately, so the bytes on the wire are exactly this payload.
    static let payloadLength = 90
    static let transactionID: UInt8 = 0x1F

    static let dpiMin: UInt16 = 100
    static let dpiMax: UInt16 = 35000
    static let maxProfiles: UInt8 = 5
    static let maxDpiStages = 5
}

enum NagaLink: Equatable {
    case wired, wireless24g

    init?(productID: Int) {
        switch productID {
        case NagaModel.pidWired: self = .wired
        case NagaModel.pidWireless: self = .wireless24g
        default: return nil
        }
    }
}

enum NagaChargingState: Equatable { case discharging, charging, full, unknown }

struct NagaBatteryInfo: Equatable {
    let percent: Int
    let charging: NagaChargingState
}

struct NagaDpi: Equatable {
    let x: UInt16
    let y: UInt16
}

struct NagaDpiStages: Equatable {
    let activeStage: Int
    let stages: [NagaDpi]
}

struct NagaProfileInfo: Equatable {
    let maxProfiles: UInt8
    let activeProfile: UInt8
    let availableProfiles: [UInt8]
}

enum NagaMouseButton: UInt8, CaseIterable, Equatable {
    case left = 0x01, right = 0x02, middle = 0x03, back = 0x04, forward = 0x05
    case scrollUp = 0x09, scrollDown = 0x0A
}

enum NagaDpiOp: UInt8, Equatable {
    case up = 0x01, down = 0x02, cycleUp = 0x06, cycleDown = 0x07
}

/// Modifier bits as the firmware stores them. The mouse reports GUI as the
/// Windows key — which macOS reads as ⌘ — and Alt as ⌥.
struct NagaModifiers: OptionSet, Equatable {
    let rawValue: UInt8
    static let control = NagaModifiers(rawValue: 0x01)
    static let shift   = NagaModifiers(rawValue: 0x02)
    static let option  = NagaModifiers(rawValue: 0x04)
    static let command = NagaModifiers(rawValue: 0x08)

    /// Firmware readback sets either the left (low nibble) or right (high nibble)
    /// bit for each modifier; fold both onto the left one.
    static func fromWire(_ mask: UInt8) -> NagaModifiers {
        var m = NagaModifiers()
        if mask & 0x11 != 0 { m.insert(.control) }
        if mask & 0x22 != 0 { m.insert(.shift) }
        if mask & 0x44 != 0 { m.insert(.option) }
        if mask & 0x88 != 0 { m.insert(.command) }
        return m
    }
}

/// What a button does, as stored in the mouse.
enum NagaHardwareAction: Equatable {
    case disabled
    case mouse(NagaMouseButton)
    /// `hidUsage` is a HID Keyboard/Keypad usage (page 0x07).
    case keyboard(hidUsage: UInt8, modifiers: NagaModifiers)
    case dpi(NagaDpiOp)
    case profile(UInt8)
    case media(usage: UInt16)
    case hypershift
    case raw(type: UInt8, data: [UInt8])

    /// (action type, data bytes) as written into a set-button request.
    var wire: (UInt8, [UInt8]) {
        switch self {
        case .disabled: return (0x00, [])
        case .mouse(let b): return (0x01, [b.rawValue])
        case .keyboard(let usage, let mods): return (0x02, [mods.rawValue, usage])
        case .dpi(let op): return (0x06, [op.rawValue])
        case .profile(let op): return (0x07, [op])
        case .media(let usage): return (0x0A, [UInt8(usage >> 8), UInt8(usage & 0xFF)])
        case .hypershift: return (0x0C, [0x01])
        case .raw(let type, let data): return (type, Array(data.prefix(5)))
        }
    }
}

struct NagaHardwareButton: Equatable, Identifiable {
    /// 1-based position on the side plate.
    let index: Int
    /// Firmware button id (0x50…0x55 on the 6-button plate).
    let buttonID: UInt8
    let action: NagaHardwareAction
    var id: UInt8 { buttonID }
}

struct NagaDeviceState: Equatable {
    let link: NagaLink
    let firmwareVersion: String?
    let battery: NagaBatteryInfo?
    let dpi: NagaDpi?
    let dpiStages: NagaDpiStages?
    let pollingRateHz: Int?
    let profileInfo: NagaProfileInfo?
    let buttons: [NagaHardwareButton]
}

/// The swappable side plate. The firmware has a different set of button ids for
/// each plate, so the app has to be told which one is fitted.
enum NagaPlateLayout: String, CaseIterable, Equatable {
    case twoButton = "two_button"
    case sixButton = "six_button"
    case twelveButton = "twelve_button"

    var buttonIDs: [UInt8] {
        switch self {
        case .twoButton: return [0x04, 0x05]
        case .sixButton: return [0x50, 0x51, 0x52, 0x53, 0x54, 0x55]
        case .twelveButton: return Array(0x40...0x4B)
        }
    }

    /// What the button does out of the box (the "restore defaults" target).
    func factoryDefault(_ buttonID: UInt8) -> NagaHardwareAction {
        switch self {
        case .twoButton:
            switch buttonID {
            case 0x04: return .mouse(.back)
            case 0x05: return .mouse(.forward)
            default: return .disabled
            }
        case .sixButton:
            let idx = UInt8((Int(buttonID) - 0x50).clamped(0, 5))
            return .keyboard(hidUsage: 0x1E + idx, modifiers: [])   // keys 1…6
        case .twelveButton:
            let idx = (Int(buttonID) - 0x40).clamped(0, 11)
            let usage: UInt8
            switch idx {
            case 10: usage = 0x2D                    // -
            case 11: usage = 0x2E                    // =
            default: usage = 0x1E + UInt8(idx)       // 1…0
            }
            return .keyboard(hidUsage: usage, modifiers: [])
        }
    }
}

/// Never let a write target the left/right/middle buttons — a mistake there makes
/// the mouse unusable to undo it.
func nagaIsWritableButton(_ id: UInt8) -> Bool {
    switch id {
    case 0x04, 0x05, 0x40...0x4B, 0x50...0x55: return true
    default: return false
    }
}

// MARK: - Report building / parsing

enum RazerReport {
    static let statusRequest: UInt8 = 0x00
    static let statusBusy: UInt8 = 0x01
    static let statusSuccess: UInt8 = 0x02
    static let statusFailure: UInt8 = 0x03
    static let statusTimeout: UInt8 = 0x04

    /// XOR of bytes 2…87.
    static func crc(_ payload: [UInt8]) -> UInt8 {
        payload[2...87].reduce(0, ^)
    }

    static func build(dataSize: UInt8, cmdClass: UInt8, cmdID: UInt8, args: [UInt8] = []) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: NagaModel.payloadLength)
        p[0] = statusRequest
        p[1] = NagaModel.transactionID
        p[5] = dataSize
        p[6] = cmdClass
        p[7] = cmdID
        let n = min(args.count, 80)
        p.replaceSubrange(8..<(8 + n), with: args.prefix(n))
        p[88] = crc(p)
        return p
    }

    /// A reply belongs to a request when transaction id, class and command match —
    /// Synapse (if running) can have its own traffic on the same interface.
    static func matches(request: [UInt8], reply: [UInt8]) -> Bool {
        guard request.count >= 8, reply.count >= 8 else { return false }
        return reply[1] == request[1] && reply[6] == request[6] && reply[7] == request[7]
    }

    static func battery() -> [UInt8] { build(dataSize: 0x02, cmdClass: 0x07, cmdID: 0x80) }
    static func charging() -> [UInt8] { build(dataSize: 0x02, cmdClass: 0x07, cmdID: 0x84) }
    static func firmware() -> [UInt8] { build(dataSize: 0x02, cmdClass: 0x00, cmdID: 0x81) }
    static func dpi() -> [UInt8] { build(dataSize: 0x07, cmdClass: 0x04, cmdID: 0x85, args: [0x00]) }
    static func dpiStages(profile: UInt8) -> [UInt8] {
        build(dataSize: 0x26, cmdClass: 0x04, cmdID: 0x86, args: [profile])
    }
    static func pollingRate() -> [UInt8] { build(dataSize: 0x01, cmdClass: 0x00, cmdID: 0x85) }
    static func setPollingRate(_ hz: Int) -> [UInt8]? {
        let code: UInt8
        switch hz {
        case 1000: code = 0x01
        case 500: code = 0x02
        case 125: code = 0x08
        default: return nil
        }
        return build(dataSize: 0x01, cmdClass: 0x00, cmdID: 0x05, args: [code])
    }
    static func profileList() -> [UInt8] { build(dataSize: 0x10, cmdClass: 0x05, cmdID: 0x81) }
    static func activeProfile() -> [UInt8] { build(dataSize: 0x01, cmdClass: 0x05, cmdID: 0x84) }
    static func createProfile(_ p: UInt8) -> [UInt8] { build(dataSize: 0x01, cmdClass: 0x05, cmdID: 0x02, args: [p]) }
    static func setActiveProfile(_ p: UInt8) -> [UInt8] { build(dataSize: 0x01, cmdClass: 0x05, cmdID: 0x04, args: [p]) }

    static func getButton(profile: UInt8, buttonID: UInt8, layer: UInt8 = 0) -> [UInt8] {
        build(dataSize: 0x0A, cmdClass: 0x02, cmdID: 0x8C, args: [profile, buttonID, layer])
    }

    static func setButton(profile: UInt8, buttonID: UInt8, layer: UInt8 = 0,
                          action: NagaHardwareAction) -> [UInt8] {
        let (type, data) = action.wire
        var args = [UInt8](repeating: 0, count: 10)
        args[0] = profile
        args[1] = buttonID
        args[2] = layer
        args[3] = type
        let n = min(data.count, 5)
        args[4] = UInt8(n)
        args.replaceSubrange(5..<(5 + n), with: data.prefix(n))
        return build(dataSize: 0x0A, cmdClass: 0x02, cmdID: 0x0C, args: args)
    }

    static func parseBatteryPercent(_ raw: UInt8) -> Int {
        min((Int(raw) * 100 + 127) / 255, 100)
    }

    static func parseFirmware(_ p: [UInt8]) -> String? {
        let major = p[8], minor = p[9]
        if major == 0 && minor == 0 { return nil }
        return String(format: "v%d.%02d", major, minor)
    }

    static func parseDpi(_ p: [UInt8]) -> NagaDpi? {
        let x = UInt16(p[9]) << 8 | UInt16(p[10])
        let y = UInt16(p[11]) << 8 | UInt16(p[12])
        return (x == 0 || y == 0) ? nil : NagaDpi(x: x, y: y)
    }

    static func parseDpiStages(_ p: [UInt8]) -> NagaDpiStages? {
        let rawCount = Int(p[10])
        guard rawCount > 0 else { return nil }
        var stages: [NagaDpi] = []
        for i in 0..<min(rawCount, NagaModel.maxDpiStages) {
            let off = 11 + i * 7
            let x = UInt16(p[off + 1]) << 8 | UInt16(p[off + 2])
            let y = UInt16(p[off + 3]) << 8 | UInt16(p[off + 4])
            if x != 0 && y != 0 { stages.append(NagaDpi(x: x, y: y)) }
        }
        guard !stages.isEmpty else { return nil }
        return NagaDpiStages(activeStage: Int(p[9]).clamped(1, stages.count), stages: stages)
    }

    static func parsePollingRate(_ p: [UInt8]) -> Int? {
        switch p[8] {
        case 0x01: return 1000
        case 0x02: return 500
        case 0x08: return 125
        default: return nil
        }
    }

    /// (max profiles, profiles that exist), or nil when the reply is empty.
    static func parseProfileList(_ p: [UInt8]) -> (UInt8, [UInt8])? {
        let maxProfiles = p[8]
        guard maxProfiles > 0 else { return nil }
        let count = min(max(Int(p[5]) - 1, 0), Int(maxProfiles), 15)
        var profiles: [UInt8] = []
        for v in p[9..<(9 + count)] where (1...NagaModel.maxProfiles).contains(v) && !profiles.contains(v) {
            profiles.append(v)
        }
        return (maxProfiles, profiles.sorted())
    }

    static func parseButtonAction(_ p: [UInt8]) -> NagaHardwareAction {
        let type = p[11]
        let len = min(Int(p[12]), 5)
        let data = Array(p[13..<18])
        switch type {
        case 0x00:
            return .disabled
        case 0x01:
            if let b = NagaMouseButton(rawValue: data[0]) { return .mouse(b) }
        case 0x02:
            // Factory defaults report len == 1 even though the modifier byte is at
            // [0] and the usage at [1]; always read both.
            return .keyboard(hidUsage: data[1], modifiers: .fromWire(data[0]))
        case 0x06 where len == 1:
            if let op = NagaDpiOp(rawValue: data[0]) { return .dpi(op) }
        case 0x07 where len == 1:
            return .profile(data[0])
        case 0x0A where len >= 2:
            return .media(usage: UInt16(data[0]) << 8 | UInt16(data[1]))
        case 0x0C:
            return .hypershift
        default:
            break
        }
        return .raw(type: type, data: Array(data.prefix(len)))
    }
}

// MARK: - macOS virtual keycode ⇄ HID usage

/// The mouse stores HID usages; a recorded shortcut arrives as a macOS virtual
/// keycode (`kVK_*`). Positional (ANSI) mapping, same as the hardware.
enum MacKeyHID {
    private static let pairs: [(Int, UInt8)] = [
        (kVK_ANSI_A, 0x04), (kVK_ANSI_B, 0x05), (kVK_ANSI_C, 0x06), (kVK_ANSI_D, 0x07),
        (kVK_ANSI_E, 0x08), (kVK_ANSI_F, 0x09), (kVK_ANSI_G, 0x0A), (kVK_ANSI_H, 0x0B),
        (kVK_ANSI_I, 0x0C), (kVK_ANSI_J, 0x0D), (kVK_ANSI_K, 0x0E), (kVK_ANSI_L, 0x0F),
        (kVK_ANSI_M, 0x10), (kVK_ANSI_N, 0x11), (kVK_ANSI_O, 0x12), (kVK_ANSI_P, 0x13),
        (kVK_ANSI_Q, 0x14), (kVK_ANSI_R, 0x15), (kVK_ANSI_S, 0x16), (kVK_ANSI_T, 0x17),
        (kVK_ANSI_U, 0x18), (kVK_ANSI_V, 0x19), (kVK_ANSI_W, 0x1A), (kVK_ANSI_X, 0x1B),
        (kVK_ANSI_Y, 0x1C), (kVK_ANSI_Z, 0x1D),
        (kVK_ANSI_1, 0x1E), (kVK_ANSI_2, 0x1F), (kVK_ANSI_3, 0x20), (kVK_ANSI_4, 0x21),
        (kVK_ANSI_5, 0x22), (kVK_ANSI_6, 0x23), (kVK_ANSI_7, 0x24), (kVK_ANSI_8, 0x25),
        (kVK_ANSI_9, 0x26), (kVK_ANSI_0, 0x27),
        (kVK_Return, 0x28), (kVK_Escape, 0x29), (kVK_Delete, 0x2A), (kVK_Tab, 0x2B),
        (kVK_Space, 0x2C), (kVK_ANSI_Minus, 0x2D), (kVK_ANSI_Equal, 0x2E),
        (kVK_ANSI_LeftBracket, 0x2F), (kVK_ANSI_RightBracket, 0x30), (kVK_ANSI_Backslash, 0x31),
        (kVK_ANSI_Semicolon, 0x33), (kVK_ANSI_Quote, 0x34), (kVK_ANSI_Grave, 0x35),
        (kVK_ANSI_Comma, 0x36), (kVK_ANSI_Period, 0x37), (kVK_ANSI_Slash, 0x38),
        (kVK_CapsLock, 0x39),
        (kVK_F1, 0x3A), (kVK_F2, 0x3B), (kVK_F3, 0x3C), (kVK_F4, 0x3D), (kVK_F5, 0x3E),
        (kVK_F6, 0x3F), (kVK_F7, 0x40), (kVK_F8, 0x41), (kVK_F9, 0x42), (kVK_F10, 0x43),
        (kVK_F11, 0x44), (kVK_F12, 0x45),
        (kVK_Help, 0x49), (kVK_Home, 0x4A), (kVK_PageUp, 0x4B), (kVK_ForwardDelete, 0x4C),
        (kVK_End, 0x4D), (kVK_PageDown, 0x4E),
        (kVK_RightArrow, 0x4F), (kVK_LeftArrow, 0x50), (kVK_DownArrow, 0x51), (kVK_UpArrow, 0x52),
        (kVK_ANSI_KeypadClear, 0x53), (kVK_ANSI_KeypadDivide, 0x54), (kVK_ANSI_KeypadMultiply, 0x55),
        (kVK_ANSI_KeypadMinus, 0x56), (kVK_ANSI_KeypadPlus, 0x57), (kVK_ANSI_KeypadEnter, 0x58),
        (kVK_ANSI_Keypad1, 0x59), (kVK_ANSI_Keypad2, 0x5A), (kVK_ANSI_Keypad3, 0x5B),
        (kVK_ANSI_Keypad4, 0x5C), (kVK_ANSI_Keypad5, 0x5D), (kVK_ANSI_Keypad6, 0x5E),
        (kVK_ANSI_Keypad7, 0x5F), (kVK_ANSI_Keypad8, 0x60), (kVK_ANSI_Keypad9, 0x61),
        (kVK_ANSI_Keypad0, 0x62), (kVK_ANSI_KeypadDecimal, 0x63), (kVK_ANSI_KeypadEquals, 0x67),
        (kVK_F13, 0x68), (kVK_F14, 0x69), (kVK_F15, 0x6A), (kVK_F16, 0x6B), (kVK_F17, 0x6C),
        (kVK_F18, 0x6D), (kVK_F19, 0x6E), (kVK_F20, 0x6F),
    ]

    static func hidUsage(forKeyCode code: Int) -> UInt8? {
        pairs.first { $0.0 == code }?.1
    }

    static func keyCode(forHIDUsage usage: UInt8) -> Int? {
        pairs.first { $0.1 == usage }?.0
    }
}

extension Comparable {
    fileprivate func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}
