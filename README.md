# Margin Anywhere

Highlight a passage in a Mac app, click the Margin bubble, and ask a question beside the passage. Branch from an answer to explore a second question on a connected canvas.

[Download the Mac preview](https://github.com/IshaanVa/Margin-Anywhere/releases/latest) · [Usage and permissions](mac/README.md)

## Download

You'll need an Apple Silicon Mac running macOS 26 or later with Apple Intelligence enabled or a supported model installed in local Ollama.

1. Download the app ZIP from the release, unzip it, and move Margin Anywhere to Applications. Keep a single installed copy to avoid conflicting privacy grants.
2. Open the app and press **⇧⌘M** to summon a note. You can also use the italic M in the menu bar.
3. Use **••• → Permissions & shortcuts** to check the running app's path, configure optional access, or change the keyboard shortcuts.

The preview is signed for development and has not been notarized. If you trust the download, Control-click the app and choose Open. If blocked, use System Settings → Privacy & Security → Open Anyway after the first launch attempt, or build locally with the macOS 26 SDK.

## Build locally

From the repository root, run the following with Xcode or the Swift command-line tools installed.

```sh
./mac/build.sh
open "mac/build/Margin Anywhere.app"
```

## Privacy

Notes are saved locally, including any attached excerpts and answers. Accessibility enables automatic selection import. The Copy fallback may replace the clipboard after you click a bubble. Screen and window modes use on-device text recognition and can include sensitive text visible at the time you ask. Use Selection only to leave screen capture off.

Pin tracking depends on how the source app exposes its document through macOS Accessibility. Pins last for the current session.
