import SwiftUI

/// The Naga tool page: device status, on-board profile / polling rate, the side
/// plate's button mappings (read from and written to the mouse itself), and a
/// small window-local key test area.
struct NagaView: View {
    @ObservedObject var store: NagaStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                switch store.connection {
                case .searching:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("naga.searching")).foregroundStyle(.secondary)
                    }
                case .disconnected(let err):
                    disconnected(err)
                case .connected:
                    if let s = store.state {
                        deviceSection(s)
                        Divider()
                        buttonsSection(s)
                    }
                }
                messages
                Divider()
                keyTestSection
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear { store.startKeyTest() }
        .onDisappear { store.stopKeyTest(); store.cancelRecording() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.grid.3x3.fill").foregroundStyle(.green)
            Text(L("tool.naga.title")).font(.title2.bold())
            Spacer()
            if store.isBusy { ProgressView().controlSize(.small) }
            Button {
                store.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(L("naga.refresh"))
            .disabled(store.isBusy)
        }
    }

    private func disconnected(_ err: NagaError) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(Color.gray).frame(width: 8, height: 8)
                Text(err.message).font(.callout)
            }
            Text(L("naga.hint.supported")).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Device

    private func deviceSection(_ s: NagaDeviceState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(Color.green).frame(width: 8, height: 8)
                Text(NagaModel.displayName).font(.headline)
                Text(s.link == .wired ? L("naga.link.wired") : L("naga.link.wireless"))
                    .font(.caption).foregroundStyle(.secondary)
                if let fw = s.firmwareVersion {
                    Text(fw).font(.caption).foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 18) {
                if let b = s.battery { stat(L("naga.battery"), batteryText(b)) }
                if let d = s.dpi { stat("DPI", d.x == d.y ? "\(d.x)" : "\(d.x)×\(d.y)") }
                if let st = s.dpiStages {
                    stat(L("naga.dpiStages"), st.stages.enumerated()
                        .map { i, d in i + 1 == st.activeStage ? "[\(d.x)]" : "\(d.x)" }
                        .joined(separator: " "))
                }
            }
            HStack(spacing: 18) {
                if let p = s.profileInfo {
                    Picker(L("naga.profile"), selection: Binding(
                        get: { p.activeProfile },
                        set: { store.setActiveProfile($0) }
                    )) {
                        ForEach(1...Int(NagaModel.maxProfiles), id: \.self) { n in
                            Text(p.availableProfiles.contains(UInt8(n)) ? "\(n)" : "\(n) +").tag(UInt8(n))
                        }
                    }
                    .frame(width: 150)
                }
                if let hz = s.pollingRateHz {
                    Picker(L("naga.polling"), selection: Binding(
                        get: { hz },
                        set: { store.setPollingRate($0) }
                    )) {
                        ForEach([125, 500, 1000], id: \.self) { Text("\($0) Hz").tag($0) }
                    }
                    .frame(width: 170)
                }
            }
            .disabled(store.isBusy)
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.callout, design: .rounded).weight(.medium))
        }
    }

    private func batteryText(_ b: NagaBatteryInfo) -> String {
        switch b.charging {
        case .charging: return "\(b.percent)% ⚡︎"
        case .full: return "\(b.percent)% ✓"
        default: return "\(b.percent)%"
        }
    }

    // MARK: Buttons

    private func buttonsSection(_ s: NagaDeviceState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("naga.mappings")).font(.headline)
                Spacer()
                Picker("", selection: $store.plateLayout) {
                    Text(L("naga.plate.two")).tag(NagaPlateLayout.twoButton)
                    Text(L("naga.plate.six")).tag(NagaPlateLayout.sixButton)
                    Text(L("naga.plate.twelve")).tag(NagaPlateLayout.twelveButton)
                }
                .labelsHidden()
                .frame(width: 120)
            }
            .padding(.bottom, 4)
            Text(L("naga.mappings.hint")).font(.caption).foregroundStyle(.secondary).padding(.bottom, 10)

            ForEach(s.buttons) { b in
                HStack(spacing: 12) {
                    Text("\(b.index)")
                        .font(.system(.callout, design: .rounded).weight(.bold))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.green.opacity(0.15)))
                    ShortcutRecorder(
                        current: NagaActionText.describe(b.action),
                        isRecording: store.recordingButtonID == b.buttonID,
                        onToggle: { store.toggleRecording(button: b.buttonID) }
                    )
                    .frame(width: 170)
                    Menu {
                        ForEach([NagaMouseButton.back, .forward, .middle], id: \.self) { mb in
                            Button(NagaActionText.mouseButton(mb)) { store.setAction(.mouse(mb), forButton: b.buttonID) }
                        }
                        Divider()
                        Button(L("naga.action.disabled")) { store.setAction(.disabled, forButton: b.buttonID) }
                        Button(L("naga.action.default")) {
                            store.setAction(store.plateLayout.factoryDefault(b.buttonID), forButton: b.buttonID)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 28)
                    Spacer()
                }
                .padding(.vertical, 7)
                Divider()
            }

            HStack {
                Spacer()
                Button(L("naga.resetAll")) { store.resetToFactoryDefaults() }
                    .buttonStyle(.borderless)
            }
            .padding(.top, 8)
        }
        .disabled(store.isBusy)
    }

    @ViewBuilder
    private var messages: some View {
        if let e = store.errorMessage {
            Label(e, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(.orange)
        } else if let m = store.statusMessage {
            Label(m, systemImage: "checkmark.circle.fill")
                .font(.callout).foregroundStyle(.green)
        }
    }

    // MARK: Key test

    private var keyTestSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("naga.test.title")).font(.headline)
                Spacer()
                Button(L("naga.clear")) { store.clearKeyTest() }
                    .buttonStyle(.borderless)
                    .disabled(store.testKeys.isEmpty)
            }
            if store.testKeys.isEmpty {
                Text(L("naga.test.hint")).font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(store.testKeys.prefix(10)) { k in
                    HStack {
                        Text(k.display).font(.system(.callout, design: .rounded).weight(.medium))
                        Spacer()
                        Text(k.time, style: .time).font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }
}
