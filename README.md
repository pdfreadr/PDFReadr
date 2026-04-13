# PDFReadr

PDFReadr is a Windows-first Flutter desktop application for reading, organizing, and searching local PDF and TXT documents with a document-first workflow.

The app is designed to feel like a serious desktop reader with a built-in library, not a dashboard with a small viewer attached. When a document is open, the reading workspace takes over the window. Library and search stay available, but as contextual destinations and on-demand panes instead of permanent clutter around the document.

## What PDFReadr does

PDFReadr currently supports:

- local PDF and TXT reading in a shared tabbed workspace
- a Home / Library / Search / Settings shell
- document-first reading mode with collapsible panes
- multi-tab session restore
- recent documents, favorites, bookmarks, and reading progress
- recursive folder scanning and incremental folder watching
- local SQLite-backed metadata and search indexing
- Hebrew-aware search normalization
- PDF thumbnails, zoom controls, fit modes, and text selection when the PDF has a text layer
- TXT reading with in-document search
- Windows Explorer Open With registration for `.pdf` and `.txt`

Supported document types today:

- `.pdf`
- `.txt`

## Product direction

The main UX goal is simple:

- browsing should be efficient
- opening a document should move the app into a focused reader workspace
- the viewer should dominate the window while reading
- library chrome should stay out of the way until the user asks for it

That direction shapes the shell, startup, session restore, and side-pane architecture throughout the codebase.

## Major features

### Document-first reading workspace

When one or more documents are open, PDFReadr switches into a desktop-style reader workspace with:

- tabs across the top
- the active document occupying the main area
- a contextual reader command bar
- optional library pane
- optional document side pane for thumbnails, bookmarks, or in-document tools
- distraction-reduced reading mode

The reader workspace is implemented through:

- [app_shell_page.dart](C:/Users/Yisrael%201/pdfviewer/lib/app/shell/app_shell_page.dart)
- [document_workspace_controller.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/viewer/application/controllers/document_workspace_controller.dart)
- [reader_controller.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/viewer/application/controllers/reader_controller.dart)

### Tabs and session restore

Open documents live in a tabbed session model. Each document keeps its own reading state, and session restore is optimized so the shell appears quickly.

Current behavior:

- opening a document opens a new tab unless that file is already open
- switching tabs preserves per-document reading state
- close tab, close others, close all, and reopen closed tab are supported
- startup restores the active tab first
- background tabs are restored more lightly and hydrated when needed
- files launched from Windows shell arguments take priority over saved-session restore

### Home

Home is a lightweight landing surface, not a second shell.

It provides:

- continue reading via recents
- favorites
- recently added library items
- folder summary and scan health
- quick navigation into Library, Search, and Settings

Home intentionally does not duplicate the shell’s global open/search controls.

### Library

Library contains the browsing controls that used to be spread across the shell.

It now owns:

- collections
- folders
- tags
- type filters
- searchable-only and missing-only filters
- sorting

Library is designed so the document list gets most of the width. Filters live inside the Library screen and collapse before the results area becomes unusably narrow.

Document rows include:

- title
- type
- path / folder
- searchable state
- modified date
- favorite and missing state
- context menu actions such as reveal in Explorer, reindex, favorite, and remove-from-library metadata

### Search

Search uses the same overall document-opening path as the rest of the app and is backed by a local search pipeline.

The search stack includes:

- normalized Hebrew-aware matching
- exact and normalized search modes
- local FTS-backed search entries
- result snippets
- linking search results back into the reading workspace
- best-effort PDF page linking when indexed page data exists

### Folder scanning and watching

PDFReadr can build a library from watched folders and keep it updated.

Current behavior:

- recursive folder scanning
- startup validation or full scan depending on settings
- automatic folder watching when enabled
- incremental updates for added, changed, or removed files
- debounced and batched watcher processing for noisy Windows file events
- graceful handling of missing or unavailable paths

Relevant code:

- [scanning_service.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/indexing/application/services/scanning_service.dart)
- [folder_watcher_service.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/indexing/application/services/folder_watcher_service.dart)
- [folder_watcher_controller.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/indexing/application/controllers/folder_watcher_controller.dart)

### PDF viewer

