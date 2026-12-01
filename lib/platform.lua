local path = require("rex-workspaces.lib.path")

local M = {}

M.windows = package.config:sub(1, 1) == "\\"

M.slashes = path.normalize

function M.home()
  return M.slashes(os.getenv("HOME") or (M.windows and os.getenv("USERPROFILE")) or "")
end

function M.state_home(home)
  local dir = os.getenv("XDG_STATE_HOME")
  if (dir == nil or dir == "") and M.windows then
    dir = os.getenv("LOCALAPPDATA")
  end
  if dir == nil or dir == "" then
    return home .. "/.local/state"
  end
  return M.slashes(dir)
end

function M.ps_quote(s)
  return "'" .. tostring(s):gsub("'", "''") .. "'"
end

function M.ps_list(items)
  local out = {}
  for i, s in ipairs(items) do
    out[i] = M.ps_quote(s)
  end
  return "@(" .. table.concat(out, ",") .. ")"
end

function M.powershell(script, interactive)
  script = "[Console]::OutputEncoding = [Text.Encoding]::UTF8\n" .. script
  if interactive then
    return { "powershell.exe", "-NoProfile", "-Command", script }
  end
  return { "powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script }
end

local function windows_path(p)
  return (p:gsub("/", "\\"))
end

function M.find_json(dir, depth)
  local w = windows_path(dir)
  local list = { "dir", "/b", "/a:-d", w .. "\\*.json" }
  if depth > 1 then
    table.insert(list, 3, "/s")
  end
  local argv = { "cmd.exe", "/d", "/c", "if", "not", "exist", w .. "\\", "(", "exit", "3", ")", "else", "(" }
  for _, a in ipairs(list) do
    argv[#argv + 1] = a
  end
  argv[#argv + 1] = ")"
  return argv
end

function M.within(dir, file, depth)
  if not file:find("/", 1, true) then
    file = dir .. "/" .. file
  end
  local rel = file:sub(#dir + 2)
  local levels = select(2, rel:gsub("/", "")) + 1
  if levels > depth or ("/" .. rel):find("/%.") then
    return nil
  end
  return file
end

function M.mkdir(dir)
  return { "cmd.exe", "/d", "/c", "mkdir", windows_path(dir) }
end

function M.find_script(root, names, depth, prune, dotfiles)
  return table.concat({
    "$ErrorActionPreference = 'SilentlyContinue'",
    "$root = " .. M.ps_quote(root),
    "if (-not (Test-Path -LiteralPath $root -PathType Container)) { exit 3 }",
    "$names = " .. M.ps_list(names),
    "$prune = " .. M.ps_list(prune or {}),
    "$dot = " .. (dotfiles and "$true" or "$false"),
    "function walk($dir, $level) { foreach ($e in Get-ChildItem -LiteralPath $dir -Force) {",
    "  if (-not $dot -and $e.Name.StartsWith('.')) { continue }",
    "  $link = $e.Attributes -band [IO.FileAttributes]::ReparsePoint",
    "  if ($e.PSIsContainer) { if (-not $link -and $level -lt "
      .. tostring(depth)
      .. " -and $prune -notcontains $e.Name) { walk $e.FullName ($level + 1) } }",
    "  elseif ($names | Where-Object { $e.Name -like $_ }) { $e.FullName }",
    "} }",
    "walk $root 1",
  }, "\n")
end

return M
