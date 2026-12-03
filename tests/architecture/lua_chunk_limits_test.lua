-- Static architecture guard: every Lua file in the repository must compile.
-- PUC Lua and LuaJIT refuse a chunk with more than 200 active locals
-- ("main function has more than 200 local variables"), which darkens every
-- suite that transitively requires the file with a cryptic discovery
-- failure instead of a test result. Compiling (without executing) each
-- file is the exact invariant: no lexical heuristic, no false positives
-- from block-scoped layouts, and a future over-limit file fails here with
-- the compiler's own message at authoring time.

local Assert = require("tests.support.Assert")

local T = {}

local BASE = love.filesystem.getSourceBaseDirectory()

local ROOTS = {
  "libs/assets",
  "libs/codec",
  "libs/errors",
  "libs/storage",
  "libs/math",
  "libs/mons",
  "libs/items",
  "libs/content",
  "libs/battle",
  "libs/nds",
  "libs/script",
  "libs/hgss",
  "libs/ui",
  "app",
  "game",
  "romdump",
  "tests",
}

local function luaFilesUnder(root)
  local command = "find '" .. BASE .. "/" .. root .. "' -type f -name '*.lua' -print 2>/dev/null"
  local pipe = assert(io.popen(command, "r"), "cannot list " .. root .. ": io.popen unavailable")
  local prefix = BASE .. "/"
  local out = {}
  for line in pipe:lines() do
    assert(line:sub(1, #prefix) == prefix, "unexpected path outside the repository: " .. line)
    out[#out + 1] = line:sub(#prefix + 1)
  end
  pipe:close()
  assert(#out > 0, "root indexed no Lua files: " .. root)
  return out
end

local function readFile(path)
  local handle = assert(io.open(BASE .. "/" .. path, "r"), "cannot read " .. path)
  local content = handle:read("*a")
  handle:close()
  return content
end

function T.every_file_compiles_without_executing()
  local failures = {}
  local count = 0
  for _, root in ipairs(ROOTS) do
    for _, path in ipairs(luaFilesUnder(root)) do
      count = count + 1
      local chunk, err = load(readFile(path), "@" .. path)
      if chunk == nil then
        failures[#failures + 1] = path .. ": " .. tostring(err)
      end
    end
  end
  Assert.isTrue(count > 0, "the gate scanned no Lua files")
  Assert.deepEqual(failures, {}, "every Lua file must compile: " .. table.concat(failures, "\n"))
end

return { tests = T }
