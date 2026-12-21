# Testing Margin Anywhere

Run `./mac/test.sh` from the repository root on macOS 26 or later with the Swift toolchain installed. The suite compiles a temporary command-line executable and loads the real note page in an offscreen, nonpersistent WebView. It uses isolated defaults, temporary files, a fake Keychain and simulated replies. It leaves the installed app and open notes alone.

The checks cover the pane pool, size picker, opacity, model configuration, Dreaming, Markdown, streaming, errors and Settings. Physical dragging, live provider connections and system permissions still need manual checks.

## Live tests

Live tests open real windows. While Ishaan is at the Mac, keep them in one small corner, so they never cover what he is doing.

## Test-corner mode

Launch Margin with `--margin-test-corner`:

```
open "mac/build/Margin Anywhere.app" --args --margin-test-corner
```

Save unsent drafts and quit from the menu bar before a live test. Leave an active session alone when running the automated suite. `open` passes arguments only when it starts the app.

In this mode every pane, note, branch, canvas, Settings view and the selection bubble stays inside a 480 × 360 pt box at the bottom right of the main display's visible frame. The box is inset 16 pt from the Dock and the screen edge. Panes shrink to fit the box. The cursor position, the default window size and canvas sizes are ignored for placement. Nothing about the box is saved. The mode is off in any normal launch. To leave it, quit and open the app normally:

```
open "mac/build/Margin Anywhere.app"
```

It is implemented by `TestCorner` in `main.swift`, which clamps `Panel` and `BubblePanel` frames.

## Helper windows

Open helper windows in the same box. Use top-left screen coordinates, which Chrome uses:

```
swift -e 'import AppKit; let s = NSScreen.screens[0]; let v = s.visibleFrame
print(Int(v.maxX - 496), Int(s.frame.height - v.minY - 376))'   # x y of the box's top-left corner
```

- **Chrome:** use a throwaway profile, never the person's own:
  `open -n -a "Google Chrome" --args --user-data-dir=<scratch>/chrome-profile --no-first-run --no-default-browser-check --window-position=<x>,<y> --window-size=480,360 file:///…`
  Quit it after each batch with `pkill -f "user-data-dir=<scratch>/chrome-profile"`.
- **TextEdit and other apps:** move the window into the box through Accessibility by setting the window's `AXPosition` and `AXSize`. Close your document, not the app, which may hold the person's own documents.

## Etiquette

- Check idle time before each live step:
  `ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF/1e9); exit}'`
  If the person was active in the last 20 seconds, batch steps so windows appear as briefly as possible.
- Don't activate apps or raise windows unless a test needs it. Never move the pointer, click or type into the person's apps. Prefer Accessibility reads and offscreen rendering where they give the same evidence.
- Close every test window and quit the test Chrome after each batch. Relaunch Margin normally when done.
