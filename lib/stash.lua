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
  opencode = { continue = "--continue", exact = "--session %s", printed = "opencode %-s ([%w_%-]+)" },
}

local CODEX_SUBCOMMANDS =
  { exec = true, review = true, fork = true, login = true, logout = true, mcp = true, apply = true }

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

local function split_cmd(cmd)
  cmd = cmd or ""
  local program, rest = cmd:match('^("[^"]+")(.*)$')
  if program == nil then
    program, rest = cmd:match("^(%S+)(.*)$")
  end
  if program == nil then
    return {}
  end
  local words = { program }
  for w in rest:gmatch("%S+") do
    words[#words + 1] = w
  end
  return words
end

local function agent_state(argv)
  local name = argv[1] and program_name(argv[1])
  if AGENTS[name] == nil then
    return nil
  end
  if argv[2] and not argv[2]:match("^%-") then
    return name, (name == "codex" and argv[2] == "resume") and "resuming" or "subcommand"
  end
  for i = 2, #argv do
    local w = argv[i]
    if name == "codex" then
      if w == "resume" then
        return name, "resuming"
      elseif CODEX_SUBCOMMANDS[w] then
        return name, "subcommand"
      end
    elseif RESUMING[w] or w:match("^%-%-resume=") or w:match("^%-%-session=") then
      return name, "resuming"
    end
  end
  return name, "fresh"
end

local function insert_resume(argv, name, id)
  local out = { argv[1] }
  local how = id and AGENTS[name].exact:format(id) or AGENTS[name].continue
  for word in how:gmatch("%S+") do
    out[#out + 1] = word
  end
  for i = 2, #argv do
    out[#out + 1] = argv[i]
  end
  return out
end

function M.resume_cmd(cmd, id)
  local argv = split_cmd(cmd)
  local name, kind = agent_state(argv)
  if kind ~= "fresh" then
    return cmd
  end
  local how = id and AGENTS[name].exact:format(id) or AGENTS[name].continue
  return argv[1] .. " " .. how .. cmd:sub(#argv[1] + 1)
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

local function claude_env_dir(api, sid, block_id, pid)
  if not api.env then
    return nil
  end
  pid = pid or proc.pid(api, sid, block_id)
  return pid and api.env(pid, "CLAUDE_CONFIG_DIR") or nil
end

local function claude_session(api, sid, block_id, claude_dir, pid)
  pid = pid or proc.pid(api, sid, block_id)
  local doc = pid and api.read(claude_dir .. "/sessions/" .. pid .. ".json")
  return doc and doc:match('"sessionId"%s*:%s*"([%w%-]+)"')
end

function M.conversation(api, sid, block_id, cmd, claude_dir, may_quit)
  local name, kind = agent_state(split_cmd(cmd))
  if kind ~= "fresh" then
    return nil
  end
  if name == "claude" then
    return claude_session(api, sid, block_id, claude_dir)
  elseif may_quit then
    quit(api, sid, block_id)
    return last_match(api.text(sid, block_id), AGENTS[name].printed)
  end
  return nil
end

local function drop_resume(words)
  local out, skip = {}, false
  for _, w in ipairs(words) do
    if skip and not w:match("^%-") then
      skip = false
    else
      skip = (w == "--resume" or w == "-r")
      if not skip and w ~= "--continue" and w ~= "-c" and not w:match("^%-%-resume=") then
        out[#out + 1] = w
      end
    end
  end
  return out
end

local function valid_argv(argv)
  if type(argv) ~= "table" or #argv == 0 then
    return false
  end
  for _, arg in ipairs(argv) do
    if type(arg) ~= "string" or arg:find("%c") then
      return false
    end
  end
  return true
end

local function record_claude_dir(rec)
  for _, entry in ipairs(type(rec.env) == "table" and rec.env or {}) do
    if type(entry) == "string" and not entry:find("%c") then
      local val = entry:match("^CLAUDE_CONFIG_DIR=(.+)$")
      if val then
        return val
      end
    end
  end
  return nil
end

-- The trusted record Rex itself would resume with, if cmd is the running one.
local function select_record(api, sid, block_id, cmd)
  if platform.windows or cmd == nil or not api.resume_records or proc.command(api, sid, block_id) ~= cmd then
    return nil
  end
  local ok, r = pcall(api.resume_records, sid, block_id)
  for _, rec in ipairs(ok and r and r.records or {}) do
    if rec.chosen and rec.trusted and valid_argv(rec.command) and proc.has_process(api, sid, block_id, rec.owner) then
      return rec
    end
  end
  return nil
end

function M.resume_pane(api, sid, block_id, cmd, claude_dir, may_quit)
  local rec = select_record(api, sid, block_id, cmd)
  local argv = rec and rec.command or split_cmd(cmd)
  local name, kind = agent_state(argv)
  local owner_pid = rec and rec.owner and rec.owner.pid or nil
  local env_dir = (rec and record_claude_dir(rec))
    or (name == "claude" and claude_env_dir(api, sid, block_id, owner_pid))
    or nil
  local cfg_dir = env_dir or claude_dir
  if rec then
    if name == "claude" and kind ~= "subcommand" then
      local id = claude_session(api, sid, block_id, cfg_dir, owner_pid)
      if kind == "fresh" or id then
        argv = insert_resume(drop_resume(argv), name, id)
      end
    elseif kind == "fresh" then
      argv = insert_resume(argv, name, M.conversation(api, sid, block_id, name, cfg_dir, may_quit))
    end
    local words = {}
    for i, arg in ipairs(argv) do
      words[i] = shell_quote(arg)
    end
    cmd = table.concat(words, " ")
  elseif name == "claude" and kind ~= "subcommand" then
    local id = claude_session(api, sid, block_id, cfg_dir)
    if kind == "fresh" then
      cmd = M.resume_cmd(cmd, id)
    elseif id then
      cmd = table.concat(insert_resume(drop_resume(argv), name, id), " ")
    end
  elseif kind == "fresh" then
    cmd = M.resume_cmd(cmd, M.conversation(api, sid, block_id, name, cfg_dir, may_quit))
  end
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
