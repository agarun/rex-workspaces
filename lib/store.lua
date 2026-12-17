local config = require("rex-workspaces.lib.config")
local json = require("rex-workspaces.lib.json")
local path = require("rex-workspaces.lib.path")
local spec = require("rex-workspaces.lib.spec")

local M = {}

local function is_array(t)
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  return n > 0 and n == #t
end

local function prune(v)
  if v == "" then
    return nil
  end
  if type(v) ~= "table" then
    return v
  end
  local out = {}
  if is_array(v) then
    for _, x in ipairs(v) do
      out[#out + 1] = prune(x)
    end
  else
    for k, x in pairs(v) do
      out[k] = prune(x)
    end
  end
  if next(out) == nil then
    return nil
  end
  return out
end

M.prune = prune

local function read_doc(store, file)
  local text = store.read(file)
  if text == nil or not text:match("%S") then
    return { workspaces = {} }
  end
  local doc, err = store.decode(text)
  if type(doc) ~= "table" then
    error(file .. ": " .. tostring(err), 0)
  end
  if doc.workspaces == nil then
    if next(doc) ~= nil then
      error(file .. ": not a workspaces file", 0)
    end
    doc.workspaces = {}
  elseif type(doc.workspaces) ~= "table" or is_array(doc.workspaces) then
    error(file .. ": not a workspaces file", 0)
  end
  return doc
end

local function load(store)
  return config.load(store.paths, store.read, store.decode, store.home)
end

local function check_name(cfg, name, previous)
  local renaming = previous ~= nil and previous ~= name
  if (previous == nil or renaming) and cfg.raw[name] ~= nil then
    error('a workspace named "' .. name .. '" already exists', 0)
  end
  local slug = spec.slug(name)
  for _, ws in ipairs(cfg.list) do
    if ws.name ~= name and ws.name ~= previous and ws.slug == slug then
      error('"' .. name .. '" clashes with "' .. ws.name .. '"', 0)
    end
  end
end

local function is_loaded(store, file)
  for _, p in ipairs(store.paths or {}) do
    if p == file then
      return true
    end
  end
  if store.default_files and store.confdir then
    if path.dirname(file) == store.confdir and path.basename(file):match("^workspaces%..+%.json$") then
      return true
    end
  end
  for _, dir in ipairs(store.folders or {}) do
    local rel = path.relative(file, dir)
    if rel ~= "" and rel ~= file and not ("/" .. rel):find("/%.") then
      return true
    end
  end
  return false
end

local function resolve_target(store, target)
  local raw = target:match("^%s*(.-)%s*$")
  if raw == "" or raw == "~" or raw:match("[/\\]$") then
    error("file path must name a .json file, not a folder", 0)
  end
  local base = store.workspaces_dir or path.dirname(store.primary)
  local file = path.join(base, path.expand(raw, store.home))
  if not file:match("%.json$") then
    file = file .. ".json"
  end
  local name = path.basename(file)
  if name == nil or name == ".json" or name:match("^%.") then
    error("file name cannot start with a dot", 0)
  end
  if store.folders ~= nil and not is_loaded(store, file) then
    local hint = store.workspaces_dir or store.primary
    error(
      file .. " is not in a loaded workspaces folder; save under " .. hint .. " or add it to setup{ folders = ... }",
      0
    )
  end
  return file
end

function M.save(store, name, raw, previous, target)
  local cleaned = prune(raw) or {}
  local _, errs = spec.normalize(name, cleaned, store.home)
  if #errs > 0 then
    error(table.concat(errs, "\n"), 0)
  end
  local cfg = load(store)
  check_name(cfg, name, previous)
  local file
  if previous == nil and type(target) == "string" and target:match("%S") then
    file = resolve_target(store, target)
    if store.mkdir then
      store.mkdir(path.dirname(file))
    end
  else
    file = cfg.origin[previous or name] or store.primary
  end
  local doc = read_doc(store, file)
  if previous == nil and doc.workspaces[name] ~= nil then
    error('a workspace named "' .. name .. '" already exists in ' .. file, 0)
  end
  if previous ~= nil then
    doc.workspaces[previous] = nil
  end
  doc.workspaces[name] = cleaned
  store.write(file, json.encode(doc))
  return { name = name, file = file }
end

function M.remove(store, name)
  local file = load(store).origin[name]
  if file == nil then
    error('no workspace named "' .. tostring(name) .. '"', 0)
  end
  local doc = read_doc(store, file)
  doc.workspaces[name] = nil
  store.write(file, json.encode(doc))
  return { name = name, file = file }
end

return M
