-- Semantic input-glyph lookup: the same gameplay token resolves to the
-- artwork matching the actually observed input family. Nintendo, Xbox, and
-- synthetic sources use the printed token; PlayStation uses its positional
-- symbols; the keyboard uses its real configured aliases; pointer-only
-- contexts resolve to nothing so no invented hint is drawn.

local Assert = require("tests.support.Assert")

local T = { tests = {} }

local MANDATORY_KEYS = {
  "a",
  "b",
  "x",
  "y",
  "psCross",
  "psCircle",
  "psSquare",
  "psTriangle",
  "keyTab",
  "keyEscape",
  "keyReturn",
}

local function resolverModule()
  local ok, moduleOrError = pcall(require, "libs.hgss.src.ui.InputGlyphs")
  Assert.isTrue(ok, "the field owns one semantic input-glyph lookup: " .. tostring(moduleOrError))
  return moduleOrError
end

local function glyphSection()
  local glyphs = {
    a = { x = 0, y = 0, width = 16, height = 16 },
    b = { x = 16, y = 0, width = 16, height = 16 },
    x = { x = 32, y = 0, width = 16, height = 16 },
    y = { x = 48, y = 0, width = 16, height = 16 },
    psCross = { x = 64, y = 0, width = 16, height = 16 },
    psCircle = { x = 80, y = 0, width = 16, height = 16 },
    psSquare = { x = 96, y = 0, width = 16, height = 16 },
    psTriangle = { x = 112, y = 0, width = 16, height = 16 },
    keyTab = { x = 0, y = 16, width = 48, height = 16 },
    keyEscape = { x = 48, y = 16, width = 16, height = 16 },
    keyReturn = { x = 64, y = 16, width = 32, height = 32 },
  }
  return { asset = "inputGlyphs", glyphs = glyphs }
end

local function profileFor(family)
  return { family = family }
end

local function resolveNew(section)
  local InputGlyphs = resolverModule()
  return InputGlyphs.new(section or glyphSection())
end

function T.tests.printed_tokens_for_nintendo_xbox_and_virtual_families()
  local glyphs = resolveNew()
  for _, family in ipairs({ "nintendo", "xbox", "virtual" }) do
    local profile = profileFor(family)
    for _, token in ipairs({ "a", "b", "x", "y" }) do
      local rect = glyphs:resolve(token, profile)
      Assert.notNil(rect, family .. " " .. token .. " resolves to its printed badge")
      Assert.equal(rect.width, 16, family .. " " .. token .. " keeps the native badge width")
      Assert.equal(rect.height, 16, family .. " " .. token .. " keeps the native badge height")
      Assert.equal(rect.x, glyphSection().glyphs[token].x, family .. " " .. token .. " keeps its packed column")
    end
  end
end

function T.tests.playstation_tokens_resolve_to_positional_symbols()
  local glyphs = resolveNew()
  local profile = profileFor("playstation")
  local expected = { a = "psCross", b = "psCircle", x = "psSquare", y = "psTriangle" }
  for token, key in pairs(expected) do
    local rect = glyphs:resolve(token, profile)
    Assert.notNil(rect, "playstation " .. token .. " resolves to its positional symbol")
    Assert.deepEqual(
      { x = rect.x, y = rect.y, width = rect.width, height = rect.height },
      glyphSection().glyphs[key],
      "playstation " .. token .. " draws the " .. key .. " artwork"
    )
  end
end

function T.tests.keyboard_tokens_resolve_to_the_real_configured_aliases()
  local Bindings = require("libs.hgss.src.ui.HgssInputBindings")
  Assert.isTrue(Bindings.isActionKey("return"), "the confirm alias stays the shared authority")
  Assert.isTrue(Bindings.isCancelKey("escape"), "the cancel alias stays the shared authority")
  Assert.isTrue(Bindings.isMenuKey("tab"), "the menu alias stays the shared authority")
  local glyphs = resolveNew()
  local profile = profileFor("keyboard")
  local expected = { a = "keyReturn", b = "keyEscape", x = "keyTab" }
  for token, key in pairs(expected) do
    local rect = glyphs:resolve(token, profile)
    Assert.notNil(rect, "keyboard " .. token .. " resolves to its configured key art")
    Assert.deepEqual(
      { x = rect.x, y = rect.y, width = rect.width, height = rect.height },
      glyphSection().glyphs[key],
      "keyboard " .. token .. " draws the " .. key .. " artwork"
    )
  end
end

function T.tests.pointer_contexts_resolve_to_nothing()
  local glyphs = resolveNew()
  local profile = profileFor("pointer")
  for _, token in ipairs({ "a", "b", "x", "y" }) do
    Assert.isNil(glyphs:resolve(token, profile), "pointer " .. token .. " draws no invented hint")
  end
end

function T.tests.switching_profiles_while_alive_changes_nothing_cached()
  local glyphs = resolveNew()
  local menu = glyphs:resolve("x", profileFor("keyboard"))
  Assert.deepEqual(
    { x = menu.x, y = menu.y },
    { x = glyphSection().glyphs.keyTab.x, y = glyphSection().glyphs.keyTab.y },
    "the menu token starts on the keyboard tab art"
  )
  Assert.isNil(glyphs:resolve("x", profileFor("pointer")), "a pointer switch immediately hides the hint")
  local badge = glyphs:resolve("x", profileFor("nintendo"))
  Assert.deepEqual(
    { x = badge.x, y = badge.y, width = badge.width, height = badge.height },
    glyphSection().glyphs.x,
    "switching back resolves the printed badge from the same live lookup"
  )
end

function T.tests.unproven_bindings_without_art_resolve_to_nothing()
  local glyphs = resolveNew()
  Assert.isNil(glyphs:resolve("start", profileFor("nintendo")), "unartworked tokens stay absent, not guessed")
  Assert.isNil(glyphs:resolve("leftshoulder", profileFor("playstation")), "unartworked shoulders stay absent")
end

function T.tests.construction_rejects_sections_missing_required_art()
  local InputGlyphs = resolverModule()
  local section = glyphSection()
  section.glyphs.keyTab = nil
  local ok = pcall(function()
    InputGlyphs.new(section)
  end)
  Assert.isFalse(ok, "a section without the menu key art fails at admission, not at draw time")
end

function T.tests.construction_rejects_faces_with_the_wrong_geometry()
  local InputGlyphs = resolverModule()
  local section = glyphSection()
  section.glyphs.a = { x = 0, y = 0, width = 15, height = 16 }
  local ok = pcall(function()
    InputGlyphs.new(section)
  end)
  Assert.isFalse(ok, "a narrowed face badge fails admission instead of drawing stretched")
end

function T.tests.construction_accepts_the_compilers_trimmed_keyboard_geometry()
  local section = glyphSection()
  section.glyphs.keyTab.width = 30
  Assert.notNil(resolveNew(section), "keyboard crop geometry comes from the source glyph")
end

return { tests = T.tests }
