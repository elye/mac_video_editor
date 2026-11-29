# Feature Specification: CutRoom / iMovie for Mac parity

- **Created**: 2026-11-29 (Australia/Sydney)
- **Status**: Pre-implementation research baseline; current implementation progress is tracked in the [roadmap](plan.md)
- **Source baseline**: `b7e98de` (`feat: Implement export settings and movie export functionality`)
- **User request**: Research missing features compared with iMovie and produce an implementation plan.
- **Confirmed scope**: Comprehensive iMovie **for Mac** gap analysis with phased implementation.
- **Plan**: [Implementation roadmap](plan.md)

## Scope Baseline

- Discovery: read-only inspection of CutRoom source, tests, package configuration, and existing documentation; comparison with official Apple iMovie documentation.
- Evidence labels: **Implemented** means code paths exist, not runtime parity; **Partial** means related functionality exists but the named workflow is incomplete; **Not found** means no implementation was identified in the inspected repository; **Unverified** means evidence is insufficient.
- Apple behavior is documentation-derived. Neither an installed iMovie application nor CutRoom's GUI was exercised for this research. Existing test code is evidence of intended checks, not a fresh passing run.
- Scope is functional equivalence through independent implementation, not copying Apple's UI, branding, templates, bundled music, or effects assets. No proprietary project-file compatibility is promised.
- Magic Movie and Storyboards on iPhone/iPad, cloud collaboration, professional multicam editing, and a general-purpose multitrack workstation are excluded from the Mac baseline.
- Priorities and implementation choices below are proposals. Implement phases only after approval; do not treat this document as authorization to change application behavior.

### Assumptions and boundaries

- Preserve the current native macOS product and its minimum OS support unless a phase explicitly obtains approval to change it.
- Basic editing and media reliability take precedence over matching Apple's preset counts.
- Existing lyrics/karaoke work remains a supported CutRoom capability even where it has no verified counterpart in the iMovie Mac baseline.
- Native iMovie library/project interchange, undocumented format compatibility, and Final Cut Pro interchange require separate feasibility decisions. A playable exported movie is not an editable project handoff.
- Robust autosave, relinking, migration checks, and cache controls may be enabling work rather than separately advertised iMovie features; label them accordingly.
- No effort estimate is a delivery commitment. Codec support, real-time performance, stabilization quality, and hardware capture support need measurements on representative devices.

### Success Criteria

These are proposed acceptance targets for implementation, not measurements from this research:

- **SC-001:** Each delivered requirement has a reproducible user workflow, save/reopen evidence where state is persisted, and an explicit pass/fail result.
- **SC-002:** A prior-format project opens without losing supported edits; an unsupported future format produces a visible error and leaves the original file unchanged.
- **SC-003:** For timing-sensitive fixtures, exported video boundaries and attached audio remain within one output frame of the documented project schedule; no zero-length clips or invalid ranges are silently introduced.
- **SC-004:** Every advertised export profile produces a playable file with the selected dimensions, frame rate, and audio/video tracks on supported hardware, or is disabled with an actionable explanation.
- **SC-005:** A missing, denied, corrupt, or offline asset never causes silent deletion of edits; cancelled imports, analysis, recordings, and exports leave a recoverable project.
- **SC-006:** The end-to-end edit/export journey remains usable by keyboard, and changed controls expose meaningful accessibility labels. Manual accessibility verification is separate from core test success.
- **SC-007:** Newly added thumbnails, waveforms, and analysis run without blocking editing; per-phase performance measurements record machine, media, project size, cache state, and peak memory before claiming a real-time target.

## Apple research: verified baseline and limits

Sources were inspected on 2026-11-29. The linked guide is a living document, not a pinned binary release. Record the reference iMovie version and macOS version before conducting any later hands-on parity certification.

