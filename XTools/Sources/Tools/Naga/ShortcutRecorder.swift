import SwiftUI

/// Click-to-record field for one side button. Shows what the mouse currently has
/// stored for the button; click it and press a combo to write a new one. The key
/// capture itself happens in `ShortcutCaptureTap`, which exists only while
/// recording. Click again or press Esc to cancel.
struct ShortcutRecorder: View {
    let current: String
    let isRecording: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            Text(isRecording ? L("naga.recorder.recording") : current)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 22)
                .foregroundStyle(isRecording ? Color.accentColor : .primary)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isRecording ? Color.accentColor.opacity(0.12)
                                          : Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isRecording ? Color.accentColor : Color(nsColor: .separatorColor),
                                lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(L("naga.recorder.help"))
    }
}
