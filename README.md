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

### Timeline Shortcuts

| Action | Shortcut |
| --- | --- |
| Play / pause | Space |
| Import media | Command-I |
| Insert media at the playhead | Option-Command-I |
| Split at the playhead | Command-B |
| Duplicate selection | Command-D |
| Delete selected timeline item or transition | Delete (Backspace) or Command-Delete |
| Navigate clip edges on the same timeline row | Left / Right Arrow |
| Select a nearby clip on the row above / below | Up / Down Arrow |
| Move selected clip earlier | Option-Command-Left Arrow |
| Move selected clip later | Option-Command-Right Arrow |
| Undo | Command-Z |
| Redo | Shift-Command-Z |
| Save | Command-S |
| Save as | Shift-Command-S |
| Open project | Command-O |
| Export movie | Command-E |

Click a timeline clip before using Left or Right to select its neighbor on the same row. When the playhead is at a clip's start or end, it stays at the same edge of the selected neighbor. From inside a clip, Left selects the previous end and Right selects the next start. A clip is shown in full if it fits; otherwise as much as possible is shown from the selected edge. At the first or last clip on that row, another press moves the playhead to its outer edge and reveals it. At a selected clip's end, the paused preview shows its final frame while the playhead remains at the exact boundary. The system alert sounds only when neither the playhead nor the timeline can move. The playhead stays within the movie's duration, even if an audio or text clip extends beyond it. Click the timeline before using Space or Delete if a text field was active. While editing text, these keys type or delete text instead.

Canvas, Art, Text, and Audio clips share the same bold yellow selection outline. The first mouse press anywhere inside a clip selects it, including the Art item's animation area below its header. Delete (Backspace), Forward Delete, Command-Delete, and the toolbar trash button remove only the selected clip; Art uses the same deletion and undo/redo behavior as the other tracks. While a text field is active, ordinary Delete edits text instead.

Populated Text rows have the same height as Art and Audio. Text and Art strips always show their Start, End, and intermediate position dots; click a dot to edit it, or drag an intermediate dot to retime it. Audio volume and Canvas framing dots remain visible without selecting the clip, including endpoint dots before any points are saved. Clicking an unsaved endpoint enables editing; displaying it alone does not change the project.

Drag an Art or Audio strip's body left or right to move it, just like Text. Selected Canvas, Art, Text, and Audio clips show a horizontal resize cursor at their yellow edge handles; drag either edge to shrink or expand. Body and edge drags on Art, Text, and Audio keep the entire clip between zero and the main video's end. Existing overlong clips are shortened to fit when moved. Without a main video, these tracks can still define the canvas duration; audio/video trims also respect their source media limits. Art's animation area is draggable too. On an audio envelope, horizontal line drags move the strip, vertical line drags adjust volume, and dot drags continue to edit their time and level.

Up and Down move between populated video, overlay, text, and audio rows, selecting the closest clip in time. Reversing direction returns to the previously selected clip on that row until you select a different clip horizontally or click elsewhere. The timeline scrolls only when the selected clip is entirely out of view. At the top or bottom row, the system alert sounds.

1. Import pictures, video or audio with **Import** or Command-I. To choose one file and add it to the timeline in one step, use **Insert Media…** or Option-Command-I; video and pictures are inserted at the playhead, while music starts there on an audio track. Visual insertion at a cut is immediate; inside a clip, choose **Before**, **Split and Insert**, or **After** (or cancel). Move the playhead outside a transition overlap first; inserting before or after a clip cannot break its attached transition. When previewing a library source, insertion uses the last timeline playhead position. You can also drag a Finder file directly onto the main video or audio lane to insert it at that point. Newly inserted files are added to the project library automatically. Finder files can also be dropped onto the media library. **Create Sample Film** generates an original animated landscape without downloading assets.
2. Click a library thumbnail to preview the source; a yellow outline marks the selected media and clears the timeline selection. Selecting a timeline item returns to the movie and clears the media selection. When a project opens, its clip at the starting playhead is selected. Use a media item's plus button or drag it to the timeline to add it. Finder and media-panel visual drops insert at the drop location: at a cut insertion is immediate; inside a clip choose **Before**, **Split and Insert**, or **After**. Cancelling preserves the project and selection. Transition overlaps cannot be split. Music drops use their audio start position, and existing timeline clips can still be reordered. Drop Finder files onto the Video/Canvas row; the row highlights while targeted. Multiple visual files are inserted in order after the first inserted clip; cancellation or an error stops the remaining files. The import and insertion undo together. The **Timeline** button returns from source preview to the edited movie.
   To remove an item, right-click its thumbnail and choose **Remove from Media**. Media used by a video, audio, or overlay clip cannot be removed until every such clip is deleted from the timeline. Removal does not delete the original file. It can be undone; however, saving over a project package after removing media stored in that package clears undo/redo history because the package's removed copy no longer exists.
