<p align="center">
  <img src="assets/icon.png" alt="The Lectern app icon" width="128">
</p>

<h1 align="center">Lectern</h1>

<p align="center">
  <strong>A teleprompter for the Mac that follows your voice, records your take and turns it into a finished, captioned video.</strong>
</p>

<p align="center">
  <img src="assets/hero.png" alt="The Lectern window with a script on the page and the prompter floating over it" width="860">
</p>

Write your script, read it from a prompter that keeps up with you, and record the take to camera, with your screen if you want it. Then tidy it up in the same app: cut the pauses, the ums and the retakes, add captions, and export it in the shape the place you are posting it needs.

Everything happens on your Mac. There is no account, nothing to upload, and nothing to subscribe to.

**[Download Lectern for Mac](https://github.com/andybateman/lectern/releases/latest)** (Apple silicon, macOS 14.1 or later)

Lectern can also tell you how the take went. A coaching card reads your pace, pauses, ums, lines of the script, pitch, how your sentences end, loudness and eye contact, and gives you one thing to try. **Practice** gives you the same card for a run through the page without keeping a take.

> **New and still being tested.** Everything added in builds 0.35 to 0.44 (logo, pictures, cutaways, clips in sequence, the coaching card, Practice, the eye contact share, the After recording choices, Export straight away and the smoother prompter) is new, and none of it has yet been confirmed on a real recording. Expect rough edges, and treat the coaching numbers as first guesses.

## Who it is for

Anyone who has to say something to a camera and wants it to look prepared. Some of the ways people use it:

### A weekly team update or all-hands message
Write the message once and read it from the prompter while you look at your camera. Leave gaps for the parts that change each week, such as a name or a number, and fill them in just before you record. Choose the export before you press Record, and turn on **Export straight away** if you want a camera-only take to go from Stop to a 1080p clip that is ready for Microsoft Teams, with captions and your name on screen for the first few seconds, without opening the editor.

*Uses: voice-following prompter, Fill in, camera-only recording, After recording choices, Export straight away, name caption, Teams-ready preset, thumbnail, named MP4 copy.*

### Rehearsing before you record
Press **Practice**, next to Record, and read the page with the prompter and the camera as you would for a take. Nothing is added to the project. When you stop, Lectern listens to the run and shows a coaching card where the script was: how fast you went, where you paused (including the pauses round a name you filled in), your ums, the lines of the script you skipped, changed or read twice, how far your pitch moved, whether your sentences fell, stayed level or rose at the end, how your volume moved, and how much of the time you looked at the lens. Each row gives one thing to try. The card is set beside your last few runs of the same page, so you can see whether it is getting better, and **Watch it back** plays the run.

*Uses: Practice, coaching card, comparison with earlier runs, Fill in, voice-following prompter. Needs the English speech model.*

### A product or software walkthrough
Record a whole display, one window or a drawn area, with your face in a bubble in the corner and your microphone and the computer's sound on the track. The prompter keeps you on script and, by default, stays out of screen recordings and video calls.

*Uses: screen, window and area recording, camera bubble, system audio, prompter hidden from screen sharing, Tidy Up pauses, captions.*

### A video with your logo, pictures and an intro
Put your logo in a corner of the whole video, with the corner, size, margin and opacity you choose. Place a picture over the video for a few seconds with fades, and cut away to another take or a phone video while your voice carries on. Add an intro or an outro clip that plays in full, with its own sound, before or after your take.

*Uses: Logo presets, Pictures, Cutaways, Clips in sequence, Guides for the safe area and caption zone.*

### Short vertical clips for LinkedIn or Reels
Export 9:16 (1080 x 1920) from a take you recorded sitting down. Lectern finds your face and crops around it, and you choose where the captions sit and how they look. Captions are burnt in, so they show wherever the clip is played.

*Uses: 9:16 shape with face-centred crop, burnt-in captions with Word chip, Highlight or Outline styles, caption position and size, thumbnail.*

### A training or onboarding video
Split a long script into pages and record one page at a time. When you fluff a line, press a key and say it again: Lectern finds both attempts and offers to cut the first. Captions, a plain-text transcript and a subtitle file come with every export, which helps people who watch with the sound off.

*Uses: script pages, fluffed line marker, Remove retakes, Remove All Ums, transcript editing, captions with .srt and .vtt, OpenDyslexic prompter font.*

### Finishing a talk someone sent you as a phone video
Drop the video on Lectern with **Import Video**. Black bars built into the picture are found and removed, the sound is levelled and cleaned up, and you get captions from what was said. Cut it, pick a shape and export.

*Uses: Import Video, Remove black bars, Reframe, captions from speech, Even volume, Reduce noise, name caption.*

### Reading from notes and still looking at the camera
Pin the prompter under the notch, close to the camera lens, so your eyes stay near it. If you do glance down, eye contact on export turns your gaze back towards the camera, and the coaching card tells you how much of the time you were looking at the lens.

*Uses: prompter pinned to the notch, eye contact on export and on the coaching card (needs an M2 Mac or newer and Locked Gaze), Facing the lens fallback on other Macs.*

## What it can do

### Prompter
- **Voice following:** the prompter tracks each word you say, highlights it, and keeps your place. It uses a speech model that runs on your Mac. Two simpler modes are there if you prefer them: Classic scrolls at a steady speed with no microphone, and Voice-Activated scrolls while you speak.
- **Where it sits:** pinned below the notch, as a floating window you can place anywhere, or full screen on the display you choose. It can also be shown on a second display.
- **Hidden from screen sharing:** on by default, so the prompter does not appear in a screen recording or on a video call. You can turn this off in Settings.
- **Fill in:** write a gap in capitals, such as `[NAME]` or `[WHAT THEY DID]`, and a box for it appears under the script. What you type shows in the prompter and in the captions.
- **Fonts and sizes:** Sans, Serif, Mono or OpenDyslexic, in four sizes.
- **Scripts as pages:** each script is a Markdown file in a folder you choose, grouped into projects. You can dictate into a script with the microphone button.
- **Smoother scrolling:** the text is moved on the display's own refresh and eases from where it is to each new place. Voice following still moves a line at a time, which is how it keeps your place, but each step now eases over a fifth of a second. Classic and Voice-Activated move evenly along each line rather than holding still and then jumping a whole line.
- **First-run setup:** a short setup window asks for the Microphone, Camera and Screen permissions one at a time and asks you to pick the folder your scripts live in.

### Recording
- **Camera only:** records your camera and microphone with no screen capture, so no Screen Recording permission is needed.
- **Screen:** a whole display, one window, or an area you draw (16:9, 4:3, 3:4, 9:16, 1:1 or your own).
- **Camera bubble:** a circle, a rounded rectangle or a rounded square, in any corner and at the size you like. You can drag it while you record.
- **Sound:** pick the microphone, and add the computer's sound when you record the screen.
- **Camera preview:** a mirrored live picture in the main window, to check your framing and light.
- **Fluffed line marker:** press Control-Option-Z while recording, or use the button beside Stop, and the prompter goes back to the start of the sentence so you can say it again.
- **After recording:** a menu in the recording bar sets the export choices before you record: Captions, Eye contact and the preset (Custom or Teams-ready). It shares its choices with the editor, so each starts from what the other left.
- **Export straight away:** off to start with. When it is on, a camera-only take goes from Stop to the export with those choices and the whole take as recorded, and the editor is not opened. The editor's automatic trimming of pauses does not run, so the video is the take as recorded. A screen take opens Review as usual.
- **Practice:** a button as big as Record, beside it. It records the camera only, whatever the screen source is, so it needs no Screen Recording permission, and it keeps no take in your project.
- Lectern remembers your source, camera and microphone between sessions.

### Review and editing
- **Timeline:** split, mark a range and delete it, drag cuts into a new order, and undo. The timeline closes up as you cut, and the sound fades either side of a join so it does not click. The waveform shows pauses.
- **Transcript:** words appear as text. Select some and delete them to take them out of the video.
- **Tidy Up:** shorten long pauses (the length is yours to set), trim the lead-in and the end, take out ums and uhs, and **Remove retakes**, which finds the lines of your script you read more than once and keeps the last good one. Every change is listed, can be played, and can be given back.
- **Fluffed lines:** each line you marked is listed with a switch and a play button, with the first attempt ready to cut.
- **Framing:** **Remove black bars** crops out bars built into an imported video, and **Reframe** lets you drag and zoom the picture to choose the crop for each shape.
- **Takes:** every take of a page is kept, and you can re-export an earlier one with its saved edit.
- **Pictures:** add a PNG, JPEG, SVG or PDF page over the video from the Pictures row. Set where it sits, how big it is, its opacity and its fades, and drag or trim it on the timeline. **Guides** draw the safe area, the caption zone and the name caption's box, with a warning when a picture covers captions.
- **Cutaways:** show another take of the project, or a video you imported, in place of the picture for a stretch, while your own sound carries on. Fill the frame or fit inside it.
- **Clips in sequence:** play another take or an imported video in full before everything, after it, or in front of the footage at the playhead. A clip has its own picture and sound, and **Leave sound as recorded** keeps it out of the volume levelling and noise reduction, which suits an intro with music. A clip that cannot be played stops the export and names the clip.

### Coaching
- **Coaching card:** in Review, and after a practice run, a plain-words card on how the take went. It covers pace (the whole run, and any sentence that ran ahead of the rest), pauses (how many, how long, whether sentence ends had one, and the pauses before and after a name you filled in), ums and uhs, and, against your script, lines skipped, changed or read twice. A **Voice** group reads pitch, how your statements ended (fell, stayed level or rose), volume, the last word of a sentence against the rest, and whether your volume dropped from start to finish.
- **One thing to try:** each row says what was measured and gives one suggestion, with the three furthest past their lines first. There is no score, and the card says it cannot tell whether you sounded warm or sincere.
- **Prominent in Review:** Review opens on the Coaching section, with a **Things to try** strip across the top giving up to three short lines. After you press Stop on a recording, a short summary of pace, pauses, eye contact and the top two things to try appears in the strip's place. Both can be switched off in **Settings > Practice**.
- **Eye contact share:** with Locked Gaze, how much of the time your face was found that you looked at the lens. Where Locked Gaze cannot run, the card falls back to **Facing the lens**, which measures where your head points using Apple's Vision, says it is not the same thing as where your eyes are, and is a weaker measure.
- **Practice runs:** the card is set beside the last three runs of the same page. Lectern keeps the numbers of the last five runs of each page for 90 days and, to start with, the video of the last run, which **Watch it back** opens. Those choices are in **Settings > Practice**, with **Delete all practice data**.
- **Settings > Practice:** every line the card draws (a calm pace, how long a pause is, how flat a voice is, how many degrees from the lens still counts as looking) is a setting with a range and **Reset to defaults**. These are first guesses and have not been tuned on real recordings.
- Coaching needs the English speech model. With no model, or a take with no speech, the card says what is missing, and the strip and summary do not appear.

### Export
- **Shape:** original, 16:9, 1:1 or 9:16, with a crop that follows your face.
- **Size and quality:** 720p, 1080p or 4K, at three quality levels, or the **Teams-ready** preset (1080p, 30 frames a second, loudness set for Teams and Stream).
- **Captions:** timed on your Mac and burnt into the picture in four styles: Standard, Highlight, Word chip and Outline. Choose lower, middle or upper, and small, medium or large.
- **Caption files:** a `.srt`, an optional `.vtt` and a plain-text transcript.
- **Name caption:** your name and role on a panel for the first few seconds, in the built-in Slate or Standard style.
- **Logo:** a picture in a corner of the whole video, kept as a named preset in **Settings > Export** (PNG, JPEG, SVG or the first page of a PDF). It keeps clear of the captions and sits under the name caption. It is applied to the edited export, not to Transparent Camera.
- **Eye contact:** turns your gaze towards the camera.
- **Even volume:** brings the speech to a steady level.
- **Reduce noise:** softens hum and hiss with Apple's voice isolation.
- **Thumbnail:** a JPEG saved beside the video, picked for open eyes and a clear face, or the frame you choose.
- **Named copy:** each export also gets an MP4 called by the recording date and the page title, such as `2026-12-09 Team update.mp4`.
- **Transparent Camera:** for a screen take, renders the camera alone on a transparent background.

### Import
- **Import Video:** bring in a `.mov`, `.mp4` or `.m4v` from a phone, a video call or a camera, with the button beside **Takes** or by dropping files on it.
- **Your original is never changed.** Video in a common format (H.264 or HEVC with AAC sound) is copied as it is, and anything else, such as a phone's portrait or HDR video, is converted to a standard upright picture.
- An imported video is a take like any other, so Review, Tidy Up, captions, the name caption, shapes and eye contact all work on it.

## Screenshots

These were taken at build 0.34. The recording bar now also has the After recording menu and a larger Practice button, and Review now opens on the coaching strip and card, so some of these screens are out of date.

<p align="center">
  <img src="assets/recording-bar.png" alt="The Fill in strip and the recording bar, with the screen source, camera, microphone and system audio" width="760"><br>
  <em>The recording bar: choose the screen, camera and microphone, and fill in the gaps in your script.</em>
</p>

<p align="center">
  <img src="assets/prompter.png" alt="The prompter overlay showing the script as it scrolls" width="380"><br>
  <em>The prompter, floating over whatever you are doing.</em>
</p>

<p align="center">
  <img src="assets/import-video.png" alt="The Takes list with an imported video and the Import Video button" width="620"><br>
  <em>Import Video: a phone video becomes a take you can edit and export.</em>
</p>

## Requirements

- An Apple silicon Mac (M1 or newer) running macOS 14.1 or later.
- macOS asks for Camera, Microphone and Screen Recording access the first time each is needed. Camera-only takes do not need Screen Recording.
- **Captions in English** use a speech model (NVIDIA Parakeet, 661 MB) that you download once from **Settings > Captions**. Without it, captions still work, using the smaller model built into the app.
- **Transcript editing, ums, retakes, fluffed lines, the coaching card and Practice** also need the English model, because they work from the words you said.
- **Eye contact** on export and the eye contact row on the coaching card need a Mac with an M2 chip or newer, and [Locked Gaze](https://github.com/albond/locked-gaze) installed at `/Applications/Locked Gaze.app`. Lectern reads its models from there and never copies them. Everything else works without it, and without it the coaching card measures only where your head points.

## Privacy

Your recordings, scripts, captions, practice runs and coaching numbers stay on your Mac. Lectern has no accounts and no analytics, and the only network request in its code is the one-off download of the English caption model, which you start yourself. Voice following, captions and dictation run on speech models on your Mac: the built-in model ships inside the app, and the English model is downloaded once and then used offline.

## Install

1. Download `Lectern-0.44.zip` from the [latest release](https://github.com/andybateman/lectern/releases/latest) and open it.
2. Drag Lectern to your Applications folder and open it. macOS asks once whether to open an app from the internet.
3. For captions from the larger English model, transcript editing, coaching and Practice, download the speech model once from **Settings > Captions** (661 MB).

The app is signed and notarised by Apple. Each release has a `.sha256` file if you want to check the download: put both files in one folder and run `shasum -a 256 -c Lectern-0.44.zip.sha256`.

You can also build Lectern from source with Xcode and CMake. The steps are in the [main README](../README.md#build), and [HOWITWORKS.md](../HOWITWORKS.md) goes through the features and settings in more detail.

## Licence and credits

Lectern is released under the [Apache License 2.0](../LICENSE). Copyright 2026 Andy Bateman.

It is a hard fork of [CueRecord](https://github.com/nolangz/CueRecord) by Nolan Lai (Apache 2.0), and builds on the teleprompter from [textream](https://github.com/f/textream), the eye contact code from [Locked Gaze](https://github.com/albond/locked-gaze), OpenCV, sherpa-onnx, ONNX Runtime, the OpenDyslexic font and the speech models named in [NOTICE](../NOTICE), which lists each one with its licence.
