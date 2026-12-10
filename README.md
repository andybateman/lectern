# Lectern

<!-- Project metadata: read by the project tools, hidden when the README is rendered.
**Keywords:** Lectern, teleprompter, macOS app, CueRecord fork, camera-only recording, screen recording, captions, Parakeet speech model, eye contact, transcript editing, video editor, fluffed-line marker, even volume, noise reduction, Teams-ready export, vertical video, thumbnail, retakes, SwiftUI
**Status:** Active
**Start Date:** 2026-12-09
**Last Updated:** 2026-12-10
-->

A macOS teleprompter that records camera-only or screen takes, then edits and exports them with captions and, if you want it, eye contact.

Lectern follows your voice as you read a script, records the take, and gives you an editor for it: cuts, a transcript you can delete words from, tidying of pauses, ums and retakes, even volume and noise reduction. It exports in the original shape, 16:9, square or vertical, with burnt-in captions, a name caption and a thumbnail. Features, settings and design notes are in [HOWITWORKS.md](HOWITWORKS.md); the history is in [CHANGELOG.md](CHANGELOG.md).

Lectern is a hard fork of [CueRecord](https://github.com/nolangz/CueRecord) by Nolan Lai. It needs an Apple silicon Mac running macOS 14.1 or later.

## Build

You need Xcode and CMake. From the top of a checkout:

```bash
# 1. The speech model and sherpa-onnx libraries (about 370 MB, checked by SHA-256)
scripts/fetch-vendor.sh

# 2. OpenCV, built once into Vendor/OpenCV
scripts/build-opencv.sh

# 3. A debug build, signed ad hoc
xcodebuild -project Lectern.xcodeproj -scheme Lectern -configuration Debug \
  -destination 'platform=macOS,arch=arm64' ARCHS=arm64 build
```

macOS asks for Camera, Microphone and Screen Recording access the first time each is needed. Run `scripts/check.sh` (lint, format, warnings, analyser and tests) before committing; [HOWITWORKS.md](HOWITWORKS.md) says what it needs.

To start with your own name on the name caption, see [PersonalExample/](PersonalExample/README.md).

## Eye contact needs Locked Gaze

Eye contact on export uses code from [Locked Gaze](https://github.com/albond/locked-gaze), which needs an Apple M2 or newer chip. Lectern does not include or download Locked Gaze's models: install Locked Gaze at `/Applications/Locked Gaze.app` and Lectern reads them from there. Without it, everything else works and eye contact is unavailable.

The English caption model (NVIDIA Parakeet, 661 MB) is not part of the app either: Lectern downloads it when you ask for it in **Settings > Captions**.

## Licence and credits

Lectern is released under the [Apache License 2.0](LICENSE). [NOTICE](NOTICE) lists the work it builds on, each with its licence:

- [CueRecord](https://github.com/nolangz/CueRecord) by Nolan Lai (Apache 2.0), which Lectern is forked from
- [textream](https://github.com/f/textream) by Fatih Kadir Akin (MIT), the teleprompter
- [Locked Gaze](https://github.com/albond/locked-gaze) by albond (MIT), the eye contact code
- [OpenCV](https://opencv.org) (Apache 2.0)
- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) (Apache 2.0) and [ONNX Runtime](https://onnxruntime.ai) (MIT)
- Streaming Paraformer speech model by Alibaba's Tongyi Lab (Apache 2.0), exported by the sherpa-onnx project
- [NVIDIA Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) (CC BY 4.0), downloaded on request
- OpenDyslexic by Abelardo Gonzalez (SIL Open Font License 1.1), whose licence text is in [Lectern/Fonts/OpenDyslexic-OFL.txt](Lectern/Fonts/OpenDyslexic-OFL.txt)