3. Click anywhere on a timeline track to move the playhead; clicking a clip also selects it. Drag its yellow edges or edit In/Out in the inspector to trim. Position the playhead, then use the scissors or Command-B to split.
4. Drag clips before another clip to reorder, or use the arrow buttons. Duplicate with Command-D; delete with Delete, Command-Delete, or the trash button. Undo/redo use Command-Z / Shift-Command-Z.
5. Adjust speed, exposure, saturation, look, centered zoom, source volume, mute, and fades in the inspector. Add titles on the Text track. Toggle **Reverse video and audio** to play just the selected video clip backward, including its source audio. Use the inspector's settings icon to edit the project name and canvas format.
6. Add audio from the library. Each audio item has independent start, source trim, volume, and fades. Drag its timeline block to move it. With main video, audio is clipped to that video's duration. Without main video, the longest audio/overlay end determines duration and a local black video canvas is created. Music-only projects export as video files, not standalone audio files; GIF exports are silent.
7. Save with Command-S. A `.cutroom` package contains a versioned project document and copies of all imported media, including unused library items. Open packages with Command-O or Finder.
8. Export with Command-E, choose a preset or custom settings, then choose a destination. MP4 and MOV exports use the same effects and audio mix as preview. Animated GIF export uses the rendered timeline, with selectable resolution down to a 64-pixel short edge, framing, and frame rate down to 10 fps; GIFs are silent and can become large. Export progress and cancellation are available.

### GIF / Picture Art Track

1. Drag a GIF or picture from Finder or Media onto the **Art** lane, including an occupied Art layer, to add it at the drop position. Finder drops also import the source; Media drops reuse it and return from source preview to the timeline. You can also click **Add GIF or Picture at Playhead**, use the timeline's art toolbar button, or right-click an imported image and choose **Add to Art Track**. Art can start a movie on a black canvas without a video.
2. Non-overlapping items share an Art row; overlapping items use separate rows. Splitting art keeps the two pieces on the same row, links their boundary frames, clears the left piece's exit and the right piece's entrance, and retains the outer animations. Drag a strip to move it; select it to use the Inspector's **Specific**, **Frame**, and **Animation** tabs. Timing is under **Specific**. Selecting a timeline frame dot opens **Frame**. Transparent pixels remain transparent. GIF frames play with their stored delays and loop for the item's duration, independently of the file's loop count; pictures stay visible and support the same entrance, emphasis, and exit animations.
   Selecting the End dot keeps the playhead at the exact boundary while showing a visible final preview frame, including fractional timings and Art clipped at the video's end.
   **Apply changes to all frames** in Art/Text's Frame tab defaults to checked when all position/size/rotation poses are identical, and unchecked for existing motion. Checked edits move all frames by the same offset, resize proportionally, and rotate by the same amount, preserving motion and timing. Changes stop together at allowed position/size limits. Adding a new intermediate frame unchecks it and shows “Now editing this frame only”; selecting an existing dot does not. Recheck anytime—checking alone changes nothing. Each item's choice is retained for the editing session; reopening derives the default from its poses. Frame curves and dot timing still edit only the selected frame. Pose edits, including linked boundary updates, undo together.
   Under **Frame**, select the Start or End dot and drag the outlined art in the preview or adjust its position, width, height, and rotation. Use **Add at Playhead** for an intermediate position; drag its dot to retime it or select it and choose **Remove**. Motion interpolates between dots, with independent Arrive and Depart curves. **Link Previous** and **Link Next** share the position, size, and rotation of neighboring Art boundary frames on the same row; choose which frame to keep if they differ. Other frames, effects, and timing remain independent. The outline follows a preview drag; the image updates when released. Duration changes stretch the motion with the clip. Frame motion combines with entrance, emphasis, and exit effects in preview and export.
3. Under **Animation**, choose **Entrance** and **Exit** independently: **None**, **Fade**, **Pop**, or **Fly Left / Right / Up / Down**. Fly directions name the entrance or exit edge. Set each duration in seconds.
   Art clips with older separate fades keep them in addition to these animations. Use **Clear Legacy Fades** in the Animation tab to remove them; this can be undone.
4. Under **Emphasis**, choose **None**, **Pulse**, **Spin**, or **Bounce**. Set **Start after** relative to the item's start and its duration. Emphasis runs once between entrance and exit; it shortens or is skipped if there is insufficient time. Entrance and exit also shorten to fit short items. Zero duration makes an entrance or exit immediate.
   **Animation → Advanced Content Framing** pans, zooms, and rotates the content inside an Art or Text frame independently of its placement on the canvas. Text framing is proportional to the current text bounds, including after changing its wording or font. When framing changes the appearance, the framing section's **Active** heading is bright yellow and a yellow viewfinder icon appears in the Art or Text timeline clip, even when unselected. The Animation tab also has an indicator; simply opening the editor does not activate it. Text boundary frames can link to adjacent titles on the same timeline row.
5. Scrubbing, playback, and export use the same GIF frames and animation. With a main video, GIFs are clipped to that movie and exit at their visible end. Duplicate, delete, layer ordering, undo/redo, and portable project saving work like other overlays. GIFs share the eight-overlay limit. Individual GIFs are limited to 2,000 frames and 256 MB of decoded pixels; oversized or invalid files report an error.

