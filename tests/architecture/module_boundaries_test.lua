-- Static architecture guard: enforces the application package DAG by scanning
-- literal require("...") strings across production package roots. Literal
-- scanning is sufficient because the repository requires modules by full
-- repo-relative path; this is deliberately not a general-purpose dependency
-- analyzer.

local Assert = require("tests.support.Assert")

local T = {}

local BASE = love.filesystem.getSourceBaseDirectory()

local PACKAGE_ROOTS = {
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
}

local scanned = nil

local function luaFilesUnder(root)
  -- stderr is discarded so the assertion below reports the missing root.
  local command = "find '" .. BASE .. "/" .. root .. "' -type f -name '*.lua' -print 2>/dev/null"
  local pipe = assert(io.popen(command, "r"), "cannot list " .. root .. ": io.popen unavailable")
  local prefix = BASE .. "/"
  local out = {}
  for line in pipe:lines() do
    assert(line:sub(1, #prefix) == prefix, "unexpected path outside the repository: " .. line)
    out[#out + 1] = line:sub(#prefix + 1)
  end
  pipe:close()
  assert(#out > 0, "package root indexed no Lua files: " .. root)
  return out
end

local function readFile(path)
  local handle = assert(io.open(BASE .. "/" .. path, "r"), "cannot read " .. path)
  local content = handle:read("*a")
  handle:close()
  return content
end

local function pathExists(path)
  local handle = io.open(BASE .. "/" .. path, "r")
  if handle == nil then
    return false
  end
  handle:close()
  return true
end

-- The two spellings the repository uses; anything else is a load error before
-- this test could run.
local REQUIRE_PAREN = 'require%s*%(%s*"([^"]+)"%s*%)'
local REQUIRE_BARE = 'require%s*"([^"]+)"'

local function requiredModules(content)
  local modules = {}
  for module in content:gmatch(REQUIRE_PAREN) do
    modules[#modules + 1] = module
  end
  for module in content:gmatch(REQUIRE_BARE) do
    modules[#modules + 1] = module
  end
  return modules
end

-- repo-relative file path -> list of required module names
local function scannedFiles()
  if scanned == nil then
    scanned = {}
    for _, root in ipairs(PACKAGE_ROOTS) do
      for _, file in ipairs(luaFilesUnder(root)) do
        scanned[file] = requiredModules(readFile(file))
      end
    end
  end
  return scanned
end

-- nil when there is nothing to report, so the assertion message stays
-- optional; Assert.isTrue accepts a nil message.
local function violationMessage(heading, violations)
  if #violations == 0 then
    return nil
  end
  return heading .. table.concat(violations, "\n")
end

local GOVERNED_PACKAGES = {
  "assets",
  "codec",
  "errors",
  "math",
  "mons",
  "items",
  "content",
  "battle",
  "storage",
  "nds",
  "script",
  "hgss",
  "ui",
  "game_hgss",
  "game",
  "romdump",
  "app",
}

local REPRESENTATIVE_MODULES = {
  assets = "libs.assets.src.field.FieldMessageCache",
  codec = "libs.codec.src.BinaryReader",
  errors = "libs.errors.src.Errors",
  math = "libs.math.src.FixedPoint",
  mons = "libs.mons.src.Mon",
  items = "libs.items.src.ItemCatalog",
  content = "libs.content.src.Registry",
  battle = "libs.battle.src.BattleContent",
  storage = "libs.storage.src.SaveFs",
  nds = "libs.nds.src.gx.AlphaClassifier",
  script = "libs.script.src.Runtime",
  hgss = "libs.hgss.src.field.FieldSession",
  ui = "libs.ui.src.Button",
  game = "game.src.Game",
  game_hgss = "game.hgss.src.HgssGame",
  romdump = "romdump.src.source.GameVersion",
  app = "app.src.App",
}

local PACKAGE_RULES = {
  assets = {
    sourcePrefix = "libs/assets/src/",
    scanRoot = "libs/assets",
    allowed = { assets = true, codec = true, errors = true, math = true },
  },
  codec = {
    sourcePrefix = "libs/codec/src/",
    scanRoot = "libs/codec",
    allowed = { codec = true, errors = true, math = true },
  },
  errors = { sourcePrefix = "libs/errors/src/", scanRoot = "libs/errors", allowed = { errors = true } },
  math = { sourcePrefix = "libs/math/src/", scanRoot = "libs/math", allowed = { math = true } },
  mons = {
    sourcePrefix = "libs/mons/src/",
    scanRoot = "libs/mons",
    allowed = { mons = true, items = true, content = true, assets = true, codec = true, errors = true, math = true },
  },
  items = {
    sourcePrefix = "libs/items/src/",
    scanRoot = "libs/items",
    allowed = { items = true, content = true, assets = true, codec = true, errors = true, math = true },
  },
  content = {
    sourcePrefix = "libs/content/src/",
    scanRoot = "libs/content",
    allowed = { content = true, codec = true, errors = true, math = true },
  },
  battle = {
    sourcePrefix = "libs/battle/src/",
    scanRoot = "libs/battle",
    allowed = { battle = true, content = true, mons = true, items = true, codec = true, errors = true, math = true },
  },
  storage = {
    sourcePrefix = "libs/storage/src/",
    scanRoot = "libs/storage",
    allowed = { storage = true, codec = true, errors = true, math = true },
  },
  nds = {
    sourcePrefix = "libs/nds/src/",
    scanRoot = "libs/nds",
    allowed = { nds = true, codec = true, errors = true, math = true },
  },
  script = {
    sourcePrefix = "libs/script/src/",
    scanRoot = "libs/script",
    allowed = { script = true, assets = true, codec = true, errors = true, math = true, storage = true },
  },
  hgss = {
    sourcePrefix = "libs/hgss/src/",
    scanRoot = "libs/hgss",
    allowed = {
      hgss = true,
      ui = true,
      mons = true,
      items = true,
      nds = true,
      script = true,
      assets = true,
      codec = true,
      errors = true,
      math = true,
      storage = true,
    },
  },
  ui = {
    sourcePrefix = "libs/ui/src/",
    scanRoot = "libs/ui",
    allowed = { ui = true },
  },
  game = {
    sourcePrefix = "game/src/",
    scanRoot = "game",
    allowed = { game = true, codec = true, errors = true, math = true, storage = true },
  },
  game_hgss = {
    sourcePrefix = "game/hgss/src/",
    scanRoot = "game",
    allowed = {
      game_hgss = true,
      game = true,
      hgss = true,
      battle = true,
      content = true,
      mons = true,
      items = true,
      ui = true,
      assets = true,
      script = true,
      storage = true,
      codec = true,
      errors = true,
      math = true,
    },
  },
  romdump = {
    sourcePrefix = "romdump/src/",
    scanRoot = "romdump",
    allowed = {
      romdump = true,
      nds = true,
      assets = true,
      script = true,
      storage = true,
      codec = true,
      errors = true,
      math = true,
    },
  },
  app = {
    sourcePrefix = "app/src/",
    scanRoot = "app",
    allowed = {
      app = true,
      game = true,
      game_hgss = true,
      romdump = true,
      errors = true,
      hgss = true,
      ui = true,
      storage = true,
    },
  },
}

local TARGET_PACKAGE_PREFIXES = {
  { prefix = "game.hgss.src.", packageName = "game_hgss" },
  { prefix = "libs.assets.src.", packageName = "assets" },
  { prefix = "libs.codec.src.", packageName = "codec" },
  { prefix = "libs.errors.src.", packageName = "errors" },
  { prefix = "libs.math.src.", packageName = "math" },
  { prefix = "libs.mons.src.", packageName = "mons" },
  { prefix = "libs.items.src.", packageName = "items" },
  { prefix = "libs.content.src.", packageName = "content" },
  { prefix = "libs.battle.src.", packageName = "battle" },
  { prefix = "libs.storage.src.", packageName = "storage" },
  { prefix = "libs.nds.src.", packageName = "nds" },
  { prefix = "libs.script.src.", packageName = "script" },
  { prefix = "libs.hgss.src.", packageName = "hgss" },
  { prefix = "libs.ui.src.", packageName = "ui" },
  { prefix = "game.src.", packageName = "game" },
  { prefix = "romdump.src.", packageName = "romdump" },
  { prefix = "app.src.", packageName = "app" },
}

local GOVERNED_TARGET_PREFIXES = { "libs.", "app.", "game.", "romdump." }

-- The app startup audio owner composes the concrete game audio mixer directly:
-- the forwarding HgssGame audio factory was deleted by design, so this audio
-- seam is the sanctioned composition point, not a layering exception. The
-- standalone Pokewalker route is likewise an app-owned composition point over
-- the companion screen, its offline session, and its walker state predicates.
local APP_HGSS_IMPORTS = {
  ["game.hgss.src.HgssGame"] = true,
  ["game.hgss.src.audio.GameAudio"] = true,
  ["game.hgss.src.pokewalker.PokewalkerComposition"] = true,
  ["game.hgss.src.pokewalker.PokewalkerSession"] = true,
  ["game.hgss.src.pokewalker.PokewalkerState"] = true,
}
local APP_ROMDUMP_IMPORTS = {
  ["romdump.src.source.GameVersion"] = true,
  ["romdump.src.source.RomImporter"] = true,
  ["romdump.src.source.RomArchive"] = true,
  ["romdump.src.source.RomIconRecovery"] = true,
  ["romdump.src.build.ProductionSession"] = true,
  ["romdump.src.ProducerFingerprint"] = true,
}

local ROOT_FILE_PACKAGES = {
  ["app/main.lua"] = "app",
  ["app/conf.lua"] = "app",
  ["romdump/main.lua"] = "romdump",
  ["romdump/conf.lua"] = "romdump",
}

local ROOT_FILE_ALLOWED = {
  app = { app = true, game = true, game_hgss = true, romdump = true, errors = true },
  romdump = PACKAGE_RULES.romdump.allowed,
}

local SAVEEDITOR_ALLOWED = {
  app = true,
  errors = true,
  hgss = true,
  ui = true,
  storage = true,
  assets = true,
  mons = true,
  items = true,
  script = true,
}

local function sourcePackageFor(file)
  local rootPackage = ROOT_FILE_PACKAGES[file]
  if rootPackage ~= nil then
    return rootPackage
  end
  for _, packageName in ipairs(GOVERNED_PACKAGES) do
    local rule = PACKAGE_RULES[packageName]
    if file:sub(1, #rule.sourcePrefix) == rule.sourcePrefix then
      return packageName
    end
  end
  return nil
end

local function targetPackageFor(module)
  for _, entry in ipairs(TARGET_PACKAGE_PREFIXES) do
    if module:sub(1, #entry.prefix) == entry.prefix then
      return entry.packageName
    end
  end
  for _, prefix in ipairs(GOVERNED_TARGET_PREFIXES) do
    if module:sub(1, #prefix) == prefix then
      return nil, "unknown first-party package"
    end
  end
  return nil
end

local function sortedFiles(files)
  local names = {}
  for file in pairs(files) do
    names[#names + 1] = file
  end
  table.sort(names)
  return names
end

local function appSeamViolation(module, targetPackage)
  if targetPackage == "game_hgss" and not APP_HGSS_IMPORTS[module] then
    return "app -> non-seam game_hgss import"
  end
  if targetPackage == "romdump" and not APP_ROMDUMP_IMPORTS[module] then
    return "app -> non-seam romdump import"
  end
  return nil
end

local function packageViolationsFor(files, packageName)
  local rule = assert(PACKAGE_RULES[packageName], "unknown package rule " .. packageName)
  local violations = {}
  for _, file in ipairs(sortedFiles(files)) do
    if sourcePackageFor(file) == packageName then
      local allowed = ROOT_FILE_ALLOWED[ROOT_FILE_PACKAGES[file]] or rule.allowed
      if packageName == "app" and file:sub(1, #"app/src/saveeditor/") == "app/src/saveeditor/" then
        allowed = SAVEEDITOR_ALLOWED
      end
      for _, module in ipairs(files[file]) do
        local targetPackage, reason = targetPackageFor(module)
        local editorAppViolation = packageName == "app"
          and file:sub(1, #"app/src/saveeditor/") == "app/src/saveeditor/"
          and targetPackage == "app"
          and module:sub(1, #"app.src.saveeditor.") ~= "app.src.saveeditor."
          and module ~= "app.src.ui.ProductMenuSkin"
        if editorAppViolation then
          violations[#violations + 1] = file
            .. " requires "
            .. module
            .. " (saveeditor may import only its own subtree)"
        elseif reason ~= nil then
          violations[#violations + 1] = file .. " requires " .. module .. " (" .. packageName .. " -> " .. reason .. ")"
        elseif targetPackage ~= nil and allowed[targetPackage] ~= true then
          violations[#violations + 1] = file
            .. " requires "
            .. module
            .. " ("
            .. packageName
            .. " -> "
            .. targetPackage
            .. ")"
        elseif packageName == "app" then
          local seamViolation = appSeamViolation(module, targetPackage)
          if seamViolation ~= nil then
            violations[#violations + 1] = file .. " requires " .. module .. " (" .. seamViolation .. ")"
          end
        end
      end
    end
  end
  return violations
end

local function fixtureViolations(packageName, dependency)
  local rule = PACKAGE_RULES[packageName]
  if rule == nil then
    return { "missing package rule for " .. packageName }
  end
  return packageViolationsFor({
    [rule.sourcePrefix .. "Fixture.lua"] = { dependency },
  }, packageName)
end

function T.app_is_the_interactive_root()
  Assert.isTrue(pathExists("app/main.lua"), "the interactive LÖVE root must provide app/main.lua")
  Assert.isTrue(pathExists("app/conf.lua"), "the interactive LÖVE root must provide app/conf.lua")
  Assert.isTrue(pathExists("app/src/App.lua"), "the app shell must provide app/src/App.lua")
end

function T.nds_love_renderer_has_a_concrete_owner_without_upward_imports()
  Assert.isTrue(
    pathExists("libs/nds/src/love/GxRenderer.lua"),
    "the concrete DS LÖVE renderer must be owned under libs/nds/src/love"
  )
end

function T.package_policy_matches_every_governed_pair()
  local mismatches = {}
  for _, sourcePackage in ipairs(GOVERNED_PACKAGES) do
    for _, targetPackage in ipairs(GOVERNED_PACKAGES) do
      local expectedAllowed = PACKAGE_RULES[sourcePackage].allowed[targetPackage] == true
      local actualAllowed = #fixtureViolations(sourcePackage, REPRESENTATIVE_MODULES[targetPackage]) == 0
      if actualAllowed ~= expectedAllowed then
        mismatches[#mismatches + 1] = sourcePackage
          .. " -> "
          .. targetPackage
          .. " expected "
          .. tostring(expectedAllowed)
      end
    end
  end
  Assert.isTrue(#mismatches == 0, violationMessage("package policy mismatches:\n", mismatches))
end

function T.unknown_first_party_targets_are_rejected_without_rejecting_external_modules()
  local unknownModules = {
    "libs.future.src.Experiment",
    "app.future.Experiment",
    "game.future.src.Experiment",
    "romdump.future.Experiment",
  }
  local mismatches = {}
  for _, module in ipairs(unknownModules) do
    if #fixtureViolations("assets", module) == 0 then
      mismatches[#mismatches + 1] = "unknown target was accepted: " .. module
    end
  end
  Assert.equal(
    #fixtureViolations("assets", "vendor.utility.Module"),
    0,
    "an unmanaged external module must remain outside the package DAG"
  )
  Assert.isTrue(
    #mismatches == 0,
    violationMessage("unknown first-party targets bypassed the package policy:\n", mismatches)
  )
end

function T.app_cross_package_imports_match_exact_semantic_seams()
  local fixtures = {
    { module = "game.hgss.src.HgssGame", allowed = true },
    { module = "game.hgss.src.audio.GameAudio", allowed = true },
    { module = "libs.hgss.src.save.GameSaveStore", allowed = true },
    { module = "libs.ui.src.LayoutGeometry", allowed = true },
    { module = "libs.storage.src.SaveFs", allowed = true },
    { module = "romdump.src.source.GameVersion", allowed = true },
    { module = "romdump.src.source.RomImporter", allowed = true },
    { module = "romdump.src.source.RomArchive", allowed = true },
    { module = "romdump.src.source.RomIconRecovery", allowed = true },
    { module = "romdump.src.build.ProductionSession", allowed = true },
    { module = "romdump.src.build.ProductionPlan", allowed = false },
    { module = "romdump.src.ProducerFingerprint", allowed = true },
    { module = "game.hgss.src.field.FieldRuntime", allowed = false },
    { module = "game.hgss.src.field.FieldState", allowed = false },
    { module = "romdump.src.CacheBuilder", allowed = false },
    { module = "romdump.src.source.RomSource", allowed = false },
  }
  local mismatches = {}
  for _, fixture in ipairs(fixtures) do
    local actualAllowed = #fixtureViolations("app", fixture.module) == 0
    if actualAllowed ~= fixture.allowed then
      mismatches[#mismatches + 1] = fixture.module .. " expected allowed=" .. tostring(fixture.allowed)
    end
  end
  Assert.isTrue(#mismatches == 0, violationMessage("app seam policy mismatches:\n", mismatches))
end

function T.saveeditor_imports_stay_inside_the_declared_neutral_boundary()
  local fixtures = {
    { module = "app.src.saveeditor.SaveEditorComposition", allowed = true },
    { module = "app.src.ui.ProductMenuSkin", allowed = true },
    { module = "app.src.ui.UnrelatedWidget", allowed = false },
    { module = "libs.ui.src.LayoutGeometry", allowed = true },
    { module = "libs.storage.src.RepoFs", allowed = true },
    { module = "libs.errors.src.Errors", allowed = true },
    { module = "libs.assets.src.MonCache", allowed = true },
    { module = "libs.mons.src.MonCatalog", allowed = true },
    { module = "libs.script.src.ScriptSave", allowed = true },
    { module = "app.src.App", allowed = false },
    { module = "game.src.Game", allowed = false },
    { module = "game.hgss.src.HgssGame", allowed = false },
    { module = "romdump.src.source.GameVersion", allowed = false },
    { module = "libs.items.src.ItemCatalog", allowed = true },
    { module = "libs.codec.src.BinaryReader", allowed = false },
    { module = "libs.math.src.FixedPoint", allowed = false },
  }
  local mismatches = {}
  for _, fixture in ipairs(fixtures) do
    local violations = packageViolationsFor({
      ["app/src/saveeditor/Fixture.lua"] = { fixture.module },
    }, "app")
    local actualAllowed = #violations == 0
    if actualAllowed ~= fixture.allowed then
      mismatches[#mismatches + 1] = fixture.module .. " expected allowed=" .. tostring(fixture.allowed)
    end
  end
  Assert.isTrue(#mismatches == 0, violationMessage("saveeditor import policy mismatches:\n", mismatches))
end

function T.neutral_modules_resolve_without_loading_retail_code()
  local searchers = assert(package.searchers or package.loaders, "Lua package loaders are required")
  local attempted = {}
  local function gameLoadTrap(module)
    if module:sub(1, 5) == "game." then
      attempted[#attempted + 1] = module
      return function()
        error("neutral dependency attempted to load " .. module)
      end
    end
  end
  table.insert(searchers, 1, gameLoadTrap)
  local ok, err = pcall(function()
    require("libs.storage.src.RepoFs")
    require("libs.hgss.src.save.GameSave")
    require("libs.hgss.src.save.GameSaveStore")
    require("libs.mons.src.MonCatalog")
    require("libs.items.src.ItemCatalog")
    require("libs.script.src.ScriptSave")
  end)
  table.remove(searchers, 1)
  Assert.isTrue(ok, tostring(err))
  Assert.equal(0, #attempted, "neutral dependencies must not load game modules")
end

function T.forbidden_edges_are_rejected_while_documented_seams_hold()
  local removedEngine = "libs.engine.src.Engine"
  local forbidden = {
    { source = "assets", dependency = removedEngine },
    { source = "nds", dependency = removedEngine },
    { source = "script", dependency = removedEngine },
    { source = "hgss", dependency = removedEngine },
    { source = "game", dependency = removedEngine },
    { source = "game_hgss", dependency = removedEngine },
    { source = "romdump", dependency = removedEngine },
    { source = "app", dependency = removedEngine },
    { source = "game", dependency = "libs.nds.src.gx.AlphaClassifier" },
    { source = "items", dependency = "libs.mons.src.Mon" },
    { source = "items", dependency = "libs.hgss.src.field.FieldSession" },
    { source = "items", dependency = "romdump.src.source.GameVersion" },
    { source = "assets", dependency = "libs.battle.src.BattleContent" },
    { source = "assets", dependency = "libs.content.src.ContentBuilder" },
    { source = "mons", dependency = "libs.battle.src.BattleContent" },
    { source = "items", dependency = "libs.battle.src.BattleContent" },
    { source = "content", dependency = "libs.battle.src.BattleContent" },
    { source = "content", dependency = "libs.mons.src.Mon" },
    { source = "content", dependency = "libs.assets.src.field.FieldMessageCache" },
    { source = "battle", dependency = "libs.hgss.src.field.FieldSession" },
    { source = "battle", dependency = "libs.nds.src.gx.AlphaClassifier" },
    { source = "battle", dependency = "game.src.Game" },
    { source = "battle", dependency = "romdump.src.source.GameVersion" },
    { source = "game_hgss", dependency = "libs.nds.src.gx.AlphaClassifier" },
    { source = "nds", dependency = "libs.assets.src.field.FieldMessageCache" },
    { source = "nds", dependency = "libs.script.src.Runtime" },
    { source = "nds", dependency = "libs.hgss.src.field.FieldSession" },
    { source = "nds", dependency = "game.src.Game" },
    { source = "nds", dependency = "game.hgss.src.HgssGame" },
    { source = "nds", dependency = "romdump.src.source.GameVersion" },
    { source = "script", dependency = "libs.hgss.src.field.FieldSession" },
    { source = "script", dependency = "game.src.Game" },
    { source = "script", dependency = "game.hgss.src.HgssGame" },
    { source = "script", dependency = "romdump.src.source.GameVersion" },
    { source = "romdump", dependency = "libs.hgss.src.field.FieldSession" },
    { source = "hgss", dependency = "game.src.Game" },
    { source = "hgss", dependency = "game.hgss.src.HgssGame" },
    { source = "hgss", dependency = "romdump.src.source.GameVersion" },
  }
  local permitted = {
    { source = "game_hgss", dependency = "libs.hgss.src.field.FieldSession" },
    { source = "romdump", dependency = "libs.nds.src.gx.AlphaClassifier" },
    { source = "romdump", dependency = "libs.script.src.Runtime" },
    { source = "romdump", dependency = "libs.assets.src.field.FieldMessageCache" },
    { source = "mons", dependency = "libs.content.src.Registry" },
    { source = "items", dependency = "libs.content.src.Registry" },
    { source = "battle", dependency = "libs.content.src.Registry" },
    { source = "battle", dependency = "libs.mons.src.MonCatalog" },
    { source = "battle", dependency = "libs.items.src.ItemCatalog" },
  }
  local mismatches = {}
  for _, case in ipairs(forbidden) do
    if #fixtureViolations(case.source, case.dependency) == 0 then
      mismatches[#mismatches + 1] = case.source .. " accepted forbidden dependency " .. case.dependency
    end
  end
  for _, case in ipairs(permitted) do
    if #fixtureViolations(case.source, case.dependency) ~= 0 then
      mismatches[#mismatches + 1] = case.source .. " rejected documented dependency " .. case.dependency
    end
  end
  Assert.isTrue(#mismatches == 0, violationMessage("package edge fixture mismatches:\n", mismatches))
end

function T.runnable_roots_are_classified_and_reject_forbidden_dependencies()
  local fixtures = {
    { file = "app/main.lua", packageName = "app", dependency = "libs.hgss.src.field.FieldSession" },
    { file = "app/conf.lua", packageName = "app", dependency = "libs.hgss.src.field.FieldSession" },
    { file = "romdump/main.lua", packageName = "romdump", dependency = "game.hgss.src.HgssGame" },
    { file = "romdump/conf.lua", packageName = "romdump", dependency = "game.hgss.src.HgssGame" },
  }
  local failures = {}
  for _, fixture in ipairs(fixtures) do
    if sourcePackageFor(fixture.file) ~= fixture.packageName then
      failures[#failures + 1] = fixture.file .. " was not classified as " .. fixture.packageName
    end
    local violations = packageViolationsFor({ [fixture.file] = { fixture.dependency } }, fixture.packageName)
    if #violations == 0 then
      failures[#failures + 1] = fixture.file .. " accepted forbidden dependency " .. fixture.dependency
    end
  end
  Assert.isTrue(#failures == 0, violationMessage("runnable-root policy failures:\n", failures))
end

function T.test_paths_remain_unclassified_when_scanner_roots_are_broadened()
  local testPaths = {
    "app/tests/example.lua",
    "romdump/tests/example.lua",
  }
  for _, file in ipairs(testPaths) do
    Assert.equal(nil, sourcePackageFor(file), file .. " must remain outside production package classification")
  end
end

--------------------------------------------------------------------------
-- appdiscovery is a ROM-only leaf: production files under
-- romdump/src/appdiscovery/ may never acquire curated HGSS
-- source configuration, the imported/derived-cache reader, the cache build
-- pipeline, or runtime game packages through a normal require, regardless
-- of the ordinary romdump package rule above (which otherwise permits
-- romdump -> romdump requires freely).
--------------------------------------------------------------------------

local APPDISCOVERY_PREFIX = "romdump/src/appdiscovery/"

local APPDISCOVERY_FORBIDDEN_PREFIXES = {
  "romdump.src.config.",
  "romdump.src.catalog.",
  "libs.hgss.",
  "game.",
  "app.",
}

local APPDISCOVERY_FORBIDDEN_EXACT = {
  ["romdump.src.source.RomFs"] = true,
  ["romdump.src.CacheBuilder"] = true,
}

local function appdiscoveryForbiddenReason(module)
  if APPDISCOVERY_FORBIDDEN_EXACT[module] then
    return "forbidden appdiscovery dependency"
  end
  for _, prefix in ipairs(APPDISCOVERY_FORBIDDEN_PREFIXES) do
    if module:sub(1, #prefix) == prefix then
      return "forbidden appdiscovery dependency"
    end
  end
  return nil
end

local function appdiscoveryViolations(files)
  local violations = {}
  for _, file in ipairs(sortedFiles(files)) do
    if file:sub(1, #APPDISCOVERY_PREFIX) == APPDISCOVERY_PREFIX then
      for _, module in ipairs(files[file]) do
        local reason = appdiscoveryForbiddenReason(module)
        if reason ~= nil then
          violations[#violations + 1] = file .. " requires " .. module .. " (" .. reason .. ")"
        end
      end
    end
  end
  return violations
end

function T.appdiscovery_production_graph_has_no_forbidden_import()
  local violations = appdiscoveryViolations(scannedFiles())
  table.sort(violations)
  Assert.isTrue(#violations == 0, violationMessage("appdiscovery forbidden imports:\n", violations))
end

function T.appdiscovery_forbidden_import_fixtures_are_rejected_for_every_category()
  local forbiddenFixtures = {
    "romdump.src.config.BagSources",
    "romdump.src.catalog.SomeSourceReference",
    "libs.hgss.src.field.FieldSession",
    "game.src.Game",
    "game.hgss.src.HgssGame",
    "app.src.App",
    "romdump.src.source.RomFs",
    "romdump.src.CacheBuilder",
  }
  local mismatches = {}
  for _, module in ipairs(forbiddenFixtures) do
    local violations = appdiscoveryViolations({ [APPDISCOVERY_PREFIX .. "Fixture.lua"] = { module } })
    if #violations == 0 then
      mismatches[#mismatches + 1] = "not rejected: " .. module
    end
  end

  -- The general romdump/nds/codec/errors/assets seams the leaf legitimately
  -- uses must remain unaffected by this narrower rule.
  local allowedModules = {
    "romdump.src.source.RomSource",
    "romdump.src.source.NdsRom",
    "romdump.src.source.GameVersion",
    "libs.nds.src.gx.AlphaClassifier",
    "libs.codec.src.BinaryReader",
    "libs.errors.src.Errors",
  }
  for _, module in ipairs(allowedModules) do
    local violations = appdiscoveryViolations({ [APPDISCOVERY_PREFIX .. "Fixture.lua"] = { module } })
    if #violations ~= 0 then
      mismatches[#mismatches + 1] = "wrongly rejected: " .. module
    end
  end

  -- Files outside the appdiscovery prefix are ungoverned by this rule, even
  -- when they require the same forbidden modules.
  local outside = appdiscoveryViolations({ ["romdump/src/CacheBuilder.lua"] = { "libs.hgss.src.field.FieldSession" } })
  if #outside ~= 0 then
    mismatches[#mismatches + 1] = "rule leaked outside romdump/src/appdiscovery/"
  end

  Assert.isTrue(#mismatches == 0, violationMessage("appdiscovery fixture mismatches:\n", mismatches))
end

function T.package_policy_matches_actual_production_graph()
  local violations = {}
  for _, packageName in ipairs(GOVERNED_PACKAGES) do
    for _, violation in ipairs(packageViolationsFor(scannedFiles(), packageName)) do
      violations[#violations + 1] = violation
    end
  end
  table.sort(violations)
  Assert.isTrue(#violations == 0, violationMessage("production package policy violations:\n", violations))
end

function T.scanner_configuration_covers_runtime_package_roots()
  local indexed = {}
  for _, root in ipairs(PACKAGE_ROOTS) do
    indexed[root] = true
  end
  for _, packageName in ipairs(GOVERNED_PACKAGES) do
    Assert.isTrue(
      indexed[PACKAGE_RULES[packageName].scanRoot],
      "architecture scanner omits " .. packageName .. " source root"
    )
  end
end

-- The embedded runtime is an invocation/host seam, not a library import:
-- only the process owners and the receiving preparation worker may
-- require it, injected-handle coordinators never do, and the application
-- owner is among the requirers once production runs on the native service.
function T.embedded_runtime_is_required_only_at_invocation_ownership_seams()
  local allowed = {
    ["app/src/App.lua"] = true,
    ["romdump/src/cli/Runner.lua"] = true,
    ["libs/hgss/src/presentation/asset_preparation_worker.lua"] = true,
  }
  local requirers = {}
  for file, modules in pairs(scannedFiles()) do
    for _, module in ipairs(modules) do
      if module == "portemon.runtime" and file:find("/src/", 1, true) ~= nil then
        requirers[#requirers + 1] = file
        Assert.isTrue(allowed[file], "forbidden embedded-runtime import seam: " .. file)
      end
    end
  end
  Assert.isTrue(allowed["app/src/App.lua"], "the application invocation owner is a runtime seam")
  local appRequiresRuntime = false
  for _, file in ipairs(requirers) do
    if file == "app/src/App.lua" then
      appRequiresRuntime = true
    end
  end
  Assert.isTrue(
    appRequiresRuntime,
    "the application owner creates the one native producer through the embedded runtime"
  )
end

-- No production module may require a retired producer owner: the old
-- compiler/controller/archive transport and its Lua digest tree have no
-- callable successor under their old names.
function T.no_production_module_requires_a_retired_producer_owner()
  local retired = {
    ["romdump.src.build.ArtifactJobs"] = true,
    ["romdump.src.build.ArtifactMonJobs"] = true,
    ["romdump.src.build.ArtifactBattleJobs"] = true,
    ["romdump.src.build.ArtifactState"] = true,
    ["romdump.src.build.CacheArchive"] = true,
    ["romdump.src.build.CacheControllerWorker"] = true,
    ["romdump.src.build.CompilerPool"] = true,
    ["romdump.src.build.CompilerWorker"] = true,
    ["romdump.src.build.InteractiveCacheBuild"] = true,
    ["romdump.src.build.InteractiveCacheCompletion"] = true,
    ["romdump.src.build.PreparedArtifact"] = true,
    ["romdump.src.build.SourcePlan"] = true,
    ["romdump.src.build.LogicalFieldPlan"] = true,
    ["romdump.src.source.RomImportWorker"] = true,
    ["romdump.src.DerivedCacheState"] = true,
    ["romdump.src.config.DerivedCacheVersions"] = true,
    ["libs.codec.src.Zip32"] = true,
  }
  local violations = {}
  for file, modules in pairs(scannedFiles()) do
    for _, module in ipairs(modules) do
      if
        file:find("/src/", 1, true) ~= nil
        and (retired[module] or module:sub(1, #"romdump.src.digest.") == "romdump.src.digest.")
      then
        violations[#violations + 1] = file .. " requires retired producer owner " .. module
      end
    end
  end
  table.sort(violations)
  Assert.isTrue(#violations == 0, violationMessage("retired producer owner requirements:\n", violations))
end

--------------------------------------------------------------------------
-- Permanent UI asset recipes are pure declarations: production files under
-- romdump/src/build/recipes/ may never import the disposable legacy
-- digest tree, ROM source access, or a host runtime. Those declarations
-- must survive replacement of the executor, so the boundary is structural
-- rather than a naming convention.
--------------------------------------------------------------------------

local RECIPES_PREFIX = "romdump/src/build/recipes/"

local RECIPE_FORBIDDEN_PREFIXES = {
  "romdump.src.digest.",
  "romdump.src.source.",
  "portemon.runtime.",
}

local RECIPE_FORBIDDEN_EXACT = {
  ffi = true,
  love = true,
  ["portemon.runtime"] = true,
}

local function recipeForbiddenReason(module)
  if RECIPE_FORBIDDEN_EXACT[module] then
    return "forbidden recipe dependency"
  end
  if module:sub(1, 5) == "love." then
    return "forbidden recipe dependency"
  end
  for _, prefix in ipairs(RECIPE_FORBIDDEN_PREFIXES) do
    if module:sub(1, #prefix) == prefix then
      return "forbidden recipe dependency"
    end
  end
  return nil
end

local function moduleFilePath(module)
  return (module:gsub("%.", "/") .. ".lua")
end

-- Every pure recipe discovered under the recipes prefix, plus its
-- transitive first-party dependency closure: a recipe may not reach
-- the disposable producer, source access, or a host runtime directly
-- or through a config/helper intermediate. Discovery is structural
-- (any file under the prefix), never a list of today's witnesses,
-- and the visited set keeps the walk finite on cyclic imports.
local function recipeViolations(files)
  local violations = {}
  local visited = {}
  local queue = {}
  for _, file in ipairs(sortedFiles(files)) do
    if file:sub(1, #RECIPES_PREFIX) == RECIPES_PREFIX then
      queue[#queue + 1] = file
    end
  end
  local head = 1
  while head <= #queue do
    local file = queue[head]
    head = head + 1
    if visited[file] ~= true then
      visited[file] = true
      for _, module in ipairs(files[file] or {}) do
        local reason = recipeForbiddenReason(module)
        if reason ~= nil then
          violations[#violations + 1] = file .. " requires " .. module .. " (" .. reason .. ")"
        else
          local dependency = moduleFilePath(module)
          if files[dependency] ~= nil and visited[dependency] ~= true then
            queue[#queue + 1] = dependency
          end
        end
      end
    end
  end
  return violations
end

local function recipeFileCount(files)
  local count = 0
  for file in pairs(files) do
    if file:sub(1, #RECIPES_PREFIX) == RECIPES_PREFIX then
      count = count + 1
    end
  end
  return count
end

function T.ui_recipes_stay_outside_the_legacy_digest_tree()
  local files = scannedFiles()
  Assert.isTrue(recipeFileCount(files) > 0, "permanent UI recipes must exist outside the legacy tree")
  local violations = recipeViolations(files)
  table.sort(violations)
  Assert.isTrue(#violations == 0, violationMessage("ui recipe forbidden imports:\n", violations))
end

function T.ui_recipe_import_fixtures_are_rejected_for_every_category()
  local forbiddenFixtures = {
    "romdump.src.digest.ui.LegacyUiAssets",
    "romdump.src.digest.ui.UiAssetHelpers",
    "romdump.src.source.RomFs",
    "ffi",
    "love",
    "love.graphics",
    "portemon.runtime",
  }
  local mismatches = {}
  for _, module in ipairs(forbiddenFixtures) do
    local violations = recipeViolations({ [RECIPES_PREFIX .. "Fixture.lua"] = { module } })
    if #violations == 0 then
      mismatches[#mismatches + 1] = "not rejected: " .. module
    end
  end
  -- Discovery is structural: an arbitrarily named future recipe is
  -- gated without naming it anywhere, and a forbidden dependency
  -- reached through an intermediate helper/config is still rejected,
  -- while the same helper over an allowed module stays legal.
  local futureRecipe = recipeViolations({
    [RECIPES_PREFIX .. "FutureThing.lua"] = { "romdump.src.digest.ui.LegacyUiAssets" },
  })
  if #futureRecipe == 0 then
    mismatches[#mismatches + 1] = "not rejected: undiscovered future recipe"
  end
  local throughHelper = recipeViolations({
    [RECIPES_PREFIX .. "FutureThing.lua"] = { "romdump.src.config.RecipeHelper" },
    ["romdump/src/config/RecipeHelper.lua"] = { "romdump.src.source.RomFs" },
  })
  if #throughHelper == 0 then
    mismatches[#mismatches + 1] = "not rejected: forbidden dependency through an intermediate helper"
  end
  local cleanHelper = recipeViolations({
    [RECIPES_PREFIX .. "FutureThing.lua"] = { "romdump.src.config.RecipeHelper" },
    ["romdump/src/config/RecipeHelper.lua"] = { "libs.errors.src.Errors" },
  })
  if #cleanHelper ~= 0 then
    mismatches[#mismatches + 1] = "wrongly rejected: clean intermediate helper"
  end
  local allowedModules = {
    "romdump.src.config.HgssArchives",
    "romdump.src.config.MartSources",
    "libs.assets.src.MartCache",
    "libs.assets.src.field.FieldMessageText",
    "libs.errors.src.Errors",
  }
  for _, module in ipairs(allowedModules) do
    local violations = recipeViolations({ [RECIPES_PREFIX .. "Fixture.lua"] = { module } })
    if #violations ~= 0 then
      mismatches[#mismatches + 1] = "wrongly rejected: " .. module
    end
  end
  local outside =
    recipeViolations({ ["romdump/src/digest/ui/LegacyUiAssets.lua"] = { "romdump.src.digest.ui.G2dDecoder" } })
  if #outside ~= 0 then
    mismatches[#mismatches + 1] = "rule leaked outside romdump/src/build/recipes/"
  end
  Assert.isTrue(#mismatches == 0, violationMessage("ui recipe fixture mismatches:\n", mismatches))
end


return { tests = T }
