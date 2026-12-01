local M = {}

function M.normalize(path)
  if type(path) ~= "string" then
    return path
  end
  return (path:gsub("\\", "/"):gsub("^(%a):/", function(d)
    return d:upper() .. ":/"
  end))
end

function M.is_abs(path)
  return type(path) == "string" and (path:sub(1, 1) == "/" or path:match("^%a:/") ~= nil)
end

function M.expand(path, home)
  if type(path) ~= "string" then
    return path
  end
  path = M.normalize(path)
  if path == "~" then
    return home
  end
  return (path:gsub("^~/", function()
    return home .. "/"
  end))
end

function M.contract(path, home)
  if type(path) ~= "string" or home == "" then
    return path
  end
  path = M.normalize(path)
  if path == home then
    return "~"
  end
  local prefix = home .. "/"
  if path:sub(1, #prefix) == prefix then
    return "~/" .. path:sub(#prefix + 1)
  end
  return path
end

function M.join(dir, path)
  if path == nil or path == "" or path == "." then
    return dir
  end
  path = M.normalize(path)
  if M.is_abs(path) or dir == nil then
    return path
  end
  return (dir:gsub("/+$", "")) .. "/" .. path
end

function M.relative(path, root)
  if path == root then
    return ""
  end
  local prefix = (root:gsub("/+$", "")) .. "/"
  if path:sub(1, #prefix) == prefix then
    return path:sub(#prefix + 1)
  end
  return path
end

function M.dirname(path)
  local dir = path:gsub("/[^/]*$", "")
  return dir:match("^%a:$") and (dir .. "/") or dir
end

function M.basename(path)
  return path:match("([^/]+)/*$")
end

function M.shell_quote(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

return M
