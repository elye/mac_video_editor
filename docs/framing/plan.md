# Implementation plan: pictures and animated framing

**Date:** 2026-11-29

**Specification:** [spec.md](spec.md)

**Core design:** [design.md](design.md) — core worker owns the persisted model/rendering contract; integration consumes that contract.

## Summary

Deliver a complete native editing path: import a still → add a five-second clip → change duration → edit start/end/intermediate camera frames → split with a linked boundary → unlink if desired → save/reopen/export. Reuse the same camera animation for existing video and visual overlay clips, without changing old projects' appearance.

## Technical context and constraints

- Swift package, SwiftUI/AppKit UI, AVFoundation composition/player/export, Core Image rendering; macOS 14+.
- Portable JSON project package plus original local media; no dependencies, external media upload or new cloud service.
- Existing `EditorStore.edit` supplies validated candidate mutations, recovery, preview rebuilding and history. Framing operations must enter through it, not mutate shared state outside history.
- Existing 600-tick timing and video-instruction validation remain mandatory. Camera animation evaluates from clip-local source time rather than instruction-segment time.
- No separate constitution or topology artifact exists. Governing constraints are the confirmed specification and existing native architecture: backward-compatible load, original-media preservation, consistent preview/export and atomic history.
- No framework migration is involved; the migration-guideline catalog has no applicable transformation. No stack or dependency upgrade is authorized.

## Implementation steps and tasks

### P1 — Foundation and persisted behavior

Requirements: REQ-003, REQ-005, REQ-006, REQ-007. Design input: core framing model, validation and split contracts in [design](design.md).

- [x] T001 [Plan:P1] Add optional framing data and source-time interpolation in `Sources/CutRoomCore/Framing.swift`; migrate schema reads without changing old visual defaults in `Project.swift`.
- [x] T002 [US3] [Plan:P1] Implement model APIs to enable/add/edit/remove/reset keyframes, link split boundaries, unlink and create independent duplicates; route main/overlay splits and range insertion through shared splitting in `Project.swift`, `TimelineEditing.swift` and `Framing.swift`.
- [x] T003 [US4] [Plan:P1] Add focused model regressions in `Tests/CutRoomCoreTests/` for interpolation, trim/speed, repeated splits, linked/unlinked edits, duplication, validation and persistence.

### P2 — Still-image rendering

Requirements: REQ-001, REQ-002, REQ-007, REQ-008. Depends on P1. Design input: still decoder and composition carrier in [design](design.md).

- [x] T004 [US1] [Plan:P2] Add oriented image decoding, image media validation and duration editing in `Sources/CutRoomCore/StillImage.swift` and `Framing.swift`.
- [x] T005 [US1] [Plan:P2] Extend `CompositionBuilder.swift` and `Effects.swift` to render stills and animated camera transforms consistently across preview/export, transitions, overlays and aspect ratios.
- [x] T006 [US1] [Plan:P2] Add generated-media regression tests in `Tests/CutRoomCoreTests/` checking decoded preview/export pixels and invalid images, not merely successful composition construction.

### P3 — Native import and camera editor

Requirements: REQ-001, REQ-002, REQ-003, REQ-004, REQ-005, REQ-006. Depends on the P1 public contract; may proceed alongside P2 on separate app files.

- [x] T007 [US1] [Plan:P3] Integrate image import, source preview, thumbnails, picture filter, add and overlay actions in `Sources/CutRoom/EditorStore.swift` and `EditorView.swift`; reject image-to-audio drops explicitly.
- [x] T008 [US2] [Plan:P3] Add history-backed framing commands and still duration commands in `EditorFraming.swift` and `EditorStore.swift`; use shared split and independent duplicate APIs.
- [x] T009 [US2] [Plan:P3] Create `Sources/CutRoom/FramingEditorView.swift`: frame selection/time, add/start/end/remove/reset/unlink controls, an oriented source image with draggable/resizable camera rectangle, and numeric center/zoom/rotation controls. Use draft gesture state and commit one undoable mutation on release. Camera editor is a resizable-in-layout native sheet with room to operate; existing movie viewer remains the playback authority.
- [x] T010 [US1] [Plan:P3] Integrate picture duration and framing entry points into `InspectorView.swift`; hide irrelevant picture source-audio/speed settings. Adapt picture timeline edge extension and framing markers in `TimelineView.swift` without changing audio editing behavior.

