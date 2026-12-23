# Scope and invariants

## Allowed

- Read installed files and compute hashes.
- Read process/window metadata.
- Change the bounds/style of an already-created top-level game window during a
  controlled experiment, then restore it.
- Write our own source, build products, and test artifacts below
  `plugin\windowsplus`.

## Forbidden

- Writing anything below `app`, or through the compatibility junction that
  resolves to it.
- Editing any game SWF, HTML/CSS/JS, network response, account or save data.
- Running game logic through a debugger, injecting code into the game process,
  or reading player credentials.
- Treating the launcher's own telemetry/config writes as ours to modify.

## Acceptance criteria for a window patch

1. Starting through windowsplus reaches the same official login prompt without
   an AIR/launcher error.
2. Window can be enlarged, maximized, restored, and minimized.
3. Content is uniformly scaled (no stretch), with correct mouse coordinates.
4. Login/payment popup positioning remains usable.
5. Original `app` hashes and user-data files are unchanged by our tooling.
6. Stopping windowsplus restores the official experience without an uninstall.

