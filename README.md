# CutRoom

A local, native macOS video editor built with SwiftUI, AVFoundation, and Core Image. An independent, extensible implementation of familiar iMovie-style editing workflows, not Apple iMovie or a full feature-parity clone.

No server, cloud account, API key, external media service, or third-party dependency is required. Editing and rendering happen on your Mac.

## Run Locally

Requires macOS 14 or newer and Xcode with a Swift 6-capable toolchain. This build was verified with Xcode 26.2 / Swift 6.2.3 on Apple Silicon. Intel and macOS 14 hardware have not been tested.

```sh
zsh scripts/build-app.sh
open dist/CutRoom.app
```

For an optimized development build:

```sh
zsh scripts/build-app.sh release
open dist/CutRoom.app
```

The script creates a locally ad-hoc-signed app bundle. It does not install anything system-wide or produce a notarized distribution build. Open [Package.swift](Package.swift) in Xcode to work on the Swift package, or use VS Code and the build tasks. Prefer the app bundle when testing project-file associations and file dialogs.

## Editing

1. Import video or audio with **Import** or Command-I. Finder files can also be dropped onto the media library. **Create Sample Film** generates an original animated landscape without downloading assets.
2. Click a thumbnail to preview the source. Use its plus button or drag it to the timeline to add it. The **Timeline** button returns from source preview to the edited movie.
3. Select a timeline clip. Drag its yellow edges or edit In/Out in the inspector to trim. Scrub the ruler, then use the scissors or Command-B to split.
4. Drag clips before another clip to reorder, or use the arrow buttons. Duplicate with Command-D; delete with the trash button or Command-Delete. Undo/redo use Command-Z / Shift-Command-Z.
5. Adjust speed, exposure, saturation, look, centered zoom, title, source volume, mute, and fades in the inspector. Use the inspector's settings icon to edit the project name and canvas format.
6. Add audio from the library. Each audio item has independent start, source trim, volume, and fades. Drag its timeline block to move it. Audio is clipped to the video's duration; audio-only export is not supported.
7. Save with Command-S. A `.cutroom` package contains a versioned project document and copies of all imported media, including unused library items. Open packages with Command-O or Finder.
8. Export with Command-E to render a real MP4 through the same composition and effects pipeline used for preview. Exports use 30 fps and the project's canvas: 1920x1080, 1080x1920, or 1080x1080. Export progress and cancellation are available.

The app also keeps local recovery state under `~/Library/Application Support/CutRoom`. Recovery references source files until the project is saved; moving or deleting unsaved sources breaks those references. Saved packages are self-contained. Save stages a replacement before replacing the old project, so budget free space for another full copy of the media. Quitting or closing a modified project prompts to save, discard, or cancel.

## Add A Transition

1. Put at least two video clips on the timeline.
2. Click the **+ marker between clips**, or select the first clip and choose **Transition to Next Clip** in the Inspector.
3. Choose a style from the transition Style picker. There are **19 styles**: cross dissolve; black/white dips; left/right/top/bottom wipes, slides, and pushes; iris open/close; blur dissolve; pixel dissolve.
4. Adjust the frame duration and source-audio mode, then click **Preview Transition** or play across the boundary.
5. To return to a cut, choose **None (Cut)** or **Remove Transition**. Changes support undo/redo and are saved with the project.

Transitions overlap the selected clip ranges and shorten the movie: two five-second clips with a one-second transition produce nine seconds. The default request is 0.5 seconds, capped at half the shorter clip; very short clips cannot accept an overlap. Independent music keeps its existing timeline start. A trim/speed/split that would invalidate an existing transition is rejected: shorten or remove that transition first. Splitting inside an overlap is also blocked.

Source audio supports equal-power crossfade, linear crossfade, or a switch at the overlap midpoint. Equal-power mixing can increase peaks for correlated loud signals; it is not a limiter. Clip titles and existing fades participate in the rendered transition. Preview is single-pass; looping, batch application, favorites, and additional transition families remain planned.

Existing version-1 through version-4 projects open automatically; saved projects now use **version 5** to preserve overlays and cannot be opened by older builds. Use **Save Project As** to retain an old-format original when needed.

## Video Over Video