Empty Canvas, Art, Text, Audio, and existing empty Lyrics lanes use small plus-button hints. Art, Text, and Audio use muted track colors that also tint their inspectors. The empty Canvas lane is not a black timeline strip; the movie's actual background remains black.

Canvas, Art, and Audio highlight the destination lane while a Finder or Media item is dragged over it, including empty lanes and occupied Art/Audio rows. Only the hovered row highlights, and the highlight clears when the drag leaves or ends. Moving a Text or Audio clip also highlights its row while its position is previewed.

GIFs added as ordinary pictures or picture overlays still use only their first frame; use **Add to Art Track** for animation.

### Animated Text Track

Create an RTF document with the **text-plus** button in Media, or import an `.rtf` file with **Import**. The rich-text editor formats selected text with bold, italic, underline, strikethrough, subscript, superscript, colors, fonts, alignment, and line spacing. Choose an installed font family from the font menu; **Fonts…** opens the macOS font panel for further options. **Save** stores the document in Media; **Export RTF…** writes a separate file for editors such as TextEdit. Attachments are not supported, and RTF documents are limited to 1 MB and 512 UTF-16 text units. Advanced RTF features outside these text styles may not render identically.

Use the Media item's plus button or drag it to the Text lane to add a three-second copy at the playhead or drop position. Each timeline clip keeps its own RTF: editing the Media document does not change existing clips. Select a clip and choose **Edit Rich Text…** to edit that copy, or **Format Rich Text…** to convert an ordinary text clip. Export from the editor when you want a separate RTF file. CutRoom projects include their Media documents and timeline copies when saved.

1. In Timeline mode, place the playhead where the text should begin, then click **Add Text at Playhead** in an empty Text lane, the timeline toolbar's text-plus button, or **Clip → Add Text at Playhead**. The new title's left edge stays at the playhead. To place two titles in sequence on the same row, click the timeline ruler at or after the first title's right edge before adding the next. A new title lasts three seconds, or the remaining video duration if shorter. With no video, you can start a text-only movie on a black canvas.
2. Right-click a blank spot in the Text lane and choose **Add Text Here** to insert at the pointer instead. Right-click a title to edit, add a frame, split at the pointer, duplicate, or delete that title. On overlapping rows, the menu applies to the row you clicked.
3. In **Inspector → Specific**, type the text and press Return for a new line. Each clip accepts up to 512 UTF-16 text units. Choose a font, color, left/center/right/justified alignment, and extra line spacing (a multiple of the font size). Justification stretches wrapped lines; the last line of each paragraph remains unexpanded. Set an outline width and color, and optionally enable a colored shadow; these settings apply to the whole text clip. Text, outline, and shadow colors use the white, yellow, and black palette. Available fonts include **Kaiti SC** (Simplified Chinese) and **Kaiti TC** (Traditional Chinese) when those macOS fonts are installed. Under **Frame**, new titles have pinned **Start** and **End** dots. Start is selected; both poses are identical until edited. Drag the text or its handles in the preview, or use the **Horizontal**, **Vertical**, **Size**, and **Rotation** sliders. **Motion: Arrive** and **Motion: Depart** are independent: Start has only Depart, End has only Arrive, and intermediate dots have both.
4. Click a dot to see its fully visible editing pose. Scrub or play to see the animated result. Use **Add at Playhead** for an intermediate dot you can drag or remove.
5. In **Animation**, set **Entrance**, **Emphasis**, and **Exit** for the whole title using the same options and timing as Art. The timeline strip displays all three; position dots control motion only. New titles start with no effects. Entrance and exit shorten to fit, and emphasis runs between them when there is time.
6. Older titles with per-frame effects keep their original playback. Choose **Replace with clip animation** to replace those effects with the new controls; undo restores them. **Reset Appearance** restores two stationary endpoints and clears animation without changing the wording or timing.
7. Drag the strip to move it. **Duplicate** creates an independent copy at the same time. Overlapping titles occupy separate rows so you can select either; later-added titles appear on top in the movie. **Delete** removes only the selected title. Edits support undo and redo.
8. Under **Inspector → Frame → Boundary Links**, use **Link Previous** to share this title’s Start with the left title’s End, or **Link Next** to share its End with the right title’s Start. The neighbor is on the same Text row. If the frames differ, choose which to keep. Position, displayed size and rotation stay in sync; wording, color, effects and timing remain independent. Unlink either side separately. Splitting a title links the new neighboring ends automatically; for clip animations it also clears the left exit and right entrance.

Text uses movie time, so it can span cuts and transitions. Adding text does not change existing per-clip titles or lyrics. Text beyond the main video's end stays editable but is not exported.

### Pictures And Animated Framing

