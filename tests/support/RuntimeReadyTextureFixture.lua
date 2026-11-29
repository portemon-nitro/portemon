-- Exact source-decoded RGBA and material alpha facts captured before texture
-- compilation moved to the producer. The source pack remains synthetic.
local Fixture = {}

local TF = require("tests.support.TextureFixtures")
local Tex0Fixture = require("tests.support.Tex0Fixture")

function Fixture.pack()
  local indexed = {}
  for index = 0, 63 do
    indexed[#indexed + 1] = index % 4
  end
  return Tex0Fixture.pack({
    textures = {
      { name = "indexed", format = 3, texel = TF.pack4(indexed) },
      { name = "direct", format = 7, texel = string.char(0x1F, 0, 0, 0):rep(64) },
      { name = "compressed", format = 5, texel = string.char(0xE4, 0, 0, 0):rep(4), plttIdx = string.rep("\0", 8) },
    },
    palettes = {
      { name = "p", palette = TF.palette({ 0x7A8A, TF.RED, TF.GREEN, TF.BLUE }) },
      { name = "alternate", palette = TF.palette({ TF.BLUE, TF.GREEN, TF.RED, TF.BLACK }) },
    },
  })
end

local function data(hex)
  return (hex:gsub("%x%x", function(pair)
    return string.char(tonumber(pair, 16))
  end))
end

local EXPECTED = {
  i = table.concat({
    "52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff",
    "52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff",
    "52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff",
    "52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff",
    "52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff52a5f7ffff0000ff00ff00ff0000ffff",
    "52a5f7ffff0000ff00ff00ff0000ffff",
  }),
  a = table.concat({
    "0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff",
    "0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff",
    "0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff",
    "0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff",
    "0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff0000ffff00ff00ffff0000ff000000ff",
    "0000ffff00ff00ffff0000ff000000ff",
  }),
  d = table.concat({
    "ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000",
    "ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000",
    "ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000",
    "ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000",
    "ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000ff00000000000000",
    "ff00000000000000ff00000000000000",
  }),
  c = table.concat({
    "52a5f7ffff0000ff00ff00ff0000000052a5f7ffff0000ff00ff00ff0000000052a5f7ff52a5f7ff52a5f7ff52a5f7ff",
    "52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff",
    "52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ffff0000ff00ff00ff00000000",
    "52a5f7ffff0000ff00ff00ff0000000052a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff",
    "52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff52a5f7ff",
    "52a5f7ff52a5f7ff52a5f7ff52a5f7ff",
  }),
  replacement = table.concat({
    "ff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ff",
    "ff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ff",
    "ff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ff",
    "ff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ff",
    "ff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ffff0000ff",
    "ff0000ffff0000ffff0000ffff0000ff",
  }),
}

local ALPHA = {
  i = { hasOpaque = true, hasZero = false, hasPartial = false },
  a = { hasOpaque = true, hasZero = false, hasPartial = false },
  d = { hasOpaque = false, hasZero = true, hasPartial = false },
  c = { hasOpaque = true, hasZero = true, hasPartial = false },
  replacement = { hasOpaque = true, hasZero = false, hasPartial = false },
}

function Fixture.expected(name)
  return data(EXPECTED[name]), ALPHA[name]
end

return Fixture
