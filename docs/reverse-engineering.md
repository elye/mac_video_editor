# Independent iMovie-Style Editor Reconstruction

## Scope And Evidence

The repository's [Reverse Engineering Anything skill](../.github/skills/reverse-engineering-anything/SKILL.md) was applied to the user's requested native macOS editor. The user chose a working core plus a documented advanced-feature roadmap.

Evidence consulted on 2026-10-31:

- **D1, documented:** Apple's public [iMovie User Guide for Mac](https://support.apple.com/guide/imovie/welcome/mac). Its overview explicitly describes project themes, clip filters, background music, and trailer creation, and illustrates a timeline with video and audio.
- **R1, requested:** the user's local-development, native-macOS, extensible-editor requirements and accepted first-build scope.
- **I1, independent design:** non-destructive clip ranges, sequential video composition, a shared preview/export renderer, and versioned portable packages. These are implementation decisions, not claims about Apple's internal architecture.
- **T1, observed:** compiler, test, renderer, and native-runtime results from this repository. These demonstrate CutRoom behavior only.

No Apple source code, installed iMovie binary, private API, proprietary template, logo, sound library, or project format was inspected or copied. Public documentation establishes workflow inspiration, not internal implementation or pixel-identical parity. Original generated landscape footage is used for samples and tests.

## Local Hypothesis And Check

Hypothesis: representing each clip as an immutable-media reference plus source In/Out and playback speed is sufficient for non-destructive sequential editing; a single composition builder and compositor can keep preview and exported output consistent.

Discriminating checks: splitting a trimmed 2x clip must preserve duration and adjacent source ranges; rendering and previewing the same portrait, speed-adjusted multi-clip project must produce comparable decoded frames. Both checks pass.

## Behavior Inventory

| Behavior | Contract | Status and evidence |
| --- | --- | --- |
| Media import | Read playable local video/audio, obtain duration, retain original source | Implemented; native sample import verified. Unsupported input surfaces an error. Codec coverage is not exhaustive. |
| Source preview | Preview a library item without adding it to the project | Implemented; edited-timeline playback is runtime-tested; source-switch UI needs manual coverage. |
| Timeline | Sequential video clips; multiple audio layers with independent offsets | Implemented, based on R1/I1 and D1's visible workflow. Model and render tests cover multiple video segments and background audio. |
| Trim/split | Preserve source files; split converts timeline position into source time at the clip's speed | Implemented and unit-tested, including boundary rejection. |
| Reorder/delete/duplicate | Modify project state; undo/redo restore prior state | Implemented; native controller smoke-tested. Drag gestures need manual interaction coverage. |
| Speed | Constant 0.25x-4x video; associated source audio time-scaled with spectral pitch processing | Implemented; video duration and multi-speed output tested. Pitch quality not perceptually evaluated. |
| Titles | Static per-clip titles and an independent Text track with original None, Fade, Slide Up and Pop presets | Timed playback/export, overlap, placement and legacy titles verified. Not Apple's template catalog; scrolling credits are not implemented. |
| Filters/adjustments | Built-in look, exposure, saturation | D1 confirms the workflow category. Independent Core Image filters implemented; monochrome output tested. No filter-by-filter iMovie matching claim. |
| Framing | Honor source orientation, aspect-fit, centered zoom, three canvas formats | Implemented; rotated portrait footage tested. No free-position crop, rotate tool, or animated framing. |
| Sound | Source volume/mute; added audio start, trim, gain, fades | D1 confirms background music. Rendered audio samples verified. UI mixing and subjective quality need more real-media coverage. |
| Fades | Clip fades to/from black, accompanying source audio fades, independent audio fades | Implemented. Effective fade durations clamp to half a clip. Not cross-dissolves or overlap transitions. |
| Between-clip transitions | 19 styles: dissolve, black/white dips, four-direction wipes/slides/pushes, iris open/close, blur/pixel dissolve | Shared preview/export renderer; endpoints, directions, exported pixels, timing and PCM mixing checked. Looping, batch application and favorites remain planned. |
| Video overlays | Up to eight independently timed clips; PiP and split-screen; position/size/rotation; opacity, blends, fades, source audio, layer ordering | Implemented locally. Portable save/reopen, frame/export comparisons, audio automation, native editing/playback and selected mouse gestures checked. No motion keyframes, masks or chroma key. |
| Timed lyrics | Music-only video canvas or lyrics over video; on-device Speech, LRC import, source-time text editing | Render/export, persistence, native playback and unavailable-model rejection tested. Successful automatic recognition needs OS permission and an installed model; singing accuracy is not yet validated. No server fallback or web lyric lookup. |
| Save/open | Portable version-2 package with copied media and transactional replacement; version-1 migration | Implemented; round trip, source removal, overwrite, failed-save preservation, and legacy migration tested. Unknown versions and escaping/missing media rejected. |
| Recovery | Persist editing state locally and restore it on next launch | Implemented; not crash-injection tested. Unsaved media is still referenced externally. |
| Export | Render shared composition to MP4, 30 fps, selected 1080-class canvas | Implemented; duration, orientation, titles, monochrome, decodable audio, and preview agreement tested. |
| Cancellation | Cancel pending preview builds and MP4 export; retain original output until successful replacement | Implemented; cancellation UI and race cases are not fully automated. |
| Themes/trailers | Original alternative templates would need separate design and implementation | D1 documents iMovie behavior; deferred. No Apple templates included. |
| iMovie projects | Read or modify Apple's project/library format | Not supported. `.cutroom` is an independent format. |

