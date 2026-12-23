# windowsplus

Non-invasive large-window adapter for the installed Zmxyol (4399 造梦西游online)
Adobe AIR launcher.

## Hard constraints

- `F:\zmxy\zmxyol\app` is read-only input. Never edit, replace, or delete its files.
- Game content is a black box: no game SWF/HTML/asset/network/gameplay changes.
- No changes to saves, cookies, login state, preferences, or statistics.
- No account login or automated input in tests.
- All generated files, logs, copies, and build products live in this repository's
  ignored directories.
- Disabling or removing windowsplus must leave the official launcher untouched.

## Status

Stage 1: read-only exploration and a small external window probe. No patch has
been applied to the official runtime.