1. Import a picture and use the **Pictures** library filter. Add it with **+** or drag it to the visual timeline. Each new picture lasts **5 seconds**. Change **Picture duration** in the Inspector and press Return or the checkmark; dragging either timeline edge also changes its duration. Duration changes stretch the picture's animation to fit.
2. Select a picture or video, then choose **Edit Pan, Zoom & Rotation…** in the Inspector or right-click menu. **Start** and **End** select the boundary frames. Scrub the panel's time slider and choose **Add Frame Here** for intermediate frames.
3. Drag the yellow camera rectangle to pan; drag a corner to zoom, or the round handle above the rectangle to rotate. Numeric fields (press Return) and sliders control horizontal/vertical center, zoom and rotation. The **Live framing preview** shows the camera result while dragging, before release; releasing commits one undoable edit. Scrub the time slider or use its **Play/Pause** button to preview content framing without editing frames; playback stops at the end and can be replayed. This preview shows the content framing, not the full movie or entrance/emphasis/exit effects. Framing sliders also support Left/Right arrow keys and accessibility adjustments. Intermediate frame times are relative to the trimmed clip; start/end times follow the clip boundaries. Close the panel with **Done** to watch the full movie preview.
4. Split at the timeline playhead as usual. The two pieces share a **linked split-boundary frame**: changing its pan, zoom or rotation on either side updates the other. Other frames remain independent. Use **Unlink Previous** or **Unlink Next** to edit separately. Links survive saving and reopening; duplicates receive independent frames, not inherited links.
5. The link panel has independent **Start → Previous clip’s end** and **End → Next clip’s start** rows, showing the neighbor's name and link status. Only these touching boundary frames can link; intermediate frames cannot. Main clips use timeline order; overlays use start-time order within their own lane. If poses differ, choose which named boundary frame to keep. **Unlink Previous** leaves the Next link intact, and vice versa. Links share pan/zoom/rotation only, not timestamps or easing. Reordering, trimming or inserting clips removes links that no longer join adjacent endpoints.
6. **Into frame** and **Out of frame** choose independent Ease, Linear, Exponential or Spring curves. **Spring** adds a slight overshoot and settles at the keyframe. It is also available for text Arrive/Depart motion. New animation still defaults to ease-in/ease-out. Motion presets affect camera movement, not clip duration or video playback speed.
7. Every visible frame appears as a selectable dot on the framing time slider and the picture/video timeline. Drag intermediate dots to retime them in one undoable operation; dots cannot cross their neighbors and endpoints stay fixed. A white ring identifies linked boundary frames; labels identify Previous or Next. Endpoint dots tolerate tiny duration rounding differences and stay inside the rail, including on narrow clips. Video framing dots sit above the source-audio envelope.
8. **Remove Frame** deletes an intermediate frame. **Reset Framing** removes this clip's animation and links and restores centered 1× framing. Undo/redo includes duration, framing gestures and linked changes as single operations.

The same framing editor works on video and picture overlays; use **Add as Picture Overlay** on a library picture. Camera motion is separate from the overlay's placement, rotation and opacity. Pictures have no audio, speed or lyrics controls. Video animation is anchored to source time, so trimming hides keys rather than moving them and speed retimes the motion.

When opening or recovering an existing project, custom motion curves revert to their stored easing presets and unsupported frame links are removed. Valid adjacent endpoint links remain, separated into independent pairs. This conversion changes the loaded project; the saved package is not overwritten until you save.

Camera components interpolate using the segment's easing; rotation follows its numeric angle difference, not shortest-angle wrapping. The rectangle shows the sampled camera area; parts outside the source reveal the background rather than automatically cropping. The panel shows the original oriented source alongside a live camera-only preview; the live preview does not include titles, color effects, transitions or other overlays. The main viewer/export shows the final composite. Multi-image/animated picture formats use their first image only, except GIFs explicitly added to the Art track. Saved originals remain in the portable project; generated rendering carriers are not saved as media. See the [implementation plan and validation](docs/framing/plan.md) for scope and evidence.

### Speed And Preview Updates

Main clips and overlays retain **speed presets** (0.25×, 0.5×, 1×, 1.5×, 2×, 4×) alongside a **Speed slider** from **0.25× to 4×**. The preset menu sits on the left and the shorter slider fills the rest of the same row. The slider uses the same small, unticked style as the other inspector sliders and rounds adjustments to 0.01×. For an exact decimal speed, enter a value (for example, `1.37`) beside the slider and press **Return**. Typing alone does not change the project; incomplete, nonnumeric, and out-of-range text is not applied or silently clamped. Use a decimal point. Custom values survive save/reopen and undo/redo; transition-duration validation still applies.

Previously saved projects that turned black after fractional trims, speed changes, or transition-frame edits can be reopened in the updated app without deleting clips or resetting settings. Composition timing now uses consistent nearest-tick boundaries; invalid video instruction schedules report an error instead of silently installing a broken preview.

Volume, mute, gain-point edits, music fades, and transition audio modes update the existing timeline player's audio mix without resetting video or playback time. Timing/speed and visual edits pause playback and rebuild the preview, retaining the previous item while the build is pending. Playback becomes available after the replacement is ready and its seek completes. Errors remain visible; **Reload Preview** retries without removing/readding clips (use **Timeline** when viewing a source).

Regression checks use generated media, including decoded moving frames after rapid speed changes. The reported persistent black preview on affected imported footage has **not been reproduced or verified fixed**; representative phone/camera footage still needs manual testing.

## Export Formats And Presets

All encoding runs locally. **MP4 / H.264 + AAC** is the recommended sharing format. The presets below use it unless noted; platform names are convenient starting points, not upload certification or automatic publishing.

