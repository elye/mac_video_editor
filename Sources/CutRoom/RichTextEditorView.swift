import AppKit
import SwiftUI
import CutRoomCore
import UniformTypeIdentifiers

struct RichTextSession: Identifiable {
    enum Target {
        case new
        case media(UUID)
        case clip(UUID)
    }

    let id = UUID()
    let target: Target
    let name: String
    let text: NSAttributedString
}

extension EditorStore {
    func newRichText() {
        let text = NSAttributedString(string: "Text", attributes: [
            .font: NSFont.systemFont(ofSize: 24),
            .foregroundColor: NSColor.white
        ])
        richTextSession = RichTextSession(target: .new, name: "Rich Text", text: text)
    }

    func openRichTextMedia(_ media: MediaItem) {
        do {
            let data = try RichTextDocument.load(from: URL(fileURLWithPath: media.path))
            richTextSession = RichTextSession(target: .media(media.id), name: media.name, text: try RichTextDocument.read(data))
        } catch { self.error = error.localizedDescription }
    }

    func openRichTextClip(_ clip: TextClip) {
        do {
            let text: NSAttributedString
            if let data = clip.richText {
                text = try RichTextDocument.read(data)
            } else {
                let font = NSFont(name: clip.fontName, size: 24) ?? NSFont.systemFont(ofSize: 24)
                let color: NSColor
                switch clip.color {
                case .white: color = .white
                case .yellow: color = .yellow
                case .black: color = .black
                }
                let paragraph = NSMutableParagraphStyle()
                switch clip.alignment {
                case .left: paragraph.alignment = .left
                case .center: paragraph.alignment = .center
                case .right: paragraph.alignment = .right
                case .justified: paragraph.alignment = .justified
                }
                paragraph.lineSpacing = clip.lineSpacing * 24
                text = NSAttributedString(string: clip.text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
            }
            richTextSession = RichTextSession(target: .clip(clip.id), name: "Text Clip", text: text)
        } catch { self.error = error.localizedDescription }
    }

    func addRichText(_ media: MediaItem, at time: Double) -> Bool {
        guard !locked, time.isFinite, media.kind == .richText else { return false }
        do {
            let data = try RichTextDocument.load(from: URL(fileURLWithPath: media.path))
            let text = try RichTextDocument.read(data)
            let start = max(0, time)
            guard project.clips.isEmpty || start < project.duration else {
                throw ProjectError.invalid("Choose a time before the end of the video to add text.")
            }
            var clip = TextClip(start: start, duration: project.clips.isEmpty ? 3 : min(3, project.duration - start))
            clip.resetAppearance()
            clip.clipAnimation = .noEffects
            clip.text = text.string
            clip.richText = data
            guard atomicEdit("Add rich text", { $0.textClips.append(clip) }) else { return false }
            selectText(clip.id, at: start)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
}

@MainActor
final class RichTextEditorModel: NSObject, ObservableObject, NSTextViewDelegate {
    let textView = NSTextView()
    let fontFamilies = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    @Published var error: String?
    @Published private(set) var fontFamily = ""

    init(text: NSAttributedString) {
        super.init()
        textView.isRichText = true
        textView.allowsUndo = true
        textView.importsGraphics = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.backgroundColor = NSColor(white: 0.4, alpha: 1)
        textView.textStorage?.setAttributedString(text)
        textView.delegate = self
        refreshFontFamily()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        refreshFontFamily()
    }

    func textDidChange(_ notification: Notification) {
        refreshFontFamily()
    }

    private func refreshFontFamily() {
        let selection = textView.selectedRange()
        guard let storage = textView.textStorage else { return }
        var families = Set<String>()
        if selection.length > 0, NSMaxRange(selection) <= storage.length {
            storage.enumerateAttribute(.font, in: selection) { value, _, _ in
                if let font = value as? NSFont { families.insert(font.familyName ?? font.fontName) }
            }
        } else if let font = textView.typingAttributes[.font] as? NSFont {
            families.insert(font.familyName ?? font.fontName)
        } else if storage.length > 0, let font = storage.attribute(.font, at: min(selection.location, storage.length - 1), effectiveRange: nil) as? NSFont {
            families.insert(font.familyName ?? font.fontName)
        }
        let next = families.count == 1 ? families.first ?? "" : ""
        if fontFamily != next { fontFamily = next }
    }

    func setFontFamily(_ family: String) {
        let manager = NSFontManager.shared
        guard fontFamilies.contains(family),
              let members = manager.availableMembers(ofFontFamily: family),
              let name = members.first?.first as? String,
              let fallback = NSFont(name: name, size: 24) else {
            error = "The selected font family is unavailable."
            return
        }
        apply { attributes in
            let font = (attributes[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 24)
            let converted = manager.convert(font, toFamily: family)
            attributes[.font] = converted.familyName == family ? converted : fallback.withSize(font.pointSize)
        }
    }

    func toggleFont(_ trait: NSFontTraitMask) {
        apply { attributes in
            let font = (attributes[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 24)
            let manager = NSFontManager.shared
            attributes[.font] = manager.traits(of: font).contains(trait)
                ? manager.convert(font, toNotHaveTrait: trait) : manager.convert(font, toHaveTrait: trait)
        }
    }

    func toggle(_ key: NSAttributedString.Key, value: Int = 1) {
        apply { attributes in
            if (attributes[key] as? NSNumber)?.intValue == value { attributes.removeValue(forKey: key) }
            else { attributes[key] = value }
        }
    }

    func setColor(_ color: NSColor) {
        apply { $0[.foregroundColor] = color }
    }

    func setAlignment(_ alignment: NSTextAlignment) {
        applyParagraph { paragraph in
            paragraph.alignment = alignment
        }
    }

    func changeLineSpacing(_ amount: CGFloat) {
        applyParagraph { paragraph in
            paragraph.lineSpacing = max(0, min(48, paragraph.lineSpacing + amount))
        }
    }

    private func applyParagraph(_ change: (NSMutableParagraphStyle) -> Void) {
        let selection = textView.selectedRange()
        textView.setSelectedRange((textView.string as NSString).paragraphRange(for: selection))
        apply { attributes in
            let paragraph = (attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            change(paragraph)
            attributes[.paragraphStyle] = paragraph
        }
        textView.setSelectedRange(selection)
    }

    private func apply(_ change: (inout [NSAttributedString.Key: Any]) -> Void) {
        let range = textView.selectedRange()
        guard let storage = textView.textStorage else { return }
        if range.length == 0 {
            var attributes = textView.typingAttributes
            change(&attributes)
            textView.typingAttributes = attributes
        } else {
            guard textView.shouldChangeText(in: range, replacementString: nil) else { return }
            var runs: [([NSAttributedString.Key: Any], NSRange)] = []
            storage.enumerateAttributes(in: range) { attributes, subrange, _ in runs.append((attributes, subrange)) }
            storage.beginEditing()
            for (var attributes, subrange) in runs {
                change(&attributes)
                storage.setAttributes(attributes, range: subrange)
            }
            storage.endEditing()
            textView.didChangeText()
        }
        refreshFontFamily()
        textView.window?.makeFirstResponder(textView)
    }

    func data() throws -> Data {
        guard let storage = textView.textStorage else { throw ProjectError.invalid("Cannot read the rich-text editor.") }
        return try RichTextDocument.write(storage)
    }
}

struct RichTextEditorView: View {
    @ObservedObject var editor: EditorStore
    let session: RichTextSession
    @StateObject private var model: RichTextEditorModel
    @State private var name: String
    @Environment(\.dismiss) private var dismiss

    init(editor: EditorStore, session: RichTextSession) {
        self.editor = editor
        self.session = session
        _model = StateObject(wrappedValue: RichTextEditorModel(text: session.text))
        _name = State(initialValue: session.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rich Text").font(.title2)
            if case .clip = session.target {} else {
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            }
            HStack {
                Menu {
                    ForEach(model.fontFamilies, id: \.self) { family in
                        Button(family) { model.setFontFamily(family) }
                    }
                } label: {
                    Label(model.fontFamily.isEmpty ? "Font" : model.fontFamily, systemImage: "textformat")
                        .lineLimit(1).frame(width: 135, alignment: .leading)
                }
                .help("Choose a font family for the selection.")
                .accessibilityLabel("Font family")
                Button("Bold") { model.toggleFont(.boldFontMask) }
                Button("Italic") { model.toggleFont(.italicFontMask) }
                Button("Underline") { model.toggle(.underlineStyle) }
                Button("Strike") { model.toggle(.strikethroughStyle) }
            }
            HStack {
                Button("Subscript") { model.toggle(.superscript, value: -1) }
                Button("Superscript") { model.toggle(.superscript) }
                Button("Fonts…") {
                    model.textView.window?.makeFirstResponder(model.textView)
                    NSFontManager.shared.orderFrontFontPanel(nil)
                }
            }
            HStack {
                Button("Left") { model.setAlignment(.left) }
                Button("Center") { model.setAlignment(.center) }
                Button("Right") { model.setAlignment(.right) }
                Button("Justified") { model.setAlignment(.justified) }
            }
            HStack {
                Button("Line Spacing −") { model.changeLineSpacing(-2) }
                Button("Line Spacing +") { model.changeLineSpacing(2) }
                Menu("Color") {
                    Button("White") { model.setColor(.white) }
                    Button("Black") { model.setColor(.black) }
                    Button("Yellow") { model.setColor(.yellow) }
                    Button("Red") { model.setColor(.red) }
                    Button("Blue") { model.setColor(.blue) }
                    Button("Green") { model.setColor(.green) }
                }
            }
            RichTextSurface(textView: model.textView)
                .frame(minWidth: 460, idealWidth: 560, minHeight: 280)
                .border(Color.secondary.opacity(0.35))
            Text("Select text to format it. Up to 512 UTF-16 text units; attachments are not supported.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Export RTF…") { export() }
                Spacer()
                Button("Cancel") { dismiss() }
                Button(saveTitle) { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .alert("Unable to save rich text", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var saveTitle: String {
        if case .clip = session.target { return "Save Clip" }
        return "Save to Media"
    }

    private func save() {
        do {
            try editor.saveRichText(model.data(), name: name, target: session.target)
            dismiss()
        } catch { model.error = error.localizedDescription }
    }

    private func export() {
        do {
            let data = try model.data()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.rtf]
            panel.nameFieldStringValue = name + ".rtf"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
        } catch { model.error = error.localizedDescription }
    }
}

struct RichTextSurface: NSViewRepresentable {
    let textView: NSTextView

    final class ScrollView: NSScrollView {
        override func tile() {
            super.tile()
            guard let textView = documentView as? NSTextView else { return }
            let width = contentSize.width
            guard width > 0, abs(textView.frame.width - width) > 0.5 else { return }
            textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
        }
    }

    func makeNSView(context: Context) -> ScrollView {
        let scroll = ScrollView()
        scroll.hasVerticalScroller = true
        textView.frame = NSRect(x: 0, y: 0, width: 560, height: 280)
        textView.minSize = NSSize(width: 0, height: 280)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ view: ScrollView, context: Context) {}
}
