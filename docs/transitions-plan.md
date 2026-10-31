# Video Transition Plan

Status: proposal only, 2026-10-31. No transition implementation is included in this document's change.

Implementation update, 2026-10-31: the user subsequently requested implementation. The [first-release record](transitions-first-release.md) describes the delivered three-style slice and its validated behavior. This catalog remains the broader proposal; unchecked tasks below are not claims of implemented functionality. Current differences: incompatible trims reject rather than showing a shorten-or-cancel dialog; preview is single-pass; clip scheduling uses the existing 600-tick timebase while transition lengths use whole output frames.

Later update: the catalog now includes four-direction wipes, slides and pushes, iris open/close, blur dissolve and pixel dissolve (19 total styles). Independently timed video overlays, PiP, split-screen, opacity, blends and layer ordering also ship. See the [current feature guide](../README.md); the broader milestones below are not all complete.

## Recommendation

Build one deterministic, two-source transition engine first. Ship cross-dissolve and dips to black/white as the first vertical slice, then expand through standard, motion, stylized, and advanced transition families. Keep the existing shared preview/export pipeline.

"All possible transitions" is not a finite list: arbitrary shaders, masks, motion, and combinations can produce unlimited variations. This plan covers 18 practical families, their variants, editor behavior, dependencies, and a source-level extension mechanism for future styles. It does not claim that every style is present in Apple iMovie.

### Planning Boundary

This proposal builds on the existing [development guide](development.md) and [feature roadmap](reverse-engineering.md). There is no approved transition feature specification, project constitution, or transition design artifact in the repository. Consequently, this is a catalog and phased proposal, not a passed spec-to-plan gate or an execution-ready migration plan. Approve the decisions at the end before converting it into a formal implementation plan with requirement traceability. Native Swift/AVFoundation development applies; framework-migration guidelines do not.

## Current Code And First Hypothesis

- [Project.swift](../Sources/CutRoomCore/Project.swift) stores per-clip fades and computes total duration as a simple sum. It has no boundary transition state.
- [CompositionBuilder.swift](../Sources/CutRoomCore/CompositionBuilder.swift) inserts video sequentially on one composition track.
- [Effects.swift](../Sources/CutRoomCore/Effects.swift) requests one source frame per instruction; `VideoEffect` is a single-image adjustment interface, not a two-source transition interface.
- [TimelineView.swift](../Sources/CutRoom/TimelineView.swift) lays out clips end-to-end. Boundary overlap regions are not represented.
- Existing fades are implemented. Every additional style below is proposed unless explicitly stated otherwise.

Hypothesis: alternating two composition video tracks, deriving shared timing intervals, and supplying two source frames for each overlap is sufficient for ordinary pairwise transitions without introducing a general multilayer editor.

First discriminating check: two five-second, independently identifiable clips with a one-second cross-dissolve must produce a nine-second sequence; the first clip is exclusive before second 4, both contribute during seconds 4-5, and the second is exclusive afterward. Preview and decoded export must agree at the same timestamps. Three short clips with neighboring transitions must never require three simultaneously active video sources.

## Transition Catalog

Effort is relative implementation complexity after the common engine exists, not an estimate of calendar time. Directions, shapes, colors, and easing variants should be parameters or presets, not duplicated renderers. Accessibility controls apply to all families.

