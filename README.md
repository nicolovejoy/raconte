# Raconte

A private, single-user journal: a native SwiftUI app for iOS 26 and macOS 26. An
entry is words, with optional audio and photos, and can begin as a recording, as
typing or as a photo. Built first for reading decades of paper journals aloud,
with two-voice entries and paper-page dates. No server and no accounts. Sync
runs through the owner's private iCloud database.

A recording is kept untouched and its transcript can be re-derived. Nothing a
human wrote is ever overwritten by a machine.

**Start here: [docs/overview.md](docs/overview.md)**, the current system in
plain words.

## Status

In daily use by its one user, on iPhone and Mac, through TestFlight. It is not
on the App Store. Recording with on-device transcription, typed and photo entries, journals, the
revision chain and its editor, iCloud sync, export and full-text search are built.
[docs/builds.md](docs/builds.md) lists every build handed over.

## How it is built

The stack is SwiftUI (one multiplatform target, not Catalyst), Swift 6 strict
concurrency, on-device `SpeechAnalyzer` transcription, GRDB/SQLite with FTS5,
and `CKSyncEngine` to a CloudKit private database.

The app is written with Claude Code, one planned task at a time.
[CLAUDE.md](CLAUDE.md) holds the current state, the conventions and the traps
found along the way; [docs/plans/](docs/plans/) holds the plans not yet built.

## Setup

```
brew install xcodegen
xcodegen generate
open Raconte.xcodeproj
```

The Xcode project is generated from `project.yml` and not checked in. Rerun
`xcodegen generate` after every checkout that changes the file list.

Signing uses the owner's team. To run it yourself, set your own team and bundle
id in `project.yml`.

## Test

Unit tests run on macOS. The override signs ad hoc without the iCloud
entitlements and keeps the sandbox:

```
xcodebuild -project Raconte.xcodeproj -scheme Raconte -destination 'platform=macOS' CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="$PWD/Raconte/Raconte-nocloud.entitlements" test
```

UI tests run on the iOS simulator only:

```
xcodebuild -project Raconte.xcodeproj -scheme RaconteUI -destination 'platform=iOS Simulator,name=iPhone 17' test
```

## Rights

The source is public to read. No license is granted: all rights reserved,
© Nico Lovejoy.
