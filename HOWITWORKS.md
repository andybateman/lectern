# How Lectern works

Moved from the README on 2026-12-09. Features, setup, build, checks and credits.

Lectern is a hard fork of [CueRecord](https://github.com/nolangz/CueRecord) and is developed on its own. It leaves out CueRecord's remote director, browser remote control, AI line breaks, PowerPoint import, Chinese interface and update checker. Since 0.30 it does not read CueRecord's settings, project folders, `.cuerecord` files or `cuerecord://` links either. It has its own bundle identifier (`com.andybateman.lectern`), so macOS asks for Camera, Microphone and Screen Recording access the first time.

## What it does today

- **Teleprompter** that follows your voice, with script pages kept as Markdown files in a workspace folder you choose.
- **Placeholders:** a gap written in capitals, such as `[NAME]` or `[WHAT THEY DID]`, stands out in the editor and the prompter in its own colour (Settings > Appearance), while other bracketed notes such as `[smile]` stay dim. If a page ends in one, voice tracking waits there so the page stays up while you fill it in. A placeholder left blank never shows in captions: they keep what you said in its place.
- **Fill in:** a strip under the script has a box for each placeholder of the page. Typed words take its place in the prompter, in the same colour, and are read and tracked like the rest. They are saved with the take, so its captions and transcript have them, also on a later re-export. The page itself keeps its brackets. The words are remembered by label until cleared, so the same `[NAME]` is filled on every page that has it.
- **Recording bar:** along the bottom of the main window, under the Fill in strip: Record, then the screen source (No screen recording, a screen, a window or a drawn area), the camera with its preview, the microphone, system audio and dictation. Record starts straight away, asking for the window or area only if none has been chosen. For a screen take the camera menu also sets the bubble's shape, position and size, and the bubble can be dragged while recording.
- **Camera preview:** the eye button in the bar shows a live, mirrored picture in the main window, to check framing and light before recording.
- **Screen takes:** full screen, a window or a selected area, with an optional camera overlay, microphone and system audio.
- **No screen recording:** records the camera and microphone only, with no screen capture and no Screen Recording permission.
- **Remembered settings:** the source, camera, microphone, system audio, camera overlay and area ratio are kept between sessions, as are the display and the voice tracking choices. A chosen camera or microphone that is unplugged is picked again when it returns.
- **Review and export:** after Stop, or from **Review** in a take's row in the sidebar, the editor takes the place of the script in the main window, which grows to fit and goes back to its size when you press **Script**. It has cuts, layouts and resolutions up to 4K, and the export choices last used are remembered. Export and Delete Recording leave it too.
- **Editing cuts:** split with S or Command-B, mark a range on the ruler (or with I and O) and press Delete to take it out, or press Delete with no range to remove the selected cut. The timeline closes up, and a notch marks each join: right-click it to restore the footage or play across it. Play runs the whole edit, skipping what was removed without stopping, and both the preview and the export fade the sound for 25 ms either side of a join so that it does not click. Cuts keep their numbers: removing cut 2 leaves 1 and 3. Every control says its key in a tooltip. Command-Z and Command-Shift-Z undo and redo, the left and right arrows step a frame (a second with Shift) and the up and down arrows jump between cut edges. The edit is saved with the take as you go, so closing the editor keeps it, though not its undo history.
- **Moving cuts:** drag a cut along the cut track to play it earlier or later, or select it and press `[` or `]` (also in its right-click menu). Playback, the export and its captions follow the new order, and each place where the footage jumps in the recording is marked in pink. A cut cannot be merged with one it is no longer beside, and a range is marked only across footage that is in the order of the recording. The order is saved with the edit and undone with Command-Z.
- **Transcript:** with the English speech model installed, **Transcript** in Review lists the words of the take. Select some, press Delete (or **Delete**) to leave them out, and **Restore** to put struck words back. Click a word to go to it. Each deleted word takes 30 ms either side, never into its neighbours, and moves into a pause if one is within 80 ms, so no half of a consonant is heard. Struck words are those the edit leaves out, whatever left them out: they stay in step with the timeline, the Tidy Up and Fluffed Lines rows, and the captions. Restoring part of a longer cut gives back only those words and leaves the rest of the cut out, and the silence beside a restored word stays out unless the words around it are restored too.
- **Fluffed lines:** press Control-Option-Z while recording, or the arrow button beside Stop, and the prompter goes back to the start of the sentence so you can say it again. The editor finds both attempts and lists a cut for the first under **Fluffed Lines**, with a switch and a play button. A cut that sits in pauses at both ends and follows the script starts on; any other starts off for you to check. Finding them needs the English speech model. The keys are only taken while a take runs.
- **Sound and pauses:** the take's waveform runs under the cuts, with pauses of 0.4 s or more shaded. Click a pause and press Delete to shorten it to 0.6 s, or Option-Delete to remove all of it.
- **Snapping:** trim handles, the ruler and the playhead snap to cut edges, the playhead, pause edges and, where the English speech model is installed, words, on whole frames. Hold Command to turn snapping off. Click a trim handle to move it a frame at a time with the arrow keys.
- **Trim pauses:** **Tidy Up** in the editor shortens pauses longer than 1 s to 0.6 s (both adjustable) and trims the lead-in and the end. Each trim is listed, can be played and given back, and is saved with the edit. Off until switched on, then also applied to the next new take.
- **Remove retakes:** with the English speech model installed and the script the take was read from, **Remove retakes** in Tidy Up (on for a new take until switched off, then remembered) finds the lines of the script that were read more than once and offers the earlier readings as rows of Tidy Up's list, so that the last good reading remains. Readings are matched to the script's sentences from the word times, so no marker press is needed; a fluff mark still counts, as a sign that a reading was bad, and a retake that is half or more inside a fluffed-line row is left out (a longer stretch can still overlap one, so check both). The last complete reading not marked as fluffed is kept. A reading that is the same as a neighbouring line but for a word is given to the line it follows best (most words matched, then fewest mended, then the order of the script). Whatever was said between readings goes with the earlier one, and two lines read again after each other go as one cut. A row starts on when both ends sit in a pause, the kept reading is well matched, little unrelated was said between and the cut ends where the line is said again; any other starts off, marked "Check this one". Each row can be played across the join, ticked off and given back, and is saved with the edit. A take with a saved edit is not searched when it opens, and its switch reads off unless the edit already holds retakes: switch it on to search it. Off takes every retake out. Readings must start at the opening of a sentence, so a restart from the middle of one is left to the fluff marker.
- **Ums:** with the English speech model installed, **Tidy Up** lists the ums and uhs that have a pause either side. None is taken out until ticked, or until **Remove All Ums**. An um inside a phrase is not listed: mark it and press Delete.
- **Even volume and Reduce noise:** both on by default. Speech is brought to -19 LUFS (mono) or -16 LUFS (stereo), and background noise is softened with Apple's voice isolation. Noise is not reduced on a take with computer sound.
- **Teams-ready preset:** at most 1080p and 30 fps, H.264 at about 8 Mbit/s, sound at -16 LUFS in stereo AAC, with the named MP4 copy and a thumbnail (a frame you chose is kept). It applies to **Export** and Re-export, not Transparent Camera. **Custom** keeps the Resolution and Bitrate choices. Low, Medium and High are about 4, 8 and 16 Mbit/s at 1080p and 30 fps, more at larger sizes by pixel count and half as much again at 60 fps, which every screen take counts as (as at 2026-12-09), so the file size follows the length of the take. Transparent Camera is never under 6 Mbit/s.
- **Takes and Re-export:** the takes of a page are listed under it. An earlier take can be exported again with its saved edit, the cuts of its last export or the whole take. **Review** in the takes list opens the newer of the saved edit and the last export, and **Edit cuts…** in Re-export opens whichever is chosen there. Every export gets its own name (`_edited`, `_edited_2` and so on), so earlier ones are kept.
- **Import Video:** the **+ Import Video…** button beside **Takes** under the selected page, or video files dropped on that section, bring `.mov`, `.mp4` and `.m4v` files in as takes of the page, one after another. The original is only read. A take is a camera take in a new folder of the page, like a recorded one, so Review, Tidy Up, captions, eye contact, the name caption, shapes, the thumbnail and Re-export all work on it, and its row says which file it came from. The picture and sound are copied as they are (same bytes, no new encode) when they are H.264 or HEVC with AAC, PCM or Apple Lossless sound of one or two channels and the file does not ask for the picture to be turned. Otherwise the picture is converted to an upright Rec. 709 H.264 movie, and the sound to 48 kHz stereo AAC if it is not AAC or has more than two channels. That covers a phone's portrait video, which only carries a note to turn it, and HDR (HLG or PQ), MPEG-4 and other formats AVFoundation can read. Only the first picture and first sound track come across, so subtitles, timecode and extra sound tracks are left behind, and pillarbox or letterbox bars stay as they are. The page's script is saved with the take, so captions follow its wording where it matches the speech; import to a page with no script for captions from speech alone. A bar with **Cancel** shows how far it has got. A file that cannot be read, is copy protected, has no picture or would not fit on the disk is refused with the reason, and a cancelled or failed import leaves no folder or file behind. A file with sound AVFoundation cannot read (MP3 in an MP4, for one) comes in without it.
- **Framing (imported and camera takes):** a **Framing** section in Review's inspector, for a take made without the screen. **Remove black bars** appears where an imported video has bars built into its picture (a 4:3 picture in a 16:9 frame, say). They are looked for once, at import and, for a take imported before that, when it is first opened in Review: 14 frames across the take are read, and an edge only counts if it is flat, near black and the same in every frame, so a dark room is never cropped. The video is not changed. The result is kept beside the take as `<take>_framing.json`, and Original, 16:9, 1:1 and 9:16 are then cut from the real picture, with the same face-centred crop as before. **Reframe** lets you drag and zoom (up to 4 times) the picture in the preview to choose the crop for the shape shown in Shape. It is saved for that shape with the take, the preview and every export and re-export use it, and **Reset** goes back to the face-centred crop. The crop is kept inside the picture whatever is dragged, so no black edge shows. The face-centred preview finds the speaker once in the background and shows the centre until it has. Eye contact works on the whole frame before the crop, and the name caption and captions sit on the finished picture. Expected Video Size is worked from the real picture and says when a take is not enlarged (4K of a 1080p take is 1080p).
- **Takes and renames:** a page finds its takes in the folders of its project named `<project> - <page>`, and keeps a claim on each, by the page's ID, in `.lectern/take-folders.json`, so a rename of the page or the project leaves the takes with it. The claims are made as a project is opened and just before a rename. A folder from before that, whose page name no longer matches, goes to the only page of the project or to the page whose words equal the script saved with the take. Any other is listed under **Unmatched takes** below the page's takes, and **Give to This Page** in its menu attaches it.
- **Captions:** timed on the Mac and burned into the video with a matching `.srt`. English takes use the Parakeet speech model when it is on the Mac: captions keep what was said where it differs from the teleprompter script, use British spelling for words that were not taken from the script, and leave out ums and uhs. Other takes use the built-in model, with the wording led by the script. Speech is decoded as English only unless the script contains Chinese, Japanese or Korean text.
- **Caption styles:** **Caption style** under Captions in the export options picks how the burnt-in captions look: **Standard** (white on a dark box, as before), **Highlight** (the word being said in coral), **Word chip** (a darker box and the word being said on a coral chip) or **Outline** (no box, outlined text, the word being said in yellow). Word times come from the speech model. Every style has the same font, size and place, so the lines break in the same places, the `.srt`, `.vtt` and transcript are the same, and the caption stays inside the zone the layout keeps for it in each shape. The style is remembered with the export.
- **Caption position and size:** **Caption position** (Lower, Middle or Upper) and **Caption size** (Small, Medium or Large, 0.8, 1 and 1.25 times the usual text) sit under Caption style. Lower and Medium are what captions were before, so leaving them alone changes nothing. Lower captions hang from the bottom of their zone, upper ones from its top and middle ones are centred in it. The zone grows with the size, and in a tall frame the upper zone leaves 12% of the height clear at the top, where a phone draws its own controls. The size changes where lines break, so the `.srt`, `.vtt` and transcript follow it; the position changes nothing in them. Both are remembered with the export and repeated by Re-export.
- **Transcript and WebVTT:** a captioned export also gets a plain transcript (`.txt`) with the script's paragraphs and no timestamps. **Also save WebVTT** adds a `.vtt`, which Microsoft Stream accepts.
- **Named MP4 copy:** each export from the editor or Re-export also saves a copy called by the recording date and page title, such as `2026-12-09 Team update.mp4`, with its caption, transcript and thumbnail files and without re-encoding. It goes to the folder chosen in **Settings > Export**, or stays in the take's folder when none is chosen. Nothing is replaced: a second copy is `… 2`. Deleting a take removes the copies in its folder, not those saved elsewhere. The switch is **Named MP4 copy**, on by default.
- **Eye contact** on export: turns the speaker's gaze towards the camera. Needs an Apple M2 or newer chip and an installed copy of Locked Gaze.
- **Name caption:** your name and role on a panel with a bar down its left edge, for the first few seconds of an export. Off until switched on with **Name caption** in the export options (never remembered, so it is off for the next export), and greyed out until a name is set in **Settings > Export**, where the role, how long it shows (3 to 10 s), the style and a preview are. It starts 0.5 s in, fades in and out over 0.35 s, and is skipped on an export under 2 s. In captioned exports it keeps clear of the zone kept for captions: above it for lower captions, and in its usual low place when the captions are in the middle or at the top (or above or below them if a large size would reach it). The built-in styles are **Slate** (dark slate with a blue bar) and **Standard** (a plain dark box), in the system font. A name caption starts empty: type your name and role in Settings > Export. To start with your own name, role and style, including fonts you have installed, see `PersonalExample/README.md`; where a style's font is not installed, the font line in Settings says so and the next font is used.
- **Shape:** **Shape** in the export options is Original, 16:9, 1:1 (1080 x 1080) or 9:16 (1080 x 1920). For a camera-only take the picture is cropped around the speaker: the face is found about 8 times a second, a fixed crop is used when the speaker stays in the middle of it and a smoothed, speed-limited one follows them otherwise. With no face found the crop is the centre and the export says so. A screen take is fitted whole inside the frame, with the camera cropped to fill it. The file ends `_edited_vertical`, `_edited_square` or `_edited_wide` and the named copy ends ` 9x16`, ` 1x1` or ` 16x9`. Captions and the name caption move up in a tall frame, clear of the controls a phone draws at the bottom.
- **Thumbnail:** the **Thumbnail** switch in the export options saves a JPEG beside the export (and beside its named copy), at the video's size and under 2 MB. The frame comes from the exported file before captions are drawn, so it has the crop and eye contact and no captions. Automatic looks at a frame every half second (60 at most), skips any without a face or with the eyes shut (less than 75% as open as the typical frame), prefers the clearest face, breaks ties towards a quarter of the way in, and keeps clear of the moments the name caption shows unless that leaves nothing. **Use current frame** in the editor takes the frame under the playhead and uses it as it is, name caption included; if that frame was cut out, one is picked for you and the export says so. A chosen frame is not remembered, only that a thumbnail was wanted.
- **Export progress:** a bar with the percentage done and, once it can be judged, the time left.
- **True colour exports:** an export keeps the brightness of its recording, where it used to come out lighter.

## Requirements

- Apple silicon Mac running macOS 14.1 or later.
- Xcode, CMake and `curl` (which macOS has).
- [Locked Gaze](https://github.com/albond/locked-gaze) installed at `/Applications/Locked Gaze.app`, for eye contact only. Lectern includes its MIT-licensed code but no model weights: the models are read from the installed app, in place, and never copied. Without Locked Gaze everything else works and eye contact is unavailable.

## English speech model

Captions of English takes use NVIDIA Parakeet TDT 0.6B v2 (int8, 661 MB). It is not part of the app: get it in **Settings > Captions**.

- **Download** fetches the four files from a fixed revision on Hugging Face. An interrupted download carries on from where it stopped, except that quitting the app loses the file that was part way through.
- **Choose folder…** copies the files from a folder already on the Mac, such as an unpacked `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` from the sherpa-onnx [`asr-models` release](https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models).

Every file is checked against its SHA-256 when it arrives and again before each load. A damaged or different file is never loaded: the export uses the built-in model and says so. The files live in:

```text
~/Library/Application Support/Lectern/SpeechModels/parakeet-tdt-0.6b-v2-int8/
```

That folder may also be a link to a copy kept elsewhere. **Remove** then deletes the link and leaves the copy alone. The model is never committed here.

## Build

Fetch the built-in speech model (238 MB) and the sherpa-onnx and ONNX Runtime libraries (about 130 MB) once per checkout. They go into `Vendor/`, which Git ignores:

```bash
scripts/fetch-vendor.sh
```

The script takes pinned versions (the Paraformer files at a fixed Hugging Face revision, sherpa-onnx v1.13.2 and Microsoft's ONNX Runtime 1.24.4 from their GitHub releases; the ONNX Runtime in sherpa-onnx's own archive needs macOS 15.5, Microsoft's needs 14.0), checks the SHA-256 of every download and of every file it puts in place, and stops on a mismatch. A second run only checks what is there (`--check` does only that, `--force` fetches again). The pins are at the top of the script.

Build OpenCV once per checkout. It goes into `Vendor/OpenCV`, which Git ignores:

```bash
scripts/build-opencv.sh
```

Build a local debug app, signed ad hoc. `ARCHS=arm64` is required because OpenCV is built for Apple silicon only:

```bash
xcodebuild \
  -project Lectern.xcodeproj \
  -scheme Lectern \
  -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  ARCHS=arm64 \
  build
```

macOS asks for Screen Recording, Microphone and Camera access as each is first needed.

The version is `0.<build>` while Lectern is pre-release, so build 14 is version 0.14. The build number is set in `Version.xcconfig` and nowhere else: change that line to bump both. Each build also stamps its date and time (Pacific/Auckland) into `Info.plist`, shown in About Lectern and in Get Info.

## Check

Every build has to pass this. Run it before committing:

```bash
scripts/check.sh
```

It runs SwiftLint (`.swiftlint.yml`), SwiftFormat in lint mode (`.swiftformat`), a clean Debug build with its compiler warnings counted, Xcode's static analyser and both sets of tests below, and takes a few minutes. It needs `brew install swiftlint swiftformat`, the files from `scripts/fetch-vendor.sh` and OpenCV, as under Build.

What the code already had is recorded in `scripts/baselines/`, as a count for each file and finding, so only new ones fail. Fixing one and adding another of the same kind in the same file goes unnoticed. The analyser has no baseline: any warning from it fails. It covers the C family only, which here is the eye contact code.

After clearing findings, or accepting one on purpose (moving code to another file counts as new), record them again and review the diff:

```bash
scripts/check.sh --update-baselines
```

A new Xcode, SwiftLint or SwiftFormat can change what is found. The baselines were recorded with Xcode 27.2, SwiftLint 0.65.1 and SwiftFormat 0.64.8 (as at 2026-12-09).

Code taken from elsewhere (`SherpaOnnx.swift`, the eye contact code and its tests) is left out of lint and format. To look for unused code, now and then, install [Periphery](https://github.com/peripheryapp/periphery) with `brew install periphery` and run:

```bash
periphery scan --project Lectern.xcodeproj --schemes Lectern \
  --retain-codable-properties --retain-objc-accessible -- ARCHS=arm64
```

It does not see the command line tests, so check `Tests/` before deleting anything it names. `--retain-objc-accessible` keeps it from naming the macOS service behind **Read in Lectern**.

## Test

Core checks (recording, captions, export colour and history, storage and teleprompter logic):

```bash
scripts/run-recording-core-tests.sh
```

The production files they compile are listed in `scripts/recording-core-sources.txt`. Every Swift file in `Tests/RecordingCoreTests/` is included. The tests write settings files into `~/Library/Preferences` (names starting `LecternRecordingPixelFormatPolicyTests` and `LecternCaptionEngine-`), and the script deletes the ones its run made when it ends.

Eye contact checks need OpenCV built, but not Locked Gaze. Pass a built app to confirm no model weights are inside it:

```bash
scripts/run-gaze-tests.sh
scripts/run-gaze-tests.sh path/to/Lectern.app
```

To compare the brightness of a recording with an export made with no cuts (needs ffmpeg 5.1 or later):

```bash
scripts/measure-export-luma.sh recording.mov export.mov
```

The app icon is drawn in `Lectern/icon.svg`. After changing it, render the icon set and logo (needs `rsvg-convert`):

```bash
scripts/render-icon.sh
```

## Project layout

```text
Lectern/                  App source
Lectern/Recording/        Recording, editing, export, captions and eye contact
Lectern/Teleprompter/     Script tokenising and voice tracking
Tests/                    Command line checks
scripts/                  Build, fetch and test scripts
Vendor/                   Native libraries and the speech model (fetched, not committed)
PersonalExample/          Templates for your own name caption
```

## Credits and licences

Lectern is released under the [Apache License 2.0](LICENSE). [NOTICE](NOTICE) lists the work it builds on, and the full licence texts that go with it.

| Part | From | Licence |
|---|---|---|
| The app it is forked from | [CueRecord](https://github.com/nolangz/CueRecord) by nolangz | Apache 2.0 |
| Teleprompter | [f/textream](https://github.com/f/textream), Copyright (c) 2026 Fatih Kadir Akin | MIT |
| Eye contact code | [albond/locked-gaze](https://github.com/albond/locked-gaze), Copyright (c) 2026 albond | MIT |
| Image processing | [OpenCV](https://opencv.org) | Apache 2.0 |
| Speech recognition | [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | Apache 2.0 |
| Built-in speech model | Streaming Paraformer by Alibaba's Tongyi Lab ([source model](https://www.modelscope.cn/models/iic/speech_paraformer_asr_nat-zh-cn-16k-common-vocab8404-online)), [exported by the sherpa-onnx project](https://huggingface.co/csukuangfj/sherpa-onnx-streaming-paraformer-bilingual-zh-en) | Apache 2.0 |
| English speech model (not included) | [NVIDIA Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2), exported by the sherpa-onnx project | CC BY 4.0 |
| Model runtime | [ONNX Runtime](https://onnxruntime.ai) | MIT |
| Dyslexia-friendly font | OpenDyslexic by Abelardo Gonzalez | SIL OFL 1.1 |

Eye contact models are not included, and the Locked Gaze MIT licence does not cover them. Notices for the eye contact code and OpenCV are in `Lectern/Recording/Gaze/Notices/`. The OpenDyslexic font's licence text is in [`Lectern/Fonts/OpenDyslexic-OFL.txt`](Lectern/Fonts/OpenDyslexic-OFL.txt).
