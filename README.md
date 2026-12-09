# Dewey

A calm, 100% on-device macOS file organizer built with Swift 6 and SwiftUI. Dewey inspects documents, receipts, invoices, screenshots, and media locally, suggests clean filenames and destination folders, and never deletes user files.

![Dewey Spatial Canvas](docs/screenshots/dewey-canvas.jpg)

## Features

- **Spatial Sorting Canvas & Review List**: Visual folder buckets with animated file cards, inline name/destination editing, and a side-by-side **Preview & Rationale** inspector.
- **100% On-Device Naming**: Combines Apple Foundation Models, Vision OCR, PDF/text extraction, and deterministic rules — zero cloud uploads.
- **Safe File Operations & Persistent Undo**: Every rename and move goes through `FileOperationService` with an intent/completion log, dry-run mode, collision-safe naming (`(2)`, `(3)`), and one-click Undo.
- **Auto-Sort & Quiet Hours**: Folder watcher with Review First, Auto-Sort High Confidence, and Paused modes, plus configurable quiet hours and macOS notifications with Undo.
- **Clean Up & Private Vault**: Detects duplicates, disk image installers, and old screenshots (moves only, never deletes), and isolates sensitive documents behind Touch ID.
- **Spotlight & FTS5 Search**: Fast local full-text search across indexed files without storing sensitive numbers.

## Download

Grab the latest macOS disk image (`Dewey-1.0.0.dmg`) from [Releases](https://github.com/sahsisunny/dewey/releases/latest).

> **Note**: Because this build is not Apple-notarized yet, if macOS Gatekeeper blocks it on first launch, open **System Settings → Privacy & Security** and click **Open Anyway**, or right-click **Dewey.app → Open**.

## Build from Source

Requires macOS 26+, Xcode 27+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
xcodegen
xcodebuild -scheme Dewey -configuration Release -destination 'platform=macOS' build
```

To package a DMG:

```bash
./scripts/build_dmg.sh
```

## Developer

Built by **Sunny Sahsi** · [sunnysahsi.com](https://sunnysahsi.com)

