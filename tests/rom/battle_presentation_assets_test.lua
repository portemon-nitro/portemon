-- Targeted dump-backed smokes for battle presentation: narrow reads of
-- the handful of source members behind the menu/HUD and scene contracts,
-- decoded through the production G2D and scene paths, plus one global
-- catalog compile. Assertions are semantic keys, canvas geometry, and
-- readiness relationships, never catalog snapshots or committed
-- commercial payloads.

local Assert = require("tests.support.Assert")
local ArtifactState = require("romdump.src.build.ArtifactState")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

---@param moduleName string
---@param why string
---@return table loaded module
local function requireBoundary(moduleName, why)
  local ok, module = pcall(require, moduleName)
  Assert.isTrue(ok and module ~= nil, why)
  assert(module ~= nil, "the boundary module loaded")
  return module
end

---@param romFs table
---@param versionId string
---@return table compiler, table cache
local function presentationBoundary(romFs, versionId)
  Assert.isTrue(
    ArtifactState.KINDS["battle-presentation"] == true,
    versionId .. ": the closed job table carries no battle presentation provider"
  )
  Assert.isTrue(
    ArtifactState.KINDS["battle-scene"] == true,
    versionId .. ": the closed job table carries no battle scene provider"
  )
  local compiler = requireBoundary(
    "romdump.src.digest.battle.BattlePresentationCompiler",
    versionId .. ": no battle presentation compiler turns the dump into menu and scene pixels"
  )
  local cache = requireBoundary(
    "libs.assets.src.battle.BattlePresentationCache",
    versionId .. ": no battle presentation cache carries staged scenes to the runtime"
  )
  Assert.notNil(romFs, "the dump stays open while the provider compiles")
  return compiler, cache
end

---@param archive table open NARC reader
---@param memberId integer zero-based source member
---@param label string diagnostic label
---@param versionId string
---@param Lz10 table LZ unwrapper
---@return string member bytes, LZ-unwrapped when wrapped
local function readSource(archive, memberId, label, versionId, Lz10)
  local bytes, readErr = archive:readMember(memberId)
  Assert.isTrue(
    bytes ~= nil,
    versionId .. ": " .. label .. " member " .. memberId .. " is readable (" .. tostring(readErr) .. ")"
  )
  assert(bytes ~= nil, "the source member is readable")
  if string.byte(bytes, 1) == 0x10 then
    local plain, lzErr = Lz10.decode(bytes)
    Assert.isTrue(
      plain ~= nil,
      versionId .. ": " .. label .. " member " .. memberId .. " unwraps (" .. tostring(lzErr) .. ")"
    )
    assert(plain ~= nil, "the source member unwraps")
    return plain
  end
  return bytes
end

