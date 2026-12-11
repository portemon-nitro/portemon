-- ROM conformance for the HGSS mart presentation family. A single compiled
-- bundle serves source identity checks and staged-cache readiness checks.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local RomSuite = require("tests.rom.support.RomSuite")
local Hashing = require("romdump.src.digest.Hashing")

local T = {}
local bundles = {}

local function feature(moduleName, behavior)
  local ok, module = pcall(require, moduleName)
  Assert.isTrue(ok, behavior .. " must be available")
  return module
end

local function compile(romFs)
  local versionId = romFs:version()
  if bundles[versionId] == nil then
    local compiler = feature(
      "romdump.src.digest.ui.MartAssetCompiler",
      "the ROM-derived mart compiler must compile the required presentation"
    )
    bundles[versionId] = assert(compiler.compile(romFs))
  end
  return bundles[versionId]
end

local function dependency(bundle, name)
  for _, entry in ipairs(bundle.provenance.dependencies) do
    if entry.name == name then
      return entry
    end
  end
  error("mart provenance is missing dependency " .. name, 2)
end

local function bindingNames(program)
  local names = {}
  for _, part in ipairs(program.parts) do
    if part.kind == "binding" then
      names[#names + 1] = part.name
    end
  end
  return names
end

local function point(x, y)
  return { x = x, y = y }
end

local function rect(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

local function boxCoordinates(box)
  return { x = box.x, y = box.y, width = box.width, height = box.height }
end

local function assertPoint(actual, expected, label)
  Assert.deepEqual({ x = actual.x, y = actual.y }, expected, label)
end

local function assertBox(actual, expected, label)
  Assert.deepEqual(boxCoordinates(actual), expected, label)
end

local function assertTextBox(actual, expected, label)
  Assert.deepEqual({
    textX = actual.textX,
    textY = actual.textY,
    alignment = actual.alignment,
  }, expected, label)
end

function T.compiled_messages_preserve_each_source_substitution_role(romFs)
  local templates = compile(romFs).manifest.text.templates
  local expected = {
    quantityPrompt = { "item" },
    moneyConfirm = { "quantity", "total" },
    itemReceived = { "item", "pocket" },
    moneyPrice = { "price" },
    pointsPrice = { "price" },
    sealReceived = { "item" },
    moneyBalance = { "balance" },
    pointsBalance = { "balance" },
    ownedCount = { "owned" },
    quantityTotal = { "total" },
    pageNumber = { "currentPage", "pageCount" },
    tensDigit = { "digit" },
    unitsDigit = { "digit" },
    pointsConfirm = { "item" },
    premierBonus = {},
  }
  for role, names in pairs(expected) do
    Assert.deepEqual(bindingNames(templates[role]), names, role .. " bindings preserve source meaning")
  end
end

function T.compiled_geometry_matches_audited_logical_coordinates(romFs)
  local manifest = compile(romFs).manifest
  local upper, lower = manifest.upper, manifest.lower

  assertBox(upper.description.items, rect(40, 144, 216, 48), "item description box")
  assertBox(upper.description.legacy, rect(8, 144, 216, 48), "legacy description box")
  assertPoint(upper.itemAnchor, point(22, 172), "upper item preview")

  local slotExpected = {
    { rect(0, 32, 128, 42), point(22, 59), rect(32, 40, 88, 32), point(68, 56), point(48, 56) },
    { rect(128, 32, 128, 42), point(152, 59), rect(160, 40, 88, 32), point(196, 56), point(176, 56) },
    { rect(0, 74, 128, 44), point(22, 100), rect(32, 80, 88, 32), point(68, 96), point(48, 96) },
    { rect(128, 74, 128, 44), point(152, 100), rect(160, 80, 88, 32), point(196, 96), point(176, 96) },
    { rect(0, 118, 128, 36), point(22, 139), rect(32, 120, 88, 32), point(68, 136), point(48, 136) },
    { rect(128, 118, 128, 36), point(152, 139), rect(160, 120, 88, 32), point(196, 136), point(176, 136) },
  }
  for index, expected in ipairs(slotExpected) do
    local slot = lower.slots[index]
    assertBox(slot.hitbox, expected[1], "slot " .. index .. " hitbox")
    assertPoint(slot.iconAnchor, expected[2], "slot " .. index .. " item icon")
    assertBox(slot.labelBox, expected[3], "slot " .. index .. " label")
    assertPoint(slot.priceAt, expected[4], "slot " .. index .. " price")
    assertPoint(slot.focusAnchor, expected[5], "slot " .. index .. " focus")
  end

  local browseControls = {
    { lower.pagePrevious, point(24, 176), rect(0, 168, 40, 24), "previous page" },
    { lower.pageNext, point(64, 176), rect(40, 168, 40, 24), "next page" },
    { lower.cancel, point(224, 176), rect(192, 168, 64, 24), "browse cancel" },
  }
  for _, expected in ipairs(browseControls) do
    assertPoint(expected[1].anchor, expected[2], expected[4] .. " anchor")
    assertBox(expected[1].hitbox, expected[3], expected[4] .. " hitbox")
  end

  local quantity = lower.quantity
  assertPoint(quantity.selectedItemAnchor, point(86, 76), "quantity selected item")
  assertBox(quantity.itemBox, rect(96, 56, 88, 32), "quantity item label")
  assertBox(quantity.owned.labelBox, rect(8, 104, 64, 40), "owned label")
  assertBox(quantity.owned.valueBox, rect(8, 104, 64, 40), "owned value")
  assertBox(quantity.totalBox, rect(184, 112, 64, 24), "quantity total")
  local quantityControls = {
    { quantity.increment10, point(136, 104), rect(120, 88, 32, 24), "+10" },
    { quantity.increment1, point(168, 104), rect(152, 88, 32, 24), "+1" },
    { quantity.decrement10, point(136, 152), rect(120, 136, 32, 24), "-10" },
    { quantity.decrement1, point(168, 152), rect(152, 136, 32, 24), "-1" },
    { quantity.confirm, point(136, 176), rect(96, 168, 78, 24), "quantity confirm" },
    { quantity.cancel, point(224, 176), rect(178, 168, 78, 24), "quantity cancel" },
  }
  for _, expected in ipairs(quantityControls) do
    assertPoint(expected[1].anchor, expected[2], expected[4] .. " anchor")
    assertBox(expected[1].hitbox, expected[3], expected[4] .. " hitbox")
  end
  assertBox(quantity.digitBoxes[1], rect(128, 112, 16, 24), "tens digit box")
  assertBox(quantity.digitBoxes[2], rect(160, 112, 16, 24), "units digit box")
  assertTextBox(quantity.digitBoxes[1], { textX = 0, textY = 4, alignment = "right" }, "tens digit baseline")
  assertTextBox(quantity.digitBoxes[2], { textX = 0, textY = 4, alignment = "right" }, "units digit baseline")

  assertBox(lower.balance.labelBox, rect(8, 0, 72, 32), "balance label")
  assertBox(lower.balance.valueBox, rect(8, 0, 72, 32), "balance value")
  assertTextBox(lower.balance.labelBox, { textX = 0, textY = 0, alignment = "left" }, "balance label baseline")
  assertTextBox(lower.balance.valueBox, { textX = 0, textY = 16, alignment = "right" }, "balance value baseline")
  assertBox(lower.pageBox, rect(80, 168, 56, 16), "page indicator")
  assertTextBox(lower.pageBox, { textX = 0, textY = 0, alignment = "right" }, "page indicator baseline")
  assertBox(lower.cancelLabelBox, rect(200, 168, 48, 16), "browse cancel label")
  assertTextBox(lower.cancelLabelBox, { textX = 0, textY = 0, alignment = "center" }, "browse cancel label baseline")
  assertTextBox(quantity.owned.labelBox, { textX = 0, textY = 4, alignment = "left" }, "owned label baseline")
  assertTextBox(quantity.owned.valueBox, { textX = 0, textY = 20, alignment = "right" }, "owned value baseline")
  assertTextBox(quantity.totalBox, { textX = 0, textY = 4, alignment = "right" }, "quantity total baseline")
  assertBox(quantity.buyLabelBox, rect(112, 168, 56, 16), "quantity BUY label")
  assertTextBox(quantity.buyLabelBox, { textX = 4, textY = 0, alignment = "left" }, "quantity BUY label baseline")
  assertBox(lower.messages.short, rect(16, 8, 216, 16), "short message")
  assertBox(lower.messages.tall, rect(16, 8, 216, 32), "tall message")
  assertBox(lower.messages.confirm, rect(96, 8, 136, 32), "quantity message")
  assertPoint(lower.yesNo.anchor, point(208, 48), "compact Yes/No")
end

function T.source_configuration_changes_the_mart_family_identity(romFs)
  local original = compile(romFs)
  local MartSources = feature("romdump.src.config.MartSources", "mart source configuration is fingerprinted")
  local Compiler =
    feature("romdump.src.digest.ui.MartAssetCompiler", "mart source configuration recompiles through its owner")
  local originalSourceHash = dependency(original, "martSources").sha1
  Assert.equal(originalSourceHash, Hashing.hashLua(MartSources), "provenance records the current source configuration")

  local originalTicks = MartSources.controls.feedback.selectedTicks
  MartSources.controls.feedback.selectedTicks = originalTicks + 1
  local ok, changed, compileError = pcall(Compiler.compile, romFs)
  MartSources.controls.feedback.selectedTicks = originalTicks

  Assert.isTrue(ok, "changing a source configuration value must remain compilable")
  Assert.notNil(changed, tostring(compileError))
  local changedSourceHash = dependency(changed, "martSources").sha1
  Assert.isFalse(changedSourceHash == originalSourceHash, "source configuration bytes affect the dependency hash")
  Assert.isFalse(changed.provenance.dependencyHash == original.provenance.dependencyHash)
  Assert.isFalse(changed.marker == original.marker, "a source configuration change makes the family stale")
end

function T.compiled_presentation_is_complete_and_cache_readiness_checks_every_image(romFs)
  local bundle = compile(romFs)
  local MartCache = feature("libs.assets.src.MartCache", "the published mart family must have a cache reader")
  local BagCache = feature("libs.assets.src.BagCache", "the bag family remains an independent cache owner")
  local PartyCache = feature("libs.assets.src.PartyCache", "the party family remains an independent cache owner")
  local Writer = feature("romdump.src.digest.ui.MartCacheWriter", "the mart presentation must be publishable")
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion(romFs:version(), backend)
  cache:write(BagCache.markerPath(), "bag-marker")
  cache:write(BagCache.assetDir() .. "/family-sentinel", "bag-bytes")
  cache:write(PartyCache.markerPath(), "party-marker")
  cache:write(PartyCache.assetDir() .. "/family-sentinel", "party-bytes")

  local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
  Assert.equal(
    ResidentArtifactFixture.publish(cache, "mart", "global", function(artifact)
      return Writer.stage(artifact, bundle)
    end),
    bundle.marker,
    "staging returns the bundle's family marker"
  )
  Assert.isTrue(MartCache.isReady(cache, bundle.marker), "complete presentation is ready")
  Assert.equal(cache:read(BagCache.markerPath()), "bag-marker", "mart publication leaves the bag family intact")
  Assert.equal(cache:read(BagCache.assetDir() .. "/family-sentinel"), "bag-bytes")
  Assert.equal(cache:read(PartyCache.markerPath()), "party-marker", "mart publication leaves the party family intact")
  Assert.equal(cache:read(PartyCache.assetDir() .. "/family-sentinel"), "party-bytes")

  local manifest = MartCache.loadManifest(cache)
  for count = 0, 6 do
    local visual = assert(manifest.lower.backgrounds.browse[count], "browse count " .. count .. " must be present")
    Assert.isTrue(type(visual.image) == "string" and visual.image ~= "", "browse variants reference a family image")
  end
  Assert.isTrue(
    manifest.lower.backgrounds.quantity.image ~= manifest.lower.backgrounds.confirm.image,
    "quantity and confirmation use separate source maps"
  )

  local paths = MartCache.referencedPaths(manifest)
  Assert.isTrue(#paths > 0, "the presentation references its realized images")
  backend:remove(romFs:version() .. "/" .. paths[1])
  Assert.isFalse(MartCache.isReady(cache, bundle.marker), "readiness fails when a referenced image is missing")
end

function T.vanilla_stock_and_animation_timelines_retain_source_identity(romFs)
  local bundle = compile(romFs)
  local catalog, manifest = bundle.catalog, bundle.manifest
  Assert.equal(#catalog.specialStocks, 30, "all special stock tables are represented in source order")
  Assert.equal(#catalog.athleteStocks, 14, "all AP stock tables are represented in source order")
  Assert.equal(#catalog.dataCardStocks, 5, "all Data Card groups are represented")
  Assert.equal(#catalog.sealStocks, 7, "all seal lists are represented")
  Assert.equal(#catalog.decorationStocks, 2, "both decoration lists are represented")
  Assert.equal(#catalog.normalTiers, 19, "normal stock retains its source tier table")

  local clip = manifest.animations.selectionEntry
  Assert.equal(#clip.frames, 4, "selection entry retains its four source states, including invisible frames")
  for _, frame in ipairs(clip.frames) do
    Assert.equal(frame.ticks, 6, "each selection state preserves its six-tick source duration")
  end
  Assert.equal(clip.totalTicks, 24, "selection timeline totals four six-tick states")
  Assert.equal(manifest.feedback.selectedTicks, 4)
  Assert.equal(manifest.feedback.restoredTicks, 2)
  Assert.equal(manifest.feedback.dispatchTicks, 1)
end

-- Cheap smoke for the hardware-slot mapping bug: every control visual shares
-- the compiler's slot-to-bank mapping, so one representative focus visual
-- proving non-black pixels covers the whole family without decoding every
-- staged image. Early-exits on the first colored pixel.
local function assertRendersSourceColors(bundle, path, label)
  local pngBytes = assert(bundle.assets[path], label .. " has staged PNG bytes")
  local image = ImageDerivative.imageDataFromBytes(pngBytes, path)
  local found = false
  for y = 0, image:getHeight() - 1 do
    for x = 0, image:getWidth() - 1 do
      local r, g, b, a = image:getPixel(x, y)
      if a > 0.5 then
        local ri, gi, bi = math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5)
        if ri ~= 0 or gi ~= 0 or bi ~= 0 then
          found = true
          break
        end
      end
    end
    if found then
      break
    end
  end
  Assert.isTrue(found, label .. " renders source colors, not pitch black")
end

function T.compiled_focus_and_control_variants_preserve_their_source_roles(romFs)
  local bundle = compile(romFs)
  local manifest = bundle.manifest
  Assert.isTrue(
    type(manifest.lower.focus) == "table",
    "compiled mart manifest exposes the independent lower focus family"
  )
  local focus = manifest.lower.focus
  Assert.deepEqual(
    { focus.item.width, focus.item.height },
    { 128, 48 },
    "item focus retains its source cell dimensions"
  )
  Assert.deepEqual(
    { focus.cancel.width, focus.cancel.height },
    { 64, 32 },
    "Cancel focus retains its source cell dimensions"
  )
  Assert.isNil(focus.page, "compiled focus contains only persistent item and Cancel visuals")

  for _, control in ipairs({
    manifest.lower.pagePrevious,
    manifest.lower.pageNext,
    manifest.lower.cancel,
    manifest.lower.quantity.confirm,
    manifest.lower.quantity.cancel,
  }) do
    local variants = assert(manifest.controls[control.normalVisualKey], "control variants are present")
    local normal, selected = variants.normal, variants.selected
    Assert.deepEqual(
      { selected.width, selected.height, selected.offsetX, selected.offsetY },
      { normal.width, normal.height, normal.offsetX, normal.offsetY },
      control.normalVisualKey .. " palette variants retain identical geometry"
    )
    Assert.isFalse(
      normal.image == selected.image,
      control.normalVisualKey .. " variants retain distinct rendered palette assets"
    )
    Assert.isFalse(
      bundle.assets[normal.image] == bundle.assets[selected.image],
      control.normalVisualKey .. " variants render distinct palette bytes, not identical fills"
    )
  end

  Assert.isFalse(
    focus.cancel.image == manifest.controls[manifest.lower.cancel.normalVisualKey].selected.image,
    "Cancel focus remains separate from Cancel control feedback art"
  )
  -- The SUB control palette's file banks 6-7 are unpopulated black, so the
  -- compiler maps hardware slots 6-7 to file banks 0-1. One representative
  -- visual proves the shared mapping; the per-pair byte comparisons above
  -- prove each feedback pair actually differs.
  assertRendersSourceColors(bundle, manifest.lower.focus.item.image, "item focus")
end

function T.vanilla_provider_uses_the_compiled_source_catalog_without_rendering(romFs, versionId)
  local bundle = compile(romFs)
  local ItemCatalogCompiler = require("romdump.src.digest.items.ItemCatalogCompiler")
  local ItemCatalog = require("libs.items.src.ItemCatalog")
  local VanillaMartStock = require("game.hgss.src.mart.VanillaMartStock")
  local items = ItemCatalog.new(assert(ItemCatalogCompiler.compileCatalog(romFs, { versionId = versionId })))
  local runtimeCatalog = { mart = bundle.catalog, items = items }
  local function resolve(descriptor, facts)
    return VanillaMartStock.resolve(descriptor, facts, runtimeCatalog)
  end

  local vanilla = resolve({ kind = "standard" }, {
    badges = {},
    nationalDex = false,
    runningShoes = false,
    runningShoesLock = false,
    rivalName = "Silver",
    weekday = 0,
    dayOrdinal = 1,
    cardPrefix = 0,
    readFlag = function()
      return false
    end,
    readVariable = function()
      return 0
    end,
  })
  local sourceTier = {}
  for _, row in ipairs(bundle.catalog.normalTiers) do
    if row.minimumTier == 1 and row.itemKey ~= "POKE_BALL" then
      sourceTier[#sourceTier + 1] = row.itemKey
    end
  end
  Assert.equal(#vanilla.entries, #sourceTier, "the provider emits the source's first badge tier")
  for index, key in ipairs(sourceTier) do
    Assert.equal(vanilla.entries[index].displayItemKey, key, "standard items retain source order")
    Assert.equal(
      vanilla.entries[index].unitPrice,
      items:item(key).price,
      "standard prices resolve from the compiled item catalog"
    )
  end

  for selector = 0, 29 do
    for _, flag09A in ipairs({ false, true }) do
      local special = resolve({ kind = "special", selector = selector }, {
        badges = {},
        nationalDex = false,
        runningShoes = false,
        runningShoesLock = false,
        rivalName = "Silver",
        weekday = 0,
        dayOrdinal = 1,
        cardPrefix = 0,
        readFlag = function(flag)
          return flag == 0x09A and flag09A
        end,
        readVariable = function()
          return 0
        end,
      })
      local expected = {}
      for _, row in ipairs(bundle.catalog.specialStocks[selector + 1]) do
        if flag09A or row.subjectKey ~= "POKE_BALL" then
          expected[#expected + 1] = row.subjectKey
        end
      end
      Assert.equal(#special.entries, #expected, "special stock applies the source Poké Ball flag")
      for index, key in ipairs(expected) do
        Assert.equal(special.entries[index].displayItemKey, key, "special entries retain source order")
      end
    end
  end

  for selector, rows in ipairs(bundle.catalog.sealStocks) do
    local seals = resolve({ kind = "seal", selector = selector - 1 }, {
      badges = {},
      nationalDex = false,
      runningShoes = false,
      runningShoesLock = false,
      rivalName = "Silver",
      weekday = 0,
      dayOrdinal = 1,
      cardPrefix = 0,
      readFlag = function()
        return false
      end,
      readVariable = function()
        return 0
      end,
    })
    Assert.equal(#seals.entries, #rows, "Seal stock preserves its compiled source list")
    for index, _ in ipairs(rows) do
      Assert.equal(seals.entries[index].unitPrice, 100, "all Seal entries use the fixed retail price")
    end
  end

  for weekday = 0, 6 do
    for _, nationalDex in ipairs({ false, true }) do
      local stockIndex = weekday + (nationalDex and 7 or 0)
      local athlete = resolve({ kind = "athlete" }, {
        badges = {},
        nationalDex = nationalDex,
        weekday = weekday,
        dayOrdinal = 1,
        cardPrefix = 0,
        readFlag = function()
          return false
        end,
        readVariable = function()
          return 0
        end,
      })
      local expected = bundle.catalog.athleteStocks[stockIndex + 1]
      Assert.equal(#athlete.entries, #expected, "the AP weekday/Dex pair chooses its compiled source list")
      for index, row in ipairs(expected) do
        Assert.equal(athlete.entries[index].displayItemKey, row.subjectKey, "AP entries retain source order")
        Assert.equal(athlete.entries[index].unitPrice, row.price.value, "AP price is fixed by source data")
      end
    end
  end

  for _, prefix in ipairs({ 0, 5, 6, 11, 12, 23, 24, 26, 27 }) do
    local group = math.min(math.floor(prefix / 6), 4)
    local cards = resolve({ kind = "data_cards" }, {
      badges = {},
      nationalDex = false,
      runningShoes = false,
      runningShoesLock = false,
      rivalName = "Silver",
      weekday = 0,
      dayOrdinal = 1,
      cardPrefix = prefix,
      readFlag = function()
        return false
      end,
      readVariable = function()
        return 0
      end,
    })
    local expected = bundle.catalog.dataCardStocks[group + 1]
    Assert.equal(#cards.entries, #expected, "the first-missing card index chooses its source group")
    for index, row in ipairs(expected) do
      Assert.equal(cards.entries[index].displayItemKey, row.subjectKey, "Data Cards retain source order")
      Assert.equal(cards.entries[index].unitPrice, row.price.value, "Data Card price comes from the source table")
    end
  end
end

function T.failed_rebuild_and_truncated_manifest_leave_no_usable_partial_family(romFs)
  local bundle = compile(romFs)
  local MartCache = feature("libs.assets.src.MartCache", "the mart family must validate readiness")
  local MartAssetSchema = feature("libs.assets.src.MartAssetSchema", "the mart manifest schema must reject truncation")
  local Writer = feature("romdump.src.digest.ui.MartCacheWriter", "the mart family must publish atomically")
  local BagCache = feature("libs.assets.src.BagCache", "the bag family remains an independent cache owner")
  local PartyCache = feature("libs.assets.src.PartyCache", "the party family remains an independent cache owner")
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion(romFs:version(), backend)
  cache:write(BagCache.markerPath(), "bag-marker")
  cache:write(BagCache.assetDir() .. "/family-sentinel", "bag-bytes")
  cache:write(PartyCache.markerPath(), "party-marker")
  cache:write(PartyCache.assetDir() .. "/family-sentinel", "party-bytes")
  local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
  ResidentArtifactFixture.publish(cache, "mart", "global", function(artifact)
    return Writer.stage(artifact, bundle)
  end)
  Assert.isTrue(MartCache.isReady(cache, bundle.marker), "the starting family is ready")

  local markerBefore = cache:read(MartCache.markerPath())
  local manifestBefore = cache:read(MartCache.manifestPath())
  local replacement = {}
  for key, value in pairs(bundle) do
    replacement[key] = value
  end
  replacement.provenance = {}
  for key, value in pairs(bundle.provenance) do
    replacement.provenance[key] = value
  end
  replacement.provenance.dependencyHash = string.rep("b", 40)
  replacement.marker = MartCache.marker(replacement.provenance.versionRomSha1, replacement.provenance.dependencyHash)
  Assert.equal(cache:read(MartCache.markerPath()), markerBefore, "the previous marker remains live")
  Assert.equal(cache:read(MartCache.manifestPath()), manifestBefore, "the previous manifest remains live")
  Assert.isTrue(MartCache.isReady(cache, bundle.marker), "the prior family stays ready after failure")
  Assert.equal(cache:read(BagCache.markerPath()), "bag-marker", "failed mart publication preserves the bag marker")
  Assert.equal(cache:read(BagCache.assetDir() .. "/family-sentinel"), "bag-bytes")
  Assert.equal(
    cache:read(PartyCache.markerPath()),
    "party-marker",
    "failed mart publication preserves the party marker"
  )
  Assert.equal(cache:read(PartyCache.assetDir() .. "/family-sentinel"), "party-bytes")

  local truncated = {}
  for key, value in pairs(replacement) do
    truncated[key] = value
  end
  truncated.manifest = {}
  for key, value in pairs(replacement.manifest) do
    truncated.manifest[key] = value
  end
  truncated.manifest.lower = {}
  for key, value in pairs(replacement.manifest.lower) do
    truncated.manifest.lower[key] = value
  end
  truncated.manifest.lower.quantity = {}
  for key, value in pairs(replacement.manifest.lower.quantity) do
    truncated.manifest.lower.quantity[key] = value
  end
  truncated.manifest.lower.quantity.digitBoxes = nil
  Assert.isFalse(MartAssetSchema.isValidManifest(truncated.manifest), "a truncated manifest is invalid")
  Assert.isFalse(
    pcall(function()
      ResidentArtifactFixture.publish(cache, "mart", "global", function(artifact)
        return Writer.stage(artifact, truncated)
      end)
    end),
    "the stage rejects a truncated manifest"
  )
  Assert.equal(cache:read(MartCache.markerPath()), markerBefore, "truncated output cannot replace the marker")
  Assert.equal(cache:read(MartCache.manifestPath()), manifestBefore, "truncated output cannot replace the manifest")
  Assert.isTrue(MartCache.isReady(cache, bundle.marker), "the previous family remains ready")
end

-- The compiled lower family must be exactly the family the pure mart
-- recipe declares: same image paths, palette slots, sequence selectors,
-- and playback order the existing compiler publishes. The declaration is
-- enumerated without executing it, then compared against the bundle the
-- production compiler staged through its writer path above.
function T.declared_recipe_matches_the_compiled_lower_witnesses(romFs)
  local bundle = compile(romFs)
  local manifest = bundle.manifest
  local MartUiAssets = feature(
    "romdump.src.build.recipes.MartUiAssets",
    "the declared mart recipe must describe the compiled lower family"
  )
  local MartSources = feature("romdump.src.config.MartSources", "mart source configuration is fingerprinted")
  local G2dDecoder = feature("romdump.src.digest.ui.G2dDecoder", "mart control sources decode for comparison")
  local Lz10 = feature("romdump.src.digest.Lz10", "mart control sources decompress for comparison")

  local descriptors = MartUiAssets.declare(romFs:version())
  local imagePaths, paletteDescriptor, animationByPrefix = {}, nil, {}
  for _, descriptor in ipairs(descriptors) do
    if descriptor.outputs and descriptor.outputs.image then
      imagePaths[descriptor.outputs.image.path] = descriptor
    elseif descriptor.operation == "nitro.g2d.palette" then
      paletteDescriptor = descriptor
    elseif descriptor.operation == "nitro.g2d.animation" then
      animationByPrefix[descriptor.outputs.frames.prefix] = descriptor
    end
  end

  Assert.isTrue(imagePaths[manifest.lower.backgrounds.quantity.image] ~= nil, "quantity background is declared")
  Assert.isTrue(imagePaths[manifest.lower.backgrounds.confirm.image] ~= nil, "confirm background is declared")
  Assert.isTrue(imagePaths[manifest.lower.focus.item.image] ~= nil, "item focus is declared")
  Assert.isTrue(imagePaths[manifest.lower.focus.cancel.image] ~= nil, "cancel focus is declared")
  for name, pair in pairs(manifest.controls) do
    Assert.isTrue(imagePaths[pair.normal.image] ~= nil, name .. " normal control is declared")
    Assert.isTrue(imagePaths[pair.selected.image] ~= nil, name .. " selected control is declared")
  end

  Assert.notNil(paletteDescriptor, "the text palette selection is declared")
  Assert.deepEqual(paletteDescriptor.parameters.entries, {
    { bank = 0, index = 13 },
    { bank = 0, index = 12 },
    { bank = 0, index = 15 },
  }, "text palette declaration keeps the source slots")
  local archive = assert(romFs:openNarc(MartSources.archive.alias), "the mart archive resolves")
  local function decodeMember(memberId, kind, role)
    local bytes = assert(archive:readMember(memberId), role .. " member resolves")
    if string.byte(bytes, 1) == 0x10 then
      bytes = assert(Lz10.decode(bytes), role .. " member decompresses")
    end
    return assert(G2dDecoder[kind](bytes, { label = "mart witness " .. role }), role .. " decodes")
  end
  local controlPalette =
    decodeMember(MartSources.archive.resources.controls.palette, "decodePalette", "control palette")
  local function textColor(index)
    local color = assert(controlPalette.colors[index + 1], "control palette slot resolves")
    return { color.r, color.g, color.b, 255 }
  end
  Assert.deepEqual(manifest.text.palettes.foreground, textColor(13), "foreground keeps its declared slot")
  Assert.deepEqual(manifest.text.palettes.shadow, textColor(12), "shadow keeps its declared slot")
  Assert.deepEqual(manifest.text.palettes.background, textColor(15), "background keeps its declared slot")

  local controls = MartSources.controls
  local controlAnimation =
    decodeMember(MartSources.archive.resources.controls.animation, "decodeAnimation", "control animation")
  local playbackByMode = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }
  for stem, clipName in pairs({
    ["selection-entry-"] = "selectionEntry",
    ["increment-"] = "increment",
    ["decrement-"] = "decrement",
  }) do
    local descriptor = assert(animationByPrefix[stem], stem .. " clip is declared")
    local selector = controls.animations[clipName]
    Assert.equal(descriptor.parameters.sequenceId, selector, stem .. " sequence selector")
    local sequence = assert(controlAnimation.anims[selector + 1], stem .. " source sequence exists")
    local clip = assert(manifest.animations[clipName], clipName .. " clip compiles")
    Assert.equal(clip.playback, playbackByMode[sequence.playMode], clipName .. " playback")
    Assert.equal(#clip.frames, #sequence.frames, clipName .. " frame count")
    local reverse = sequence.playMode == "reverse" or sequence.playMode == "reverse_loop"
    local totalTicks = 0
    for position, frame in ipairs(clip.frames) do
      local frameId = reverse and (#sequence.frames - position) or (position - 1)
      local sourceFrame = sequence.frames[frameId + 1]
      Assert.equal(frame.visual.image:match("(%-%d+%.g4im)$"), "-" .. frameId .. ".g4im", clipName .. " frame order")
      Assert.equal(frame.ticks, sourceFrame.duration, clipName .. " frame ticks")
      totalTicks = totalTicks + sourceFrame.duration
    end
    Assert.equal(clip.totalTicks, totalTicks, clipName .. " total ticks")
  end

  -- Pixel parity: independently rasterize the declared sources from
  -- the catalog selectors and compare encoded bytes and signed
  -- origins with the compiled bundle, so a wrong member, palette, or
  -- mapping cannot hide behind matching names and durations.
  local G2dRasterizer = feature(
    "romdump.src.digest.ui.G2dRasterizer",
    "mart witness sources rasterize for pixel comparison"
  )
  local RasterEncoder = feature(
    "romdump.src.digest.RasterEncoder",
    "mart witness raster bytes encode for pixel comparison"
  )
  local function assertPixels(rendered, path, label)
    Assert.equal(
      bundle.assets[path],
      RasterEncoder.encode(rendered.width, rendered.height, rendered.pixels),
      label .. " pixels match the independently rasterized source"
    )
  end
  local lower = MartSources.archive.resources.lower
  local lowerChar = decodeMember(lower.char, "decodeChar", "lower char")
  local lowerPalette = decodeMember(lower.palette, "decodePalette", "lower palette")
  local function renderScreen(memberId, role)
    local screen = decodeMember(memberId, "decodeScreen", role)
    return G2dRasterizer.renderScreen(lowerChar, { colors = lowerPalette.colors }, screen, { role = role }, {
      transparentZero = true,
      backdrop = false,
    })
  end
  local quantityRendered = renderScreen(lower.quantityScreen, "quantity witness")
  assertPixels(quantityRendered, manifest.lower.backgrounds.quantity.image, "quantity background")
  Assert.equal(manifest.lower.backgrounds.quantity.width, quantityRendered.width, "quantity background width")
  Assert.equal(manifest.lower.backgrounds.quantity.height, quantityRendered.height, "quantity background height")
  local confirmRendered = renderScreen(lower.confirmScreen, "confirm witness")
  assertPixels(confirmRendered, manifest.lower.backgrounds.confirm.image, "confirm background")
  Assert.equal(manifest.lower.backgrounds.confirm.width, confirmRendered.width, "confirm background width")
  Assert.equal(manifest.lower.backgrounds.confirm.height, confirmRendered.height, "confirm background height")

  local controlResources = MartSources.archive.resources.controls
  local controlChar = decodeMember(controlResources.char, "decodeChar", "control char")
  local controlCells = decodeMember(controlResources.cell, "decodeCell", "control cells")
  local focusCell = assert(controlCells.cells[controls.browseFocus.cell + 1], "focus cell resolves")
  local focusRendered = G2dRasterizer.renderCell(controlChar, { colors = controlPalette.colors }, focusCell, {
    role = "focus witness",
  }, { paletteOverride = controls.paletteOverrides.focus - 6, mapping = 0 })
  assertPixels(focusRendered, manifest.lower.focus.item.image, "item focus")
  Assert.equal(manifest.lower.focus.item.offsetX, focusRendered.origin.x, "item focus origin x")
  Assert.equal(manifest.lower.focus.item.offsetY, focusRendered.origin.y, "item focus origin y")

  local increment = assert(manifest.animations.increment, "increment clip compiles")
  local incrementSequence =
    assert(controlAnimation.anims[controls.animations.increment + 1], "increment source sequence exists")
  local incrementReverse = incrementSequence.playMode == "reverse" or incrementSequence.playMode == "reverse_loop"
  local checkedFrames = 0
  for position, frame in ipairs(increment.frames) do
    local frameId = incrementReverse and (#incrementSequence.frames - position) or (position - 1)
    local sourceFrame = incrementSequence.frames[frameId + 1]
    local cell = controlCells.cells[sourceFrame.cell + 1]
    if type(cell.objs) == "table" and #cell.objs > 0 then
      local rendered = G2dRasterizer.renderAnimationFrame(
        controlChar,
        { colors = controlPalette.colors },
        controlCells,
        incrementSequence,
        frameId + 1,
        { role = "increment witness" },
        nil,
        0
      )
      assertPixels(rendered, frame.visual.image, "increment frame " .. frameId)
      Assert.equal(frame.visual.width, rendered.width, "increment frame width")
      Assert.equal(frame.visual.height, rendered.height, "increment frame height")
      Assert.equal(frame.visual.offsetX, rendered.offset.x, "increment frame origin x")
      Assert.equal(frame.visual.offsetY, rendered.offset.y, "increment frame origin y")
      checkedFrames = checkedFrames + 1
    else
      Assert.equal(frame.visual.width, 1, "empty increment frame is the transparent cell")
      Assert.equal(frame.visual.height, 1, "empty increment frame is the transparent cell")
      Assert.equal(frame.visual.offsetX, sourceFrame.translateX, "empty increment frame keeps its translation")
      Assert.equal(frame.visual.offsetY, sourceFrame.translateY, "empty increment frame keeps its translation")
      assertPixels(
        { width = 1, height = 1, pixels = string.char(0, 0, 0, 0) },
        frame.visual.image,
        "empty increment frame"
      )
      checkedFrames = checkedFrames + 1
    end
  end
  Assert.isTrue(checkedFrames > 0, "increment frames rasterize for pixel comparison")
end

return RomSuite.fromFacts(T)
