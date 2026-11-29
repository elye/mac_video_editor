# Development And Extension Guide

## Code Map

| File | Ownership |
| --- | --- |
| [Project.swift](../Sources/CutRoomCore/Project.swift) | Codable project schema, media references, clips, timeline math, validation |
| [Transitions.swift](../Sources/CutRoomCore/Transitions.swift) | Stable boundary settings, transition/audio styles, shared overlap schedule, duration caps |
| [TimeMapping.swift](../Sources/CutRoomCore/TimeMapping.swift) | Constant-speed source/clip/project conversion and existing 600-tick edit quantization |
| [TimelineEditing.swift](../Sources/CutRoomCore/TimelineEditing.swift) | Validated atomic source-range insertion with split/transition/lyric preservation |
| [VideoRangeInsertionView.swift](../Sources/CutRoom/VideoRangeInsertionView.swift) | Numeric source-range insertion sheet opened from the media context menu |
| [Overlay.swift](../Sources/CutRoomCore/Overlay.swift) | Independently timed video clips, normalized layout, blend modes and nine presets |
| [Lyrics.swift](../Sources/CutRoomCore/Lyrics.swift) | Source-time lyric tracks, validation, timing mapping, word grouping and local LRC parsing |
| [LyricRenderer.swift](../Sources/CutRoomCore/LyricRenderer.swift) | Core Text rasterization, wrapping, position and bounded image cache |
| [OfflineLyricTranscriber.swift](../Sources/CutRoom/OfflineLyricTranscriber.swift) | On-device-only Speech requests, local audio chunks, permission, timeout and cancellation |
| [LyricsEditorView.swift](../Sources/CutRoom/LyricsEditorView.swift) | Native lyric generation, import, text/timing edits and display settings |
| [CompositionBuilder.swift](../Sources/CutRoomCore/CompositionBuilder.swift) | AVFoundation track insertion, source timing, speed, audio mixing, render/export setup |
| [Effects.swift](../Sources/CutRoomCore/Effects.swift) | Frame instructions, transform/framing, effect protocol, title rasterization, compositor |
| [ProjectStorage.swift](../Sources/CutRoomCore/ProjectStorage.swift) | Portable package reads, path containment, staged media copy and replacement |
| [DemoMedia.swift](../Sources/CutRoomCore/DemoMedia.swift) | Original animated sample/fixture generation |
| [EditorStore.swift](../Sources/CutRoom/EditorStore.swift) | Editing transactions, undo/redo, playback, import, persistence UI, recovery, export lifecycle |
| [EditorView.swift](../Sources/CutRoom/EditorView.swift) | Workspace, library, player, window close guard |
| [TimelineView.swift](../Sources/CutRoom/TimelineView.swift) | Time-scaled video/audio lanes, gestures, trim, seek, reorder |
| [InspectorView.swift](../Sources/CutRoom/InspectorView.swift) | Model-backed editing controls |
| [ClipSpeedInput.swift](../Sources/CutRoom/ClipSpeedInput.swift), [ClipSpeed.swift](../Sources/CutRoomCore/ClipSpeed.swift) | Speed slider, explicit-submit decimal speed draft, strict 0.25–4× parsing |
| [VolumeEnvelopeView.swift](../Sources/CutRoom/VolumeEnvelopeView.swift) | Music automation graph, draggable points, precise time/level controls |
| [TimelineVolumeView.swift](../Sources/CutRoom/TimelineVolumeView.swift) | Shared on-clip video/music volume curve, mouse gestures, context menus |
| [CutRoomApp.swift](../Sources/CutRoom/CutRoomApp.swift) | App lifecycle, Finder document open, menu commands |
| [NativeSmoke.swift](../Sources/CutRoom/NativeSmoke.swift) | Explicitly invoked native-runtime smoke harness |

## Add A Video Effect

