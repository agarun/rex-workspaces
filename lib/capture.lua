local layout = require("rex-workspaces.lib.layout")
local path = require("rex-workspaces.lib.path")
local proc = require("rex-workspaces.lib.proc")
local servers = require("rex-workspaces.lib.servers")
local spec = require("rex-workspaces.lib.spec")

local M = {}

local function union(a, b)
  if not (a and a[4] and b and b[4]) then
    return nil
  end
  local x, y = math.min(a[1], b[1]), math.min(a[2], b[2])
  return { x, y, math.max(a[1] + a[3], b[1] + b[3]) - x, math.max(a[2] + a[4], b[2] + b[4]) - y }
end

local function set_sizes(panes, axis, rects)
  local total, sizes = 0, {}
  for i, p in ipairs(panes) do
    local r = rects[p]
    if not (r and r[axis]) then
      return
    end
    sizes[i] = r[axis]
    total = total + r[axis]
  end
  local even = true
  for i, s in ipairs(sizes) do
    sizes[i] = math.min(0.99, math.max(0.01, math.floor(s / total * 100 + 0.5) / 100))
    if math.abs(sizes[i] - 1 / #panes) > 0.02 then
      even = false
    end
  end
  for i, p in ipairs(panes) do
    p.size = not even and sizes[i] or nil
  end
end

function M.tree(node, leaf, rects)
  rects = rects or setmetatable({}, { __mode = "k" })
  if node == nil then
    return nil
  end
  if node.block_id then
    local p = leaf(node.block_id)
    if p then
      rects[p] = node.rect
    end
    return p
  end
  local s = node.split
  if s == nil then
    return nil
  end
  local dir = s.direction == "vertical" and "down" or "right"
  local out = {}
  for _, child in ipairs({ s.before, s.after }) do
    local n = M.tree(child, leaf, rects)
    if n and n.panes and n.split == dir then
      for _, x in ipairs(n.panes) do
        out[#out + 1] = x
      end
    elseif n then
      out[#out + 1] = n
    end
  end
  if #out <= 1 then
    return out[1]
  end
  local g = { split = dir, panes = out }
  local r = rects[out[1]]
  for i = 2, #out do
    r = union(r, rects[out[i]])
  end
  rects[g] = r
  set_sizes(out, dir == "down" and 4 or 3, rects)
  return g
end

local function row_cells(row)
  if row.panes == nil then
    return { row }
  end
  if row.split ~= "right" then
    return nil
  end
  for _, x in ipairs(row.panes) do
    if x.panes then
      return nil
    end
  end
  return row.panes
end

function M.grids(node)
  if node == nil or node.panes == nil then
    return node
  end
  for i, x in ipairs(node.panes) do
    node.panes[i] = M.grids(x)
  end
  if node.split ~= "down" then
    return node
  end
  local cells, sizes = {}, {}
  for i, row in ipairs(node.panes) do
    local items = row_cells(row)
    if items == nil then
      return node
    end
    for _, x in ipairs(items) do
      if x.size or row.size then
        return node
      end
      cells[#cells + 1] = x
    end
    sizes[i] = #items
  end
  if table.concat(sizes, ",") ~= table.concat(layout.grid_rows(#cells), ",") then
    return node
  end
  return { split = "grid", panes = cells }
end

local function each_leaf(nodes, fn)
  for _, n in ipairs(nodes) do
    if n.panes then
      each_leaf(n.panes, fn)
    else
      fn(n)
    end
  end
end

local function relative(cwd, roots, home)
  if cwd == nil then
    return nil
  end
  for _, root in ipairs(roots) do
    local rel = path.relative(cwd, root)
    if rel == "" then
      return nil
    end
    if rel ~= cwd then
      return rel
    end
  end
  return path.contract(cwd, home)
end

local function plural(n, one, many)
  return n == 1 and one or many:format(n)
end

local function known_servers(api, sid, ws, raw)
  local by_block, specs = {}, {}
  if ws == nil then
    return by_block, specs
  end
  local found = servers.find(api, sid, ws)
  for _, s in ipairs((raw and raw.servers) or {}) do
    local b = type(s) == "table" and found[s.label]
    if b then
      by_block[b.block_id] = true
      specs[#specs + 1] = s
    end
  end
  return by_block, specs
end

local AGENT_PROGRAMS = { claude = true, codex = true, opencode = true }

local function cmd_program(cmd)
  if type(cmd) ~= "string" then
    return nil
  end
  local rest = cmd:match("^%s*(.-)%s*$")
  while true do
    local next_rest = rest:match("^[%a_][%w_]*=%S+%s+(.+)$")
    if next_rest == nil then
      break
    end
    rest = next_rest
  end
  local first = rest:match('^"([^"]+)"') or rest:match("^(%S+)")
  local base = first and path.basename(path.normalize(first))
  return base and base:lower():gsub("%.exe$", ""):gsub("%.cmd$", "") or nil
end

local function known_panes(ws)
  local by_tab = {}
  local global, shared_global = {}, {}
  if ws then
    for _, t in ipairs(ws.tabs) do
      local list = {}
      each_leaf(t.panes, function(p)
        list[#list + 1] = p
        if global[p.label] then
          shared_global[p.label] = true
        end
        global[p.label] = p
      end)
      if by_tab[t.name] == nil then
        by_tab[t.name] = list
      else
        by_tab[t.name] = false
      end
    end
  end
  for label in pairs(shared_global) do
    global[label] = nil
  end
  return by_tab, global
end

local function unique(label, taken)
  local pick, n = label, 2
  while taken[pick] do
    pick = label .. " " .. n
    n = n + 1
  end
  taken[pick] = true
  return pick
end

function M.session(api, sid, opts)
  local view = api.view(sid)
  local name = spec.default_name(view.label or opts.label, opts.home, opts.taken)
  local ws = opts.ws
  local server_blocks, server_specs = known_servers(api, sid, ws, opts.raw)
  local known, known_global = known_panes(ws)
  local claimed = {}
  for _, w in ipairs(view.windows or {}) do
    local defs = known[w.label]
    if defs then
      for _, d in ipairs(defs) do
        claimed[d.label] = true
      end
    end
  end
  local block_of = {}
  local skip = opts.skip or {}
  local blocks, unreadable, ran, skipped = {}, 0, 0, {}
  local server_labels, floats = {}, {}
  for _, s in ipairs(server_specs) do
    server_labels[s.label] = true
  end

  for _, w in ipairs(view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        blocks[b.block_id] = b
      end
    end
  end

  local function running(block_id, fallback)
    local cmd, busy, program = proc.command(api, sid, block_id)
    if cmd == nil and AGENT_PROGRAMS[program] and cmd_program(fallback) ~= program then
      cmd = program
    end
    if cmd then
      ran = ran + 1
    elseif busy and fallback == nil then
      unreadable = unreadable + 1
    end
    return cmd
  end

  local function cwd_of(block_id)
    return api.pwd(sid, block_id) or proc.cwd(api, sid, block_id)
  end

  local leaves, global_used = {}, {}

  -- Give each stored pane def to at most one live pane. A label that appears
  -- once on each side pairs directly. When a label repeats, pair in order only
  -- if nothing in that group runs a readable command; otherwise trust what
  -- runs now, so a def is never copied onto several panes.
  local function assign(defs, use_global)
    local stored, live = {}, {}
    for _, d in ipairs(defs or {}) do
      stored[d.label] = stored[d.label] or {}
      table.insert(stored[d.label], d)
    end
    for _, p in ipairs(leaves) do
      live[p.label] = live[p.label] or {}
      table.insert(live[p.label], p)
    end
    for label, ps in pairs(live) do
      local ds = stored[label] or {}
      local gdef
      if #ds == 0 and use_global and not claimed[label] and not global_used[label] and #ps == 1 then
        gdef = known_global[label]
      end
      if #ds == 1 and #ps == 1 then
        local d = ds[1]
        ps[1].stop = d.stop
        if opts.live then
          ps[1].cmd = running(block_of[ps[1]], d.cmd) or d.cmd
        else
          ps[1].cmd = d.cmd or running(block_of[ps[1]])
        end
      elseif gdef then
        global_used[label] = true
        ps[1].stop = gdef.stop
        if opts.live then
          ps[1].cmd = running(block_of[ps[1]], gdef.cmd) or gdef.cmd
        else
          ps[1].cmd = gdef.cmd or running(block_of[ps[1]])
        end
      elseif #ds > 0 then
        local cmds, readable = {}, false
        for i = 1, #ps do
          cmds[i] = running(block_of[ps[i]], ds[i] and ds[i].cmd)
          readable = readable or cmds[i] ~= nil
        end
        if readable then
          for i = 1, #ps do
            ps[i].cmd = cmds[i]
          end
        else
          for i = 1, math.min(#ds, #ps) do
            ps[i].cmd = ds[i].cmd
            ps[i].stop = ds[i].stop
          end
        end
      else
        for i = 1, #ps do
          ps[i].cmd = running(block_of[ps[i]])
        end
      end
    end
  end

  local function leaf(block_id)
    if server_blocks[block_id] then
      return nil
    end
    local b = blocks[block_id] or {}
    local label = (b.label and b.label ~= "") and b.label or "shell"
    local p = { label = label, cwd = cwd_of(block_id) }
    block_of[p] = block_id
    leaves[#leaves + 1] = p
    return p
  end

  local function float(layer, b)
    local cmd = running(b.block_id)
    if cmd == nil then
      skipped[#skipped + 1] = b.label or "pane"
      return
    end
    local s = { label = unique(b.label or "server", server_labels), cmd = cmd, cwd = cwd_of(b.block_id) }
    if layer.state ~= "minimized" then
      s.minimized = false
    end
    if #layer.blocks == 1 then
      s.bounds = layer.bounds
    end
    floats[#floats + 1] = s
  end

  local tabs, focus = {}, nil
  for _, w in ipairs(view.windows or {}) do
    local tiled
    for _, layer in ipairs(w.layers or {}) do
      if layer.kind == "floating" then
        for _, b in ipairs(layer.blocks or {}) do
          if not server_blocks[b.block_id] and not skip[b.label] then
            float(layer, b)
          end
        end
      elseif tiled == nil then
        tiled = layer
      end
    end
    leaves = {}
    local defs = known[w.label]
    local node = tiled and M.grids(M.tree(tiled.layout, leaf))
    if node then
      assign(defs, defs == nil)
      tabs[#tabs + 1] = {
        name = w.label,
        split = node.panes and node.split or nil,
        panes = node.panes or { node },
      }
      if w.window_id == view.active_window_id and #tabs > 1 then
        focus = w.label
      end
    end
  end

  local root = opts.root
  if root == nil then
    each_leaf(tabs[1] and tabs[1].panes or {}, function(p)
      root = root or p.cwd
    end)
  end
  root = root or opts.home
  local roots = { root, api.realpath(root) }
  local pane_blocks = {}
  for _, t in ipairs(tabs) do
    each_leaf(t.panes, function(p)
      p.cwd = relative(p.cwd, roots, opts.home)
      pane_blocks[#pane_blocks + 1] = block_of[p]
    end)
  end
  for _, s in ipairs(floats) do
    s.cwd = relative(s.cwd, roots, opts.home)
    server_specs[#server_specs + 1] = s
  end

  local notes = {}
  if ran > 0 then
    notes[#notes + 1] = "Running commands were saved. They run again when the workspace starts."
  end
  if unreadable > 0 then
    notes[#notes + 1] = plural(
      unreadable,
      "1 pane runs a command that could not be read, so it opens as a shell.",
      "%d panes run commands that could not be read, so they open as shells."
    )
  end
  if #skipped > 0 then
    notes[#notes + 1] = "Skipped floating "
      .. (#skipped == 1 and "pane" or "panes")
      .. " with no running command: "
      .. table.concat(skipped, ", ")
      .. "."
  end
  if opts.taken and opts.taken[name] then
    notes[#notes + 1] = 'A workspace named "' .. name .. '" exists. Rename this one to save it.'
  end

  return {
    name = name,
    session_id = sid,
    notes = notes,
    blocks = pane_blocks,
    spec = {
      root = path.contract(root, opts.home),
      servers_in = ws and ws.servers_in ~= "float" and ws.servers_in or nil,
      servers = server_specs,
      focus = focus,
      tabs = tabs,
    },
  }
end

return M
