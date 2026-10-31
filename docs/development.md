# Development And Extension Guide

## Code Map

| File | Ownership |
| --- | --- |
| [Project.swift](../Sources/CutRoomCore/Project.swift) | Codable project schema, media references, clips, timeline math, validation |
| [Transitions.swift](../Sources/CutRoomCore/Transitions.swift) | Stable boundary settings, transition/audio styles, shared overlap schedule, duration caps |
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
- Audio layers have an independent start and source range. They are truncated at project duration; later audio does not extend the film.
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

Current saves use version 4 for video and music volume automation. The decoder migrates versions 1 through 3, treating absent volume points as unity gain; version 1 also receives an empty transition list. Earlier app builds reject version 4 instead of silently discarding video automation. Unknown versions/styles and malformed values are rejected. The [first transition implementation record](transitions-first-release.md) describes the historical version-2 release.

## Concurrency And Rendering

- `EditorStore` and composition assembly are main-actor isolated. Asset metadata is loaded asynchronously; package copying runs in a detached task with a value snapshot.
- The compositor renders on its own serial queue. Instructions contain immutable snapshots. Cancellation generations prevent already-queued obsolete requests from rendering. Core Image owns the frame math and AVFoundation owns decoding, encoding, and audio processing.
- Long-lived app state never becomes mutable shared render state. Cache expensive effect resources within the render subsystem if future effects need them.
- Titles are rasterized while building instructions and composited into actual output frames. A title in a SwiftUI overlay alone would not export.
- Preview rebuilds cancel outdated work. Export uses a fixed project snapshot, disables edits while running, and writes a temporary sibling output before replacing an existing movie.
- The package uses Swift 5 language mode under a Swift 6 toolchain. Any future strict-concurrency migration should preserve framework callback isolation and be tested against real rendering, not quiet diagnostics with unchecked global state.

## Checks

```sh
swift test --filter ProjectTests
swift test --filter MediaTests
zsh scripts/build-app.sh
dist/CutRoom.app/Contents/MacOS/CutRoom --smoke-test
```

Extend the existing test files rather than adding a new harness per feature. The native smoke exercises controller actions, the actual player, and mouse-driven volume-line drag, point insertion/drag on video and music, and double-click settings. Test-only NSView frame probes target the rendered graphs; ordinary app runs do not create probes. Full context-menu selection, clip reordering/trim gestures, and native file dialogs still need manual acceptance. Artifacts are isolated under `.build/NativeSmoke`; failures exit nonzero.

For manual acceptance, import representative phone/camera clips and music, trim from both ends, split at a non-keyframe, undo deletion while the inspector is open, mix audio, save/reopen, export, cancel a longer export, and compare the exported movie against preview. Also test malformed files, moved unsaved sources, low disk space, and application close with unsaved edits.