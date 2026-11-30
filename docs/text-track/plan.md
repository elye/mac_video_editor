# Animated Text track

This implements the timed-title portion of [REQ-017](../imovie-parity/spec.md) using original presets, not Apple's templates. Credits, themes and font-family selection are outside this release.

| Requirement | Plan and tasks | Verification |
|---|---|---|
| REQ-017a: independent text clips | P1 / T001: persist absolute movie start, duration, text, position, size, color and preset. Older projects get an empty track; their clip titles remain untouched. | Validate ranges and save/reopen. |
| REQ-017b: animate during playback and export | P2 / T002: draw after visual overlays and before lyrics. Evaluate None, Fade, Slide Up and Pop from elapsed clip time, not playback state. Later-added clips paint on top. | Sample rendered frames before, during and after titles; exercise overlaps and clip boundaries. |
| REQ-017c: edit on the timeline | P3 / T003: add at the playhead, select, drag, edit in the inspector, duplicate and delete through existing history. Show overlapping items on separate rows of the Text track. | Exercise editing, independent selection, undo/redo and preview in the packaged app. |
| REQ-017d: edit at the pointer | P4 / T004: resolve a secondary click by row and movie time; split, duplicate or delete only that title, or insert on blank space. | Target a different time than the playhead; undo a split. |
| REQ-017e: manipulate text in the movie | P5 / T005: keep an unchanged base movie playing; draw editable text and lyrics above it. Commit move, zoom or rotation once per gesture. | Check player item identity, playback and visible transforms. |
| REQ-017f: animate between text frames | P6 / T006: persist local pose keys and independent enter/exit presets; interpolate and preserve motion across splits and project reload. | Sample key and intermediate times and compare both sides of a split. |

With main video, text stops displaying at the movie end without losing its stored range. On a standalone canvas, text can establish the movie duration. The track does not change clip speed, transitions, source timing or lyric cues.

## Original release evidence (version 9)

- [x] T001 — `TextClip.swift` and `Project.swift`: schema 9, older-document defaults, validated timing and appearance, text-only movie duration.
- [x] T002 — `TextClipRenderer.swift`, `Effects.swift` and `CompositionBuilder.swift`: bounded glyph cache and shared, movie-time-driven rendering. Text edits invalidate the existing preview.
- [x] T003 — `EditorText.swift`, `TextTimelineTrack.swift`, `TimelineView.swift`, `InspectorView.swift` and `EditorStore.swift`: creation, selection, styling, movement, duplication, deletion, history and independent overlap rows.

`swift test`: **72 tests passed**, including text-only preview/export, overlapping title pixels, timing across a cut, short duration, migration, preview invalidation and rejection of title ends beyond 24 hours. The packaged app's focused text check and full native regression suite passed. Both exercised actual text-strip dragging and undo; the full run also checked the audio lane after scrolling it into view. Fixtures were generated locally.

## Keyframed editing evidence (version 10)

All 77 package tests passed, including version-9 compatibility, interpolation, independent effects, split continuity, and decoded export checks. The packaged app's focused text and full native regression checks passed: clicked-time insert/split/delete, preview move/zoom/rotation with single-step undo, uninterrupted playback during text edits, and music-only lyric playback and export.