1. Define a typed, persisted setting in `Clip`, or add a new `Look` case if it is simply a preset. Validate numerical ranges in `Project.validate()`.
2. Implement `VideoEffect.apply(to:clip:)` in the core target. Effects take/return `CIImage`; keep them deterministic and do not touch SwiftUI/AppKit view state or fetch network data during frame rendering.
3. Register the effect in `FrameCompositor.effects`. `ColorEffect` is the built-in example. This is a source-level extension point, not runtime plugin loading.
4. Add a model-backed inspector control using `EditorStore.updateClip`. This automatically participates in history, recovery, and preview rebuilding.
5. Add a real rendered-frame assertion in the existing media tests. Check preview and export, not just the input value.

For example, a new vignette setting would become a validated clip property and a `VideoEffect` using Core Image's `CIVignette`. Both player preview and export will then use it without additional rendering paths.

## Add Timeline Behavior

- Put source-time calculations in the core model, independent of SwiftUI gestures.
- `Clip.duration = (sourceOut - sourceIn) / speed`. The shared schedule quantizes clip durations and starts to the renderer's 600-tick timebase, subtracts boundary overlaps, and powers `Project.start(of:)`, total duration, and active-clip queries. **Transition `durationFrames` stores legacy 1/30-second units, not frames at the selected export rate.** For example, 15 units remain 0.5 seconds at 24/25/30/60-fps export; preview remains 30 fps.
- `TimeMapping` operates on validated models and does not clamp to trim bounds. Clip-local time is presentation time elapsed since a clip starts. Source time is `sourceIn + clipTime * speed`; project time is `clipStart + (sourceTime - sourceIn) / speed`. A transition overlap has two active mappings, one per clip; never choose a source solely by project time. Main-video splitting, lyric scheduling and video gain automation consume this shared mapping.
- `Project.insertVideoRange` inserts a normal-speed source range at the nearest 1/600-second project tick. It accepts zero, hard cuts, the main-video end, and interior positions accepted by the existing split guard (more than 0.05 seconds from either clip end). It rejects invalid/out-of-bounds/non-video ranges, ranges shorter than one tick, transition overlaps, and splits that would invalidate existing transition durations. With no main video, insert at zero; arbitrary gaps are not introduced.
- Insertion builds and validates a candidate before publishing it. The original clip ID stays on the left, the right receives a new ID, source-time volume points/lyrics are retained on both halves, and an outgoing transition transfers to the right without changing its duration/style/identity. Only outer fade settings survive on their original ends; their existing duration caps still apply. Incoming clips start with default effects and no inherited lyrics. Independent music/overlays retain absolute placement; attachment/ripple behavior is deferred. Each controller insertion is one separate undo step, including back-to-back insertions, and failed attempts leave history untouched. No project schema change is required.
- Mutate through `EditorStore.edit`. It validates a candidate before replacing state, records bounded history, writes recovery state, and updates the audio mix or cancels/debounces preview rebuilding. Undo/redo use the same path. Speed presets remain available, with a custom entry for nonpreset values. Speed sliders use the same small, unticked style as other inspector sliders, rounding adjustments to 0.01× in 0.25–4× through the validated edit bindings. The adjacent exact-value field retains a local string draft until Return and accepts only complete finite decimal values in that range. Invalid text never reaches an edit; model validation still rejects changes incompatible with transitions. The schema and retiming/export semantics are unchanged.
- `CompositionBuilder` alternates two video tracks and emits exclusive/two-source overlap instructions. Extend `TransitionStyle` and `TransitionRenderer` for additional pairwise styles; the single-image `VideoEffect` protocol is not a transition renderer. Preserve exact endpoints and shared preview/export behavior.
- Transitions belong to ordered adjacent clip IDs. Editing removes orphaned boundaries; invalid durations reject the edit. Splits inside overlap regions are blocked; other splits transfer outgoing boundaries to the right piece and validate atomically.
- Audio layers have an independent start and source range. With a main video sequence they are truncated at its duration. Without main video, the maximum audio/overlay end sets duration. A locally generated 10-second black 30-fps carrier is repeated at normal speed to provide video frames for playback/export; stretching a single frame is unsuitable for timed text sampling.
- `OverlayClip` wraps a `Clip` to reuse trim, speed, effects, fades, and source-audio automation. Its ID is the wrapped clip ID. Up to eight overlay clips have independent absolute start times and normalized top-left layout; array order is back-to-front. Defaults are top-right picture-in-picture and muted audio. Overlay edits use the same validated history/recovery path as main clips.
- Each active overlay uses a separate composition video track. Existing base instructions are subdivided at overlay start/end times; `transitionRange` preserves the original overlap interval so a transition never restarts at a subdivision. Required source IDs include only the overlays active in that interval. Overlays are truncated at main movie duration.
- Overlay frames use source orientation and fit/fill inside the destination rectangle, transparent letterboxing/fades, rotation about the rectangle center, opacity, then blending over the current composite. Split presets aspect-fit that composite into the complementary half before adding the overlay. Multiple split presets therefore nest in layer order. Rotation/layout/blend/opacity are static, not keyframed; fades animate alpha and source audio.
- `AudioClip.volumePoints` stores source-time seconds and gain multipliers (0...2), with linear interpolation and held outer levels. Absent/empty points mean unity gain. Points survive trimming, moving, and duplication. Validation limits each clip to 512 uniquely identified points at distinct times separated by at least 1/600 second.
- `Clip.volumePoints` uses the same contract via `audioEnvelope`. Video gain evaluates at `sourceIn + elapsed * speed`, then multiplies clip fades and transition gains. Splitting video or music retains source-anchored points on both halves; outer fades stay at the original outer ends. Timeline headers own movement/settings gestures; lower strips own gain/point gestures. Context actions select their explicit target before mutation.
- Music envelope gains multiply base volume and fade gains. The shared audio mix emits linear ramps between points and subdivides only fade regions into 1/120-second segments for products of ramps. Preview and export share this mix. Dragging uses local draft state and commits on release, avoiding a composition rebuild for every mouse movement.