1. Add at least one main video to the timeline. On a library video, click the **overlapping rectangles** button beside the plus, or right-click and choose **Add as Video Overlay**. In timeline mode, insertion starts at the playhead; from source preview, it starts at zero.
2. Select the new **Layer** row. Choose **Layout** in the Inspector or its right-click menu: four picture-in-picture corners, full frame, or left/right/top/bottom split screen.
3. Adjust independent start, source In/Out, speed, horizontal/vertical position, width, height, rotation, fit/fill, opacity, and color. Position and size use canvas fractions: `0.5x` is half the canvas, and vertical position is measured from the top. Content outside the canvas is cropped.
4. Choose **Normal**, **Screen**, **Multiply**, or **Add** blending. Set fade in/out for transparency fades; these also fade that overlay's source audio. Split-screen presets fit the underlying composite into the other half without stretching it. **Restore Full-Frame Background** leaves the overlay placement in place but restores the background.
5. Overlay audio starts **muted**. Unmute or adjust Volume, then edit its timeline volume line/points just like other clips. Drag the upper name area to move the overlay; double-click it for settings. Right-click for layout, split, mute, layer order, duplicate, or delete. Precise overlay trimming is in the Inspector.
6. Use **Move Layer Forward/Backward** to change stacking. Higher layer numbers render over lower ones; the highest layer row is shown first. Split, duplicate, deletion, settings, and ordering support undo/redo and portable save/reopen.

Up to **eight overlay clips per project** are supported, including split pieces and duplicates. Overlays do not extend the main movie; content after its end is excluded. Layout, opacity, and blend settings are static; only the endpoint fades animate. Split-screen layout changes take effect for the overlay's active interval. All decoding, compositing, mixing, preview, and export run locally using Apple's media frameworks. No network service or downloaded model is used.

## Edit Directly On Timeline Clips

- **Single-click** a clip to select it. **Double-click its upper name area** to open clip settings in a popover, including precise trims, volume, fades, and other adjustments.
- **Right-click** either video or music for split at playhead, volume/mute, add a volume point at the playhead, reset points, fades, duplicate, delete, and settings. Video menus also offer transitions to the next clip. Transition duration/audio remain adjustable through Transition Settings.
- **Drag the green line** in the clip's lower strip up/down to change its overall volume. The name area shows the base volume percentage. With automation, dragging the line scales the envelope using that base volume.
- **Double-click the lower strip** to add a volume point at that position. Drag a dot vertically to change its level or horizontally to change its time. **Right-click a dot > Delete Volume Point** to remove it. Adjacent dots cannot cross. Changes apply when the drag ends and support undo/redo.
- **Move clips using the upper name area**, not the volume strip. Video edge handles still trim selected clips. Music can now be split at the playhead too; its points remain anchored to the source across both halves.
- Video automation follows source trim/speed and multiplies source fades and transition crossfades. The timeline line shows the envelope times base volume, not the additional fade/crossfade envelope or a measured audio waveform. The Inspector graph shows the relative point multiplier. Very short clips may require zooming in for individual points.

## Sound, Splitting, And Endpoint Fades

- **Video sound:** select a video clip, then use **Inspector > Source audio > Volume**. `1x` is the original level, `0.5x` is softer, and `2x` boosts it. **Mute** sets it to zero; turning mute off restores `1x`.
- **Split video:** position the timeline playhead inside the clip and click the scissors, **Split at Playhead** in the Inspector, or Command-B. Splitting within a between-clip transition overlap is blocked until that transition is removed.
- **Music:** import an audio file and use its library plus button to add it. Select its audio strip on the timeline to open **Volume envelope** in the Inspector.
- **Volume points:** click anywhere in the graph to add a point, then drag it vertically for level and horizontally for time. Click a point for numeric time/level controls. **Add Point** inserts at the playhead (clamped to the music range). Trash removes the selected point; reset removes all points. The line ramps smoothly between points; before/after the outermost points, their levels are held. Initial insertion seeds neutral endpoints.
- **Envelope levels:** `100%` preserves the music clip's base Volume, `0%` silences it, and `200%` doubles it. Base volume and audio fades multiply the envelope. Levels above the original can cause clipping; there is no limiter. Point times are displayed relative to the trimmed music, but remain anchored to the original source when trimming or moving the strip. Points outside a trim are retained and can affect interpolation at its edges. Undo/redo, recovery, save/reopen, preview, and export include points.
- **Start/end transitions:** select the first video clip and set **Start & end transitions > Fade in from black**; select the last clip and set **Fade out to black**. Zero disables a fade. These also fade that clip's source audio, but not independent music. They do not shorten the movie. Endpoint transitions currently support black fades, not all between-clip styles.

