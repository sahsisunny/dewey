# Dewey: Product Requirements Document

Working name, rename freely. PRD v0.1 · 9 December 2026 · Author: Sunny · Status: draft, ready to build

## 1. Overview

Dewey is a macOS app that reads the files piling up in Downloads, Desktop, screenshots, scans and Mail attachments, gives each one a clear name based on what is inside, and moves it into the right folder. Reading, naming and sorting all happen on the Mac. Every change is previewed first and can be undone.

**Problem.** Files arrive named IMG\_4100.JPG, document.pdf or Recording (2).m4a. Finding them later means opening them one by one. Manual sorting is a chore nobody keeps up with, and rule-based organisers need rules the user must write and maintain.

**Vision.** A quiet, trustworthy assistant that makes a messy folder tidy, never loses a file, and never uploads anything.

**Reference product.** File Florist (fileflorist.com) is the benchmark for the core experience. Dewey matches its core loop and differentiates as described in section 4. Branding, copy, visuals and name must be original.

## 2. Goals and non-goals

**Goals**

- G1. From install to first sorted folder in under 2 minutes: choose folder, check names, sort.
- G2. Suggested names accepted without editing at least 85% of the time.
- G3. Zero data loss. Every operation is reversible. The app never deletes user files.
- G4. Fully on-device by default. No account, no cloud, no tracking.
- G5. Work on more Macs than the benchmark (fallback engine, v1.1).
- G6. Be the best tool for sensitive documents and for Indian documents.

**Non-goals (v1)**

- Cloud sync, mobile apps, Windows or Linux, team features.
- Automatic deletion of any kind.
- Editing, converting or compressing files.
- Full photo library or digital asset management.
- Mac App Store distribution (revisit after v1.1).

## 3. Target users and use cases

**Personas**

- Freelancer or consultant: invoices, contracts and receipts per client.
- Student: lecture PDFs, notes, recordings, assignments.
- Salaried professional in India: payslips, tax papers, bills, UPI screenshots, tickets.
- Creator: screenshots, exports, camera imports.

**Core use cases**

- UC1. Sort a messy Downloads folder in one pass.
- UC2. New files are named and filed automatically as they arrive.
- UC3. Rename a few selected files from Finder.
- UC4. Find a file by meaning, without remembering its name.
- UC5. Gather all receipts for a month or tax year.
- UC6. Keep identity and financial documents out of casual view.
- UC7. Put everything back after a mistake.

## 4. Positioning and differentiation

Dewey does not compete on feature count. It matches the core loop and wins on these pillars:

1. **Sensitive-document protection.** Detects IDs, tax and bank papers, routes them to a private folder, names them without numbers, hides them in the UI and search.
2. **India-first document understanding.** GST invoices, UPI screenshots, Indian bank statements, utility bills, IRCTC tickets, Form 16, financial-year folders, lakh/crore number formats, Hindi and English.
3. **Learns your existing folders.** Sorts into the folders the user already has instead of imposing a fixed taxonomy.
4. **Project-aware sorting.** Groups files by client or project, not only by file kind.
5. **Works on more Macs.** A fallback engine for Macs without Apple Intelligence and, later, older macOS versions.
6. **Fair purchase terms.** Trial limited by number of files, not days, and a refund window.
7. **Automation hooks.** Shortcuts actions and a command-line tool.

**Parity features** (needed to be credible): read by content, preview before changing, auto-sort, history and undo, Finder integration, search, clean up, menu bar, duplicates handling.

## 4a. Product principles

- Trust first: nothing changes without a preview, unless the user explicitly enables auto mode.
- Never destructive: move and rename only.
- Explainable: every name and destination has a 'Why?' answer.
- Quiet: no noise during Focus, no interruptions for confident results.
- Native: follows Apple's Human Interface Guidelines, light and dark mode.

## 5. Platform and technical requirements

