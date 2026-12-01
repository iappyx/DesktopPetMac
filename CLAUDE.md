# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

macOS menu-bar app (Swift + AppKit, macOS 12+, no Xcode project, no third-party Swift packages). It ports the animation engine of the Windows app [desktopPet](https://github.com/Adrianotiger/desktopPet) and reads the same `animations.xml` pet files.

## Commands

```bash
swift build                                        # debug build
swift run DesktopPet [/path/to/animations.xml]     # run, optionally with a local pet
./build-app.sh                                     # universal release build -> DesktopPet.app (ad-hoc signed)
VERSION=1.6.0 ./build-app.sh                       # override the bundle version
```

`swift test` covers hostile pet files and READMEs, and that pet windows are limited, freed, and stay closed. When testing that those checks can fail, keep the window cap in `limitWindows`: a test left running without it once opened 46,405 windows and crashed WindowServer. Run one test with:

```bash
swift test --filter SecurityTests/testDeepXML
```

There is no linter configuration.

`build-app.sh` runs `Resources/make-icon.py`, which needs Pillow (hash-pinned in `Resources/requirements.txt`) and network access to an icon pinned by commit and SHA-256; if it fails, the app is built without an icon. Pushing a `v*` tag makes `.github/workflows/release.yml` build and publish a GitHub Release. Its build job has a read-only token and only the publish job can write. Keep actions pinned to full commit hashes.

## Architecture

- **Flow:** `PetManager` (`App.swift`) owns the menu-bar item and loaded pet. `PetCatalog` downloads and caches pets, `PetXML` parses them into a `PetDefinition` (`PetModel.swift`), `SpriteSheet` slices the image, and each `PetWindow` runs the animation state machine for one pet.
- **Pets are remote, not bundled.** `PetCatalog` reads `pets.json` and per-pet files from the upstream repo's `master` branch and caches them in `~/Library/Application Support/DesktopPet/Pets/`. A pet is re-downloaded when its `lastupdate` string changes. All of this content, and any local XML the user opens, is untrusted input: bound numbers, nesting, and text length through `PetLimits`, check image and sound data with `MediaCheck` before decoding, download only through `BoundedLoader`, and keep README links limited to http/https (`PetManager.isWebLink`). Folder names must pass `PetCatalog.isValidFolder` before becoming path components.
- **`UserDefaults` key `petFolder`** holds either a catalog folder name or an absolute path (leading `/`) to a local XML file.
- **Coordinates:** engine logic uses Quartz global coordinates (top-left origin). Convert to AppKit's bottom-left space only through `DesktopGeometry`.
- **Two clocks per `PetWindow`:** a one-shot timer advances animation steps (`nextStep`), while a ~60 Hz motion timer interpolates position and handles tossing and following other windows.
- **Expressions:** XML values may be arithmetic expressions. `PetValue` caches constants and re-evaluates those using random, screen, or parent values. `Expression` mimics C# `DataTable.Compute`: integer arithmetic truncates, and unknown identifiers evaluate to 0.
- **Window walking** uses `CGWindowListCopyWindowInfo` bounds only, so it needs no Screen Recording or Accessibility permission. The macOS Dock is treated as the Windows taskbar, but the floor depends on x because the Dock does not span the screen.

Many methods are direct ports of C# originals (named in comments), so preserve their behavior for compatibility with existing pet files.
