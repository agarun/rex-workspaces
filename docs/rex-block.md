# Experimental Rex Block UI (`rex.block_type` + `rex.tui`)

> **Status:** Draft / MVP targeting the experimental Lua block API introduced in **Rex Server `1.1.0-preview.2`–`preview.5`**.
>
> `rex.block_type` and `rex.tui` are currently undocumented preview APIs on Rex Server 1.1.0. Stable Rex (`1.0.x`) and Rex for Mac `1.0.2` (which bundles `rex 1.0.1`) do not expose them yet, so `rex-workspaces` automatically falls back to the existing floating Rust TUI unless you opt in on a `1.1.0-preview` server.

## Why move toward a native Rex block?

Today `rex-workspaces` keeps all workspace logic in Lua (`lib/*.lua`), while the interactive window is a separate Rust/`ratatui` binary launched inside a floating `com.superlogical.terminal.shell` pane that shells out to `rex do workspace_*`.

A native Lua block (`com.agarun.rex-workspaces.list`) lets `rex-workspaces`:

- Run the workspace UI in-process inside the Rex server with no PTY, shell, or `rex do` subprocess round-trips.
- Integrate with Rex's native block features: right-click context menus (`menu(self, at)`), rebindable block keys (`rex.bind`), built-in help/key hints (`?` and `frame:hints()`), `rex config reload` preserving open blocks, and callable block methods (`rex block call`).
- Eventually drop cross-platform binary builds and remote-host binary lookup once the edit form is also migrated.

## Requirements & testing on Rex `1.1.0-preview`

The custom Lua block API lives in **Rex Server `1.1.0-preview.2`+** (tested features through `preview.5`):

- **Linux / WSL / FreeBSD Rex Server:**
  ```sh
  curl -fsSL https://pkgs.superlogical.com/rex/install.sh | sh -s -- --channel preview
  ```
- **Windows Rex Server (WinGet):**
  ```powershell
  winget install Superlogical.RexServer.Preview --source rex
  ```
- **Rex for Mac:** `Rex.app` and `Rex Server` are versioned separately. As of `Rex for Mac 1.0.2` (build `2522`), the macOS Preview channel still bundles `rex 1.0.1`. Until a macOS build bundles a `1.1.0` server (or via the Snapshot channel), test against a `1.1.0-preview` remote/Linux/WSL server.

## How to enable

In `~/.config/rex/init.lua`:

```lua
require("rex-workspaces").setup({
  ui = {
    block = true, -- opt in to the native Rex block when rex.block_type is available
  },
})
```

- When `ui.block = true` on a Rex `1.1.0-preview` server, <kbd>Cmd</kbd>+<kbd>O</kbd> / <kbd>Ctrl</kbd>+<kbd>O</kbd> opens the floating `com.agarun.rex-workspaces.list` block instead of launching the `rex-workspaces` binary.
- On Rex `1.0.x` (where `rex.block_type` / `rex.tui` are absent), `ui.block = true` is a safe no-op and the Rust TUI continues to work as before.
- Even with `ui.block = false`, on `1.1.0-preview` you can open the block directly from the command palette via **Workspaces: Open Block (Experimental)** (`workspace_block`).

## What's in this MVP

Implemented in [`lib/block.lua`](../lib/block.lua):

- Registers `com.agarun.rex-workspaces.list` via `rex.block_type` when `rex.block_type` and `rex.tui` exist.
- Workspace list sorted with running workspaces first, expanding server rows on the selected workspace.
- Subsequence filter (`/`), keyboard navigation (`j`/`k`/`↑`/`↓`/`g`/`G`), and mouse row selection (`on.mouse`).
- Direct Lua invocation of workspace verbs (`open`, `start`, `stop`, `restart`, `save_close`, `close`) with `when` guards and `hint` / `hint_priority` metadata for `frame:hints()`.
- Right-click context menu (`menu(self, at)`) showing only the actions valid for the clicked workspace.
- `new` uses `self:input` when available (falling back to the Rust editor or `workspaces.json`).
- `edit` and `capture` currently delegate to the existing Rust editor (or `$EDITOR` on `workspaces.json` when no binary is installed).

## Checklist before leaving Draft (once Rex `1.1.0` leaves preview)

Verify against the final documented `rex.block_type` / `rex.tui` API on a live `1.1.0` server:

- [ ] Confirm exact `rex.block_type` lifecycle hook names and signatures (`create(self, opts)`, `draw(self, frame)`, `key(self, event)`, `on.mouse(self, event)`, `menu(self, at)`).
- [ ] Confirm `frame` properties and methods (`frame.width`, `frame.height`, `frame:print`, `frame:hints()`, and whether `rex.tui` exposes higher-level list / text-input / theme palette helpers).
- [ ] Confirm `self:redraw()`, `self:close()`, `self:input(...)`, and `self:pick(...)` signatures and return shapes, plus how `self.session_id` / `self.block_id` are exposed.
- [ ] Confirm `menu(self, at)` return schema and `at` coordinate fields (`at.x` / `at.y`).
- [ ] Verify behavior when slow hooks or `stop_timeout` waits run inside a block method (whether the server blocks rendering or needs async/coroutine yielding).
- [ ] Test remote-host forwarding (`ctx.server ~= nil`) with floating blocks.
- [ ] Decide on the edit form strategy: port `src/editor.rs` + `src/picker.rs` to `rex.tui` widgets / `self:input` + `self:pick`, or keep `workspaces.json` + `$EDITOR` as the secondary editor.
- [ ] Once parity is reached and `1.1.0` is stable, evaluate making `ui.block = true` the default and deprecating the Rust binary.