- **OS.** v1.0: macOS 26 or later, Apple silicon. v1.1: macOS 14 or later via the fallback engine (Intel best effort, rules only).
- **Build.** Xcode 27 SDK, Swift 6, SwiftUI. Core logic in a SwiftPM package. App project generated from project.yml with XcodeGen. Never hand-edit the .xcodeproj.
- **Storage.** SQLite (for example via GRDB) or SwiftData. Must support transactions and migrations. Decide in Milestone 1.
- **Apple frameworks.** PDFKit (PDF text), Vision (OCR, image classification, feature prints), Speech (audio and video transcripts), NaturalLanguage (language detection, embeddings), Foundation Models (on-device LLM, structured output), FSEvents (folder watching), ServiceManagement (login item), UserNotifications, App Intents (Shortcuts), LocalAuthentication (Touch ID for private folder).
- **Distribution.** Direct download, signed with Developer ID, notarized, DMG, Sparkle auto-updates. Design the file access layer to be sandbox-compatible so a Mac App Store build stays possible.
- **Network use.** Only for license check, update check and optional model download. Never for user files.

## 6. Feature requirements

Priority key: P0 = required for v1.0, P1 = v1.0 if time allows or v1.1, P2 = later.

### F1. Folder setup and access (P0)

- User chooses one or more folders to manage. Suggested defaults: Downloads, Desktop, screenshot location.
- Access via security-scoped bookmarks, persisted across launches. Handle stale bookmarks and revoked access with a clear re-grant prompt.
- Destination: by default, subfolders inside the managed folder. Option to choose a separate destination root.
- **Always skip:** code projects (folders with .git, package.json, Package.swift, .xcodeproj, Cargo.toml, go.mod and similar), app bundles and other packages, symlinks and aliases, hidden files, iCloud-only placeholder (dataless) files, partial downloads (.crdownload, .download, .part, .tmp), files still being written, locked or immutable files, and files the user excluded.
- Subfolders: v1 handles files only; existing subfolders are left alone unless the user opts in.

### F2. Content reading (P0)

- **PDF.** Text layer via PDFKit. If no text layer, render pages and run Vision OCR.
- **Images and screenshots.** Vision OCR, image classification, EXIF date and device. Detect screenshots by dimensions, metadata and filename pattern.
- **Plain text, Markdown, CSV, RTF.** Direct read of the first part.
- **Office files (docx, xlsx, pptx).** Read text from the package XML (P1).
- **Audio and video.** On-device transcript of the first N minutes with the Speech framework (P1). Titles from the transcript, not just the filename.
- **Archives, installers, disk images.** Name and metadata only.
- **Limits.** Read the first 3 pages and 8,000 characters by default, a time budget per file (default 20 seconds), cache results by content hash so files are never reprocessed.
- **Language.** Detect with NaturalLanguage and pass the language to the naming engine.
- **Kinds recognised.** Bill, invoice, receipt, bank statement, tax document, payslip, ticket or boarding pass, booking, contract, ID document, medical report, certificate, resume, lecture notes, study material, article or paper, screenshot, photo, recording, installer, archive, other.

### F3. Naming engine (P0)

- Produces a structured result: kind, title, organisation or sender, amount and currency, document date, language, confidence, and a short reason.
- Name template with tokens: {title}, {sender}, {amount}, {date}. Default: Title Sender YYYY-MM-DD.ext. Example: Indus Airways Boarding Pass 2026-11-16.pdf.
- The date is the document date when found, otherwise the file creation date.
- User options: date at the end or start, which tokens to include, amount in name on or off, title case or sentence case, separator style, rename all files or only unclear ones, language of generated names.
- Original extension is always preserved.
- 'Why this name?' shows what was read, which engine decided and the confidence.
- Reference numbers, account numbers and ID numbers are never put into names.

### F4. Categories and destinations (P0)

