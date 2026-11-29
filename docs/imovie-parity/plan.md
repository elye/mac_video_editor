# Implementation Plan: iMovie for Mac feature gaps

- **Date**: 2026-11-29
- **Status**: Phase 1 implemented and validated; remaining phases are proposed backlog, not parity certification
- **Spec**: [Evidence, feature gaps, and requirements](spec.md)
- **Baseline**: `b7e98de`
- **Scope decision**: User selected comprehensive iMovie for Mac comparison with phased implementation.

## Summary

Preserve CutRoom's existing editing, rendering, lyrics, and export behavior. Build everyday editing and media-management workflows before template breadth and computationally expensive video repair. Avoid a wholesale rewrite. Each phase should deliver a usable workflow, not merely new model fields or inspector controls.

## Technical Context

- **Language/platform:** Swift tools 6.0 with Swift 5 language mode; macOS **14+**, as declared in [Package.swift](../../Package.swift). Preserve that floor; newer specialized APIs require availability guards or an explicit approved support change.
- **Architecture:** SwiftUI/AppKit app target → main-actor [EditorStore](../../Sources/CutRoom/EditorStore.swift) → Codable [Project](../../Sources/CutRoomCore/Project.swift), transactional [ProjectStorage](../../Sources/CutRoomCore/ProjectStorage.swift), [CompositionBuilder](../../Sources/CutRoomCore/CompositionBuilder.swift). The existing custom [FrameCompositor](../../Sources/CutRoomCore/Effects.swift#L114) already serves playback/export. **No new compositor is needed merely to add PiP or transitions.**
- **Render stack:** AVFoundation decode/compose/audio mixing, Core Image effects, Core Text/AppKit text rasterization, custom reader/writer [MovieExporter](../../Sources/CutRoomCore/MovieExporter.swift). No external package dependencies.
- **Persistence:** version 6 `.cutroom` directory packages with copied media; old versions 1–5 migrate. Recovery JSON is separate, absolute-path based. Current save copies all library assets every time and open rejects missing media before editor recovery can offer relinking.
- **Timing:** main clips are sequential with overlapping transitions; schedule uses 600 ticks/second. Transition `durationFrames` currently means **1/30-second units**, independent of selected export fps. Audio and overlays have absolute starts; volume/lyric cues use source time. Preview remains 30 fps while output may be 24/25/30/60 fps.
- **Existing limits:** eight overlay clips per project, constant video speed 0.25–4×, no independent audio speed field, main-video duration truncates audio/overlay tails. Preserve old files' semantics unless a versioned migration explicitly changes them.
- **Do not duplicate:** undo/redo, recovery, portable packaging, volume automation, 19 transition styles, PiP/split/cutaway, offline lyrics, 4K/custom-fps/multiple-codec exports already exist. Build on them.
- **Design evidence:** the source-linked inventory in [spec](spec.md#current-cutroom-inventory-and-parity-gaps), [development guide](../development.md), and [existing transition proposal](../transitions-plan.md). Historical reconstruction/export descriptions are not the current implementation baseline.

## Constitution Check

No project constitution or clarification artifact was found in the project guidance search. Apply these constraints: native macOS app; existing projects remain readable; original or explicitly licensed assets only; no proprietary iMovie project parsing; no network service required for core editing; preview/export consistency; visible failures rather than silent media loss. These constraints govern each implementation batch.

## Applied Guidelines

The available migration-guideline catalog contains Java/Struts/Spring transformations, not Swift/macOS rules. None applies. Use the existing project's conventions and public Apple APIs; do not introduce a web stack, database service, or third-party codec engine without a demonstrated need.

### API feasibility references

These are candidate implementation tools, not evidence that the corresponding CutRoom features already exist:

- [AVVideoCompositing](https://developer.apple.com/documentation/avfoundation/avvideocompositing): a custom compositor can be used by playback, export, and image generation. Prototype before replacing the current rendering path; HDR/wide-color capabilities must be handled explicitly.
- [AVAudioEngine](https://developer.apple.com/documentation/avfaudio/avaudioengine): audio-node graphs and manual rendering can support shared audio processing. Preview/export synchronization still requires application work.
- [PhotoKit](https://developer.apple.com/documentation/photokit): access to Photos-managed assets, including iCloud-backed assets. Permission, download, cancellation, and offline behavior are separate requirements.

No API above is assumed to provide a one-call iMovie-equivalent stabilization, denoising, or color-matching implementation.

## Planning policy and release gates

- **Small vertical slices:** complete import/edit → preview → save/reopen → export for one representative fixture before expanding a feature's preset catalog.
- **Dependencies, not document order:** a later feature may proceed in parallel only after its model/rendering prerequisites land and shared-file ownership is agreed. The dependency table below is authoritative.
- **Persistence:** assign schema migrations and defaults to every new persisted field; retain a pre-migration recovery copy. Unknown future formats must fail safely rather than open as an empty project.
- **Time domains:** explicitly distinguish source time, clip-local presentation time, and project time. Trimming, retiming, transitions, attached audio, and lyrics must use the same mapping.
- **Render contract:** do not mark a feature complete when it appears only in the live SwiftUI overlay. The saved project and rendered export must reproduce it.
- **Derived data:** thumbnails, waveforms, analysis results, reverse-media caches, and rendered intermediates are regenerable, cancellation-aware caches, not the only copy of user media.
- **Asset rights:** supply original titles, maps, themes, trailer layouts, music, and effects, or assets whose licenses explicitly permit redistribution. Apple bundles are not an asset source.
- **Scope control:** advanced analysis features use time-boxed feasibility checks. A failed check yields a documented limitation and decision, not an undocumented promise or unrelated rewrite.

## Testing Strategy

This section specifies implementation validation policy. Actual completed checks are recorded per batch and in the completion section below.

- **appType:** native macOS desktop, not a web application.
- **Tooling observed:** Swift 6.4 targeting arm64 macOS; Xcode developer directory configured. Deployment compatibility must still be checked on the project's minimum supported macOS version, not just this development machine.
- **primaryValidationStack:** the existing Swift package test runner, deterministic AVFoundation media fixtures, the repository's native smoke workflow, and interactive macOS verification for gestures, permissions, device input, and accessibility. Use the existing test runner rather than adding a parallel framework.
- **External dependency strategy:** real temporary local media and project files in unique per-run directories; generated color frames, numbered frames, tones, and silence instead of copyrighted clips; fake permission/device responses for deterministic logic checks plus real-device manual checks for platform integration. No database, broker, server, or cloud service is needed for core editing.
- **Test infrastructure:** extend existing core model/media tests and existing fixture helpers for the changed behavior. Do not add scaffold-only tests, a browser runner, or a separate test package simply to satisfy a generic migration template.
- **Execution rule:** first record the existing baseline when implementation begins, then run the smallest affected test selectors per task. Record command, exit code, passed/failed/skipped counts, fixture parameters, and output checks. Run the full existing suite at phase release boundaries; failures introduced by the phase block release.
- **Evidence rule:** an export session returning success is insufficient. Reopen the resulting file and verify tracks, dimensions, duration, frame cadence, representative rendered frames, and audio samples relevant to the feature.

### Capability/fallback matrix

| Capability | Primary validation | If unavailable | Remaining limitation |
|---|---|---|---|
| Native media frameworks/toolchain | macOS Swift/AVFoundation tests | Document blocker; do not substitute Linux/web mocks for rendering | Media behavior unverified |
| Interactive GUI | Built app and native smoke/manual workflows | Core/model/media checks continue | Dragging, focus, VoiceOver, permission sheets unverified |
| Photos/microphone/camera | Opt-in authorized library/device fixtures | Stub logic and permission-denied flows | Real-device/Photos integration unverified |
| High-resolution/codec support | Export and reopen supported profile on target hardware | Disable unsupported combination with explanation | That profile remains unsupported, not implicitly passed |
| Browser/infrastructure | Not applicable: no HTML UI or external service | Not applicable | Do not install Docker/Node/Playwright for this plan |

### Critical journey acceptance

1. **Durable editing:** import → range selection → trim/split/move → undo/redo → save/reopen. Clip order, bounds, transitions, attachment offsets, and titles are restored without silent loss.
2. **Audio production:** detach source audio → record narration → mix/duck → export/reopen. No accidental doubled source audio; dialogue remains synchronized within one output frame; cancellation leaves no orphan take.
3. **Visual composition:** crop/retime → add title and connected video → transition → export/reopen. Compare representative frames before, during, and after boundaries, including rotated portrait footage and differing source sizes.
4. **Portable project:** consolidate → move project folder → reopen with original paths unavailable → relink a missing asset. User edits survive; inaccessible media is identified by name, not discarded.
5. **Delivery:** choose a supported export profile → export → cancel a second export → retry. First output is playable, cancelled output is not reported as complete, and retry does not overwrite an unrelated file without confirmation.

Use per-test temporary directories and explicit teardown; preserve only failure artifacts in a user-approved location. No private Photos content, microphone recordings, or camera footage should become committed fixtures. Every final phase report must separate model checks, decoded-media checks, GUI observations, and unverified platform/hardware cases.

### Existing assets and future commands

Reuse [ProjectTests.swift](../../Tests/CutRoomCoreTests/ProjectTests.swift), [MediaTests.swift](../../Tests/CutRoomCoreTests/MediaTests.swift), [DemoMedia.swift](../../Sources/CutRoomCore/DemoMedia.swift) and [NativeSmoke.swift](../../Sources/CutRoom/NativeSmoke.swift). This is incremental feature work, not a test-framework migration. New regression cases belong in those existing suites when their behavior changes.

```sh
# At implementation start / release boundary:
swift test
# During implementation choose the smallest relevant existing suite or case:
swift test --filter ProjectTests
swift test --filter MediaTests
# Native UI verification requires a logged-in macOS graphical session:
zsh scripts/build-app.sh
dist/CutRoom.app/Contents/MacOS/CutRoom --smoke-test
```

## Implementation Steps and Task Breakdown

Checked tasks below are implemented with evidence in the [Phase 1 batch report](batch-report.yaml) and [implementation checkpoint](checkpoints/tasks-to-impl.yaml). Unchecked tasks remain **proposals**. New filenames in unchecked tasks identify intended responsibilities, not files already present. Each item consumes the matching source/Apple evidence and user story in the spec. Relative effort is M = localized model/UI/render work; L = multiple integrated workflows; XL = algorithm/platform uncertainty. These are comparative sizes, not calendar estimates. Each task includes its directly affected regression checks under the testing policy; do not create a separate generic testing phase that delays verification.

### Phase 1 — Preserve behavior and formalize edit timing

**P1.1 — Timing/migration contract and smallest vertical slice**

Requirements: REQ-001. Effort: M. Prerequisites: none.

The controlling subsystem is the shared timeline schedule. **Hypothesis:** an explicit source/clip/project time mapping can support insertion and later attachments/retiming without changing existing transition, envelope or lyric output. **Cheapest check:** insert a selected range into a trimmed 2× clip away from an overlap; verify source bounds, unchanged surrounding transition duration, lyric/gain mapping, one-step undo, save/reopen and decoded boundary frames. Implement this slice before a broad timeline UI overhaul.

- [x] T001 [Plan:1.1] Record existing test results and representative saved-project/render fixtures; document source/clip/project time and 30-fps legacy transition-unit contracts in `docs/development.md`, using `Project.swift`, `Transitions.swift`, `Lyrics.swift`, and existing model/media tests as the baseline. Do not change export rate semantics to make a test pass.
- [x] T002 [Plan:1.1] Introduce narrowly scoped `Sources/CutRoomCore/TimeMapping.swift` and `TimelineEditing.swift` helpers for current constant-speed mapping and atomic range insertion; route through `EditorStore.edit`, preserve migrations, and execute the vertical-slice acceptance check before expanding functionality.

### Phase 2 — Make everyday timeline editing precise

**P2.1 — Real filmstrips, waveforms, selection and precision edits**

Requirements: REQ-004, REQ-005, REQ-006. Stories: US1. Effort: L. Prerequisites: P1.1.

Keep media caches separate from project data. Define a project edit timebase rather than assuming the output fps should change edit geometry; preserve legacy 30-fps behavior. Draft proposed interactions: selection is within one clip, dragging can snap to playhead/neighbor edges, and replacements explicitly choose incoming duration or existing duration anchored at start/end. These interaction details must be reviewed before coding the complete UI.

- [ ] T003 [US1] [Plan:2.1] Add bounded, cancellable `Sources/CutRoom/MediaAnalysisCache.swift` for time-sampled thumbnails and decoded audio peaks; replace repeated thumbnails in `TimelineView.swift` and add clearly distinct waveform/volume rendering. Check trim/speed/zoom cache invalidation and stereo/silent media.
- [ ] T004 [US1] [Plan:2.1] Add selection/range state to `EditorStore.swift`, source-range UI to `EditorView.swift`, snapping/frame navigation to `TimelineView.swift` and shortcuts to `CutRoomApp.swift`; keep text-field typing and existing commands unaffected.
- [ ] T005 [US1] [Plan:2.1] Complete `TimelineEditing.swift` range insert/replace/copy and fixed-duration source-shift operations; expose a focused `PrecisionEditorView.swift` and adjustment copying. Verify short replacements, absent handles, invalid overlap splits and atomic undo rather than silently clamping away edits.

**P2.2 — Connected audio/video and explicit edit consequences**

Requirements: REQ-007. Stories: US1, US4. Effort: L. Prerequisites: P1.1; full precision-editor integration follows P2.1.

Proposed policy: migrated audio/overlays stay absolute; newly detached/recorded audio connects to the source clip by default; background music remains absolute unless explicitly connected. Before deleting a parent, offer delete-attached versus detach-at-current-time. Specify split/replace behavior centrally; no UI-specific offset arithmetic. These are CutRoom design decisions, not claims about Apple's internal ripple rules.

- [ ] T006 [US1] [Plan:2.2] Add optional attachment metadata and resolution to `Project.swift`, `Overlay.swift` and `TimelineEditing.swift`; assign a new schema version, preserve legacy absolute starts, and define split/move/replace/delete remapping with no orphan references.
- [ ] T007 [US4] [Plan:2.2] Connect placement UI and independent audio/video boundaries in `TimelineView.swift`, `InspectorView.swift` and `EditorStore.swift`; have `CompositionBuilder.swift` and lyric scheduling consume resolved placements. Verify reordering/ripple with transition overlap, linked overlays and J/L-cut preparation.

### Phase 3 — Improve media management and add photos

**P3.1 — Libraries/events, durable autosave and relinking**

Requirements: REQ-002, REQ-003. Story: US2. Effort: L. Prerequisites: P1.1.

Retain portable packages as the interchange/save unit. Introduce an external library/project index rather than forcing all projects into a new monolithic database. Change missing-media handling into a validated diagnostic result usable by a relink UI; do not weaken path-containment checks. Decide copy-versus-reference ownership in the UI before any destructive library operation.

- [ ] T008 [US2] [Plan:3.1] Add `Sources/CutRoomCore/LibraryCatalog.swift` and `Sources/CutRoom/ProjectBrowserView.swift`; implement projects/events, media review/reject and event copy/move/merge/split operations; adapt `EditorView.swift` while maintaining project-local media compatibility.
- [ ] T009 [US2] [Plan:3.1] Extend `ProjectStorage.swift` for incremental staged saves, structured unavailable-media reports and explicit relink verification; add per-project recovery/debounced saved-project autosave in `EditorStore.swift`. Exercise disk-full, interrupted replacement, moved packages and metadata-only saves with unchanged assets.

**P3.2 — Still-image clips**

Requirements: REQ-008. Story: US3. Effort: M/L. Prerequisites: P1.1; independent of library UI.

- [ ] T010 [US3] [Plan:3.2] Extend `MediaKind`/source-duration rules in `Project.swift`, importer types in `EditorStore.swift` and portable storage; add image metadata/orientation and a user-set presentation duration without requiring an AV video track.
- [ ] T011 [US3] [Plan:3.2] Add a bounded still-image render source/cache in `CompositionBuilder.swift` and `Effects.swift`, retaining continuous composition timestamps. Support transitions, titles and overlays on stills; verify portrait orientation, alpha, huge inputs and save/reopen. Do not decode the image afresh every output frame.

**P3.3 — Photos, devices and camera capture**

Requirements: REQ-009, REQ-010. Story: US2. Effort: L/XL. Prerequisites: P3.1, P3.2; camera portion may wait until after core editing releases.

- [ ] T012 [US2] [Plan:3.3] Add `Sources/CutRoom/PhotosImporter.swift` with a native authorized picker and cancellable asset acquisition; update `EditorView.swift` and `Resources/Info.plist` only for permissions actually used. Validate denied access, offline iCloud media and revoked access after selection.
- [ ] T013 [US2] [Plan:3.3] Prototype supported built-in-camera capture and device/card ingestion in `Sources/CutRoom/CameraImporter.swift`; implement recording/import controls and permission/disconnect handling after a macOS 14 API/device check. Publish tested devices and unsupported legacy formats in `docs/development.md`; do not imply universal device support.

### Phase 4 — Framing and time effects

**P4.1 — Crop, rotate and Ken Burns**

Requirements: REQ-011. Story: US3. Effort: M/L. Prerequisites: P1.1; P3.2 for photo acceptance.

- [ ] T014 [US3] [Plan:4.1] Add normalized orientation-aware crop/rotation and start/end framing settings in `Sources/CutRoomCore/Framing.swift` and versioned `Project.swift`; apply them at composition time in `Effects.swift`, maintaining legacy centered zoom by default.
- [ ] T015 [US3] [Plan:4.1] Add crop/start/end handles and safe numeric alternatives in `EditorView.swift`/`InspectorView.swift`; preview outside-crop areas without changing export pixels. Verify a moving framing rectangle at start/middle/end on photos/video and at different output aspects.

**P4.2 — Freeze, reverse and variable speed**

Requirements: REQ-012. Story: US3. Effort: XL. Prerequisites: P1.1, P2.2, P3.2.

Implement freeze and constant custom speed first, then reverse, then range ramps. Negative scale factors are not a reverse-playback implementation. Time-box a reverse-frame/PCM cache prototype; render derived media in bounded chunks, keyed by source fingerprint and settings, with cancellation and cleanup. Use explicit piecewise mappings for ramps and source-anchored lyrics/gain points.

- [ ] T016 [US3] [Plan:4.2] Extend `TimeMapping.swift`/`Project.swift` and add `Sources/CutRoomCore/RetimingRenderer.swift` for custom/range speed, silent freeze and reverse; update `CompositionBuilder.swift` and `Lyrics.swift`. Validate discontinuities, transition handles, repeated frames and reverse source order.
- [ ] T017 [US3] [Plan:4.2] Add range-speed/freeze/reverse and preserve-pitch controls in `InspectorView.swift`/`TimelineView.swift`; share the pitch decision with `CompositionBuilder.swift` and `MovieExporter.swift`. Verify synchronized source audio, detached retimed audio and automation after split/trim/reopen.

### Phase 5 — Audio production

**P5.1 — Detach and record voiceover**

Requirements: REQ-013, REQ-014. Story: US4. Effort: L. Prerequisites: P2.2. Constant-speed detach can ship before P4.2; variable-speed detach must subsequently adopt its mapping.

- [ ] T018 [US4] [Plan:5.1] Add detach to `EditorStore.swift`/`TimelineEditing.swift`, retaining original source range, timing/gain/fades and attachment. Extend `AudioClip` as needed for retiming—copying `Clip.sourceIn/out` alone loses speed. Disable source contribution atomically and support independent trims/J/L edits in `TimelineView.swift`.
- [ ] T019 [US4] [Plan:5.1] Add `Sources/CutRoom/VoiceoverRecorder.swift` and `VoiceoverView.swift`, microphone usage description in `Resources/Info.plist`, and recorded-media insertion through `EditorStore.swift`; include device/meter/countdown/mute/monitor/cancel flows and local take cleanup.

**P5.2 — Ducking, range gain, enhancement and audio library**

Requirements: REQ-015, REQ-016. Story: US4. Effort: L/XL. Prerequisites: P5.1, P2.1; integrates P4.2 mapping when available.

Ducking can extend current volume ramps. EQ/noise reduction cannot be represented by gain alone; select a shared preprocessing/manual-render route with sample-rate/channel-layout/latency compensation. Benchmark a small prototype before committing to a new real-time playback engine. Do not replace the working AVPlayer pipeline merely for basic ducking.

- [ ] T020 [US4] [Plan:5.2] Add foreground/ducking settings and deterministic gain composition in `Project.swift`/`CompositionBuilder.swift`; support range gain gestures in `TimelineVolumeView.swift`. Check overlap of several foreground clips and interaction with existing volume points/fades.
- [ ] T021 [US4] [Plan:5.2] Prototype then implement `Sources/CutRoomCore/AudioProcessor.swift` for level enhancement, EQ, noise-reduction and audio effects; connect settings to `InspectorView.swift` and use identical processed audio for playback/export. Document measurable clipping, latency and noise-reduction limits.
- [ ] T022 [US4] [Plan:5.2] Add a small explicitly licensed/original sound catalog under `Resources/Audio/` with a license manifest; wire resources in `Package.swift`/`scripts/build-app.sh` as needed and expose preview/insertion in `EditorView.swift`. Verify packaged-app access and background-music duration handling.

### Phase 6 — Titles, backgrounds and travel maps

**P6.1 — Independent titles and original generated content**

Requirements: REQ-017, REQ-018. Story: US5. Effort: L. Prerequisites: P2.2, P3.2, P4.1.

Keep lyric tracks semantically separate from titles. A title that spans two clips must not inherit a source clip's fade/retime accidentally. Convert old static titles only if their pixels/timing remain equivalent; otherwise retain a compatible legacy render branch. Start with a small original style set, not a clone of Apple's asset catalog.

- [ ] T023 [US5] [Plan:6.1] Add `Sources/CutRoomCore/Titles.swift` and `TitleRenderer.swift` for independent ranges, typography, credits and deterministic animations; integrate migrations/validation in `Project.swift` and compose using `Effects.swift`. Preserve legacy static titles and lyric layering rules.
- [ ] T024 [US5] [Plan:6.1] Add `Sources/CutRoom/TitleEditorView.swift`, a timed title lane in `TimelineView.swift`, and formatted text controls; verify long/Unicode text and minimum-window/keyboard usability at each supported canvas size.
- [ ] T025 [US5] [Plan:6.1] Add `Sources/CutRoomCore/Backgrounds.swift` and generated-content selection in `EditorView.swift`; implement solid/gradient/pattern sources, then an original or redistributable map with route/label animation. Bundle any required assets/license metadata and verify offline/package relocation behavior.

### Phase 7 — Color and advanced compositing

**P7.1 — Color tools, keyed overlays and PiP motion**

Requirements: REQ-020, REQ-021. Story: US6. Effort: L/XL. Prerequisites: P2.2, P4.1.

Extend the existing compositor and overlay model. Position keyframes are a real iMovie requirement; arbitrary animation of every property is not. Keep image filtering deterministic at render time; analyze auto/reference color statistics outside the frame loop and save the resulting parameters. Green/blue screen must process source color/alpha before final blending, with a documented order relative to user color adjustments.

- [ ] T026 [US6] [Plan:7.1] Extend `ColorEffect` in `Effects.swift` with typed settings in `Project.swift` and manual/sampled/reference controls in `InspectorView.swift`; add cancellable auto/match analysis and reset behavior. Validate neutral color charts, mismatched exposures and scene changes without promising algorithmic identity to iMovie.
- [ ] T027 [US6] [Plan:7.1] Extend `Overlay.swift`/`Effects.swift` for PiP position keyframes, border/shadow, entry/exit presets and split slide-in; add viewer handles in `EditorView.swift` with numeric/keyboard equivalents. Preserve old static layouts and the eight-overlay limit until separately changed.
- [ ] T028 [US6] [Plan:7.1] Add `Sources/CutRoomCore/ChromaKeyEffect.swift` with green/blue selection, softness, spill handling and crop/cleanup controls in `InspectorView.swift`; verify semitransparent edges, both clip audio policies, overlay transitions and decoded preview/export frames.

**P7.2 — Stabilization and rolling-shutter feasibility → implementation**

Requirements: REQ-022. Story: US6. Effort: XL. Prerequisites: P4.1, P7.1.

Time-box the analysis prototype before committing to a delivery estimate. Measure shake reduction versus border crop on original synthetic and authorized handheld fixtures. Treat rolling shutter as its own motion-estimation problem; a generic affine smoother is not proof of rolling-shutter correction. Reject destructive warping and surface unsupported footage rather than silently claiming success.

- [ ] T029 [US6] [Plan:7.2] Prototype separate stabilization and rolling-shutter analyses in `Sources/CutRoomCore/StabilizationAnalyzer.swift`; record quality, memory, duration and minimum-OS/API findings in `docs/development.md`. Obtain approval of the algorithm/dependency/quality tradeoff before production integration.
- [ ] T030 [US6] [Plan:7.2] On successful feasibility approval, add versioned settings/cache identity in `Project.swift`, frame transforms in `Effects.swift` and strength/crop/progress/cancel controls in `InspectorView.swift`/`EditorStore.swift`; verify restart, invalidation and export. Otherwise record the capability as deferred, not passed.

### Phase 8 — Transition workflow, themes and trailers

**P8.1 — Reuse the transition engine and add original templates**

Requirements: REQ-023, REQ-019. Story: US7. Effort: L. Prerequisites: P2.1, P2.2, P5.2, P6.1. Batch transitions can ship after P2.1/P2.2 without waiting for template assets.

Reuse [the existing transition proposal](../transitions-plan.md#editor-experience) for batch/preview behavior, and reconcile its historical checklist against the current 19-style engine. Extra stylized transition families beyond the Apple evidence are a separate optional backlog. Treat template expansion as ordinary editable model data, not opaque preview-only automation.

- [ ] T031 [US7] [Plan:8.1] Add `Sources/CutRoom/TransitionBrowserView.swift` and atomic batch/automatic application in `EditorStore.swift` with selection/all, preserve/replace policy, ineligible-boundary summary, one-step undo and optional loop preview. Reuse `Transitions.swift`/`Effects.swift` and update `docs/transitions-plan.md` status rather than rebuilding implemented styles.
- [ ] T032 [US7] [Plan:8.1] Add `Sources/CutRoomCore/Templates.swift` for original coordinated title/background/transition/music themes; include a versioned asset manifest, preview and explicit application policy so existing user edits are not silently overwritten.
- [ ] T033 [US7] [Plan:8.1] Add `Sources/CutRoom/TrailerEditorView.swift` with outline, credits and timed shot placeholders, completion checks and editable movie conversion; integrate project type/storage migrations in `Project.swift`/`ProjectStorage.swift` and offer duplication before one-way conversion.

### Phase 9 — Complete delivery and investigate specialized Mac workflows

**P9.1 — Audio-only export, sharing and SDR qualification**

Requirements: REQ-024. Story: US8. Effort: M/L. Prerequisites: P1.1; retest with P4.2/P5.2 when those affect processing.

This is not a task to “add 4K” or replace existing codec controls. Start with audio-only M4A/AAC and WAV/PCM as explicit CutRoom choices; the Apple export guide does not establish an exact mandatory audio-codec matrix. Treat HDR input conversion as color-management work even though HDR output is not a Mac parity target.

- [ ] T034 [US8] [Plan:9.1] Extend `ExportSettings.swift`, `ExportSettingsView.swift`, `MovieExporter.swift` and `CompositionBuilder.swift` to support audio-only output without a video/carrier track; preserve common mixing/processing/cancellation and destination replacement safeguards.
- [ ] T035 [US8] [Plan:9.1] Add native sharing of a completed local output in `EditorStore.swift`/`EditorView.swift`; keep social presets clearly separate from uploads/certification. Qualify existing 4K30/1080p60 and advertised codec profiles, and add explicit source color detection/tone-mapping or rejection in `Effects.swift`/`MovieExporter.swift` for HDR input.

**P9.2 — Cinematic, app previews and editable interchange**

Requirements: REQ-025, REQ-026. Story: US8. Effort: XL / conditional. Prerequisites: P1.1, P9.1; actual Cinematic integration depends on P4.2/P7.1; handoff mappings depend on all features they advertise.

The comparison is comprehensive, but these workflows need separate feasibility approval. A public documented exchange format is preferable to reverse engineering Apple's private library format. Any Final Cut export must enumerate loss of transitions, titles, retiming, keyed overlays, lyrics and audio processing; flattening those elements is not lossless editable transfer.

- [ ] T036 [US8] [Plan:9.2] Investigate public Cinematic framework APIs and create a bounded `Sources/CutRoomCore/CinematicAdapter.swift` prototype only if macOS 14+/supported-footage access is viable; report depth/focus/retiming interactions and permission/media needs. Implement and expose focus/depth controls only after the feasibility decision; retain clearly labeled ordinary-video fallback.
- [ ] T037 [US8] [Plan:9.2] Add capability-checked app-preview presets/validation in `ExportSettings.swift`/`ExportSettingsView.swift`; distinguish generic portrait social export from app-preview delivery requirements. Verify current destination requirements at execution time rather than freezing presumed App Store limits here.
- [ ] T038 [US8] [Plan:9.2] Investigate a documented Final Cut-compatible interchange route and publish a mapping/loss report in `docs/development.md`; if approved, implement `Sources/CutRoomCore/ProjectInterchange.swift` and verify round-trip in the receiving application. Keep proprietary mobile-iMovie/project import explicitly deferred unless a supported authorized format/API is found.

## Dependencies, Priorities and Suggested Releases

| Plan item | Actual prerequisites | Can ship without |
|---|---|---|
| P1.1 | None | Every new feature |
| P2.1 | P1.1 | Libraries, Photos, templates |
| P2.2 | P1.1; P2.1 for precision UI integration | Camera, titles |
| P3.1 | P1.1 | All rendering additions |
| P3.2 | P1.1 | Libraries/Photos |
| P3.3 | P3.1, P3.2 | Themes, stabilization |
| P4.1 | P1.1; P3.2 for photos | Advanced audio/retiming |
| P4.2 | P1.1, P2.2, P3.2 | Themes, camera |
| P5.1 | P2.2; adopt P4.2 before variable-retime support | EQ, templates |
| P5.2 | P5.1, P2.1; adopt P4.2 before retimed processing support | Themes, stabilization |
| P6.1 | P2.2, P3.2, P4.1 | Camera, Cinematic |
| P7.1 | P2.2, P4.1 | Templates, stabilization |
| P7.2 | P4.1, P7.1, feasibility approval | Cinematic, interchange |
| P8.1 | P2.1/P2.2 for batch transitions; also P5.2/P6.1 for full templates | Camera, Cinematic, stabilization |
| P9.1 | P1.1; requalification after P4.2/P5.2 | Templates and advanced analysis |
| P9.2 | P1.1/P9.1 for investigation; P4.2/P7.1 and approved APIs for Cinematic; all advertised feature mappings for handoff | Private iMovie project parsing |

**Recommended release order:**

1. **Daily editing:** P1.1 → P2.1/P2.2, with P3.1 reliability and P3.2 stills. Add P4.1 framing and P5.1 detach/voiceover. This addresses the most noticeable practical gaps while preserving what already works.
2. **Finishing tools:** P5.2 sound, P6.1 titles/backgrounds, P7.1 color/keying, batch portion of P8.1. P9.1 audio-only/sharing can be pulled forward after P1.1 as a relatively isolated delivery improvement.
3. **Fuller authoring:** P4.2 advanced retiming, P3.3 Photos/devices, complete P8.1 themes/trailers; requalify timing/audio/export integrations.
4. **Specialized/expensive:** P7.2 stabilization/rolling shutter and P9.2 Cinematic/interchange after feasibility gates. Do not delay useful earlier releases for these.

No calendar total is claimed: no implementation benchmark or algorithm prototype was run. Estimate each approved milestone after its small vertical slice. Separate Photos from camera work if device support stalls. Parallelize cache/Photos/asset work only with agreed ownership because most render/model tasks share `Project.swift`, `Effects.swift`, `CompositionBuilder.swift` and `EditorStore.swift`.

## Project Structure

Keep the current two-target layout. Add files only when the named responsibility is implemented; do not scaffold the entire roadmap at once.

```text
Sources/CutRoomCore/      # Existing model/storage/composition/effects/export remain authoritative
  TimeMapping.swift      # Proposed: explicit time domains and later piecewise retiming
  TimelineEditing.swift  # Proposed: atomic edit operations and attachment remapping
  LibraryCatalog.swift   # Proposed: reusable library/event/project index
  Framing.swift          # Proposed: normalized crop/rotation/Ken Burns
  RetimingRenderer.swift # Proposed: bounded reverse/freeze/retimed derived media
  AudioProcessor.swift   # Proposed: shared audio processing
  Titles.swift, TitleRenderer.swift, Backgrounds.swift, Templates.swift
  ChromaKeyEffect.swift, StabilizationAnalyzer.swift
  CinematicAdapter.swift, ProjectInterchange.swift  # Conditional, not promised API support
Sources/CutRoom/          # Proposed UI/platform adapters alongside existing views/store
  MediaAnalysisCache.swift, PrecisionEditorView.swift, ProjectBrowserView.swift
  PhotosImporter.swift, CameraImporter.swift, VoiceoverRecorder.swift, VoiceoverView.swift
  TitleEditorView.swift, TransitionBrowserView.swift, TrailerEditorView.swift
Resources/Audio/          # Proposed original/licensed assets + manifest
Tests/CutRoomCoreTests/   # Extend existing ProjectTests.swift and MediaTests.swift
```

## Requirement Mapping

“Evidence” names the intended completion location, **not implemented work**. Conditional tasks remain conditional even though traceability is complete.

| REQ ID | Description | Plan items | Tasks | Intended implementation evidence |
|---|---|---|---|---|
| REQ-001 | Existing behavior/time contracts | P1.1 | T001–T002 | TimeMapping, TimelineEditing, existing model/media fixtures |
| REQ-002 | Autosave/recovery/relink | P3.1 | T009 | ProjectStorage, EditorStore |
| REQ-003 | Libraries/events/projects | P3.1 | T008 | LibraryCatalog, ProjectBrowserView |
| REQ-004 | Filmstrips/waveforms/skimming | P2.1 | T003–T004 | MediaAnalysisCache, TimelineView, EditorView |
| REQ-005 | Ranges/frame precision | P2.1 | T004–T005 | TimelineEditing, PrecisionEditorView, CutRoomApp |
| REQ-006 | Insert/replace/copy | P2.1 | T005 | TimelineEditing, EditorStore |
| REQ-007 | Attachments/J-L edits | P2.2 | T006–T007 | Project, Overlay, resolved placement/lyrics |
| REQ-008 | Still photos | P3.2 | T010–T011 | Project, importer, CompositionBuilder, Effects |
| REQ-009 | Photos access | P3.3 | T012 | PhotosImporter, permission/cancel flows |
| REQ-010 | Device/camera | P3.3 | T013 | CameraImporter, published device matrix |
| REQ-011 | Crop/rotate/Ken Burns | P4.1 | T014–T015 | Framing, Effects, viewer/inspector |
| REQ-012 | Retime/reverse/freeze | P4.2 | T016–T017 | TimeMapping, RetimingRenderer, audio/lyric mapping |
| REQ-013 | Detach audio | P5.1 | T018 | TimelineEditing, retimed AudioClip |
| REQ-014 | Voiceover | P5.1 | T019 | VoiceoverRecorder/View, permission description |
| REQ-015 | Ducking/range gain | P5.2 | T020 | CompositionBuilder, TimelineVolumeView |
| REQ-016 | Cleanup/effects/audio catalog | P5.2 | T021–T022 | AudioProcessor, packaged licensed sounds |
| REQ-017 | Independent animated titles | P6.1 | T023–T024 | Titles, TitleRenderer, TitleEditorView |
| REQ-018 | Backgrounds/maps | P6.1 | T025 | Backgrounds, licensed/original map assets |
| REQ-019 | Themes/trailers | P8.1 | T032–T033 | Templates, TrailerEditorView, conversion |
| REQ-020 | Color tools/matching | P7.1 | T026 | ColorEffect, InspectorView, analysis results |
| REQ-021 | Keying/PiP motion | P7.1 | T027–T028 | Overlay, Effects, ChromaKeyEffect |
| REQ-022 | Stabilization/rolling shutter | P7.2 | T029–T030 | Feasibility evidence, StabilizationAnalyzer |
| REQ-023 | Transition workflows | P8.1 | T031 | TransitionBrowserView, atomic batch edits |
| REQ-024 | Delivery completeness | P9.1 | T034–T035 | ExportSettings/View, MovieExporter, color qualification |
| REQ-025 | Cinematic focus/depth | P9.2 | T036 | Compatibility/feasibility decision; conditional CinematicAdapter |
| REQ-026 | App preview/interchange | P9.2 | T037–T038 | Profile checks and public-format mapping; conditional ProjectInterchange |

## Completion and Open Decisions

Traceability checks map **26 requirements → 16 plan items → 38 tasks**, with no missing requirements or orphan tasks. Machine-readable records: [spec-to-plan checkpoint](checkpoints/spec-to-plan.yaml) and [plan-to-tasks checkpoint](checkpoints/plan-to-tasks.yaml). Their passing status means complete **planning coverage**, not implemented feature parity. Implementation is complete only when each delivered item's acceptance evidence passes and all deferred/unverified items are explicitly listed.

The user authorized implementation after the recommendation to begin with P1.1. That first slice is complete: numeric source-range insertion, shared constant-speed mapping, preserved transition units and atomic history. Graphical range selection, snapping, replace operations, and attachment semantics remain later work. Before implementing the proposed attachment/deletion/replacement semantics, confirm those policies. Advanced phases still require approval of noise-reduction/stabilization quality and resource budgets, map/music licensing, Cinematic minimum-OS strategy, and acceptable interchange losses.

**Phase 1 verification:** baseline `swift test` passed 26 tests; the final suite passed 30 tests (17 model, 13 media), with zero failures/skips. The native app build and isolated smoke passed, including insertion undo/redo and existing playback/export checks. Saved/reopened insertion fixtures were exported and decoded at 24/25/30/60 fps; source gain was checked before/after insertion. The numeric sheet's context-menu invocation, keyboard focus/accessibility, minimum-OS behavior and broad real-media performance remain unverified. A nonfatal SwiftUI AttributeGraph cycle message occurred during native smoke and is recorded in the batch report. This is **2 of 38 tasks**, not full iMovie parity.
