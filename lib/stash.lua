local path = require("rex-workspaces.lib.path")
local platform = require("rex-workspaces.lib.platform")
local proc = require("rex-workspaces.lib.proc")
local spec = require("rex-workspaces.lib.spec")
local state = require("rex-workspaces.lib.state")
local store = require("rex-workspaces.lib.store")

local M = {}

-- codex and opencode keep conversations in a shared background server, so a pane's
-- conversation is only known from the resume command they print when they quit.
local AGENTS = {
  claude = { continue = "--continue", exact = "--resume %s" },
  codex = { continue = "resume --last", exact = "resume %s", printed = "codex resume ([%w%-]+)" },
  opencode = { continue = "--continue", exact = "--session %s", printed = "opencode %-s (%S+)" },
}

local RESUMING = {
  ["-c"] = true,
  ["--continue"] = true,
  ["-r"] = true,
  ["--resume"] = true,
  ["-s"] = true,
  ["--session"] = true,
}

local LAYOUT = { "root", "servers_in", "servers", "focus", "tabs" }

local function program_name(program)
  local name = path.basename(path.normalize((program:gsub('^"(.*)"$', "%1"))))
  return name and name:lower():gsub("%.exe$", ""):gsub("%.cmd$", "")
end

local function agent_of(cmd)
  cmd = cmd or ""
  local program, rest = cmd:match('^("[^"]+")(.*)$')
  if program == nil then
    program, rest = cmd:match("^(%S+)(.*)$")
  end
  local name = program and program_name(program)
  if AGENTS[name] == nil then
    return nil
  end
  local first = rest:match("^%s+(%S+)")
  if first and not first:match("^%-") then
    return nil
  end
  for word in rest:gmatch("%S+") do
    if RESUMING[word] then
      return nil
    end
  end
  return name, program, rest
end

function M.resume_cmd(cmd, id)
  local name, program, rest = agent_of(cmd)
  if name == nil then
    return cmd
  end
  local how = id and AGENTS[name].exact:format(id) or AGENTS[name].continue
  return program .. " " .. how .. rest
end

local function quit(api, sid, block_id)
  for _ = 1, 3 do
    if not proc.is_busy(api, sid, block_id) then
      return
    end
    api.write(sid, block_id, "\3")
    local waited = 0
    while waited < 1 and proc.is_busy(api, sid, block_id) do
      api.sleep(proc.POLL)
      waited = waited + proc.POLL
    end
  end
end

local function last_match(text, pattern)
  local found
  for id in (text or ""):gmatch(pattern) do
    found = id
  end
  return found
end

local function shell_quote(s)
  if s:match("^[%w%-%._/]+$") then
    return s
  end
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function is_claude(cmd)
  cmd = cmd or ""
  local program = cmd:match('^("[^"]+")') or cmd:match("^(%S+)")
  return program and program_name(program) == "claude"
end

local function claude_env_dir(api, sid, block_id, cmd)
  if not (api.env and is_claude(cmd)) then
    return nil
  end
  local pid = proc.pid(api, sid, block_id)
  return pid and api.env(pid, "CLAUDE_CONFIG_DIR") or nil
end

function M.conversation(api, sid, block_id, cmd, claude_dir, may_quit)
  local name = agent_of(cmd)
  if name == "claude" then
    local pid = proc.pid(api, sid, block_id)
    local doc = pid and api.read(claude_dir .. "/sessions/" .. pid .. ".json")
    return doc and doc:match('"sessionId"%s*:%s*"([%w%-]+)"')
  elseif name and may_quit then
    quit(api, sid, block_id)
    return last_match(api.text(sid, block_id), AGENTS[name].printed)
  end
  return nil
end

