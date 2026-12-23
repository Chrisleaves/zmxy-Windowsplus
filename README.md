# windowsplus

Non-invasive large-window adapter for the installed Zmxyol (4399 造梦西游online)
Adobe AIR launcher.

> **Experimental / work in progress.** This repository contains our own
> launcher-side code and notes only. It does not redistribute the game or the
> modified runtime. The current build works on the tested machine for the Flash
> game selection screen, but is not yet a finished general-purpose release.

## Hard constraints

- `F:\zmxy\zmxyol\app` is read-only input. Never edit, replace, or delete its files.
- Game content is a black box: no game SWF/HTML/asset/network/gameplay changes.
- No changes to saves, cookies, login state, preferences, or statistics.
- No account login or automated input in tests.
- All generated files, logs, copies, and build products live in this repository's
  ignored directories.
- Disabling or removing windowsplus must leave the official launcher untouched.

## Usage

Run `dist\windowsplus.exe` from a new terminal or double-click it. The helper
starts `runtime\ZmxyolPlus\zmxy_online.exe` (an isolated copy) and maximizes the
window. The original `app` directory is never touched. If a window is already
open, close it first and start through windowsplus again.

To rebuild from source:

```powershell
.\tools\build.ps1
.\tools\deploy-runtime.ps1 -Force
```

The original wrapper binary is kept byte-for-byte as `zmair-original.swf` in
the generated runtime. Only a derived copy (`zmair.swf`) receives the viewport
patch. The wrapper still performs the original login, navigation and payment
handling.

## Verified

- Window style is resizable/maximizable; AIR window maximizes to the screen.
- After entering a Flash game, its embed is fitted to the available viewport
  and centered with a uniform scale (no distortion). A real mouse click on
  the enlarged "单人游戏" opened its submenu, confirming pointer mapping.
- Original `app` SHA-256 manifest remains unchanged after tests.

## Known limits

- The layout fit is calibrated for the tested 2560x1440 display at 125% DPI.
  Other DPI settings may require recalibration of the frame allowance.
- The logged-in 4399 portal homepage still renders at its original 940x590
  size centered in the enlarged window. Scaling the homepage without clipping
  is still unresolved.
- Restoring/shrinking the window and then enlarging it again is not fully
  validated; re-maximizing works with the native window API, but interactive
  restore/re-maximize still needs a reliable fix and a real-input regression test.
- Input was verified only through the enlarged game selection menu and its
  "单人游戏" submenu. Full login, gameplay, keyboard/IME, payment popups and
  multi-monitor behavior were not exhaustively tested.
- Build/deploy scripts currently contain local F:\ paths from the test machine.
- The original outer updater is not used by windowsplus; run the official
  shortcut when an official update is desired. After an update, rerun
  `deploy-runtime.ps1 -Force`.
- This is a derivate-wrapper display patch. It changes no game SWF, game logic,
  network data, cookies, saves or preferences. No login was performed in tests.
