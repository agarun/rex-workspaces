local block = require("rex-workspaces.lib.block")
local layout = require("rex-workspaces.lib.layout")
local platform = require("rex-workspaces.lib.platform")

local M = {}

M.LABEL = "Workspaces"
M.EDIT_LABEL = "Edit workspaces"
M.BIN = "rex-workspaces"
M.INSTALL_URL = "https://raw.githubusercontent.com/agarun/rex-workspaces/main/install.sh"

local LAUNCH = ([[
local_bin=$1; client=$2; session=$3; shift 3
[ -n "$client" ] && export REX_CLIENT="$client"
[ -n "$session" ] && export REX_SESSION="$session"
home_bin="${REX_WORKSPACES_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/rex-workspaces}/bin/rex-workspaces"
for bin in "$local_bin" "$home_bin"; do
  [ -x "$bin" ] && exec "$bin" "$@"
done
command -v rex-workspaces >/dev/null && exec rex-workspaces "$@"
printf 'rex-workspaces is not installed on this host.\nInstall it here with:\n'
printf '  curl -fsSL @URL@ | sh\n\nPress Enter to close.'
read -r _
]]):gsub("@URL@", M.INSTALL_URL)

function M.new(api, L, settings, block_available)
  local ui = {}
  local found

  function ui.bin()
    if found ~= nil then
      return found or nil
    end
    local exe = platform.windows and (M.BIN .. ".exe") or M.BIN
    local candidates = {
      settings.module_dir .. "/bin/" .. exe,
      settings.module_dir .. "/target/release/" .. exe,
    }
    if settings.ui.bin then
      table.insert(candidates, 1, settings.ui.bin)
    end
    for _, candidate in ipairs(candidates) do
      if api.exists(candidate) then
        found = candidate
        return found
      end
    end
    if platform.windows then
      found = api.which(exe) or false
    else
      local r = api.sh("command -v " .. M.BIN, { timeout = 5 })
      found = r.ok and (r.stdout or ""):match("[^\n]+") or false
    end
    return found or nil
  end

  local function window_size(sid, block_id, view)
    local size = block_id and api.term_size(sid, block_id)
    if not (size and size.columns and size.rows) then
      return nil
    end
    local w, h = layout.block_share(view or api.view(sid), block_id)
    if not w or w <= 0 or h <= 0 then
      return nil
    end
    return size.columns / w, size.rows / h
  end

  local function bounds(ctx, rows, view)
    if settings.ui.bounds then
      return settings.ui.bounds
    end
    view = view or api.view(ctx.session_id)
    local tiled = ctx.block_id and layout.tiled_block(view, ctx.block_id)
    local cols, lines = window_size(ctx.session_id, tiled, view)
    if cols == nil then
      return layout.DEFAULT_UI_BOUNDS
    end
    return layout.fit(cols, lines, rows)
  end

  function ui.float(ctx, label, command, cwd, at)
    local block_node = L.block({
      flavor = layout.SHELL,
      label = label,
      options = { shell = "none", command = command, cwd = cwd },
    })
    return api.new_layer(ctx.session_id, nil, block_node, at, true)
  end

  function ui.float_block(ctx, label, flavor, options, at)
    local block_node = L.block({
      flavor = flavor,
      label = label,
      options = options or {},
    })
    return api.new_layer(ctx.session_id, nil, block_node, at, true)
  end

  function ui.show_block(ctx, cwd, rows, view)
    if not block_available or ctx.session_id == nil then
      return false
    end
    view = view or api.view(ctx.session_id)
    local layer = ui.open_layer(ctx.session_id, view)
    if layer then
      api.close_layer(ctx.session_id, layer)
    end
    local opts = {
      session_id = ctx.session_id,
      cwd = cwd or settings.home,
      floating = true,
    }
    ui.float_block(ctx, M.LABEL, block.FLAVOR, opts, bounds(ctx, rows or 0, view))
    return true
  end

  function ui.open_layer(sid, view)
    for _, w in ipairs((view or api.view(sid)).windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        local b = (layer.blocks or {})[1]
        if layer.kind == "floating" and b and b.label == M.LABEL then
          return layer.layer_id, layer.bounds or {}
        end
      end
    end
    return nil
  end

  function ui.show(ctx, args, cwd, rows, view)
    local remote = ctx.server ~= nil
    if (args == nil or #args == 0) and not remote and settings.ui.block and block_available then
      return ui.show_block(ctx, cwd, rows, view)
    end
    local bin = remote and "" or ui.bin()
    if bin == nil or ctx.session_id == nil then
      return false
    end
    view = view or api.view(ctx.session_id)
    local layer = ui.open_layer(ctx.session_id, view)
    if layer then
      api.close_layer(ctx.session_id, layer)
    end
    local client = api.calling_app(ctx) or ""
    local command
    if platform.windows and not remote then
      command = { bin }
      if client ~= "" then
        command[#command + 1] = "--client"
        command[#command + 1] = client
      end
      if ctx.session_id and ctx.session_id ~= "" then
        command[#command + 1] = "--session"
        command[#command + 1] = ctx.session_id
      end
    else
      command = { "/bin/sh", "-c", LAUNCH, "sh", bin, client, ctx.session_id or "" }
    end
    for _, a in ipairs(args or {}) do
      command[#command + 1] = a
    end
    local sub = (args or {})[1]
    if sub == "edit" or sub == "new" or sub == "capture" then
      rows = layout.EDIT_ROWS
    end
    ui.float(ctx, M.LABEL, command, cwd or settings.home, bounds(ctx, rows or 0, view))
    return true
  end

  function ui.resize(ctx, rows)
    if settings.ui.bounds or ctx.session_id == nil then
      return
    end
    local view = api.view(ctx.session_id)
    local layer, current = ui.open_layer(ctx.session_id, view)
    if layer == nil then
      return
    end
    local tiled = layout.tiled_block(view, layer)
    local cols, lines = window_size(ctx.session_id, tiled, view)
    if cols == nil then
      return
    end
    local want = layout.fit(cols, lines, rows)
    for i = 1, 4 do
      if math.abs((current[i] or 0) - want[i]) > 1e-6 then
        api.resize_layer(ctx.session_id, layer, want)
        return { resized = true }
      end
    end
  end

  function ui.toggle(ctx, cwd, rows)
    if api.forward(ctx, "workspace_ui") then
      return
    end
    local view = ctx.session_id and api.view(ctx.session_id) or nil
    if view then
      local layer = ui.open_layer(ctx.session_id, view)
      if layer then
        api.close_layer(ctx.session_id, layer)
        return
      end
    end
    if type(cwd) == "function" then
      cwd = cwd()
    end
    if type(rows) == "function" then
      rows = rows()
    end
    if not ui.show(ctx, {}, cwd, rows, view) then
      api.open_palette(ctx)
    end
  end

  function ui.edit_file(ctx, file)
    local command = { "/bin/sh", "-c", '"${EDITOR:-vi}" "$1" && rex config reload', "sh", file }
    if platform.windows then
      command = platform.powershell(
        table.concat({
          "$f = " .. platform.ps_quote(file),
          "$e = $env:EDITOR",
          "if (-not $e) { Start-Process -Wait notepad.exe -ArgumentList ('\"{0}\"' -f $f) }",
          "elseif (Test-Path -LiteralPath $e) { & $e $f }",
          "else { Invoke-Expression ($e + ' ''' + $f.Replace('''', '''''') + '''') }",
          "if ($? -and -not $LASTEXITCODE) { rex config reload } else { Read-Host 'Press Enter to close' }",
        }, "\n"),
        true
      )
    end
    ui.float(ctx, M.EDIT_LABEL, command, settings.confdir, { 0.15, 0.1, 0.7, 0.7 })
  end

  return ui
end

return M