| Preset | Output / video bitrate | Audio |
| --- | --- | --- |
| WhatsApp / Compact | 480 short edge, 1 Mbps | AAC 96 kbps |
| Small | 360 short edge, 0.6 Mbps | AAC 96 kbps |
| Standard | 480 short edge, 2 Mbps | AAC 128 kbps |
| HD | 720 short edge, 4 Mbps | AAC 128 kbps |
| Full HD | 1080 short edge, 8 Mbps | AAC 128 kbps |
| QHD | 1440 short edge, 16 Mbps | AAC 128 kbps |
| 4K | 2160 short edge, 35 Mbps | AAC 128 kbps |
| Instagram Reels / Stories; YouTube Shorts | 1080x1920, 8 Mbps | AAC 128 kbps |
| Instagram Portrait Feed | 1080x1350, 8 Mbps | AAC 128 kbps |
| Instagram / Facebook Square | 1080x1080, 8 Mbps | AAC 128 kbps |
| Facebook Landscape | 1280x720, 4 Mbps | AAC 128 kbps |
| YouTube Full HD / 4K | 1920x1080 / 3840x2160, 8 / 35 Mbps | AAC 128 kbps |
| Editing Master | 1080 short edge, MOV / ProRes 422 LT | AAC 256 kbps |

- General presets preserve the project's aspect ratio; social presets select their listed aspect. Choose **Fit / Letterbox** (default) or **Fill / Crop** for the main video. Titles, lyrics and normalized overlay layouts are rendered for the output canvas. Export settings do not change the saved project.
- All presets default to 30 fps; custom output supports 24, 25, 30 and 60 fps. Higher frame rates do not synthesize new motion, and upscaling does not restore source detail. Output is SDR, not HDR.
- Custom formats also include **MP4 / HEVC** and **MOV / H.264**. HEVC may achieve acceptable quality at lower bitrates, but is less universally compatible. ProRes produces much larger editing files, still with AAC audio and the existing SDR rendering pipeline; it is not a lossless original-media archive.
- The video bitrate slider/numeric field supports 0.25-100 Mbps for H.264/HEVC; ProRes controls its own bitrate. Audio options range from 64 to 320 kbps at 48 kHz stereo. The dialog estimates file size and reports the actual size after export. Estimates are approximate, especially for ProRes and simple/static content.
- Compact targets roughly **8.5 MB per minute** including estimated overhead. There is **no enforced file-size cap**: long movies can still exceed a destination's limits. WhatsApp, Instagram, Facebook and YouTube may impose changing duration, size, account or upload-route restrictions and may recompress uploads. Select a lower bitrate/resolution or shorten the movie when necessary. These outputs have been decoded locally, not uploaded to those services for certification.
- Cancellation/failure removes the temporary export and leaves an existing destination intact. Settings are retained for the current app session, not stored in the project.

The app also keeps local recovery state under `~/Library/Application Support/CutRoom`. Recovery references source files until the project is saved; moving or deleting unsaved sources breaks those references. Saved packages are self-contained. Save stages a replacement before replacing the old project, so budget free space for another full copy of the media. Quitting or closing a modified project prompts to save, discard, or cancel.

## Add A Transition

1. Put at least two video clips on the timeline.
2. Click the **+ marker between clips**, or select the first clip and choose **Transition to Next Clip** in the Inspector.
3. Choose a style from the transition Style picker. There are **19 styles**: cross dissolve; black/white dips; left/right/top/bottom wipes, slides, and pushes; iris open/close; blur dissolve; pixel dissolve.
4. Adjust the frame duration and source-audio mode, then click **Preview Transition** or play across the boundary.
5. To return to a cut, choose **None (Cut)** or **Remove Transition**. Alternatively, select the transition and press **Delete**; the right clip is selected at its new start. Changes support undo/redo and are saved with the project.

Transitions overlap the selected clip ranges and shorten the movie: two five-second clips with a one-second transition produce nine seconds. The default request is 0.5 seconds, capped at half the shorter clip; very short clips cannot accept an overlap. Independent music keeps its existing timeline start. A trim/speed/split that would invalidate an existing transition is rejected: shorten or remove that transition first. Splitting inside an overlap is also blocked.

Source audio supports equal-power crossfade, linear crossfade, or a switch at the overlap midpoint. Equal-power mixing can increase peaks for correlated loud signals; it is not a limiter. Clip titles and existing fades participate in the rendered transition. Preview is single-pass; looping, batch application, favorites, and additional transition families remain planned.

Existing version-1 through version-8 projects open automatically with an empty Text track. Older titles retain their original motion and effect timing. Saved projects use **version 22** and cannot be opened by older builds. Use **Save Project As** to retain an old-format original when needed.

## Offline Automatic Lyrics