- Default taxonomy: Finance (Bills, Invoices, Receipts, Statements, Tax), Travel, Work, Study, Screenshots, Photos, Audio, Video, Installers, Archives, Private, Other.
- Folder names and structure are editable. Destination templates support {category}, {year}, {month}, {sender}, {financial-year} and {project}. Example: Finance/Bills/2026.
- **Rules in plain words (P1).** Example: 'Bank statements go in Finance, by year.' The app turns this into a structured rule (conditions on kind, sender, date, amount, filename; one destination template) and shows it for confirmation before saving. Rules always win over automatic categorisation.
- **Learns from the user (P1).** When the user moves a file to a different folder, the app asks once whether to remember that kind or sender for that folder.

### F5. Preview and review queue (P0)

- Table with: original name, new name, destination, kind, confidence. Inline editing of name and destination. Bulk select, approve all, skip.
- Inspector pane with a file preview (Quick Look), extracted fields and the 'Why?' explanation.
- **Not sure queue.** Files with low confidence or disagreeing engines wait here with what each engine said. One click to accept one suggestion or type a name.
- Nothing is moved until the user presses Sort, except in auto mode (F6).

### F6. Auto-sort and folder watching (P1)

- FSEvents watcher with a stability check: a file is processed only after its size and modification date stop changing for 3 seconds (configurable) and it is not a partial download.
- **Modes.** Ask (queue for review), Auto for confident results only (default when enabled), Full auto.
- Runs as a menu bar app and optional login item. Works with the main window closed.
- Pause and resume, quiet hours, and silence during macOS Focus.
- Rate limit and low priority so it never slows the Mac.

### F7. History and undo (P0)

- Every rename and move is recorded with: batch id, original path and name, new path and name, time, engine, confidence, status.
- Undo one file, one batch or a whole day. Undo restores the original name and location.
- **Conflicts on undo.** If the original location is now occupied or the file changed, ask: restore with a numbered name, choose a location, or skip.
- The original name is also stored as an extended attribute on the file so recovery works even if the database is lost (P1).
- A file map view lists every file's old name and new home.

### F8. Finder integration (P1)

- Quick Actions or Services: 'Rename with Dewey' and 'Sort with Dewey' on selected files or folders.
- Drop files on the menu bar icon or Dock icon.
- Sorted files can show a small badge via a Finder Sync extension (P2).

### F9. Search and Ask (P1, with P2 parts)

- Local full-text index (SQLite FTS5) of names, extracted fields and a short text snippet.
- Semantic search with NaturalLanguage embeddings: kinds, dates, senders, what a picture shows.
- Command bar (⌘K) for search and commands.
- **Ask your files (P2).** Natural-language questions such as 'What did the Tokyo trip cost?', answered with links to the source files, with any figure checked against the file text.
- **Jump to the moment (P2).** Search inside audio and video transcripts and open at that time.
- Private and sensitive files are never indexed (see F11).

### F10. Clean Up (P1)

- Installers (dmg, pkg) whose app is already installed.
- Screenshots older than a chosen age (default 90 days).
- Large files, and files untouched for months.
- Exact duplicates by content hash: moved to a Duplicates folder, never deleted.
- Near-duplicate photos with the best shot suggested, using Vision feature prints (P2).
- Nothing is deleted by the app. 'Move to Trash' is an explicit user action and stays recoverable from Trash.

### F11. Sensitive-document protection (P1, flagship)

- **Detection** on-device: pattern checks with validation (Aadhaar with the Verhoeff checksum, PAN format, passport format, driving licence, bank account with IFSC, payment card numbers with the Luhn check, SSN-like numbers) plus classifier signals for medical, legal and identity documents.
- **Handling.** Route to a Private folder. Name generically with no numbers (for example, Aadhaar Card.pdf). Hide the name and preview in the UI, notifications and menu bar until unlocked with Touch ID or the password. Exclude from search, Ask and any index.
- Detected numbers are never stored, logged or shown in plain text. Logs and the undo database hold only paths and names.
- App windows set to be hidden from screen sharing and recording while private items are visible.
- Sensitive files always go to the review queue unless the user explicitly allows auto-filing them.
- Optional (P2): encrypted vault container for the Private folder.