| ID | Family | Styles and variants to offer | Principal controls | Proposed wave / effort |
| --- | --- | --- | --- | --- |
| C01 | Cuts and fades | Hard cut (existing default); dip to black, white, or chosen color; fade through neutral gray; project-start/end fades (existing per-clip basis) | Duration, midpoint color; start/end fades remain separate from boundaries | W1 / low |
| C02 | Dissolves | Linear cross-dissolve; perceptual/gamma-aware dissolve; additive/bright dissolve; soft-light blend; seeded noise dissolve | Duration, blend curve, brightness limit, noise scale and seed | Linear W1; variants W3 / low-medium |
| C03 | Wipes | Left/right/up/down; diagonal; soft-edge; clock/radial sweep; wedge; gradient/luma wipe | Angle, direction, edge softness, center, mask inversion | Basic W2; gradient variants W3 / low-medium |
| C04 | Slides and pushes | Push both frames; slide incoming over outgoing; reveal incoming under outgoing; cover/uncover; opposing split push | Direction, travel distance, easing, edge treatment | W2 / low-medium |
| C05 | Iris reveals | Circle, ellipse, rectangle, diamond, star; opening/closing aperture; off-center reveal | Center, shape, rotation, feathering, open/close | Basic W2; extra shapes W3 / medium |
| C06 | Geometric patterns | Barn doors horizontal/vertical; Venetian blinds; checkerboard; strips; diagonal bands; staggered tiles; mosaic reveal | Segment count, order, stagger, direction, feathering | Doors W2; patterns W3 / medium |
| C07 | Zoom and rotation | Zoom-in dissolve; zoom-out reveal; punch zoom; center zoom-through; spin dissolve; rotate-and-scale | Focal point, scale, angle, easing, motion-blur strength | W3 / medium |
| C08 | Blur and focus | Blur-through; defocus/refocus; directional blur; radial blur; zoom blur; bokeh-style blur | Radius, direction, focus midpoint, easing | Basic blur W2; variants W3 / medium |
| C09 | Camera-style motion | Whip pan left/right/up/down; whip tilt; smooth camera push/pull; restrained shake bridge | Travel, direction, blur, shake amount, stabilization of endpoints | W3 / medium-high |
| C10 | Light and exposure | Flash-to-white; exposure bloom; glow dissolve; light sweep; original light-leak overlay; lens-flare sweep | Intensity, color, sweep angle, highlight clamp, overlay opacity | W4 / medium; asset variants require resources |
| C11 | Film and analog | Original film burn; film-frame roll; projector shutter; film-strip slide; VHS tracking; tape noise; scanline reveal | Texture, intensity, roll direction, grain, seed | W4 / medium-high; some need licensed/original assets |
| C12 | Digital and glitch | RGB channel split; signal displacement; scanline glitch; digital block breakup; chromatic aberration; datamosh-style simulation | Seed, displacement, channel offset, block size, intensity | W4 / medium-high; no deliberate codec corruption |
| C13 | Pixel and stylized | Pixelate-through; pixel dissolve; posterize dissolve; halftone reveal; dot matrix; sketch/edge reveal | Cell size, palette, threshold, edge width, seed | W4 / medium |
| C14 | Distortion and liquid | Ripple; wave; water refraction; displacement-map reveal; swirl; vortex; pinch/bulge | Center, wavelength, amplitude, distortion radius, map resource | W4 / high |
| C15 | Graphic and organic masks | Ink spread; paint stroke; brush wipe; paper tear; smoke reveal; custom alpha/luma matte | Mask fit, threshold, feather, invert, seed or resource timing | Procedural W4; asset-driven W5 / medium-high |
| C16 | Perspective and 3D-style | Page curl; page turn; card flip; cube turn; folding panels; perspective doorway; depth/parallax reveal | Axis, perspective, shading, fold/curl amount, background | W5 / high; depth variants conditional |
| C17 | Content-aware | Optical-flow morph; subject/object wipe; segmentation reveal; tracked mask; depth-aware blend; motion-matched bridge | Analysis region, confidence, mask corrections, fallback style | W6 research / very high; not guaranteed shippable |
| C18 | Editorial techniques | Match cut; action cut; jump cut; smash cut; cut on motion; J-cut; L-cut; sound bridge; beat-aligned cut | Clip selection, trim point, audio lead/lag, beat markers | Manual cuts already possible; assisted tools W6 / separate scope |

### Important Distinctions

- A match cut depends on shot selection and framing; it is not a generic shader. Manual match/action/jump/smash cuts use the existing cutting workflow. Recommendations or auto-matching are separate analysis features.
- J-cuts and L-cuts need independent source-audio boundaries and sufficient source material. They are not synonyms for audio crossfades.
- Start/end fades do not require two clips. Keep them distinct from a boundary dip or dissolve.
- A datamosh-style effect should be a valid-frame visual simulation, never intentional corruption of the exported bitstream.
- Depth/optical-flow effects need selected, licensed technology and a quality/performance spike. Do not promise convincing results on arbitrary footage.
- Light leaks, burns, smoke, and mattes must be original, procedural, or licensed for redistribution. Do not extract Apple templates or bundle unattributed packs.
- Presets can combine a mask, transform, blur, and color treatment inside a bounded renderer. Do not expose unlimited nested effect graphs in the initial release.

## Editor Experience

### Discover And Apply

