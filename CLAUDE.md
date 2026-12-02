# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

macOS menu-bar app (Swift + AppKit, macOS 12+, no Xcode project, no third-party Swift packages). It ports the animation engine of the Windows app [desktopPet](https://github.com/Adrianotiger/desktopPet) and reads the same `animations.xml` pet files.

## Commands

```bash
swift build                                        # debug build
swift run DesktopPet [/path/to/animations.xml]     # run, optionally with a local pet
./build-app.sh                                     # universal release build -> DesktopPet.app (ad-hoc signed)
VERSION=1.6.0 ./build-app.sh                       # override the bundle version
SIGN_IDENTITY="Developer ID Application: ..." ./build-app.sh   # sign with a keychain certificate (never commit it)
```

There are two test suites. Nothing runs them automatically, so run both before committing:

- **`swift test`** covers the app. `SecurityTests` and `ValidationTests` cover hostile input and that pet windows are limited, freed, and stay closed; the others cover behavior. Keep new code covered (`swift test --enable-code-coverage`).
- **`python3 -m unittest discover -s Tests/scripts`** covers `build-app.sh`, `make-icon.py` and the workflows. It needs Pillow (`Resources/requirements.txt`).

Tests must not depend on the machine or show dialogs: subclass `FakeDesktopTestCase` (`TestSupport.swift`), which replaces the `DesktopGeometry` providers, and get a `PetManager` from `AppTests.manager()`, which has its own settings and cache, stubbed downloads (`StubProtocol`), and replaced `runAlert`, `runPanel`, `openURL` and `terminate`. Route new dialogs and desktop queries through those. `PetWindow` state is internal rather than private so that tests can call single steps.

When testing that the window limits can fail, keep the window caps in `limitWindows` and `FakeDesktopTestCase`: a test left running without one once opened 46,405 windows and crashed WindowServer. Run one test with:

```bash
swift test --filter SecurityTests/testDeepXML
```

There is no linter configuration.

`build-app.sh` runs `Resources/make-icon.py`, which needs Pillow (hash-pinned in `Resources/requirements.txt`) and network access to an icon pinned by commit and SHA-256; if it fails, the app is built without an icon. Pushing a `v*` tag makes `.github/workflows/release.yml` build and publish a GitHub Release. Its build job has a read-only token and only the publish job can write. Keep actions pinned to full commit hashes.

## Architecture

- **Flow:** `PetManager` (`App.swift`) owns the menu-bar item and loaded pet. `PetCatalog` downloads and caches pets, `PetXML` parses them into a `PetDefinition` (`PetModel.swift`), `SpriteSheet` slices the image, and each `PetWindow` runs the animation state machine for one pet.
- **Pets are remote, not bundled.** `PetCatalog` reads `pets.json` and per-pet files from the upstream repo's `master` branch and caches them in `DesktopPet/Pets/` in Application Support (inside `~/Library/Containers/org.desktoppet.mac/Data/` when sandboxed). A pet is re-downloaded when its `lastupdate` string changes. All of this content, and any local XML the user opens, is untrusted input: bound numbers, nesting, and text length through `PetLimits`, check image and sound data with `MediaCheck` before decoding, download only through `BoundedLoader`, and keep README links limited to http/https (`PetManager.isWebLink`). Folder names must pass `PetCatalog.isValidFolder` before becoming path components.
- **`UserDefaults` key `petFolder`** holds either a catalog folder name or an absolute path (leading `/`) to a local XML file. For a local file, `LocalPetAccess` also keeps a security-scoped bookmark in `petBookmark`.
- **Sandbox:** `DesktopPet.app` is sandboxed with hardened runtime; `swift run` and `swift test` are not, so check file and network changes in the built app. `build-app.sh` assembles and signs in a temporary folder (Dropbox attributes break `codesign`) and fails if signing fails. `Resources/container-migration.plist` moves the old cache into the container: to try builds without touching the real cache, change both the bundle ID and that path.
- **Coordinates:** engine logic uses Quartz global coordinates (top-left origin). Convert to AppKit's bottom-left space only through `DesktopGeometry`.
- **Two clocks per `PetWindow`:** a one-shot timer advances animation steps (`nextStep`), while a ~60 Hz motion timer interpolates position and handles tossing and following other windows.
- **Expressions:** XML values may be arithmetic expressions. `PetValue` caches constants and re-evaluates those using random, screen, or parent values. `Expression` mimics C# `DataTable.Compute`: integer arithmetic truncates, and unknown identifiers evaluate to 0.
- **Window walking** uses `CGWindowListCopyWindowInfo` bounds only, so it needs no Screen Recording or Accessibility permission. The macOS Dock is treated as the Windows taskbar, but the floor depends on x because the Dock does not span the screen.

Many methods are direct ports of C# originals (named in comments), so preserve their behavior for compatibility with existing pet files. Deliberate exceptions: `fallDetect` lets a pet land on any window where it fits below the menu bar, because the original rule skipped ordinary windows near the top; and a pet that hits the top of the screen in `nextStep` lets go of its window, so it falls back instead of walking in the air.
