# Pictures and animated framing

**Date:** 2026-11-29

**Status:** Confirmed requirements; implementation and evidence tracked in [plan](plan.md).

## Scope baseline

New functionality requested for CutRoom, not a migration or a claim of exact iMovie parity. Existing native editor supports video/audio, trims, speed, transitions, static zoom and overlays, but no still-picture clips or framing keyframes. Scope includes all four new capabilities below for main clips and visual overlays. No changes to external saved projects or original media.

The user explicitly confirmed **pan, zoom and rotation**, **drag/resize framing rectangles plus numeric controls**, and **only the shared split-boundary frame remains linked, with an Unlink action**.

## User scenarios & testing

### US1 — Add a picture (P1)

Given an ordinary still image, importing and adding it produces a five-second picture clip. Changing its duration to eight seconds holds the image for eight seconds in preview and export. Saving/reopening keeps the picture and its settings. Pictures can join videos with existing transitions; pictures cannot become audio tracks.

### US2 — Animate the view (P1)

Given a picture or video, enable framing and set different start and end views. Add an intermediate frame at a chosen time. Drag the camera rectangle, resize it, and change rotation/position/zoom numerically. Playback and export interpolate all three transforms. Selecting a frame seeks to it; its time is shown relative to the clip, not the full media file.

### US3 — Split without a visual discontinuity (P1)

Given an animated clip, splitting it preserves the original motion and creates a shared boundary frame. Editing that boundary on either half changes the matching frame on the other half. Other frames remain independent. Unlinking one boundary permits independent edits; undo/redo and save/reopen preserve the chosen linkage.

### US4 — Keep existing editing behavior (P1)

Given an old project, opening it preserves existing framing, sound, timing and transitions. Trim and speed changes keep video framing anchored to its source. Splitting again, duplicating, deleting and undoing do not accidentally link unrelated frames or lose supported adjustments.

### Edge cases

- Reject invalid/nonfinite duration, framing values and duplicate keyframe times without corrupting the project.
- Decode image orientation and transparency consistently; report unreadable images.
- Keep offscreen animation information needed by trimmed clips; show only the current clip's range in the frame editor.
- At a clip's exclusive end, preview the nearest playable frame rather than silently showing the following clip.
- Rotated/offset camera views may expose the background; do not silently auto-crop or alter the requested transform.
- Preserve the existing rule rejecting splits inside transition overlaps.

## Requirements

- **REQ-001:** Import supported local still images, show thumbnails, and add picture clips with a five-second default duration.
- **REQ-002:** Edit picture duration independently of the original image; render stills for their full duration, including picture-only projects and mixed transitions.
- **REQ-003:** Support start/end and multiple intermediate framing keyframes for pictures and videos, including overlays, with pan, zoom and rotation and continuous interpolation.
- **REQ-004:** Provide a draggable/resizable camera rectangle and precise numeric transform/time controls, frame selection, add/remove and reset actions. All controls have meaningful accessible labels.
- **REQ-005:** Split animated pictures/videos without changing their motion; link only the matching boundary transforms in both directions, with an explicit Unlink action.
- **REQ-006:** Preserve framing and links through save/reopen, recovery, undo/redo, repeat splits and other editing operations. Unrelated duplicates must not inherit boundary links to the original.
- **REQ-007:** Keep existing projects visually unchanged, maintain source-anchored video animation across trim/speed edits, and reject invalid data with actionable errors.
- **REQ-008:** Use the same framing output in preview and export; verify rendered pixels and native editing workflows using original generated fixtures.

### Key entities

- **Picture media:** original still image retained in the portable project.
- **Visual clip:** timed use of a video or image, with optional animation.
- **Framing keyframe:** source position, camera center, zoom, rotation, identity and optional shared-boundary identity.
- **Shared boundary:** a shared transform, not a shared clip duration or shared keyframe timestamp.

## Assumptions

- Standard macOS-decodable raster stills are supported; multi-frame/animated image playback is outside scope (first image only).
- Motion uses linear interpolation; no easing/spline editor, motion tracking, or optical stabilization in this increment.
- Camera center is normalized to the oriented source; zoom changes the size of the framing rectangle. Background is visible where the requested view extends beyond the source.
- Extending picture duration stretches its existing animation to the new duration; ordinary video trims remain source-anchored.
- Existing placement/rotation of an overlay remains separate from the camera animation inside that overlay.

## Success criteria

1. Every requirement has implementation and test evidence in the plan.
2. A five-second picture can become an eight-second animated clip, be split and edited from either boundary, saved/reopened, and exported with the same framing.
3. Splitting leaves sampled original motion unchanged; updating a linked transform synchronizes both ends; unlink stops propagation.
4. All existing tests continue passing; new tests check actual decoded output, not only successful builds.
5. Limitations and any unverified interaction paths are disclosed rather than described as complete parity.
