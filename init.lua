local actions = require("rex-workspaces.lib.actions")
local block = require("rex-workspaces.lib.block")
local keys = require("rex-workspaces.lib.keys")
local options = require("rex-workspaces.lib.options")
local path = require("rex-workspaces.lib.path")
local platform = require("rex-workspaces.lib.platform")
local rex_api = require("rex-workspaces.lib.api")
local ui = require("rex-workspaces.lib.ui")

local M = {}

local MODULE_DIR = path.dirname(path.normalize((debug.getinfo(1, "S").source:gsub("^[@=]", ""))))

local FIND_JSON = [[
[ -d "$1" ] || exit 3
exec find -L "$1" -mindepth 1 -maxdepth "$2" -name '.*' -prune -o -type f -name '*.json' -print
]]

local function find_json(dir, depth)
  depth = depth or 8
  local argv = { "sh", "-c", FIND_JSON, "sh", dir, tostring(depth) }
  if platform.windows then
    argv = platform.find_json(dir, depth)
  end
  local r = rex.exec(argv, { timeout = 10 })
  if r == nil or r.code == 3 then
    return nil
  end
  local files = {}
  for line in (r.stdout or ""):gmatch("[^\r\n]+") do
    local file = path.normalize(line)
    if platform.windows then
      file = platform.within(dir, file, depth)
    end
    if file then
      files[#files + 1] = file
    end
  end
  table.sort(files)
  return files
end

local set_up = false

function M.setup(opts)
  if set_up then
    rex.log(
      "warn",
      "rex-workspaces: setup{} ran more than once, so the later call was ignored; remove the extra one from your config"
    )
    return
  end
  set_up = true
  local home = platform.home()
  local state_home = platform.state_home(home)
  local settings, unknown = options.resolve(opts, MODULE_DIR, home, find_json, state_home)
  if #unknown > 0 then
    rex.log("warn", "rex-workspaces: unknown setup options: " .. table.concat(unknown, ", "))
  end

  local api = rex_api.new(rex)
  local ui_mod = ui.new(api, rex.layout, settings, block.available(rex))
  local registry = actions.new(rex, api, ui_mod, settings)
  registry.register()
  block.register(rex, api, registry, ui_mod, settings)

  local cfg, errs = registry.load()
  for _, e in ipairs(errs) do
    rex.log("warn", "rex-workspaces: " .. e)
  end
  if settings.palette then
    registry.register_each(cfg)
  end
  keys.apply(rex, settings, cfg)
end

return M