1. Import a song, add it to the timeline, then select **Lyrics...** in the Inspector or the clip's right-click menu. Library **Add with Lyrics...** adds the item and opens this panel. Main video and overlay clips with audio also support lyrics.
2. Select the vocal language. **Offline model ready** means macOS reports an installed on-device speech model. Click **Generate Lyrics (Offline)** and grant macOS Speech Recognition permission when requested. Use the packaged app, not the bare Swift executable, for this permission flow.
3. Recognition analyzes the selected source trim locally in 40-second chunks, groups timestamped words into lines, and adds them to the project. Progress and cancellation are available. Replacing existing lyrics requires confirmation; failure or cancellation keeps existing lyrics.
4. Review the text and **Source In/Out** seconds. Apply row edits with the checkmark or Return; play buttons seek to a line, trash deletes it, and **Add at Playhead** inserts into an empty interval. Undo/redo is available. Times refer to the original source, so lines follow clip moves, trims, speed, duplication and splits.
5. Choose **Center** or **Lower Third**, text size, and **Show lyrics**. Close the panel to watch the movie. Lyrics appear in the player and are burned into exported MP4 frames, after video overlays. For music-only projects, they appear on the generated black canvas. Video overlays can be added over this canvas too.
6. **Import LRC** reads a local UTF-8 timed lyric file without recognition or permission. Standard `[mm:ss.xx]` timestamps, repeated timestamps, `[offset:milliseconds]`, and empty lines that clear the display are supported. LRC times refer to the full source media. Use manual lines or LRC when a language model is unavailable.

**Offline boundary:** every recognition request requires on-device processing; there is no server fallback, web lyric search, API key, external executable, or in-app model download. Automatic generation needs a model already installed in macOS and Speech permission. Missing models disable generation; manual editing and LRC import still work entirely offline. On this development Mac, English (US) reports on-device support, while Chinese and Japanese did not have installed models at the time checked.

**Accuracy and limits:** Apple's speech recognizer is not a dedicated singing/vocal-separation model. Instruments, harmonies, long held notes, chunk boundaries, and unclear vocals may cause omissions, incorrect text or timing. Instrumental music has no words to recover. Review before export; this is best-effort automatic transcription, not guaranteed lyric retrieval. Display is line-by-line, not word-highlighted karaoke. Each clip allows up to 2000 non-overlapping lines, 240 characters per line. If multiple enabled lyric tracks overlap, the last track in project order supplies the displayed line; disable unwanted tracks with Show lyrics. Mute/volume controls do not disable lyrics.

## Video Over Video

1. Add video or music to the timeline. On a library video, click the **overlapping rectangles** button beside the plus, or right-click and choose **Add as Video Overlay**. In timeline mode, insertion starts at the playhead; from source preview, it starts at zero.
2. Select the new **Layer** row. Choose **Layout** in the Inspector or its right-click menu: four picture-in-picture corners, full frame, or left/right/top/bottom split screen.
3. Adjust independent start, source In/Out, speed, horizontal/vertical position, width, height, rotation, fit/fill, opacity, and color. Position and size use canvas fractions: `0.5x` is half the canvas, and vertical position is measured from the top. Content outside the canvas is cropped.
4. Choose **Normal**, **Screen**, **Multiply**, or **Add** blending. Set fade in/out for transparency fades; these also fade that overlay's source audio. Split-screen presets fit the underlying composite into the other half without stretching it. **Restore Full-Frame Background** leaves the overlay placement in place but restores the background.
5. Overlay audio starts **muted**. Unmute or adjust Volume, then edit its timeline volume line/points just like other clips. Drag the upper name area to move the overlay; double-click it for settings. Right-click for layout, split, mute, layer order, duplicate, or delete. Precise overlay trimming is in the Inspector.
6. Use **Move Layer Forward/Backward** to change stacking. Higher layer numbers render over lower ones; the highest layer row is shown first. Split, duplicate, deletion, settings, and ordering support undo/redo and portable save/reopen.

Up to **eight overlay clips per project** are supported, including split pieces and duplicates. With main video, overlays do not extend the movie; content after its end is excluded. Without main video, audio and overlays determine the canvas duration. Overlay layout, opacity, and blend settings are static; source-camera framing and endpoint fades can animate. Split-screen layout changes take effect for the overlay's active interval. All decoding, compositing, mixing, preview, and export run locally using Apple's media frameworks; these visual effects require no network service or model.

## Edit Directly On Timeline Clips

- **Single-click** a clip to select it. **Double-click its upper name area** to open clip settings in a popover, including precise trims, volume, fades, and other adjustments.
- **Right-click** either video or music for split at playhead, volume/mute, add a volume point at the playhead, reset points, fades, duplicate, delete, and settings. Video menus also offer transitions to the next clip. Transition duration/audio remain adjustable through Transition Settings.
- **Drag the green line** in the clip's lower strip up/down to change its overall volume. The name area shows the base volume percentage. With automation, dragging the line scales the envelope using that base volume.
- **Double-click the lower strip** to add a volume point at that position. Drag a dot vertically to change its level or horizontally to change its time. **Right-click a dot > Delete Volume Point** to remove it. Adjacent dots cannot cross. Changes apply when the drag ends and support undo/redo.
- **Move clips using the upper name area**, not the volume strip. Video edge handles still trim selected clips. Music can now be split at the playhead too; its points remain anchored to the source across both halves.
- The music Inspector graph uses the same playable time range as its timeline strip, including source trim and placement. Points beyond the timeline end are hidden, not deleted; extending the video reveals them again. The source Out setting remains unchanged. Music entirely outside the timeline has no editable inspector graph.
- Video automation follows source trim/speed and multiplies source fades and transition crossfades. The timeline line shows the envelope times base volume, not the additional fade/crossfade envelope or a measured audio waveform. The Inspector graph shows the relative point multiplier. Very short clips may require zooming in for individual points.