The PDF viewer is built around `pdfrx`, but wrapped behind app-specific abstractions so reader behavior is not tightly coupled to the package.

Current PDF capabilities:

- tab-local zoom state
- zoom in / zoom out
- fit width
- fit page
- actual size
- page jump
- next / previous page
- continuous scrolling
- current page tracking
- thumbnail pane
- bookmarks pane
- real text selection when the PDF contains a real text layer
- copy selected text
- pan mode and text-selection mode

Important limitation:

- scanned or image-only PDFs remain readable, but selectable text depends on the PDF containing a text layer
- PDF in-document search navigation is not fully implemented yet through the current engine boundary

Relevant code:

- [pdf_viewer_engine.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/viewer/application/services/pdf_viewer_engine.dart)
- [pdfrx_pdf_viewer_engine.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/viewer/application/services/pdfrx_pdf_viewer_engine.dart)
- [pdf_reader_pane.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/viewer/presentation/widgets/pdf_reader_pane.dart)

### PDF thumbnail pipeline

The thumbnail/navigation pane is optimized for perceived speed and lower jank:

- thumbnails are generated lazily
- visible thumbnail pages are prioritized
- thumbnail rendering is separate from main page rendering
- bitmap caching keeps memory bounded
- the current page is highlighted and auto-kept in view

Relevant code:

- [pdf_bitmap_cache.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/viewer/application/services/pdf_bitmap_cache.dart)
- [pdf_render_stage.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/viewer/application/models/pdf_render_stage.dart)

### TXT reader

TXT documents use the same tabbed workspace and document-opening flow as PDFs.

Current TXT capabilities:

- consistent document tabs
- reading progress
- bookmarks
- font size and line spacing controls
- in-document search
- keyboard-friendly reader toolbar

### Windows Open With integration

PDFReadr can register itself with Windows as an available application for supported document types without forcibly taking over defaults.

Current behavior:

- registers PDFReadr in per-user registry keys
- advertises support for `.pdf` and `.txt`
- uses a ProgID-based approach
- creates `Applications\<exe>` metadata for Explorer
- writes `OpenWithProgids` and `OpenWithList` entries
- registers PDFReadr under `RegisteredApplications`
- adds a real settings action to perform registration
- shows live registration status for supported extensions

This is implemented in:

- [windows_open_with_service.dart](C:/Users/Yisrael%201/pdfviewer/lib/core/services/windows_open_with_service.dart)

The feature is Windows-only and intentionally does not hijack the user’s current default PDF or TXT app.

## Architecture

The project uses a practical feature-oriented structure with Riverpod for state management and SQLite for local persistence.

```text
lib/
  app/
    router/
    shell/
    startup/
    theme/
    widgets/
  core/
    database/
    providers/
    services/
  features/
    home/
    indexing/
    library/
    search/
    settings/
    viewer/
  shared/
    widgets/
```

### High-level responsibilities

- `app/`
  App bootstrap, shell, startup flow, routing, and app-wide presentation structure.

- `core/`
  Shared infrastructure such as database setup, provider wiring, theme support, file explorer helpers, settings storage, and Windows Open With registration.

- `features/home/`
  Home landing surface and recent/favorite/library summary UI.

- `features/library/`
  Document metadata, folders, tags, repository layer, and library browsing UI.

- `features/search/`
  Search indexing, normalization, search service, and search UI.

- `features/indexing/`
  Folder scanning, extraction, library refresh, and watcher orchestration.

- `features/viewer/`
  Reader state, tab sessions, PDF/TXT readers, thumbnails, bookmarks, and reading workspace behavior.

- `features/settings/`
  App preferences, diagnostics, maintenance actions, and utility actions.

## Core app flow

### Startup flow

PDFReadr is optimized to show the shell quickly and defer non-critical work.

Current startup strategy:

- initialize database and settings snapshot first
- show the shell quickly
- restore only the most important reading state first
- defer watcher configuration until after first frame
- delay scan or validation work until after first paint
- collect startup diagnostics so bottlenecks remain visible

Startup planning happens in:

- [app_startup_service.dart](C:/Users/Yisrael%201/pdfviewer/lib/app/startup/app_startup_service.dart)

Startup execution happens in:

- [bootstrap.dart](C:/Users/Yisrael%201/pdfviewer/lib/app/bootstrap.dart)
- [app.dart](C:/Users/Yisrael%201/pdfviewer/lib/app/app.dart)
- [app_shell_page.dart](C:/Users/Yisrael%201/pdfviewer/lib/app/shell/app_shell_page.dart)

### Opening documents

All major entry points use the same document-opening service and tab flow:

- shell open action
- drag and drop
- quick open
- Home
- Library
- Search
- Windows Explorer shell launch arguments

That work is centered on:

- [document_opening_service.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/viewer/application/services/document_opening_service.dart)
- [reader_controller.dart](C:/Users/Yisrael%201/pdfviewer/lib/features/viewer/application/controllers/reader_controller.dart)

### Reading versus browsing

The shell deliberately distinguishes between browse destinations and the reading workspace:

- no open document: show Home, Library, Search, or Settings content
- document open: reader workspace takes over, with browse panes available on demand
- distraction-free mode: chrome collapses further for focused reading

## Data layer

PDFReadr uses local SQLite storage through the `sqlite3` package.

Why SQLite:

- fully local and offline
- fast for desktop-scale metadata and search
- no server dependency
- easy migration control
- a good fit for large local document libraries

Database bootstrap and schema live in:

- [app_database.dart](C:/Users/Yisrael%201/pdfviewer/lib/core/database/app_database.dart)

Current major tables:

- `app_settings`
- `library_folders`
- `document_items`
- `tags`
- `item_tags`
- `bookmarks`
- `reading_progress`
- `recent_documents`
- `document_search_metadata`
- `document_search_entries`
- `document_search_fts`

### Stored document metadata

The library tracks metadata such as:

- file path
- file name
- document type
- file size
- modified date
- detected title
- title override
- page count
- search availability
- last opened time
- fingerprints for change detection
- favorite / hidden / archived / missing flags

## Search and indexing details

PDFReadr includes a local indexing pipeline for TXT content and best-effort PDF text extraction.

Search behavior:

- Hebrew normalization is niqqud-insensitive
- normalized and exact modes are supported
- snippets are stored and returned
- result ranking can reflect document metadata
- extracted page-level PDF text can map results back to pages

Important limitation:

- this is not OCR
- scanned or image-only PDFs remain unsearchable until OCR is added later

## Settings and diagnostics

Settings cover:

- appearance
- reading defaults
- library behavior
- search behavior
- advanced maintenance and diagnostics

Diagnostics currently include:

- startup timing marks
- startup bottlenecks
- watcher status
- watcher logs
- scan state
- open tab count
- Windows Open With registration status

## Windows-specific notes

PDFReadr is currently a Windows desktop app first.

### Open With registration

Current implementation is suitable for:

- development builds
- manual portable usage
- user-triggered registration from Settings

For packaged releases, installer-based registration is still the best long-term approach because installers can:

- register the final stable executable path
- support machine-wide installation when appropriate
- integrate with uninstall cleanup
- provide clearer OS-level file-association management

The current codebase is structured so that installer registration can reuse the same registry model later.

### Launch arguments from Explorer

When Windows launches PDFReadr with one or more supported file paths:

- launch arguments are passed into startup planning
- supported files open in tabs
- the first launched file becomes active
- the app goes directly into reading mode
- session restore is merged sensibly afterward
- unsupported files are reported with real error feedback

Current limitation:

- there is no single-instance file-forwarding implementation yet
- if the app is already running, Windows shell launch currently opens a new process rather than handing the file to the existing one

## Dependencies

Main packages:

- `fluent_ui`
- `flutter_riverpod`
- `go_router`
- `pdfrx`
- `sqlite3`
- `sqlite3_flutter_libs`
- `desktop_drop`
- `file_selector`
- `path_provider`
- `crypto`
- `win32_registry`

## Development

### Prerequisites

- Flutter stable with Windows desktop support enabled
- Dart SDK compatible with the Flutter version in use
- Windows development environment for desktop Flutter builds

### Run locally

```bash
flutter pub get
flutter run -d windows
```

### Build Windows release

For Windows release builds, use the repo script so `pdfrx` strips its bundled PDFium WASM asset before `flutter build` and restores the package state afterward:

