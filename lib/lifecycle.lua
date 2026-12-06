local hooks = require("rex-workspaces.lib.hooks")
local layout = require("rex-workspaces.lib.layout")
local proc = require("rex-workspaces.lib.proc")
local servers = require("rex-workspaces.lib.servers")
local spec = require("rex-workspaces.lib.spec")
local stop = require("rex-workspaces.lib.stop")

local M = {}

function M.find_session(api, name, sessions)
  for _, s in ipairs(sessions or api.sessions()) do
    if s.label == name then
      return s.session_id
    end
  end
  return nil
end

local function plan(api, sid, ws)
  local missing, idle, present = {}, {}, {}
  if sid == nil then
    for _, s in ipairs(ws.servers) do
      missing[#missing + 1] = s
    end
    return missing, idle, present
  end
  present = servers.find(api, sid, ws)
  for _, s in ipairs(ws.servers) do
    local b = present[s.label]
    if b == nil then
      missing[#missing + 1] = s
    elseif not proc.is_busy(api, sid, b.block_id) then
      idle[#idle + 1] = { server = s, block_id = b.block_id }
    end
  end
  return missing, idle, present
end

local function create(api, L, ws, missing)
  local windows = layout.windows(L, ws)
  if ws.servers_in == "tab" and #missing > 0 then
    windows[#windows + 1] = { window_label = spec.SERVERS_TAB, layout = layout.panes(L, missing, "right") }
    missing = {}
  end
  return api.create_session(ws.name, windows), missing
end

local function focus_tab(api, sid, name)
  for _, w in ipairs(api.view(sid).windows or {}) do
    if w.label == name then
      api.focus_window(sid, w.window_id)
      return
    end
  end
end

function M.start(api, L, ws, opts)
  opts = opts or {}
  local sid = M.find_session(api, ws.name)
  local missing, idle, present = plan(api, sid, ws)
  local created = sid == nil
  local starting = created or #missing > 0 or #idle > 0

  if starting then
    hooks.run(api, ws, "before_start")
  end
  if created then
    sid, missing = create(api, L, ws, missing)
  end
  servers.add(api, L, sid, ws, missing, present)
  for _, it in ipairs(idle) do
    api.write(sid, it.block_id, layout.submit(it.server.cmd))
  end
  if created and ws.focus then
    focus_tab(api, sid, ws.focus)
  end
  if starting then
    hooks.run(api, ws, "after_start")
  end

  local switch = opts.select == true or (opts.select ~= false and ws.switch)
  local selected = switch and api.select(sid, opts.ctx) or false
  return { session_id = sid, created = created, started = starting, selected = selected }
end

function M.open(api, L, ws, opts)
  opts = opts or {}
  local sid = M.find_session(api, ws.name)
  local select = opts.select ~= false
  if sid == nil then
    return M.start(api, L, ws, { ctx = opts.ctx, select = select })
  end
  return { session_id = sid, created = false, started = false, selected = select and api.select(sid, opts.ctx) }
end

local function labels_of(list)
  local out = {}
  for _, t in ipairs(list) do
    out[#out + 1] = t.label
  end
  table.sort(out)
  return out
end

function M.stop(api, ws, opts)
  opts = opts or {}
  local sid = M.find_session(api, ws.name)
  if sid == nil then
    return { stopped = false, message = ws.name .. " is not open." }
  end
  hooks.run(api, ws, "before_stop")
  local r = stop.run(api, sid, ws, { panes = opts.panes ~= false })
  hooks.run(api, ws, "after_stop")
  return {
    stopped = true,
    session_id = sid,
    forced = labels_of(r.forced),
    closed = labels_of(r.closed),
    interrupted = labels_of(r.interrupted),
    kept = r.kept,
    message = stop.message(ws.name, r, ws.stop_timeout),
  }
end

function M.close(api, ws)
  local sid = M.find_session(api, ws.name)
  if sid == nil then
    return { stopped = false }
  end
  hooks.run(api, ws, "before_stop")
  local _, forced = servers.interrupt(api, sid, ws)
  api.destroy(sid)
  hooks.run(api, ws, "after_stop")
  return { stopped = true, session_id = sid, forced = forced }
end

local function program(api, sid, block)
  local ok, p = pcall(api.process, sid, block.block_id)
  local name = ok and p and p.foreground and p.foreground.name
  return name and name:gsub("^%-", ""):gsub("%.exe$", "") or block.label or "shell"
end

function M.added(api, ws, skip)
  local sid = M.find_session(api, ws.name)
  if sid == nil then
    return {}
  end
  local tabs, server_labels = {}, {}
  for _, t in ipairs(ws.tabs) do
    local labels = {}
    spec.each_pane(t.panes, function(p)
      labels[p.label] = true
    end)
    tabs[t.name] = labels
  end
  for _, s in ipairs(ws.servers) do
    server_labels[s.label] = true
  end
  if ws.servers_in == "tab" then
    tabs[spec.SERVERS_TAB] = server_labels
  end
  local out = {}
  for _, w in ipairs(api.view(sid).windows or {}) do
    local labels = tabs[w.label]
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        local known = (skip or {})[b.label]
          or (layer.kind == "floating" and server_labels[b.label])
          or (labels ~= nil and labels[b.label])
        if not known then
          out[#out + 1] = program(api, sid, b)
        end
      end
    end
  end
  return out
end

function M.restart(api, L, ws, opts)
  M.stop(api, ws, { panes = false })
  return M.start(api, L, ws, opts)
end

function M.status(api, ws, sessions)
  local sid = M.find_session(api, ws.name, sessions)
  local list = servers.status(api, sid, ws)
  local up = 0
  for _, s in ipairs(list) do
    if s.up then
      up = up + 1
    end
  end
  return {
    name = ws.name,
    root = ws.root,
    key = ws.key,
    running = sid ~= nil,
    session_id = sid,
    servers = list,
    servers_up = up,
    stops_panes = spec.stops_panes(ws),
    tabs = #ws.tabs,
  }
end

return M