## Project Format

```text
My Film.cutroom/
  project.json
  Media/
    <media-uuid>.mov
    <media-uuid>.wav
```

In memory, media paths are absolute; the serialized portable package uses relative paths. `ProjectStorage.load` rejects absolute paths, path traversal, escaping symlinks, missing media, malformed values, and unsupported versions. Save builds a sibling staging directory and only replaces the old package after all media and metadata have been written.

All imported library media is copied, not just used clips. Repeated saves currently copy the whole package. Source relinking and deduplication are roadmap items. Recovery JSON is separate and stores working absolute paths; it is not a portable backup of unsaved source media.

Current saves use version 6 for lyric tracks. Versions 1 through 5 migrate with an empty lyric list; versions before 5 also receive an empty overlay list. Absent volume points mean unity gain, and version 1 receives an empty transition list. Earlier app builds reject version 6 instead of silently discarding lyrics. Unknown versions/styles and malformed values are rejected. The [first transition implementation record](transitions-first-release.md) describes the historical version-2 release.

## Lyrics And Offline Recognition

- One `LyricTrack` belongs to a main, audio or overlay clip ID. Cue start/end are original media seconds. `timedLyrics` intersects cues with the source trim, maps through placement/speed, then clips to movie duration. Split/duplicate copies the track with a new track ID and shared source timings; deletion removes orphaned tracks. Edits use existing validated history/recovery transactions.
- At most 2000 uniquely identified, non-overlapping cues per track; each contains 1-240 characters and finite times inside the source media. Source-in/out edits may leave retained cues outside the visible trim, just like audio automation.
- Core Text rasterizes active lines on the compositor's serial queue. Only 16 rendered lines are cached per compositor. Lyrics are composited after base transitions and overlays. Last enabled track with an active cue wins, avoiding overlapping text. This is line display, not word-by-word karaoke or forced alignment of supplied plain text.
- Automatic generation requires `supportsOnDeviceRecognition` before permission/request creation, and sets `requiresOnDeviceRecognition = true` on every request. Never fall back to a server, automatically download models, or use web lyric retrieval. The language model must already be installed in macOS. The packaged Info.plist supplies the permission description; bare Swift package executables fail with an actionable message instead of attempting authorization.
- Trimmed audio is exported locally to temporary M4A chunks of at most 40 seconds. Recognition preserves source timestamps and groups words by gaps/line length. Cancellation stops export/recognition; each recognition chunk has a 90-second deadline. Request IDs reject stale callbacks. Existing lyrics are replaced only after the whole operation succeeds. Temporary audio is removed on success/error/cancellation.
- Speech recognition is best effort for singing. The normal native smoke verifies unavailable-model rejection without requesting permission, not successful recognition. Manually accept the OS permission and test actual recordings with networking disabled before claiming transcription accuracy. LRC/manual editing does not require Speech permission or installed models.

