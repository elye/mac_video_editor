import SwiftUI
import CutRoomCore

struct ExportSettingsView: View {
    @ObservedObject var editor: EditorStore
    @State private var preset: ExportPreset? = .fullHD

    private var size: CGSize { editor.exportSettings.size(for: editor.project.format) }
    private var estimatedSize: String {
        let bytes = editor.exportSettings.estimatedBytes(duration: editor.project.duration, canvas: editor.project.format)
        guard bytes.isFinite, bytes >= 0, bytes < Double(Int64.max) else { return "Unavailable" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    private var valid: Bool { (try? editor.exportSettings.validate()) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(editor.exportSettings.format == .gif ? "Export GIF" : "Export Movie", systemImage: "square.and.arrow.up").font(.title2)
                Spacer()
                Text(timecode(editor.project.duration)).monospacedDigit().foregroundStyle(.secondary)
            }
            Form {
                Picker("Preset", selection: Binding(get: { preset }, set: { value in
                    preset = value
                    if let value { editor.exportSettings = value.settings }
                })) {
                    Text("Custom").tag(nil as ExportPreset?)
                    ForEach(ExportPreset.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                Picker("File format", selection: Binding(get: { editor.exportSettings.format }, set: { format in
                    editor.exportSettings.selectFormat(format)
                })) {
                    ForEach(ExportFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Divider()
                Picker("Aspect ratio", selection: $editor.exportSettings.aspect) {
                    ForEach(ExportAspect.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Resolution", selection: $editor.exportSettings.resolution) {
                    ForEach(editor.exportSettings.format.resolutions, id: \.self) { Text("\($0)\($0 == 2160 ? " / 4K" : "")").tag($0) }
                }
                Picker("Framing", selection: $editor.exportSettings.fillFrame) {
                    Text("Fit / Letterbox").tag(false)
                    Text("Fill / Crop").tag(true)
                }.pickerStyle(.segmented)
                Picker("Frame rate", selection: $editor.exportSettings.frameRate) {
                    ForEach(editor.exportSettings.format.frameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Divider()
                LabeledContent("Video bitrate") {
                    HStack {
                        Slider(value: Binding(get: { log2(min(100, max(0.25, editor.exportSettings.videoMbps))) }, set: { editor.exportSettings.videoMbps = max(0.25, (pow(2, $0) * 100).rounded() / 100) }), in: log2(0.25)...log2(100))
                            .labelsHidden().accessibilityLabel("Video bitrate").frame(minWidth: 80)
                        TextField("Mbps", value: $editor.exportSettings.videoMbps, format: .number.precision(.fractionLength(2)))
                            .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 70).multilineTextAlignment(.trailing).monospacedDigit()
                        Text("Mbps").foregroundStyle(.secondary).fixedSize()
                    }
                }.disabled(editor.exportSettings.format == .proRes || editor.exportSettings.format == .gif)
                Picker("Audio bitrate", selection: $editor.exportSettings.audioKbps) {
                    ForEach([64, 96, 128, 192, 256, 320], id: \.self) { Text("\($0) kbps / AAC").tag($0) }
                }.disabled(editor.exportSettings.format == .gif)
            }.formStyle(.columns)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(Int(size.width)) x \(Int(size.height))  /  \(editor.exportSettings.frameRate) fps  /  SDR").monospacedDigit()
                    if editor.exportSettings.format == .gif {
                        Text("Estimated size: Varies by content").fontWeight(.medium)
                        Text("GIF has no audio and supports up to 256 colors per frame.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Estimated size: \(estimatedSize)").fontWeight(.medium)
                        Text("Variable bitrate; actual size may differ.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(editor.exportSettings.format.fileExtension.uppercased()).font(.title3.monospaced()).foregroundStyle(studioAccent)
            }
            if editor.exportSettings.format == .gif {
                Label("Animated GIFs can become large; lower the resolution or frame rate for smaller files.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            } else if editor.exportSettings.format == .hevc || editor.exportSettings.format == .proRes {
                Label("H.264 MP4 has wider app compatibility.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            } else if editor.exportSettings.resolution > 1080 {
                Label("Upscaling does not restore missing source detail.", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack {
                Button("Cancel") { editor.showExportSettings = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(action: editor.chooseExportDestination) { Label("Export...", systemImage: "square.and.arrow.up") }
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(24).frame(width: 620, height: 590)
            .background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.dark).tint(studioAccent)
            .onAppear { preset = ExportPreset.allCases.first { $0.settings == editor.exportSettings } }
            .onChange(of: editor.exportSettings) { _, value in
                if let preset, preset.settings != value { self.preset = nil }
            }
    }
}