### F12. India-first documents (P1, flagship)

- **Kinds and fields.** GST invoice (supplier, invoice date, total in rupees), UPI payment screenshot (app, payee, amount, date, status), bank statement (bank, account type, period, account number masked), electricity, water, gas, phone and broadband bills (provider, billing period, amount), train, flight and bus tickets (IRCTC and airlines), insurance policy, Form 16, Form 26AS, ITR-V and tax receipts, payslip, rent agreement, education certificate.
- **Formats.** Rupee amounts with lakh and crore grouping (1,23,456.00), DD/MM/YYYY and DD-Mon-YYYY dates, Indian financial year (April to March) for folders such as FY 2025-26.
- **Languages.** English and Hindi first. Others (Marathi, Bengali, Tamil and more) as far as Vision OCR and the engines support them, tested per language before being advertised.
- **Receipts bundle.** Zip a month's or financial year's receipts and invoices for an accountant (P1).
- Build a synthetic test corpus of at least 200 documents across these kinds before release.

### F13. Use my existing folders (P1, v1.1)

- Opt-in scan of the user's folder tree: folder names, and sample file names and kinds only.
- Build a profile per folder (names, kinds, embeddings) and suggest the best existing destination with a confidence score.
- Learns from corrections.
- Mode switch: 'Use my folders' or 'Use Dewey folders'.

### F14. Project-aware sorting (P2, v1.2)

- Projects have a name, client, keywords, date range and a root folder.
- Auto-assign by sender, keywords and dates. Destination template {project}/{category}.
- Project view with a timeline of its files. Export a project bundle as a zip.

### F15. Engines and the compatibility fallback (P0 for engines, P1 for fallback)