## Concurrency And Rendering

- `EditorStore` and composition assembly are main-actor isolated. Asset metadata is loaded asynchronously; package copying runs in a detached task with a value snapshot.
- The compositor renders on its own serial queue. Instructions contain immutable snapshots. Cancellation generations prevent already-queued obsolete requests from rendering. Core Image owns the frame math and AVFoundation owns decoding, encoding, and audio processing.
- Long-lived app state never becomes mutable shared render state. Cache expensive effect resources within the render subsystem if future effects need them.
- Titles are rasterized while building instructions and composited into actual output frames. A title in a SwiftUI overlay alone would not export.
- Each `RenderBundle` retains its build snapshot and explicit audio ownership bindings (main/overlay/music clip ID → actual composition track ID and available time range). `updatedAudioMix(for:)` returns a fresh mix only when `Project.canReusePreview` proves that everything except mix settings/project name is unchanged. The same envelope functions serve initial builds, live preview updates and export. Silent, unavailable-range, or excluded clips must never shift another clip's track mapping; muted tracks remain addressable. Main/overlay visual fades still require rebuilding.
- Preview rebuilds use cancellation plus generation checks at installation, readiness, seek completion and failure reporting. The old item is not eagerly removed during debounce/assembly. Replacement readiness and exact seek completion are bounded by a 15-second deadline; seeking while building updates the pending target rather than seeking the old item. Periodic time callbacks cannot overwrite that target. Mix-only edits arriving during assembly/readiness are applied to the final item without restarting the compatible video build. Source preview and empty timelines invalidate pending builds. Status observation includes initial state and rejects obsolete items/generations. Failure retains the last usable item when possible, and successful retry clears only the matching preview error, not unrelated errors. Reload Preview forces reconstruction; a failed preview should never require removing/readding the clip.
- Export uses a fixed project snapshot, disables edits while running, and writes a temporary sibling output before replacing an existing movie.
- `ExportSettings` defines validated presets, container/codec, short-edge resolution, frame rate, aspect, framing and target bitrates. These are session preferences, not project schema fields. `CompositionBuilder.build(_:exportSettings:)` sets the output canvas/frame duration and propagates base-video fit/crop to every instruction. Titles, overlays and lyrics render at the selected output size; preview remains at the project canvas.
- `MovieExporter` runs on a separate actor using `AVAssetReaderVideoCompositionOutput` plus `AVAssetReaderAudioMixOutput` and `AVAssetWriter`. The shared compositor/audio mix is encoded as H.264/HEVC MP4 or H.264/ProRes 422 LT MOV, with 48-kHz stereo AAC. Explicit bitrates apply to H.264/HEVC; ProRes is codec-managed. Encoding checks writer readiness and yields during backpressure. Cancellation stops reader/writer; the controller owns staging-file cleanup and atomic replacement. The older `RenderBundle.exporter(to:)` remains a default-quality compatibility helper for existing renderer tests, not the application's preset path.
- Estimates use duration times target video/audio bitrate plus 3% overhead; ProRes uses a resolution/frame-rate-scaled approximation. These are not hard file-size budgets. Social presets do not imply upload certification. Frame-rate conversion samples the composition; it does not interpolate motion. 4K output uses original sources but cannot recover detail absent from them. Output remains SDR.
- The package uses Swift 5 language mode under a Swift 6 toolchain. Any future strict-concurrency migration should preserve framework callback isolation and be tested against real rendering, not quiet diagnostics with unchecked global state.

