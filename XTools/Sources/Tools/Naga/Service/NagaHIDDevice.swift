import Foundation
import IOKit
import IOKit.hid

enum NagaError: Error, Equatable {
    case notFound
    /// A Razer device is attached, but not one whose protocol we know.
    case unsupported(productID: Int)
    case openFailed(IOReturn)
    case ioFailed(IOReturn)
    case offline
    case rejected
    case timedOut
    case invalid(String)

    var message: String {
        switch self {
        case .notFound: return L("naga.error.notFound")
        case .unsupported(let pid): return String(format: L("naga.error.unsupported"), String(format: "0x%04X", pid))
        case .openFailed(let r): return String(format: L("naga.error.openFailed"), String(format: "0x%08X", UInt32(bitPattern: r)))
        case .ioFailed(let r): return String(format: L("naga.error.ioFailed"), String(format: "0x%08X", UInt32(bitPattern: r)))
        case .offline: return L("naga.error.offline")
        case .rejected: return L("naga.error.rejected")
        case .timedOut: return L("naga.error.timedOut")
        case .invalid(let s): return s
        }
    }
}

/// One open connection to the Naga's Razer control interface, speaking 90-byte
/// feature reports. Ported from XTools-Win `hid_device.rs`.
///
/// Every call blocks (it polls for the mouse's reply), so it must only be used
/// from `NagaStore`'s background queue — never the main thread.
final class NagaHIDDevice {

    private static let log = FileLog("Naga.HID")

    let productID: Int
    private let device: IOHIDDevice

    private init(device: IOHIDDevice, productID: Int) {
        self.device = device
        self.productID = productID
    }

