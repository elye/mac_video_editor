# Development And Extension Guide

## Code Map

| File | Ownership |
| --- | --- |
| [Project.swift](../Sources/CutRoomCore/Project.swift) | Codable project schema, media references, clips, timeline math, validation |
| [Transitions.swift](../Sources/CutRoomCore/Transitions.swift) | Stable boundary settings, transition/audio styles, shared overlap schedule, duration caps |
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
- `Clip.duration = (sourceOut - sourceIn) / speed`. The shared schedule quantizes clip durations and starts to the renderer's 600-tick timebase, subtracts boundary overlaps, and powers `Project.start(of:)`, total duration, and active-clip queries. Transition durations are whole 30-fps output frames. A split maps `(timelineTime - clipStart) * speed + sourceIn` into source time.
- Mutate through `EditorStore.edit`. It validates a candidate before replacing state, records bounded history, writes recovery state, and cancels/debounces preview rebuilding.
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
- Preview rebuilds cancel outdated work. Export uses a fixed project snapshot, disables edits while running, and writes a temporary sibling output before replacing an existing movie.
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

Export tests inspect actual codec identifiers, AAC audio levels with matched stereo channel layouts, frame rates, dimensions for every preset, relative file sizes, and fit/crop pixels. The native smoke covers settings/save-panel presentation, local export with timed lyrics, active cancellation, existing-file preservation and temporary cleanup. Exact lyric-frame checks set both image-generator tolerances to zero. Save-panel destination selection and platform uploads are not automated.

For manual acceptance, import representative phone/camera clips and music, trim from both ends, split at a non-keyframe, undo deletion while the inspector is open, mix audio, save/reopen, export, cancel a longer export, and compare the exported movie against preview. Also test malformed files, moved unsaved sources, low disk space, and application close with unsaved edits.