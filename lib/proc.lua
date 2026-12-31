local path = require("rex-workspaces.lib.path")

local M = {}

M.POLL = 0.25

local SHELLS = {
  bash = true,
  zsh = true,
  fish = true,
  sh = true,
  dash = true,
  ksh = true,
  tcsh = true,
  csh = true,
  nu = true,
  elvish = true,
  xonsh = true,
  pwsh = true,
  powershell = true,
  cmd = true,
  login = true,
}

local function shell_depth(chain, child)
  for i, proc in ipairs(chain) do
    if proc.pid == child.pid then
      return child.name == "login" and i - 1 or i
    end
  end
  return nil
end

local function read(api, sid, block_id)
  local ok, p = pcall(api.process, sid, block_id)
  if not ok or p == nil or p.foreground == nil then
    return nil
  end
  local chain = { p.foreground }
  for _, a in ipairs(p.ancestors or {}) do
    chain[#chain + 1] = a
  end
  local depth = p.child and p.child.pid and shell_depth(chain, p.child)
  return p, chain, depth
end

local function program_name(p)
  local name = p and p.foreground and p.foreground.name or ""
  name = name:gsub("^%-", ""):lower():gsub("%.exe$", "")
  return name ~= "" and name or nil
end

local function busy(p, depth)
  if p == nil then
    return false
  end
  if depth then
    return depth > 1
  end
  return not SHELLS[program_name(p) or ""]
end

function M.is_busy(api, sid, block_id)
  local p, _, depth = read(api, sid, block_id)
  return busy(p, depth)
end

function M.command(api, sid, block_id)
  local p, _, depth = read(api, sid, block_id)
  if not busy(p, depth) then
    return nil, false
  end
  return p.foreground.pid and api.args(p.foreground.pid), true, program_name(p)
end

function M.pid(api, sid, block_id)
  local p, _, depth = read(api, sid, block_id)
  return busy(p, depth) and p.foreground.pid or nil
end

function M.has_process(api, sid, block_id, owner)
  if owner == nil or owner.pid == nil then
    return false
  end
  local p, chain, depth = read(api, sid, block_id)
  if not busy(p, depth) then
    return false
  end
  local limit = depth and (depth - 1) or 1
  for i = 1, limit do
    local pr = chain[i]
    if pr and pr.pid == owner.pid then
      return true
    end
  end
  return false
end

function M.interrupt(api, sid, items, timeout)
  local waiting, sent = {}, {}
  for _, it in ipairs(items) do
    if M.is_busy(api, sid, it.block_id) then
      api.write(sid, it.block_id, "\3")
      waiting[it] = true
      sent[it] = true
    end
  end
  local waited = 0
  while next(waiting) ~= nil and waited < timeout do
    api.sleep(M.POLL)
    waited = waited + M.POLL
    for it in pairs(waiting) do
      if not M.is_busy(api, sid, it.block_id) then
        waiting[it] = nil
      end
    end
  end
  return sent, waiting
end

function M.cwd(api, sid, block_id)
  local p, chain, depth = read(api, sid, block_id)
  if p == nil then
    return nil
  end
  local shell = depth and chain[depth] or p.foreground
  return path.normalize(shell.cwd or p.foreground.cwd)
end

return M