### P4 — Integration, evidence and user documentation

Requirements: REQ-006, REQ-007, REQ-008. Depends on P1–P3.

- [x] T011 [US4] [Plan:P4] Add native framing flows to `Sources/CutRoom/NativeSmoke.swift`: import/default duration, camera gesture, keyframe edits, linked split, unlink, undo/redo, save/reopen, playback and export. Keep private media out of fixtures.
- [x] T012 [Plan:P4] Run focused tests, build the app, run native flow; then run existing suite/native regressions and resolve introduced failures. Record exit codes and precise limitations below.
- [x] T013 [Plan:P4] Update `README.md` and `docs/development.md` with usage, schema, coordinate/timing/link contracts and validation. Update this task list and requirement mapping with actual evidence.

## Project structure / ownership

- Core worker: `Sources/CutRoomCore/`, `Tests/CutRoomCoreTests/`, [design](design.md).
- Integration owner: `Sources/CutRoom/`, specification/plan/checkpoints, README/developer docs and native validation.
- No overlapping source edits; public API changes communicated before UI integration. No automatic commit or push.

## Testing strategy

- **App type:** native desktop; no HTTP service, browser, database or authentication layer. Docker/Node/Playwright are not applicable, not substituted fallback tiers.
- **Primary stack:** existing `swift test`, `zsh scripts/build-app.sh`, native AppKit smoke driver, AVPlayer video output and generated/exported frame decoding.
- **Journeys:** still-only duration/export; multikeyframe photo/video animation; bidirectionally linked split/unlink; history/portable reopen; old timing/transitions/audio behavior.
- **Test assets:** existing XCTest and native smoke suites reused with targeted additions; original images/movies generated locally in unique temporary test directories. No user project/media copied or modified. XCTest removes temporary media; native smoke evidence remains under ignored `.build/`.
- **Pass criteria:** commands exit zero and report matching PASS counts; both preview/export produce meaningful matching transformed content; a mouse drag changes a framing value; one undo restores that gesture; persisted links synchronize after reopen. Build-only validation is insufficient.
- **Native prerequisite:** logged-in macOS graphical session. If unavailable or event delivery fails, record the exact failure and leave interaction validation unverified; do not replace it with a browser test or claim success from `open` exit alone.
- **Known boundaries:** no exhaustive image-format/device/color-management certification; no performance target for every image size; VoiceOver and all resize handles need separate manual acceptance unless actually exercised.

## Requirement mapping

| Requirement | Plan items | Implementation evidence |
|---|---|---|
| REQ-001 | P2, P3 | Image decoder; import/thumbnail/filter/add paths; native import test |
| REQ-002 | P2, P3 | Duration operation/inspector/timeline; still composition and exported frames |
| REQ-003 | P1, P2, P3 | Source-time framing interpolation; renderer; native frame editor |
| REQ-004 | P3 | Camera rectangle gestures and numeric/time controls; native gesture check |
| REQ-005 | P1, P3 | Shared split helper, linked transform update/unlink and native/model tests |
| REQ-006 | P1, P3, P4 | Project persistence/history; split/duplicate/reopen tests |
| REQ-007 | P1, P2, P4 | Old-schema tests, source-time animation, input validation and existing regressions |
| REQ-008 | P2, P4 | Generated rendered-pixel tests, native player/export checks and documented evidence |

## Execution evidence

