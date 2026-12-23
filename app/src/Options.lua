-- Pure command-line option parsing for the app shell. Turns the LÖVE argv into
-- a normalized options table, rejecting unknown options and stray arguments
-- with a message. It holds no state and never
-- touches love, so main.lua can dispatch and the parser can be unit tested
-- off-runtime. Once the exact --test token appears the parser defers the whole
-- argv to the test command, which owns its own argument validation.

local GameVersion = require("romdump.src.source.GameVersion")

local Options = {}

-- Usage failure exit status; the same convention as the test command's
-- Cli.EXIT_USAGE so scripts/test.sh and the game agree on "bad invocation".
Options.EXIT_USAGE = 2

Options.USAGE = "usage: love app/ [--test ...] [--dev] [--play=<game>]"

---@class LaunchOptions
---@field test boolean
---@field dev boolean
---@field play string? version id to boot into

-- argv: the array LÖVE passes to love.load.
---@param argv string[]|nil
---@return LaunchOptions|nil opts
---@return string|nil message
function Options.parse(argv)
  argv = argv or {}

  -- The test command (tests/runner/Cli.lua) accepts --test itself so the raw
  -- argv can be forwarded unchanged; it rejects everything it does not know
  -- with the usage exit status. Nothing here is validated once --test appears.
  for _, token in ipairs(argv) do
    if token == "--test" then
      return { test = true, dev = false }
    end
  end

  local opts = { test = false, dev = false }

  local i = 1
  while i <= #argv do
    local option = argv[i]
    local name, value = option:match("^--(%w+)=(.+)$")
    if option == "--dev" then
      opts.dev = true
    elseif name == "play" then
      if GameVersion.VERSIONS[value] == nil then
        return nil, "unknown game '" .. value .. "'\n" .. Options.USAGE
      end
      opts.play = value
    elseif option:sub(1, 2) == "--" then
      return nil, "unknown option '" .. option .. "'\n" .. Options.USAGE
    else
      return nil, "unexpected argument '" .. option .. "'\n" .. Options.USAGE
    end
    i = i + 1
  end

  return opts
end

return Options
