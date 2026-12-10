# Changelog - Lectern

## 2026-12-10 - Build 0.34: ready for a public repository

- **Name caption starts neutral:** a plain build has an empty name and role and a built-in **Slate** theme (a dark panel with a blue bar) beside **Standard**. A name, role and theme of your own can come from two files Git ignores (`Lectern/Personal/LowerThirdPersonal.local.swift` and `Personal.local.xcconfig`), with templates in `PersonalExample/`. Without them nothing else changes.
- **Large files fetched, not stored:** the Paraformer speech model and the sherpa-onnx and ONNX Runtime libraries are no longer in Git LFS. `scripts/fetch-vendor.sh` downloads pinned versions (sherpa-onnx v1.13.2, Microsoft's ONNX Runtime 1.24.4 for arm64, a fixed Hugging Face revision), checks the SHA-256 of each download and each file it installs, and puts them in `Vendor/`, which Git ignores. `scripts/check.sh` checks them with `--check`. ONNX Runtime comes from Microsoft's release (macOS 14.0 and later, 35 MB, in place of the patched 51 MB copy that was in Git LFS), so the app is smaller and still starts on macOS 14.1.
- **About box:** "Copyright 2026 Andy Bateman. Based on CueRecord by Nolan Lai (Apache 2.0)."
- **Licences:** the Paraformer model's two model cards both give Apache 2.0, as NOTICE said; NOTICE now quotes them and links the pinned revision. The full SIL Open Font License text for OpenDyslexic is in `Lectern/Fonts/`. The Locked Gaze notice no longer calls the build personal: Locked Gaze's code is MIT, no model weights are included, and eye contact needs Locked Gaze installed at `/Applications/Locked Gaze.app`.
- **Docs:** README is a short public introduction with the build steps. Private paths and addresses, and the handover note, are out of the tree.
- **Checks:** `scripts/check.sh` passes with no baseline raised.

## 2026-12-10 - Build 0.33: first feedback on import

- **Import Video button (#53):** a labelled **+ Import Video…** button beside **Takes**, in place of the arrow into a tray, which read as Export. The tooltip and the drop target are as they were.
- **Black bars and Reframe (#54):** an imported video with black bars built into its picture is framed on the real picture: **Remove black bars** in Review's new **Framing** section (bars are looked for at import, and once when an earlier import is opened; the video is not changed), so Original, 16:9, 1:1 and 9:16 are cut from the picture with the face-centred crop. **Reframe** drags and zooms the picture in the preview to choose the crop for a shape, saved with the take, used by every export and re-export, with **Reset**; the crop cannot show a black edge. The cut row of a take made without the screen says **Camera**, not Screen, and Expected Video Size says when a take is not enlarged.
- **Takes stay with their page (#55):** renaming a page or a project no longer hides its takes. Pages keep a claim on their take folders, folders already left behind by an earlier rename are reattached (the only page of the project, or the page whose words match the script saved with the take), and any left over are listed under **Unmatched takes** with a way to give them to a page.
- **Checks:** `scripts/check.sh` passes with no baseline raised.

## 2026-12-09 - Build 0.32: import a video

- **Import Video (#50):** a video from outside (a phone, Zoom or a camera, as `.mov`, `.mp4` or `.m4v`) can be brought in as a take of the selected page, from the button beside **Takes** or by dropping files on it. Upright H.264 or HEVC with AAC sound is copied without a new encode; a phone's portrait video, HDR and other formats have the picture converted to an upright Rec. 709 H.264 movie. The original is never changed, the import has a progress bar with Cancel, and a file that cannot be used is refused with the reason. Takes of a page show even when there are none yet.
- **Checks:** `scripts/check.sh` passes with no baseline raised, on build 0.31 with the import on top. The core test script now builds its test program at a path of its own for each checkout, so two checkouts running it at once no longer overwrite each other's.

## 2026-12-09 - Build 0.31: caption position and size, and Remove retakes

- **Caption position and size (#48):** **Caption position** (Lower, Middle, Upper) and **Caption size** (Small, Medium, Large) under Caption style, chosen for each export and remembered with it. The name caption (#30) keeps clear of the captions in 16:9, 9:16 and square, through `ExportOverlayLayout`. Lower and Medium are what 0.30 drew: burning captions into a test movie gave identical frames and an identical `.srt` in 0.30 and 0.31 for every look in three shapes. The size changes where lines break, so the `.srt` follows it.
- **Remove retakes (#46):** a switch in Tidy Up, on for a new take, finds lines of the script read more than once from the word times and the script, and offers the earlier readings as rows that start on when sure, with playback across each join. The last complete reading not marked as fluffed is kept. Needs the English speech model and the saved script. A take with a saved edit is not searched when it opens. Matching has been tested on made-up word times only.
- **Checks:** `scripts/check.sh` passes with no baseline raised. Build 0.30 was confirmed tested on 2026-12-09.

## 2026-12-09 - Build 0.30: CueRecord support removed

- **Import gone (#49):** Lectern no longer copies CueRecord's settings on first launch or copies a project's `.cuerecord` folder to `.lectern`. All projects had been opened in Lectern already.
- **Old files and links:** `.cuerecord`, `.takeone` and `.cueshot` files and `cuerecord://`, `takeone://` and `cueshot://` links no longer open. `.lectern` files and `lectern://` links work as before. The `takeOneVaultPath` and `cueShotVaultPath` settings are no longer read.
- **Test script:** the cleanup of CueRecord-named settings files is removed; the Lectern-named ones were already cleared.
- **Kept:** `NOTICE`, the licence table and the "forked from CueRecord" credit, as Apache 2.0 requires.
- **Checks:** `scripts/check.sh` passes with no baseline raised. Build 0.29 was confirmed tested on 2026-12-09.

## 2026-12-09 - Build 0.29: picture and delivery

- **Name caption (#30):** a navy panel with a coral bar, off until switched on for each export, with name, role, time on screen and style in Settings > Export. A name caption can start with the owner's own name, role and style from a local file (build 0.34).
- **9:16 and square exports (#31):** Shape in the export options crops a camera-only take around the speaker (1080 x 1920 or 1080 x 1080), with a smoothed face track and a fixed crop when the speaker stays put. Captions and the name caption have their own place in each shape.
- **Thumbnail (#32):** a JPEG beside the export with the eyes open and no captions, chosen automatically or from the playhead, and part of the Teams-ready preset.
- **Caption styles (#47):** Standard, Highlight, Word chip and Outline, with the word being said picked out from the word times. The lines and the `.srt`, `.vtt` and transcript do not change with the style.
- **Checks and docs:** `scripts/check.sh` passes with no baseline raised. Builds 0.25 to 0.28 were confirmed tested on 2026-12-09.

## 2026-12-09 - Lectern forked from CueRecord, builds 0.11 to 0.28

- **Hard fork:** CueRecord became Lectern, with its own bundle identifier (`com.andybateman.lectern`), icon, version scheme (`0.<build>`, with the build date in About) and a new author. The remote director, browser control, AI composer, PowerPoint import, Chinese interface and update checker were removed. Settings and project folders are copied over from CueRecord on first launch.
- **Recording:** camera-only takes with full audio (0.11), a bottom recording bar in the main window with the camera, microphone and source chosen there (0.25), permissions asked when a device is first chosen, a camera preview, remembered settings, and a fluffed-line marker on Control-Option-Z that rewinds the prompter (0.26).
- **Captions and speech:** the Parakeet English speech model, downloaded in Settings with SHA-256 checks, British spelling, captions as spoken, ums left out, a plain transcript and WebVTT (0.17 to 0.20), and blank placeholders keep what was said (0.26).
- **Editor:** undo, ripple delete, playback across cuts, fades at joins, waveform with pause bands, snapping, tooltips and stable cut numbers (0.22, 0.23); reorder cuts, edit by deleting words in the transcript, and Review inside the main window (0.28).
- **Export:** re-export with a saved edit, a real progress bar, true colour, a named MP4 copy, a Teams-ready preset, real Custom bit rates (0.25), and Even volume, Reduce noise and Tidy Up for pauses and ums (0.27).
- **Quality:** `scripts/check.sh` (SwiftLint, SwiftFormat, warnings against a baseline, analyser, tests) must pass on every build; about 890 lines of unused code removed (0.24). The core test script now deletes the settings files it writes (0.28).
- **Docs:** README cut to the minimum; features, build, checks, tests and credits moved word for word to `HOWITWORKS.md`; the roadmap moved to a separate handover note with the open items.