1. Add a Transitions tab beside the media browser, with categories, search, favorites, and recently used styles.
2. Show small original two-shot thumbnails. Animate only the hovered/focused preview or a single selected tile; do not run dozens of movie decoders at once. Respect reduced-motion settings.
3. Give every adjacent clip boundary a selectable transition marker. Clicking it opens the picker; dropping a preset onto it applies/replaces the transition. Empty boundaries remain cuts.
4. Allow add, replace, remove, copy/paste settings, apply to selected boundaries, and apply to all. Default batch application skips existing transitions; replacing them requires an explicit option.
5. Treat a batch action as one undoable edit. Before committing, show affected boundaries, duration changes, and skipped/ineligible boundaries.
6. Play a short loop around the selected boundary with a moving playhead. The preview uses actual source clips and the same renderer as export.

### Inspector

- Common: style, duration in frames and seconds, easing, audio mode, reset, and remove.
- Style-specific: direction/angle, center, softness, color, intensity, number of segments, or resource, only when supported by that style.
- Use a duration stepper/numeric field, bounded sliders, color wells, direction icons, and option pickers. Give icon controls accessible labels/tooltips.
- Start with linear and ease-in-out progression; preserve exact endpoint images. Expose stronger easing only where it does not cause unexpected stalls or jumps.
- Show effective duration and the legal maximum. If a trim/speed change requires shortening a transition, show that change before applying it; never silently store an invalid boundary.
- Provide boundary keyboard navigation and keyboard-based apply/remove/duration adjustment, without conflicting with existing split/playback commands.
- Respect Reduce Motion; offer a preference to substitute simple dissolves for motion-heavy styles on application, without silently changing an already-authored export. Flag flashing presets and keep them out of automatic/default batches.

## Timing Rules

### Recommended First Mode: Overlap Selected Media

Use the already selected tail of clip A and head of clip B. No hidden source handles, duplicated frames, or extension beyond In/Out are required. The timeline becomes shorter by the overlap duration.

Let clip durations after speed adjustment be `d[i]`, boundary overlaps be `t[i]`, and starts be `s[i]`:

```text
s[0] = 0
s[i + 1] = s[i] + d[i] - t[i]
movieDuration = sum(d) - sum(t)
boundary i occupies [s[i + 1], s[i] + d[i])
```

All scheduling uses rational `CMTime` and a shared output-frame grid, currently 30 fps. Quantize once in the schedule, not separately in the UI and renderer. Specify source-time rounding so quantization never requests samples beyond the selected media. Variable-frame-rate sources remain decoded by AVFoundation.

- No transition is represented by `t = 0`. A nonzero transition must last at least one output frame.
- Default request: 15 frames / 0.5 seconds, reduced to the legal maximum when first applying a preset, with the effective value visible.
- Conservative first-release cap: each boundary is at most half the shorter adjacent clip, rounded down to whole output frames.
- Also enforce `incomingOverlap + outgoingOverlap <= clipDuration`. Intervals are half-open, preventing three-way overlap even when two transitions meet at an exact frame boundary.
- If a clip cannot supply even one transition frame under that cap, disable application there. Batch operations report the skipped boundary.
- Duration is measured after speed adjustment. For each clip, source time is `sourceIn + (timelineTime - clipStart) * speed`; the two overlapping clips have independent source-time mappings.
- If trimming/speed changes invalidate existing durations, offer a deterministic shorten-or-cancel choice for the affected edit. The proposal defaults to shortening with confirmation; undo restores both clip and boundary values.
- Zero/one-clip projects have no between-clip transitions. Do not invent a transition across an absent neighbor.

### Later Mode: Preserve Timeline Duration

Offer only as a distinct, clearly labeled mode. It uses unused media before/after selected ranges, checks handles in source time after speed conversion, and allocates an asymmetric or centered boundary window. Reject insufficient handles or let the user explicitly switch to overlap mode. Do not secretly freeze frames, repeat frames, or retime shots. This mode needs its own schedule design and is outside W1-W5.

### Editing And Selection