- App integration: `swift build` and `zsh scripts/build-app.sh` passed (exit 0).
- Focused native framing flow passed (exit 0 and explicit `NATIVE SMOKE PASS`): `.build/framing-native-final.log`. Real camera pan/corner resize, atomic undo, duration, linked split/unlink, portable reopen, video/picture overlays, independent duplication, moving player frames and decoded export were exercised.
- Full native suite passed (exit 0 and explicit `NATIVE SMOKE PASS`): `.build/framing-native-full-2.log`. Existing range insertion, audio insertion/automation, music-inspector range, transitions/overlays, lyrics/export and fractional-timing preview regressions remained passing.
- Initial native event attempts missed a camera drag and a music-inspector click. Focus activation/settling and explicitly scrolling the inspector graph into view preceded successful reruns. These are graphical input tests and need an available desktop session.
- Editor diagnostics found no errors; `git diff --check` passed.
- Final `swift test`: **52 tests, zero failures**, exit 0; `.build/framing-full-tests.log`. This includes unkeyed picture/video split-then-animate, repeated splits, hidden anchors, duration stretching, schema migration, neutral framing pixel equivalence and both exporter paths.
- Final integrated app rebuild and **full native suite** passed, exit 0: `.build/framing-native-complete.log`. In addition to the flows above, native checks verify split-before-enabling, deletion clearing orphan links, and undo restoring both linked pieces.
- No exhaustive image-format, VoiceOver, all-four-handle or manual footage certification is claimed. Core fixtures explicitly cover PNG and oriented TIFF; other formats rely on ImageIO. The new UI has real pan and one corner-resize coverage, not exhaustive interaction automation.

### Final verdict

| Tier | Result | Exit code | Evidence |
|---|---|---|---|
| Native build/startup | PASS | 0 | Signed bundle build; native window and ready player |
| Core tests | PASS | 0 | 52 passed, 0 failed; generated pixels, timing, persistence and model validation |
| Native end-to-end | PASS | 0 | Full existing suite plus picture/video framing flows; explicit PASS marker checked |
| Browser/infrastructure | Not applicable | — | Native macOS desktop app; no browser/server/database or authentication |

**Overall: PASS within the stated coverage boundaries.** User projects/media were not altered.

## Historical follow-up: explicit links, easing and slider dots

This follow-up is historical and superseded by the simplification below. It supported any selected frame linked to any frame in the previous/next clip, separately editable incoming/outgoing easing, an advanced dot curve, and selectable/draggable frame dots in the editor and timeline.

- Explicit links merge existing groups. Differing camera poses require choosing the current or target pose; unlink detaches only the selected frame. Neighbor discovery stays in the same lane (main timeline order, or overlays ordered by start time).
- Schema 8 preserves old linear keyframes and defaults new keys to ease/ease. Linear and exponential presets and normalized monotone custom progress dots share the preview/export interpolation path. Split timing slices preserve existing animation rather than restarting its easing.
- The framing time slider and picture/video timelines share one dot control. Time dragging is atomic, endpoints fixed, and crossing neighbors prevented. Video audio envelopes retain their original editing height.
- Core regressions cover explicit group merging/conflict winners, unlink, legacy decode, easing/curve validation, interpolation, cloning and split/stretch behavior. Native checks add actual slider-dot dragging, custom graph double-click insertion and dragging, undo/redo, explicit video-to-picture linking/unlink, and saved/exported eased pictures.

### Follow-up validation

| Tier | Result | Exit code | Evidence |
|---|---|---|---|
| Native build | PASS | 0 | `.build/framing-motion-build.log` |
| Core regression suite | PASS | 0 | **59 passed, 0 failed**; `.build/framing-motion-all-tests.log` |
| Focused native framing | PASS | 0 | `.build/framing-motion-smoke-5.log`; explicit PASS marker |
| Full native regression suite | PASS | 0 | `.build/framing-motion-full.log`; explicit PASS marker |
| Browser/infrastructure | Not applicable | — | Native desktop; no browser/server/database |

Early native runs identified an incomplete synthetic double-click, desktop activation contention, and a motion-picker binding indexing a removed clip. The double-click now sends both clicks, activation checks the test window, and the picker captures its rendered frame list. Final focused and full runs pass, including changing projects after closing the motion panel.

The link conflict alert's individual buttons, every preset combination's exported pixels, exhaustive keyboard/VoiceOver controls, overlapping-overlay neighbor choices, and all timeline zoom levels have not received exhaustive UI acceptance. Advanced curves were piecewise linear without reverse progress or overshoot. Tests use only generated media and isolated projects; ordinary user projects are untouched.

## Current follow-up: simplified boundary links and motion controls

