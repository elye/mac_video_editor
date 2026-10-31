# First Transition Release

Historical record of the original three-style release. The current build has 19 styles and local video overlays; see the [README](../README.md). Statements below about unimplemented later families describe this first release, not current capability.

Scope: the user's request to start transition work authorizes the initial cross-dissolve/dip slice, not the entire 18-family catalog. This record supplies the local scope, contracts, implementation mapping, and verification evidence. It does not claim that a separate modernization workflow's formal gates were run.

## Requirements And Evidence

| ID | Delivered behavior | Plan coverage | Implementation / evidence |
| --- | --- | --- | --- |
| TR-001 | Stable adjacent-clip transitions; one-frame minimum; half-shorter-clip cap; overlap reduces movie duration; maximum two active video sources | T04 | `Project`, `ClipTransition`, shared `schedule`; timing/invalid-boundary/speed-limit tests |
| TR-002 | Version-2 save and version-1 migration preserving old clips/fades; reject unsupported versions and style values | T04 | Explicit project decoder, existing portable storage; migration/round-trip tests and native save/reopen |
| TR-003 | Cross-dissolve, dip-to-black, dip-to-white; same source preparation and transition rendering for preview and export | T05-T06 | Alternating video tracks, `FrameSource`, `FrameInstruction`, `TransitionRenderer`; decoded midpoint pixels and preview/export comparisons |
| TR-004 | Equal-power, linear, and midpoint-cut source audio; multiply transition envelopes with clip volume/fades; independent music keeps its start | T07 | Bounded piecewise audio ramps; actual mixed PCM RMS checks, combined-fade checks |
| TR-005 | Add/change/remove transition, frame duration and audio control, boundary marker/selection, single-pass preview, undo/redo | T08 slice | `EditorStore`, timeline boundary controls, transition inspector; native controller smoke and screenshots |
| TR-006 | Adjacency cleanup on edit; invalid trim/speed edits rejected; overlap split blocked; other splits preserve valid incident boundaries | T04/T08 | Model validation and atomic splitting; editor transaction cleanup; model and native history checks |

## Contracts And Decisions

- Adjacent clip ranges overlap; no implicit source handles, frame freezing, or duration-preserving mode. Two five-second clips with one second of overlap last nine seconds.
- Requested default is 15 frames / 0.5 seconds. Duration is capped at half the shorter speed-adjusted clip. If no frame fits, the style control is disabled.
- The schedule uses the existing 600-tick AVFoundation timebase for clip timing, avoiding independent UI/render rounding. Transition lengths are integer 30-fps frames. Arbitrary clip endpoints are not forced onto output-frame boundaries; this preserves existing source selections and the prior rendering timebase.
- Only original adjacent clip pairs retain transitions after reorder/delete/insert. Duplicate clips do not inherit incident transitions. Undo restores prior project state.
- Invalid trim/speed edits fail without mutation. The user must shorten/remove the transition first. This deliberately defers the plan's automatic shortening confirmation dialog.
- Source images are prepared independently, including orientation, fit/zoom, color, titles, and clip fades, before blending. Dips do not rewrite fade properties. Core Image performs the blend in its default working color space and outputs SDR sRGB; no additional perceptual/gamma-matching mode is claimed.
- Equal-power audio uses piecewise linear ramps with intervals no longer than 1/120 second where gain changes. Combined gain is the product of clip volume, clip fades, and transition envelope. This is not a limiter. Identical loud sources can increase peaks.
- Source audio switches at the midpoint in cut mode. Silent tracks remain silent. Background audio is not shifted when picture duration changes and still ends at the film's end.
- The style enum and dispatcher are the bounded source-level extension point for this release. Dynamic plugins, metadata-driven presets, arbitrary shader loading, and external resources are not implemented.

## Verification

The implementation has 16 XCTest tests: nine project/model tests and seven media tests. Media tests generate original H.264 footage and PCM tone fixtures, export actual MP4 files, inspect decoded frames, compare preview/export pixels, and read mixed PCM samples.

The native smoke exercises add/replace/remove/duration, transition history, consecutive transitions, save/reopen, and real advancing player output. Standard/minimum layout screenshots were inspected; AppKit cached-view snapshots omit the AVPlayer video layer, which is validated separately through video output pixels.

Commands:

```sh
swift test
zsh scripts/build-app.sh
dist/CutRoom.app/Contents/MacOS/CutRoom --smoke-test
```

Remaining validation gaps: mouse automation for every picker/stepper/marker; broad real-camera/VFR codecs; older macOS/Intel hardware; long-project performance; perceptual listening across diverse audio; cancellation races. Existing tests do not establish full iMovie parity.

## Remaining Work

W1 fundamentals are usable, but the original T08 proposal is broader than this release: looping boundary preview, keyboard boundary navigation, animated picker previews, drag-to-apply, batch application, favorites, and shortening-confirmation dialogs are still pending. T04's fully output-frame-quantized schedule was narrowed to the existing renderer timebase as documented above. T06 uses an enum-backed dispatcher rather than a metadata-driven registry.

W2 and later transition families remain unimplemented. Next recommended slice: directional/soft wipes, push/slide, and a categorized picker, followed by batch application and preview looping. Keep new styles in the same dual-source rendering path.