- A transition belongs to an ordered pair of adjacent clip IDs, not an array index or media-file ID.
- Delete/insert/reorder removes boundaries whose original clip pair is no longer adjacent. Do not automatically transfer an effect to unrelated footage. Undo restores those boundaries.
- Duplicate a clip without automatically cloning its incident transitions. A duplicated range can preserve transitions entirely internal to that range, with remapped IDs, in a later range-editing feature.
- Initially, splitting inside an active overlap is blocked with an explanation and a remove-transition action. Splitting an exclusive clip region creates a new hard cut; preserve the incoming boundary on the left piece and the outgoing boundary on the right piece, subject to duration validation.
- Timeline hit testing must distinguish clip selection from boundary selection; `clip(at:)` cannot represent two active clips. Introduce a schedule query returning active clip(s) and transition progress.
- Adding/removing overlap ripples later video starts. Keep independently placed music at its current absolute timeline time by default and warn that picture timing changed; clip-anchored audio and beat-locking are later explicit features. Continue truncating background audio at movie end, with visible warning if content is excluded.

## Sound And Titles

Default source-audio behavior: equal-power crossfade during the visual overlap. Offer linear crossfade, hard audio switch at overlap midpoint, and outgoing-only/incoming-only modes. A silent clip contributes silence; do not change unrelated music levels.

For normalized progress `p` in `[0, 1]`, equal-power gains are `cos(p * pi / 2)` and `sin(p * pi / 2)`. AVFoundation linear ramps do not reproduce these curves in a single call: use sufficiently fine, bounded piecewise ramps or a validated audio-processing path. Check correlated loud signals for peak overload; equal-power mixing is not a limiter or a loudness guarantee. Preserve the existing source volume/mute and pitch-preserving speed processing.

Compose gain envelopes rather than issuing conflicting ramps: source volume, clip fades, and transition gain must combine predictably. With outgoing-only audio, its transition envelope still reaches zero at the end of the overlap; incoming-only fades from zero. Do not leave discontinuous audio at the transition edges.

First-release title rule: rasterized per-clip titles are part of each prepared source image and transition with that image. Explicit per-clip visual fades remain deliberate treatments applied before the boundary transition, even if they darken the blend. The boundary dip itself must not also mutate clip fade settings. Independent persistent titles and separate title fade policies need a future overlay track.

## Architecture Direction

These are proposed responsibilities, not an approved schema or completed design artifact.

| Area | Planned change | Existing owner |
| --- | --- | --- |
| Persistence | Versioned boundary records with stable ordered clip IDs, style ID/version, duration, validated parameters, deterministic seed, audio policy, and optional packaged resources | [Project.swift](../Sources/CutRoomCore/Project.swift), [ProjectStorage.swift](../Sources/CutRoomCore/ProjectStorage.swift) |
| Timeline schedule | One derivation of starts, ends, exclusive intervals, overlap intervals, total duration, source mappings, and active clips | Project timing APIs; propose a dedicated schedule component in the core target |
| Composition | Alternate A/B video tracks, creating gap-free exclusive and transition instructions from the schedule | [CompositionBuilder.swift](../Sources/CutRoomCore/CompositionBuilder.swift) |
| Frame rendering | Request one source for exclusive segments and both IDs for overlaps; normalize each source's orientation/crop/color before applying the boundary style | `FrameInstruction`, `FrameCompositor` in [Effects.swift](../Sources/CutRoomCore/Effects.swift) |
| Style extension | Separate two-image transition interface and registry with stable IDs, parameter metadata, capability checks, version, and resource requirements | New core transition component; keep `VideoEffect` for single-image adjustments |
| Audio | Independent source-audio tracks and nonconflicting envelopes aligned with the same schedule | Composition builder |
| Editing state | Boundary selection and validated transactions, single-step batch undo, cancel stale previews, recovery/save migration | [EditorStore.swift](../Sources/CutRoom/EditorStore.swift) |
| Interface | Boundary markers/overlap regions, picker, inspector, and schedule-aware seeking | [TimelineView.swift](../Sources/CutRoom/TimelineView.swift), [InspectorView.swift](../Sources/CutRoom/InspectorView.swift), [EditorView.swift](../Sources/CutRoom/EditorView.swift) |

### Renderer Contract