## Sound, Splitting, And Endpoint Fades

- **Video sound:** select a video clip, then use **Inspector > Source audio > Volume**. `1x` is the original level, `0.5x` is softer, and `2x` boosts it. **Mute** sets it to zero; turning mute off restores `1x`.
- **Split video:** position the timeline playhead inside the clip and click the scissors, **Split at Playhead** in the Inspector, or Command-B. Splitting within a between-clip transition overlap is blocked until that transition is removed.
- **Insert a source range:** return to **Timeline** mode, position the playhead, then right-click a library video and choose **Insert Range at Playhead…**. Enter source in/out seconds using a decimal point, then **Insert**. At a cut the range is inserted immediately; inside a clip choose whether to insert before it, split it, or insert after it. One undo restores the entire edit. Overlaps and edits that would invalidate transitions are rejected, not silently changed. Existing music and overlays keep their absolute positions. If there is no main video, the first range starts at zero. The library plus button inserts at the playhead; Finder and library video-lane drags use the same placement choices at the drop location. Graphical range selection and snapping are future work.
- **Music:** import an audio file and use its library plus button to add it, or drag it into the audio area at the desired horizontal time. Non-overlapping audio clips automatically share rows; overlapping clips use separate rows. The arrangement updates after moving a clip and does not change audio mixing. An audio strip shows its full duration, even past the movie's end. Select its audio strip on the timeline to open **Volume envelope** in the Inspector.
- **Use a video's audio:** drag a library video into the empty audio area or onto an existing audio lane, or right-click it and choose **Add as Audio** at the timeline playhead (zero from source preview). This creates a selected, independent audio strip using the original file, without adding video or changing/muting existing clips. Videos without an audio track are rejected with an error. Each addition is one undo/redo step; volume, mute, trims, fades and saving work like music. Starts clamp to the current timeline duration (zero on an empty timeline); audio beyond the main video's end is not played/exported and does not extend it. With no main video, audio defines the music-canvas duration. This is not detach-audio; ordinary library plus/video-lane drops still add video.
- **Volume points:** click anywhere in the graph to add a point, then drag it vertically for level and horizontally for time. Click a point for numeric time/level controls. **Add Point** inserts at the playhead (clamped to the music range). Trash removes the selected point; reset removes all points. The line ramps smoothly between points; before/after the outermost points, their levels are held. Initial insertion seeds neutral endpoints.
- **Inspector envelope:** Start and End dots are always visible, including at a trimmed or movie-limited end; click or drag one to edit that endpoint. Drag the line up/down to shift all point levels together without changing their times or the envelope shape. The shared shift stops when any point reaches 0% or 200%, includes retained offscreen points, and commits as one undoable edit. This changes relative envelope levels, not the clip's base Volume.
- **Envelope levels:** `100%` preserves the music clip's base Volume, `0%` silences it, and `200%` doubles it. Base volume and audio fades multiply the envelope. Levels above the original can cause clipping; there is no limiter. Point times are displayed relative to the trimmed music, but remain anchored to the original source when trimming or moving the strip. Points outside a trim are retained and can affect interpolation at its edges. Undo/redo, recovery, save/reopen, preview, and export include points.
- **Start/end transitions:** select the first video clip and set **Start & end transitions > Fade in from black**; select the last clip and set **Fade out to black**. Zero disables a fade. These also fade that clip's source audio, but not independent music. They do not shorten the movie. Endpoint transitions currently support black fades, not all between-clip styles.

## Included

- Native media library, search, source preview, and timeline playback.
- One logical video sequence with pairwise transitions, independently timed video overlays, and multiple audio layers.
- Non-destructive trim, split, reorder, duplicate, delete, undo, and redo.
- Constant clip speed from 0.25x to 4x, including pitch-preserving audio processing.
- Original, monochrome, warm, cool, and cinematic looks; exposure and saturation.
- Still-picture clips with five-second defaults, editable duration, and picture overlays.
- Source orientation, fit-to-canvas framing, and pan/zoom/rotation keyframes on pictures and videos, with linked split boundaries.
- Independent animated text clips, static centered or lower-third clip titles, fades to/from black and audio fades.
- Nineteen transitions with frame-based duration and audio crossfade controls.
- Picture-in-picture, split-screen, rotation, opacity, four blend modes, transparent fades, and layer ordering.
- Main video, overlay video, and music volume envelopes with on-clip draggable lines/points, linear ramps, numeric adjustments, and undo/redo.
- Portable projects, local recovery, and MP4/MOV rendering from compact 360p through 4K, with social presets and custom encoding controls.
- Music-only lyric videos, on-device automatic lyric generation, local LRC import, timed text editing, and shared preview/export text rendering.