local function drop_resume(cmd)
  local out = {}
  local skip = false
  for word in cmd:gmatch("%S+") do
    if skip then
      skip = false
    elseif word == "--resume" or word == "-r" then
      skip = true
    elseif word ~= "--continue" and word ~= "-c" then
      out[#out + 1] = word
    end
  end
  return table.concat(out, " ")
end

-- The command Rex itself would resume with, if cmd is the running one. ps loses its quotes, Rex doesn't.
local function recorded(api, sid, block_id, cmd)
  if platform.windows or not api.resume_records or proc.command(api, sid, block_id) ~= cmd then
    return nil
  end
  local ok, r = pcall(api.resume_records, sid, block_id)
  for _, rec in ipairs(ok and r.records or {}) do
    if rec.chosen and rec.trusted then
      local words = {}
      for i, arg in ipairs(rec.command) do
        words[i] = shell_quote(i == 1 and rec.program_path or arg)
      end
      local line = table.concat(words, " ")
      -- An agent the record would start fresh loses its conversation, so look for that instead.
      return not agent_of(line) and line or nil
    end
  end
end

function M.resume_pane(api, sid, block_id, cmd, claude_dir, may_quit)
  local env_dir = claude_env_dir(api, sid, block_id, cmd)
  local resume = recorded(api, sid, block_id, cmd)
  if not resume and (env_dir or is_claude(cmd)) then
    local id = M.conversation(api, sid, block_id, "claude", env_dir or claude_dir)
    if id and agent_of(cmd) == nil and not cmd:match('^"') then
      cmd = drop_resume(cmd)
    end
  end
  cmd = resume or M.resume_cmd(cmd, M.conversation(api, sid, block_id, cmd, env_dir or claude_dir, may_quit))
  if env_dir and env_dir ~= claude_dir and not platform.windows then
    cmd = "CLAUDE_CONFIG_DIR=" .. shell_quote(env_dir) .. " " .. cmd
  end
  return cmd
end

function M.resume_agents(api, sid, draft, claude_dir)
  local n = 0
  for _, t in ipairs(draft.spec.tabs) do
    spec.each_pane(t.panes, function(p)
      n = n + 1
      local block_id = draft.blocks[n]
      if p.cmd and block_id and proc.pid(api, sid, block_id) then
        p.cmd = M.resume_pane(api, sid, block_id, p.cmd, claude_dir, false)
      end
    end)
  end
  return draft
end

local function file(dir, ws)
  return state.file(dir, "stashed", ws)
end

function M.exists(api, dir, ws)
  return api.exists(file(dir, ws))
end

function M.read(api, dir, ws)
  return state.read(api, file(dir, ws))
end

function M.discard(api, dir, ws)
  api.remove(file(dir, ws))
end

function M.snapshot(api, sid, draft, claude_dir)
  local screens, n = {}, 0
  for _, t in ipairs(draft.spec.tabs) do
    spec.each_pane(t.panes, function(p)
      n = n + 1
      local block_id = draft.blocks[n]
      if p.cmd == nil then
        screens[tostring(n)] = not platform.windows and api.screen(sid, block_id) or nil
      else
        p.cmd = M.resume_pane(api, sid, block_id, p.cmd, claude_dir, true)
      end
    end)
  end
  for _, s in ipairs(draft.spec.servers) do
    s.cmd = M.resume_cmd(s.cmd)
  end
  return { spec = store.prune(draft.spec), screens = screens }
end

function M.write(api, dir, ws, snap)
  state.write(api, file(dir, ws), snap)
end

function M.workspace(raw, snap, name, home)
  local merged = {}
  for k, v in pairs(raw or {}) do
    merged[k] = v
  end
  for _, k in ipairs(LAYOUT) do
    merged[k] = snap.spec[k]
  end
  local ws, errs = spec.normalize(name, merged, home)
  if #errs > 0 then
    error(table.concat(errs, "\n"), 0)
  end
  return ws
end

function M.place_screens(api, dir, ws, snap)
  if platform.windows then
    return
  end
  local n = 0
  for _, t in ipairs(ws.tabs) do
    spec.each_pane(t.panes, function(p)
      n = n + 1
      local text = snap.screens and snap.screens[tostring(n)]
      if text and text ~= "" then
        local f = dir .. "/screens/" .. ws.slug .. "-" .. n .. ".vt"
        api.mkdir(path.dirname(f))
        api.write_file(f, text)
        p.replay = f
      end
    end)
  end
end

return M
