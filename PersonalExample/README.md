# Your own name caption

A plain build starts with an empty name and role for the name caption, and a
neutral theme. To start with your own details and a theme of your own:

1. Copy `LowerThirdPersonal.local.swift.example` to
   `Lectern/Personal/LowerThirdPersonal.local.swift` and edit it.
2. Copy `Personal.local.xcconfig.example` to `Personal.local.xcconfig` in the
   top folder of the project, beside `Version.xcconfig`.
3. Build as usual. Both copies are ignored by Git.

Without the second file the first is switched off, so a build never fails for
want of either one. The name and role are only what Settings > Export starts
with: whatever is typed there afterwards is kept.
