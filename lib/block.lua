local path = require("rex-workspaces.lib.path")

local M = {}

M.FLAVOR = "com.agarun.rex-workspaces.list"
M.TITLE = "Workspaces"
M.DESCRIPTION = "Manage Rex workspaces (experimental Rex 1.1.0-preview Lua block)."

function M.available(rex_env)
  return type(rex_env) == "table" and type(rex_env.block_type) == "function" and type(rex_env.tui) == "table"
end

function M.matches(name, query)
  if query == nil or query == "" then
    return true
  end
  local hay = tostring(name or ""):lower()
  local pos = 1
  for ch in tostring(query):lower():gmatch("%S") do
    local found = hay:find(ch, pos, true)
    if found == nil then
      return false
    end
    pos = found + 1
  end
  return true
end

function M.sort(workspaces)
  local running, rest = {}, {}
  for _, ws in ipairs(workspaces or {}) do
    if ws.running then
      running[#running + 1] = ws
    else
      rest[#rest + 1] = ws
    end
  end
  for _, ws in ipairs(rest) do
    running[#running + 1] = ws
  end
  return running
end

function M.visible(workspaces, query)
  local out = {}
  for _, ws in ipairs(workspaces or {}) do
    if M.matches(ws.name, query) then
      out[#out + 1] = ws
    end
  end
  return out
end

function M.status_label(ws)
  local servers = ws.servers or {}
  local total = #servers
  local up = ws.servers_up or 0
  if ws.saved then
    return "◌", "saved", "muted"
  end
  if not ws.running then
    return "○", "stopped", "faint"
  end
  if ws.paused then
    return "●", "paused", "accent"
  end
  if total == 0 then
    return "●", "open", "success"
  end
  local tone = up == total and "success" or "warning"
  return "●", string.format("%d of %d running", up, total), tone
end

function M.available_verbs(ws)
  if ws == nil then
    return {}
  end
  local servers = ws.servers or {}
  local total = #servers
  local up = ws.servers_up or 0
  if ws.saved then
    return { open = true, close = true }
  end
  if not ws.running then
    return { open = true, start = total > 0 }
  end
  if ws.paused then
    return { open = true, close = true }
  end
  return {
    open = true,
    start = up < total,
    stop = up > 0 or ws.stops_panes == true,
    restart = up > 0,
    save_close = true,
    close = true,
  }
end

local function clip(text, max_width)
  if max_width == nil or max_width <= 0 then
    return ""
  end
  if #text <= max_width then
    return text
  end
  if max_width <= 1 then
    return text:sub(1, max_width)
  end
  return text:sub(1, max_width - 1) .. "…"
end

local function style_text(styles, name, text)
  local fn = styles and styles[name]
  if type(fn) == "function" then
    return fn(text)
  end
  return text
end

local function item_height(ws, selected)
  local servers = ws.servers or {}
  if selected and #servers > 0 then
    return 1 + #servers
  end
  return 1
end

local function ensure_visible(state, visible, body_height)
  if #visible == 0 then
    state.selected = 0
    state.scroll = 1
    return
  end
  if state.selected < 1 then
    state.selected = 1
  elseif state.selected > #visible then
    state.selected = #visible
  end
  local scroll = math.max(1, math.min(state.scroll or 1, state.selected))
  while scroll < state.selected do
    local used = 0
    for i = scroll, state.selected do
      used = used + item_height(visible[i], i == state.selected)
    end
    if used <= body_height then
      break
    end
    scroll = scroll + 1
  end
  state.scroll = scroll
end

function M.render(state, frame, styles)
  local width = math.max(1, frame.width or 80)
  local height = math.max(1, frame.height or 24)
  local visible = M.visible(state.workspaces, state.filter)
  local body_top = 2
  local status_y = math.max(body_top, height - 2)
  local hints_y = height - 1
  local body_height = math.max(1, status_y - body_top)

  ensure_visible(state, visible, body_height)
  state.row_map = {}

  local header = string.format(" %s (%d)", M.TITLE, #visible)
  if state.filtering then
    header = header .. "  /" .. (state.filter or "") .. "_"
  elseif state.filter and state.filter ~= "" then
    header = header .. "  /" .. state.filter
  end
  frame:print(0, 0, style_text(styles, "title", clip(header, width)))

  if state.errors and #state.errors > 0 then
    frame:print(0, 1, style_text(styles, "warning", clip(" ! " .. state.errors[1], width)))
  else
    frame:print(0, 1, style_text(styles, "faint", clip(string.rep("─", width), width)))
  end

  if #visible == 0 then
    local empty = (state.filter and state.filter ~= "") and (' No workspaces matching "' .. state.filter .. '".')
      or " No workspaces configured yet. Press n to add one."
    frame:print(0, body_top, style_text(styles, "muted", clip(empty, width)))
  else
    local y = body_top
    for i = state.scroll, #visible do
      if y >= status_y then
        break
      end
      local ws = visible[i]
      local selected = i == state.selected
      local dot, label, tone = M.status_label(ws)
      local prefix = selected and " ▸ " or "   "
      local root = ws.spec and ws.spec.root or ws.root
      local root_text = root and ("  " .. path.contract(root, state.home or "")) or ""
      local summary = string.format("%s%s %s  %s%s", prefix, dot, ws.name or "?", label, root_text)
      local line_style = selected and "selected" or tone
      frame:print(0, y, style_text(styles, line_style, clip(summary, width)))
      state.row_map[y] = i
      y = y + 1

      if selected and ws.servers and #ws.servers > 0 then
        for _, srv in ipairs(ws.servers) do
          if y >= status_y then
            break
          end
          local srv_dot = srv.running and "●" or "○"
          local wt = (srv.worktree and srv.worktree ~= "" and srv.worktree ~= "main") and (" [" .. srv.worktree .. "]")
            or ""
          local srv_line = string.format("     %s %s%s", srv_dot, srv.label or srv.cmd or "server", wt)
          frame:print(0, y, style_text(styles, srv.running and "success" or "muted", clip(srv_line, width)))
          state.row_map[y] = i
          y = y + 1
        end
      end
    end
  end

  if state.status and state.status ~= "" and status_y < hints_y then
    frame:print(0, status_y, style_text(styles, state.status_tone or "muted", clip(" " .. state.status, width)))
  end

  if type(frame.hints) == "function" then
    frame:hints()
  else
    local fallback = " enter open  s start  x stop  r restart  ctrl+s save&close  c close  e edit  / filter  q close"
    frame:print(0, hints_y, style_text(styles, "faint", clip(fallback, width)))
  end
end

local function build_styles(tui)
  if type(tui) ~= "table" or type(tui.style) ~= "function" then
    return {}
  end
  local function make(spec)
    local ok, s = pcall(tui.style, spec)
    return ok and s or nil
  end
  return {
    title = make({ bold = true }),
    selected = make({ fg = "#7aa2f7", bold = true }),
    accent = make({ fg = "#7aa2f7" }),
    success = make({ fg = "#6fc28b" }),
    warning = make({ fg = "#e0af68" }),
    danger = make({ fg = "#f7768e" }),
    muted = make({ fg = "#8b92a8" }),
    faint = make({ fg = "#565f89" }),
  }
end

local function selected_workspace(state)
  local visible = M.visible(state.workspaces, state.filter)
  if state.selected >= 1 and state.selected <= #visible then
    return visible[state.selected]
  end
  return nil
end

local function redraw(block_self)
  if type(block_self.redraw) == "function" then
    block_self:redraw()
  end
end

local function close_self(block_self, api)
  if type(block_self.close) == "function" then
    block_self:close()
    return true
  end
  local sid = block_self.session_id or (block_self.state and block_self.state.origin_session_id)
  if sid and block_self.block_id and api and api.close_block then
    pcall(api.close_block, sid, block_self.block_id)
    return true
  end
  return false
end

function M.register(rex_env, api, actions, ui, settings)
  if not M.available(rex_env) then
    return false
  end

  local styles = build_styles(rex_env.tui)

  local function ctx_for(block_self)
    local st = block_self.state or {}
    return {
      session_id = st.origin_session_id or block_self.session_id,
      block_id = block_self.block_id,
    }
  end

  local function refresh(block_self, keep_selection)
    local st = block_self.state
    local prev_name = keep_selection and (selected_workspace(st) or {}).name or nil
    local ok, data = pcall(actions.list, ctx_for(block_self))
    if not ok then
      st.status = tostring(data)
      st.status_tone = "danger"
      redraw(block_self)
      return { error = st.status }
    end
    st.workspaces = M.sort(data.workspaces or {})
    st.errors = data.errors or {}
    st.home = data.home or settings.home
    local visible = M.visible(st.workspaces, st.filter)
    local picked = nil
    if prev_name then
      for i, ws in ipairs(visible) do
        if ws.name == prev_name then
          picked = i
          break
        end
      end
    elseif st.origin_session_id then
      for i, ws in ipairs(visible) do
        if ws.session_id == st.origin_session_id then
          picked = i
          break
        end
      end
    end
    st.selected = picked or (#visible > 0 and math.min(math.max(st.selected or 1, 1), #visible) or 0)
    redraw(block_self)
    return { count = #st.workspaces }
  end

  local function run_verb(block_self, verb, extra)
    local st = block_self.state
    local ws = selected_workspace(st)
    if ws == nil then
      return { error = "no workspace selected" }
    end
    local args = { name = ws.name }
    if verb ~= "open" then
      args.select = false
    end
    for k, v in pairs(extra or {}) do
      args[k] = v
    end
    local ok, res = pcall(actions.run_verb, verb, ws.name, ctx_for(block_self), args)
    if not ok then
      st.status = tostring(res)
      st.status_tone = "danger"
      redraw(block_self)
      return { error = st.status }
    end
    st.status = type(res) == "table" and res.message or (verb .. " " .. ws.name)
    st.status_tone = "success"
    if verb == "open" and st.floating then
      close_self(block_self, api)
      return res
    end
    refresh(block_self, true)
    return res
  end

  local function can_run(verb, reason)
    return function(block_self)
      local ws = selected_workspace(block_self.state or {})
      if ws == nil then
        return false, "no workspace selected"
      end
      if not M.available_verbs(ws)[verb] then
        return false, reason
      end
      return true
    end
  end

  rex_env.block_type({
    name = M.FLAVOR,
    title = M.TITLE,
    description = M.DESCRIPTION,

    create = function(block_self, opts)
      opts = opts or {}
      block_self.state = {
        workspaces = {},
        errors = {},
        home = settings.home,
        selected = 1,
        scroll = 1,
        filter = "",
        filtering = false,
        status = nil,
        status_tone = "muted",
        row_map = {},
        origin_session_id = opts.session_id,
        origin_cwd = opts.cwd,
        floating = opts.floating == true,
      }
      refresh(block_self, false)
    end,

    draw = function(block_self, frame)
      if block_self.state == nil then
        block_self.state = { workspaces = {}, errors = {}, home = settings.home, selected = 1, scroll = 1 }
      end
      M.render(block_self.state, frame, styles)
    end,

    key = function(block_self, event)
      local st = block_self.state
      local key = event and event.key or nil
      if key == nil then
        return
      end
      if st.filtering then
        if key == "escape" then
          st.filtering = false
          st.filter = ""
          st.selected = 1
          redraw(block_self)
        elseif key == "enter" then
          st.filtering = false
          redraw(block_self)
        elseif key == "backspace" then
          st.filter = st.filter:sub(1, math.max(0, #st.filter - 1))
          st.selected = 1
          redraw(block_self)
        elseif type(key) == "string" and #key == 1 then
          st.filter = (st.filter or "") .. key
          st.selected = 1
          redraw(block_self)
        end
        return
      end

      local visible = M.visible(st.workspaces, st.filter)
      if key == "down" or key == "j" then
        if #visible > 0 then
          st.selected = math.min(#visible, (st.selected or 1) + 1)
          redraw(block_self)
        end
      elseif key == "up" or key == "k" then
        if #visible > 0 then
          st.selected = math.max(1, (st.selected or 1) - 1)
          redraw(block_self)
        end
      elseif key == "home" or key == "g" then
        if #visible > 0 then
          st.selected = 1
          redraw(block_self)
        end
      elseif key == "end" or key == "G" then
        if #visible > 0 then
          st.selected = #visible
          redraw(block_self)
        end
      elseif key == "escape" then
        if st.filter and st.filter ~= "" then
          st.filter = ""
          st.selected = 1
          redraw(block_self)
        elseif st.floating then
          close_self(block_self, api)
        end
      end
    end,

    on = {
      mouse = function(block_self, event)
        if event == nil or (event.kind ~= "press" and event.kind ~= "click") then
          return
        end
        local st = block_self.state
        local idx = st and st.row_map and st.row_map[event.y]
        if idx then
          st.selected = idx
          redraw(block_self)
        end
      end,
    },

    menu = function(block_self, at)
      local st = block_self.state or {}
      local idx = at and st.row_map and st.row_map[at.y]
      if idx then
        st.selected = idx
      end
      local ws = selected_workspace(st)
      if ws == nil then
        return { { label = "Refresh", method = "refresh" } }
      end
      local verbs = M.available_verbs(ws)
      local items = { { label = "Open " .. ws.name, method = "open" } }
      if verbs.start then
        items[#items + 1] = { label = "Start Servers", method = "start" }
      end
      if verbs.stop then
        items[#items + 1] = { label = "Stop", method = "stop" }
      end
      if verbs.restart then
        items[#items + 1] = { label = "Restart Servers", method = "restart" }
      end
      if verbs.save_close then
        items[#items + 1] = { label = "Save & Close", method = "save_close" }
      end
      if verbs.close then
        items[#items + 1] = { label = ws.saved and "Forget Saved" or "Close", method = "close" }
      end
      items[#items + 1] = { label = "Edit…", method = "edit" }
      items[#items + 1] = { label = "Refresh", method = "refresh" }
      return items
    end,

    methods = {
      open = {
        title = "Open Workspace",
        description = "Switch to the selected workspace, starting or resuming it if needed.",
        keys = "enter",
        hint = "open",
        hint_priority = 100,
        when = can_run("open", "no workspace selected"),
        run = function(block_self)
          return run_verb(block_self, "open")
        end,
      },
      start = {
        title = "Start Servers",
        description = "Start any stopped servers for the selected workspace.",
        keys = "s",
        hint = "start",
        hint_priority = 90,
        when = can_run("start", "all servers are already running"),
        run = function(block_self)
          return run_verb(block_self, "start")
        end,
      },
      stop = {
        title = "Stop Workspace",
        description = "Stop servers (and configured panes) for the selected workspace.",
        keys = "x",
        hint = "stop",
        hint_priority = 80,
        when = can_run("stop", "nothing running to stop"),
        run = function(block_self)
          return run_verb(block_self, "stop")
        end,
      },
      restart = {
        title = "Restart Servers",
        description = "Restart running servers for the selected workspace.",
        keys = "r",
        hint = "restart",
        hint_priority = 70,
        when = can_run("restart", "no servers are running"),
        run = function(block_self)
          return run_verb(block_self, "restart")
        end,
      },
      save_close = {
        title = "Save & Close",
        description = "Snapshot the workspace session and close it.",
        keys = "ctrl+s",
        hint = "save&close",
        hint_priority = 60,
        when = can_run("save_close", "workspace is not running"),
        run = function(block_self)
          return run_verb(block_self, "save_close")
        end,
      },
      close = {
        title = "Close Workspace",
        description = "Close the workspace session or forget a saved session.",
        keys = "c",
        hint = "close",
        hint_priority = 50,
        when = can_run("close", "workspace is already stopped"),
        run = function(block_self)
          return run_verb(block_self, "close")
        end,
      },
      edit = {
        title = "Edit Workspace",
        description = "Open the workspace editor (falls back to the Rust UI or workspaces.json).",
        keys = "e",
        hint = "edit",
        hint_priority = 40,
        when = can_run("open", "no workspace selected"),
        run = function(block_self)
          local ws = selected_workspace(block_self.state or {})
          local ctx = ctx_for(block_self)
          if ws == nil or ctx.session_id == nil then
            return { file = settings.primary }
          end
          if not ui.show(ctx, { "edit", ws.name }, nil, actions.list_rows()) then
            ui.edit_file(ctx, ws.file or settings.primary)
          end
          return { editing = ws.name }
        end,
      },
      new = {
        title = "New Workspace",
        description = "Add a workspace for a folder.",
        keys = "n",
        hint = "new",
        hint_priority = 30,
        run = function(block_self)
          local st = block_self.state or {}
          local ctx = ctx_for(block_self)
          if type(block_self.input) == "function" then
            local root = block_self:input({
              title = "New workspace folder",
              placeholder = "~/Projects/my-app",
              value = st.origin_cwd and path.contract(st.origin_cwd, st.home or settings.home) or "",
            })
            if root == nil or root == "" then
              return { cancelled = true }
            end
            local ok, saved = pcall(actions.add, ctx, { root = root, edit = false })
            if not ok then
              st.status = tostring(saved)
              st.status_tone = "danger"
              redraw(block_self)
              return { error = st.status }
            end
            st.status = "Added workspace from " .. root
            st.status_tone = "success"
            refresh(block_self, false)
            return saved
          end
          if ctx.session_id and not ui.show(ctx, { "new" }, st.origin_cwd, actions.list_rows()) then
            ui.edit_file(ctx, settings.primary)
          end
          return { opened = true }
        end,
      },
      capture = {
        title = "Save Current Session",
        description = "Capture the current session as a new workspace.",
        keys = "w",
        hint = "save new",
        hint_priority = 25,
        run = function(block_self)
          local ctx = ctx_for(block_self)
          if ctx.session_id == nil then
            return { error = "no session focused" }
          end
          if not ui.show(ctx, { "capture", ctx.session_id }, nil, actions.list_rows()) then
            local ok, saved = pcall(actions.capture, ctx, { session = ctx.session_id })
            if not ok then
              block_self.state.status = tostring(saved)
              block_self.state.status_tone = "danger"
              redraw(block_self)
              return { error = block_self.state.status }
            end
            block_self.state.status = "Saved session to " .. tostring(saved.file or settings.primary)
            block_self.state.status_tone = "success"
            refresh(block_self, false)
            return saved
          end
          return { shown = true }
        end,
      },
      filter = {
        title = "Filter Workspaces",
        description = "Filter the workspace list by name.",
        keys = "/",
        hint = "filter",
        hint_priority = 20,
        run = function(block_self)
          block_self.state.filtering = true
          redraw(block_self)
          return { filtering = true }
        end,
      },
      refresh = {
        title = "Refresh",
        description = "Reload workspace definitions and running session state.",
        keys = "R",
        hint = "refresh",
        hint_priority = 15,
        run = function(block_self)
          return refresh(block_self, true)
        end,
      },
      close_ui = {
        title = "Close Window",
        description = "Close the Workspaces block.",
        keys = "q",
        hint = "quit",
        hint_priority = 10,
        run = function(block_self)
          return { closed = close_self(block_self, api) }
        end,
      },
    },
  })

  return true
end

return M
