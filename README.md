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
3. Choose **Cross Dissolve**, **Dip to Black**, or **Dip to White** from the transition Style picker.
4. Adjust the frame duration and source-audio mode, then click **Preview Transition** or play across the boundary.
5. To return to a cut, choose **None (Cut)** or **Remove Transition**. Changes support undo/redo and are saved with the project.

Transitions overlap the selected clip ranges and shorten the movie: two five-second clips with a one-second transition produce nine seconds. The default request is 0.5 seconds, capped at half the shorter clip; very short clips cannot accept an overlap. Independent music keeps its existing timeline start. A trim/speed/split that would invalidate an existing transition is rejected: shorten or remove that transition first. Splitting inside an overlap is also blocked.

Source audio supports equal-power crossfade, linear crossfade, or a switch at the overlap midpoint. Equal-power mixing can increase peaks for correlated loud signals; it is not a limiter. Clip titles and existing fades participate in the rendered transition. This release offers a single-pass preview; looping, batch application, favorites, and other transition families remain planned.

Existing version-1, version-2, and version-3 projects open automatically; saved projects now use version 4 to preserve video and music automation and cannot be opened by older builds. Use **Save Project As** to retain an old-format original when needed.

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
- One logical video sequence with pairwise transitions and multiple independently positioned audio layers.
- Non-destructive trim, split, reorder, duplicate, delete, undo, and redo.
- Constant clip speed from 0.25x to 4x, including pitch-preserving audio processing.
- Original, monochrome, warm, cool, and cinematic looks; exposure and saturation.
- Source orientation, fit-to-canvas framing, and centered zoom/crop.
- Static centered or lower-third titles; fades to/from black and audio fades.
- Cross-dissolve, dip-to-black, and dip-to-white transitions with frame-based duration and audio crossfade controls.
- Video and music volume envelopes with on-clip draggable lines/points, linear ramps, numeric adjustments, and undo/redo.
- Portable projects, local recovery, and MP4 rendering.

## Scope And Roadmap

This is the working core plus the first transition release. **It does not implement all iMovie features.** Transition styles beyond the three listed above, still-photo clips/Ken Burns, picture-in-picture, green screen, stabilization, voiceover recording, automatic ducking, captions, keyframes, trailers, 4K/HDR output, and iMovie project import are not included.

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

Transition checks additionally cover version-1 migration, overlap timing and limits, invalid boundaries, consecutive portrait transitions with track reuse, decoded midpoint pixels for all three styles, preview/export agreement, mixed PCM crossfade levels, and multiplying clip/transition audio envelopes. The native smoke also exercises transition add/replace/remove/duration, undo/redo, persistence, and playback through an overlap. See the [first-release implementation record](docs/transitions-first-release.md).

Native cached-view screenshots omit the AVPlayer video layer. The smoke test saves a separate `preview.png` from the actual player's video output and validates its pixels. The smoke calls editor actions directly; it is not automated mouse/keyboard testing of every control or file dialog. See [validation limitations](docs/reverse-engineering.md#validation) before relying on broader parity claims.