-- Narrow dump smoke for the shared menu/HUD definitions: the handful of
-- source members behind the menu/HUD contract, decoded through the
-- production G2D path. Role shape comes from BattlePresentationSources;
-- geometry comes from the dump.
function T.shared_menu_and_hud_members_decode_from_the_dump(romFs, versionId)
  presentationBoundary(romFs, versionId)
  local Sources = requireBoundary(
    "romdump.src.config.BattlePresentationSources",
    versionId .. ": no battle presentation source catalog selects menu and HUD members"
  )
  local G2dDecoder = requireBoundary(
    "romdump.src.digest.ui.G2dDecoder",
    versionId .. ": no G2D decoder proves the menu and HUD members decode"
  )
  local Lz10 =
    requireBoundary("romdump.src.digest.Lz10", versionId .. ": no LZ unwrapper opens compressed source members")
  local roles = assert(Sources.ROLES, versionId .. ": the source catalog carries its member roles")
  Assert.equal(#roles.commandScreens, 3, versionId .. ": the command menu keeps its three screens")
  for _, tripleName in ipairs({ "playerHud", "enemyHud" }) do
    local triple =
      assert(roles[tripleName], versionId .. ": the source catalog carries its " .. tripleName .. " triple")
    for _, field in ipairs({ "nanr", "ncer", "ncgr" }) do
      Assert.isTrue(
        type(triple[field]) == "number",
        versionId .. ": " .. tripleName .. "." .. field .. " selects a member"
      )
    end
  end
  for _, slot in ipairs({
    "playerHudDoubleLeft",
    "playerHudDoubleRight",
    "enemyHudDoubleLeft",
    "enemyHudDoubleRight",
  }) do
    Assert.notNil(roles[slot], versionId .. ": the doubled family carries its " .. slot .. " triple")
  end
  local lower = assert(romFs:openNarc(Sources.LOWER_NARC), versionId .. ": the lower-screen archive opens")
  local sceneArchive = assert(romFs:openNarc(Sources.SCENE_NARC), versionId .. ": the battle scene archive opens")
  local lowerChars, lowerCharsErr = G2dDecoder.decodeChar(
    readSource(lower, roles.lowerChars, "shared lower characters", versionId, Lz10),
    { label = "shared lower characters" }
  )
  Assert.isTrue(
    lowerChars ~= nil,
    versionId .. ": the shared lower characters decode (" .. tostring(lowerCharsErr) .. ")"
  )
  assert(lowerChars ~= nil, "the shared lower characters decode")
  Assert.equal(lowerChars.depth, 3, versionId .. ": the shared lower characters are 4bpp")
  Assert.equal(#lowerChars.tiles, 32768, versionId .. ": the shared lower characters keep their tile region")
  local lowerPalette, lowerPaletteErr = G2dDecoder.decodePalette(
    readSource(lower, roles.lowerPalette, "base lower palette", versionId, Lz10),
    { label = "base lower palette" }
  )
  Assert.isTrue(
    lowerPalette ~= nil,
    versionId .. ": the base lower palette decodes (" .. tostring(lowerPaletteErr) .. ")"
  )
  Assert.equal(#assert(lowerPalette).colors, 256, versionId .. ": the base lower palette keeps 256 colors")
  local hudPalette, hudPaletteErr = G2dDecoder.decodePalette(
    readSource(sceneArchive, roles.hudPalette, "ordinary HUD palette", versionId, Lz10),
    { label = "ordinary HUD palette" }
  )
  Assert.isTrue(
    hudPalette ~= nil,
    versionId .. ": the ordinary HUD palette decodes (" .. tostring(hudPaletteErr) .. ")"
  )
  Assert.equal(#assert(hudPalette).colors, 16, versionId .. ": the ordinary HUD palette keeps 16 colors")
  local commandScreen, commandScreenErr = G2dDecoder.decodeScreen(
    readSource(lower, roles.commandScreens[1], "command screen", versionId, Lz10),
    { label = "command screen" }
  )
  Assert.isTrue(
    commandScreen ~= nil,
    versionId .. ": the command screen decodes (" .. tostring(commandScreenErr) .. ")"
  )
  assert(commandScreen ~= nil, "the command screen decodes")
  Assert.equal(commandScreen.width, 256, versionId .. ": the command screen keeps its 256-wide tilemap")
  Assert.equal(commandScreen.height, 256, versionId .. ": the command screen keeps its 256-high tilemap")
  for _, memberId in ipairs({ roles.commandScreens[2], roles.commandScreens[3] }) do
    Assert.isTrue(
      #readSource(lower, memberId, "command screen", versionId, Lz10) > 0,
      versionId .. ": command screen member " .. memberId .. " is non-empty"
    )
  end
  for _, tripleName in ipairs({ "playerHud", "enemyHud" }) do
    local cells, cellsErr = G2dDecoder.decodeCell(
      readSource(sceneArchive, roles[tripleName].ncer, tripleName .. " cells", versionId, Lz10),
      { label = tripleName .. " cells" }
    )
    Assert.isTrue(cells ~= nil, versionId .. ": " .. tripleName .. " cells decode (" .. tostring(cellsErr) .. ")")
    Assert.isTrue(#assert(cells).cells > 0, versionId .. ": " .. tripleName .. " keeps its source cells")
  end
  local doubleChars, doubleCharsErr = G2dDecoder.decodeChar(
    readSource(sceneArchive, roles.playerHudDoubleLeft.ncgr, "player left doubled HUD characters", versionId, Lz10),
    { label = "player left doubled HUD characters" }
  )
  Assert.isTrue(
    doubleChars ~= nil,
    versionId .. ": the doubled HUD characters decode (" .. tostring(doubleCharsErr) .. ")"
  )
  Assert.equal(assert(doubleChars).depth, 3, versionId .. ": the doubled HUD characters are 4bpp")
end

-- Narrow dump smoke for persistent scenes: one scene compile instead of
-- the whole-catalog compileGlobal plus six scene compiles. Time selection
-- and family separation are proven through the palette-variant formula
-- and member reads; geometry and determinism through one repeated scene
-- compile.
function T.persistent_scene_compiles_for_one_context(romFs, versionId)
  local compiler, cache = presentationBoundary(romFs, versionId)
  Assert.isTrue(type(compiler.compileScene) == "function", versionId .. ": the compiler exposes a scene entry point")
  local Sources = requireBoundary(
    "romdump.src.config.BattlePresentationSources",
    versionId .. ": no battle presentation source catalog selects scene members"
  )
  local Lz10 =
    requireBoundary("romdump.src.digest.Lz10", versionId .. ": no LZ unwrapper opens compressed source members")
  Assert.notNil(cache.parseSceneKey("general/grass/day"), versionId .. ": general/grass/day parses as a scene")
  Assert.isTrue(
    Sources.paletteVariant("general", "evening") ~= Sources.paletteVariant("general", "day"),
    versionId .. ": evening selection moves the outdoor palette"
  )
  Assert.isTrue(
    Sources.paletteVariant("general", "night") ~= Sources.paletteVariant("general", "day"),
    versionId .. ": night selection moves the outdoor palette"
  )
  Assert.equal(
    Sources.paletteVariant("cave_1", "evening"),
    Sources.paletteVariant("cave_1", "day"),
    versionId .. ": the indoor palette stays pinned across the time of day"
  )
  local lower = assert(romFs:openNarc(Sources.LOWER_NARC), versionId .. ": the lower-screen archive opens")
  local generalId = assert(Sources.backgroundId("general"), versionId .. ": general has a source background identity")
  local caveId = assert(Sources.backgroundId("cave_1"), versionId .. ": cave_1 has a source background identity")
  Assert.isTrue(caveId ~= generalId, versionId .. ": a second background family follows its own recipe")
  local dayPalette = readSource(
    lower,
    Sources.basePaletteMember(generalId, assert(Sources.paletteVariant("general", "day"))),
    "general day base palette",
    versionId,
    Lz10
  )
  local eveningPalette = readSource(
    lower,
    Sources.basePaletteMember(generalId, assert(Sources.paletteVariant("general", "evening"))),
    "general evening base palette",
    versionId,
    Lz10
  )
  Assert.isTrue(
    eveningPalette ~= dayPalette,
    versionId .. ": evening palette selection changes the composed scene input"
  )
  local generalChars = readSource(lower, Sources.baseCharMember(generalId), "general base characters", versionId, Lz10)
  local caveChars = readSource(lower, Sources.baseCharMember(caveId), "cave_1 base characters", versionId, Lz10)
  Assert.isTrue(caveChars ~= generalChars, versionId .. ": a second background family bakes its own characters")
  local day = assert(
    compiler.compileScene(romFs, { versionId = versionId }, "general/grass/day"),
    versionId .. ": general/grass/day compiles from the dump"
  )
  Assert.equal(day.key, "general/grass/day", versionId .. ": the scene record names its semantic key")
  Assert.equal(day.background, "general", versionId .. ": the scene record names its background")
  Assert.equal(day.canvasWidth, 512, versionId .. ": the persistent scene keeps its 512-wide source canvas")
  Assert.equal(day.canvasHeight, 256, versionId .. ": the persistent scene keeps its 256-high source canvas")
  Assert.notNil(day.image, versionId .. ": the scene record references its composed image")
  Assert.notNil(day.introImage, versionId .. ": the scene record includes its unbaked intro BG3 image")
  Assert.equal(day.introLayer.image, cache.sceneIntroImagePath(day.key))
  Assert.equal(day.introLayer.width, 512)
  Assert.equal(day.introLayer.height, 256)
  Assert.equal(day.terrainSprites.player.image, cache.sceneTerrainSpritePath(day.key, "player"))
  Assert.equal(day.terrainSprites.foe.image, cache.sceneTerrainSpritePath(day.key, "foe"))
  for _, side in ipairs({ "player", "foe" }) do
    local sprite = day.terrainSprites[side]
    Assert.equal(type(sprite.width), "number", versionId .. ": " .. side .. " terrain sprite has a raster width")
    Assert.equal(type(sprite.height), "number", versionId .. ": " .. side .. " terrain sprite has a raster height")
    Assert.equal(type(sprite.origin.x), "number", versionId .. ": " .. side .. " terrain sprite has an origin")
    Assert.equal(type(sprite.origin.y), "number", versionId .. ": " .. side .. " terrain sprite has an origin")
    Assert.equal(
      type(day.terrainSpritePixels[side]),
      "string",
      versionId .. ": " .. side .. " terrain pixels are staged"
    )
  end
  Assert.notNil(day.viewport, versionId .. ": the scene record maps its visible region")
  Assert.isTrue(
    day.viewport.x + day.viewport.width <= day.canvasWidth and day.viewport.y + day.viewport.height <= day.canvasHeight,
    versionId .. ": the visible region stays inside the source canvas"
  )
  local dayAgain = assert(
    compiler.compileScene(romFs, { versionId = versionId }, "general/grass/day"),
    versionId .. ": the scene recompiles from the dump"
  )
  Assert.equal(dayAgain.image, day.image, versionId .. ": scene compilation is deterministic")
end

-- The encounter animation plays two terrain particle sets chosen through the
-- retail gBattleEncounterTerrains table (grass 5, water 7, cave 17, sand 23,
-- building 11, great marsh 25), each as the member and its successor with
-- the retail per-member emitter counts. The compiled scene stages both sets
-- in start order with every texture image decoded to a PNG.
function T.encounter_particles_stage_the_terrain_member_pair_per_scene(romFs, versionId)
  local compiler, cache = presentationBoundary(romFs, versionId)
  local expected = {
    ["general/grass/day"] = { members = { 5, 6 }, emitters = { 5, 11 } },
    ["ocean/water/night"] = { members = { 7, 8 }, emitters = { 6, 7 } },
    ["cave_1/cave/day"] = { members = { 17, 18 }, emitters = { 2, 9 } },
    ["cave_2/cave/day"] = { members = { 17, 18 }, emitters = { 2, 9 } },
    ["general/sand/evening"] = { members = { 23, 24 }, emitters = { 1, 1 } },
    ["building_1/building/day"] = { members = { 11, 12 }, emitters = { 2, 1 } },
    ["general/great_marsh/day"] = { members = { 25, 26 }, emitters = { 1, 1 } },
  }
  local sceneKeys = {}
  for sceneKey in pairs(expected) do
    sceneKeys[#sceneKeys + 1] = sceneKey
  end
  table.sort(sceneKeys)
  for _, sceneKey in ipairs(sceneKeys) do
    local want = expected[sceneKey]
    local scene = assert(
      compiler.compileScene(romFs, { versionId = versionId }, sceneKey),
      versionId .. ": " .. sceneKey .. " compiles from the dump"
    )
    Assert.equal(#scene.encounterParticles, 2, versionId .. ": " .. sceneKey .. " stages two emitter sets")
    for setIndex, set in ipairs(scene.encounterParticles) do
      local source = scene.buildMetadata.encounterParticles.sets[setIndex]
      Assert.equal(
        source.member,
        want.members[setIndex],
        versionId .. ": " .. sceneKey .. " set " .. setIndex .. " selects its retail member"
      )
      Assert.equal(
        #set.emitters,
        want.emitters[setIndex],
        versionId .. ": " .. sceneKey .. " set " .. setIndex .. " keeps the member emitter count"
      )
      Assert.equal(set.startTick, setIndex == 1 and 1 or 20, versionId .. ": the sets start in retail order")
      for _, texture in ipairs(set.textures) do
        Assert.equal(texture.image, cache.sceneParticleTexturePath(sceneKey, setIndex, texture.id))
        Assert.notNil(
          scene.encounterParticleImages[texture.image],
          versionId .. ": " .. sceneKey .. " stages " .. texture.image
        )
      end
    end
  end
end

-- Every ordinary scene terrain compiles its encounter particles through the
-- retail gBattleEncounterTerrains table (indexed by terrain ordinal; the
-- bytes are the ROM's 24-entry table) and stages every texture it names.
function T.every_scene_terrain_maps_to_its_retail_encounter_members(romFs, versionId)
  local compiler, cache = presentationBoundary(romFs, versionId)
  local retailTable = { 9, 23, 5, 19, 13, 17, 15, 7, 21, 11, 25, 11, 11, 11, 11, 11, 11, 21 }
  Assert.equal(#cache.TERRAINS, #retailTable, versionId .. ": the scene terrains match the retail ordinals")
  for ordinal, terrain in ipairs(cache.TERRAINS) do
    local sceneKey = cache.sceneKey("general", terrain, "day")
    local scene = assert(
      compiler.compileScene(romFs, { versionId = versionId }, sceneKey),
      versionId .. ": " .. sceneKey .. " compiles from the dump"
    )
    local members = scene.buildMetadata.encounterParticles.sets
    Assert.deepEqual(
      { members[1].member, members[2].member },
      { retailTable[ordinal], retailTable[ordinal] + 1 },
      versionId .. ": " .. terrain .. " plays the retail member pair"
    )
  end
end

-- Admission is a static contract, not a decode result: the global bundle
-- publishes BattlePresentationCache.sceneInventory() verbatim, so this
-- test checks that inventory plus the production rejection path.
function T.effect_backgrounds_are_not_admitted_as_persistent_scenes(romFs, versionId)
  local compiler, cache = presentationBoundary(romFs, versionId)
  Assert.isTrue(type(cache.sceneInventory) == "function", versionId .. ": the cache exposes its scene inventory")
  local inventory = cache.sceneInventory()
  Assert.isTrue(type(inventory) == "table", versionId .. ": the cache inventories its scene keys")
  local backgrounds = {}
  for _, entry in ipairs(inventory) do
    Assert.isTrue(type(entry.key) == "string" and entry.key ~= "", versionId .. ": every scene entry carries a key")
    backgrounds[entry.background] = true
  end
  local expected = {
    "general",
    "ocean",
    "city",
    "forest",
    "mountain",
    "snow",
    "building_1",
    "building_2",
    "building_3",
    "cave_1",
    "cave_2",
    "cave_3",
    "will",
    "koga",
    "bruno",
    "karen",
    "lance",
    "distortion_world",
  }
  local ordered = {}
  for _, name in ipairs(expected) do
    ordered[#ordered + 1] = name
  end
  table.sort(ordered)
  Assert.keySet(
    backgrounds,
    table.concat(ordered, ","),
    versionId .. ": only the ordinary persistent backgrounds are admitted"
  )
  Assert.isNil(
    cache.parseSceneKey("effect/flash/day"),
    versionId .. ": the cache key parser rejects effect backgrounds"
  )
  Assert.isFalse(
    cache.validateSceneKey("effect/flash/day"),
    versionId .. ": the cache key validator rejects effect backgrounds"
  )
  local scene, err = compiler.compileScene(romFs, { versionId = versionId }, "effect/flash/day")
  Assert.isNil(scene, versionId .. ": an effect background must not compile as a persistent scene")
  Assert.notNil(err, versionId .. ": the rejected effect background explains itself")
end

-- The global catalog sits on the first encounter's critical path, so it
-- closes over the shared menu/HUD/transition/message sections only: each
-- move or battle animation compiles in its own on-demand effect job, never
-- inside the global compile.
function T.global_catalog_compiles_without_per_effect_closures(romFs, versionId)
  local compiler = presentationBoundary(romFs, versionId)
  local Schema = requireBoundary(
    "libs.assets.src.battle.BattlePresentationSchema",
    versionId .. ": no battle presentation schema validates the staged manifest"
  )
  local compileEffect = compiler.compileEffect
  local effectCompiles = 0
  compiler.compileEffect = function(...)
    effectCompiles = effectCompiles + 1
    return compileEffect(...)
  end
  local ok, bundle, compileErr = pcall(compiler.compileGlobal, romFs, { versionId = versionId })
  compiler.compileEffect = compileEffect
  if not ok then
    error(bundle, 0)
  end
  Assert.equal(effectCompiles, 0, versionId .. ": the global catalog compiles no per-effect closure")
  Assert.notNil(bundle, versionId .. ": the global catalog compiles from the dump (" .. tostring(compileErr) .. ")")
  local valid, schemaErr = Schema.isValidManifest(bundle.manifest)
  Assert.isTrue(valid, versionId .. ": the global manifest validates (" .. tostring(schemaErr) .. ")")
  local function assertPatchSourceIndices(source, label)
    Assert.equal(source.format, "source-index-rgba8", versionId .. ": " .. label .. " declares raw indices")
    Assert.equal(source.plane, "subBg", versionId .. ": " .. label .. " retains its lower BG plane")
    local bytes = bundle.rawFiles[source.path]
    Assert.equal(
      #bytes,
      source.width * source.height * 4,
      versionId .. ": " .. label .. " stages a pixel-aligned source map"
    )
    for offset = 1, #bytes, 4 do
      Assert.equal(string.byte(bytes, offset + 1), 0, versionId .. ": " .. label .. " has a zero green channel")
      Assert.equal(string.byte(bytes, offset + 2), 0, versionId .. ": " .. label .. " has a zero blue channel")
      local alpha = string.byte(bytes, offset + 3)
      Assert.isTrue(alpha == 0 or alpha == 255, versionId .. ": " .. label .. " keeps binary source coverage")
    end
  end
  local feedbackPatch
  for _, screen in ipairs(bundle.manifest.menus.command.screens) do
    for _, states in pairs(screen.feedback or {}) do
      for _, patch in pairs(states) do
        feedbackPatch = patch
        break
      end
      if feedbackPatch ~= nil then
        break
      end
    end
    if feedbackPatch ~= nil then
      break
    end
  end
  Assert.notNil(feedbackPatch, versionId .. ": at least one independent menu feedback patch is staged")
  assertPatchSourceIndices(assert(feedbackPatch).sourceIndices, "feedback patch")
  for slot, button in ipairs(assert(bundle.manifest.menus.moves.screens[1]).moveButtons) do
    assertPatchSourceIndices(button.sourceIndices.empty, "empty move button " .. slot)
    for typeKey, states in pairs(button.sourceIndices.types) do
      for state, source in pairs(states) do
        assertPatchSourceIndices(source, typeKey .. " " .. state .. " move button " .. slot)
      end
    end
  end
  local keypadCursor = bundle.manifest.hud.cursor
  local topLeft = keypadCursor.animations[1].frames[2]
  Assert.deepEqual(
    { topLeft.x, topLeft.y },
    { -1, -1 },
    versionId .. ": the cursor compiler preserves its second-frame NANR translation"
  )
  local wildRoute = bundle.manifest.transitions.routes["fallback/plain/day/wild"]
  local orderKey = wildRoute.assetGroups.wildCellOrders
  local orderResource = bundle.manifest.resources[orderKey]
  local orderPayload = bundle.resourcePayloads[orderResource.path]
  Assert.equal(
    orderResource.kind,
    "transition-data",
    versionId .. ": wild cell orders are staged as semantic route data"
  )
  Assert.equal(orderPayload.rowsReverse[1], 0, versionId .. ": row transition uses the source reverse order")
  Assert.equal(orderPayload.diagonalsB[24], 46, versionId .. ": cave transition uses the final source diagonal index")
  -- The Elite Four intro replays both transition particle members through
  -- the shared emitter simulation: each stages as emitter records over RGBA
  -- texture pixels, with the emitter counts the intro creates.
  local introRoute
  for _, route in pairs(bundle.manifest.transitions.routes) do
    if route.role == "trainer-intro" then
      introRoute = route
      break
    end
  end
  Assert.notNil(introRoute, versionId .. ": the catalog carries an Elite Four intro route")
  for name, emitterCount in pairs({ intro = 3, followup = 4 }) do
    local descriptor = bundle.manifest.resources[assert(introRoute).assetGroups.particles[name]]
    Assert.equal(descriptor.kind, "particle", versionId .. ": the " .. name .. " member stages as a particle set")
    Assert.equal(descriptor.geometry.emitterCount, emitterCount, versionId .. ": the " .. name .. " emitter count")
    local set = bundle.resourcePayloads[descriptor.path]
    Assert.equal(#set.emitters, emitterCount, versionId .. ": the " .. name .. " set stages its emitters")
    for _, texture in ipairs(set.textures) do
      Assert.equal(
        #texture.pixels,
        texture.width * texture.height * 4,
        versionId .. ": the " .. name .. " texture " .. texture.id .. " stages RGBA pixels"
      )
    end
  end
  -- Leader intros print GymLeaderIntroParams/EliteFourIntroParams.trainerId's
  -- name through the BG2 window in member 16's text colours; the rival
  -- intro buffers the saved rival name instead.
  local function stagedText(key)
    local entry = assert(bundle.manifest.messages.entries[key], versionId .. ": " .. key .. " is staged")
    local out = {}
    for _, token in ipairs(entry.tokens) do
      if token.kind == "glyph" then
        out[#out + 1] = token.text
      end
    end
    return table.concat(out)
  end
  for routeKey, name in pairs({ ["trainer/falkner"] = "Falkner", ["trainer/lance"] = "Lance" }) do
    local route = assert(bundle.manifest.transitions.routes[routeKey], versionId .. ": " .. routeKey .. " is staged")
    Assert.equal(stagedText(route.messages[1]), name, versionId .. ": " .. routeKey .. " prints its fixed trainer")
    for _, input in ipairs(route.requiredContext) do
      Assert.isTrue(input ~= "trainerName", versionId .. ": " .. routeKey .. " needs no runtime trainer name")
    end
    local palette = bundle.manifest.resources[route.assetGroups.nameWindow.palette]
    Assert.equal(palette.kind, "palette", versionId .. ": " .. routeKey .. " loads its name window palette")
  end
  local rival = bundle.manifest.transitions.routes["trainer/rival-or-passerby"]
  Assert.deepEqual(rival.messages, { "transition/rival-name" }, versionId .. ": the rival intro prints the rival name")
  -- Task-less Rocket executive routes print the launch trainer name through
  -- their name windows using the shared unsuffixed transition/trainer-name
  -- template, so each stages both its message demand and the trainerName context.
  for _, routeKey in ipairs({
    "trainer/petrel",
    "trainer/proton",
    "trainer/archer",
    "trainer/ariana",
    "trainer/rocket-boss",
  }) do
    local rocket = assert(bundle.manifest.transitions.routes[routeKey], versionId .. ": " .. routeKey .. " is staged")
    Assert.deepEqual(
      rocket.messages,
      { "transition/trainer-name" },
      versionId .. ": " .. routeKey .. " stages the shared launch name text"
    )
    local requiresTrainerName = false
    for _, input in ipairs(rocket.requiredContext) do
      if input == "trainerName" then
        requiresTrainerName = true
      end
    end
    Assert.isTrue(requiresTrainerName, versionId .. ": " .. routeKey .. " reads the launch trainer name")
  end
  local arrowMiddle = bundle.manifest.hud.arrow.cells[4].objs
  Assert.equal(arrowMiddle[1].tile, 8, versionId .. ": arrow mapping-1 cell normalizes the first doubled tile index")
  Assert.equal(arrowMiddle[2].tile, 12, versionId .. ": arrow mapping-1 cell normalizes the second doubled tile index")
  for _, key in ipairs({ "battle/bide-release", "battle/bide-release/wild", "battle/bide-release/foe" }) do
    local release = bundle.manifest.messages.entries[key]
    Assert.notNil(release, versionId .. ": " .. key .. " is staged from the battle message bank")
    local substitutions = 0
    for _, token in ipairs(release.tokens) do
      if token.kind == "substitution" then
        substitutions = substitutions + 1
      end
    end
    Assert.equal(substitutions, 1, versionId .. ": " .. key .. " takes one battler name")
  end
end

-- Every ball whose retail seal and burst members the runtime reproduces
-- stages both sets with their textures; the unrepresented ball keeps only
-- its sprite, and its exclusion is still warranted.
function T.ball_particles_stage_for_every_reproducible_ball(romFs, versionId)
  local compiler = requireBoundary("romdump.src.digest.battle.BattlePresentationCompiler", "compiler loads")
  local Sources = requireBoundary("romdump.src.config.BattlePresentationSources", "sources load")
  local entries, rasters = {}, {}
  for itemKey in pairs(Sources.BALL_PARTICLES.entries) do
    local leaf = compiler.compileBallForSelector(romFs, { versionId = versionId }, "ball:" .. itemKey)
    entries[leaf.selector] = leaf.entry
    for image, raster in pairs(leaf.rasterImages) do
      rasters[image] = raster
    end
  end
  for itemKey in pairs(Sources.BALL_PARTICLES.entries) do
    local entry = entries["ball:" .. itemKey]
    if Sources.BALL_PARTICLES.unrepresented[itemKey] ~= nil then
      Assert.isNil(entry.particles, versionId .. ": " .. itemKey .. " stages no particles")
    else
      local particles = entry.particles
      Assert.notNil(particles, versionId .. ": " .. itemKey .. " stages its particles")
      Assert.isTrue(particles.burstStartTick > 1, versionId .. ": " .. itemKey .. " waits for its opening frames")
      Assert.isTrue(particles.clickEmitter < #particles.burst.emitters, versionId .. ": the click emitter exists")
      for _, set in ipairs({ particles.seal, particles.burst }) do
        for _, texture in ipairs(set.textures) do
          Assert.notNil(rasters[texture.image], versionId .. ": " .. texture.image .. " stages")
        end
      end
    end
  end
  Assert.equal(
    entries["ball:POKE_BALL"].particles.burstStartTick,
    21,
    versionId .. ": ball opening is 20 ticks plus a step"
  )
end

-- Retail battle-bag screen (battle_bag_menu.c LoadBgGraphics plus the
-- overlay-8 window, hitbox, and entry-id tables): members decode through
-- the production G2D path, tables match their transcribed counts, and
-- the item-name template is msg 9 with twelve quantity slots.
function T.battle_bag_screen_decodes_from_source_members(romFs, versionId)
  local compiler = requireBoundary("romdump.src.digest.battle.BattlePresentationCompiler", "compiler loads")
  local ok, screen = pcall(compiler.compileBagScreen, romFs, { versionId = versionId })
  Assert.isTrue(ok, versionId .. ": the battle bag screen compiles (" .. tostring(screen) .. ")")
  assert(type(screen) == "table", "the battle bag screen compiled")
  Assert.equal(screen.rasterWidth, 512, versionId .. ": the bag screen tiles its three pages")
  Assert.equal(screen.rasterHeight, 512, versionId .. ": the bag screen tiles its three pages")
  Assert.isTrue(#screen.rasterPixels > 0, versionId .. ": the bag screen rasters pixels")
  Assert.isTrue(#screen.buttonTilemapBytes > 0, versionId .. ": the bag button tilemap stages")
  for key, count in pairs({ message = 1, useItem = 4, pocketMenu = 5, itemList = 26 }) do
    Assert.equal(#screen.windows[key], count, versionId .. ": bag window " .. key .. " keeps its count")
  end
  for key, count in pairs({ pocketMenu = 6, itemList = 9, useItem = 2 }) do
    Assert.equal(#screen.hitboxes[key], count, versionId .. ": bag hitbox " .. key .. " keeps its order")
  end
  Assert.deepEqual(screen.entryIds.name, { 9 }, versionId .. ": the item-name template is msg 9")
  Assert.equal(#screen.entryIds.quantity, 12, versionId .. ": twelve quantity slots stage")
  local first = screen.hitboxes.pocketMenu[1]
  Assert.deepEqual(
    { first.top, first.bottom, first.left, first.right },
    { 8, 79, 0, 127 },
    versionId .. ": the pocket-menu hit order matches retail"
  )
end

-- Counts the substitution slots in one staged message entry: template
-- keys expand exactly their source placeholders, labels carry none.
---@param entries table<string, table<string, unknown>> staged message entries under test
---@param key string semantic message key under test
---@return integer staged substitution slot count
local function stagedSubstitutions(entries, key)
  local entry = assert(entries[key], "the catalog stages " .. key)
  local tokens = assert(entry.tokens, key .. " carries its token stream") --[[@as table<integer, table<string, unknown>>]]
  local count = 0
  for _, token in ipairs(tokens) do
    if type(token) == "table" and token.kind == "substitution" then
      count = count + 1
    end
  end
  return count
end

-- Compiles the global catalog once for the message families below:
-- every wrapper key decodes from its staged result bank.
---@param romFs table open dump under test
---@param versionId string game version under test
---@return table<string, table<string, unknown>> staged message entries
local function partyMessageEntries(romFs, versionId)
  local compiler, _ = presentationBoundary(romFs, versionId)
  local ok, bundle, compileErr = pcall(compiler.compileGlobal, romFs, { versionId = versionId })
  Assert.isTrue(ok, versionId .. ": the global catalog compiles (" .. tostring(compileErr) .. ")")
  assert(bundle ~= nil, "the global catalog compiled")
  return assert(bundle.manifest.messages.entries, versionId .. ": the catalog stages message entries")
end

-- Falkner (trainer 20) displays his source name and carries
-- TRMSG_LAST_POKE and TRMSG_LAST_POKE_HALF in
-- the source pair table: the compiled trainer record names both kinds,
-- the runtime check selects the last-mon speech for his lone remaining
-- battler, and both speeches stage under his speech selector and decode
-- to printable text.
function T.leader_mid_battle_speeches_stage_and_resolve(romFs, versionId)
  local TrainerCatalogCompiler = require("romdump.src.digest.battle.TrainerCatalogCompiler")
  local HgssTrainerCatalog = require("libs.hgss.src.battle.HgssTrainerCatalog")
  local BattleTrainerMessages = require("game.hgss.src.battle.BattleTrainerMessages")
  local BattleStagedText = require("game.hgss.src.battle.BattleStagedText")
  local compiled = assert(TrainerCatalogCompiler.compileFromDump(romFs, { versionId = versionId }))
  local catalog = HgssTrainerCatalog.new(compiled)
  local falkner = assert(HgssTrainerCatalog.trainer(catalog, 20), versionId .. ": Falkner is a compiled trainer")
  Assert.deepEqual(falkner.nameReference, { name = "Falkner" }, versionId .. ": BufferTrainerName resolves Falkner")
  local kinds = {} ---@type integer[]
  for kind in pairs(falkner.fieldMessages) do
    kinds[#kinds + 1] = kind
  end
  Assert.notNil(falkner.fieldMessages[15], versionId .. ": Falkner carries TRMSG_LAST_POKE")
  Assert.notNil(falkner.fieldMessages[16], versionId .. ": Falkner carries TRMSG_LAST_POKE_HALF")
  local messages = BattleTrainerMessages.new(kinds)
  local snapshot = {
    participants = { [1] = { side = 1, roster = { 1 } }, [2] = { side = 2, roster = { 2, 3 } } },
    combatants = {
      [1] = { hp = 30, maxHp = 30, active = { activation = 1 } },
      [2] = { hp = 0, maxHp = 30 },
      [3] = { hp = 14, maxHp = 30, active = { activation = 2 } },
    },
  }
  Assert.equal(messages:check(snapshot), 15, versionId .. ": the lone battler announces itself first")
  Assert.equal(messages:check(snapshot), 16, versionId .. ": the last battler at half health speaks next")
  local compiler, _ = presentationBoundary(romFs, versionId)
  local ok, bundle, compileErr = pcall(compiler.compileGlobal, romFs, { versionId = versionId })
  Assert.isTrue(ok, versionId .. ": the global catalog compiles (" .. tostring(compileErr) .. ")")
  assert(bundle ~= nil, "the global catalog compiled")
  local speechKey = "battle/trainer-speech/" .. falkner.speechSelector
  for _, kind in ipairs({ 1, 15, 16 }) do
    local key = speechKey .. "/" .. tostring(kind)
    Assert.notNil(bundle.manifest.messages.entries[key], versionId .. ": Falkner's TRMSG " .. kind .. " speech stages")
    local text = BattleStagedText.decode(bundle.manifest, key, {})
    Assert.isTrue(text:match("%a") ~= nil, versionId .. ": Falkner's TRMSG " .. kind .. " speech decodes to text")
  end
  -- The catalog display name and the staged transition name share one
  -- normalization: both resolve the same source trainer-name record.
  for _, case in ipairs({ { id = 20, route = "trainer/falkner" }, { id = 0xF4, route = "trainer/lance" } }) do
    local trainer = assert(
      HgssTrainerCatalog.trainer(catalog, case.id),
      versionId .. ": trainer " .. case.id .. " is a compiled trainer"
    )
    local transition =
      assert(bundle.manifest.transitions.routes[case.route], versionId .. ": " .. case.route .. " is staged")
    local entryKey = assert(transition.messages, versionId .. ": " .. case.route .. " names its fixed trainer")[1]
    local entry = assert(bundle.manifest.messages.entries[entryKey], versionId .. ": " .. entryKey .. " is staged")
    local printed = {}
    for _, token in ipairs(entry.tokens) do
      if token.kind == "glyph" then
        printed[#printed + 1] = token.text
      end
    end
    Assert.equal(
      table.concat(printed),
      assert(trainer.nameReference, versionId .. ": trainer " .. case.id .. " names its display name").name,
      versionId .. ": " .. case.route .. " prints the catalog display name"
    )
  end
end

-- Retail battle-bag screen and its widgets stage together: three
-- SetPageBgOffset pages with staged images and provenance, the overlay-8
-- window/hitbox/entry-id tables, six list icon spots plus the fixed
-- last-used and use-item sprites, one tutorial finger spot per page with
-- its staged art, four cursor corners with advancing shimmer frames, one
-- button face per staged triple with inventoried dimensions, and the bag
-- and party printer palettes. One global compile proves the whole
-- browser bundle instead of one compile per widget.
function T.battle_bag_screen_and_widgets_stage_into_the_global_bundle(romFs, versionId)
  local compiler, _ = presentationBoundary(romFs, versionId)
  local Schema = requireBoundary(
    "libs.assets.src.battle.BattlePresentationSchema",
    versionId .. ": no battle presentation schema validates the staged manifest"
  )
  local Sources = requireBoundary(
    "romdump.src.config.BattlePresentationSources",
    versionId .. ": no battle sources name the bag tables"
  )
  local ok, bundle, compileErr = pcall(compiler.compileGlobal, romFs, { versionId = versionId })
  Assert.isTrue(ok, versionId .. ": the global catalog compiles (" .. tostring(compileErr) .. ")")
  assert(bundle ~= nil, "the global catalog compiled")
  local bag = assert(bundle.manifest.bag, versionId .. ": the global bundle stages the retail bag screen")
  local pages = assert(bag.pages, versionId .. ": the bag stages its pages")
  Assert.equal(#pages, 3, versionId .. ": the bag stages its three SetPageBgOffset pages")
  local images = assert(bundle.manifest.menus.images, versionId .. ": the catalog stages its menu image inventory")
  for index, page in ipairs(pages) do
    Assert.notNil(images[page.image], versionId .. ": bag page " .. index .. " stages its image")
  end
  for key, count in pairs({ message = 1, useItem = 4, pocketMenu = 5, itemList = 26 }) do
    Assert.equal(
      #assert(bag.windows, "the bag stages its windows")[key],
      count,
      versionId .. ": staged bag window " .. key .. " keeps its count"
    )
  end
  for key, count in pairs({ pocketMenu = 6, itemList = 9, useItem = 2 }) do
    Assert.equal(
      #assert(bag.hitboxes, "the bag stages its hitboxes")[key],
      count,
      versionId .. ": staged bag hitbox " .. key .. " keeps its order"
    )
  end
  Assert.deepEqual(
    assert(bag.entryIds, "the bag stages its entry ids").name,
    { 9 },
    versionId .. ": the staged item-name template is msg 9"
  )
  Assert.equal(#bag.entryIds.quantity, 12, versionId .. ": twelve staged quantity slots stage")
  local list = assert(
    assert(bag.icons, versionId .. ": the bag stages its item icon spots").list,
    versionId .. ": the bag stages its list icon spots"
  )
  Assert.equal(#list, 6, versionId .. ": the bag stages six list icon spots")
  Assert.deepEqual({ list[1].x, list[1].y }, { 44, 45 }, versionId .. ": the first list icon spot matches retail")
  Assert.deepEqual({ list[6].x, list[6].y }, { 172, 141 }, versionId .. ": the last list icon spot matches retail")
  Assert.deepEqual(
    { bag.icons.lastUsed.x, bag.icons.lastUsed.y },
    { 24, 178 },
    versionId .. ": the last-used spot matches retail"
  )
  Assert.deepEqual(
    { bag.icons.useItem.x, bag.icons.useItem.y },
    { 40, 44 },
    versionId .. ": the use-item spot matches retail"
  )
  local fingers = assert(bag.tutorialFinger, versionId .. ": the bag stages its tutorial finger spots")
  Assert.equal(#fingers, 3, versionId .. ": the bag stages one finger spot per browser page")
  Assert.deepEqual(
    { fingers[1].x, fingers[1].y },
    { 192, 24 },
    versionId .. ": the pocket-menu finger spot matches retail"
  )
  local finger = assert(bag.finger, versionId .. ": the global bundle stages the finger art")
  Assert.isTrue(type(finger.image) == "string", versionId .. ": the finger stages its image")
  Assert.notNil(images[finger.image], versionId .. ": the finger image is inventoried")
  local cursor = assert(bag.cursor, versionId .. ": the global bundle stages the cursor corners")
  for _, corner in ipairs({ "tl", "tr", "bl", "br" }) do
    local record = assert(cursor[corner], versionId .. ": the cursor stages its " .. corner .. " corner")
    Assert.notNil(images[record.image], versionId .. ": the " .. corner .. " corner image is inventoried")
    Assert.isTrue(
      #assert(record.frames, "the corner stages frames") >= 1,
      versionId .. ": the " .. corner .. " corner stages at least one frame"
    )
  end
  local faces = assert(bag.buttons, versionId .. ": the bag stages its button faces")
  local expected = {}
  for _, staged in ipairs(Sources.BAG_BUTTON_FACES.staged) do
    for _, frame in ipairs(staged.frames) do
      for _, bank in ipairs(staged.banks) do
        expected[staged.button .. ":" .. frame .. ":" .. bank] = true
      end
    end
  end
  Assert.equal(#faces, 0 + (function()
    local n = 0
    for _ in pairs(expected) do
      n = n + 1
    end
    return n
  end)(), versionId .. ": every staged button face stages exactly once")
  local roles = assert(bundle.manifest.messages.roles, versionId .. ": the catalog stages its text roles")
  Assert.equal(
    #assert(roles.bag.palette.colors),
    192,
    versionId .. ": the bag palette stages twelve sixteen-color banks"
  )
  Assert.equal(
    #assert(roles.party.palette.colors),
    256,
    versionId .. ": the party palette stages sixteen sixteen-color banks"
  )
  Assert.equal(bundle.provenance.bag.archive, "NARC_a_0_7_7", versionId .. ": the bag names its screen archive")
  local valid, schemaErr = Schema.isValidManifest(bundle.manifest)
  Assert.isTrue(valid, versionId .. ": the global manifest validates (" .. tostring(schemaErr) .. ")")
end

-- Retail battle-bag and battle-party words stage with their source
-- placeholders: pocket names, list headers, USE, page templates, every
-- TryUseItem refusal, and the party summary/move families. One global
-- compile proves the whole message bundle instead of one compile per
-- word family.
function T.battle_bag_and_party_messages_stage_with_source_placeholders(romFs, versionId)
  local entries = partyMessageEntries(romFs, versionId)
  for _, key in ipairs({
    "battle/bag/pocket/hp-pp",
    "battle/bag/use",
    "battle/bag/page/slash",
    "battle/bag/message/embargo",
    "battle/bag/message/no-stealing",
    "battle/party/stat/hp",
    "battle/party/move/pp",
    "battle/party/ability/name",
    "battle/party/item/name",
    "battle/party/stat/level-value",
    "battle/party/stat/exp-value",
    "battle/party/stat/hp-current",
    "battle/party/stat/attack-value",
    "battle/party/move/pp-current",
    "battle/party/move/power-value",
  }) do
    Assert.notNil(entries[key], versionId .. ": " .. key .. " stages from its source bank")
  end
  Assert.equal(
    stagedSubstitutions(entries, "battle/bag/message/no-aim-doubles"),
    0,
    versionId .. ": doubles aim carries no placeholder"
  )
  Assert.equal(
    stagedSubstitutions(entries, "battle/bag/message/embargo"),
    2,
    versionId .. ": embargo names its move and mon"
  )
  Assert.equal(
    stagedSubstitutions(entries, "battle/bag/message/no-stealing"),
    1,
    versionId .. ": trainer escapes name the player"
  )
  Assert.equal(
    stagedSubstitutions(entries, "battle/narration/identified"),
    2,
    versionId .. ": identification names its attacker and defender"
  )
  Assert.equal(
    stagedSubstitutions(entries, "battle/narration/aimed"),
    2,
    versionId .. ": the aim line names its attacker and defender"
  )
  for slot = 0, 5 do
    Assert.equal(
      stagedSubstitutions(entries, "battle/party/mon-name/" .. slot),
      1,
      versionId .. ": mon-name " .. slot .. " carries its nickname"
    )
  end
  for slot = 0, 4 do
    Assert.equal(
      stagedSubstitutions(entries, "battle/party/move-name/" .. slot),
      1,
      versionId .. ": move-name " .. slot .. " carries its name"
    )
  end
  Assert.equal(
    stagedSubstitutions(entries, "battle/party/gender/male"),
    0,
    versionId .. ": the male symbol carries no placeholder"
  )
  Assert.equal(
    stagedSubstitutions(entries, "battle/party/stat/level"),
    0,
    versionId .. ": the level label carries no placeholder"
  )
  Assert.equal(
    stagedSubstitutions(entries, "battle/party/stat/hp-slash"),
    0,
    versionId .. ": the HP slash carries no placeholder"
  )
  Assert.equal(
    stagedSubstitutions(entries, "battle/party/move/pp-slash"),
    0,
    versionId .. ": the PP slash carries no placeholder"
  )
end

-- Retail battle-party screen (battle_party_menu.c
-- BattlePartyMenu_LoadBgGraphics plus LoadPageTilemaps and the transcribed
-- window/hitbox/button/cursor tables): members decode through the production
-- G2D path, pages stage under semantic keys, and the staged font-bank
-- palette patch matches the screen member colors it transcribes.
-- Retail summary experience-bar cells (battle_party_menu.c
-- DrawExpBar/SetExpBarTile): the eight track cells repaint through
-- tiles 0x16-0x1E of the shared characters at the track palette bank.
-- Each staged level reproduces its source tile exactly: grey borders,
-- blue fill over cream remainder, cream below the bar.
function T.battle_party_exp_tiles_stage_the_draw_exp_bar_cells(romFs, versionId)
  local compiler = requireBoundary(
    "romdump.src.digest.battle.BattlePresentationCompiler",
    versionId .. ": no battle presentation compiler stages the exp tiles"
  )
  local staged = {}
  local ok, section = pcall(compiler.compilePartyScreens, romFs, function(name, pixels, width, height)
    staged[name] = { pixels = pixels, width = width, height = height }
  end)
  Assert.isTrue(ok, versionId .. ": the party screens compile (" .. tostring(section) .. ")")
  assert(type(section) == "table", "the party screens compiled")
  Assert.equal(
    #assert(section.expTiles, versionId .. ": the party stages its exp tiles"),
    9,
    versionId .. ": nine fill levels stage"
  )
  local function pixel(tile, x, y)
    local o = (y * tile.width + x) * 4 + 1
    return string.byte(tile.pixels, o, o + 3)
  end
  local function rowBytes(tile, y)
    local parts = {}
    for x = 0, tile.width - 1 do
      local r, g, b, a = pixel(tile, x, y)
      parts[#parts + 1] = string.format("%02X%02X%02X%02X", r, g, b, a)
    end
    return table.concat(parts, " ")
  end
  for level = 0, 8 do
    local tile = assert(staged["party-exp-" .. tostring(level)], versionId .. ": level " .. level .. " stages")
    Assert.equal(tile.width, 8, versionId .. ": level " .. level .. " spans one tile")
    Assert.equal(tile.height, 8, versionId .. ": level " .. level .. " spans one tile")
    Assert.equal(#tile.pixels, 256, versionId .. ": level " .. level .. " rasters RGBA pixels")
  end
  local empty = staged["party-exp-0"]
  local full = staged["party-exp-8"]
  local grey = "4A4A4AFF"
  Assert.equal(rowBytes(empty, 0), string.rep(grey .. " ", 7) .. grey, versionId .. ": the empty top border stays grey")
  Assert.equal(
    rowBytes(empty, 5),
    string.rep(grey .. " ", 7) .. grey,
    versionId .. ": the empty bottom border stays grey"
  )
  Assert.equal(rowBytes(full, 0), string.rep(grey .. " ", 7) .. grey, versionId .. ": the full top border stays grey")
  local cream = "FFF7E6FF"
  Assert.equal(rowBytes(empty, 2), string.rep(cream .. " ", 7) .. cream, versionId .. ": the empty body stays cream")
  local darkBlue = "006BE6FF"
  Assert.equal(
    rowBytes(full, 1),
    string.rep(darkBlue .. " ", 7) .. darkBlue,
    versionId .. ": the full row fills dark blue"
  )
  local blue = "529CFFFF"
  Assert.equal(rowBytes(full, 2), string.rep(blue .. " ", 7) .. blue, versionId .. ": the full body fills blue")
  Assert.isTrue(rowBytes(empty, 1) ~= rowBytes(full, 1), versionId .. ": empty and full levels paint different fills")
end

function T.battle_party_screen_decodes_from_source_members(romFs, versionId)
  local compiler = requireBoundary("romdump.src.digest.battle.BattlePresentationCompiler", "compiler loads")
  local Sources = requireBoundary("romdump.src.config.BattlePresentationSources", "sources load")
  Assert.isTrue(
    type(compiler.compilePartyScreen) == "function",
    versionId .. ": the compiler exposes a battle-party screen entry point"
  )
  local party = assert(Sources.PARTY_SCREEN, versionId .. ": the source catalog carries its party screen")
  Assert.equal(party.archive, "NARC_a_0_7_1", versionId .. ": the party screen names its archive")
  Assert.equal(#party.pages, 10, versionId .. ": the party screen keeps its ten page pairs")
  local ok, screen = pcall(compiler.compilePartyScreen, romFs, { versionId = versionId })
  Assert.isTrue(ok, versionId .. ": the battle party screen compiles (" .. tostring(screen) .. ")")
  assert(type(screen) == "table", "the battle party screen compiled")
  local expectedKeys = {
    "party:page/party-list",
    "party:page/mon-menu",
    "party:page/summary",
    "party:page/check-moves",
    "party:page/move-detail",
  }
  Assert.equal(#screen.pages, 10, versionId .. ": the party screen keeps its ten page pairs")
  for index, key in ipairs(expectedKeys) do
    Assert.equal(screen.pages[index].key, key, versionId .. ": page " .. (index - 1) .. " stages its semantic key")
  end
  for index, page in ipairs(screen.pages) do
    Assert.equal(#page.layers, 2, versionId .. ": page " .. page.key .. " keeps its two tilemap layers")
    for _, layer in ipairs(page.layers) do
      Assert.equal(layer.width, 256, versionId .. ": page " .. page.key .. " keeps its 256-wide layer")
      Assert.equal(layer.height, 192, versionId .. ": page " .. page.key .. " keeps its 192-high layer")
      Assert.isTrue(#layer.pixels > 0, versionId .. ": page " .. page.key .. " rasters pixels")
    end
  end
  for key, count in pairs({ base = 2, partyList = 6, monMenu = 4, summary = 35, checkMoves = 11, moveDetail = 17 }) do
    Assert.equal(#screen.windows[key], count, versionId .. ": party window " .. key .. " keeps its count")
  end
  for key, count in pairs({ restorePP = 5, learnMove = 6, forgetMove = 12, contestForgetMove = 7 }) do
    Assert.equal(
      #assert(screen.windows[key], versionId .. ": party window " .. key .. " stages"),
      count,
      versionId .. ": party window " .. key .. " keeps its AddPageWindows count"
    )
  end
  for key, count in pairs({ partyList = 6, monMenu = 3, summary = 3, checkMoves = 7, moveDetail = 4 }) do
    Assert.equal(#screen.hitboxes[key], count, versionId .. ": party hitbox " .. key .. " keeps its order")
  end
  for key, count in pairs({ restorePP = 4, learnMove = 6, forgetMove = 2 }) do
    Assert.equal(
      #assert(screen.hitboxes[key], versionId .. ": party hitbox " .. key .. " stages"),
      count,
      versionId .. ": party hitbox " .. key .. " keeps its Handle input order"
    )
  end
  Assert.isNil(
    screen.hitboxes.learnMoveContest,
    versionId .. ": the contest learn page reuses the learn-move hitbox table"
  )
  Assert.isNil(
    screen.hitboxes.forgetMoveContest,
    versionId .. ": the contest forget page reuses the forget-move hitbox table"
  )
  Assert.equal(#screen.buttonRects, 34, versionId .. ": the party keeps its 34 button rects")
  for key, count in pairs({ partyList = 7, monMenu = 4, summary = 4, checkMoves = 8, moveDetail = 5 }) do
    Assert.equal(#screen.cursorBoxes[key], count, versionId .. ": party cursor " .. key .. " keeps its boxes")
  end
  for key, count in pairs({ restorePP = 5, learnMove = 7, forgetMove = 3 }) do
    Assert.equal(
      #assert(screen.cursorBoxes[key], versionId .. ": party cursor " .. key .. " stages"),
      count,
      versionId .. ": party cursor " .. key .. " keeps its page boxes"
    )
  end
  Assert.deepEqual(
    screen.cursorBoxes.learnMoveContest,
    screen.cursorBoxes.learnMove,
    versionId .. ": the contest learn page aliases the learn-move cursor boxes"
  )
  Assert.deepEqual(
    screen.cursorBoxes.forgetMoveContest,
    screen.cursorBoxes.forgetMove,
    versionId .. ": the contest forget page aliases the forget-move cursor boxes"
  )
  local positions = assert(screen.spritePositions, versionId .. ": the party screen stages its sprite icon positions")
  for key, count in pairs({
    listIcons = 6,
    listStatusIcons = 6,
    summaryTypes = 2,
    checkMovesTypes = 2,
    checkMovesMoves = 4,
    moveDetailTypes = 2,
    learnMoveTypes = 2,
    learnMoveMoves = 5,
    forgetMoveTypes = 2,
  }) do
    Assert.equal(
      #assert(positions[key], versionId .. ": sprite positions " .. key .. " stage"),
      count,
      versionId .. ": sprite positions " .. key .. " keep their source count"
    )
  end
  Assert.deepEqual(
    { positions.listIcons[1].x, positions.listIcons[1].y },
    { 16, 16 },
    versionId .. ": the first list icon spot matches retail"
  )
  Assert.deepEqual(
    { positions.listIcons[6].x, positions.listIcons[6].y },
    { 144, 120 },
    versionId .. ": the last list icon spot matches retail"
  )
  Assert.deepEqual(
    { positions.listStatusIcons[1].x, positions.listStatusIcons[1].y },
    { 28, 40 },
    versionId .. ": the first list status spot matches retail"
  )
  Assert.deepEqual(
    { positions.checkMovesMoves[4].x, positions.checkMovesMoves[4].y },
    { 152, 128 },
    versionId .. ": the last check-moves icon spot matches retail"
  )
  Assert.deepEqual(
    { positions.learnMoveMoves[5].x, positions.learnMoveMoves[5].y },
    { 88, 176 },
    versionId .. ": the new-move icon spot matches retail"
  )
  local fixed = assert(positions.fixed, versionId .. ": the sprite positions stage their fixed anchors")
  Assert.deepEqual({ fixed.monIcon.x, fixed.monIcon.y }, { 24, 12 }, versionId .. ": the mon icon anchor")
  Assert.deepEqual({ fixed.statusIcon.x, fixed.statusIcon.y }, { 198, 20 }, versionId .. ": the status icon anchor")
  Assert.deepEqual({ fixed.monMenuIcon.x, fixed.monMenuIcon.y }, { 128, 72 }, versionId .. ": the mon-menu icon anchor")
  Assert.deepEqual(
    { fixed.summaryHeldItem.x, fixed.summaryHeldItem.y },
    { 20, 132 },
    versionId .. ": the summary held-item anchor"
  )
  Assert.deepEqual(
    { fixed.moveDetailMoveIcon.x, fixed.moveDetailMoveIcon.y },
    { 136, 48 },
    versionId .. ": the move-detail move icon anchor"
  )
  Assert.deepEqual(
    { fixed.categoryIcon.x, fixed.categoryIcon.y },
    { 24, 88 },
    versionId .. ": the category icon anchor"
  )
  Assert.deepEqual({ fixed.heldItemDelta.x, fixed.heldItemDelta.y }, { 8, 8 }, versionId .. ": the held-item delta")
  Assert.deepEqual({ fixed.capsuleDelta.x, fixed.capsuleDelta.y }, { 16, 8 }, versionId .. ": the capsule delta")
  local first = screen.hitboxes.partyList[1]
  Assert.deepEqual(
    { first.top, first.bottom, first.left, first.right },
    { 0, 47, 0, 127 },
    versionId .. ": the party-list hit order matches retail"
  )
end

-- Retail battle-party screen and its widgets stage into the global bundle:
-- ten LoadPageTilemaps page pairs with staged images and provenance, the
-- transcribed window/hitbox/button-rect/cursor-box tables, one button face
-- per staged triple with inventoried dimensions, and the font-bank palette
-- patch matching the screen member colors behind the gender symbols.
function T.battle_party_screen_and_widgets_stage_into_the_global_bundle(romFs, versionId)
  local compiler, _ = presentationBoundary(romFs, versionId)
  local Schema = requireBoundary(
    "libs.assets.src.battle.BattlePresentationSchema",
    versionId .. ": no battle presentation schema validates the staged manifest"
  )
  local Sources = requireBoundary(
    "romdump.src.config.BattlePresentationSources",
    versionId .. ": no battle sources name the party tables"
  )
  local G2dDecoder = requireBoundary(
    "romdump.src.digest.ui.G2dDecoder",
    versionId .. ": no G2D decoder proves the party palette members decode"
  )
  local Lz10 =
    requireBoundary("romdump.src.digest.Lz10", versionId .. ": no LZ unwrapper opens compressed source members")
  local ok, bundle, compileErr = pcall(compiler.compileGlobal, romFs, { versionId = versionId })
  Assert.isTrue(ok, versionId .. ": the global catalog compiles (" .. tostring(compileErr) .. ")")
  assert(bundle ~= nil, "the global catalog compiled")
  local party = assert(bundle.manifest.party, versionId .. ": the global bundle stages the retail party screen")
  local pages = assert(party.pages, versionId .. ": the party stages its pages")
  Assert.equal(#pages, 10, versionId .. ": the party stages its ten LoadPageTilemaps pairs")
  local images = assert(bundle.manifest.menus.images, versionId .. ": the catalog stages its menu image inventory")
  local stagedKeys = {}
  for index, page in ipairs(pages) do
    Assert.isTrue(
      type(page.key) == "string" and page.key ~= "",
      versionId .. ": party page " .. index .. " names its key"
    )
    stagedKeys[page.key] = true
    for _, layer in ipairs(assert(page.layers, versionId .. ": party page " .. page.key .. " stages its layers")) do
      Assert.notNil(images[layer.image], versionId .. ": party page " .. page.key .. " stages its layer image")
    end
  end
  for _, key in ipairs({
    "party:page/party-list",
    "party:page/mon-menu",
    "party:page/summary",
    "party:page/check-moves",
    "party:page/move-detail",
  }) do
    Assert.isTrue(stagedKeys[key] == true, versionId .. ": " .. key .. " stages into the bundle")
  end
  for key, count in pairs({ base = 2, partyList = 6, monMenu = 4, summary = 35, checkMoves = 11, moveDetail = 17 }) do
    Assert.equal(
      #assert(party.windows, "the party stages its windows")[key],
      count,
      versionId .. ": staged party window " .. key .. " keeps its count"
    )
  end
  for key, count in pairs({ restorePP = 5, learnMove = 6, forgetMove = 12, contestForgetMove = 7 }) do
    Assert.equal(
      #assert(party.windows, "the party stages its windows")[key],
      count,
      versionId .. ": staged party window " .. key .. " keeps its AddPageWindows count"
    )
  end
  for key, count in pairs({ partyList = 6, monMenu = 3, summary = 3, checkMoves = 7, moveDetail = 4 }) do
    Assert.equal(
      #assert(party.hitboxes, "the party stages its hitboxes")[key],
      count,
      versionId .. ": staged party hitbox " .. key .. " keeps its order"
    )
  end
  for key, count in pairs({ restorePP = 4, learnMove = 6, forgetMove = 2 }) do
    Assert.equal(
      #assert(party.hitboxes, "the party stages its hitboxes")[key],
      count,
      versionId .. ": staged party hitbox " .. key .. " keeps its Handle input order"
    )
  end
  Assert.isNil(
    party.hitboxes.learnMoveContest,
    versionId .. ": the staged contest learn page reuses the learn-move hitbox table"
  )
  Assert.isNil(
    party.hitboxes.forgetMoveContest,
    versionId .. ": the staged contest forget page reuses the forget-move hitbox table"
  )
  for key, count in pairs({ restorePP = 5, learnMove = 7, forgetMove = 3, learnMoveContest = 7, forgetMoveContest = 3 }) do
    Assert.equal(
      #assert(party.cursorBoxes, "the party stages its cursor boxes")[key],
      count,
      versionId .. ": staged party cursor " .. key .. " keeps its page boxes"
    )
  end
  Assert.deepEqual(
    party.cursorBoxes.learnMoveContest,
    party.cursorBoxes.learnMove,
    versionId .. ": the staged contest learn page aliases the learn-move cursor boxes"
  )
  Assert.deepEqual(
    party.cursorBoxes.forgetMoveContest,
    party.cursorBoxes.forgetMove,
    versionId .. ": the staged contest forget page aliases the forget-move cursor boxes"
  )
  local stagedPositions =
    assert(party.spritePositions, versionId .. ": the staged party carries its sprite icon positions")
  for key, count in pairs({
    listIcons = 6,
    listStatusIcons = 6,
    summaryTypes = 2,
    checkMovesTypes = 2,
    checkMovesMoves = 4,
    moveDetailTypes = 2,
    learnMoveTypes = 2,
    learnMoveMoves = 5,
    forgetMoveTypes = 2,
  }) do
    Assert.equal(
      #assert(stagedPositions[key], versionId .. ": staged sprite positions " .. key .. " stage"),
      count,
      versionId .. ": staged sprite positions " .. key .. " keep their source count"
    )
  end
  Assert.deepEqual(
    { stagedPositions.learnMoveMoves[5].x, stagedPositions.learnMoveMoves[5].y },
    { 88, 176 },
    versionId .. ": the staged new-move icon spot matches retail"
  )
  Assert.equal(
    #assert(party.buttonRects, "the party stages its button rects"),
    34,
    versionId .. ": the staged party keeps its 34 button rects"
  )
  local faces = assert(party.buttons, versionId .. ": the party stages its button faces")
  local expected = {}
  for _, staged in ipairs(Sources.PARTY_BUTTON_FACES.staged) do
    for _, frame in ipairs(staged.frames) do
      for _, variant in ipairs(staged.variants) do
        expected[staged.button .. ":" .. frame .. ":" .. variant] = true
      end
    end
  end
  local faceCount = 0
  for _ in pairs(expected) do
    faceCount = faceCount + 1
  end
  Assert.equal(#faces, faceCount, versionId .. ": every staged button face stages exactly once")
  local expTiles = assert(party.expTiles, versionId .. ": the party stages its experience-bar tiles")
  Assert.equal(#expTiles, 9, versionId .. ": the nine DrawExpBar fill levels stage")
  local seenLevels = {}
  for _, tile in ipairs(expTiles) do
    Assert.isTrue(type(tile.level) == "number", versionId .. ": exp tiles name their level")
    seenLevels[tile.level] = true
    Assert.notNil(images[tile.image], versionId .. ": exp level " .. tostring(tile.level) .. " stages its image")
  end
  for level = 0, 8 do
    Assert.isTrue(seenLevels[level] == true, versionId .. ": exp level " .. level .. " stages exactly once")
  end
  -- The staged party palette mirrors the hardware SUB_BG file: sixteen
  -- banks from the screen member while bank 13 carries the font member
  -- plus the four patched screen slots the loader writes there
  -- (gender-symbol colors 154-157 of member 23 landing on font slots
  -- 7/8 and 3/4); every staged bank matches the dump.
  local partySource = assert(Sources.PARTY_SCREEN, versionId .. ": the source catalog carries its party screen")
  local partyPalette =
    assert(bundle.manifest.messages.roles.party.palette, versionId .. ": the catalog stages its party printer palette")
  Assert.equal(#partyPalette.colors, 256, versionId .. ": the party palette stages sixteen sixteen-color banks")
  local screenArchive = assert(Sources.TEXT_PALETTES.party.base, versionId .. ": the party palette names its base")
  Assert.equal(screenArchive.narc, "NARC_a_0_7_1", versionId .. ": the party base names the screen archive")
  Assert.equal(screenArchive.member, 23, versionId .. ": the party base names the screen palette member")
  local fontBank = assert(Sources.TEXT_PALETTES.party.fontBank, versionId .. ": the party palette names its font bank")
  Assert.equal(fontBank.bank, 13, versionId .. ": the font bank overwrites SUB_BG bank 13")
  local archive = assert(romFs:openNarc(partySource.archive), versionId .. ": the party screen archive opens")
  local screenPalette = assert(
    G2dDecoder.decodePalette(
      readSource(archive, partySource.palette, "party screen palette", versionId, Lz10),
      { label = "party screen palette" }
    ),
    versionId .. ": the party screen palette decodes"
  )
  local patch = assert(Sources.TEXT_PALETTES.party.patch, versionId .. ": the party palette names its patch")
  for slot, sourceIndex in pairs(patch.slots) do
    local want =
      assert(screenPalette.colors[sourceIndex + 1], versionId .. ": the screen member carries color " .. sourceIndex)
    -- The patch lands in the font bank (SUB_BG bank 13), not bank 0.
    local got =
      assert(partyPalette.colors[13 * 16 + slot + 1], versionId .. ": the staged bank 13 carries slot " .. slot)
    Assert.deepEqual(
      { got.r, got.g, got.b },
      { want.r, want.g, want.b },
      versionId .. ": staged party bank-13 slot " .. slot .. " matches screen color " .. sourceIndex
    )
  end
  -- Banks outside the font overwrite reproduce the screen member
  -- exactly (bank 9 carries the mon-menu/move/button window ink).
  local fontMember = assert(romFs:openNarc("NARC_graphic_font"), versionId .. ": the font archive opens")
  local fontPalette = assert(
    G2dDecoder.decodePalette(readSource(fontMember, 7, "party font palette", versionId, Lz10), { label = "party font" }),
    versionId .. ": the party font palette decodes"
  )
  for slot = 0, 15 do
    if patch.slots[slot] == nil then
      local want = assert(fontPalette.colors[slot + 1], versionId .. ": the font member carries color " .. slot)
      local got =
        assert(partyPalette.colors[13 * 16 + slot + 1], versionId .. ": the staged bank 13 carries font slot " .. slot)
      Assert.deepEqual(
        { got.r, got.g, got.b },
        { want.r, want.g, want.b },
        versionId .. ": staged party bank-13 slot " .. slot .. " matches the font member"
      )
    end
  end
  for _, bank in ipairs({ 0, 9 }) do
    for slot = 0, 15 do
      local want = assert(
        screenPalette.colors[bank * 16 + slot + 1],
        versionId .. ": the screen member carries bank " .. bank .. " slot " .. slot
      )
      local got = assert(
        partyPalette.colors[bank * 16 + slot + 1],
        versionId .. ": the staged bank " .. bank .. " carries slot " .. slot
      )
      Assert.deepEqual(
        { got.r, got.g, got.b },
        { want.r, want.g, want.b },
        versionId .. ": staged party bank " .. bank .. " slot " .. slot .. " matches the screen member"
      )
    end
  end
  Assert.equal(bundle.provenance.party.archive, "NARC_a_0_7_1", versionId .. ": the party names its screen archive")
  local valid, schemaErr = Schema.isValidManifest(bundle.manifest)
  Assert.isTrue(valid, versionId .. ": the global manifest validates (" .. tostring(schemaErr) .. ")")
end

-- The safari ball-counter bar stages from its own source role beside
-- the ordinary HUD sections: one sprite section with its palette and
-- source-index map, the two native text windows over their exact
-- tile spans, and the localized label and remaining-count messages.
function T.safari_ball_counter_stages_the_source_bar_from_the_dump(romFs, versionId)
  local compiler = presentationBoundary(romFs, versionId)
  local Schema = requireBoundary(
    "libs.assets.src.battle.BattlePresentationSchema",
    versionId .. ": no battle presentation schema validates the staged manifest"
  )
  local ok, bundle, compileErr = pcall(compiler.compileGlobal, romFs, { versionId = versionId })
  if not ok then
    error(bundle, 0)
  end
  Assert.notNil(bundle, versionId .. ": the global catalog compiles from the dump (" .. tostring(compileErr) .. ")")
  assert(bundle ~= nil, "the global catalog compiles")
  local hud = assert(bundle.manifest.hud, versionId .. ": the global manifest carries its HUD sections")
  local safari = hud.safari
  Assert.notNil(safari, versionId .. ": the global catalog stages the safari ball-counter bar beside the ordinary HUD")
  safari = assert(safari)
  Assert.isTrue(type(safari.image) == "string" and safari.image ~= "", versionId .. ": the safari bar stages its image")
  Assert.isTrue(type(safari.cells) == "table" and #safari.cells > 0, versionId .. ": the safari bar stages its cells")
  Assert.notNil(safari.animation, versionId .. ": the safari bar stages its animation")
  Assert.equal(
    #assert(safari.palette and safari.palette.colors, versionId .. ": the safari bar stages its palette"),
    16,
    versionId .. ": the safari bar palette is one sixteen-color source bank"
  )
  Assert.notNil(safari.paletteSource, versionId .. ": the safari bar keeps its source palette words")
  local sourceIndices = assert(safari.sourceIndices, versionId .. ": the safari bar stages its source-index map")
  Assert.equal(sourceIndices.format, "source-index-rgba8", versionId .. ": the safari bar declares raw indices")
  Assert.equal(
    #assert(bundle.rawFiles[sourceIndices.path], versionId .. ": the safari source-index bytes stage"),
    sourceIndices.width * sourceIndices.height * 4,
    versionId .. ": the safari source-index map is pixel aligned"
  )
  local function assertWindow(family, expectedSpans, label)
    local records = assert(hud.patchSpans[family], versionId .. ": the " .. label .. " window stages its spans")
    Assert.equal(#records, 1, versionId .. ": the " .. label .. " window carries one native side-type record")
    Assert.equal(records[1].sideType, 6, versionId .. ": the " .. label .. " window is the safari bar type")
    Assert.deepEqual(
      records[1].spans,
      expectedSpans,
      versionId .. ": the " .. label .. " window keeps its native spans"
    )
    local covered, seen = 0, {}
    for _, span in ipairs(expectedSpans) do
      covered = covered + span.count
      for offset = 0, span.count - 1 do
        local tile = span.tile + offset
        Assert.isTrue(seen[tile] ~= true, versionId .. ": the " .. label .. " window covers tile " .. tile .. " once")
        seen[tile] = true
      end
    end
    Assert.equal(covered, 26, versionId .. ": the " .. label .. " window covers its thirteen-by-two tiles")
  end
  assertWindow(
    "safariLabel",
    { { tile = 18, count = 6 }, { tile = 26, count = 6 }, { tile = 80, count = 7 }, { tile = 88, count = 7 } },
    "ball label"
  )
  assertWindow(
    "safariRemaining",
    { { tile = 34, count = 6 }, { tile = 42, count = 6 }, { tile = 96, count = 7 }, { tile = 104, count = 7 } },
    "balls remaining"
  )
  Assert.notNil(
    bundle.manifest.messages.entries["label/safari-balls"],
    versionId .. ": the localized safari balls label stages"
  )
  Assert.notNil(
    bundle.manifest.messages.entries["status/safari-balls-remaining"],
    versionId .. ": the localized remaining-balls message stages"
  )
  local valid, schemaErr = Schema.isValidManifest(bundle.manifest)
  Assert.isTrue(
    valid,
    versionId .. ": the global manifest with the safari bar validates (" .. tostring(schemaErr) .. ")"
  )
end

-- The thrown bait and mud sprite stages from its own source rows
-- beside the ball-counter HUD: exactly the bait and mud records,
-- each with flight and landed source sequences over one
-- sixteen-word source palette, every frame's source-index bytes
-- staged pixel aligned, and the whole global manifest validating.
function T.safari_thrown_bait_and_mud_stage_their_source_sprites_from_the_dump(romFs, versionId)
  local compiler = presentationBoundary(romFs, versionId)
  local Schema = requireBoundary(
    "libs.assets.src.battle.BattlePresentationSchema",
    versionId .. ": no battle presentation schema validates the staged manifest"
  )
  local ok, bundle, compileErr = pcall(compiler.compileGlobal, romFs, { versionId = versionId })
  if not ok then
    error(bundle, 0)
  end
  Assert.notNil(bundle, versionId .. ": the global catalog compiles from the dump (" .. tostring(compileErr) .. ")")
  assert(bundle ~= nil, "the global catalog compiles")
  local projectiles =
    assert(bundle.manifest.safariProjectiles, versionId .. ": the global manifest stages the safari projectile sprites")
  local recordKeys = {}
  for key in pairs(projectiles) do
    recordKeys[#recordKeys + 1] = key
  end
  table.sort(recordKeys)
  Assert.deepEqual(recordKeys, { "bait", "mud" }, versionId .. ": exactly the bait and mud projectiles stage")
  -- The dump's own sequence facts: both flights loop forward from
  -- cell zero, so a landed rebind never inherits a backward
  -- direction from retail art; the general controller contract
  -- still covers schema-supported clips that do.
  local expectedClips = {
    bait = {
      flight = { playMode = "forward_loop", loopStartFrameIdx = 0, durations = { 2, 2, 2, 2 } },
      landed = { playMode = "forward", loopStartFrameIdx = 0, durations = { 6, 6, 6, 50 } },
    },
    mud = {
      flight = { playMode = "forward_loop", loopStartFrameIdx = 0, durations = { 2, 2, 2, 2 } },
      landed = { playMode = "forward", loopStartFrameIdx = 0, durations = { 60 } },
    },
  }
  for _, key in ipairs({ "bait", "mud" }) do
    local record = projectiles[key]
    Assert.isNil(record.paletteSource, versionId .. ": the " .. key .. " projectile stages no encounter palette bank")
    for clipName, clip in pairs({ flight = record.flight, landed = record.landed }) do
      local frames = assert(clip and clip.frames, versionId .. ": the " .. key .. " " .. clipName .. " clip stages")
      local expected = expectedClips[key][clipName]
      Assert.equal(
        clip.playMode,
        expected.playMode,
        versionId .. ": the " .. key .. " " .. clipName .. " clip keeps its source play mode"
      )
      Assert.equal(
        clip.loopStartFrameIdx,
        expected.loopStartFrameIdx,
        versionId .. ": the " .. key .. " " .. clipName .. " clip keeps its source loop start"
      )
      Assert.isTrue(#frames > 0, versionId .. ": the " .. key .. " " .. clipName .. " clip carries source cells")
      local durations = {}
      for _, frame in ipairs(frames) do
        durations[#durations + 1] = frame.durationTicks
      end
      Assert.deepEqual(
        durations,
        expected.durations,
        versionId .. ": the " .. key .. " " .. clipName .. " clip keeps its source cell durations"
      )
      for index, frame in ipairs(frames) do
        local label = versionId .. ": the " .. key .. " " .. clipName .. " cell " .. index
        Assert.equal(
          frame.drawableKey,
          "safari-projectile:" .. key .. ":" .. clipName .. ":" .. (index - 1),
          label .. " keeps its semantic projectile identity"
        )
        Assert.isTrue(type(frame.image) == "string" and frame.image ~= "", label .. " stages its image")
        Assert.isTrue(type(frame.width) == "number" and frame.width > 0, label .. " keeps its source width")
        Assert.isTrue(type(frame.height) == "number" and frame.height > 0, label .. " keeps its source height")
        Assert.isTrue(
          type(frame.durationTicks) == "number" and frame.durationTicks % 1 == 0 and frame.durationTicks > 0,
          label .. " keeps its source duration"
        )
        Assert.isNil(frame.sourceIndices, label .. " stages no source-index map beside its color cell")
      end
    end
  end
  local valid, schemaErr = Schema.isValidManifest(bundle.manifest)
  Assert.isTrue(
    valid,
    versionId .. ": the global manifest with the safari projectiles validates (" .. tostring(schemaErr) .. ")"
  )
end

return RomSuite.fromFacts(T)