## Scope And Roadmap

This is a working core with pictures, camera animation, transitions, layered video, and timed lyrics. **It does not implement all iMovie features.** Masks, green screen, stabilization, voiceover recording, automatic ducking, SRT export, word-highlighted karaoke, keyframed overlay placement/opacity, trailers, HDR output, and iMovie project import are not included. Overlay placement uses Inspector controls, not on-viewer drag/resize handles.

See the [iMovie for Mac gap analysis](docs/imovie-parity/spec.md) and [phased implementation plan](docs/imovie-parity/plan.md) for the current source-backed comparison, official Apple references, priorities, dependencies, and acceptance criteria. The plan distinguishes completed work from proposed features; it is not a claim of full parity. The earlier [reconstruction evidence and roadmap](docs/reverse-engineering.md) includes historical implementation details. Media compatibility is determined by the installed AVFoundation decoders. Protected media is not supported. Large-project performance, broad codec coverage, and audio pitch quality still need testing with representative real footage.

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

Add `--env CUTROOM_SMOKE_MOVEMENT_ONLY=1` to the `open` command for focused Art/Text/Audio body and edge-drag checks: left/right movement, zero and video-end clamping, resizing, undo/redo, horizontal envelope-line movement, and preserved vertical volume/point editing.

Add `--env CUTROOM_SMOKE_INSPECTOR_VOLUME_ONLY=1` for focused Inspector envelope checks: visible end-dot editing, vertical line dragging, preserved offscreen points, and atomic undo/redo.

Synthetic mouse events verify edge drags but do not move the system pointer; resize-cursor appearance on actual hover requires manual acceptance.

Automated checks cover source-aware split timing, invalid state, JSON round trips, portable save/reopen, failed-save preservation, path traversal rejection, real video/audio export, visible titles, monochrome pixels, portrait orientation, preview/export agreement, and short-clip fades. The native smoke checks import, editing history, duplicate/reorder/delete, save/reopen, actual advancing playback, a nonblank player frame, and window snapshots at standard and minimum sizes.

Transition checks cover migration, overlap timing/limits, invalid boundaries, consecutive portrait transitions, exact endpoints/directions, all 19 styles' preview/export agreement, and PCM crossfade levels. Overlay checks cover presets, transparency, activity intervals, layer ordering, rotation/blend rendering, transition continuity, exported pixels, and exported source-audio automation. The native smoke additionally exercises overlay insertion, layout, ordering, split/undo, save/reopen, real point-insertion/move gestures, playback, and desktop/compact layouts. The [first-release implementation record](docs/transitions-first-release.md) is historical.

Audio-from-video checks use an original generated movie with a tone to verify packaged save/reopen, decoded preview/export audio, placement, independent mute/volume and unchanged video duration. Native controller checks cover selection, atomic undo/redo, ordinary audio, silent-video rejection and stale-project/lock guards (`VIDEO AS AUDIO PASS`). Library-to-audio drag gestures and the **Add as Audio** menu click still require manual acceptance, including zoom/scroll and populated lanes.

Picture/framing checks cover five-second defaults, duration stretching, source-time pan/zoom/rotation, repeated and initially unkeyed splits, bidirectional links/unlink, independent duplication, old-schema appearance, and oriented image preview/export pixels. The native suite exercises actual camera drag and corner resize with one-step undo, linked-peer deletion/undo, portable reopen, animated video/picture overlays and decoded exports. The latest enhancement run passed **59 XCTest cases** and the full native suite, including slider-dot dragging, custom motion-curve insertion/dragging, atomic undo and explicit adjacent video/picture links. See [evidence and limitations](docs/framing/plan.md#follow-up-explicit-links-easing-and-slider-dots).

Native cached-view screenshots omit the AVPlayer video layer. The smoke saves separate `preview.png` and `overlay-preview.png` files from the actual player's video output. It mixes direct controller calls with selected real mouse gestures, not exhaustive mouse/keyboard testing of every control or file dialog. See [validation limitations](docs/reverse-engineering.md#validation) before relying on broader parity claims.

Lyric checks cover local LRC/grouping, source-time split mapping, schema migration, music-only duration, timed pixels, music-only MP4 video/audio, preview/export agreement, and lyrics on portrait video. Native checks cover edits/undo, portable save/reopen, music-only playback, the Lyrics panel, unsupported-language rejection, and `lyrics-preview.png`. The normal smoke intentionally does not request Speech permission. Permission-enabled automatic recognition and singing accuracy have not been verified by that test; acceptance requires generating lyrics from representative local recordings in the packaged app, preferably with networking disabled.

Export checks encode every preset, all four video codec/container options, animated GIF frames and timing, AAC audio, 24/30/60-fps examples, actual output dimensions through 4K, relative compact/HD file sizes, and fit/crop pixels. The native smoke opens export settings and the save panel, exports music with visible lyrics, cancels an active 4K export, checks destination preservation and temporary-file cleanup, and confirms the project is unchanged. Captures include `export-settings.png`, `export-compact.png`, and `export-preview.png`. Long-form footage, broad hardware encoder coverage, and uploads to social platforms still need manual acceptance.