- Inputs: two canvas-normalized images, normalized time, validated settings, immutable resource snapshot, and explicit color-space policy. Output: one full-canvas image.
- Endpoint invariant: progress zero returns the prepared outgoing image; progress one returns the prepared incoming image. Guarantee this in the common wrapper, including light/blur/glitch styles.
- Evaluate from composition time, not wall-clock time or previous frames. Seed random patterns from stored state so seeking, reverse scrubbing, preview, and export agree.
- State the initial SDR working/blend color space explicitly. Linear-light/perceptual variants need numeric and visual validation; do not label an arbitrary dissolve "gamma-correct".
- Bound filter extents and clamp/crop transformed or blurred edges so uncovered pixels have a defined result, not accidental transparent/black flashes.
- Prefer applicable built-in Core Image transitions and filters after verifying their SDK availability, input names, color behavior, and endpoints. Use custom Core Image/Metal kernels only where needed; advanced 3D-like styles do not justify adding a web/Three.js layer to this native app.
- Keep prepared-frame operations reusable; do not fork preview and export implementations.
- Separate low-resolution picker previews from final quality. Reduced preview resolution is acceptable; silently substituting another style in export is not.
- Bound resource/cache memory. Cancel obsolete work. Never load arbitrary executable plugins from a project file.

### Compatibility And Resources

Load existing version-1 projects as hard-cut projects, preserving their current per-clip fades. Introduce an explicit newer project version and migration rather than adding required fields to synthesized decoding without defaults. Old app builds should reject new unsupported versions, not overwrite them.

Unknown transition IDs, unsupported settings, and missing resources should produce a recoverable diagnostic and block export until resolved or explicitly replaced. Never silently export a cut in place of a saved effect. Save portable masks/overlays using the same staged-copy/path-containment rules as media. Resource hashes and renderer versions should help identify changed assets/presets.

## Phased Work Proposal

Tasks below are scoped candidates. They remain unchecked; no implementation has been performed. Existing verification checks are listed later as acceptance gates, not as claims of completed transition tests.

### W0: Approve Behavior And Feasibility

- [ ] T01 Resolve the decisions below and approve timing, audio, compatibility, and initial style scope before a formal execution plan.
- [ ] T02 Verify native filter availability, working color space, two-track composition behavior, and minimum supported macOS requirements; record findings beside this proposal.
- [ ] T03 Specify boundary persistence, version-1 migration, frame rounding, source mapping, and schedule APIs against the existing core model; review with renderer and UI consumers.

Exit: a reviewed feature specification and design, with no unresolved timing or compatibility contract. No claim of spec-to-plan approval before this step.

### W1: First Working Transition Release

- [ ] T04 Add versioned boundaries, validation, migration, and shared schedule to the core; update `Project.duration`, `start(of:)`, split behavior, and active-clip queries.
- [ ] T05 Convert composition assembly to alternating video tracks and single/two-source instructions; preserve existing effects and orientation.
- [ ] T06 Add the registry and linear cross-dissolve, dip-to-black, and dip-to-white renderers with exact endpoints.
- [ ] T07 Add source-audio crossfade policies and combine their envelopes with volume, speed, and existing fades.
- [ ] T08 Add boundary selection, add/replace/remove, duration editing, timeline overlap visualization, undo/redo, save/reopen, and actual boundary preview.

Dependencies: T04 precedes T05/T08; T05 precedes T06/T07; all are required for an end-to-end release. Exit: a real saved project previews and exports the same three styles without changing old-project output.

### W2: Standard Editing Set

- [ ] T09 Add custom-color dips, directional/soft wipes, push/slide/reveal, basic iris, barn doors, and basic blur-through.
- [ ] T10 Add searchable categorized picker, reusable parameter controls, copy/paste, apply-to-selected/all, clear skip/replacement results, and reduced-motion behavior.

Dependencies: W1 stable. Exit: common editing workflows need no advanced or asset-backed renderer.

### W3: Motion And Pattern Set

- [ ] T11 Add geometric pattern variants, zoom/rotation, blur variants, whip transitions, procedural luma masks, and additional dissolve curves.
- [ ] T12 Add bounded preset composition and direction/center/easing parameters; profile overlapping effects and preview-cache behavior before enabling expensive presets.

Dependencies: W2 registry/controls; validated color rules for blend variants. Exit: deterministic motion and pattern effects with documented per-style cost.

### W4: Stylized Procedural Set

- [ ] T13 Add light/exposure, procedural analog, glitch, pixel, ripple/displacement, and procedural organic-mask renderers.
- [ ] T14 Add stored seeds, intensity safeguards, flashing warnings, resource-free fallback designs, and parameter limits for these families.

Dependencies: W3 performance budget and preset system. Exit: reproducible frames on seek/export; no unsafe default flashing or unbounded processing.

### W5: Asset-Backed And Perspective Set

