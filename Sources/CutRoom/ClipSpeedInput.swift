import SwiftUI
import CutRoomCore

struct ClipSpeedInput: View {
    @Binding var speed: Double
    @State private var draft = ""

    private var parsed: Double? { ClipSpeed.parse(draft) }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text("Speed")
                Spacer()
                TextField("Custom speed", text: $draft)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 56)
                    .accessibilityLabel("Custom speed, 0.25 to 4 times")
                    .help("Enter a speed from 0.25 to 4 and press Return to apply.")
                    .onSubmit(apply)
                Text("×").foregroundStyle(.secondary).font(.system(size: 10)).lineLimit(1)
                    .frame(width: 22, alignment: .leading)
            }
            HStack(spacing: 8) {
                Picker("Preset", selection: $speed) {
                    ForEach(ClipSpeed.presets, id: \.self) { value in
                        Text("\(value.formatted())×").tag(value)
                    }
                    if !ClipSpeed.presets.contains(speed) {
                        Text("Custom").tag(speed)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 88)
                .accessibilityLabel("Speed preset")
                Slider(value: Binding(get: { min(4, max(0.25, speed)) }, set: { speed = ($0 * 100).rounded() / 100 }), in: 0.25...4)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Speed")
                    .accessibilityValue("\(speed.formatted()) times")
            }
            if parsed == nil {
                Text("Enter a complete decimal from 0.25 to 4 (use a decimal point).")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .onAppear { draft = String(speed) }
        .onChange(of: speed) { _, value in draft = String(value) }
    }

    private func apply() {
        guard let value = parsed else { return }
        speed = value
    }
}
