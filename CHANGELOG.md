# Changelog

## 0.3.7

### Fixed

- Session capture pairs repeated pane labels (such as multiple `shell` panes in a tab) one-to-one instead of dropping every stored definition or copying one onto multiple panes, matching exact commands first, preserving unreadable Windows agents and busy panes, and consuming tab and global rename fallbacks at most once (thanks @ericsim001, #11).
- **Save & Close** and **Save new** use Rex's trusted `program_resume_records` when available so shell quotes (such as `claude --model 'opus[1m]'`) and `CLAUDE_CONFIG_DIR` paths with spaces survive reopening, while verifying the record owner PID, rejecting control characters, and keeping live Claude session IDs and `codex` subcommands intact (thanks @adrialin, #12).

## 0.3.6

### Fixed

- Custom workspace file targets are now validated against loaded workspace folders/files, and non-workspace JSON files (or name collisions in the target file) are rejected instead of being overwritten.
- File picker now opens directly in a not-yet-created `workspaces/` folder (and falls back to cached/default `workspaces/` on `new`/`capture`), and pressing `Space` on a highlighted `.json` file selects it.
- Editor focus now stays on the same row when saving a new workspace or duplicating an existing one.
- Session capture falls back to unclaimed workspace-unique pane definitions when a tab has been renamed, and preserves env-prefixed agent commands (e.g. `CLAUDE_CONFIG_DIR=... claude ...`) when command-line args cannot be read.

## 0.3.5

### Added

- New workspaces can now be saved to a custom `.json` file via the **File** field in the editor (or `file` arg on `workspace_save`). Browsing starts in `~/.config/rex/workspaces/` or the first configured `folders` entry, and missing parent directories are created automatically (#8).

### Fixed

- Spawned `rex` and `powershell.exe` commands on Windows now use `CREATE_NO_WINDOW`, stopping console window flashes from the workspaces window (thanks @ericsim001, #10).
- Command detection in the edit form is now lazy — pressing `e` or `w` no longer spawns `find` / PowerShell until **See suggestions** is clicked (thanks @ericsim001, #10).
- Session capture scopes stored pane definitions per tab name instead of globally, recovers `claude` / `codex` / `opencode` from foreground process names when command-line args cannot be read on Windows (preserving stored agent flags in live capture), and avoids misleading unreadable-command notes when a stored fallback exists (thanks @ericsim001, #10).

## 0.3.4

### Fixed

- Pane and server commands are now submitted with a carriage return (`\r`) instead of `\n`, fixing commands sitting unsubmitted at the prompt on Windows PowerShell / ConPTY (thanks @ericsim001, #9).

## 0.3.3

### Changed

- **Save new** saves the conversation each agent is in, like **Save & Close**. `claude` is saved as `claude --resume <id>`; `codex` and `opencode` keep running and are saved as `codex resume --last` and `opencode --continue`. To start an agent fresh instead, `/clear` it or quit it before saving.
- A `claude` pane started with `--resume` is saved with the conversation it is in now, not the one it started with.

### Fixed

- `claude` panes started with their own `CLAUDE_CONFIG_DIR` come back with it, so `--resume` finds their conversation.
- **Save new** no longer gives every pane that shares a label, such as `shell`, the command of the first one.
- A second `setup{}` call in your config is ignored with a warning, instead of defining every action twice.
- `rex-workspaces install` leaves an `init.lua` that loads another config file alone and says where to add the line.
- The Workspaces window selects the current session's workspace, and **Save new** works, when `REX_SESSION` isn't set.

## 0.3.2

### Added

- Windows support. Install with `install.ps1`; the hotkey is `Ctrl+O`. Hooks run in PowerShell. Pause and the old output of idle shells after **Save & Close** are not available on Windows.
- In WSL, installing offers to install the same version on Windows, so `Ctrl+O` in the Rex app opens your WSL workspaces in WSL sessions.
- `make install-windows` builds and installs the Windows side from a WSL checkout.
- `--client ID` option for the `rex-workspaces` binary, like `REX_CLIENT`.

### Changed

- The hotkey in a pane on another host opens that host's workspaces through its own rex-workspaces, which also switches the right Rex app.
- `make install` copies the binary to `bin/`, so the Workspaces window finds it on remote hosts too.
- **Close** in the Workspaces window asks first when the session has tabs or panes the workspace doesn't define, and names them. Press it again to close them too, or **Save & Close** to keep them. `workspace_close` takes `check=true` to do the same.

## 0.3.1

### Added

- `folders` setup option to list workspace folders alongside or instead of `files`.

### Changed

- Cache the detected terminal theme in `~/.cache/rex-workspaces/theme.json` and refresh it on close so the Workspaces window draws immediately on open.
- Reduce redundant Rex RPC calls and skip spawning a login shell when opening, closing, or resizing the Workspaces window.

## 0.3.0

### Added

- **Save & Close** (`Ctrl+S`) saves the session and closes it, so its memory and ports are freed. **Open** rebuilds it, even after a restart. Idle shells show their old output, and `claude`, `codex` and `opencode` panes resume their own conversation. **Forget saved** throws it away.
- `workspace_save_close` and `workspace_pause` actions, and Save & Close and Pause entries in the command palette. Pause stops every process in the session where it is until you **Open** it. Saved sessions and paused processes are recorded in `~/.local/state/rex-workspaces`, or `$XDG_STATE_HOME/rex-workspaces`.
- Panes and groups take a `size`, their share of the width or height. **Save new** and **Save & Close** record the sizes you dragged.
- **Use current layout** (`Ctrl+L`) in the edit form copies a running workspace's tabs, panes and sizes from its session.
- Workspaces are read from every `.json` file under a `workspaces` folder next to `init.lua`, including subfolders up to 8 levels deep. A `files` entry that is a folder is read the same way. Files and folders whose names start with `.` are skipped.
- The Workspaces window lists running workspaces first and selects the workspace of the session you are in.
- `workspace_open` takes `select=false` to open a workspace without switching to it.

### Changed

- The Workspaces window shows only the buttons that apply to the selected workspace. **New**, **Save new** and **Filter** are on a line above them.
- **Start**, **Stop** and **Restart** each show only when they apply, so a workspace with one server down shows all three. **Open** starts the servers of a workspace that is not running.
- **Save as new** is now **Save new**.
- Keys in the window: `s` starts servers, `x` stops them, `r` restarts them, `Ctrl+S` saves and closes, `c` closes the session. In 0.2, `s` toggled between Start and Stop.

### Fixed

- `workspaces.local.json` and other `workspaces.*.json` files next to `init.lua` are read by default, as documented. Before, only `workspaces.json` was.
- **Open** in the Workspaces window switches to the session when more than one Rex app is connected, instead of failing with "no client is targeted".
- The Workspaces window no longer crashes when it is small, or when it is opened from a minimized or floating pane.