- A NameSuggester protocol with three engines: **RulesEngine** (patterns and heuristics), **FoundationModelsEngine** (Apple on-device model), **LocalModelEngine** (a small quantized model run with MLX or llama.cpp, downloaded on demand with the user's consent and its size shown).
- **Consensus.** All available engines run. If they agree and confidence is high, the result is confident. If they disagree, the file goes to the Not sure queue showing each answer. A checker compares the structured answer with the extracted text and rejects contradictions (for example, 'invoice' when the text describes a screenshot of a spreadsheet).
- If Apple Intelligence is unavailable, the app still works with the rules engine, and with the local model once available, and clearly says what is reduced.
- Spike required in Milestone 5: evaluate model size, speed and accuracy on the test corpus before committing to v1.1 scope.

### F16. Automation (P2, v1.2)

- App Intents: Sort Folder, Sort Downloads, Find Files, Undo Last Batch.
- Command-line tool: dewey sort PATH --dry-run, dewey undo, dewey history.
- Raycast extension later.

### F17. Settings (P0)

- Managed folders and destinations, naming style, categories and rules, auto-sort mode and quiet hours, language, sensitive handling, engines and model downloads, launch at login, notifications and sounds, icon style (default, dark, tinted), license, check for updates, export or reset data.

### F18. Onboarding (P0)

1. Welcome and the privacy promise in one screen.
2. Choose folders and grant access.
3. See it work first: a built-in demo on ten practice files, touching nothing of the user's.
4. Choose naming style and categories.
5. Optional: turn on auto-sort.

### F19. Menu bar and notifications (P0 for menu bar)

- Menu bar icon shows state (idle, working, needs review). Menu: open window, pause, undo last, review queue count.
- Notification when a file is sorted: 'Renamed X to Y' with an Undo action. Respects Focus. Optional soft sound. Private files never show names.

### F20. Licensing, trial and updates (P0)

- Free trial: 25 files processed, no time limit.
- License key by email through a merchant-of-record provider. One key per Mac, with a Move to another Mac action. Offline grace period of 14 days.
- Sparkle for signed auto-updates. No analytics by default; optional anonymous diagnostics only with explicit opt-in.

## 7. UX and screens

**Main window.** Sidebar: Inbox (review queue), Folders, History, Search, Clean Up, Private (locked), Settings. Toolbar: Sort, Undo, search field.

**Folder view.** The preview table from F5 with a summary bar ('243 files, 21 need review'), a primary Sort button and a dry-run toggle.

**Menu bar popover.** Status, last five actions with Undo, pause, review count.

**States to design.** First run, empty folder, scanning with progress, nothing to do, access revoked, license expired, model unavailable, disk full, file in use, undo conflict.

**Design principles.** Native controls, SF Symbols, light and dark mode, calm motion with Reduce Motion respected, original icon and visual identity.

## 8. Architecture

**Modules (Core package):** FileScanner, FolderWatcher, Extractors (PDF, Image, Text, Office, Audio), SensitiveDetector, NameSuggester engines, Consensus, Classifier, RuleEngine, SortPlanner, FileOperationService, UndoStore, SearchIndex, LicenseService, SettingsStore.

**Pipeline:** Discover, then Stabilize, Filter, Hash, Extract, Detect sensitive, Suggest (all engines), Consensus, Plan, Preview or auto-apply, Record, Notify.

**Data model**

- ManagedFolder: id, bookmark, destination root, mode, excluded paths.
- FileRecord: content hash, path, kind, category, suggested name, confidence, status, sensitive flag.
- Operation: id, batch id, type (rename, move, both), original path, new path, original name, created at, undone at, engine, confidence.
- Rule: id, conditions, destination template, enabled.
- Project: id, name, keywords, root folder (v1.2).
- No extracted text is stored beyond the optional search snippet, and none for sensitive files.

**Concurrency.** Swift actors, a work queue with background quality of service, 2 to 4 files at a time, thermal and battery awareness.

**File operations.** All moves and renames go only through FileOperationService. It writes an intent record before acting and a completion record after, and reconciles unfinished intents on launch. v1 supports same-volume moves. A cross-volume move asks first, then copies, verifies a checksum and only then removes the source, all logged.

## 9. Naming and sorting rules

- **Sanitising.** Remove or replace / and : and control characters. Normalise Unicode. Trim spaces. Maximum 100 characters before the extension.
- **Collisions.** Add ' (2)', ' (3)' and so on. Never overwrite an existing file.
- **Unknown content.** If nothing useful can be read, keep the original name and mark it Not sure, or use kind and date, such as Screenshot 2026-12-09 14.32.png.
- **Confidence.** Automatic action requires: all available engines agree, confidence at or above 0.8, kind not in a known 'often wrong' set, and file not sensitive. Everything else goes to review.
- **Idempotence.** A file already named and filed by the app is not renamed again unless the user asks.

## 10. Safety, privacy and permissions

- Never deletes. Never overwrites. Never touches skipped items (F1).
- No network calls with file data. The only network uses are the license check, update check and optional model download.
- Access only to folders the user granted. Full Disk Access is not required for the main flows. Mail attachment watching is optional and explained before asking for access (P2).
- A clear privacy policy and terms are required before release because of licensing and update checks.
- Logs and crash reports are redacted: no file contents, no detected numbers.
- Data export and reset available in Settings.

## 11. Performance and reliability targets

- PDF with text layer: median under 1 second to extract and name.
- Image OCR: median under 3 seconds.
- A 250-file folder previewed in the background without blocking the UI.
- Idle memory under 150 MB, working memory under 500 MB.
- Crash-free sessions above 99.5%.
- Survives: app quit during a move, disk full, permission denied, file changed during processing, volume ejected.

## 12. Accessibility and localisation

- Full keyboard use (arrows, Return, Space for Quick Look, ⌘K), VoiceOver labels, Dynamic Type or text size controls, sufficient contrast, Reduce Motion.
- UI languages: English and Hindi in v1, more later. Strings externalised from day one.
- Document languages: see F12.

## 13. Pricing and distribution (proposal)

- Free trial of 25 files. One-time purchase per Mac with free updates through v1.x. Regional pricing for India. Final prices to be decided after research.
- A refund window (for example 14 days), as a contrast with 'all sales final'.
- Sell through a merchant of record (Paddle, Lemon Squeezy or Dodo Payments) so tax handling is not on the developer. Verify payout support for India before choosing.
- Website with a live demo, privacy page, guides for common searches (rename PDFs by content, auto-sort Downloads, organise screenshots) and a support email.

## 14. Success metrics

- Name acceptance rate without edit: 85% or higher.
- Undo rate under 3% of operations.
- Data-loss incidents: 0.
- Time to first sort: under 2 minutes.
- Trial to paid conversion: track against a 3% to 5% starting target.
- Share of files landing in Not sure: under 10% after one month of learning.

## 15. Testing and acceptance

**Automated**

- Unit tests for naming, sanitising, collisions, rules and the sensitive detectors (including checksum cases).
- Integration tests on temp directories: scan, plan, apply, undo, and conflict cases.
- Fault injection: crash between intent and completion, disk full, permission denied, file modified mid-process.
- Fuzz filenames: emoji, very long names, right-to-left text, combining characters.
- Golden corpus of at least 500 sample files (200 Indian documents) with expected kind, sender, amount, date and name. Report accuracy per kind.

**P0 acceptance criteria**

- Sorting a folder never changes any file's content, and undo restores every original name and location byte-for-byte.
- No code path calls a delete API on user files.
- Dry run produces the exact plan that Apply later executes.
- Skipped items (code projects, bundles, partial downloads) are never touched.
- A file with a sensitive pattern never appears with its name in notifications or search.

## 16. Milestones

1. **M1: Core operations.** FileOperationService, undo log, dry run, tests, folder picker with bookmark, preview table with Apply and Undo, naming stub.
2. **M2: Reading and naming.** PDF, OCR and image extraction, Foundation Models naming, consensus with the rules engine, 'Why this name?'.
3. **M3: Sorting and auto-sort.** Categories, destination templates, Not sure queue, folder watcher, menu bar, notifications.
4. **M4: Finder and search.** Quick Actions, local index, command bar, Clean Up, duplicates.
5. **M5: Differentiators.** Sensitive-document protection, India-first kinds and golden corpus, fallback engine spike.
6. **M6: Release.** Onboarding, licensing, trial, settings, signing and notarization, Sparkle, website, privacy policy.

**After v1.0:** v1.1 existing-folder learning and the local model engine for older macOS. v1.2 project-aware sorting, Shortcuts, command-line tool and Raycast.

## 17. Risks and mitigations

- **Data loss from a bug.** Intent log, dry run, temp-directory tests, never delete, original name stored in an extended attribute.
- **Low accuracy on some documents.** Multiple engines with consensus, Not sure queue, golden corpus, per-kind accuracy tracking.
- **Apple Intelligence not available.** Rules engine now, local model in v1.1, clear messaging.
- **Permission friction.** Folder-level grants, clear explanations, a demo that needs no access.
- **Sensitive data mishandled.** No storage of detected numbers, redacted logs, private folder, review required.
- **New OS SDK changes.** Check Apple documentation for the installed SDK, keep OS-specific code behind protocols.
- **Competition and trademark.** Original name and branding, check trademarks and App Store names before launch, avoid the words Mac and Finder in the name.
- **Pricing and payment setup.** Confirm merchant-of-record support for India early.

## 18. Open questions

- Final product name, domain and trademark check.
- Which differentiator to lead the marketing with.
- Final pricing, trial limit and refund window.
- Same-folder destinations versus a separate sorted root as the default.
- Whether to start Mac App Store work after v1.1.
- Which local model and runtime to use for the fallback engine.
