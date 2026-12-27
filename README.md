# Bucky — Desktop Pet for macOS

<img src="Assets/loaf.png" alt="Bucky, a chubby black-and-white pixel-art cat" width="200">

Bucky is a tiny, native macOS desktop companion inspired by a real, exceptionally sleepy and chubby cat. He wanders across your desktop, follows the cursor when curious, naps in his favourite positions, jumps, yawns, and plays with a pink ball of yarn.

![Bucky animation preview](docs/bucky-preview.gif)

## Features

- Autonomous movement and idle animations, with a sleepy mode.
- Multiple sleeping poses, including belly-up and curled-up.
- Three-frame jumps, yawning, and playful pounces.
- Yarn chase, swatting, unrolling the loose strand, and biting it.
- Click to meow; drag to reposition; right-click for controls.
- Transparent, click-through windows outside the cat's silhouette.
- A compact menu-bar paw icon, size controls and optional login launch.
- Window-edge naps and support for multiple macOS Spaces (subject to macOS window-management behavior).
- Local, offline operation: no backend, account or network service.

## Requirements

- macOS 13 (Ventura) or later.
- Xcode Command Line Tools or Xcode (for the Swift compiler).

## Install

Download or clone this repository, then run the installer from its root directory:

```bash
bash Kur.command
```

If the Swift toolchain is missing, install it with Apple's command:

```bash
xcode-select --install
```

The installer builds a local app bundle at `~/Applications/Bucky.app`, verifies its local ad-hoc code signature and launches Bucky. It does not require administrator privileges. On first launch macOS may ask whether to permit its login item. You can manage that preference in Bucky's menu or System Settings.

The project is built from source and **has not been notarized by Apple**. Inspect the source before running it. If Finder blocks the downloaded script, use the documented local installation process; never disable Gatekeeper globally.

To update, first quit Bucky using its paw menu or right-click menu, then run the installer again. An existing app bundle is backed up before replacement.

## Controls

Click the paw icon in the macOS menu bar, or right-click Bucky to open his menu:

- Throw a ball of yarn, jump, meow, yawn, walk or choose a nap pose.
- Change size and sound, turn automatic yarn play on or off, and enable sleepy mode.
- Hide, show, or quit Bucky.

Open `Onizleme.html` locally for a browser-based animation preview. The HTML preview is separate from the native desktop application. The current menu is in Turkish.

## Implementation

| Component | Technology |
|---|---|
| Native desktop app | Swift + AppKit |
| Transparent windows and drawing | AppKit + Core Graphics |
| Behaviour | Timer-driven finite-state machine |
| Start at login | ServiceManagement |
| Installation | Bash + Apple Swift toolchain |
| Local preview | HTML, CSS and JavaScript |

The cat's behaviour is driven by a state machine. During yarn play, a second transparent window displays the ball and its increasingly long loose thread.

```mermaid
stateDiagram-v2
    Idle --> Chase: yarn appears
    Chase --> Jump: close to yarn
    Jump --> Swat: land
    Swat --> Unravel: grab the strand
    Unravel --> Bite: pull the thread
    Bite --> Yawn
    Yawn --> Sleep
    Sleep --> Idle: wake up
```

### Project layout

```text
Bucky.swift          Native app, views and behaviour
Info.plist           macOS bundle metadata
Assets/              Pixel-art sprites and sound
Kur.command          Local build and install
Onizleme.html        Interactive browser preview
OKU.txt              Turkish usage guide
scripts/check-build.sh
.github/workflows/   macOS compile check
```

## Development

Run a compile check without installing or launching the app:

```bash
bash scripts/check-build.sh
```

The GitHub Actions workflow runs the same compile check on a macOS runner. Passing the build does not verify runtime behaviour across macOS versions or Spaces; those behaviours still need local testing.

## Privacy and artwork

The pixel-art character and synthetic meow sound were created for Bucky. Original personal reference photos are not included in this repository. The app uses normal window geometry to find places to nap; it does not read screen contents or send data to a server.

This repository currently has no open-source license. Its public visibility does not by itself grant permission to reuse the artwork or code.
