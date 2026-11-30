# Animated Text track

This implements the timed-title portion of [REQ-017](../imovie-parity/spec.md) using original presets, not Apple's templates. Credits, themes and font-family selection are outside this release.

| Requirement | Plan and tasks | Verification |
|---|---|---|
| REQ-017a: independent text clips | P1 / T001: persist absolute movie start, duration, text, position, size, color and preset. Older projects get an empty track; their clip titles remain untouched. | Validate ranges and save/reopen. |
| REQ-017b: animate during playback and export | P2 / T002: draw after visual overlays and before lyrics. Evaluate None, Fade, Slide Up and Pop from elapsed clip time, not playback state. Later-added clips paint on top. | Sample rendered frames before, during and after titles; exercise overlaps and clip boundaries. |
| REQ-017c: edit on the timeline | P3 / T003: add at the playhead, select, drag, edit in the inspector, duplicate and delete through existing history. Show overlapping items on separate rows of the Text track. | Exercise editing, independent selection, undo/redo and preview in the packaged app. |

With main video, text stops displaying at the movie end without losing its stored range. On a standalone canvas, text can establish the movie duration. The track does not change clip speed, transitions, source timing or lyric cues.

## Implementation and evidence

- [x] T001 — `TextClip.swift` and `Project.swift`: schema 9, older-document defaults, validated timing and appearance, text-only movie duration.
- [x] T002 — `TextClipRenderer.swift`, `Effects.swift` and `CompositionBuilder.swift`: bounded glyph cache and shared, movie-time-driven rendering. Text edits invalidate the existing preview.
- [x] T003 — `EditorText.swift`, `TextTimelineTrack.swift`, `TimelineView.swift`, `InspectorView.swift` and `EditorStore.swift`: creation, selection, styling, movement, duplication, deletion, history and independent overlap rows.

`swift test`: **72 tests passed**, including text-only preview/export, overlapping title pixels, timing across a cut, short duration, migration, preview invalidation and rejection of title ends beyond 24 hours. The packaged app's focused text check and full native regression suite passed. Both exercised actual text-strip dragging and undo; the full run also checked the audio lane after scrolling it into view. Fixtures were generated locally.
