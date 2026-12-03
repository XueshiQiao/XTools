import XCTest
import Carbon.HIToolbox

/// The Razer on-board-memory protocol, ported from XTools-Win's `protocol.rs`
/// tests. One difference: on Windows the buffer starts with a report-id byte, on
/// macOS the 90-byte payload is the whole report, so every offset here is the
/// Windows offset minus one.
final class NagaProtocolTests: XCTestCase {

    private func payload() -> [UInt8] { [UInt8](repeating: 0, count: NagaModel.payloadLength) }

    func testBatteryRequestHasValidCRCAndMatchesItsReply() {
        let req = RazerReport.battery()
        XCTAssertEqual(req.count, 90)
        XCTAssertEqual(req[1], NagaModel.transactionID)
        XCTAssertEqual(req[5], 0x02)
        XCTAssertEqual(req[6], 0x07)
        XCTAssertEqual(req[7], 0x80)
        XCTAssertEqual(req[88], RazerReport.crc(req))
        XCTAssertTrue(RazerReport.matches(request: req, reply: req))
        XCTAssertFalse(RazerReport.matches(request: req, reply: RazerReport.firmware()))
    }

    func testParsesBatteryFirmwareAndDpi() {
        XCTAssertEqual(RazerReport.parseBatteryPercent(0), 0)
        XCTAssertEqual(RazerReport.parseBatteryPercent(128), 50)
        XCTAssertEqual(RazerReport.parseBatteryPercent(255), 100)

        var fw = payload(); fw[8] = 1; fw[9] = 1
        XCTAssertEqual(RazerReport.parseFirmware(fw), "v1.01")
        XCTAssertNil(RazerReport.parseFirmware(payload()))

        var dpi = payload(); dpi[9] = 0x04; dpi[10] = 0xB0; dpi[11] = 0x04; dpi[12] = 0xB0
        XCTAssertEqual(RazerReport.parseDpi(dpi), NagaDpi(x: 1200, y: 1200))
    }

    func testParsesButtonActionsIncludingFactoryKeyboardLengthOneQuirk() {
        var p = payload()
        // Factory default: type 02, len 01, mod 00, usage 0x1E ('1').
        p[11] = 0x02; p[12] = 0x01; p[13] = 0x00; p[14] = 0x1E
        XCTAssertEqual(RazerReport.parseButtonAction(p), .keyboard(hidUsage: 0x1E, modifiers: []))

        // Synapse-written Ctrl+W.
        p[12] = 0x02; p[13] = 0x01; p[14] = 0x1A
        XCTAssertEqual(RazerReport.parseButtonAction(p), .keyboard(hidUsage: 0x1A, modifiers: .control))

        // Right-hand modifier bits fold onto the same modifier.
        p[13] = 0x80
        XCTAssertEqual(RazerReport.parseButtonAction(p), .keyboard(hidUsage: 0x1A, modifiers: .command))

        // Mouse Back.
        p[11] = 0x01; p[12] = 0x01; p[13] = 0x04; p[14] = 0x00
        XCTAssertEqual(RazerReport.parseButtonAction(p), .mouse(.back))

        p[11] = 0x00
        XCTAssertEqual(RazerReport.parseButtonAction(p), .disabled)
    }

    func testEncodesSetButtonRequest() {
        let req = RazerReport.setButton(profile: 1, buttonID: 0x55,
                                        action: .keyboard(hidUsage: 0x1A, modifiers: [.control, .option]))
        XCTAssertEqual(req[5], 0x0A)
        XCTAssertEqual(req[6], 0x02)
        XCTAssertEqual(req[7], 0x0C)
        XCTAssertEqual(Array(req[8..<15]), [0x01, 0x55, 0x00, 0x02, 0x02, 0x05, 0x1A])
        XCTAssertEqual(req[88], RazerReport.crc(req))
    }