    deinit { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

    // MARK: Discovery

    private static func intProperty(_ d: IOHIDDevice, _ key: String) -> Int {
        (IOHIDDeviceGetProperty(d, key as CFString) as? NSNumber)?.intValue ?? 0
    }

    /// All Razer HID interfaces currently attached.
    private static func razerInterfaces() -> [IOHIDDevice] {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: NagaModel.vendorID] as CFDictionary)
        guard let set = IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> else { return [] }
        return Array(set)
    }

    /// Open the first interface of a supported Naga that answers a battery query.
    /// Wired is tried before the 2.4G dongle, like the Windows build.
    static func openActive() throws -> NagaHIDDevice {
        let all = razerInterfaces()
        let candidates = all
            .filter { NagaModel.supportedProductIDs.contains(intProperty($0, kIOHIDProductIDKey)) }
            .filter { intProperty($0, kIOHIDMaxFeatureReportSizeKey) >= NagaModel.payloadLength }
            .sorted { intProperty($0, kIOHIDProductIDKey) == NagaModel.pidWired
                      && intProperty($1, kIOHIDProductIDKey) != NagaModel.pidWired }

        if candidates.isEmpty {
            if let other = all.first.map({ intProperty($0, kIOHIDProductIDKey) }),
               !NagaModel.supportedProductIDs.contains(other) {
                throw NagaError.unsupported(productID: other)
            }
            throw NagaError.notFound
        }

        var lastError = NagaError.offline
        for d in candidates {
            let pid = intProperty(d, kIOHIDProductIDKey)
            let r = IOHIDDeviceOpen(d, IOOptionBits(kIOHIDOptionsTypeNone))
            guard r == kIOReturnSuccess else {
                log.info("open PID \(String(format: "0x%04X", pid)) failed: \(r)")
                lastError = .openFailed(r)
                continue
            }
            let dev = NagaHIDDevice(device: d, productID: pid)
            do {
                _ = try dev.exchange(RazerReport.battery())
                return dev
            } catch let e as NagaError {
                log.info("probe PID \(String(format: "0x%04X", pid)) skipped: \(e)")
                lastError = e
            }
        }
        throw lastError
    }

    // MARK: Transport

    /// Send one request and poll until the matching reply arrives.
    func exchange(_ request: [UInt8]) throws -> [UInt8] {
        let n = NagaModel.payloadLength
        for _ in 0..<10 {
            let w = request.withUnsafeBufferPointer {
                IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 0, $0.baseAddress!, n)
            }
            guard w == kIOReturnSuccess else { throw NagaError.ioFailed(w) }

            for _ in 0..<8 {
                usleep(5_000)
                var reply = [UInt8](repeating: 0, count: n)
                var len = CFIndex(n)
                let r = reply.withUnsafeMutableBufferPointer {
                    IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 0, $0.baseAddress!, &len)
                }
                guard r == kIOReturnSuccess else { throw NagaError.ioFailed(r) }
                guard len >= n, RazerReport.matches(request: request, reply: reply) else { continue }
                switch reply[0] {
                case RazerReport.statusSuccess: return reply
                case RazerReport.statusTimeout: throw NagaError.offline
                case RazerReport.statusFailure: throw NagaError.rejected
                default: continue   // busy / not ready yet
                }
            }
            usleep(8_000)
        }
        throw NagaError.timedOut
    }

    // MARK: Reads

    private func activeProfileSlot() -> UInt8 {
        guard let p = try? exchange(RazerReport.activeProfile()),
              (1...NagaModel.maxProfiles).contains(p[8]) else { return 1 }
        return p[8]
    }

    func readProfileInfo() -> NagaProfileInfo {
        var (maxProfiles, available) = (try? exchange(RazerReport.profileList()))
            .flatMap(RazerReport.parseProfileList) ?? (NagaModel.maxProfiles, [1])
        let active = activeProfileSlot()
        if !available.contains(active) { available.append(active); available.sort() }
        return NagaProfileInfo(maxProfiles: maxProfiles, activeProfile: active, availableProfiles: available)
    }

    func readButtons(profile: UInt8, layout: NagaPlateLayout) -> [NagaHardwareButton] {
        layout.buttonIDs.enumerated().map { idx, id in
            let action: NagaHardwareAction
            do {
                action = RazerReport.parseButtonAction(try exchange(RazerReport.getButton(profile: profile, buttonID: id)))
            } catch {
                Self.log.info("get_button(profile=\(profile), btn=\(String(format: "0x%02X", id))) failed: \(error)")
                action = layout.factoryDefault(id)
            }
            return NagaHardwareButton(index: idx + 1, buttonID: id, action: action)
        }
    }

    func readState(layout: NagaPlateLayout) throws -> NagaDeviceState {
        let bat = try exchange(RazerReport.battery())
        let percent = RazerReport.parseBatteryPercent(bat[9])
        let charging: NagaChargingState
        switch (try? exchange(RazerReport.charging()))?[9] {
        case 1: charging = percent >= 100 ? .full : .charging
        case 0: charging = .discharging
        default: charging = .unknown
        }
        let profileInfo = readProfileInfo()
        let active = profileInfo.activeProfile
        let stages = (try? exchange(RazerReport.dpiStages(profile: active))).flatMap(RazerReport.parseDpiStages)
            ?? (try? exchange(RazerReport.dpiStages(profile: 0))).flatMap(RazerReport.parseDpiStages)
        return NagaDeviceState(
            link: NagaLink(productID: productID) ?? .wired,
            firmwareVersion: (try? exchange(RazerReport.firmware())).flatMap(RazerReport.parseFirmware),
            battery: NagaBatteryInfo(percent: percent, charging: charging),
            dpi: (try? exchange(RazerReport.dpi())).flatMap(RazerReport.parseDpi),
            dpiStages: stages,
            pollingRateHz: (try? exchange(RazerReport.pollingRate())).flatMap(RazerReport.parsePollingRate),
            profileInfo: profileInfo,
            buttons: readButtons(profile: active, layout: layout)
        )
    }

    // MARK: Writes

    /// Write a button into the active on-board profile. When that profile is the
    /// one in use, also write the live slot (profile 0) so it takes effect now.
    @discardableResult
    func setButton(_ buttonID: UInt8, action: NagaHardwareAction) throws -> NagaHardwareAction {
        guard nagaIsWritableButton(buttonID) else {
            throw NagaError.invalid(String(format: "button 0x%02X is not writable", buttonID))
        }
        let profile = activeProfileSlot()
        _ = try exchange(RazerReport.setButton(profile: profile, buttonID: buttonID, action: action))
        _ = try? exchange(RazerReport.setButton(profile: 0, buttonID: buttonID, action: action))
        let readback = RazerReport.parseButtonAction(try exchange(RazerReport.getButton(profile: profile, buttonID: buttonID)))
        Self.log.info("button \(String(format: "0x%02X", buttonID)) on profile \(profile) → \(readback)")
        return readback
    }

    func setActiveProfile(_ profile: UInt8) throws {
        guard (1...NagaModel.maxProfiles).contains(profile) else {
            throw NagaError.invalid("invalid profile \(profile)")
        }
        let available = (try? exchange(RazerReport.profileList())).flatMap(RazerReport.parseProfileList)?.1 ?? [1]
        if !available.contains(profile) { _ = try exchange(RazerReport.createProfile(profile)) }
        _ = try exchange(RazerReport.setActiveProfile(profile))
    }

    func setPollingRate(_ hz: Int) throws {
        guard let req = RazerReport.setPollingRate(hz) else { throw NagaError.invalid("unsupported rate \(hz)") }
        _ = try exchange(req)
    }
}