## Included

- Native media library, search, source preview, and timeline playback.
- One logical video sequence with pairwise transitions, independently timed video overlays, and multiple audio layers.
- Non-destructive trim, split, reorder, duplicate, delete, undo, and redo.
- Constant clip speed from 0.25x to 4x, including pitch-preserving audio processing.
- Original, monochrome, warm, cool, and cinematic looks; exposure and saturation.
- Source orientation, fit-to-canvas framing, and centered zoom/crop.
- Static centered or lower-third titles; fades to/from black and audio fades.
- Nineteen transitions with frame-based duration and audio crossfade controls.
- Picture-in-picture, split-screen, rotation, opacity, four blend modes, transparent fades, and layer ordering.
- Main video, overlay video, and music volume envelopes with on-clip draggable lines/points, linear ramps, numeric adjustments, and undo/redo.
- Portable projects, local recovery, and MP4 rendering.

## Scope And Roadmap

This is a working core with an expanded transition catalog and layered video. **It does not implement all iMovie features.** Still-photo clips/Ken Burns, masks, green screen, stabilization, voiceover recording, automatic ducking, captions, motion keyframes, trailers, 4K/HDR output, and iMovie project import are not included. Overlay placement uses Inspector controls, not on-viewer drag/resize handles.

See the [evidence and feature roadmap](docs/reverse-engineering.md) for precise implementation boundaries. Media compatibility is determined by the installed AVFoundation decoders. Protected media is not supported. Large-project performance, broad codec coverage, and audio pitch quality still need testing with representative real footage.

## Develop And Extend

The [development guide](docs/development.md) explains the model, renderer, persistence boundary, effect extension protocol, and schema evolution. Add features to the domain model and shared renderer, then expose them in the inspector; avoid separate preview-only implementations.

The repository includes the requested [Reverse Engineering Anything skill](.github/skills/reverse-engineering-anything/SKILL.md). In a compatible Copilot session, invoke `/reverse-engineering-anything` with a target and authorized evidence. Its evidence-first process was used for this implementation.

## Verification

```sh
swift test
zsh scripts/build-app.sh
dist/CutRoom.app/Contents/MacOS/CutRoom --smoke-test
```

The native smoke test needs a logged-in macOS graphical session. It uses isolated data in `.build/NativeSmoke`, opens its own editor window, and exits automatically. It does not modify the ordinary application's recovery directory or last-project preference.

When another CutRoom window is open, launch the packaged smoke through Launch Services with an explicit data directory:

```sh
open -n -W --env CUTROOM_SMOKE_DIRECTORY="$PWD/.build/NativeSmoke" --stdout "$PWD/.build/native-smoke.log" dist/CutRoom.app --args --smoke-test
```

Check `.build/native-smoke.log` for `NATIVE SMOKE PASS`; `open` itself does not relay the application's test exit code. This creates a separate test instance and leaves the existing editor intact.

Automated checks cover source-aware split timing, invalid state, JSON round trips, portable save/reopen, failed-save preservation, path traversal rejection, real video/audio export, visible titles, monochrome pixels, portrait orientation, preview/export agreement, and short-clip fades. The native smoke checks import, editing history, duplicate/reorder/delete, save/reopen, actual advancing playback, a nonblank player frame, and window snapshots at standard and minimum sizes.

Transition checks cover migration, overlap timing/limits, invalid boundaries, consecutive portrait transitions, exact endpoints/directions, all 19 styles' preview/export agreement, and PCM crossfade levels. Overlay checks cover presets, transparency, activity intervals, layer ordering, rotation/blend rendering, transition continuity, exported pixels, and exported source-audio automation. The native smoke additionally exercises overlay insertion, layout, ordering, split/undo, save/reopen, real point-insertion/move gestures, playback, and desktop/compact layouts. The [first-release implementation record](docs/transitions-first-release.md) is historical.

Native cached-view screenshots omit the AVPlayer video layer. The smoke saves separate `preview.png` and `overlay-preview.png` files from the actual player's video output. It mixes direct controller calls with selected real mouse gestures, not exhaustive mouse/keyboard testing of every control or file dialog. See [validation limitations](docs/reverse-engineering.md#validation) before relying on broader parity claims.