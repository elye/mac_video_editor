# Still pictures and source-time framing — core contract

## Model and persistence

Schema 8 reads versions 1–8. Keyframes without easing fields decode as linear/linear to retain their saved appearance; newly initialized keyframes default to ease/ease. Older applications reject version 8 instead of silently dropping its motion semantics. `MediaKind.image` identifies original still assets; their nominal media duration is 5 seconds, not a hard source limit. `Clip.framingKeyframes: [FramingKeyframe]?` is optional: absent/empty keys retain the exact existing static zoom path. Images may use arbitrary positive virtual source ranges. Images cannot supply music/audio.

`FramingTransform(centerX: 0.5, centerY: 0.5, zoom: 1, rotation: 0)` describes a camera centered on normalized oriented-source coordinates (top-left origin). Centers are 0…1, zoom 1…8, rotation −180…180 degrees. The source is aspect-fit before framing (or aspect-fill when the existing export/overlay fill option is selected); exposed canvas is black (transparent for overlays). Rotation describes the camera, not the source. Components interpolate linearly, including rotation (no shortest-angle wrapping).

`FramingKeyframe(id: UUID = UUID(), time: Double, transform: FramingTransform, linkID: UUID? = nil, outgoingEasing: FramingEasing = .ease, incomingEasing: FramingEasing = .ease, outgoingCurve: [FramingCurvePoint]? = nil)` stores source seconds. Trim and speed do not rewrite key times. Outside the keyed interval the nearest pose is held. `Clip.framingTransform(at:)` evaluates source seconds; without keys it returns centered legacy `clip.zoom`.

### Segment motion contract

`FramingEasing: String, CaseIterable, Codable` has `.ease`, `.linear`, and `.exponential`. For normalized segment time `t`, the first half uses the left key's outgoing acceleration `0.5 * f(2t)`; the second half uses the right key's incoming deceleration `1 - 0.5 * f(2(1-t))`. The acceleration functions are `f(x) = x²`, `f(x) = x`, and `f(x) = (2^(10x) - 1) / 1023`, respectively. Both halves meet at `(0.5, 0.5)`; independently chosen presets need not have matching derivatives there. Components (including rotation) still interpolate linearly in the resulting **progress**, not in elapsed time.

`FramingCurvePoint: Codable, Equatable, Identifiable` has mutable `id`, `time`, and `progress`, with initializer `init(id: UUID = UUID(), time: Double, progress: Double)`. `outgoingCurve` belongs to the segment starting at that key. Dots have strictly interior normalized times, finite nondecreasing progress in 0…1, and unique IDs per curve. Endpoints `(0,0)` and `(1,1)` are implicit. Custom curves override presets with piecewise-linear interpolation; flat progress intervals are permitted, reversed progress or coincident times are not. The setter sorts dots by time before atomic validation. `nil` uses presets; `[]` is an explicitly linear custom curve.

`Clip.framingProgress(from:to:fraction:) -> Double` is the common evaluator for the renderer and UI graph. Finite out-of-range fractions clamp to endpoints (NaN evaluates at start). Split preset segments persist a private normalized timing slice of their original analytic function, avoiding restarted easing or sampled approximations. Split custom curves are clipped and renormalized exactly, with fresh identities on copied dots. Zero-progress spans retain their constant pose. Slices survive save/reopen, subsequent splits, speed changes, and picture stretching. Public preset changes and explicit custom-curve edits discard the affected internal slice.

## Editing API

All project mutation methods validate atomically and address main or overlay clip IDs:

- `setFramingKeyframe(clipID:at:transform:) throws -> UUID` inserts or edits a key at source time; first activation seeds start/end poses from the current appearance.
- `updateFramingKeyframe(clipID:keyframeID:transform:) throws` updates a key and all members of its link group, without changing any local time.
- `linkFramingKeyframes(clipID:keyframeID:otherClipID:otherKeyframeID:useOtherTransform:) throws` joins both complete existing groups, or creates a group for unlinked keys. `false` chooses the selected key's pose; `true` chooses the other key's pose. All members receive that explicit winning pose; local key times, easing, curves, and identities stay unchanged. Invalid IDs and linking a key to itself throw without mutation. Core accepts any visual clips; neighbor/lane restrictions belong to UI. Seed unkeyed targets using `setFramingKeyframe` in the same candidate/history transaction before linking.
- `setFramingEasing(clipID:keyframeID:incoming:outgoing:) throws` updates only local timing settings. Changing incoming clears the previous chronological key's custom curve/timing slice; changing outgoing clears the selected key's custom curve/timing slice. Unchanged values preserve those curves, including when the other preset changes. Linked peers never inherit motion settings.
- `setFramingCurve(clipID:keyframeID:points:) throws` sets the outgoing segment's normalized custom dots; `nil` explicitly restores the current presets (and clears any inherited timing slice).
- `unlinkFramingKeyframe(clipID:keyframeID:) throws` detaches just the selected key; `removeFramingKeyframe(clipID:keyframeID:) throws` removes just the selected key. Unlink/removal/reset clear orphan single-member link IDs without changing surviving poses or times.
- `framingLinkPeerCount(clipID:keyframeID:) -> Int` reports actual other members for an accurate UI linked-state label, including after direct lane deletion. `removeOrphanedFramingLinks()` may be called after directly deleting clips from either lane.
- `setStillDuration(clipID:duration:) throws` changes timeline duration by moving source-out and stretches key times about source-in. Linked peers retain independent timestamps.
- `moveFramingKeyframe(clipID:keyframeID:to:) throws` changes only the selected key's source time; duplicate times are rejected. `resetFraming(clipID:) throws` removes local keys/links and restores zoom 1.
- `Clip.independentFramingCopy() -> Clip` creates a fresh clip ID, fresh key IDs and removes every inherited link for unrelated duplication.
- `split(at:)`, `splitOverlay(_:at:)`, and interior `insertVideoRange(mediaID:sourceIn:sourceOut:at:)` split framing using the interpolated source-time boundary pose. Image ranges are supported by `insertVideoRange`.

At a split, keyed paths are partitioned and receive a shared link ID at the exact boundary. Only that pose is shared; local IDs, timestamps, and other keys remain independent. Offscreen keys on the opposite side of the split are removed, preventing stale copies from overriding a linked edit. Existing links at retained endpoints survive repeated splits. Splitting unkeyed clips seeds constant start/boundary/end poses from the legacy zoom, so split-then-animate also has a linked boundary. This neutral camera transform preserves the legacy fit/fill appearance. Unedited/unkeyed old clips remain on their original render path.

## Image import and rendering

`StillImage.load(from:maximumDimension: Int? = nil) throws -> CGImage` is the UI convenience loader (nil means full size). `StillImage.importMedia(from:) throws -> MediaItem` validates decoding and returns `.image` with 5-second nominal duration. `StillImage.image(at:) throws -> CGImage` returns EXIF-oriented pixels; `thumbnail(at:maxPixelSize: = 480)` returns oriented thumbnail pixels. `isSupported(_:)` recognizes supported still file types.

Preview and export share the custom compositor. A tiny generated video carrier schedules still frames; the compositor uses decoded original image pixels rather than carrier pixels. No derivative is persisted in the project package. Image orientation is normalized before camera transforms. The existing 600-tick timeline and fractional speed safeguards remain unchanged.

## Motion/link enhancement verification

Verified 2026-11-29 on macOS/Apple Silicon: `swift test --filter 'FramingTests|ProjectTests|StillImageTests|MediaTests/testPortableSaveReplaceAndReopen'` passed **44 tests, zero failures**, exit 0. Log: `.build/framing-motion-core-tests.log`. This comprises 18 framing model tests, 20 existing project tests, five existing generated-image rendering/export tests, and the portable-save test.

