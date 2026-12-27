import AppKit
import AVFoundation
import CoreImage
import CutRoomCore
import SwiftUI
import XCTest
@testable import CutRoom

final class TimelineKeyboardTests: XCTestCase {
    @MainActor
    func testRichTextSheetKeepsAlignmentWithinVisibleTextArea() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let editor = EditorStore(recoveryDirectory: directory)
        let session = RichTextSession(target: .new, name: "Test", text: NSAttributedString(string: "Text", attributes: [
            .font: NSFont.systemFont(ofSize: 24)
        ]))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: RichTextEditorView(editor: editor, session: session))
        window.contentView = host
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        func findTextView(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.string == "Text" { return text }
            return view.subviews.lazy.compactMap { findTextView($0) }.first
        }
        let field = try XCTUnwrap(findTextView(host))
        let scroll = try XCTUnwrap(field.enclosingScrollView)
        let container = try XCTUnwrap(field.textContainer)
        let layout = try XCTUnwrap(field.layoutManager)
        let scrollFrame = scroll.convert(scroll.bounds, to: host)
        XCTAssertGreaterThanOrEqual(scrollFrame.minX, host.bounds.minX)
        XCTAssertLessThanOrEqual(scrollFrame.maxX, host.bounds.maxX)
        XCTAssertEqual(field.bounds.width, scroll.contentSize.width, accuracy: 1)
        XCTAssertEqual(container.containerSize.width, scroll.contentSize.width, accuracy: 1)
        field.selectAll(nil)
        field.alignRight(nil)
        layout.ensureLayout(for: container)
        let right = layout.boundingRect(forGlyphRange: NSRange(location: 0, length: 4), in: container)
        XCTAssertLessThan(right.maxX, scroll.contentSize.width)
    }

    @MainActor
    func testRichTextAlignmentFitsVisibleEditorAtDifferentWidths() async throws {
        _ = NSApplication.shared
        let model = RichTextEditorModel(text: NSAttributedString(string: "Text", attributes: [
            .font: NSFont.systemFont(ofSize: 24)
        ]))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 240),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: RichTextSurface(textView: model.textView))
        window.contentView = host
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let field = model.textView
        let scroll = try XCTUnwrap(field.enclosingScrollView)
        let container = try XCTUnwrap(field.textContainer)
        let layout = try XCTUnwrap(field.layoutManager)
        func check(_ width: CGFloat) async throws {
            window.setContentSize(NSSize(width: width, height: 240))
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            field.selectAll(nil)
            field.insertText("Text", replacementRange: field.selectedRange())
            func inkX(_ alignment: NSTextAlignment) -> CGFloat {
                field.selectAll(nil)
                model.setAlignment(alignment)
                layout.ensureLayout(for: container)
                return layout.boundingRect(forGlyphRange: NSRange(location: 0, length: 4), in: container).midX
            }
            let left = inkX(.left), center = inkX(.center), right = inkX(.right)
            XCTAssertGreaterThan(center, left)
            XCTAssertGreaterThan(right, center)
            XCTAssertLessThan(right, scroll.contentSize.width)
            field.selectAll(nil)
            field.insertText(String(repeating: "A reasonably long sentence ", count: 8), replacementRange: field.selectedRange())
            window.layoutIfNeeded()
            field.setFrameSize(NSSize(width: scroll.contentSize.width * 2, height: field.frame.height))
            scroll.tile()
            XCTAssertEqual(field.bounds.width, scroll.contentSize.width, accuracy: 1)
            XCTAssertEqual(container.containerSize.width, field.bounds.width, accuracy: 1)
            for alignment in [NSTextAlignment.left, .center, .right] {
                field.setSelectedRange(NSRange(location: 0, length: field.string.utf16.count))
                model.setAlignment(alignment)
                layout.ensureLayout(for: container)
                let glyphs = layout.glyphRange(for: container)
                let bounds = layout.boundingRect(forGlyphRange: glyphs, in: container)
                XCTAssertLessThanOrEqual(bounds.maxX, scroll.contentSize.width)
                XCTAssertLessThanOrEqual(field.bounds.width, scroll.contentSize.width + 1)
            }
        }
        try await check(460)
        try await check(700)
    }

    @MainActor
    func testRichTextFontFamilyChangesSelectionAndTypingAttributes() throws {
        _ = NSApplication.shared
        let source = NSFont.systemFont(ofSize: 24)
        let model = RichTextEditorModel(text: NSAttributedString(string: "One two", attributes: [
            .font: source, .foregroundColor: NSColor.red, .underlineStyle: NSUnderlineStyle.single.rawValue
        ]))
        let family = try XCTUnwrap(model.fontFamilies.first {
            $0 != source.familyName && NSFontManager.shared.availableMembers(ofFontFamily: $0)?.isEmpty == false
        })
        let field = model.textView
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = field
        XCTAssertTrue(window.makeFirstResponder(field))
        field.setSelectedRange(NSRange(location: 0, length: 3))
        model.setFontFamily(family)
        let storage = try XCTUnwrap(field.textStorage)
        let changed = try XCTUnwrap(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        let unchanged = try XCTUnwrap(storage.attribute(.font, at: 4, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(changed.familyName, family)
        XCTAssertEqual(changed.pointSize, source.pointSize, accuracy: 0.1)
        XCTAssertEqual(unchanged, source)
        XCTAssertEqual(model.fontFamily, family)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .red)
        XCTAssertEqual(storage.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, NSUnderlineStyle.single.rawValue)
        let undo = try XCTUnwrap(field.undoManager)
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertEqual((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName, source.familyName)
        undo.redo()
        XCTAssertEqual((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName, family)
        let reopened = try RichTextDocument.read(model.data())
        XCTAssertEqual((reopened.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName, family)
        field.setSelectedRange(NSRange(location: 4, length: 0))
        model.setFontFamily(family)
        XCTAssertEqual((field.typingAttributes[.font] as? NSFont)?.familyName, family)
        field.insertText("X", replacementRange: field.selectedRange())
        XCTAssertEqual((storage.attribute(.font, at: 4, effectiveRange: nil) as? NSFont)?.familyName, family)
        XCTAssertNil(model.error)
        model.setFontFamily("A font family that does not exist")
        XCTAssertNotNil(model.error)
        XCTAssertEqual((storage.attribute(.font, at: 4, effectiveRange: nil) as? NSFont)?.familyName, family)
    }

    @MainActor
    func testRichTextEditorFormatsSelectionsAndTypesNewlines() throws {
        _ = NSApplication.shared
        let model = RichTextEditorModel(text: NSAttributedString(string: "One two", attributes: [
            .font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.white
        ]))
        let field = model.textView
        field.setSelectedRange(NSRange(location: 4, length: 3))
        model.toggleFont(.boldFontMask)
        model.toggleFont(.italicFontMask)
        model.toggle(.underlineStyle)
        model.toggle(.strikethroughStyle)
        model.toggle(.superscript)
        model.setColor(.red)
        model.setAlignment(.right)
        model.changeLineSpacing(4)
        let decoded = try RichTextDocument.read(model.data())
        let font = try XCTUnwrap(decoded.attribute(.font, at: 4, effectiveRange: nil) as? NSFont)
        let traits = NSFontManager.shared.traits(of: font)
        XCTAssertTrue(traits.contains(.boldFontMask))
        XCTAssertTrue(traits.contains(.italicFontMask))
        XCTAssertNotNil(decoded.attribute(.underlineStyle, at: 4, effectiveRange: nil))
        XCTAssertNotNil(decoded.attribute(.strikethroughStyle, at: 4, effectiveRange: nil))
        XCTAssertNotNil(decoded.attribute(.superscript, at: 4, effectiveRange: nil))
        XCTAssertEqual((decoded.attribute(.paragraphStyle, at: 4, effectiveRange: nil) as? NSParagraphStyle)?.alignment, .right)
        XCTAssertGreaterThan((decoded.attribute(.paragraphStyle, at: 4, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0, 0)
        field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
        field.insertText("\nNext", replacementRange: field.selectedRange())
        XCTAssertEqual(try RichTextDocument.read(model.data()).string, "One two\nNext")
    }

    @MainActor
    func testRichTextFormattingCanBeUndoneInEditor() throws {
        _ = NSApplication.shared
        let model = RichTextEditorModel(text: NSAttributedString(string: "Text", attributes: [
            .font: NSFont.systemFont(ofSize: 24)
        ]))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = model.textView
        XCTAssertTrue(window.makeFirstResponder(model.textView))
        model.textView.selectAll(nil)
        model.toggle(.underlineStyle)
        let undo = try XCTUnwrap(model.textView.undoManager)
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertNil(model.textView.textStorage?.attribute(.underlineStyle, at: 0, effectiveRange: nil))
        undo.redo()
        XCTAssertNotNil(model.textView.textStorage?.attribute(.underlineStyle, at: 0, effectiveRange: nil))
    }

    @MainActor
    func testRichTextMediaAndTimelineCopiesAreIndependent() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let editor = EditorStore(recoveryDirectory: directory)
        let first = try RichTextDocument.write(NSAttributedString(string: "First", attributes: [.font: NSFont.boldSystemFont(ofSize: 24)]))
        try editor.saveRichText(first, name: "Title", target: .new)
        let media = try XCTUnwrap(editor.project.media.first)
        XCTAssertEqual(media.kind, .richText)
        XCTAssertTrue(editor.addRichText(media, at: 0))
        let firstClip = try XCTUnwrap(editor.selectedText)
        XCTAssertTrue(editor.addRichText(media, at: 0))
        let secondClip = try XCTUnwrap(editor.selectedText)
        let changed = try RichTextDocument.write(NSAttributedString(string: "Changed"))
        try editor.saveRichText(changed, name: "Title", target: .media(media.id))
        XCTAssertEqual(editor.project.textClips.first(where: { $0.id == firstClip.id })?.text, "First")
        try editor.saveRichText(changed, name: "Clip", target: .clip(secondClip.id))
        XCTAssertEqual(editor.project.textClips.first(where: { $0.id == firstClip.id })?.text, "First")
        XCTAssertEqual(editor.project.textClips.first(where: { $0.id == secondClip.id })?.text, "Changed")
        editor.undo()
        XCTAssertEqual(editor.project.textClips.first(where: { $0.id == secondClip.id })?.text, "First")
        let package = directory.appendingPathComponent("film.cutroom")
        try ProjectStorage.save(editor.project, to: package)
        let reopened = try ProjectStorage.load(from: package)
        XCTAssertEqual(reopened.textClips, editor.project.textClips)
        XCTAssertEqual(try RichTextDocument.read(RichTextDocument.load(from: URL(fileURLWithPath: reopened.media[0].path))).string, "Changed")
    }

    @MainActor
    func testTextInspectorAcceptsReturnAsNewline() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let title = TextClip(start: 0, duration: 3)
        var project = Project()
        project.textClips = [title]
        let editor = EditorStore(recoveryDirectory: directory)
        editor.reset(project, url: nil)
        editor.selectText(title.id)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { editor.reset(Project(), url: nil); window.close() }
        let host = NSHostingView(rootView: InspectorView(editor: editor))
        window.contentView = host
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        func findTextView(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.isEditable { return text }
            return view.subviews.lazy.compactMap { findTextView($0) }.first
        }
        let field = try XCTUnwrap(findTextView(host))
        XCTAssertTrue(window.makeFirstResponder(field))
        field.selectAll(nil)
        field.insertText("First", replacementRange: field.selectedRange())
        try await Task.sleep(for: .milliseconds(50))
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: window.windowNumber, context: nil, characters: "\r",
                                                  charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        field.keyDown(with: enter)
        try await Task.sleep(for: .milliseconds(50))
        field.insertText("Second", replacementRange: field.selectedRange())
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(editor.selectedText?.text, "First\nSecond")
        XCTAssertNil(editor.error)
    }

    @MainActor
    func testSplitArtSharesRowAndKeyboardNavigation() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pictureURL = directory.appendingPathComponent("art.png")
        let bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
        let image = try XCTUnwrap(CIContext().createCGImage(CIImage(color: .red).cropped(to: bounds), from: bounds))
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: pictureURL)
        let media = try StillImage.importMedia(from: pictureURL)
        var art = OverlayClip(mediaID: media.id, sourceOut: 4)
        art.gifAnimation = GIFAnimation()
        var project = Project()
        project.media = [media]
        project.overlays = [art]
        let editor = EditorStore(recoveryDirectory: directory)
        editor.reset(project, url: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { editor.reset(Project(), url: nil); window.close() }
        let host = NSHostingView(rootView: CutRoom.TimelineView(editor: editor))
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        window.contentView = host
        window.layoutIfNeeded()
        editor.selectOverlay(art.id)
        editor.seek(2)
        editor.split()
        XCTAssertNil(editor.error)
        let right = try XCTUnwrap(editor.project.overlays.last)
        XCTAssertNotEqual(right.id, art.id)
        try await Task.sleep(for: .milliseconds(200))
        func findSurface(_ view: NSView) -> CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface? {
            if let surface = view as? CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface { return surface }
            return view.subviews.lazy.compactMap { findSurface($0) }.first
        }
        let surface = try XCTUnwrap(findSurface(host))
        let leftFrame = try XCTUnwrap(surface.clipFrames[.clip(.overlay(art.id))])
        let rightFrame = try XCTUnwrap(surface.clipFrames[.clip(.overlay(right.id))])
        XCTAssertEqual(leftFrame.minY, rightFrame.minY, accuracy: 0.5)
        XCTAssertEqual(leftFrame.maxX, rightFrame.minX, accuracy: 0.5)
        XCTAssertTrue(editor.selectAdjacentTimelineClip(.next, atEnd: false))
        XCTAssertEqual(editor.selectedOverlayID, right.id)
        XCTAssertTrue(editor.selectAdjacentTimelineClip(.previous, atEnd: true))
        XCTAssertEqual(editor.selectedOverlayID, art.id)
    }

    @MainActor
    func testFirstMouseDownSelectsWholeClipsAndDeleteWorksForEveryTrack() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let videoURL = directory.appendingPathComponent("video.mov")
        try await DemoMedia.create(at: videoURL, seconds: 2, width: 64, height: 64)
        let pictureURL = directory.appendingPathComponent("art.png")
        let bounds = CGRect(x: 0, y: 0, width: 16, height: 16)
        let pixels = try XCTUnwrap(CIContext().createCGImage(CIImage(color: .red).cropped(to: bounds), from: bounds))
        try XCTUnwrap(NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:])).write(to: pictureURL)
        let audioURL = directory.appendingPathComponent("audio.caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88_200))
        buffer.frameLength = 88_200
        try AVAudioFile(forWriting: audioURL, settings: format.settings).write(from: buffer)
        let videoMedia = MediaItem(name: "Video", path: videoURL.path, duration: 2, kind: .video)
        let artMedia = try StillImage.importMedia(from: pictureURL)
        let audioMedia = MediaItem(name: "Audio", path: audioURL.path, duration: 2, kind: .audio)
        let video = Clip(mediaID: videoMedia.id, sourceOut: 2)
        var art = OverlayClip(mediaID: artMedia.id, sourceOut: 2)
        art.gifAnimation = GIFAnimation()
        let text = TextClip(start: 0, duration: 2)
        let audio = AudioClip(mediaID: audioMedia.id, sourceOut: 2)
        var project = Project()
        project.media = [videoMedia, artMedia, audioMedia]
        project.clips = [video]; project.overlays = [art]; project.textClips = [text]; project.audio = [audio]
        let editor = EditorStore(recoveryDirectory: directory)
        editor.reset(project, url: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { editor.reset(Project(), url: nil); window.close() }
        let host = NSHostingView(rootView: CutRoom.TimelineView(editor: editor))
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        window.contentView = container
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        func findSurface(_ view: NSView) -> CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface? {
            if let surface = view as? CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface { return surface }
            return view.subviews.lazy.compactMap { findSurface($0) }.first
        }
        let surface = try XCTUnwrap(findSurface(host))
        let selections: [TimelineClipSelection] = [.video(video.id), .overlay(art.id), .text(text.id), .audio(audio.id), .overlay(art.id)]
        for (index, selection) in selections.enumerated() {
            editor.reset(project, url: nil)
            editor.selectedClipID = nil
            try await Task.sleep(for: .milliseconds(50))
            editor.playhead = 1
            let frame = try XCTUnwrap(surface.clipFrames[.clip(selection)])
            let point = NSPoint(x: frame.midX, y: frame.maxY - 8)
            let local = NSPoint(x: point.x, y: surface.isFlipped ? point.y : surface.bounds.height - point.y)
            let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: surface.convert(local, to: nil),
                                                       modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            _ = surface.handle(down)
            XCTAssertEqual(editor.navigableTimelineSelection, selection, "Select on the first press, including the Art body below its header")
            XCTAssertEqual(editor.playhead, 1, "Selection must not turn a drag into a seek")
            XCTAssertEqual([editor.selectedClipID, editor.selectedOverlayID, editor.selectedTextID, editor.selectedAudioID].compactMap { $0 }.count, 1)
            let code: UInt16 = index % 2 == 0 ? 51 : 117
            func deleteKey(repeated: Bool = false) throws -> NSEvent {
                try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, characters: "\u{7f}",
                                               charactersIgnoringModifiers: "\u{7f}", isARepeat: repeated, keyCode: code))
            }
            let textField = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
            container.addSubview(textField)
            XCTAssertTrue(window.makeFirstResponder(textField))
            XCTAssertNotNil(surface.handle(try deleteKey()), "Delete must edit an active text field, not remove a clip")
            XCTAssertEqual(editor.project, project)
            textField.removeFromSuperview()
            window.makeFirstResponder(nil)
            XCTAssertNil(surface.handle(try deleteKey(repeated: true)))
            XCTAssertEqual(editor.project, project, "Key repeats must not remove additional clips")
            XCTAssertNil(surface.handle(try deleteKey()))
            var expected = project
            switch selection {
            case .video: expected.clips = []
            case .overlay: expected.overlays = []
            case .text: expected.textClips = []
            case .audio: expected.audio = []
            }
            XCTAssertEqual(editor.project, expected, "Delete should remove only the selected clip")
            XCTAssertNil(editor.navigableTimelineSelection)
            editor.undo()
            XCTAssertEqual(editor.project, project)
            editor.redo()
            XCTAssertEqual(editor.project, expected)
        }
    }

    func testDeleteTransitionSelectsRightClipAtItsNewStart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let videoURL = directory.appendingPathComponent("source.mov")
        try await DemoMedia.create(at: videoURL, seconds: 2, width: 64, height: 64)
        let media = MediaItem(name: "Video", path: videoURL.path, duration: 2, kind: .video)
        let left = Clip(mediaID: media.id, sourceOut: 2)
        let right = Clip(mediaID: media.id, sourceOut: 2)
        let third = Clip(mediaID: media.id, sourceOut: 2)
        let transition = ClipTransition(from: left.id, to: right.id)
        let otherTransition = ClipTransition(from: right.id, to: third.id)

        let fixture = try await MainActor.run {
            _ = NSApplication.shared
            let editor = EditorStore(recoveryDirectory: directory)
            var project = Project()
            project.media = [media]
            project.clips = [left, right, third]
            project.transitions = [transition, otherTransition]
            editor.reset(project, url: nil)

            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 280),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            let host = NSHostingView(rootView: CutRoom.TimelineView(editor: editor))
            let container = NSView(frame: try XCTUnwrap(window.contentView).bounds)
            host.frame = container.bounds
            host.autoresizingMask = [.width, .height]
            container.addSubview(host)
            window.contentView = container
            window.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            @MainActor func findSurface(_ view: NSView) -> CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface? {
                if let surface = view as? CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface { return surface }
                for child in view.subviews {
                    if let surface = findSurface(child) { return surface }
                }
                return nil
            }
            return (editor, window, try XCTUnwrap(findSurface(host)))
        }
        let (editor, window, surface) = fixture
        func waitForPreview() async throws {
            for _ in 0..<300 {
                if await MainActor.run(body: { !editor.isBuilding }) { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("Preview did not finish")
        }
        try await waitForPreview()
        try await MainActor.run {
            XCTAssertNil(editor.error)
            editor.selectBoundary(after: left.id)
            XCTAssertEqual(editor.selectedTransition?.id, transition.id)
            XCTAssertEqual(editor.project.start(of: right.id), 1.5, accuracy: 0.001)
            @MainActor func key(_ code: UInt16, _ character: String, repeated: Bool = false) throws -> NSEvent {
                try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               characters: character, charactersIgnoringModifiers: character,
                                               isARepeat: repeated, keyCode: code))
            }
            let delete = try key(51, "\u{7f}")
            XCTAssertNil(surface.handle(try key(51, "\u{7f}", repeated: true)))
            XCTAssertEqual(editor.project.transitions.count, 2, "Key repeats must not delete transitions")
            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
            window.contentView?.addSubview(textView)
            XCTAssertTrue(window.makeFirstResponder(textView))
            XCTAssertNotNil(surface.handle(delete), "Delete must remain available while editing text")
            XCTAssertEqual(editor.project.transitions.count, 2)
            textView.removeFromSuperview()
            window.makeFirstResponder(nil)

            XCTAssertNil(surface.handle(delete))
            XCTAssertEqual(editor.project.transitions, [otherTransition])
            XCTAssertEqual(editor.selectedClipID, right.id)
            XCTAssertNil(editor.selectedBoundaryFrom)
            XCTAssertEqual(editor.playhead, 2, accuracy: 0.001, "Use the right clip's start after removing the overlap")
        }
        try await waitForPreview()
        try await MainActor.run {
            XCTAssertNil(editor.error)
            XCTAssertEqual(editor.player.currentTime().seconds, 2, accuracy: 0.02)
            editor.undo()
            XCTAssertEqual(editor.project.transitions, [transition, otherTransition], "Undo restores only the removed transition")
            editor.selectBoundary(after: left.id)
            let forwardDelete = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                                characters: "\u{f728}", charactersIgnoringModifiers: "\u{f728}",
                                                                isARepeat: false, keyCode: 117))
            XCTAssertNil(surface.handle(forwardDelete))
            XCTAssertEqual(editor.project.transitions, [otherTransition])
            XCTAssertEqual(editor.selectedClipID, right.id)
            XCTAssertEqual(editor.playhead, 2, accuracy: 0.001)
            editor.selectBoundary(after: left.id)
            XCTAssertNil(editor.selectedTransition)
            XCTAssertNotNil(surface.handle(forwardDelete), "A boundary without a transition must not consume Delete")
            XCTAssertEqual(editor.project.transitions, [otherTransition])
        }
        try await waitForPreview()
    }

    func testVerticalNavigationRemembersClipsAndScrollsOnlyWhenHidden() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            _ = NSApplication.shared
            let editor = EditorStore(recoveryDirectory: directory)
            let media = MediaItem(name: "Video", path: directory.appendingPathComponent("source.mov").path, duration: 30, kind: .video)
            let first = Clip(mediaID: media.id, sourceOut: 4)
            let second = Clip(mediaID: media.id, sourceOut: 10)
            let earlierText = TextClip(start: 0, duration: 1)
            let longText = TextClip(start: 2, duration: 8)
            var earlyAudio = AudioClip(mediaID: media.id, sourceOut: 2)
            earlyAudio.start = 1
            var nearbyAudio = AudioClip(mediaID: media.id, sourceOut: 2)
            nearbyAudio.start = 8
            var overlappingAudio = AudioClip(mediaID: media.id, sourceOut: 2)
            overlappingAudio.start = 8.5
            editor.edit("Vertical navigation") {
                $0.media = [media]
                $0.clips = [first, second]
                $0.textClips = [earlierText, longText]
                $0.audio = [earlyAudio, nearbyAudio, overlappingAudio]
            }
            editor.selectClip(second.id)

            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 280),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            let host = NSHostingView(rootView: CutRoom.TimelineView(editor: editor))
            let container = NSView(frame: try XCTUnwrap(window.contentView).bounds)
            host.frame = container.bounds
            host.autoresizingMask = [.width, .height]
            container.addSubview(host)
            window.contentView = container
            window.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))

            @MainActor func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
                if let result = view as? T { return result }
                for child in view.subviews {
                    if let result = find(type, in: child) { return result }
                }
                return nil
            }
            let surface = try XCTUnwrap(find(CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface.self, in: host))
            let scroll = try XCTUnwrap(find(NSScrollView.self, in: host))
            let clipFrame = try XCTUnwrap(surface.clipFrames[.clip(.video(second.id))])
                .intersection(CGRect(origin: .zero, size: surface.bounds.size))
            XCTAssertFalse(clipFrame.isEmpty)
            let point = NSPoint(x: clipFrame.midX, y: clipFrame.midY)
            let local = NSPoint(x: point.x, y: surface.isFlipped ? point.y : surface.bounds.height - point.y)
            let location = surface.convert(local, to: nil)
            let mouse = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [],
                                                         timestamp: 0, windowNumber: window.windowNumber,
                                                         context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            _ = surface.handle(mouse)
            @MainActor func key(_ code: UInt16, _ character: String) throws -> NSEvent {
                try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               characters: character, charactersIgnoringModifiers: character,
                                               isARepeat: false, keyCode: code))
            }
            let up = try key(126, "\u{f700}")
            let down = try key(125, "\u{f701}")
            let left = try key(123, "\u{f702}")
            var alerts = 0
            surface.boundaryAlert = { alerts += 1 }

            let originalPosition = scroll.contentView.bounds.origin
            XCTAssertNil(surface.handle(down))
            XCTAssertEqual(editor.selectedTextID, longText.id, "The overlapping title is closer than a title outside the video")
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            XCTAssertEqual(scroll.contentView.bounds.minX, originalPosition.x, accuracy: 0.5)
            XCTAssertEqual(scroll.contentView.bounds.minY, originalPosition.y, accuracy: 0.5, "A partially visible title must not scroll")
            XCTAssertNil(surface.handle(up))
            XCTAssertEqual(editor.selectedClipID, second.id, "Reversing direction returns to the previous clip")
            XCTAssertNil(surface.handle(down))
            XCTAssertEqual(editor.selectedTextID, longText.id)
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.selectedTextID, earlierText.id)
            XCTAssertNil(surface.handle(up))
            XCTAssertEqual(editor.selectedClipID, first.id, "Horizontal selection changes reset vertical history")
            XCTAssertNil(surface.handle(up))
            XCTAssertEqual(alerts, 1, "The top row alerts without changing selection")

            editor.selectText(longText.id, at: 8.5)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            let beforeHiddenClip = scroll.contentView.bounds.minX
            XCTAssertNil(surface.handle(down))
            XCTAssertEqual(editor.selectedAudioID, nearbyAudio.id, "The closest overlapping audio is selected on the next row")
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            XCTAssertGreaterThan(scroll.contentView.bounds.minX, beforeHiddenClip, "A horizontally hidden clip should be revealed")
            let beforeHiddenRow = scroll.contentView.bounds.minY
            XCTAssertNil(surface.handle(down))
            XCTAssertEqual(editor.selectedAudioID, overlappingAudio.id)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            XCTAssertGreaterThan(scroll.contentView.bounds.minY, beforeHiddenRow, "A hidden row should be revealed")
            XCTAssertNil(surface.handle(up))
            XCTAssertEqual(editor.selectedAudioID, nearbyAudio.id)
            XCTAssertNil(surface.handle(up))
            XCTAssertEqual(editor.selectedTextID, longText.id, "Returning through multiple rows restores each selection")

            let overlay = OverlayClip(mediaID: media.id, sourceOut: 10)
            editor.edit("Add overlay") { $0.overlays = [overlay] }
            editor.selectClip(first.id)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            XCTAssertNil(surface.handle(down))
            XCTAssertEqual(editor.selectedOverlayID, overlay.id)
            XCTAssertNil(surface.handle(down))
            XCTAssertEqual(editor.selectedTextID, earlierText.id)
            XCTAssertNil(surface.handle(up))
            XCTAssertEqual(editor.selectedOverlayID, overlay.id)

            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
            container.addSubview(textView)
            XCTAssertTrue(window.makeFirstResponder(textView))
            XCTAssertNotNil(surface.handle(up), "Arrow keys must remain available while editing text")
            XCTAssertEqual(editor.selectedOverlayID, overlay.id)
            textView.removeFromSuperview()
        }
    }

    func testBoundaryAlertsOnlyWhenClipEdgeIsVisible() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            _ = NSApplication.shared
            let editor = EditorStore(recoveryDirectory: directory)
            let media = MediaItem(name: "Video", path: directory.appendingPathComponent("source.mov").path, duration: 30, kind: .video)
            let first = Clip(mediaID: media.id, sourceOut: 2)
            let last = Clip(mediaID: media.id, sourceOut: 2)
            editor.edit("Test clips") { $0.media = [media]; $0.clips = [first, last] }
            editor.selectClip(first.id)

            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 270),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            let host = NSHostingView(rootView: CutRoom.TimelineView(editor: editor))
            let container = NSView(frame: window.contentView!.bounds)
            host.frame = container.bounds
            host.autoresizingMask = [.width, .height]
            container.addSubview(host)
            window.contentView = container
            window.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))

            @MainActor func findSurface(_ view: NSView) -> CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface? {
                if let surface = view as? CutRoom.TimelineView.TimelineKeyboardShortcuts.Surface { return surface }
                for child in view.subviews {
                    if let surface = findSurface(child) { return surface }
                }
                return nil
            }
            let surface = try XCTUnwrap(findSurface(host))
            @MainActor func findScrollView(_ view: NSView) -> NSScrollView? {
                if let scrollView = view as? NSScrollView { return scrollView }
                for child in view.subviews {
                    if let scrollView = findScrollView(child) { return scrollView }
                }
                return nil
            }
            let scrollView = try XCTUnwrap(findScrollView(host))
            let location = surface.convert(NSPoint(x: surface.bounds.midX, y: surface.bounds.midY), to: nil)
            let mouse = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [],
                                                         timestamp: 0, windowNumber: window.windowNumber,
                                                         context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            _ = surface.handle(mouse)
            var alerts = 0
            surface.boundaryAlert = { alerts += 1 }
            let right = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                       characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}",
                                                       isARepeat: false, keyCode: 124))
            let left = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                      characters: "\u{f702}", charactersIgnoringModifiers: "\u{f702}",
                                                      isARepeat: false, keyCode: 123))
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(alerts, 1, "The already-visible beginning should alert")
            alerts = 0
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedClipID, last.id)
            XCTAssertEqual(editor.playhead, 2, accuracy: 0.001)
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.playhead, 4, accuracy: 0.001)
            XCTAssertEqual(alerts, 0, "Moving to the end should not alert")
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 1, "The visible end should alert once the playhead is there")
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.selectedClipID, first.id)
            XCTAssertEqual(editor.playhead, 2, accuracy: 0.001, "Moving left selects the previous clip's end")
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedClipID, last.id)
            XCTAssertEqual(editor.playhead, 4, accuracy: 0.001, "Moving right from an end keeps the end")
            editor.seek(2)
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.selectedClipID, first.id)
            XCTAssertEqual(editor.playhead, 0, accuracy: 0.001, "Moving left from a start keeps the start")
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedClipID, last.id)
            XCTAssertEqual(editor.playhead, 2, accuracy: 0.001, "Moving right from a start keeps the start")
            editor.seek(3)
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.playhead, 2, accuracy: 0.001, "From inside a clip, left keeps the previous end behavior")
            editor.seek(1)
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.playhead, 2, accuracy: 0.001, "From inside a clip, right keeps the next start behavior")

            let longClip = Clip(mediaID: media.id, sourceOut: 29.237)
            editor.edit("Long clip") { $0.clips = [longClip] }
            editor.selectClip(longClip.id)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alerts = 0
            let startingX = scrollView.contentView.bounds.minX
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 0, "Revealing the hidden end should not alert")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let endingX = scrollView.contentView.bounds.minX
            XCTAssertGreaterThan(endingX, startingX, "Revealing the hidden end should scroll")
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 1, "The revealed end should alert on the next press")
            alerts = 0
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(alerts, 0, "Revealing the hidden beginning should not alert")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertLessThan(scrollView.contentView.bounds.minX, endingX, "Revealing the hidden beginning should scroll")
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(alerts, 1, "The revealed beginning should alert on the next press")

            editor.edit("Long previous clip") { $0.clips = [longClip, last] }
            editor.selectClip(last.id)
            editor.seek(editor.project.duration)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.selectedClipID, longClip.id)
            XCTAssertEqual(editor.playhead, longClip.duration, accuracy: 0.001)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let previousEndX = surface.timelineFrame.minX + editor.playhead * surface.pixelsPerSecond
            XCTAssertGreaterThanOrEqual(previousEndX, 0)
            XCTAssertLessThan(previousEndX, surface.bounds.width, "Selecting a long previous clip must show its end")
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedClipID, last.id)
            XCTAssertEqual(editor.playhead, editor.project.duration, accuracy: 0.001)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))

            scrollView.contentView.scroll(to: NSPoint(x: 84 + longClip.duration * surface.pixelsPerSecond - 300, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertNil(surface.handle(left))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let longPreviousEndX = surface.timelineFrame.minX + longClip.duration * surface.pixelsPerSecond
            XCTAssertEqual(editor.selectedClipID, longClip.id)
            XCTAssertEqual(longPreviousEndX, surface.bounds.width, accuracy: 1.5, "A long previous clip should show as much as possible from its end")

            let mediumClip = Clip(mediaID: media.id, sourceOut: 8)
            editor.edit("Hidden next clip") { $0.clips = [longClip, mediumClip] }
            editor.selectClip(longClip.id)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertGreaterThan(surface.timelineFrame.minX + longClip.duration * surface.pixelsPerSecond, surface.bounds.width)
            XCTAssertNil(surface.handle(right))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            var clipStart = surface.timelineFrame.minX + longClip.duration * surface.pixelsPerSecond
            var clipEnd = clipStart + mediumClip.duration * surface.pixelsPerSecond
            XCTAssertGreaterThanOrEqual(clipStart, -0.5, "A fully hidden next clip should be completely visible")
            XCTAssertLessThanOrEqual(clipEnd, surface.bounds.width + 0.5)
            XCTAssertEqual(editor.playhead, longClip.duration, accuracy: 0.001)

            editor.edit("Hidden previous clip") { $0.clips = [mediumClip, longClip] }
            editor.selectClip(longClip.id)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let farRight = scrollView.documentView!.bounds.width - scrollView.contentView.bounds.width
            scrollView.contentView.scroll(to: NSPoint(x: farRight, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertLessThan(surface.timelineFrame.minX + mediumClip.duration * surface.pixelsPerSecond, 0)
            XCTAssertNil(surface.handle(left))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            clipStart = surface.timelineFrame.minX
            clipEnd = clipStart + mediumClip.duration * surface.pixelsPerSecond
            XCTAssertGreaterThanOrEqual(clipStart, -0.5, "A fully hidden previous clip should be completely visible")
            XCTAssertLessThanOrEqual(clipEnd, surface.bounds.width + 0.5)
            XCTAssertEqual(editor.playhead, 0, accuracy: 0.001)

            let earlierClip = Clip(mediaID: media.id, sourceOut: 10)
            editor.edit("Hidden middle clip") { $0.clips = [earlierClip, mediumClip, longClip] }
            editor.selectClip(longClip.id)
            editor.seek(editor.project.duration)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let rightEdge = scrollView.documentView!.bounds.width - scrollView.contentView.bounds.width
            scrollView.contentView.scroll(to: NSPoint(x: rightEdge, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertLessThan(surface.timelineFrame.minX + (earlierClip.duration + mediumClip.duration) * surface.pixelsPerSecond, 0)
            XCTAssertNil(surface.handle(left))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            clipStart = surface.timelineFrame.minX + earlierClip.duration * surface.pixelsPerSecond
            clipEnd = clipStart + mediumClip.duration * surface.pixelsPerSecond
            XCTAssertEqual(editor.selectedClipID, mediumClip.id)
            XCTAssertEqual(editor.playhead, earlierClip.duration + mediumClip.duration, accuracy: 0.001)
            XCTAssertEqual(clipStart, 0, accuracy: 0.5, "The selected clip should start at the viewport's left edge, hiding the earlier clip")
            XCTAssertLessThanOrEqual(clipEnd, surface.bounds.width + 0.5)

            editor.selectClip(longClip.id)
            editor.seek(editor.project.duration)
            let partlyHiddenPosition = earlierClip.duration * surface.pixelsPerSecond
                + mediumClip.duration * surface.pixelsPerSecond + 84 - 300
            scrollView.contentView.scroll(to: NSPoint(x: partlyHiddenPosition, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            clipStart = surface.timelineFrame.minX + earlierClip.duration * surface.pixelsPerSecond
            clipEnd = clipStart + mediumClip.duration * surface.pixelsPerSecond
            XCTAssertLessThan(clipStart, 0)
            XCTAssertGreaterThan(clipEnd, 0)
            XCTAssertNil(surface.handle(left))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            clipStart = surface.timelineFrame.minX + earlierClip.duration * surface.pixelsPerSecond
            clipEnd = clipStart + mediumClip.duration * surface.pixelsPerSecond
            XCTAssertEqual(editor.selectedClipID, mediumClip.id)
            XCTAssertEqual(clipStart, 0, accuracy: 0.5, "A partly hidden previous clip should be fully revealed")
            XCTAssertLessThanOrEqual(clipEnd, surface.bounds.width + 0.5)

            let otherLongClip = Clip(mediaID: media.id, sourceOut: 25)
            editor.edit("Hidden long clip") { $0.clips = [longClip, otherLongClip] }
            editor.selectClip(longClip.id)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertNil(surface.handle(right))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            clipStart = surface.timelineFrame.minX + longClip.duration * surface.pixelsPerSecond
            XCTAssertGreaterThanOrEqual(clipStart, -0.5)
            XCTAssertLessThan(clipStart, surface.bounds.width, "A clip wider than the viewport should show its selected edge")
            XCTAssertEqual(editor.playhead, longClip.duration, accuracy: 0.001)
            XCTAssertNil(surface.handle(left))
            editor.seek(longClip.duration)
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.playhead, editor.project.duration, accuracy: 0.001)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let longEndX = surface.timelineFrame.minX + editor.playhead * surface.pixelsPerSecond
            XCTAssertGreaterThanOrEqual(longEndX, 0)
            XCTAssertLessThan(longEndX, surface.bounds.width, "Moving to the end of a long next clip should reveal that end")

            for step in [1, 3, 4, 8, 11, 16, 19, 20] {
                let duration = 20 + Double(step) / 1000
                let clip = Clip(mediaID: media.id, sourceOut: duration)
                editor.edit("Fractional clip") { $0.clips = [first, clip] }
                editor.selectClip(clip.id)
                scrollView.contentView.scroll(to: .zero)
                scrollView.reflectScrolledClipView(scrollView.contentView)
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                alerts = 0
                XCTAssertNil(surface.handle(right))
                XCTAssertEqual(alerts, 0, "Hidden end should not alert, duration \(duration)")
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                let endPosition = scrollView.contentView.bounds.minX
                XCTAssertGreaterThan(endPosition, 0, "The long last clip should scroll, duration \(duration)")
                XCTAssertNil(surface.handle(right))
                XCTAssertEqual(alerts, 1, "Visible end should alert, duration \(duration), scroll \(endPosition)")

                if step == 1 {
                    let onePixel = 1 / window.backingScaleFactor
                    scrollView.contentView.scroll(to: NSPoint(x: endPosition - onePixel, y: scrollView.contentView.bounds.minY))
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                    let nearEnd = scrollView.contentView.bounds.minX
                    XCTAssertLessThan(nearEnd, endPosition, "The fixture must have one scrollable pixel left")
                    alerts = 0
                    XCTAssertNil(surface.handle(right))
                    XCTAssertEqual(alerts, 0, "A still-scrollable end should not alert")
                    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                    XCTAssertGreaterThan(scrollView.contentView.bounds.minX, nearEnd)
                    XCTAssertNil(surface.handle(right))
                    XCTAssertEqual(alerts, 1, "The end should alert after the remaining scroll")
                }
            }

            editor.edit("More tracks") {
                $0.clips = [first, last]
                $0.audio = (0..<5).map { _ in AudioClip(mediaID: media.id, sourceOut: 2) }
            }
            editor.selectClip(last.id)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: 80))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertEqual(scrollView.contentView.bounds.minY, 80, accuracy: 1)
            alerts = 0
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 0, "Moving the playhead to the visible end should not alert")
            XCTAssertEqual(editor.playhead, 4, accuracy: 0.001)
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 1, "A horizontally visible edge should alert when the clip is partly vertically visible")
            editor.selectClip(first.id)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alerts = 0
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(alerts, 1, "A partly vertically visible first clip should also alert")

            scrollView.contentView.scroll(to: NSPoint(x: 0, y: 200))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alerts = 0
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(alerts, 0, "Revealing a vertically hidden clip should not alert")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertLessThan(scrollView.contentView.bounds.minY, 200, "Revealing a vertically hidden clip should scroll")
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(alerts, 1, "The revealed beginning should alert")

            let firstText = TextClip(start: 0, duration: 2)
            let overlappingText = TextClip(start: 1, duration: 2)
            let lastText = TextClip(start: 5, duration: 20)
            var firstAudio = AudioClip(mediaID: media.id, sourceOut: 2)
            firstAudio.start = 0
            var overlappingAudio = AudioClip(mediaID: media.id, sourceOut: 2)
            overlappingAudio.start = 1
            var lastAudio = AudioClip(mediaID: media.id, sourceOut: 25)
            lastAudio.start = 5
            editor.edit("Text and audio rows") {
                $0.clips = [Clip(mediaID: media.id, sourceOut: 29)]
                $0.textClips = [firstText, overlappingText, lastText]
                $0.audio = [firstAudio, overlappingAudio, lastAudio]
            }
            editor.selectText(firstText.id, at: 0)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alerts = 0
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedTextID, lastText.id, "Text navigation stays on the selected row")
            XCTAssertEqual(editor.playhead, lastText.start, accuracy: 0.01)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertGreaterThan(scrollView.contentView.bounds.minX, 0, "Selecting a distant title should scroll")
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 0, "Revealing the title's end should not alert")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 1, "A visible title end should alert")
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.selectedTextID, firstText.id)
            XCTAssertEqual(editor.playhead, firstText.end, accuracy: 0.01)
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedTextID, lastText.id)
            XCTAssertEqual(editor.playhead, lastText.end, accuracy: 0.01)
            editor.seek(lastText.start)
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.selectedTextID, firstText.id)
            XCTAssertEqual(editor.playhead, firstText.start, accuracy: 0.01)

            editor.selectAudio(firstAudio.id)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alerts = 0
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedAudioID, lastAudio.id, "Audio navigation stays on the selected row")
            XCTAssertEqual(editor.playhead, lastAudio.start, accuracy: 0.01)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let audioStartX = surface.timelineFrame.minX + lastAudio.start * surface.pixelsPerSecond
            XCTAssertGreaterThanOrEqual(audioStartX, 0)
            XCTAssertLessThan(audioStartX, surface.bounds.width, "The selected audio start should be visible")
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 0, "Revealing the audio end beyond the movie should not alert")
            XCTAssertEqual(editor.playhead, editor.project.duration, accuracy: 0.01, "Audio beyond the movie clamps the playhead to the movie end")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let audioEndX = surface.timelineFrame.minX + editor.playhead * surface.pixelsPerSecond
            XCTAssertGreaterThanOrEqual(audioEndX, 0)
            XCTAssertLessThan(audioEndX, surface.bounds.width, "The playable end of audio should be visible")
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 1, "A visible audio end should alert")
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.selectedAudioID, firstAudio.id)
            XCTAssertEqual(editor.playhead, firstAudio.start + firstAudio.duration, accuracy: 0.01)
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedAudioID, lastAudio.id)
            XCTAssertEqual(editor.playhead, editor.project.duration, accuracy: 0.01)
            editor.seek(lastAudio.start)
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.selectedAudioID, firstAudio.id)
            XCTAssertEqual(editor.playhead, firstAudio.start, accuracy: 0.01)

            editor.selectText(overlappingText.id, at: overlappingText.start)
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedTextID, overlappingText.id, "Text arrows must stay on the selected row")
            XCTAssertEqual(editor.playhead, overlappingText.end, accuracy: 0.01, "The row's end, not the movie end, is the boundary")
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.playhead, overlappingText.start, accuracy: 0.01)

            editor.selectAudio(overlappingAudio.id)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alerts = 0
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedAudioID, overlappingAudio.id, "Arrow keys must not jump to another audio row")
            XCTAssertEqual(editor.playhead, overlappingAudio.start + overlappingAudio.duration, accuracy: 0.01)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            if alerts == 0 { XCTAssertNil(surface.handle(right)) }
            XCTAssertEqual(alerts, 1)

            let earlierTitle = TextClip(start: 0, duration: 8)
            let middleTitle = TextClip(start: 10, duration: 4)
            let laterTitle = TextClip(start: 16, duration: 13)
            let earlierMusic = AudioClip(mediaID: media.id, sourceOut: 8)
            var middleMusic = AudioClip(mediaID: media.id, sourceOut: 4)
            middleMusic.start = 10
            var laterMusic = AudioClip(mediaID: media.id, sourceOut: 13)
            laterMusic.start = 16
            editor.edit("Short text and audio clips") {
                $0.textClips = [earlierTitle, middleTitle, laterTitle]
                $0.audio = [earlierMusic, middleMusic, laterMusic]
            }
            editor.selectText(laterTitle.id, at: laterTitle.end)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let trackRightEdge = scrollView.documentView!.bounds.width - scrollView.contentView.bounds.width
            scrollView.contentView.scroll(to: NSPoint(x: trackRightEdge, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertLessThan(surface.timelineFrame.minX + middleTitle.end * surface.pixelsPerSecond, 0)
            XCTAssertNil(surface.handle(left))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            var middleStartX = surface.timelineFrame.minX + middleTitle.start * surface.pixelsPerSecond
            XCTAssertEqual(editor.selectedTextID, middleTitle.id)
            XCTAssertEqual(editor.playhead, middleTitle.end, accuracy: 0.001)
            XCTAssertEqual(middleStartX, 0, accuracy: 0.5, "A hidden title should align left, without showing the earlier title")
            XCTAssertLessThanOrEqual(middleStartX + middleTitle.duration * surface.pixelsPerSecond, surface.bounds.width)

            editor.selectAudio(laterMusic.id)
            editor.seek(laterMusic.start + laterMusic.duration)
            scrollView.contentView.scroll(to: NSPoint(x: trackRightEdge, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertLessThan(surface.timelineFrame.minX + (middleMusic.start + middleMusic.duration) * surface.pixelsPerSecond, 0)
            XCTAssertNil(surface.handle(left))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            middleStartX = surface.timelineFrame.minX + middleMusic.start * surface.pixelsPerSecond
            XCTAssertEqual(editor.selectedAudioID, middleMusic.id)
            XCTAssertEqual(editor.playhead, middleMusic.start + middleMusic.duration, accuracy: 0.001)
            XCTAssertEqual(middleStartX, 0, accuracy: 0.5, "Hidden audio should align left, without showing the earlier audio")
            XCTAssertLessThanOrEqual(middleStartX + middleMusic.duration * surface.pixelsPerSecond, surface.bounds.width)

            var nextMusic = AudioClip(mediaID: media.id, sourceOut: 8)
            nextMusic.start = 10
            var endMusic = AudioClip(mediaID: media.id, sourceOut: 9)
            endMusic.start = 20
            editor.edit("Partly visible audio") { $0.audio = [earlierMusic, nextMusic, endMusic] }
            editor.seek(earlierMusic.start)
            editor.selectAudio(earlierMusic.id)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            var nextStartX = surface.timelineFrame.minX + nextMusic.start * surface.pixelsPerSecond
            XCTAssertLessThan(nextStartX, surface.bounds.width)
            XCTAssertGreaterThan(nextStartX + nextMusic.duration * surface.pixelsPerSecond, surface.bounds.width)
            XCTAssertNil(surface.handle(right))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            nextStartX = surface.timelineFrame.minX + nextMusic.start * surface.pixelsPerSecond
            XCTAssertEqual(editor.selectedAudioID, nextMusic.id)
            XCTAssertEqual(editor.playhead, nextMusic.start, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(nextStartX, -0.5)
            XCTAssertLessThanOrEqual(nextStartX + nextMusic.duration * surface.pixelsPerSecond, surface.bounds.width + 0.5,
                                     "A partly visible next audio clip that fits should be shown in full")

            var longMusic = AudioClip(mediaID: media.id, sourceOut: 19)
            longMusic.start = 10
            editor.edit("Partly visible long audio") { $0.audio = [earlierMusic, longMusic] }
            editor.seek(earlierMusic.start)
            editor.selectAudio(earlierMusic.id)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertNil(surface.handle(right))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let longStartX = surface.timelineFrame.minX + longMusic.start * surface.pixelsPerSecond
            XCTAssertEqual(editor.selectedAudioID, longMusic.id)
            XCTAssertEqual(editor.playhead, longMusic.start, accuracy: 0.001)
            XCTAssertEqual(longStartX, 0, accuracy: 0.5, "Show as much as possible of a long audio clip from its start")

            let firstVideo = Clip(mediaID: media.id, sourceOut: 10)
            let nextVideo = Clip(mediaID: media.id, sourceOut: 8)
            let endVideo = Clip(mediaID: media.id, sourceOut: 11)
            let nextTitle = TextClip(start: 10, duration: 8)
            let endTitle = TextClip(start: 20, duration: 9)
            editor.edit("Partly visible video and text") {
                $0.clips = [firstVideo, nextVideo, endVideo]
                $0.textClips = [earlierTitle, nextTitle, endTitle]
            }
            editor.selectClip(firstVideo.id)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            var nextVisualX = surface.timelineFrame.minX + firstVideo.duration * surface.pixelsPerSecond
            XCTAssertLessThan(nextVisualX, surface.bounds.width)
            XCTAssertGreaterThan(nextVisualX + nextVideo.duration * surface.pixelsPerSecond, surface.bounds.width)
            XCTAssertNil(surface.handle(right))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            nextVisualX = surface.timelineFrame.minX + firstVideo.duration * surface.pixelsPerSecond
            XCTAssertEqual(editor.selectedClipID, nextVideo.id)
            XCTAssertEqual(editor.playhead, firstVideo.duration, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(nextVisualX, -0.5)
            XCTAssertLessThanOrEqual(nextVisualX + nextVideo.duration * surface.pixelsPerSecond, surface.bounds.width + 0.5)

            editor.selectText(earlierTitle.id, at: earlierTitle.start)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            nextVisualX = surface.timelineFrame.minX + nextTitle.start * surface.pixelsPerSecond
            XCTAssertLessThan(nextVisualX, surface.bounds.width)
            XCTAssertGreaterThan(nextVisualX + nextTitle.duration * surface.pixelsPerSecond, surface.bounds.width)
            XCTAssertNil(surface.handle(right))
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            nextVisualX = surface.timelineFrame.minX + nextTitle.start * surface.pixelsPerSecond
            XCTAssertEqual(editor.selectedTextID, nextTitle.id)
            XCTAssertEqual(editor.playhead, nextTitle.start, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(nextVisualX, -0.5)
            XCTAssertLessThanOrEqual(nextVisualX + nextTitle.duration * surface.pixelsPerSecond, surface.bounds.width + 0.5)

            var overlay = OverlayClip(mediaID: media.id, sourceOut: 10)
            overlay.start = 4
            editor.edit("Overlay row") { $0.overlays = [overlay] }
            editor.selectOverlay(overlay.id)
            editor.seek(overlay.start)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alerts = 0
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.playhead, overlay.start + overlay.duration, accuracy: 0.01)
            XCTAssertEqual(alerts, 0)
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.playhead, overlay.start, accuracy: 0.01)
            XCTAssertEqual(alerts, 0)

            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
            container.addSubview(textView)
            XCTAssertTrue(window.makeFirstResponder(textView))
            XCTAssertNotNil(surface.handle(left), "Arrow keys must remain available while editing text")
            XCTAssertEqual(editor.selectedOverlayID, overlay.id)
            textView.removeFromSuperview()
        }
    }
}