- [ ] T15 Add portable alpha/luma/overlay resources with licensing/provenance checks, missing-resource handling, path containment, and resampling/time-alignment rules.
- [ ] T16 Add ink/brush/paper/smoke assets and page/card/cube/fold renderers after feasibility checks; explicitly define backgrounds and edge behavior.

Dependencies: portable resource design and performance spikes; do not add untrusted runtime shader loading. Exit: projects remain portable and exportable without the original asset installation.

### W6: Conditional Advanced Features

- [ ] T17 Evaluate optical flow, segmentation, depth, and tracked masks using local, proven APIs/libraries; define confidence thresholds, correction UI, caching, hardware requirements, and explicit fallback behavior before committing to product scope.
- [ ] T18 Plan editorial assistants separately: beat markers/alignment, match/motion suggestions, source-audio detachment, J/L cuts, and duration-preserving source handles.

Dependencies: approved additional scope and successful quality/performance spikes. These are research tracks, not prerequisites for a useful transition library or guaranteed delivery promises.

## Catalog Coverage

| Families | Work coverage | Primary dependency |
| --- | --- | --- |
| C01-C02 | T04-T08, T09, T11 | Shared overlap schedule and blend/color contract |
| C03-C06 | T09-T12 | Mask/transform interface and parameter UI |
| C07-C09 | T11-T12 | Sampling, edge handling, blur and performance budget |
| C10-C14 | T13-T14; asset variants T15 | Deterministic kernels, intensity limits, resource policy |
| C15-C16 | T13-T16; depth variant T17 | Mask resources, perspective feasibility, optional depth analysis |
| C17 | T17 | Local analysis technology and quality thresholds |
| C18 | T18 | Editing/audio timing tools rather than only render styles |

This table tracks the proposed catalog, not formal requirement approval or implementation evidence.

## Acceptance Gates For Future Implementation

Extend the repository's existing validation approach rather than mistaking a successful compile or picker animation for a working transition.

| Gate | Required evidence before releasing an affected wave |
| --- | --- |
| Timing | Exact output duration; two-clip overlap; consecutive overlaps; no triple overlap; one-frame/short clips; different speeds; variable-frame-rate input; frame-grid boundaries |
| Pixel output | Distinct original A/B fixtures; start/mid/end content; no unintended black/transparent pixels; direction correctness; portrait/square/landscape; source transforms and title/effect interaction |
| Preview/export | Decode both at identical exact timestamps and compare within codec tolerance, including seeking directly into and out of an overlap |
| Sound | PCM sample envelopes, silence, mute, unequal clip gains, speed, clip fades combined with boundary envelopes, no discontinuities, and reported peak-overload risks |
| State | Add/change/remove/batch undo; trim/speed adjustment; split/reorder/delete/duplicate semantics; save/reopen; recovery; version-1 migration; unknown style/resource rejection |
| Interaction | Real mouse and keyboard boundary selection, picker apply/drop, duration changes, scroll/zoom hit testing, accessible labels, minimum window size, and reduced-motion preference |
| Robustness | Cancel rapid preview changes/export; corrupt/missing source; resource traversal; save/export failure preserves original output; missing GPU capability produces an explicit actionable error |
| Performance | Measure representative 1080p/30 transitions on the target Mac, scrub latency and memory during long sequences; set a measured preview budget before claiming real-time performance |

Keep heavy styles out of the default set until they meet the measured budget or offer clearly labeled preview-quality controls. No performance number or visual-parity claim has been measured for these proposed transitions yet.

## Decisions To Approve

Recommended defaults, not blockers to reading this plan:

1. Start with overlap mode, which shortens the sequence, rather than duration-preserving source-handle editing.
2. Ship cross-dissolve and black/white dips first; complete the W2 standard set before stylized or AI-assisted effects.
3. Use a requested default of 0.5 seconds, conservatively capped by short clips and displayed in frames/seconds.
4. Default to equal-power source-audio crossfades; leave background music anchored to absolute timeline time.
5. Transition clip titles with their clips; keep independent title behavior for a later overlay-track feature.
6. Keep all rendering local, use source-level registered styles, and require explicit opt-in/licensed assets for external resources or analysis libraries.

After these decisions and W0 artifacts are approved, produce the formal implementation plan with requirement IDs and task traceability. Implementation should begin with the three-style W1 vertical slice, not all families at once.