Focused additions cover explicit arbitrary-key links (including cross-lane), merging two groups with either conflict winner, preserving the remaining group after unlink, new ease/ease versus legacy linear decode, all nine incoming/outgoing preset combinations, numeric custom interpolation, invalid finite/monotonic inputs, unique cloned dot identities, changed-versus-unchanged preset curve clearing, repeated analytic/custom splits, exact existing-key and overlay splits, flat initial/final progress, trimmed duration stretching, persistence, and unkeyed neutral regression. A previous linear-only assertion now expects the correctly preserved eased timing following a linked pose edit. IDE diagnostics for changed framing code/tests and `git diff --check` passed.

These are core checks only: native graph gestures, timeline selection, neighbor selection, undo/redo integration, and new UI interaction validation remain parent-owned. The existing still-rendering suite passes, but no new exhaustive preset-specific export-pixel matrix is claimed.

## Original pictures/framing verification (before motion enhancement)

Verified 2026-11-29 on macOS/Apple Silicon:

- `swift build --target CutRoomCore`: passed.
- Focused `FramingTests`, `StillImageTests`, and existing `ProjectTests`: passed after a regression exposed a sub-pixel difference in the neutral camera transform. Neutral framing now uses the original static transform sequence.
- Final `swift test`: **52 tests, 0 failures**, including the existing fractional-speed/timing preview/export safeguards. Log: `.build/framing-full-tests.log`.
- IDE diagnostics: none in core/tests. `git diff --check`: passed.

| Requirements | Evidence |
| --- | --- |
| REQ-001, REQ-002 | Original PNG/TIFF fixtures; EXIF-6 orientation; aspect-preserving thumbnails; invalid image rejection; default five seconds stretched to eight; virtual source ranges beyond media duration; still-only preview/export decoding. |
| REQ-003, REQ-007 | Source-time pan/zoom/rotation interpolation; speed/trim anchoring; static legacy fit/fill pixel equivalence; rotated-video framing; schema 1–6 migration to 7; invalid values rejected atomically. |
| REQ-005, REQ-006 | Unkeyed split-then-animate; keyed/repeated splits; offscreen trim anchors; only shared boundaries update bidirectionally; local key moves/removal/unlink/reset; independent duplication; stretched picture boundary timestamps remain independent; portable save/reopen. |
| REQ-008 | Sampled preview versus decoded export pixels, animated picture/video overlays, mixed transitions, transparency, portrait aspect-fit, camera-center positioning and inverse camera rotation. Both exporter paths exercised. |

Picture stretching materializes interpolated current-range endpoints before rescaling visible keys. Hidden earlier keys remain in place; hidden later keys move by the endpoint delta. This preserves the visible path without negative offscreen key times or stale keys intruding on an extended interval. Ordinary video trims/speeds never rewrite key times.

### Core-owned files

- Added: `Sources/CutRoomCore/Framing.swift`, `FramingRenderer.swift`, `StillImage.swift`.
- Updated: `Sources/CutRoomCore/Project.swift`, `TimelineEditing.swift`, `CompositionBuilder.swift`, `Effects.swift`.
- Added tests: `Tests/CutRoomCoreTests/FramingTests.swift`, `StillImageTests.swift`.
- Updated tests: `ProjectTests.swift` (schema expectations), `MediaTests.swift` (schema expectation and repository-local fixture directory).
- Design: this document. No app files, existing README/development docs, saved user projects or user media were modified by the core task. No commits.

### Boundaries and remaining coverage

Native camera gestures, selection/seek behavior, undo/redo and application recovery integration belong to the parent UI task. Tests exercise generated PNG and oriented TIFF; other ImageIO-supported file types rely on macOS decoding and are not individually certified. Animated image formats intentionally use only their first frame. Use `framingLinkPeerCount` rather than the presence of an ID for linked-state labels, and `removeOrphanedFramingLinks()` after direct lane deletion. Call `independentFramingCopy()` rather than copying linked key identities when duplicating an unrelated clip.