## Checks

```sh
swift test --filter ProjectTests
swift test --filter MediaTests
zsh scripts/build-app.sh
dist/CutRoom.app/Contents/MacOS/CutRoom --smoke-test
```

Extend the existing test files rather than adding a new harness per feature. The native smoke exercises controller actions, the actual player, mouse-driven volume-line drag, point insertion/drag on video and music, overlay point insertion/header movement, and double-click settings. Overlay tests also cover ordering, split/history, presets, portable save/reopen, and a separate player-frame capture. Test-only NSView frame probes target the rendered graphs; ordinary runs do not create probes. Full context-menu selection, clip reordering/trim gestures, and native file dialogs still need manual acceptance. Artifacts are isolated under `.build/NativeSmoke`; failures exit nonzero.

The initial iMovie-parity slice started from a passing baseline of 26 Swift tests (14 model, 12 media). Its original, generated fixtures are reproducible in the existing suites rather than committed media binaries. `testRangeInsertionSaveReopenAndRenderedBoundaries` saves/reopens a trimmed 2× project, exports at 24/25/30/60 fps, and compares decoded frames around the inserted range and preserved transition against pre-insertion and standalone-range references. Model tests verify source-anchored lyrics/gain and atomic rejection; the existing audio test compares decoded gain before/after insertion. `NativeSmoke.insertionChecks` verifies one-step undo/redo, separate consecutive inserts, rejected-edit history, and preview readiness. The numeric insertion sheet's context-menu invocation, keyboard focus and accessibility still require manual acceptance.

The preview/speed regression suite adds two model tests (complete decimal parsing, custom-value persistence, and mix compatibility) and one media test. The latter compares decoded audio from live-updated mixes against fresh builds, with silent sources, initially muted main/overlay/music layers, delayed/short audio tracks, arbitrary speeds, transition envelopes, truncation and excluded overlays. `NativeSmoke.previewLifecycleChecks` checks item identity/time for audio edits and undo/redo, uninterrupted gain changes during playback, rapid main/overlay speed builds with advancing nonblack decoded frames, seek completion, in-flight audio updates, source/empty cancellation, failed-build recovery and unrelated-error preservation. Together with existing tests: **33 XCTest cases (19 model, 14 media)**. Generated-media coverage does not establish a fix for the reported persistent imported-footage black preview; that failure was not reproduced. Custom-field keyboard/focus/accessibility behavior and representative imported codecs still need manual acceptance. Native smoke can emit a SwiftUI AttributeGraph cycle warning even when all explicit assertions pass.

When another CutRoom instance is running, use `open -n -W` with a unique `CUTROOM_SMOKE_DIRECTORY` and explicit stdout/stderr files under `.build`. Verify `NATIVE SMOKE PASS` in stdout; Launch Services returning zero alone does not prove the app passed. Set `TMPDIR` to a project-local scratch directory when isolating generated temporary media.

Export tests inspect actual codec identifiers, AAC audio levels with matched stereo channel layouts, frame rates, dimensions for every preset, relative file sizes, and fit/crop pixels. The native smoke covers settings/save-panel presentation, local export with timed lyrics, active cancellation, existing-file preservation and temporary cleanup. Exact lyric-frame checks set both image-generator tolerances to zero. Save-panel destination selection and platform uploads are not automated.

For manual acceptance, import representative phone/camera clips and music, trim from both ends, split at a non-keyframe, undo deletion while the inspector is open, mix audio, save/reopen, export, cancel a longer export, and compare the exported movie against preview. Also test malformed files, moved unsaved sources, low disk space, and application close with unsaved edits.