```powershell
.\scripts\build-windows-release.ps1
```

### Static analysis

```bash
dart analyze
```

### Build Windows release assets

The repo now includes a reusable Windows release packager that creates:

- a portable ZIP bundle
- a signed-ready installer EXE that supports both per-user and all-users installation
- SHA-256 checksum files for both assets

Run it locally after a Windows release build environment is ready:

```powershell
.\scripts\build-windows-release.ps1
```

Release assets are written to `build/release/`.

### Publish a GitHub release

The GitHub Actions release workflow lives at `.github/workflows/windows-release.yml`.

It runs when you push a tag in the format `v<pubspec-version>`. Example:

```bash
git tag v0.1.0
git push origin v0.1.0
```

That workflow:

- builds the Windows app in release mode
- signs `PDFReadr.exe` and the installer when signing secrets are configured
- creates `PDFReadr-Setup-<version>.exe`
- creates `PDFReadr-windows-x64-<version>.zip`
- uploads both assets and their `.sha256` files to the matching GitHub Release

### Enable Windows code signing

To ship trusted Windows releases, configure these GitHub repository secrets:

- `WINDOWS_SIGNING_CERTIFICATE_BASE64`
- `WINDOWS_SIGNING_CERTIFICATE_PASSWORD`

Optional repository variable:

- `WINDOWS_SIGNING_TIMESTAMP_URL`
  Default: `http://timestamp.digicert.com`

Recommended setup:

1. Export your code-signing `.pfx` certificate.
2. Base64-encode the `.pfx` file.
3. Save the encoded value as `WINDOWS_SIGNING_CERTIFICATE_BASE64`.
4. Save the certificate password as `WINDOWS_SIGNING_CERTIFICATE_PASSWORD`.

Behavior:

- `windows-release.yml` now requires signing secrets and fails fast if they are missing.
- `windows-portable-build.yml` signs the portable EXE when those secrets are present, but still works unsigned when they are not.

Manual updates are installer-based: users download the new EXE and run it over the existing installation.

### Tests

Repository and service tests exist under `test/`, including:

- repository tests
- scanning/indexing tests
- search service tests
- document opening tests
- reader controller tests
- document workspace controller tests

Examples:

```bash
dart test test/repositories/sqlite_repository_test.dart
dart test test/repositories/scanning_service_test.dart
dart test test/search/search_service_test.dart
```

## Keyboard shortcuts

Global shell shortcuts currently include:

- `Ctrl+O` open file
- `Ctrl+Shift+O` add folder
- `Ctrl+K` quick open
- `Ctrl+Tab` next tab
- `Ctrl+Shift+Tab` previous tab
- `Ctrl+W` close active tab
- `Ctrl+Shift+T` reopen closed tab
- `Ctrl+F` focus shell search
- `Ctrl+H` go to Home
- `Ctrl+L` go to Library
- `Ctrl+G` go to Search
- `Ctrl+B` toggle bookmarks pane
- `Ctrl+Shift+D` toggle focused reading mode

PDF reader-specific shortcuts include:

- `Ctrl+1` fit width
- `Ctrl+0` fit page
- `Ctrl+2` actual size
- `Ctrl+C` copy selected PDF text when available
- `Esc` clear PDF selection
- `H` pan mode
- `S` text-selection mode

## Current limitations

The app already has a strong core workflow, but a few things are still intentionally incomplete:

- OCR is not implemented
- PDF in-document text search navigation is not fully wired yet
- single-instance Explorer-open forwarding is not implemented yet
- packaged installer flow is not finished
- broader document-type support beyond PDF and TXT is not implemented yet

## Known environment note

On this machine, `dart analyze` passes, but some `dart test` or `flutter test` runs can be blocked by a Windows native-assets issue when the user profile path contains a space. The tests are still part of the repo and should remain maintainable, but this environment-specific path issue may affect local execution.

## Project status

PDFReadr is beyond the skeleton stage. The app already includes a coherent reader-first shell, a local library/search stack, startup and watcher infrastructure, Windows Open With registration support, and real PDF/TXT reading behavior.

It is a solid foundation for:

- stronger installer/distribution work
- OCR
- richer document-outline and in-document navigation features
- broader library management tools
- future single-instance shell integration
