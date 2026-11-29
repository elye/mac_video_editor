import SwiftUI
import CutRoomCore

struct PictureDurationInput: View {
    @ObservedObject var editor: EditorStore
    let clip: Clip
    @State private var draft = ""

    private var parsed: Double? {
        guard let value = Double(draft), value.isFinite, value >= 0.05 else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Duration (s)")
                Spacer()
                TextField("Picture duration in seconds", text: $draft)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 82)
                    .accessibilityLabel("Picture duration in seconds")
                    .onSubmit(apply)
                Button(action: apply) { Image(systemName: "checkmark") }
                    .disabled(parsed == nil).help("Apply picture duration").accessibilityLabel("Apply picture duration")
            }
            Text(parsed == nil ? "Enter at least 0.05 seconds using a decimal point." : "Press Return to apply. Framing animation stretches to fit.")
                .font(.caption).foregroundStyle(parsed == nil ? Color.orange : Color.secondary)
        }
        .onAppear { draft = String(clip.duration) }
        .onChange(of: clip.duration) { _, value in draft = String(value) }
    }

    private func apply() {
        guard let duration = parsed else { return }
        editor.setPictureDuration(clip.id, duration: duration)
    }
}