| ID | Official documentation | Verified comparison criteria |
|---|---|---|
| A01 | [Trim clips and precision editor](https://support.apple.com/en-au/guide/imovie/movf8b8fc9b2/mac) | Edge trim, clip trimmer, changing source frames at fixed duration, precision edit boundaries and split audio/video edits (J/L cuts). Available source handles constrain extension. |
| A02 | [Range selection](https://support.apple.com/en-au/guide/imovie/mov944bcfbbb/mac), [add clips](https://support.apple.com/en-au/guide/imovie/mov42b64e075/mac), [move/split](https://support.apple.com/en-au/guide/imovie/mov16b2ea79a/mac) | Browser/timeline ranges, append/insert/replace, splitting and moving. A range does not span clip boundaries. Exact ripple/attachment remapping must be specified independently. |
| A03 | [Keyboard shortcuts](https://support.apple.com/en-au/guide/imovie/movd9d8f91e8/mac), [create movie](https://support.apple.com/en-au/guide/imovie/move6ccb3330/mac) | Undo/redo, frame stepping, append/insert/connect/split shortcuts, automatically saved projects. |
| A04 | [Multiple libraries](https://support.apple.com/en-au/guide/imovie/mov3fa25bae7/mac), [events](https://support.apple.com/en-au/guide/imovie/mov74d7d370c/mac) | Libraries, events, projects, organizing/copying/moving media, event management and rejection. |
| A05 | [Import from Mac](https://support.apple.com/en-au/guide/imovie/mov6fa10197d/mac), [Photos](https://support.apple.com/en-au/guide/imovie/mov865570171/mac) | Video/photos/audio, Finder/import-window workflows, Photos browser, background importing. |
| A06 | [iPhone/iPad import](https://support.apple.com/en-au/guide/imovie/mov142f39686/mac), [file-based cameras](https://support.apple.com/en-au/guide/imovie/movbc953953e/mac), [record video](https://support.apple.com/en-au/guide/imovie/movc665d799a/mac) | Device/card ingestion and built-in FaceTime HD camera recording; not universal camera support. |
| A07 | [Consolidate media](https://support.apple.com/en-au/guide/imovie/mov882dee351/mac), [move library](https://support.apple.com/en-au/102186) | Managed library media and portable library storage; Apple's documented external-drive constraints are not a universal-filesystem promise. |
| A08 | [Detach audio](https://support.apple.com/en-au/guide/imovie/mov267936bb2/mac), [music and sound](https://support.apple.com/en-au/guide/imovie/mov91a895a64/mac) | Detached connected audio, music/sound effects, independent background area, attachment to video, optional background trimming. |
| A09 | [Voiceover](https://support.apple.com/en-au/guide/imovie/mov44e3a4427/mac) | Input device/level/meter, mute-project option, recorded connected audio. |
| A10 | [Volume](https://support.apple.com/en-au/guide/imovie/mov3b5ded23e/mac), [fades](https://support.apple.com/en-au/guide/imovie/move7a2dcdc6/mac), [audio enhancement](https://support.apple.com/en-au/guide/imovie/mov86277afbd/mac), [effects/ducking](https://support.apple.com/en-au/guide/imovie/mov84788882d/mac) | Clip/range gain, keyframes/fades, automatic level improvement, adjustable noise reduction, EQ presets, audio effects and lowering other clips during foreground audio. |
| A11 | [Add titles](https://support.apple.com/en-au/guide/imovie/mov4d3dce7ba/mac), [modify titles](https://support.apple.com/en-au/guide/imovie/mov9c5e9641f/mac) | Timed animated title styles and text formatting; some style elements are fixed. |
| A12 | [Maps/backgrounds](https://support.apple.com/en-au/guide/imovie/mov06651529f/mac) | Solid, gradient, patterned backgrounds and animated travel maps with endpoints, names, route reversal and styles. |
| A13 | [Themes](https://support.apple.com/en-au/guide/imovie/mov978c5af3a/mac), [trailers](https://support.apple.com/en-au/guide/imovie/mov6e14403f2/mac), [trailer conversion](https://support.apple.com/en-au/guide/imovie/mov07b796e65/mac) | Related title/transition themes, automatic application, trailers with shot placeholders/music/credits, one-way conversion to a movie. A trailer's Storyboard pane is not the mobile Storyboards project type. |
| A14 | [Crop](https://support.apple.com/en-au/guide/imovie/mova56757e7e/mac), [Ken Burns](https://support.apple.com/en-au/guide/imovie/movc6e02f503/mac) | Fit/Crop to Fill, editable start/end pan/zoom rectangles on photos/video. Standard timeline crop is constrained to 16:9. |
| A15 | [Speed](https://support.apple.com/en-au/guide/imovie/mov6c442b2eb/mac), [freeze frames](https://support.apple.com/en-au/guide/imovie/mov772ab4a71/mac) | Custom and range-based speed, smoothing, reverse, preserve pitch; adjustable freeze frames with no audio (three-second default). |
| A16 | [Cutaway](https://support.apple.com/en-au/guide/imovie/movf525350f0/mac), [split screen](https://support.apple.com/en-au/guide/imovie/movb8c659f55/mac) | Connected covering footage with opacity/fades; side/top/bottom split positioning and slide-in. |
| A17 | [Picture-in-picture](https://support.apple.com/en-au/guide/imovie/mova1aaa682b/mac), [green/blue screen](https://support.apple.com/en-au/guide/imovie/mov82da1338a/mac) | PiP size/position/border/shadow/transitions and position keyframes; key color, softness, crop and cleanup. Neither page promises unlimited layers. |
| A18 | [Color](https://support.apple.com/en-au/guide/imovie/movf2a3f0f42/mac) | Auto balance, reference color matching, white/skin-tone balance, manual shadows/highlights/brightness/contrast/saturation/temperature. Adjustments affect a whole clip, even if a range is selected. |
| A19 | [Stabilization](https://support.apple.com/en-au/guide/imovie/mov52b5a78a6/mac) | Analyze and reduce camera shake and rolling shutter, with amount controls; algorithms are not public contracts. |
| A20 | [Add transitions](https://support.apple.com/en-au/guide/imovie/movcaedc4dbd/mac), [modify transitions](https://support.apple.com/en-au/guide/imovie/mov89cb8f56e/mac) | Automatic/manual transitions, duration edits and apply-to-all; adjacent source handles constrain durations. |
| A21 | [File export](https://support.apple.com/en-au/guide/imovie/move6e0cb2ad/mac), [4K and 60 fps](https://support.apple.com/en-au/102276), [HDR](https://support.apple.com/en-au/102241) | Video+audio or audio-only; resolution/quality/bitrate/compression choices. Documented Mac combinations are **4K30 or 1080p60**, not 4K60. Mac shares HDR sources as **SDR**; HDR delivery requires Final Cut Pro. |
| A22 | [Mobile project import](https://support.apple.com/en-au/guide/imovie/mov6c9c43596/mac), [Final Cut Pro handoff](https://support.apple.com/en-au/guide/imovie/movcbf7e2a3f/mac), [app preview](https://support.apple.com/en-au/guide/imovie/movd5d987b5d/mac) | Mobile project compatibility is version/theme dependent; editable Final Cut handoff is distinct from movie export; app-preview mode has its own effect restrictions. |
| A23 | [Cinematic footage](https://support.apple.com/en-au/guide/imovie/movafa5244eb/mac) | Depth-of-field/focus-point editing on supported media. Speed changes constrain further focus editing. |
| A24 | [Apple overview](https://www.apple.com/imovie/index.html), [iPhone Magic Movie](https://support.apple.com/en-au/guide/imovie-iphone/kna6ccbb607f/ios), [iPhone Storyboards](https://support.apple.com/en-au/guide/imovie-iphone/knad42dc8b8/ios) | Magic Movie and Storyboards authoring are mobile workflows, excluded from this confirmed Mac scope. |

### Important non-gaps and unverified details

- Do **not** add native HDR export, 4K60 delivery, unrestricted multitrack editing, multicam, general motion tracking, LUT/scopes, or third-party effect plug-ins merely to claim iMovie Mac parity. These are not established requirements from the inspected Mac documentation.
- Do **not** say iMovie has no keyframes: audio volume and PiP position keyframes are documented. Cinematic focus tracking is also a specialized exception to any broad “no tracking” claim.
- Do not assume the exact codec/container/profile matrix from a resolution menu. The inspected export guide does not establish selectable HEVC or ProRes output, bit depth, or chroma subsampling; verify those separately if desired.
- Smart mobile soundtrack recomposition is not the same as trimming Mac background music to a movie's duration.
- The app's own preset count, screenshot similarity, and successful compilation cannot establish behavioral parity.

## Current CutRoom inventory and parity gaps

**Scope count:** 26 comparison/workflow areas below; all 26 are in the research inventory. Advanced device/interchange capabilities remain conditional implementation phases, not omissions from the comparison. Source anchors refer to baseline `b7e98de`; paths are relative to this document. Findings are high-confidence for explicit code paths, medium-confidence for repository-wide absence, and unverified for runtime quality.

| # | Area / Apple evidence | Current CutRoom evidence | Remaining gap / disposition |
|---|---|---|---|
| 1 | Basic editing and undo (A01–03) | **Implemented:** split, trim, reorder, duplicate, delete, 100-entry undo/redo and keyboard commands. [EditorStore](../../Sources/CutRoom/EditorStore.swift#L222), [commands](../../Sources/CutRoom/CutRoomApp.swift#L56). | Preserve, do not rebuild or list undo as missing. |
| 2 | Automatic saving and portable media (A03, A07) | **Partial:** atomic recovery JSON after edits, manual portable saves copying every imported asset, version 6 with versions 1–5 migration. [Recovery](../../Sources/CutRoom/EditorStore.swift#L321), [storage](../../Sources/CutRoomCore/ProjectStorage.swift#L4), [schema](../../Sources/CutRoomCore/Project.swift#L123). | Recovery is not ongoing autosave to the saved package. No relink flow; missing packaged media blocks open. Incremental saves and multi-project recovery are enabling work. |
| 3 | Libraries/events and project browser (A04) | **Partial:** project-local media list with search and video/audio filters. One active editor and last-project preference. [Library](../../Sources/CutRoom/EditorView.swift#L107), [project](../../Sources/CutRoomCore/Project.swift#L123). | No reusable multi-project library/events, event operations or review/reject organization. Favorites/tags are proposed productivity additions, not required by the cited event page alone. |
| 4 | Filmstrips, skimming and waveforms (A01, A02, A10) | **Partial:** source playback; one thumbnail per media item repeated along the video strip. The volume graph is an automation curve, **not decoded audio amplitude**. [Thumbnail](../../Sources/CutRoom/EditorStore.swift#L590), [strip](../../Sources/CutRoom/TimelineView.swift#L203), [volume UI](../../Sources/CutRoom/TimelineVolumeView.swift). | Time-sampled thumbnails, source-range skimming and real audio waveforms. Skimming/snapping details need an explicit local interaction contract rather than inferred Apple internals. |
| 5 | Precise trimming/ranges/navigation (A01–03) | **Partial:** edge/numeric trims and accurate seeks; fixed 0.05-second split/trim guards and 30-fps preview conventions. [Timeline](../../Sources/CutRoom/TimelineView.swift#L241), [seek](../../Sources/CutRoom/EditorStore.swift#L542). | In/out range selection, frame stepping, snapping, dedicated clip/precision editor, slip-style source adjustment at fixed duration. |
| 6 | Insert/replace and reusable adjustments (A02) | **Partial:** append and reordering. Dropping library media invokes append even when a destination is passed. [Drop](../../Sources/CutRoom/TimelineView.swift#L177), [add](../../Sources/CutRoom/EditorStore.swift#L353). | Insert at playhead, replace from start/end with explicit duration policy, range copy/paste. Copy/paste adjustments is a proposed convenience; do not conflate it with current duplication. |
| 7 | Connected media / J/L edits (A01, A08, A16) | **Partial:** independent audio/overlays use absolute start times, not parent-video anchors. Changes can leave music at its existing start. [Audio](../../Sources/CutRoomCore/Project.swift#L85), [overlay](../../Sources/CutRoomCore/Overlay.swift#L16), [notice](../../Sources/CutRoom/EditorStore.swift#L236). | Optional attachment to a video clip; explicit ripple/remap rules and independently trimmed audio/video boundaries. Preserve existing absolute placement on migration. |
| 8 | Still photos (A05, A14) | **Not found:** media kind is video/audio only, importer requires playable duration and AV tracks. [Kinds](../../Sources/CutRoomCore/Project.swift#L3), [import](../../Sources/CutRoom/EditorStore.swift#L558). | JPEG/PNG/HEIF still clips with editable duration/orientation, preview, persistence and export. |
| 9 | Photos browser (A05) | **Not found:** local-file import only. [Importer](../../Sources/CutRoom/EditorStore.swift#L558). | Authorized Photos selection, iCloud download/offline handling, progress/cancellation; retain ordinary file import. |
| 10 | Camera/device input (A06) | **Not found:** no capture session or device-ingestion subsystem in source. [Importer](../../Sources/CutRoom/EditorStore.swift#L567). | Built-in-camera recording, supported camera/card and iPhone ingestion; permission and device compatibility matrix. Generic files on mounted storage already import. |
| 11 | Framing/Ken Burns (A14) | **Partial:** honors orientation, centered zoom, project aspect choices, export-wide fit/fill; overlays have static rotation. [Prepare](../../Sources/CutRoomCore/Effects.swift#L215), [inspector](../../Sources/CutRoom/InspectorView.swift#L87). | Per-main-clip crop rectangles/reposition/rotation and start/end Ken Burns on stills/video; keep export framing separate. |
| 12 | Advanced time effects (A15) | **Partial:** constant 0.25–4× speed and spectral audio pitch handling. [Inspector](../../Sources/CutRoom/InspectorView.swift#L79), [audio scaling](../../Sources/CutRoomCore/CompositionBuilder.swift#L177). | Custom/range speed and ramps, reverse, adjustable silent freeze frames, explicit preserve-pitch control. Do not claim basic speed/pitch processing absent. |
| 13 | Detach audio (A08) | **Not found as an edit operation:** independent audio clips and source audio mixing already exist. [Add](../../Sources/CutRoom/EditorStore.swift#L353), [mixing](../../Sources/CutRoomCore/CompositionBuilder.swift#L83). | One transaction to create linked audio and disable the source copy, preserving trim/speed/automation; avoid doubled audio. |
| 14 | Voiceover (A09) | **Not found:** no microphone recording workflow. [EditorStore](../../Sources/CutRoom/EditorStore.swift). | Input device/level/meter, countdown, mute/monitor controls, take insertion, cancellation and interruptions. Offline lyric transcription is not recording. |
| 15 | Gain/fades/ducking (A10) | **Partial:** source/music/overlay gain, source-time volume points, fades and transition crossfades are implemented. [Envelope](../../Sources/CutRoomCore/Project.swift#L103), [mix](../../Sources/CutRoomCore/CompositionBuilder.swift#L215). | Automatic ducking and range-volume gestures that generate editable points. Preserve existing source-time gain envelopes. |
| 16 | Audio cleanup and content (A08, A10) | **Not found:** EQ, noise reduction, automatic enhancement, audio effect presets and a licensed built-in sound library. [Mixing](../../Sources/CutRoomCore/CompositionBuilder.swift#L177). | Add shared preview/export processing and a small original/licensed audio catalog; noise reduction is a feasibility/quality task, not just a gain slider. |
| 17 | Titles (A11) | **Partial:** static white text, up to 160 characters, center/lower third, bound to video clip duration. [Title renderer](../../Sources/CutRoomCore/Effects.swift#L239), [controls](../../Sources/CutRoom/InspectorView.swift#L96). | Independent timed title clips, fonts/colors/alignment, original animated styles and credits; retain old title appearance on migration. |
| 18 | Backgrounds/travel maps (A12) | **Partial only as infrastructure:** automatic black carrier for music-only projects. [Canvas](../../Sources/CutRoomCore/CompositionBuilder.swift#L48). | User-editable solid/gradient/pattern backgrounds; original/licensed maps with route endpoints/labels and animation. |
| 19 | Themes/trailers (A13) | **Not found:** no template/project-type system in [Project](../../Sources/CutRoomCore/Project.swift#L123). | Original coordinated themes, shot-slot trailer builder, credits/music and explicit convert-to-movie flow. |
| 20 | Color balance/matching (A18) | **Partial:** original/mono/warm/cool/cinematic looks, exposure, saturation. [ColorEffect](../../Sources/CutRoomCore/Effects.swift#L9). | Contrast, shadows/highlights, temperature/tint, auto/white/skin-tone balance and reference-clip matching. A “Cinematic” look is not Cinematic capture metadata support. |
| 21 | Cutaway/PiP/split/keying (A16–17) | **Partial, substantially implemented:** up to eight overlays, full-frame cutaway, PiP, split sides, static position/size/rotation, blends, opacity, fades and source audio. [Model](../../Sources/CutRoomCore/Overlay.swift), [compositor](../../Sources/CutRoomCore/Effects.swift#L166). | Green/blue screen cleanup/softness, PiP position keyframes/border/shadow, zoom/swap and split slide-in, viewer handles. Do not reimplement existing PiP/split. |
| 22 | Stabilization / rolling shutter (A19) | **Not found:** current effect registry contains color processing only. [Registry](../../Sources/CutRoomCore/Effects.swift#L124). | Offline analysis, correction strength/crop preview, cached results, cancel/retry; algorithms and performance require a feasibility gate. |
| 23 | Transition workflows (A20) | **Implemented core / partial workflow:** **19 styles**, real overlap scheduling, adjustable duration, equal-power/linear/cut audio and one-pass preview. [Styles](../../Sources/CutRoomCore/Transitions.swift#L3), [inspector](../../Sources/CutRoom/InspectorView.swift#L135). | Apply-to-all/selection, automatic theme transitions, browsable previews and explicit invalid-duration resolution; looping is an existing CutRoom proposal. Reuse [transition plan](../transitions-plan.md), not a new transition-engine project. |
| 24 | Export/delivery (A21) | **Implemented core / partial delivery:** 360–2160 short-edge resolution, 24/25/30/60 fps, H.264/HEVC MP4 and H.264/ProRes 422 LT MOV, bitrate controls, social aspects, cancellation and atomic output. [Settings](../../Sources/CutRoomCore/ExportSettings.swift), [writer](../../Sources/CutRoomCore/MovieExporter.swift). | Audio-only output, better share workflow, deliberate HDR-input-to-SDR handling and profile qualification. **4K, 60 fps, codecs and bitrate controls are not missing.** Current SDR pipeline is not proof of good HDR tone mapping. |
| 25 | Cinematic footage focus/depth (A23) | **Not found:** ordinary decoded video and a similarly named look only. [Look](../../Sources/CutRoomCore/Project.swift#L23), [sources](../../Sources/CutRoomCore/CompositionBuilder.swift#L72). | Conditional native depth/focus editing on supported footage; distinguish rendered fallback from editable metadata. |
| 26 | App previews and project interchange (A22) | **Partial only via generic movie export:** own portable `.cutroom` format; no specialized app-preview mode or editable Final Cut/mobile-iMovie transfer. [Storage](../../Sources/CutRoomCore/ProjectStorage.swift), [export](../../Sources/CutRoom/EditorStore.swift#L718). | App-preview checks/presets; public-format handoff feasibility. Proprietary iMovie import remains excluded unless a supported authorized format/API is established. |

### Existing differentiators to preserve

CutRoom already has portrait/square project canvases, additional social export aspects, explicit codec selection, eight independently timed overlay clips with blend modes, volume automation, and offline/manual/LRC lyric workflows. These are existing product capabilities, not reasons to inflate the iMovie gap list. [Lyrics model](../../Sources/CutRoomCore/Lyrics.swift), [offline transcriber](../../Sources/CutRoom/OfflineLyricTranscriber.swift), [export aspects](../../Sources/CutRoomCore/ExportSettings.swift#L20).

### Evidence quality and stale documentation

The [older reconstruction document](../reverse-engineering.md) still has historical version-2/30-fps-only export descriptions and some roadmap entries that are now implemented. Source, the [current README](../../README.md), and the [development guide](../development.md) take precedence for this assessment. This plan does not remove historical records or interpret old unchecked tasks as missing features.

Existing model tests cover split/source timing, volume automation, overlays, transitions, migration and lyrics in [ProjectTests](../../Tests/CutRoomCoreTests/ProjectTests.swift). [MediaTests](../../Tests/CutRoomCoreTests/MediaTests.swift) includes portable save, rendered output, codec/preset checks, transitions, overlays, audio samples and lyric pixels. [NativeSmoke](../../Sources/CutRoom/NativeSmoke.swift) exercises selected controller/GUI paths. **These tests were inspected, not rerun.** Permissions, codec/hardware breadth, long projects, crash injection and subjective media quality remain unverified here.

## User Scenarios & Testing

These are proposed acceptance scenarios, not new tests executed during research.

| Story | Priority | Given → When → Then |
|---|---|---|
| US1 — Edit precisely | P1 | Given trimmed/retimed clips with transitions, when a user marks a source range, inserts/replaces it, adjusts an edit boundary and undoes it, then only the intended source frames change and all affected timing is restored by one undo. |
| US2 — Keep reusable media safe | P1 | Given multiple projects sharing imported video/photos, when media is organized, a project autosaves and its package moves, then each project retains edits and either opens portably or offers explicit relinking without discarding state. |
| US3 — Make a photo/video story | P1 | Given a rotated photo and landscape video, when the user sets duration, crop/Ken Burns and a freeze or speed change, then preview, reopened project and exported movie show the same framing/timing. |
| US4 — Produce intelligible sound | P1 | Given source dialogue and music, when audio is detached and narration recorded, then source sound is not doubled; narration stays attached, ducking lowers competing music, and cleanup settings are audible in export. |
| US5 — Add readable presentation | P2 | Given a mixed-aspect movie, when independently timed titles, credits and backgrounds/maps are inserted, then their timing, legibility and motion survive save/reopen and export without copying Apple assets. |
| US6 — Composite and correct | P2 | Given foreground/background clips, when the user keys green/blue, animates PiP and balances color, then edge cleanup, position interpolation and color adjustment match between preview/export; invalid analysis is reported. |
| US7 — Assemble a themed story | P2 | Given eligible and too-short boundaries, when a theme/batch transition or trailer template is applied, then the user sees skipped/adjusted items before committing, can undo the operation, and can convert a trailer without silently losing the original. |
| US8 — Deliver and use specialized footage | P2/P3 | Given a supported export profile or eligible Cinematic clip, when delivery/specialized editing is requested, then supported output is produced and unsupported formats/features are explicitly unavailable rather than silently flattened or misrepresented. |

### Edge cases

- Deleting/moving a parent clip with attached narration or overlay; trimming beyond attachment content; splitting inside a transition; replacing with shorter media; source and output frame rates that differ.
- Reverse/ramp/freeze combined with lyrics, source-time volume points, fades and transitions; silent clips and truncated audio tracks; unsupported variable-rate media.
- Missing/corrupt assets, duplicate files, external drive disconnection, revoked Photos/microphone permission, cancelled iCloud downloads, disk-full save/export and interruption during recording.
- Legacy project with absolute audio placement and static clip titles; future schema; recoverable project metadata whose media is unavailable; two projects referencing the same source.
- Very large stills, orientation metadata, transparent images, short clips, portrait overlays, multiple split layouts, empty titles, long Unicode text and out-of-bounds crop/keyframes.
- HDR/wide-color source mixed with SDR, unsupported codec settings, minimum supported macOS, and hardware without the requested device or encoder.

## Requirements

P1 = daily-editing foundation; P2 = fuller Mac authoring parity; P3 = specialized/conditional. “Conditional” still has a discovery task and explicit decision; it is not a claim that full implementation is approved.

| ID | Priority | Testable requirement / completion contract |
|---|---|---|
| REQ-001 | P1 | Preserve all current project/edit/render/lyrics/export workflows and make new timing behavior use one documented source↔clip↔project mapping. Existing 30-fps transition durations must not change when selecting 24/25/60-fps export. |
| REQ-002 | P1 | Autosave saved projects safely, retain recoverable unsaved work per project, reopen consolidated packages after relocation, and relink inaccessible media without deleting edits. Saving must not repeatedly copy unchanged media merely to update metadata. |
| REQ-003 | P1 | Browse multiple projects and reusable libraries/events; create/rename/move/merge/split events and copy/move media or projects with visible ownership consequences; mark rejected media without unintended deletion. Optional favorites/tags must be labeled as extensions. |
| REQ-004 | P1 | Display thumbnails sampled across the visible source range and real audio waveforms, support source skimming, and invalidate bounded caches when media/ranges change. Distinguish waveform amplitude from editable volume gain. |
| REQ-005 | P1 | Select source/timeline ranges within a clip, step and trim by frames, snap to defined targets and use a precision/clip trimmer including fixed-duration source shifting; reject insufficient source handles without partial edits. |
| REQ-006 | P1 | Append selected ranges, insert at playhead, replace with stated start/end/duration policy, and copy/paste ranges/settings. Each operation must be atomic, undoable and preserve unaffected content. |
| REQ-007 | P1 | Support optionally connected audio/video with explicit move/split/delete/ripple rules and independent audio/video boundaries for J/L edits. Legacy absolute placements must retain their prior behavior. |
| REQ-008 | P1 | Import still photos with orientation and configurable duration and use them in normal edit/transition/preview/save/export workflows without pretending they have a source video duration. |
| REQ-009 | P2 | Select authorized Photos assets, download remote originals only with consent/progress, and handle denied/revoked access, offline items and cancellation without damaging the current project. |
| REQ-010 | P3 | Record the supported built-in camera and ingest supported device/card media; display a tested compatibility list, recording destination, progress and actionable permission/disconnect failures. Do not promise all cameras or legacy tape capture. |
| REQ-011 | P1 | Set per-clip crop/reposition/rotation and Ken Burns start/end framing for photos/video; preview/export agree after source orientation and across canvas sizes. |
| REQ-012 | P2 | Apply custom/range speed with optional smooth ramps, reverse and duration-adjustable silent freeze frames, plus a preserve-pitch choice; map dependent automation/lyrics through the same timing function. |
| REQ-013 | P1 | Detach audio in one undoable operation, retaining source trim, retiming, gain points and intended placement while disabling the original audio contribution; subsequent independent trimming supports J/L edits. |
| REQ-014 | P1 | Record voiceover with device/level/meter, countdown and project mute/monitor controls; insert a correctly timed take and clean up failed/cancelled recordings; handle device interruption. |
| REQ-015 | P1 | Lower competing audio during marked foreground clips with editable amount/fades and provide range gain editing that yields editable source-time points; compose these gains with existing fades/automation deterministically. |
| REQ-016 | P2 | Offer level enhancement, EQ presets, noise-reduction amount and original audio effects, using the same processing for preview/export. Provide an original/licensed sound/music catalog with attribution and no undocumented network dependence. |
| REQ-017 | P2 | Author independent timed titles/credits with text formatting and original animation styles; preserve old per-clip title rendering when legacy projects open, and render titles into output pixels. |
| REQ-018 | P2 | Add timed solid/gradient/pattern backgrounds and original/licensed animated travel maps with endpoints, labels, style and route reversal; remain usable offline with bundled data. |
| REQ-019 | P2 | Apply coordinated original themes and build trailers with outline/shot slots/titles/credits/music; validate missing slots and allow explicit conversion to a normal movie while offering duplication to retain the editable trailer. |
| REQ-020 | P2 | Add manual contrast/shadows/highlights/temperature/tint, auto balance, sampled white/skin-tone balance and reference color matching; retain original media and allow resetting the adjustment. |
| REQ-021 | P2 | Extend existing overlays with green/blue keying and cleanup, PiP position keyframes/border/shadow/entry styles, split slide-in and viewer manipulation, while preserving existing blend/order/fade behavior. |
| REQ-022 | P3 | Analyze and apply stabilization/rolling-shutter correction with strength/crop feedback, cached results, cancellation and failure recovery. Ship only methods that pass a documented quality/performance gate. |
| REQ-023 | P2 | Extend the existing transition engine with browse/preview and automatic/batch application, explicit short-boundary results and one-step undo. Existing 19 styles and timing semantics remain available. |
| REQ-024 | P2 | Add audio-only export and native sharing of completed movies; qualify existing 4K30/1080p60 and other advertised profiles, and implement/verify deliberate HDR-to-SDR treatment. Keep codec/bitrate/aspect/cancellation behavior already present. |
| REQ-025 | P3 / conditional | Investigate supported public Cinematic focus/depth APIs and eligible OS/media; if viable, add editable focus/depth with a compatibility gate, otherwise clearly preserve ordinary video fallback and disclose the missing capability. |
| REQ-026 | P3 / conditional | Add app-preview validation/presets and investigate editable handoff through a documented public format. Record supported mappings and lost effects; never present a flattened movie as an editable project transfer. Proprietary iMovie library import remains outside approved implementation scope. |

### Key Entities

Existing: project, media item, main clip, independent audio clip, transition boundary, overlay clip, lyric track/cue, export settings. Proposed extensions: reusable library/event, source selection, clip attachment, time mapping, still-media source, framing/motion settings, audio-processing settings, title/background/template instance, analysis result and capability-qualified delivery profile. Exact storage/type names are implementation proposals in the plan, not claims about iMovie internals.