- Removed the Advanced Motion Curve editor; retained independent Ease, Linear and Exponential presets.
- Restricted links to this clip's start ↔ previous clip's end and this clip's end ↔ next clip's start. Separate named Previous/Next rows show the neighbor and link state, offer independent removal, and ask which boundary pose to retain when poses differ. Intermediate frames cannot link.
- Per the user's migration choice, opening or recovering projects converts custom curves to stored presets and removes unsupported links. Legacy groups become independent valid endpoint pairs. Preset split timing slices remain intact. Normal edits only normalize links; insertion also clears pairs separated by the new clip before publishing the core candidate.
- Fixed final-dot loss from strict source-range filtering and narrow rail layout. The frame list and rail share tolerant visible keys; clamped positions, adaptive hit insets and end-dot stacking keep the final dot selectable.

### Simplification validation

| Tier | Result | Evidence |
|---|---|---|
| Packaged native build | PASS | `.build/framing-simplify-build.log`, exit 0 |
| Full core regression suite | PASS | **66 tests, zero failures**; `.build/framing-simplify-tests.log`, exit 0 |
| Focused native framing | PASS | `.build/framing-simplify-smoke.log`, explicit `NATIVE SMOKE PASS` |
| Full native regression suite | PASS | `.build/framing-simplify-full.log`, explicit `NATIVE SMOKE PASS`, exit 0 |

Native checks cover preset undo/redo, independent previous/next link removal, and selecting the final dot with a `sourceOut + 1e-7` key on clipped 180px and 24px rails. Existing camera gestures, split, persistence, decoded export, speed/transition preview and audio checks remain passing. Core regressions cover link restrictions, migration, independent pairs, invalid-link cleanup and boundary roundoff. The initial full core run exposed insertion retaining a link between separated split halves; insertion now normalizes before validation, and the original save/reopen regression passes with added pre-save unlink assertions.

No exhaustive UI acceptance of every conflict-alert button, VoiceOver navigation, every timeline zoom or every exported easing combination is claimed. Only generated fixtures and isolated projects were used; personal projects were not modified.

## Current follow-up: live framing and direct rotation

- Framing pan/zoom/rotation sliders now draft continuously into the camera rectangle and a camera-only rendered preview, committing once on release. Explicit SwiftUI slider gestures retain keyboard and accessibility adjustment support.
- Scrubbing the framing rail updates the interpolated pose and original picture/video frame without changing keyframes. Video image generation requests the exact source time; still decoding is keyed by media identity rather than scrub position.
- Added a draggable round rotation handle above the camera rectangle. Angular drag movement preserves pan/zoom and supports repeated rotations from an already-rotated pose.
- The small live preview reuses the core `FramingRenderer.apply` fit/fill and transform implementation; titles, effects, transitions and other overlays remain the main viewer/export's responsibility.

### Live framing validation

| Tier | Result | Evidence |
|---|---|---|
| Packaged native build | PASS | `.build/framing-live-build.log`, exit 0 |
| Targeted core framing/rendering tests | PASS | **23 tests, zero failures**; `.build/framing-live-tests.log`, exit 0 |
| Focused native framing | PASS | `.build/framing-live-verified.log`, explicit `NATIVE SMOKE PASS`, exit 0 |
| Full native regression suite | PASS | `.build/framing-live-full.log`, explicit `NATIVE SMOKE PASS`, exit 0 |

New native gestures verify all four sliders change rendered pixels before release without mutating the project, commit the shown pose, and undo/redo atomically. Rotation checks cover 0→90→45 degrees, draft preview, unchanged pan/zoom and separate undo steps. Picture and video scrub checks verify interpolated framing, changed rendered pixels and no model edits. Existing split, linking, duration, persistence, export and fractional-speed/transition checks remain passing.

Desktop foreground contention required an isolated copy with a distinct test bundle identifier and explicit activation of that test process. An initial native slider attempt did not deliver live draft updates under the native harness; the explicit gesture-backed sliders pass the exact pre-release pixel tests. A transformed AppKit debug probe caused a layout assertion at a right-angle rotation; that test-only probe was removed, and the actual handle is now exercised using its geometric position. No ordinary app instance or personal project was stopped or modified.

Keyboard/VoiceOver adjustments are implemented but not exhaustively interaction-tested. This validation covers generated fixtures, not every image format or large-media performance target.