## Architecture

```text
SwiftUI workspace / EditorStore
            |
      Project (Codable)
       /            \
ProjectStorage    CompositionBuilder
portable media    AVMutableComposition + audio mix
                           |
                   FrameCompositor
                 Core Image / VideoEffect
                    /             \
                AVPlayer       MP4 export
```

The core target does not depend on the app target. UI snapshots are not the source of truth for rendering. Audio ends with the main video timeline when present; otherwise audio/overlay duration drives a generated music canvas. Source media is never rewritten by editing operations.

## Prioritized Roadmap

The [video transition proposal](transitions-plan.md) expands the roadmap into 18 families. The [first-release record](transitions-first-release.md) is historical; the current catalog has 19 styles, documented in the [README](../README.md#add-a-transition). Unlisted styles and advanced workflows remain planned.

1. **Editing depth:** overlapping cross-dissolves with two video tracks and two-source instructions; free-position crop and rotation; still images and Ken Burns; timeline thumbnails sampled across time; snapping, ripple/roll tools, and waveform generation. Add source-boundary and transition timing fixtures before implementing each operation.
2. **Advanced layered video:** video overlays, picture-in-picture, split-screen, opacity and layer ordering are implemented. Next extensions are masks, chroma key, motion keyframes, and on-viewer manipulation; extend the shared compositor rather than adding preview-only effects.
3. **Audio production:** detach audio, voiceover capture with microphone permissions and level monitoring, waveform display, ducking, EQ, denoise, and measured loudness. Verify capture errors, interruptions, clipping, and actual recorded samples.
4. **Motion and finishing:** keyframed properties, stabilization, speed ramps, reverse, freeze frames, animated title templates, captions/SRT, and accessible caption editing. Establish deterministic frame/time mapping and approved model dependencies where applicable.
5. **Export and scale:** configurable fps/bitrate, codec/4K/HDR profiles, color management, background export queue, proxy media, source relinking, deduplication, incremental package saving, and long-project stress testing.
6. **Productization:** original theme/trailer systems, accessibility audit, localization, project migrations, broader codec/hardware testing, signed/notarized distribution, and a larger human-driven acceptance suite.

These are not hidden working features. Their controls are intentionally absent from the first-build UI.

## Validation

Core, transition and overlay XCTest suites run on the development Mac. The native smoke includes transition editing, overlay workflows, selected mouse gestures and actual playback, with standard/minimum window snapshots and separate player frames. The build script produces an ad-hoc-signed `.app`; current capabilities and limits are in the README, while the first-release record preserves historical results.

The test fixtures are original generated H.264 MOV files and PCM WAV audio. MP4 output is decoded and inspected; preview and output are compared with compression tolerance. Exact frame extraction sets both requested tolerances to zero so a fade-in keyframe cannot masquerade as an arbitrary later frame.

Unverified: hands-on use of every drag handle/control and native dialog, cancellation races, recovery after an actual crash, lengthy sessions and large projects, broad real-camera codecs, HDR/color accuracy, Intel behavior, older macOS releases, VoiceOver, audio pitch quality, and end-to-end equivalence to Apple iMovie. Native cached-view snapshots do not include the hardware-composited video layer; actual AVPlayer frames are checked separately.