    func testWhatIsWrittenReadsBackTheSame() {
        let actions: [NagaHardwareAction] = [
            .disabled, .mouse(.forward), .keyboard(hidUsage: 0x50, modifiers: [.control, .command]),
            .dpi(.cycleUp), .media(usage: 0x00E9), .hypershift,
        ]
        for a in actions {
            let req = RazerReport.setButton(profile: 1, buttonID: 0x50, action: a)
            // A get-button reply carries [profile, id, layer, type, len, data…] at
            // the same offsets as the set request's args.
            XCTAssertEqual(RazerReport.parseButtonAction(req), a, "\(a)")
        }
    }

    func testDpiStagesProfileListAndPollingRate() {
        var st = payload()
        st[9] = 2; st[10] = 2
        st[11] = 1; st[12] = 0x03; st[13] = 0x20; st[14] = 0x03; st[15] = 0x20     // 800
        st[18] = 2; st[19] = 0x06; st[20] = 0x40; st[21] = 0x06; st[22] = 0x40     // 1600
        XCTAssertEqual(RazerReport.parseDpiStages(st),
                       NagaDpiStages(activeStage: 2, stages: [NagaDpi(x: 800, y: 800), NagaDpi(x: 1600, y: 1600)]))

        var prof = payload()
        prof[5] = 0x03; prof[8] = 0x05; prof[9] = 0x03; prof[10] = 0x01
        XCTAssertEqual(RazerReport.parseProfileList(prof)?.0, 5)
        XCTAssertEqual(RazerReport.parseProfileList(prof)?.1, [1, 3])

        var poll = payload()
        for (code, hz) in [(UInt8(0x01), 1000), (0x02, 500), (0x08, 125)] {
            poll[8] = code
            XCTAssertEqual(RazerReport.parsePollingRate(poll), hz)
        }
        XCTAssertNil(RazerReport.setPollingRate(250))
    }

    func testPlateLayoutsAndFactoryDefaults() {
        XCTAssertEqual(NagaPlateLayout.twoButton.buttonIDs, [0x04, 0x05])
        XCTAssertEqual(NagaPlateLayout.sixButton.buttonIDs, [0x50, 0x51, 0x52, 0x53, 0x54, 0x55])
        XCTAssertEqual(NagaPlateLayout.twelveButton.buttonIDs.count, 12)
        XCTAssertEqual(NagaPlateLayout.twoButton.factoryDefault(0x04), .mouse(.back))
        XCTAssertEqual(NagaPlateLayout.sixButton.factoryDefault(0x50), .keyboard(hidUsage: 0x1E, modifiers: []))
        XCTAssertEqual(NagaPlateLayout.sixButton.factoryDefault(0x55), .keyboard(hidUsage: 0x23, modifiers: []))
        XCTAssertEqual(NagaPlateLayout.twelveButton.factoryDefault(0x49), .keyboard(hidUsage: 0x27, modifiers: []))
        XCTAssertEqual(NagaPlateLayout.twelveButton.factoryDefault(0x4B), .keyboard(hidUsage: 0x2E, modifiers: []))
    }

    func testNeverWritesTheMainButtons() {
        for id: UInt8 in [0x01, 0x02, 0x03] { XCTAssertFalse(nagaIsWritableButton(id)) }
        for id: UInt8 in [0x04, 0x05, 0x40, 0x4B, 0x50, 0x55] { XCTAssertTrue(nagaIsWritableButton(id)) }
    }

    func testMacKeycodesMapToHIDUsages() {
        XCTAssertEqual(MacKeyHID.hidUsage(forKeyCode: kVK_ANSI_W), 0x1A)
        XCTAssertEqual(MacKeyHID.hidUsage(forKeyCode: kVK_ANSI_1), 0x1E)
        XCTAssertEqual(MacKeyHID.hidUsage(forKeyCode: kVK_ANSI_0), 0x27)
        XCTAssertEqual(MacKeyHID.hidUsage(forKeyCode: kVK_LeftArrow), 0x50)
        XCTAssertEqual(MacKeyHID.hidUsage(forKeyCode: kVK_F13), 0x68)
        XCTAssertEqual(MacKeyHID.hidUsage(forKeyCode: kVK_Space), 0x2C)
        XCTAssertNil(MacKeyHID.hidUsage(forKeyCode: kVK_Function))
        XCTAssertEqual(MacKeyHID.keyCode(forHIDUsage: 0x28), kVK_Return)
    }
}
