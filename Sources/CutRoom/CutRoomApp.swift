import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var editor: EditorStore?
    var pendingURL: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let editor else { return .terminateNow }
        if editor.locked { NSSound.beep(); return .terminateCancel }
        guard editor.dirty else { return .terminateNow }
        Task { sender.reply(toApplicationShouldTerminate: await editor.confirmDiscard()) }
        return .terminateLater
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        pendingURL = urls.first
        openPendingDocument()
    }

    func openPendingDocument() {
        guard let editor, let url = pendingURL else { return }
        pendingURL = nil
        Task {
            guard await editor.confirmDiscard() else { return }
            do { try await editor.loadProject(from: url) }
            catch { editor.error = error.localizedDescription }
        }
    }
}

@main
struct CutRoomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var editor = EditorStore()

    var body: some Scene {
        Window("CutRoom", id: "editor") {
            EditorView(editor: editor)
                .frame(minWidth: 1000, minHeight: 700)
                .onAppear {
                    delegate.editor = editor
                    delegate.openPendingDocument()
                    if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                        Task { await NativeSmoke.run(editor) }
                    }
                }
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project", action: editor.newProject).keyboardShortcut("n").disabled(editor.richTextSession != nil)
                Button("Open Project...", action: editor.openProject).keyboardShortcut("o").disabled(editor.richTextSession != nil)
                Divider()
                Button("Import Media...", action: editor.importMedia).keyboardShortcut("i").disabled(editor.richTextSession != nil)
                Button("Import and Insert Media...", action: editor.importAndInsertMedia).keyboardShortcut("i", modifiers: [.command, .option]).disabled(editor.richTextSession != nil)
                Button("Save Project") { Task { await editor.save() } }.keyboardShortcut("s").disabled(editor.richTextSession != nil)
                Button("Save Project As...") { Task { await editor.save(asNew: true) } }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(editor.richTextSession != nil)
                Button("Export Movie...", action: editor.exportMovie).keyboardShortcut("e")
                    .disabled(editor.project.duration <= 0 || editor.locked || editor.richTextSession != nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    if editor.richTextSession != nil { NSApp.keyWindow?.firstResponder?.undoManager?.undo() }
                    else { editor.undo() }
                }.keyboardShortcut("z").disabled(editor.locked || (editor.richTextSession == nil && !editor.canUndo))
                Button("Redo") {
                    if editor.richTextSession != nil { NSApp.keyWindow?.firstResponder?.undoManager?.redo() }
                    else { editor.redo() }
                }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(editor.locked || (editor.richTextSession == nil && !editor.canRedo))
            }
            CommandMenu("Clip") {
                Button("Split at Playhead", action: editor.split).keyboardShortcut("b").disabled(editor.sourceName != nil || editor.locked || editor.richTextSession != nil || !editor.canSplitTextSelection)
                Button("Add Text at Playhead", action: editor.addText).disabled(editor.locked || editor.richTextSession != nil)
                Button("Duplicate", action: editor.duplicate).keyboardShortcut("d").disabled(editor.locked || editor.richTextSession != nil)
                Button("Delete", action: editor.deleteSelection).keyboardShortcut(.delete, modifiers: .command)
                    .disabled(editor.locked || editor.richTextSession != nil || !editor.hasTimelineSelection)
                Divider()
                Button("Move Earlier") { editor.moveSelection(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    .disabled(editor.richTextSession != nil)
                Button("Move Later") { editor.moveSelection(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    .disabled(editor.richTextSession != nil)
            }
        }
    }
}