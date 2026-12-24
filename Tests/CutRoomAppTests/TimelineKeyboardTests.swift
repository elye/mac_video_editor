import AppKit
import CutRoomCore
import SwiftUI
import XCTest
@testable import CutRoom

final class TimelineKeyboardTests: XCTestCase {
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
            let location = surface.convert(NSPoint(x: surface.bounds.midX, y: surface.bounds.midY), to: nil)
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
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 1, "The already-visible end should alert even before a layout update")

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

            editor.selectAudio(firstAudio.id)
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alerts = 0
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedAudioID, lastAudio.id, "Audio navigation stays on the selected row")
            XCTAssertEqual(editor.playhead, lastAudio.start, accuracy: 0.01)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertGreaterThan(scrollView.contentView.bounds.minX, 0, "Selecting distant audio should scroll")
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 0, "Revealing the audio end beyond the movie should not alert")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(alerts, 1, "A visible audio end should alert")
            XCTAssertNil(surface.handle(left))
            XCTAssertEqual(editor.selectedAudioID, firstAudio.id)

            editor.selectAudio(overlappingAudio.id)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alerts = 0
            XCTAssertNil(surface.handle(right))
            XCTAssertEqual(editor.selectedAudioID, overlappingAudio.id, "Arrow keys must not jump to another audio row")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            if alerts == 0 { XCTAssertNil(surface.handle(right)) }
            XCTAssertEqual(alerts, 1)

            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
            container.addSubview(textView)
            XCTAssertTrue(window.makeFirstResponder(textView))
            XCTAssertNotNil(surface.handle(left), "Arrow keys must remain available while editing text")
            XCTAssertEqual(editor.selectedAudioID, overlappingAudio.id)
            textView.removeFromSuperview()
        }
    }
}
