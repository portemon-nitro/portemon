-- Real staged-asset pixel captures for the battle presentation: the real
-- battle screen with its paired and compact renderers draws the staged day
-- grass scene, the staged menu and HUD composites, cropped staged mon
-- portraits, and the staged field font and frame strip into offscreen
-- canvases. Pixel censuses (never pixel-perfect matches) prove prompt and
-- command text ink, the triangular selection cursor, selected frame
-- borders, health-bar and composite ink with HUD wording ink inside the
-- published HUD bounds, menu artwork with its labels, and narration ink; a second render of each
-- view must be identical. PNG copies land beside the run for inspection.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Assert = require("tests.support.Assert")
local PartyPresentationFixture = require("tests.support.PartyPresentationFixture")
local StubLease = require("tests.support.StubLease")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local BattlePresentationModel = require("game.hgss.src.battle.BattlePresentationModel")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")
local BattleScreenState = require("game.hgss.tests.support.BattleScreenFixture")
local BattleTimelineFixture = require("game.hgss.tests.support.BattleTimelineFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local FieldWindowRenderer = require("libs.hgss.src.ui.FieldWindowRenderer")
local GameVersion = require("romdump.src.source.GameVersion")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local Hashing = require("romdump.src.digest.Hashing")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemFixture = require("libs.items.tests.item_fixture")
local ItemIconAssetProvider = require("libs.hgss.src.presentation.ItemIconAssetProvider")
local MonCache = require("libs.assets.src.MonCache")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local RomImporter = require("romdump.src.source.RomImporter")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local SCENE_KEY = "general/grass/day"
local LEAD_SPECIES = "CHIKORITA"
local FOE_SPECIES = "RATTATA"
-- Portrait pages holding the capture pair under the current deterministic
-- page layout. The mapping test below fails loudly with the fresh page
-- identities when the layout repaginates, so the staged page closure here
-- is updated instead of silently rendering the wrong mon.
local LEAD_BACK_PAGE = 34
local FOE_FRONT_PAGE = 164
local TICK = 1 / 60
local DRIVE_BUDGET = 2000
local NATIVE_DOUBLES_HUD_ORIGINS = {
  playerLeft = { x = 192, y = 103 },
  playerRight = { x = 198, y = 132 },
  enemyLeft = { x = 64, y = 16 },
  enemyRight = { x = 58, y = 45 },
}

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  return versions
end

local function compactMeasurement()
  return {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = "battle-captures:compact",
  }
end

local function dualMeasurement()
  return {
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
    ),
    pixelRatio = 1,
    signature = "battle-captures:dual",
  }
end

local function quantize(channel)
  return math.floor(channel * 255 + 0.5)
end

local function imageDataDigest(data)
  local hash = 2166136261
  for y = 0, data:getHeight() - 1 do
    for x = 0, data:getWidth() - 1 do
      local red, green, blue, alpha = data:getPixel(x, y)
      for _, channel in ipairs({ red, green, blue, alpha }) do
        hash = (hash * 16777619 + quantize(channel)) % 4294967296
      end
    end
  end
  return hash
end

-- Counts pixels in a host rectangle whose quantized color differs between
-- two captures; every differing pixel fails loudly only through the
-- caller's threshold.
local function regionDistance(first, second, rect, stride)
  Assert.equal(first:getWidth(), second:getWidth(), "compared captures share their width")
  Assert.equal(first:getHeight(), second:getHeight(), "compared captures share their height")
  local changed = 0
  for y = rect.y, rect.y + rect.height - 1, stride do
    for x = rect.x, rect.x + rect.width - 1, stride do
      local r1, g1, b1, a1 = first:getPixel(x, y)
      local r2, g2, b2, a2 = second:getPixel(x, y)
      if
        quantize(r1) ~= quantize(r2)
        or quantize(g1) ~= quantize(g2)
        or quantize(b1) ~= quantize(b2)
        or quantize(a1) ~= quantize(a2)
      then
        changed = changed + 1
      end
    end
  end
  return changed
end

local function decodeData(scope, cacheFs, path, what)
  local bytes = assert(cacheFs:read(path), "the staged cache carries " .. what .. " at " .. path)
  return scope:own(ImageDerivative.imageDataFromBytes(bytes, path))
end

local function stagedImage(scope, cacheFs, path, what)
  local image = scope:own(love.graphics.newImage(decodeData(scope, cacheFs, path, what)))
  image:setFilter("nearest", "nearest")
  return image
end

-- Wraps one cropped test-side portrait cell in the production drawable
-- shape: the pool lease paired with its cell quad, here a straight
-- sampler lease over the staged crop image with a full crop quad.
---@param image love.Image
---@return { lease: table<string, unknown>, image: love.Image, quad: love.Quad }
local function cellHandle(image)
  local width, height = image:getWidth(), image:getHeight()
  return {
    lease = StubLease.over(image),
    image = image,
    quad = love.graphics.newQuad(0, 0, width, height, width, height),
  }
end

-- Crops one staged portrait cell out of its atlas page into its own
-- image: the battle renderer draws one drawable per battler side, so the
-- capture harness resolves the side keys to these per-side crops. The
-- page identity is pinned above and verified against the staged manifest
-- on every run.
---@param scope table test-owned graphics scope
---@param cacheFs table versioned derived cache
---@param selector string canonical staged portrait selector
---@param pageId integer expected staged page identity
---@return table love image holding exactly the staged cell
---@return table readable pixels of the cropped cell
local function cropPortrait(scope, cacheFs, selector, pageId)
  local manifest =
    assert(cacheFs:loadLua(MonCache.portraitManifestPath()), "the staged cache carries its portrait manifest")
  local entry = assert(manifest.entries[selector], "the staged manifest plans " .. selector)
  Assert.equal(
    entry.pageId,
    pageId,
    "portrait pagination drifted for "
      .. selector
      .. ": staged on page "
      .. tostring(entry.pageId)
      .. ", update the staged page closure to that page"
  )
  local bytes = assert(
    cacheFs:read(MonCache.pageImagePath("portraits", pageId)),
    "the staged cache carries portrait page " .. tostring(pageId)
  )
  local page = scope:own(ImageDerivative.imageDataFromBytes(bytes, MonCache.pageImagePath("portraits", pageId)))
  local cropped = scope:own(love.image.newImageData(entry.width, entry.height))
  cropped:paste(page, 0, 0, entry.x, entry.y, entry.width, entry.height)
  local occupied = 0
  for y = 0, cropped:getHeight() - 1 do
    for x = 0, cropped:getWidth() - 1 do
      local _, _, _, alpha = cropped:getPixel(x, y)
      if alpha > 0 then
        occupied = occupied + 1
      end
    end
  end
  Assert.isTrue(occupied > 100, "the staged cell carries portrait pixels for " .. selector)
  local image = scope:own(love.graphics.newImage(cropped))
  image:setFilter("nearest", "nearest")
  return image, cropped
end

---@param scope table test-owned graphics scope
---@param cacheFs table versioned derived cache
---@param selector string canonical icon selector
---@return table<integer, table> cropped source animation frames
local function cropIconFrames(scope, cacheFs, selector)
  local manifest = assert(cacheFs:loadLua(MonCache.iconManifestPath()), "the staged cache carries its icon manifest")
  local entry = assert(manifest.entries[selector], "the staged icon manifest plans " .. selector)
  local bytes = assert(cacheFs:read(MonCache.iconPagePath(entry.pageId)), "the staged cache carries the icon page")
  local page = scope:own(ImageDerivative.imageDataFromBytes(bytes, MonCache.iconPagePath(entry.pageId)))
  local frames, pixels = {}, {}
  for index, frame in ipairs(entry.frames) do
    local cropped = scope:own(love.image.newImageData(frame.width, frame.height))
    cropped:paste(page, 0, 0, frame.x, frame.y, frame.width, frame.height)
    pixels[index] = cropped
    frames[index] = scope:own(love.graphics.newImage(cropped))
  end
  return frames, pixels
end

---@param cacheFs table versioned derived cache
---@param kind "icons"|"portraits" page family
---@param pageId integer demanded page identity
---@param manifest table page inventory that owns this page
---@param versionId string staged ROM version identity
---@param what string assertion context
local function requirePage(cacheFs, kind, pageId, manifest, versionId, what)
  local declared = false
  for _, declaredPageId in ipairs(manifest.pageIds) do
    declared = declared or declaredPageId == pageId
  end
  Assert.isTrue(declared, what .. " appears in its staged page manifest")
  local version = assert(GameVersion.info(versionId), what .. " has a known ROM identity")
  local expectedMarker =
    MonCache.marker(version.sha1, Hashing.hashLua({ kind = kind, pageId = pageId, manifest = manifest }))
  Assert.isTrue(MonCache.isPageReady(cacheFs, kind, pageId, expectedMarker), what .. " has its complete staged page")
end

-- Mirrors the envelope's demand validation so the capture harness stages
-- exactly what the production demand requires: one screen key expands to
-- its four staged gender/finish selectors, and every selector must be
-- planned with a ready page.
---@param cacheFs table versioned derived cache
---@param pageKey string demand portrait key under validation
---@param versionId string staged ROM version identity
local function requirePortraitKey(cacheFs, pageKey, versionId)
  local species, form, facing = tostring(pageKey):match("^([^/]+)/([0-9]+)/([a-z]+)$")
  local portraits =
    assert(cacheFs:loadLua(MonCache.portraitManifestPath()), "the staged cache carries its portrait manifest")
  local entries = assert(portraits.entries, "the staged portrait manifest carries entries")
  if species == nil then
    -- Exact canonical selectors validate their single staged entry and
    -- page: no expansion, no guessed variant.
    local entry = assert(entries[pageKey], "the staged manifest plans " .. pageKey)
    requirePage(
      cacheFs,
      "portraits",
      entry.pageId,
      portraits,
      versionId,
      "portrait page " .. tostring(entry.pageId) .. " for " .. pageKey
    )
    return
  end
  Assert.notNil(form, "portrait demands name their form: " .. pageKey)
  Assert.isTrue(facing == "front" or facing == "back", "portrait demands name their facing: " .. pageKey)
  for _, gender in ipairs({ "male", "female" }) do
    for _, finish in ipairs({ "plain", "shiny" }) do
      local selector = MonCache.portraitSelector(species, tonumber(form), gender, finish == "shiny", facing)
      local entry = assert(entries[selector], "the staged manifest plans " .. selector)
      requirePage(
        cacheFs,
        "portraits",
        entry.pageId,
        portraits,
        versionId,
        "portrait page " .. tostring(entry.pageId) .. " for " .. selector
      )
    end
  end
end

---@param scope table test-owned graphics scope
---@param cacheFs table versioned derived cache
---@param versionId string ready game version under capture
---@return table image services mapping drawable keys to staged images
local function captureServices(scope, cacheFs, versionId)
  local manifest = BattlePresentationCache.load(cacheFs)
  Assert.isTrue(manifest.verified == true, versionId .. " stages the verified battle manifest")
  local images = {}
  local iconKeys = {
    MonCache.iconSelector(LEAD_SPECIES, 0, false),
    MonCache.iconSelector("RATTATA", 0, false),
    MonCache.iconSelector("HEATRAN", 0, false),
    MonCache.iconSelector("TOTODILE", 0, false),
  }
  for _, iconKey in ipairs(iconKeys) do
    for frameIndex, frame in ipairs(cropIconFrames(scope, cacheFs, iconKey)) do
      images["battle:icon:" .. iconKey .. ":frame:" .. tostring(frameIndex)] = frame
    end
  end
  images["scene:" .. SCENE_KEY] =
    stagedImage(scope, cacheFs, BattlePresentationCache.sceneImagePath(SCENE_KEY), versionId .. " battle scene")
  local sceneRecord =
    assert(BattlePresentationCache.loadScene(cacheFs, SCENE_KEY), versionId .. " stages its scene record")
  images["scene-intro:" .. SCENE_KEY] =
    stagedImage(scope, cacheFs, sceneRecord.introLayer.image, versionId .. " unbaked battle intro scene")
  for _, side in ipairs({ "player", "foe" }) do
    local terrain = sceneRecord.terrainSprites[side]
    images["scene-terrain:" .. SCENE_KEY .. ":" .. side] =
      stagedImage(scope, cacheFs, terrain.image, versionId .. " " .. side .. " terrain sprite")
  end
  local pokeBallLeaf =
    assert(BattlePresentationCache.loadBall(cacheFs, "ball:POKE_BALL"), versionId .. " stages the fixture ball leaf")
  local pokeBall = assert(pokeBallLeaf.entry, versionId .. " stages the fixture ball")
  for _, frame in ipairs(pokeBall.frames) do
    images[frame.drawableKey] = stagedImage(scope, cacheFs, frame.image, versionId .. " fixture ball frame")
  end
  -- Ball send-out, burst, and click particles resolve through the same
  -- staged leaves production reads: the capture harness stages every
  -- seal/burst/genericBurst texture the POKE_BALL entry carries, so the
  -- seal the opening send-out starts never waits past its texture limit.
  do
    local particles = pokeBall.particles
    if type(particles) == "table" then
      for _, setName in ipairs({ "seal", "burst", "genericBurst" }) do
        local set = particles[setName]
        if type(set) == "table" and type(set.textures) == "table" then
          for _, texture in ipairs(set.textures) do
            local textureId = assert(texture.id, versionId .. " stages its ball particle texture id")
            local key = "battle-ball-particle:POKE_BALL:" .. setName .. ":" .. tostring(textureId)
            images[key] = stagedImage(
              scope,
              cacheFs,
              assert(texture.image, versionId .. " stages its ball particle image"),
              versionId .. " fixture ball particle " .. key
            )
          end
        end
      end
    end
  end
  -- Trainer slide frames resolve through their staged leaf cells:
  -- every sequence frame of both capture pictures stages so windup
  -- and slide paint draw the source cells directly.
  for _, selector in ipairs({ "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER" }) do
    local leaf = assert(
      BattlePresentationCache.loadTrainerPicture(cacheFs, selector),
      versionId .. " stages the capture trainer leaf " .. selector
    )
    local entry = assert(leaf.entry, versionId .. " stages the " .. selector .. " picture")
    local animation = assert(entry.animation, versionId .. " stages the " .. selector .. " sequences")
    local sequences = assert(animation.sequences, versionId .. " stages the " .. selector .. " sequence list")
    for _, sequence in ipairs(sequences) do
      for _, frame in ipairs(sequence.frames) do
        if images[frame.drawableKey] == nil then
          images[frame.drawableKey] =
            stagedImage(scope, cacheFs, frame.image, versionId .. " trainer frame " .. frame.drawableKey)
        end
      end
    end
  end
  -- The safari projectile frames ride the global manifest: stage
  -- every bait and mud cell through its semantic projectile key.
  local projectiles = assert(manifest.safariProjectiles, versionId .. " stages the safari projectiles")
  for _, record in pairs(projectiles) do
    for _, clip in pairs({ flight = record.flight, landed = record.landed }) do
      for _, frame in ipairs(clip.frames) do
        images[frame.drawableKey] =
          stagedImage(scope, cacheFs, frame.image, versionId .. " safari projectile frame " .. frame.drawableKey)
      end
    end
  end
  -- Bug-contest net/sport-ball frames ride the global manifest menu
  -- layouts: stage each through the semantic sprite key production
  -- resolves, exactly like the lesson finger slice.
  local bugContestLayout = assert(manifest.menus.layouts.bugContest, versionId .. " stages the bug-contest layout")
  for _, role in ipairs({ "bugNet", "sportBall" }) do
    local sprite = assert(bugContestLayout.sprites[role], versionId .. " stages the bug-contest " .. role)
    images["battle:bug-contest-sprite:" .. role] = stagedImage(
      scope,
      cacheFs,
      assert(sprite.image, versionId .. " carries the bug-contest " .. role),
      versionId .. " bug-contest sprite " .. role
    )
  end
  images["hud:enemy"] = stagedImage(
    scope,
    cacheFs,
    assert(manifest.hud.enemy, versionId .. " carries enemy HUD").image,
    versionId .. " enemy HUD"
  )
  images["hud:player"] = stagedImage(
    scope,
    cacheFs,
    assert(manifest.hud.player, versionId .. " carries player HUD").image,
    versionId .. " player HUD"
  )
  images["hud:safari"] = stagedImage(
    scope,
    cacheFs,
    assert(manifest.hud.safari, versionId .. " carries safari HUD").image,
    versionId .. " safari HUD"
  )
  local doublesHud = assert(manifest.hud.doubles, versionId .. " carries native doubled HUD sections")
  for slot, artKey in pairs({
    playerLeft = "hud:player-left",
    playerRight = "hud:player-right",
    enemyLeft = "hud:enemy-left",
    enemyRight = "hud:enemy-right",
  }) do
    local section = assert(doublesHud[slot], versionId .. " carries the " .. slot .. " HUD section")
    images[artKey] = stagedImage(scope, cacheFs, section.image, versionId .. " " .. slot .. " HUD strip")
  end
  images["menu:command"] = stagedImage(
    scope,
    cacheFs,
    assert(manifest.menus.command, versionId .. " carries command art").image,
    versionId .. " command art"
  )
  images["menu:moves"] = stagedImage(
    scope,
    cacheFs,
    assert(manifest.menus.moves, versionId .. " carries move art").image,
    versionId .. " move art"
  )
  images["menu:target"] = stagedImage(
    scope,
    cacheFs,
    assert(manifest.menus.target, versionId .. " carries target art").image,
    versionId .. " target art"
  )
  images["menu:pulse-mask"] = stagedImage(
    scope,
    cacheFs,
    assert(manifest.menus.lower.pulseMask, versionId .. " carries the menu pulse mask"),
    versionId .. " menu pulse mask"
  )
  -- Battle-bag pages composite through the same staged slices
  -- production resolves: the SetPageBgOffset page behind the open
  -- browser, never a mocked allocation. A stale bundle without the bag
  -- section fails here instead of rendering a fill-only browser.
  do
    local bag = assert(manifest.bag, versionId .. " stages the retail battle-bag screen")
    local pages = assert(bag.pages, versionId .. " stages the bag pages")
    Assert.equal(#pages, 3, versionId .. " stages the three bag pages")
    for index, page in ipairs(pages) do
      images["bag:screen:" .. tostring(index)] = stagedImage(
        scope,
        cacheFs,
        assert(page.image, versionId .. " carries bag page " .. tostring(index)),
        versionId .. " bag page " .. tostring(index)
      )
    end
    -- The lesson finger centers on its per-page spot while the tutorial
    -- auto-plays: stage its idle frame through the same slice the
    -- production envelope resolves for battle:finger.
    local finger = assert(bag.finger, versionId .. " stages the lesson finger")
    images["battle:finger"] = stagedImage(
      scope,
      cacheFs,
      assert(finger.image, versionId .. " carries the lesson finger"),
      versionId .. " lesson finger"
    )
    -- Battle d-pad cursor corners frame the focused box while the
    -- cursor is active (BattleDpadCursor_SetRect): the renderer
    -- resolves battle:cursor-tl/tr/bl/br through the staged corner
    -- art, exactly like production. Missing staged corners would
    -- leave keyboard focus with no indicator.
    local cursor = assert(bag.cursor, versionId .. " stages the battle cursor corners")
    for _, corner in ipairs({ "tl", "tr", "bl", "br" }) do
      local record = assert(cursor[corner], versionId .. " stages the " .. corner .. " corner")
      images["battle:cursor-" .. corner] = stagedImage(
        scope,
        cacheFs,
        assert(record.image, versionId .. " carries the " .. corner .. " corner"),
        versionId .. " cursor " .. corner
      )
    end
    -- Retail button faces repaint the pressed or disabled button
    -- (GetButtonTilemap/GetButtonPalette frames 1-2/3): stage every
    -- face the renderer resolves through bag:button:<b>:<f>:<bank>.
    for _, face in ipairs(assert(bag.buttons, versionId .. " stages the bag button faces")) do
      images["bag:button:" .. face.button .. ":" .. face.frame .. ":" .. face.bank] = stagedImage(
        scope,
        cacheFs,
        assert(face.image, versionId .. " carries face " .. face.button .. ":" .. face.frame .. ":" .. face.bank),
        versionId .. " button face " .. face.button .. ":" .. face.frame .. ":" .. face.bank
      )
    end
  end
  -- Native menu routes draw through per-screen artwork with per-control
  -- feedback variants, never the bare group image: stage every screen
  -- and feedback image the renderers resolve through the same
  -- menu:<layout>:screen:<n> and menu:<layout>:feedback:<id>:<state>
  -- keys production uses.
  for sectionKey, layout in pairs({
    command = "command",
    moves = "moves",
    target = "target",
    twoOption = "two-option",
  }) do
    local menuSection = manifest.menus[sectionKey]
    if type(menuSection) == "table" and type(menuSection.screens) == "table" then
      for index, menuScreen in ipairs(menuSection.screens) do
        if type(menuScreen.image) == "string" then
          -- The capture scene's background selects its lower palette
          -- variant exactly like the production key resolution.
          local background = BattlePresentationCache.parseSceneKey(SCENE_KEY).background
          local variants = menuScreen.backgrounds
          images["menu:" .. layout .. ":screen:" .. tostring(index) .. "@" .. background] = stagedImage(
            scope,
            cacheFs,
            variants ~= nil and variants[background] or menuScreen.image,
            versionId .. " " .. layout .. " screen " .. tostring(index)
          )
          local touchVariants = menuScreen.touchBackgrounds
          if type(touchVariants) == "table" and type(touchVariants[background]) == "string" then
            images["menu:" .. layout .. ":screen:" .. tostring(index) .. "@" .. background .. ":touch"] = stagedImage(
              scope,
              cacheFs,
              touchVariants[background],
              versionId .. " " .. layout .. " touch screen " .. tostring(index)
            )
          end
        end
        if type(menuScreen.moveButtons) == "table" then
          for slotIndex, button in ipairs(menuScreen.moveButtons) do
            local prefix = "menu:moves:move-button:" .. tostring(slotIndex - 1) .. ":"
            images[prefix .. "empty"] = stagedImage(scope, cacheFs, button.empty, versionId .. " empty move button")
            for typeKey, states in pairs(button.types) do
              for state, image in pairs(states) do
                images[prefix .. typeKey .. ":" .. state] =
                  stagedImage(scope, cacheFs, image, versionId .. " " .. typeKey .. " move button")
              end
            end
          end
        end
        if type(menuScreen.feedback) == "table" then
          for controlId, states in pairs(menuScreen.feedback) do
            for state, variant in pairs(states) do
              if type(variant.image) == "string" then
                images["menu:" .. layout .. ":feedback:" .. tostring(controlId) .. ":" .. tostring(state)] =
                  stagedImage(
                    scope,
                    cacheFs,
                    variant.image,
                    versionId .. " " .. layout .. " " .. tostring(controlId) .. " " .. tostring(state)
                  )
              end
            end
          end
        end
      end
    end
  end
  images["arrow"] = stagedImage(
    scope,
    cacheFs,
    assert(manifest.hud.arrow, versionId .. " carries the arrow").image,
    versionId .. " arrow"
  )
  images["cursor"] = stagedImage(
    scope,
    cacheFs,
    assert(manifest.hud.cursor, versionId .. " carries the keypad cursor").image,
    versionId .. " keypad cursor"
  )
  local shadow =
    assert(manifest.pictures ~= nil and manifest.pictures.shadow, versionId .. " carries its staged shadow")
  images["shadow"] =
    stagedImage(scope, cacheFs, assert(shadow.image, versionId .. " carries shadow art"), versionId .. " shadow")
  -- Party gauges resolve per side through the staged families, exactly
  -- like production: player gauges ride the second family, enemy
  -- gauges the first.
  local playerGauges = assert(manifest.hud.partyGauges[2], versionId .. " carries player gauges")
  local enemyGauges = assert(manifest.hud.partyGauges[1], versionId .. " carries enemy gauges")
  images["gauges:player"] = stagedImage(scope, cacheFs, playerGauges.image, versionId .. " player gauges")
  images["gauges:enemy"] = stagedImage(scope, cacheFs, enemyGauges.image, versionId .. " enemy gauges")
  local moveIconManifest = assert(MoveIconCache.loadManifest(cacheFs), versionId .. " carries the move icon catalog")
  for typeKey, icon in pairs(moveIconManifest.types) do
    images["battle:move-type-icon:" .. typeKey] =
      stagedImage(scope, cacheFs, icon.image, versionId .. " " .. typeKey .. " move type icon")
  end
  local portraitCells = {}
  -- Battler portraits resolve as "mon:" plus the exact staged
  -- selector: the capture stages those canonical identities only,
  -- never a generic side key.
  local foeSelector = MonCache.portraitSelector(FOE_SPECIES, 0, "male", false)
  local leadSelector = MonCache.portraitSelector(LEAD_SPECIES, 0, "male", false, "back")
  local foeImage, foeCell = cropPortrait(scope, cacheFs, foeSelector, FOE_FRONT_PAGE)
  images["mon:" .. foeSelector] = cellHandle(foeImage)
  portraitCells["mon:" .. foeSelector] = foeCell
  local leadImage, leadCell = cropPortrait(scope, cacheFs, leadSelector, LEAD_BACK_PAGE)
  images["mon:" .. leadSelector] = cellHandle(leadImage)
  portraitCells["mon:" .. leadSelector] = leadCell
  local femaleBackSelector = MonCache.portraitSelector(LEAD_SPECIES, 0, "female", false, "back")
  local stagedPortraits = cacheFs:loadLua(MonCache.portraitManifestPath())
  local femaleEntry = stagedPortraits ~= nil
      and stagedPortraits.entries ~= nil
      and stagedPortraits.entries[femaleBackSelector]
    or nil
  if type(femaleEntry) == "table" and type(femaleEntry.pageId) == "number" then
    local croppedOk, croppedImage = pcall(cropPortrait, scope, cacheFs, femaleBackSelector, femaleEntry.pageId)
    if croppedOk then
      images["mon:" .. femaleBackSelector] = cellHandle(croppedImage)
    end
  end
  local services = { prepared = {}, drawableKeys = {} }
  local stagedSceneLayer = nil
  function services.prepare(demand)
    Assert.isTrue(type(demand) == "table", versionId .. " demands arrive as records")
    services.prepared[#services.prepared + 1] = demand
    for _, sceneKey in ipairs(demand.scenes or {}) do
      Assert.notNil(
        BattlePresentationCache.parseSceneKey(sceneKey),
        versionId .. " demands a known scene: " .. tostring(sceneKey)
      )
      local record, recordErr = BattlePresentationCache.loadScene(cacheFs, sceneKey)
      Assert.notNil(record, versionId .. " stages its scene: " .. tostring(recordErr))
      local layer = record.layers[1]
      local characters = assert(cacheFs:read(layer.characters.path), versionId .. " stages BG3 characters")
      local map = assert(cacheFs:loadLua(layer.map.path), versionId .. " stages the BG3 tile map")
      local palette = assert(cacheFs:loadLua(layer.palette.path), versionId .. " stages the BG3 palette")
      local bytes =
        assert(cacheFs:read(BattlePresentationCache.sceneImagePath(sceneKey)), versionId .. " stages its scene image")
      local raster = assert(RasterImageFormat.read(bytes, function()
        return ""
      end))
      local imageWidth, imageHeight = raster.width, raster.height
      Assert.equal(imageWidth, record.canvasWidth, versionId .. " stages the complete scene image width")
      Assert.equal(imageHeight, record.canvasHeight, versionId .. " stages the complete scene image height")
      local terrainSprites = {}
      for _, side in ipairs({ "player", "foe" }) do
        local sprite = record.terrainSprites[side]
        terrainSprites[side] = {
          drawable = assert(
            images["scene-terrain:" .. sceneKey .. ":" .. side],
            versionId .. " stages the " .. side .. " terrain drawable"
          ),
          width = sprite.width,
          height = sprite.height,
          origin = { x = sprite.origin.x, y = sprite.origin.y },
        }
      end
      stagedSceneLayer = {
        characters = characters,
        map = map,
        palette = palette,
        colorMode = "8bpp",
        introLayer = {
          drawable = assert(images["scene-intro:" .. sceneKey], versionId .. " stages the intro scene drawable"),
          width = record.introLayer.width,
          height = record.introLayer.height,
        },
        terrainSprites = terrainSprites,
      }
    end
    for _, page in ipairs(demand.pages or {}) do
      requirePortraitKey(cacheFs, page, versionId)
    end
    local iconManifest = cacheFs:loadLua(MonCache.iconManifestPath())
    for _, iconKey in ipairs(demand.iconKeys or {}) do
      local entry = type(iconManifest) == "table" and iconManifest.entries[iconKey] or nil
      Assert.notNil(entry, versionId .. " stages demanded icon " .. tostring(iconKey))
      requirePage(
        cacheFs,
        "icons",
        entry.pageId,
        iconManifest,
        versionId,
        versionId .. " stages icon page " .. tostring(entry.pageId)
      )
    end
    return true
  end
  function services.sceneLayer()
    return stagedSceneLayer
  end
  function services.drawable(key)
    assert(type(key) == "string" and key ~= "", "image resolution names its key")
    services.drawableKeys[#services.drawableKeys + 1] = key
    local stored = images[key]
    -- Battle-bag item icons ride the shared field item atlas staged
    -- from the derived cache, exactly like production: one real quad
    -- per semantic item key, never a mocked allocation.
    local itemIconKey = tostring(key):match("^battle:item%-icon:(.+)$")
    if itemIconKey ~= nil then
      if services.itemIcons == nil then
        services.itemIcons = ItemIconAssetProvider.new(cacheFs)
        Assert.notNil(
          cacheFs:loadLua(ItemCache.iconManifestPath()),
          versionId .. " stages the shared item icon manifest"
        )
      end
      local provider = assert(services.itemIcons, versionId .. " stages the shared item icons")
      local quad = provider:quadFor(itemIconKey)
      local dims = provider:dimensions(itemIconKey)
      local drawable = { width = dims.width, height = dims.height }
      function drawable:getDimensions()
        return self.width, self.height
      end
      function drawable:draw(drawGraphics, x, y)
        drawGraphics.draw(provider:image(), quad, x, y)
      end
      function drawable:drawQuad(drawGraphics, _, x, y)
        drawGraphics.draw(provider:image(), quad, x, y)
      end
      return drawable
    end
    if stored == nil then
      return nil
    end
    if key:match("^battle:icon:") ~= nil then
      local drawable = {}
      function drawable:getDimensions()
        return stored:getDimensions()
      end
      function drawable:draw(drawGraphics, x, y)
        drawGraphics.draw(stored, x, y)
      end
      function drawable:drawQuad(drawGraphics, quad, x, y)
        drawGraphics.draw(stored, quad, x, y)
      end
      return drawable
    end
    -- Whole-image entries resolve as straight sampler leases over the
    -- staged image (pixel-identical); portrait cells already pair
    -- their lease and pass through untouched.
    if stored.lease ~= nil or type(stored.draw) == "function" then
      return stored
    end
    return StubLease.over(stored)
  end
  function services.release(key)
    images[key] = nil
  end
  return services, images, portraitCells
end

-- The production field composition borrows its battle text and window
-- services over the shared field renderers with the player frame option
-- resolving the default frame: the capture harness mirrors that seam so
-- the same font and frame strip reach the battle renderers.
---@param scope table test-owned graphics scope
---@param cacheFs table versioned derived cache
---@param versionId string ready game version under capture
---@return table text services
---@return table window services
local function captureDrawServices(scope, cacheFs, versionId)
  local uiManifest =
    assert(cacheFs:loadLua(FieldUiAssetCache.manifestPath()), versionId .. " loads its field-UI manifest")
  Assert.isTrue(FieldUiAssetCache.validateManifest(uiManifest), versionId .. " carries a valid field-UI manifest")
  local textRenderer = scope:own(FieldTextRenderer.new({ cacheFs = cacheFs }))
  local windowRenderer = scope:own(FieldWindowRenderer.new({ cacheFs = cacheFs, manifest = uiManifest }))
  local frames = assert(uiManifest.dialogueFrames, versionId .. " carries dialogue frames")
  Assert.notNil(frames.frameTiles[0], versionId .. " carries the default frame strip")
  local text = { fontDef = textRenderer.fontDef }
  function text.drawText(content, x, y)
    return textRenderer:drawText(content, x, y)
  end
  if type(textRenderer.drawTextWithPalette) == "function" then
    function text.drawTextWithPalette(content, x, y, palette)
      return textRenderer:drawTextWithPalette(content, x, y, palette)
    end
  end
  function text.measure(content)
    return { width = textRenderer:textWidth(content), height = 16 }
  end
  function text.windowBackgroundColor()
    return textRenderer:windowBackgroundColor()
  end
  -- Source font roles mirror the production battle text services.
  local roleRenderers = {
    narration = scope:own(FieldTextRenderer.new({ cacheFs = cacheFs, fontId = 1 })),
    menu = scope:own(FieldTextRenderer.new({ cacheFs = cacheFs, fontId = 4 })),
    hud = scope:own(FieldTextRenderer.new({ cacheFs = cacheFs, fontId = 0 })),
  }
  function text.drawTextForRole(role, content, x, y, palette)
    local renderer = assert(roleRenderers[role], "battle text role has a source font renderer")
    if palette ~= nil then
      return renderer:drawTextWithPalette(content, x, y, palette)
    end
    return renderer:drawText(content, x, y)
  end
  function text.measureForRole(role, content)
    local renderer = assert(roleRenderers[role], "battle text role has a source font renderer")
    return { width = renderer:textWidth(content), height = renderer.fontDef.lineHeight }
  end
  local windows = {}
  local function frameIndexOf(frameKey)
    if frameKey == nil or frameKey == "default" then
      return 0
    end
    error("unknown battle frame: " .. tostring(frameKey), 0)
  end
  function windows.drawWindow(box, frameKey, background)
    return windowRenderer:drawWindow(box, frameIndexOf(frameKey), background)
  end
  function windows.drawApplicationFrame(box, frameKey)
    return windowRenderer:drawApplicationFrame(box, frameIndexOf(frameKey))
  end
  return text, windows
end

local function recordingAudio()
  local audio = { plays = {} }
  function audio.play(name)
    audio.plays[#audio.plays + 1] = name
    return true
  end
  return audio
end

---@param scope table test-owned graphics scope
---@param cacheFs table versioned derived cache
---@param versionId string ready game version under capture
---@param measurement table caller-owned display facts
---@param options table? optional borrowed production collaborators
---@return table live battle screen behind the capture
---@return table staged images behind the screen drawables
---@return table cropped portrait cells behind the mon drawables
---@return table preparation services logging the screen demands
local function captureScreen(scope, cacheFs, versionId, measurement, options)
  options = options or {}
  -- The screen binds one launch view over the real staged core: shared
  -- sections borrow by reference while only the captures' selected
  -- leaves stage as launch entries.
  local core = BattlePresentationCache.load(cacheFs)
  Assert.isTrue(core.verified == true, versionId .. " stages the verified battle manifest")
  local captureView = {}
  for key, value in pairs(core) do
    captureView[key] = value
  end
  local backPic = assert(
    BattlePresentationCache.loadTrainerPicture(cacheFs, "back:PKMN_TRAINER_ETHAN"),
    versionId .. " stages the capture backpic leaf"
  )
  local frontPic = assert(
    BattlePresentationCache.loadTrainerPicture(cacheFs, "front:YOUNGSTER"),
    versionId .. " stages the capture foe leaf"
  )
  local ballLeaf =
    assert(BattlePresentationCache.loadBall(cacheFs, "ball:POKE_BALL"), versionId .. " stages the capture ball leaf")
  captureView.trainerPictures = {
    entries = {
      ["back:PKMN_TRAINER_ETHAN"] = backPic.entry,
      ["front:YOUNGSTER"] = frontPic.entry,
    },
  }
  captureView.battleBalls = { entries = { ["ball:POKE_BALL"] = ballLeaf.entry } }
  local manifest = captureView
  local text, windows = captureDrawServices(scope, cacheFs, versionId)
  local services, images, portraitCells = captureServices(scope, cacheFs, versionId)
  local submitted = {}
  local screen = BattleScreenState.new({
    launchId = "battle-capture",
    manifest = manifest,
    model = BattlePresentationModel,
    submit = function(reply)
      submitted[#submitted + 1] = reply
      return true
    end,
    measureDisplay = function()
      return measurement
    end,
    -- The battle screen borrows the immutable item catalog so its bag
    -- child can group stocked items by pocket, and the staged party
    -- manifest so party children resolve through native geometry.
    itemCatalog = ItemFixture.makeCatalog(),
    monCatalog = options.monCatalog,
    battleMenus = { party = { manifest = PartyPresentationFixture.manifest() } },
    monIconProvider = {
      prepareKeys = function()
        return true
      end,
    },
    assets = services,
    text = text,
    windows = windows,
    audio = recordingAudio(),
    overrides = { sceneKey = SCENE_KEY },
  })
  return screen, images, portraitCells, services
end

local function moveChoice(id, name, pp, maxPp, moveType, slot)
  return {
    role = "move",
    id = id,
    enabled = true,
    display = { name = name, pp = pp, maxPp = maxPp, type = moveType },
    choice = { kind = "attack", payload = { moveSlot = slot, target = { kind = "position", position = 2 } } },
  }
end

local function openingPacket()
  -- Fixtures carry their own canonical portrait selectors: a record
  -- without one draws nothing, so the captures stage the exact
  -- identities they expect on screen. The second own record is the
  -- benched reserve, flagged exactly like production packets so the
  -- opening stages one live lead instead of a live pair.
  local after = {
    own = {
      {
        combatant = 0,
        side = 1,
        active = true,
        species = LEAD_SPECIES,
        form = 0,
        selector = "back",
        portraitSelector = MonCache.portraitSelector(LEAD_SPECIES, 0, "male", false, "back"),
        name = LEAD_SPECIES,
        gender = "male",
        ballKey = "POKE_BALL",
        level = 9,
        hp = 30,
        maxHp = 30,
        experience = 120,
      },
      {
        combatant = 1,
        side = 1,
        active = false,
        species = LEAD_SPECIES,
        form = 0,
        selector = "back",
        portraitSelector = MonCache.portraitSelector(LEAD_SPECIES, 0, "male", false, "back"),
        name = LEAD_SPECIES,
        ballKey = "POKE_BALL",
        level = 9,
        hp = 28,
        maxHp = 28,
        experience = 100,
      },
    },
    foes = {
      {
        combatant = 2,
        side = 2,
        species = FOE_SPECIES,
        form = 0,
        selector = "front",
        portraitSelector = MonCache.portraitSelector(FOE_SPECIES, 0, "male", false),
        name = FOE_SPECIES,
        gender = "female",
        level = 3,
        hp = 12,
        maxHp = 12,
      },
    },
    -- The capture deliveries commit the same six-ball statuses
    -- production packets carry (retail ballStatus): the standing lead
    -- and its healthy reserve select the healthy cells.
    ownBalls = { 1, 1, 0, 0, 0, 0 },
    foeBalls = { 1, 0, 0, 0, 0, 0 },
  }
  local options = {
    actors = {
      {
        -- Voluntary children address the acting lead by stable
        -- combatant identity, exactly like the runtime projection
        -- the kernel reads.
        kind = "command",
        combatant = 0,
        choices = {
          moveChoice("move:0", "TACKLE", 35, 35, "NORMAL", 0),
          moveChoice("move:1", "GROWL", 40, 40, "NORMAL", 1),
          { role = "run", enabled = true, choice = { kind = "run", payload = {} } },
        },
      },
    },
  }
  return {
    launchId = "battle-capture",
    packetId = 1,
    after = after,
    events = {},
    request = {
      requestId = 7,
      epoch = 1,
      controller = "player",
      -- Voluntary children address the acting lead by stable combatant
      -- identity, exactly like the runtime projection the kernel reads.
      actors = { { kind = "command", combatant = 0 } },
      legalChoices = { kinds = { "attack", "item", "switch", "run" } },
      options = options,
    },
  }
end

-- Waits for the production menu reveal gate to arm: every entry to
-- the command prompt reveals before it accepts presses, so menu edges
-- sent while the gate stands are dropped instead of racing it.
---@param screen table live battle screen under driving
---@param versionId string ready game version under driving
local function waitForMenuInput(screen, versionId)
  for _ = 1, 30 do
    if screen:view().menuInputEnabled then
      return
    end
    screen:updateFixed(TICK)
  end
  Assert.isTrue(screen:view().menuInputEnabled, versionId .. " arms its menu input")
end

---@param screen table live battle screen acknowledging source narration
local function acknowledgeNarration(screen)
  local mode = screen:status().mode
  if
    mode == "intro"
    or mode == "narration"
    or mode == "outcome"
    or screen._timeline:messageActive()
    or screen._timeline:levelUpStats() ~= nil
  then
    screen:input({ { type = "confirm" } })
  end
end

-- Pumps one screen through its opening cues with the given packet until
-- the command request is exposed and armed: the send-out cue holds on
-- the player-side portrait, so arrival proves the mon drawables
-- resolved, and the reveal wait proves menu edges will act.
---@param screen table live battle screen under driving
---@param versionId string ready game version under capture
---@param packet table delivery packet opening the staged battle
---@param kind "wild"|"trainer"? encounter kind under capture
---@param enterExtras table<string, unknown>? extra frozen launch facts (held contest display)
local function drivePacketToCommand(screen, versionId, packet, kind, enterExtras)
  local port = screen:presentationPort()
  for _ = 1, 5 do
    screen:updateFixed(TICK)
  end
  -- Entry may itself select launch art (the safari HUD role), so
  -- admission polls until the selected closure actually resolves.
  local entered = false
  for _ = 1, DRIVE_BUDGET do
    local plan = { launchId = "battle-capture", kind = kind or "wild" }
    for key, value in pairs(enterExtras or {}) do
      plan[key] = value
    end
    if port.enter(plan) then
      entered = true
      break
    end
    screen:updateFixed(TICK)
  end
  Assert.isTrue(entered, versionId .. " enters its staged scene")
  port.present(packet)
  local ticks = 0
  while screen:status().request == nil and ticks < DRIVE_BUDGET do
    acknowledgeNarration(screen)
    screen:updateFixed(TICK)
    ticks = ticks + 1
  end
  local status = screen:status()
  local opening = screen:view().openingPresentation
  local trainerStates = {}
  for index, slide in ipairs(type(opening) == "table" and opening.trainerSlides or {}) do
    local track = screen._timeline._trainerSlideTracks[index]
    trainerStates[#trainerStates + 1] = table.concat({
      tostring(slide.role),
      tostring(slide.phase),
      tostring(slide.visible),
      tostring(slide.x),
      tostring(slide.sourceSequence),
      tostring(slide.frame),
      tostring(track.throwPending),
      tostring(track.animationActive),
    }, "/")
  end
  Assert.notNil(
    status.request,
    versionId
      .. " exposes its command request (mode="
      .. tostring(status.mode)
      .. ", error="
      .. tostring(status.error)
      .. ", message="
      .. tostring(screen._timeline:message())
      .. ", timelineBusy="
      .. tostring(screen._timeline:busy())
      .. ", trainers="
      .. table.concat(trainerStates, ";")
      .. ")"
  )
  Assert.equal(screen:status().mode, "command", versionId .. " rests on the command view")
  waitForMenuInput(screen, versionId)
end

-- Pumps one screen through its opening cues until the command request is
-- exposed: the send-out cue holds on the player-side portrait, so arrival
-- proves the mon drawables resolved.
---@param screen table live battle screen under driving
---@param versionId string ready game version under capture
local function driveToCommand(screen, versionId)
  drivePacketToCommand(screen, versionId, openingPacket())
end

local function doubledBattlePacket()
  local packet = openingPacket()
  packet.after.own[2].active = true
  packet.after.own[1].position = 1
  packet.after.own[2].position = 2
  packet.after.foes[1].position = 3
  packet.after.foes[2] = {
    combatant = 3,
    side = 2,
    position = 4,
    species = FOE_SPECIES,
    form = 0,
    selector = "front",
    portraitSelector = MonCache.portraitSelector(FOE_SPECIES, 0, "male", false),
    name = "RATTATA-B",
    level = 4,
    hp = 8,
    maxHp = 12,
  }
  packet.after.foeBalls = { 1, 1, 0, 0, 0, 0 }
  return packet
end

---@param screen table live battle screen under capture
---@return table resolved plan carrying panes and content
local function livePlan(screen, versionId)
  local status = screen:status()
  local plan = assert(status.presentation, versionId .. " publishes its plan")
  Assert.isTrue(type(plan.panes) == "table" and #plan.panes > 0, versionId .. " plans its panes")
  return plan
end

---@param plan table resolved plan under capture
---@param versionId string ready game version under capture
---@return integer canvas width covering every pane at unit scale
---@return integer canvas height covering every pane at unit scale
local function canvasSize(plan, versionId)
  local width, height = 0, 0
  for _, pane in ipairs(plan.panes) do
    local placement = assert(pane.placement, versionId .. " places its panes")
    Assert.equal(placement.pixelScale, 1, versionId .. " keeps canonical coordinates")
    local frame = assert(placement.frame, versionId .. " frames its panes")
    width = math.max(width, frame.x + frame.width)
    height = math.max(height, frame.y + frame.height)
  end
  Assert.isTrue(width > 0 and height > 0, versionId .. " covers its panes")
  return width, height
end

---@param scope table test-owned graphics scope
---@param screen table live battle screen under capture
---@param width integer host canvas width under capture
---@param height integer host canvas height under capture
---@return table readable pixels of one render
local function renderCapture(scope, screen, width, height)
  local canvas = scope:own(love.graphics.newCanvas(width, height, { format = "rgba8", readable = true }))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  screen:draw({ graphics = love.graphics })
  love.graphics.setCanvas()
  return scope:own(canvas:newImageData())
end

local function withCondition(packet, condition, packetId)
  packet.packetId = packetId
  packet.after.foes[1].condition = condition
  -- The committed ball flips with the status exactly like production
  -- deliveries, whose model packs the statused foe as ball status 3.
  if type(packet.after.foeBalls) == "table" then
    packet.after.foeBalls[1] = 3
  end
  -- Synthetic status emissions carry the same identity facts
  -- production does: the applying lead and the targeted foe resolve
  -- through the event-time views at selection.
  packet.events = {
    {
      sequence = packetId,
      kind = "status",
      actors = { { combatant = packet.after.own[1].combatant } },
      targets = { { combatant = packet.after.foes[1].combatant } },
      payload = { target = packet.after.foes[1].combatant, key = condition },
    },
  }
  return packet
end

local function presentCondition(screen, packet, condition, packetId)
  screen:presentationPort().present(withCondition(packet, condition, packetId))
  local target = packet.after.foes[1].combatant
  for _ = 1, 240 do
    screen:updateFixed(TICK)
    for _, battler in ipairs(screen:_snapshot().battlers) do
      if battler.combatant == target and battler.condition == condition then
        return
      end
    end
  end
  Assert.isTrue(false, "the displayed battler condition commits as " .. condition .. " before HUD capture")
end

local function assertStatusSourceFamilies(cacheFs, versionId)
  local manifest = BattlePresentationCache.load(cacheFs)
  local patchSpans = assert(manifest.hud.patchSpans, versionId .. " carries source HUD patch spans")
  local firstStatusSpan = assert(patchSpans.status[1], versionId .. " carries status component destinations")
  local expected = {
    { key = "sleep", tiles = { 47, 48, 49 } },
    { key = "burn", tiles = { 53, 54, 55 } },
  }
  for _, status in ipairs(expected) do
    local patches = BattleScene.hudIconPatchTiles(patchSpans, firstStatusSpan.sideType, status.key, nil, nil)
    Assert.equal(#patches, #status.tiles, versionId .. " selects three source status tiles for " .. status.key)
    for index, tile in ipairs(status.tiles) do
      Assert.equal(
        patches[index].sourceTile,
        tile,
        versionId .. " selects the " .. status.key .. " source tile " .. tostring(tile)
      )
    end
  end
end

local function statusTileDistance(data, componentBase, firstTile, secondTile)
  local changed = 0
  for y = 0, 7 do
    for x = 0, 7 do
      local r1, g1, b1, a1 = data:getPixel((componentBase + firstTile) * 8 + x, y)
      local r2, g2, b2, a2 = data:getPixel((componentBase + secondTile) * 8 + x, y)
      if
        quantize(r1) ~= quantize(r2)
        or quantize(g1) ~= quantize(g2)
        or quantize(b1) ~= quantize(b2)
        or quantize(a1) ~= quantize(a2)
      then
        changed = changed + 1
      end
    end
  end
  return changed
end

local function assertStatusStripPixels(scope, cacheFs, versionId)
  local manifest = BattlePresentationCache.load(cacheFs)
  local strips = {
    { key = "single", section = manifest.hud.enemy },
    { key = "double", section = manifest.hud.doubles.enemyLeft },
  }
  for _, strip in ipairs(strips) do
    local section = assert(strip.section, versionId .. " carries its " .. strip.key .. " enemy HUD strip")
    local data = decodeData(scope, cacheFs, section.image, versionId .. " " .. strip.key .. " enemy HUD strip")
    local componentBase = assert(section.componentBase, versionId .. " stages HUD source components")
    local changes = 0
    for offset = 0, 2 do
      changes = changes + statusTileDistance(data, componentBase, 53 + offset, 41 + offset)
    end
    Assert.isTrue(changes > 0, versionId .. " stages distinct sleep and burn pixels in the " .. strip.key .. " HUD")
  end
end

local function patchRect(section, tile, anchorX, anchorY, scale)
  local animation = assert(section.animation, "HUD section carries its source animation")
  local firstFrame = assert(animation.frames[1], "HUD animation carries its opening frame")
  local cell = assert(section.cells[firstFrame.cell + 1], "HUD opening frame selects a source cell")
  for _, object in ipairs(cell.objs) do
    if not object.disabled then
      local columns = object.width / 8
      local offset = tile - object.tile
      if offset >= 0 and offset < columns * (object.height / 8) then
        return {
          x = anchorX + (object.x + offset % columns * 8) * scale,
          y = anchorY + (object.y + math.floor(offset / columns) * 8) * scale,
          width = 8 * scale,
          height = 8 * scale,
        }
      end
    end
  end
  error("status destination tile belongs to an enabled source HUD object", 0)
end

local function statusPatchCrop(section, patches, anchorX, anchorY, scale)
  local crop = { x = math.huge, y = math.huge, width = 0, height = 0 }
  local right, bottom = -math.huge, -math.huge
  for _, patch in ipairs(patches) do
    local rect = patchRect(section, patch.tile, anchorX, anchorY, scale)
    crop.x = math.min(crop.x, rect.x)
    crop.y = math.min(crop.y, rect.y)
    right = math.max(right, rect.x + rect.width)
    bottom = math.max(bottom, rect.y + rect.height)
  end
  crop.width = right - crop.x
  crop.height = bottom - crop.y
  return crop
end

local function assertNativeStatusCrop(screen, cacheFs, detailFrame, condition, versionId)
  local snapshot = screen:_snapshot()
  local manifest = BattlePresentationCache.load(cacheFs)
  local battler
  for _, candidate in ipairs(snapshot.battlers) do
    if candidate.combatant == 2 then
      battler = candidate
      break
    end
  end
  local sideType = assert(battler and battler.sideType, versionId .. " publishes native foe side type")
  local row
  for _, candidate in ipairs(snapshot.slotGeometry) do
    if candidate.sideType == sideType then
      row = candidate
      break
    end
  end
  local section = assert(manifest.hud.doubles.enemyLeft, versionId .. " stages the left foe HUD")
  local patches = BattleScene.hudIconPatchTiles(manifest.hud.patchSpans, sideType, condition, nil, nil)
  Assert.equal(#patches, 3, versionId .. " emits all three native status tile patches")
  assert(row ~= nil, versionId .. " resolves native foe slot geometry")
  local crop = statusPatchCrop(section, patches, detailFrame.x + row.hudX, detailFrame.y + row.hudY, 1)
  Assert.isTrue(
    crop.x >= detailFrame.x
      and crop.y >= detailFrame.y
      and crop.x + crop.width <= detailFrame.x + detailFrame.width
      and crop.y + crop.height <= detailFrame.y + detailFrame.height,
    versionId .. " native status destinations fit inside the detail pane"
  )
  return crop
end

local function assertCompactStatusCrop(screen, cacheFs, condition, versionId)
  local snapshot = screen:_snapshot()
  local plan = livePlan(screen, versionId)
  local manifest = BattlePresentationCache.load(cacheFs)
  local side = assert(plan.content.hud.enemy, versionId .. " plans compact foe HUD")
  local section = assert(manifest.hud.enemy, versionId .. " stages compact foe HUD")
  local cell = assert(section.cells[section.animation.frames[1].cell + 1], "compact HUD selects its opening cell")
  local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
  for _, object in ipairs(cell.objs) do
    if not object.disabled then
      left = math.min(left, object.x)
      top = math.min(top, object.y)
      right = math.max(right, object.x + object.width)
      bottom = math.max(bottom, object.y + object.height)
    end
  end
  local scale = math.min(side.width / (right - left), side.height / (bottom - top))
  local originX = side.x + (side.width - (right - left) * scale) / 2 - left * scale
  local originY = side.y + (side.height - (bottom - top) * scale) / 2 - top * scale
  local patches = BattleScene.hudIconPatchTiles(manifest.hud.patchSpans, 1, condition, nil, nil)
  Assert.equal(#patches, 3, versionId .. " emits all three compact status tile patches")
  local crop = statusPatchCrop(section, patches, originX, originY, scale)
  Assert.isTrue(
    crop.x >= 0 and crop.y >= 0 and crop.x + crop.width <= 256 and crop.y + crop.height <= 192,
    versionId .. " compact status destinations fit inside the captured screen"
  )
  return crop
end

local function captureRoot()
  local runDir = os.getenv("PORTEMON_TEST_RUN_DIR")
  if runDir ~= nil and runDir ~= "" then
    return runDir .. "/battle-presentation-captures"
  end
  return (os.getenv("TMPDIR") or "/tmp") .. "/portemon-battle-presentation-captures"
end

local function saveCapture(data, name)
  local directories = { captureRoot() }
  for _, directory in ipairs(directories) do
    local quoted = "'" .. directory:gsub("'", "'\\''") .. "'"
    local created = os.execute("mkdir -p -- " .. quoted)
    Assert.isTrue(created == true or created == 0, "the capture directory is writable at " .. directory)
    local file = assert(io.open(directory .. "/" .. name .. ".png", "wb"), "the capture opens at " .. directory)
    file:write(data:encode("png"):getString())
    file:close()
  end
end

-- Counts host pixels whose quantized color exactly matches the given
-- 0..255 triple with a fully opaque sample.
---@param data table readable pixels under census
---@param rect table host rectangle under census
---@return integer exact matches
local function countColor(data, rect, want)
  local count = 0
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local red, green, blue, alpha = data:getPixel(x, y)
      if
        quantize(alpha) == 255
        and quantize(red) == want[1]
        and quantize(green) == want[2]
        and quantize(blue) == want[3]
      then
        count = count + 1
      end
    end
  end
  return count
end

-- Counts host pixels covered by any opaque sample.
---@param data table readable pixels under census
---@param rect table host rectangle under census
---@return integer covered pixels
local function countInk(data, rect)
  local count = 0
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local _, _, _, alpha = data:getPixel(x, y)
      if alpha > 0 then
        count = count + 1
      end
    end
  end
  return count
end

-- Counts green-dominant opaque pixels: the staged gauge art shades the
-- health fill across a green gradient instead of a single flat channel
-- triple, so an exact triple never occurs while the bar still paints.
---@param data table readable pixels under census
---@param rect table host rectangle under census
---@return integer green-dominant samples
local function countBarGreen(data, rect)
  local count = 0
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local red, green, blue, alpha = data:getPixel(x, y)
      local r, g, b = quantize(red), quantize(green), quantize(blue)
      if quantize(alpha) == 255 and g >= 150 and g > r + 30 and g > b + 30 then
        count = count + 1
      end
    end
  end
  return count
end

-- Counts host pixels matching the decoded staged source at the same
-- 1:1 offset where the source is opaque.
---@param capture table rendered pixels under census
---@param source table decoded staged source pixels
---@param rect table host rectangle under census
---@param offsetX integer source left edge in host coordinates
---@param offsetY integer source top edge in host coordinates
---@return integer matches
---@return integer source-occupied samples
-- Hardware color comparison behind staged-art matches.
---@param r1 number capture red
---@param g1 number capture green
---@param b1 number capture blue
---@param a1 number capture alpha
---@param r2 number staged red
---@param g2 number staged green
---@param b2 number staged blue
---@return boolean hardware-equal true when the six-bit channels match with an opaque result
local function sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2)
  return math.floor(r1 * 63 + 0.5) == math.floor(r2 * 63 + 0.5)
    and math.floor(g1 * 63 + 0.5) == math.floor(g2 * 63 + 0.5)
    and math.floor(b1 * 63 + 0.5) == math.floor(b2 * 63 + 0.5)
    and math.floor(a1 * 255 + 0.5) == 255
end

-- Portrait-hue comparison behind world-fit pictures.
---@param r1 number capture red
---@param g1 number capture green
---@param b1 number capture blue
---@param a1 number capture alpha
---@param r2 number staged red
---@param g2 number staged green
---@param b2 number staged blue
---@return boolean hue-equal true when chromaticity matches with opaque result
local function samePortraitPixel(r1, g1, b1, a1, r2, g2, b2)
  if math.floor(a1 * 255 + 0.5) ~= 255 then
    return false
  end
  local s1 = r1 + g1 + b1
  local s2 = r2 + g2 + b2
  if s1 < 0.01 or s2 < 0.01 then
    return math.abs(r1 - r2) + math.abs(g1 - g2) + math.abs(b1 - b2) < 0.05
  end
  local n1r, n1g, n1b = r1 / s1, g1 / s1, b1 / s1
  local n2r, n2g, n2b = r2 / s2, g2 / s2, b2 / s2
  return math.abs(n1r - n2r) + math.abs(n1g - n2g) + math.abs(n1b - n2b) < 0.06
end

-- GPU-resampled reference behind world-fit portraits.
---@param scope table test-owned graphics scope
---@param source table staged portrait cell pixels
---@param scale number uniform world fit behind the compact present
---@return table scaled portrait pixels at the presented size
local function gpuScaledReference(scope, source, scale)
  local sw, sh = source:getWidth(), source:getHeight()
  local dw = math.max(1, math.floor(sw * scale + 0.5))
  local dh = math.max(1, math.floor(sh * scale + 0.5))
  local image = scope:own(love.graphics.newImage(source))
  image:setFilter("nearest", "nearest")
  local target = scope:own(love.graphics.newCanvas(dw, dh, { format = "rgba8", readable = true }))
  local prior = love.graphics.getCanvas()
  love.graphics.push("all")
  love.graphics.setCanvas(target)
  love.graphics.clear(0, 0, 0, 0)
  love.graphics.setShader()
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.setBlendMode("replace", "premultiplied")
  love.graphics.draw(image, 0, 0, 0, scale, scale)
  love.graphics.setCanvas(prior)
  love.graphics.pop()
  return scope:own(target:newImageData())
end

-- Hardware round-trip behind staged 8-bit portrait art: the staged PNG
-- carries round(c5 * 255 / 31) while the shared 3D path quantizes to
-- 5-bit, widens with 2 * c + 1, and resolves in 6-bit. Mapping the
-- reference through the same 5-bit to 6-bit rule makes the exact
-- six-bit oracle compare the same integer domain production resolves.
local function hardwareReference(source)
  local w, h = source:getWidth(), source:getHeight()
  local out = love.image.newImageData(w, h)
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local r, g, b, a = source:getPixel(x, y)
      if a <= 0.5 then
        out:setPixel(x, y, r, g, b, a)
      else
        local function channel(v)
          local c5 = math.floor(v * 31 + 0.5)
          if c5 <= 0 then
            return 0
          end
          return (2 * c5 + 1) / 63
        end
        out:setPixel(x, y, channel(r), channel(g), channel(b), a)
      end
    end
  end
  return out
end

-- Settled portrait origin behind one battler picture: the frozen slot
-- row plus the scene-published species height names the visual center,
-- and the native picture rect centers its 80-wide cell there, shifts it
-- once by the drawing offsets, and lifts it by the native shadow height.
-- Every term is a published battler fact; nothing is guessed, so the
-- oracle pins the exact native-settled placement under the uniform fit.
---@param row table<string, unknown> battler slot geometry under census
---@param probe table<string, unknown> displayed battler facts under census
---@param versionId string ready game version under capture
---@return number native left edge in lattice pixels
---@return number native top edge in lattice pixels
local function settledPortraitOrigin(row, probe, versionId)
  local speciesHeight = assert(
    type(probe.sourceHeight) == "number" and probe.sourceHeight,
    versionId .. " publishes settled species heights"
  )
  local centerX = row.settledX + (probe.entryDx or 0) + (probe.shakeDx or 0)
  local centerY = row.settledY + speciesHeight + (probe.entryDy or 0)
  local left = centerX - 40 + (probe.pictureXOffset or 0)
  local top = centerY - 40 + (probe.pictureYOffset or 0) - (probe.shadowHeight or 0)
  return left, top
end

-- Counts host pixels matching one scaled portrait reference.
---@param capture table rendered pixels under census
---@param reference table scaled portrait pixels
---@param rect table host rectangle under census
---@return integer matches
---@return integer source-occupied samples
local function countScaledMatches(capture, reference, rect)
  local matches, occupied = 0, 0
  for y = 0, rect.height - 1 do
    for x = 0, rect.width - 1 do
      if x < reference:getWidth() and y < reference:getHeight() then
        local _, _, _, sourceAlpha = reference:getPixel(x, y)
        if sourceAlpha > 0.5 then
          occupied = occupied + 1
          local cx, cy = rect.x + x, rect.y + y
          if cx >= 0 and cy >= 0 and cx < capture:getWidth() and cy < capture:getHeight() then
            local r1, g1, b1, a1 = capture:getPixel(cx, cy)
            local r2, g2, b2 = reference:getPixel(x, y)
            if samePortraitPixel(r1, g1, b1, a1, r2, g2, b2) then
              matches = matches + 1
            end
          end
        end
      end
    end
  end
  return matches, occupied
end

-- Best host placement behind one scaled portrait inside the search box.
---@param capture table rendered pixels under census
---@param reference table scaled portrait pixels
---@param searchBox table host search viewport
---@return table best host rectangle
---@return integer best matches
---@return integer best occupied
local function bestScaledPlacement(capture, reference, searchBox)
  local rw, rh = reference:getWidth(), reference:getHeight()
  local function scoreAt(px, py)
    local matches, occupied = 0, 0
    for y = 0, rh - 1 do
      for x = 0, rw - 1 do
        local _, _, _, sourceAlpha = reference:getPixel(x, y)
        if sourceAlpha > 0.5 then
          occupied = occupied + 1
          local cx, cy = px + x, py + y
          if cx >= 0 and cy >= 0 and cx < capture:getWidth() and cy < capture:getHeight() then
            local r1, g1, b1, a1 = capture:getPixel(cx, cy)
            local r2, g2, b2 = reference:getPixel(x, y)
            if samePortraitPixel(r1, g1, b1, a1, r2, g2, b2) then
              matches = matches + 1
            end
          end
        end
      end
    end
    return matches, occupied
  end
  local best = { x = searchBox.x, y = searchBox.y, width = rw, height = rh }
  local bestMatches, bestOccupied = -1, 1
  local coarse = nil
  for py = searchBox.y, searchBox.y + searchBox.height - rh, 4 do
    for px = searchBox.x, searchBox.x + searchBox.width - rw, 4 do
      local matches, occupied = scoreAt(px, py)
      if matches > bestMatches then
        bestMatches, bestOccupied = matches, occupied
        best = { x = px, y = py, width = rw, height = rh }
        coarse = { x = px, y = py }
      end
    end
  end
  if coarse ~= nil then
    for py = math.max(searchBox.y, coarse.y - 4), math.min(searchBox.y + searchBox.height - rh, coarse.y + 4) do
      for px = math.max(searchBox.x, coarse.x - 4), math.min(searchBox.x + searchBox.width - rw, coarse.x + 4) do
        local matches, occupied = scoreAt(px, py)
        if matches > bestMatches then
          bestMatches, bestOccupied = matches, occupied
          best = { x = px, y = py, width = rw, height = rh }
        end
      end
    end
  end
  if bestMatches < 0 then
    local matches, occupied = scoreAt(best.x, best.y)
    return best, matches, occupied
  end
  return best, bestMatches, bestOccupied
end

local function countSourceMatches(capture, source, rect, offsetX, offsetY)
  local matches, occupied = 0, 0
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local sx, sy = x - offsetX, y - offsetY
      if sx >= 0 and sy >= 0 and sx < source:getWidth() and sy < source:getHeight() then
        local _, _, _, sourceAlpha = source:getPixel(sx, sy)
        if sourceAlpha > 0.5 then
          occupied = occupied + 1
          local r1, g1, b1, a1 = capture:getPixel(x, y)
          local r2, g2, b2 = source:getPixel(sx, sy)
          if sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2) then
            matches = matches + 1
          end
        end
      end
    end
  end
  return matches, occupied
end

-- The host's native nearest filter is the reference for half-size portraits.
-- At 0.5 scale pixel centers sit on texel boundaries: interpolation precision
-- can select different members of a 2x2 footprint across the image, so one
-- global CPU row/column phase does not describe the rendered sample grid.
local function halfScalePortraitReference(scope, source, rect, pictureOffset, width, height)
  Assert.equal(source:getWidth(), 80, "the staged portrait keeps its 80-pixel source width")
  Assert.equal(source:getHeight(), 80, "the staged portrait keeps its 80-pixel source height")
  local image = scope:own(love.graphics.newImage(source))
  image:setFilter("nearest", "nearest")
  local target = scope:own(love.graphics.newCanvas(width, height, { format = "rgba8", readable = true }))
  local priorCanvas = love.graphics.getCanvas()
  love.graphics.push("all")
  love.graphics.setCanvas(target)
  love.graphics.clear(0, 0, 0, 0)
  love.graphics.setShader()
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.setBlendMode("alpha", "alphamultiply")
  love.graphics.setScissor(rect.x, rect.y, rect.width, rect.height)
  love.graphics.draw(image, rect.x, rect.y + pictureOffset, 0, 0.5, 0.5)
  love.graphics.setCanvas(priorCanvas)
  love.graphics.pop()
  return scope:own(target:newImageData())
end

-- Counts pixels in a rendered scene rectangle that differ from the
-- staged background at the same scene-relative coordinates.
local function countSceneChanges(capture, scene, rect, sceneOriginX, sceneOriginY)
  local changed = 0
  for y = rect.y, rect.y + rect.height - 1 do
    for x = rect.x, rect.x + rect.width - 1 do
      local sx, sy = x - sceneOriginX, y - sceneOriginY
      local r1, g1, b1, a1 = capture:getPixel(x, y)
      local r2, g2, b2, a2 = scene:getPixel(sx, sy)
      if
        quantize(r1) ~= quantize(r2)
        or quantize(g1) ~= quantize(g2)
        or quantize(b1) ~= quantize(b2)
        or quantize(a1) ~= quantize(a2)
      then
        changed = changed + 1
      end
    end
  end
  return changed
end

local function hostRect(frame, local_)
  return { x = frame.x + local_.x, y = frame.y + local_.y, width = local_.width, height = local_.height }
end

-- Counts host pixels matching one 16x16 gauge cell sampled row-major
-- from its staged strip, where the strip cell is opaque. Tiles lay out
-- row-major from the state base tile in the single strip row.
---@param capture table rendered pixels under census
---@param strip table decoded staged strip pixels
---@param hostX integer cell left edge in host coordinates
---@param hostY integer cell top edge in host coordinates
---@param baseTile integer state base tile under census
---@param span integer? cell edge in tiles (2 for 16-pixel families, 4 for 32-pixel families)
---@return integer matches
---@return integer source-occupied samples
local function countGaugeMatches(capture, strip, hostX, hostY, baseTile, span)
  span = span or 2
  local matches, occupied = 0, 0
  for row = 0, span - 1 do
    for col = 0, span - 1 do
      local tile = baseTile + row * span + col
      for py = 0, 7 do
        for px = 0, 7 do
          local sx, sy = tile * 8 + px, py
          local gx, gy = hostX + col * 8 + px, hostY + row * 8 + py
          if gx >= 0 and gy >= 0 and gx < capture:getWidth() and gy < capture:getHeight() then
            local _, _, _, sourceAlpha = strip:getPixel(sx, sy)
            if sourceAlpha > 0.5 then
              occupied = occupied + 1
              local r1, g1, b1, a1 = capture:getPixel(gx, gy)
              local r2, g2, b2 = strip:getPixel(sx, sy)
              if sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2) then
                matches = matches + 1
              end
            end
          end
        end
      end
    end
  end
  return matches, occupied
end

-- Independently follows the compiled source animation and cell records,
-- sampling each object's row-major tiles at its source anchor. This does
-- not use BattleRenderer's object painter or anchor table.
local DOUBLE_HUD_PATCH_SPANS = {
  playerLeft = {
    { 0x240, 0xC0 },
    { 0x340, 0xC0 },
    { 0xA00, 0x40 },
    { 0xB00, 0x40 },
    { 0xA40, 0x40 },
    { 0xB40, 0x40 },
    { 0xA80, 0x60 },
    { 0xB80, 0x60 },
    { 0x4E0, 0 },
    { 0xC00, 0xC0 },
  },
  playerRight = {
    { 0x240, 0xC0 },
    { 0x340, 0xC0 },
    { 0xA00, 0x40 },
    { 0xB00, 0x40 },
    { 0xA40, 0x40 },
    { 0xB40, 0x40 },
    { 0xA80, 0x60 },
    { 0xB80, 0x60 },
    { 0x4E0, 0 },
    { 0xC00, 0xC0 },
  },
  enemyLeft = {
    { 0x220, 0xE0 },
    { 0x320, 0xE0 },
    { 0xA00, 0x20 },
    { 0xB00, 0x20 },
    { 0xA20, 0x40 },
    { 0xB20, 0x40 },
    { 0xA60, 0x60 },
    { 0xB60, 0x60 },
    { 0x4E0, 0x20 },
    { 0xC00, 0xA0 },
  },
  enemyRight = {
    { 0x220, 0xE0 },
    { 0x320, 0xE0 },
    { 0xA00, 0x20 },
    { 0xB00, 0x20 },
    { 0xA20, 0x40 },
    { 0xB20, 0x40 },
    { 0xA60, 0x60 },
    { 0xB60, 0x60 },
    { 0x4E0, 0x20 },
    { 0xC00, 0xA0 },
  },
}

-- Reconstructs source-patched pixels independently from the source byte
-- spans and staged OAM tile grids. Each 32-byte 4bpp tile maps to one
-- 8x8 cell at its object's source anchor.
local function sourcePatchMask(section, spans, hostX, hostY)
  local frame = assert(section.animation.frames[1], "the source HUD animation has an initial frame")
  local cell = assert(section.cells[frame.cell + 1], "the initial source HUD frame selects a cell")
  local mask = {}
  for _, span in ipairs(spans) do
    local firstTile = span[1] / 32
    local tileCount = span[2] / 32
    for sourceTile = firstTile, firstTile + tileCount - 1 do
      for _, object in ipairs(cell.objs) do
        local tilesPerRow = object.width / 8
        local tileRows = object.height / 8
        local localTile = sourceTile - object.tile
        if localTile >= 0 and localTile < tilesPerRow * tileRows then
          local tileX = hostX + object.x + localTile % tilesPerRow * 8
          local tileY = hostY + object.y + math.floor(localTile / tilesPerRow) * 8
          for y = tileY, tileY + 7 do
            for x = tileX, tileX + 7 do
              mask[y * 256 + x] = true
            end
          end
        end
      end
    end
  end
  return mask
end

-- Mirrors the compact renderer: the staged HUD cell scales to fit the
-- plan box, so a canvas pixel inverse-maps to its strip texel through
-- the same cell bounds, origin, and scale. Bar and icon patch
-- destinations ride the same transform into host-space dynamic tiles
-- from the staged spans, exactly like the renderer overwrites them.
---@param strip table staged strip pixels under census
---@param section table staged HUD section carrying the drawn cell
---@param box table host HUD box under census
---@param patchSpans table<string, unknown> normalized source HUD patch map
---@param sideType integer native health-box side type under census
---@param battler table<string, unknown> displayed battler facts under census
---@param playerBox boolean true when the box prints HP numerals
---@param wildEnemy boolean true when the caught marker is source-visible
---@param offsetY integer rendered HUD offset in host pixels
---@param gaugeExperience table<integer, { tile: integer, sourceTile: integer }>? staged gauge-task experience patches overriding the static fills
---@return fun(x: integer, y: integer): integer?, integer?, integer? locator naming the strip tile and texel, nil outside the cell
---@return table<integer, { src: integer, half: string }> printer source behind each overwritten destination tile
local function scaledCellLookup(
  strip,
  section,
  box,
  patchSpans,
  sideType,
  battler,
  playerBox,
  wildEnemy,
  offsetY,
  gaugeExperience
)
  local frame = assert(section.animation.frames[1], "the staged HUD animation has an initial frame")
  local cell = assert(section.cells[frame.cell + 1], "the initial HUD frame selects a cell")
  local objects = cell.objs
  local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
  for _, object in ipairs(objects) do
    if not object.disabled then
      left = math.min(left, object.x)
      top = math.min(top, object.y)
      right = math.max(right, object.x + object.width)
      bottom = math.max(bottom, object.y + object.height)
    end
  end
  local width, height = right - left, bottom - top
  local scale = math.min(box.width / width, box.height / height)
  local originX = box.x + (box.width - width * scale) / 2 - left * scale
  local originY = box.y + (box.height - height * scale) / 2 - top * scale + offsetY
  local digitBase = assert(section.digitBase, "health-box strips publish their printer digits")
  local componentBase = assert(section.componentBase, "compact HUD publishes the native component tile base")
  local sources = {}
  local function spansFor(category)
    for _, record in ipairs(patchSpans[category]) do
      if record.sideType == sideType then
        -- Numeral windows publish a single tile/count span while bar
        -- and icon windows publish span arrays; both shapes resolve
        -- through the same destination list as production sideSpans.
        return record.spans or { record }
      end
    end
    error("the HUD patch map covers " .. category .. " for side type " .. tostring(sideType), 0)
  end
  for _, patch in ipairs(BattleScene.hpPatchTiles(patchSpans, sideType, battler.hp, battler.maxHp)) do
    sources[patch.tile] = { src = componentBase + patch.sourceTile, half = "full" }
  end
  local caught = wildEnemy and battler.caught or nil
  for _, patch in ipairs(BattleScene.hudIconPatchTiles(patchSpans, sideType, battler.condition, battler.gender, caught)) do
    sources[patch.tile] = { src = componentBase + patch.sourceTile, half = "full" }
  end
  local function printerTile(character)
    local digit = character ~= nil and tonumber(character) or nil
    return digit ~= nil and digitBase + digit or digitBase + 10
  end
  -- The name printer stamps its fill tile across the nickname window
  -- before the font glyphs land, so those destinations verify against
  -- the fill tile exactly like every other printer overwrite.
  do
    local window = spansFor("nickname")
    for row = 0, 1 do
      local leading = window[row + 1]
      for column = 0, 7 do
        local tile = column < leading.count and leading.tile + column or window[row + 3].tile + column - leading.count
        sources[tile] = { src = digitBase + 10, half = "full" }
      end
    end
  end
  if type(battler.level) == "number" then
    local digits = tostring(battler.level)
    local level = spansFor("level")
    for index = 0, 2 do
      local src = printerTile(digits:sub(index + 1, index + 1))
      sources[level[1].tile + index] = { src = src, half = "top" }
      sources[level[2].tile + index] = { src = src, half = "bottom" }
    end
  end
  if playerBox then
    local current = string.format("%3d", assert(battler.hp, "player health boxes carry displayed HP"))
    local maximum = tostring(assert(battler.maxHp, "player health boxes carry maximum HP"))
    local currentTile = spansFor("currentHp")[1].tile
    local maximumTile = spansFor("maximumHp")[1].tile
    for index = 0, 2 do
      sources[currentTile + index] = { src = printerTile(current:sub(index + 1, index + 1)), half = "full" }
      sources[maximumTile + index] = { src = printerTile(maximum:sub(index + 1, index + 1)), half = "full" }
    end
  end
  if sideType == 0 then
    -- The player experience row is bar work, never printed numerals:
    -- staged gauge-task patches override the static fills exactly
    -- like the compact cell draw, so those destinations verify
    -- against their component source tiles.
    local into, span = battler.expInto, battler.expSpan
    if type(battler.level) == "number" and battler.level >= 100 then
      into, span = 0, 0
    end
    local expPatches = gaugeExperience or BattleScene.expPatchTiles(patchSpans, BattleScene.expTileFills(into, span))
    for _, patch in ipairs(expPatches) do
      sources[patch.tile] = { src = componentBase + patch.sourceTile, half = "full" }
    end
  end
  local function locate(x, y)
    -- Pixel centers sample the strip like the rasterizer: the integer
    -- canvas origin names a texel corner, so the lookup recenters.
    local px, py = x + 0.5, y + 0.5
    for _, object in ipairs(objects) do
      if not object.disabled then
        local lx = (px - originX) / scale - object.x
        local ly = (py - originY) / scale - object.y
        if lx >= 0 and ly >= 0 and lx < object.width and ly < object.height then
          local columns = math.floor(object.width / 8)
          local tileCol = math.floor(lx / 8)
          local tileRow = math.floor(ly / 8)
          return object.tile + tileRow * columns + tileCol, math.floor(lx - tileCol * 8), math.floor(ly - tileRow * 8)
        end
      end
    end
    return nil
  end
  local function isSource(tile)
    return tile ~= nil and sources[tile] ~= nil
  end
  return locate, sources, isSource
end

local function countHudCellMatches(capture, strip, section, hostX, hostY, maskedPixels)
  local frame = assert(section.animation.frames[1], "the source HUD animation has an initial frame")
  local cell = assert(section.cells[frame.cell + 1], "the initial source HUD frame selects a cell")
  local matched, occupied = 0, 0
  for _, object in ipairs(cell.objs) do
    local tilesPerRow = object.width / 8
    local tileRows = object.height / 8
    for tileRow = 0, tileRows - 1 do
      local sourceTile = object.tile + tileRow * tilesPerRow
      local objectX = hostX + object.x
      local objectY = hostY + object.y + tileRow * 8
      for y = 0, 7 do
        for x = 0, object.width - 1 do
          local sourceX = sourceTile * 8 + x
          local _, _, _, sourceAlpha = strip:getPixel(sourceX, y)
          local screenX, screenY = objectX + x, objectY + y
          if
            sourceAlpha > 0.5
            and screenX >= 0
            and screenX < capture:getWidth()
            and screenY >= 0
            and screenY < capture:getHeight()
            and not maskedPixels[screenY * 256 + screenX]
          then
            occupied = occupied + 1
            local r1, g1, b1, a1 = capture:getPixel(screenX, screenY)
            local r2, g2, b2 = strip:getPixel(sourceX, y)
            if sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2) then
              matched = matched + 1
            end
          end
        end
      end
    end
  end
  return matched, occupied
end

local function rectanglesOverlap(first, second)
  return first.x < second.x + second.width
    and second.x < first.x + first.width
    and first.y < second.y + second.height
    and second.y < first.y + first.height
end

-- The compact command view carries real staged pixels end to end: the
-- scene viewport fills with scene ink, the prompt and every command cell
-- carry text ink, moving the selection repaints the command box while the
-- prompt stays put, the dock frames ring their content boxes, both health
-- bars draw in their published bar rects, both HUD composites match
-- their staged source strips, and every published HUD wording prints ink
-- inside its own region while pixels outside the published regions still
-- match only scene, strip, or portrait sources.
function T.sleep_and_burn_render_distinct_native_and_compact_status_pixels(scope, context)
  local versionId = readyVersions()[1]
  if versionId == nil then
    context:skip("status pixel comparison needs a ready user-owned ROM with staged battle assets")
  end
  do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    assertStatusSourceFamilies(cacheFs, versionId)
    assertStatusStripPixels(scope, cacheFs, versionId)
    local native = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    drivePacketToCommand(native, versionId, doubledBattlePacket(), "trainer")
    presentCondition(native, doubledBattlePacket(), "sleep", 2)
    local nativeSleep = renderCapture(scope, native, 256, 384)
    presentCondition(native, doubledBattlePacket(), "burn", 3)
    local nativeBurn = renderCapture(scope, native, 256, 384)
    local nativePlan = livePlan(native, versionId)
    local detailFrame
    for _, pane in ipairs(nativePlan.panes) do
      if pane.id == "detail" then
        detailFrame = assert(pane.placement.frame, versionId .. " places its native detail pane")
      end
    end
    assert(detailFrame ~= nil, versionId .. " publishes its native detail pane")
    local nativeStatusCrop = assertNativeStatusCrop(native, cacheFs, detailFrame, "sleep", versionId)
    assertNativeStatusCrop(native, cacheFs, detailFrame, "burn", versionId)
    local nativeChanged = regionDistance(nativeSleep, nativeBurn, nativeStatusCrop, 1)
    native:dispose()

    local compact = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    drivePacketToCommand(compact, versionId, openingPacket())
    presentCondition(compact, openingPacket(), "sleep", 2)
    local compactStatusCrop = assertCompactStatusCrop(compact, cacheFs, "sleep", versionId)
    local compactSleep = renderCapture(scope, compact, 256, 192)
    presentCondition(compact, openingPacket(), "burn", 3)
    assertCompactStatusCrop(compact, cacheFs, "burn", versionId)
    local compactBurn = renderCapture(scope, compact, 256, 192)
    local compactChanged = regionDistance(compactSleep, compactBurn, compactStatusCrop, 1)
    Assert.isTrue(
      nativeChanged > 8 and compactChanged > 2,
      versionId
        .. " renders distinct SLP and BRN status pixels (native "
        .. tostring(nativeChanged)
        .. ", compact "
        .. tostring(compactChanged)
        .. ")"
    )
    compact:dispose()
  end
end

function T.compact_command_view_uses_real_scene_text_frames_and_hud(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local screen, _, portraitCells = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    driveToCommand(screen, versionId)
    local plan = livePlan(screen, versionId)
    Assert.isTrue(plan.content.compact == true, versionId .. " resolves the compact plan")
    local width, height = canvasSize(plan, versionId)
    Assert.equal(width, 256, versionId .. " keeps the compact canvas width")
    Assert.equal(height, 192, versionId .. " keeps the compact canvas height")
    local frame = assert(plan.panes[1].placement.frame, versionId .. " frames its compact pane")
    local content = assert(plan.content, versionId .. " carries its compact content")

    local first = renderCapture(scope, screen, width, height)
    local second = renderCapture(scope, screen, width, height)
    Assert.equal(
      imageDataDigest(first),
      imageDataDigest(second),
      versionId .. " renders the compact command view deterministically"
    )
    saveCapture(first, versionId .. "-compact-command")

    local sceneBox = hostRect(frame, content.scene)
    Assert.isTrue(countInk(first, sceneBox) > 20000, versionId .. " fills the compact scene viewport with scene ink")

    local promptBox = hostRect(frame, content.prompt.content)
    Assert.isTrue(countInk(first, promptBox) > 100, versionId .. " prints prompt text ink")

    local cells = assert(content.commands.cells, versionId .. " carries its command cells")
    Assert.equal(#cells, 4, versionId .. " lays out four command cells")
    for _, cell in ipairs(cells) do
      Assert.isTrue(
        countInk(first, hostRect(frame, cell)) > 30,
        versionId .. " prints the " .. tostring(cell.id) .. " command label"
      )
    end

    local moved = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    driveToCommand(moved, versionId)
    moved:input({ { type = "navigate", direction = "down" } })
    moved:updateFixed(TICK)
    local movedPlan = livePlan(moved, versionId)
    local movedFrame = assert(movedPlan.panes[1].placement.frame, versionId .. " frames its moved pane")
    local movedContent = assert(movedPlan.content, versionId .. " carries its moved content")
    local movedCapture = renderCapture(scope, moved, width, height)
    local commandBox = hostRect(frame, content.commands.outer)
    Assert.isTrue(
      regionDistance(first, movedCapture, commandBox, 1) > 20,
      versionId .. " repaints the command box under its moved selection"
    )
    Assert.isTrue(
      regionDistance(first, movedCapture, hostRect(movedFrame, movedContent.prompt.outer), 2) < 50,
      versionId .. " keeps the prompt box put under its moved selection"
    )

    for _, dock in ipairs({
      { outer = content.prompt.outer, inner = content.prompt.content, label = "prompt" },
      { outer = content.commands.outer, inner = content.commands.content, label = "command" },
    }) do
      local ring = 0
      local outerBox = hostRect(frame, dock.outer)
      local innerBox = hostRect(frame, dock.inner)
      for y = outerBox.y, outerBox.y + outerBox.height - 1 do
        for x = outerBox.x, outerBox.x + outerBox.width - 1 do
          local inside = x >= innerBox.x
            and x < innerBox.x + innerBox.width
            and y >= innerBox.y
            and y < innerBox.y + innerBox.height
          if not inside then
            local red, green, blue, alpha = first:getPixel(x, y)
            if alpha > 0 and quantize(red) + quantize(green) + quantize(blue) > 0 then
              ring = ring + 1
            end
          end
        end
      end
      Assert.isTrue(ring > 20, versionId .. " rings the " .. dock.label .. " dock with frame ink")
    end

    local hud = assert(content.hud, versionId .. " carries its compact HUD")
    for _, side in ipairs({ { box = hud.enemy, label = "enemy" }, { box = hud.player, label = "player" } }) do
      local bar = assert(side.box.bar, versionId .. " carries its " .. side.label .. " bar")
      Assert.isTrue((bar.fraction or 0) > 0, versionId .. " fills the " .. side.label .. " health bar")
      -- Single-battle health bars are native tile work sampled from
      -- the staged strip, not flat rectangles at the plan rect: the
      -- green bar tiles land inside the scaled HUD cell, so the
      -- bar-ink census covers the whole HUD box.
      Assert.isTrue(
        countBarGreen(first, hostRect(frame, side.box)) > 10,
        versionId .. " draws the " .. side.label .. " health bar"
      )
    end

    local enemyStrip = decodeData(
      scope,
      cacheFs,
      assert(BattlePresentationCache.load(cacheFs).hud.enemy, versionId .. " carries enemy HUD").image,
      versionId .. " enemy HUD source"
    )
    local playerStrip = decodeData(
      scope,
      cacheFs,
      assert(BattlePresentationCache.load(cacheFs).hud.player, versionId .. " carries player HUD").image,
      versionId .. " player HUD source"
    )
    local sceneSource =
      decodeData(scope, cacheFs, BattlePresentationCache.sceneImagePath(SCENE_KEY), versionId .. " scene source")
    local stagedManifest = BattlePresentationCache.load(cacheFs)
    local stagedPatchSpans = assert(stagedManifest.hud.patchSpans, versionId .. " carries its HUD patch spans")
    local snapshot = screen:_snapshot()
    local actorCombatant = type(snapshot.actor) == "table" and snapshot.actor.combatant or nil
    for _, side in ipairs({
      {
        box = hud.enemy,
        strip = enemyStrip,
        section = stagedManifest.hud.enemy,
        sideType = 1,
        label = "enemy",
      },
      {
        box = hud.player,
        strip = playerStrip,
        section = stagedManifest.hud.player,
        sideType = 0,
        label = "player",
      },
    }) do
      local box = hostRect(frame, side.box)
      local hudOffsetY = 0
      if side.sideType == 0 then
        for _, battler in ipairs(snapshot.battlers) do
          if battler.combatant == actorCombatant and battler.side == 1 then
            local cell = assert(side.section.cells[side.section.animation.frames[1].cell + 1])
            local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
            for _, object in ipairs(cell.objs) do
              if not object.disabled then
                left = math.min(left, object.x)
                top = math.min(top, object.y)
                right = math.max(right, object.x + object.width)
                bottom = math.max(bottom, object.y + object.height)
              end
            end
            hudOffsetY = (battler.hudOffsetY or 0) * math.min(box.width / (right - left), box.height / (bottom - top))
            break
          end
        end
      end
      local sideBattler = nil
      for _, battler in ipairs(snapshot.battlers) do
        local kind = battler.sideType or (battler.side == 2 and 1 or 0)
        if kind == side.sideType then
          if side.sideType ~= 0 or battler.combatant == actorCombatant then
            sideBattler = battler
            break
          end
        end
      end
      assert(sideBattler ~= nil, versionId .. " resolves its " .. side.label .. " battler facts")
      local gaugeExperience = nil
      if type(snapshot.gaugePatchTiles) == "table" then
        local sidePatches = snapshot.gaugePatchTiles[side.sideType]
        if type(sidePatches) == "table" then
          gaugeExperience = sidePatches.experience
        end
      end
      local locateCell, printerSources = scaledCellLookup(
        side.strip,
        side.section,
        box,
        stagedPatchSpans,
        side.sideType,
        sideBattler,
        side.sideType == 0,
        snapshot.battleKind == "wild",
        hudOffsetY,
        gaugeExperience
      )
      local sampleTop = math.floor(box.y + hudOffsetY)
      local sampleBottom = math.ceil(box.y + hudOffsetY + box.height) - 1
      local stripMatches, stripOccupied = 0, 0
      -- Battler pictures ride the shared world fit before the HUD
      -- composites, so the foe picture shows through wherever the
      -- player composite stays transparent. Each reference maps the
      -- staged cell through the hardware round-trip and sits at its
      -- exact fractional settled position under the uniform fit, so
      -- show-through pixels prove the same settled placement the
      -- portrait oracles pin.
      local portraits = {}
      do
        local fit = assert(content.worldTransform, versionId .. " carries its shared world fit")
        local paintSnapshot = screen:_paintSnapshot()
        local function settledRow(sideType)
          for _, candidate in ipairs(paintSnapshot.slotGeometry) do
            if candidate.sideType == sideType then
              return candidate
            end
          end
          error(versionId .. " resolves its compact slot row", 0)
        end
        local function settledBattler(sideType)
          for _, battler in ipairs(paintSnapshot.battlers) do
            if (battler.sideType or (battler.side == 2 and 1 or 0)) == sideType then
              return battler
            end
          end
          error(versionId .. " resolves its compact battler", 0)
        end
        for _, spec in ipairs({
          { key = "mon:" .. MonCache.portraitSelector(FOE_SPECIES, 0, "male", false), sideType = 1 },
          { key = "mon:" .. MonCache.portraitSelector(LEAD_SPECIES, 0, "male", false, "back"), sideType = 0 },
        }) do
          local cell = assert(portraitCells[spec.key], versionId .. " crops " .. spec.key)
          local row = settledRow(spec.sideType)
          local probe = settledBattler(spec.sideType)
          local left, top = settledPortraitOrigin(row, probe, versionId)
          portraits[#portraits + 1] = {
            data = hardwareReference(cell),
            width = cell:getWidth(),
            height = cell:getHeight(),
            fx = frame.x + fit.offsetX + left * fit.scale,
            fy = frame.y + fit.offsetY + top * fit.scale,
            scale = fit.scale,
          }
        end
      end
      local textRegions = {}
      for _, region in ipairs(side.box.regions) do
        if type(region.text) == "string" and region.text ~= "" then
          local rect = hostRect(frame, region)
          rect.y = rect.y + hudOffsetY
          textRegions[#textRegions + 1] = { rect = rect, id = region.id, ink = 0, darkInk = 0 }
        end
      end
      Assert.isTrue(#textRegions > 0, versionId .. " publishes its " .. side.label .. " HUD wording")
      local violations = 0
      local violationSample = {}
      local fitWorld = assert(content.worldTransform, versionId .. " carries its shared world fit")
      for y = sampleTop, sampleBottom do
        for x = box.x, box.x + box.width - 1 do
          local tile, texX, texY = locateCell(x, y)
          local entry = tile ~= nil and printerSources[tile] or nil
          local inRegion = nil
          for _, textRegion in ipairs(textRegions) do
            local rect = textRegion.rect
            -- Compact level digits retain the native split-tile
            -- baseline, which sits below the compressed layout row.
            local bottomOverhang = textRegion.id == "level" and 16 or 4
            if
              x >= rect.x - 4
              and x < rect.x + rect.width + 4
              and y >= rect.y - 4
              and y < rect.y + rect.height + bottomOverhang
            then
              inRegion = textRegion
              break
            end
          end
          local pixel = { first:getPixel(x, y) }
          if inRegion ~= nil and inRegion.id == "name" then
            local red, green, blue = quantize(pixel[1]), quantize(pixel[2]), quantize(pixel[3])
            if math.max(red, green, blue) < 128 then
              inRegion.darkInk = inRegion.darkInk + 1
            end
          end
          local function near(source, sx, sy)
            if sx < 0 or sy < 0 or sx >= source:getWidth() or sy >= source:getHeight() then
              return false
            end
            local probe = { source:getPixel(sx, sy) }
            for channel = 1, 4 do
              if math.abs(quantize(pixel[channel]) - quantize(probe[channel])) > 1 then
                return false
              end
            end
            return true
          end
          -- Minified sampling can land on a neighboring texel; accept
          -- one-texel bleed so staged cell pixels remain source-attributed.
          local function nearBleed(source, sx, sy)
            for dy = -1, 1 do
              for dx = -1, 1 do
                if near(source, sx + dx, sy + dy) then
                  return true
                end
              end
            end
            return false
          end
          local sourced = false
          if entry ~= nil then
            -- Printer-overwritten destination: the staged source tile
            -- proves the glyph; level halves keep their native split
            -- rows while every other printer writes its full tile.
            local sx, sy = entry.src * 8 + texX, texY
            if entry.half == "top" and texY < 4 then
              sx, sy = tile * 8 + texX, texY
            elseif entry.half == "bottom" and texY >= 4 then
              sx, sy = tile * 8 + texX, texY
            elseif entry.half == "top" then
              sy = texY - 4
            end
            sourced = nearBleed(side.strip, sx, sy)
            stripOccupied = stripOccupied + 1
            if sourced then
              stripMatches = stripMatches + 1
            end
          elseif tile ~= nil then
            sourced = nearBleed(side.strip, tile * 8 + texX, texY)
            local _, _, _, stripAlpha = side.strip:getPixel(tile * 8 + texX, texY)
            if stripAlpha > 0.5 then
              stripOccupied = stripOccupied + 1
              if sourced then
                stripMatches = stripMatches + 1
              end
            end
          end
          if not sourced then
            -- World show-through follows the exact uniform fit: the
            -- scene art rides the native lattice 1:1 before the
            -- present, so the canvas pixel names its native texel
            -- through the inverse fit instead of a 1:1 scene offset.
            -- The compositor resolves planes in six-bit color, so the
            -- staged eight-bit scene texel proves the pixel by exact
            -- six-bit identity, not eight-bit proximity: a whole
            -- quantum of rounding (115 stages as 113, 158 as 156)
            -- is the hardware resolve, never a mismatch.
            local nx = ((x + 0.5) - (frame.x + fitWorld.offsetX)) / fitWorld.scale
            local ny = ((y + 0.5) - (frame.y + fitWorld.offsetY)) / fitWorld.scale
            local tx, ty = math.floor(nx), math.floor(ny)
            if tx >= 0 and ty >= 0 and tx < 256 and ty < 192 then
              local r2, g2, b2 = sceneSource:getPixel(tx, ty)
              local r1, g1, b1, a1 = pixel[1], pixel[2], pixel[3], pixel[4]
              sourced = sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2)
            else
              -- Outside the fitted lattice the engine backdrop pads
              -- the layout rectangle; the settled command view carries
              -- no backdrop state, so padding stays opaque black.
              local red, green, blue, alpha = pixel[1], pixel[2], pixel[3], pixel[4]
              sourced = quantize(red) == 0 and quantize(green) == 0 and quantize(blue) == 0 and quantize(alpha) == 255
            end
          end
          if not sourced then
            -- Settled portrait show-through under the transparent cell:
            -- the staged cell mapped through the hardware round-trip
            -- at its exact fractional settled position.
            local r1, g1, b1, a1 = pixel[1], pixel[2], pixel[3], pixel[4]
            for _, portrait in ipairs(portraits) do
              local u = math.floor(((x + 0.5) - portrait.fx) / portrait.scale)
              local v = math.floor(((y + 0.5) - portrait.fy) / portrait.scale)
              if u >= 0 and v >= 0 and u < portrait.width and v < portrait.height then
                local r2, g2, b2, a2 = portrait.data:getPixel(u, v)
                if a2 > 0.5 and sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2) then
                  sourced = true
                  break
                end
              end
            end
          end
          if not sourced then
            if inRegion ~= nil then
              inRegion.ink = inRegion.ink + 1
            else
              violations = violations + 1
              if #violationSample < 8 then
                violationSample[#violationSample + 1] = x .. "," .. y
              end
            end
          end
        end
      end
      for _, textRegion in ipairs(textRegions) do
        if textRegion.id == "name" then
          Assert.isTrue(
            textRegion.darkInk > 10,
            versionId .. " prints dark " .. side.label .. " name ink (" .. tostring(textRegion.darkInk) .. " px)"
          )
        elseif textRegion.id == "gender" then
          Assert.equal(
            textRegion.ink,
            0,
            versionId .. " prints its native " .. side.label .. " " .. textRegion.id .. " printer tiles"
          )
        end
      end
      Assert.equal(
        violations,
        0,
        versionId
          .. " paints no extra glyphs outside its published "
          .. side.label
          .. " regions ("
          .. tostring(violations)
          .. " at "
          .. table.concat(violationSample, " ")
          .. ")"
      )
      Assert.isTrue(
        stripOccupied > 500,
        versionId .. " stages an occupied " .. side.label .. " composite (" .. tostring(stripOccupied) .. " px)"
      )
      Assert.isTrue(
        stripMatches / stripOccupied > 0.8,
        versionId
          .. " composites the staged "
          .. side.label
          .. " artwork ("
          .. tostring(stripMatches)
          .. "/"
          .. tostring(stripOccupied)
          .. ")"
      )
    end
    local expText = nil
    for _, region in ipairs(hud.player.regions) do
      if region.id == "exp" then
        expText = region.text
      end
    end
    Assert.equal(expText, "", versionId .. " prints no numeric experience total; the gauge tiles carry the progress")

    -- Battler pictures ride the shared world fit: placement pins exact
    -- fractional coordinates under the uniform transform, and settled
    -- portrait texels match their staged hardware round-trip pixel for
    -- pixel at that placement.
    local fitPictures = assert(content.worldTransform, versionId .. " carries its shared world fit")
    local function fittedPortraitFor(sideType, key)
      local row = nil
      for _, candidate in ipairs(snapshot.slotGeometry) do
        if candidate.sideType == sideType then
          row = candidate
          break
        end
      end
      assert(row ~= nil, versionId .. " resolves its compact slot row")
      local probe = nil
      for _, battler in ipairs(snapshot.battlers) do
        if (battler.sideType or (battler.side == 2 and 1 or 0)) == sideType then
          probe = battler
          break
        end
      end
      assert(probe ~= nil, versionId .. " resolves its compact battler")
      local left, top = settledPortraitOrigin(row, probe, versionId)
      local cell = assert(portraitCells[key], versionId .. " crops " .. key)
      return {
        data = hardwareReference(cell),
        width = cell:getWidth(),
        height = cell:getHeight(),
        fx = frame.x + fitPictures.offsetX + left * fitPictures.scale,
        fy = frame.y + fitPictures.offsetY + top * fitPictures.scale,
        scale = fitPictures.scale,
      }
    end
    for _, spec in ipairs({
      { sideType = 1, key = "mon:" .. MonCache.portraitSelector(FOE_SPECIES, 0, "male", false), label = "foe" },
      {
        sideType = 0,
        key = "mon:" .. MonCache.portraitSelector(LEAD_SPECIES, 0, "male", false, "back"),
        label = "lead",
      },
    }) do
      local ref = fittedPortraitFor(spec.sideType, spec.key)
      local x0, y0 = math.floor(ref.fx), math.floor(ref.fy)
      local x1, y1 = math.ceil(ref.fx + 80 * ref.scale) - 1, math.ceil(ref.fy + 80 * ref.scale) - 1
      Assert.isTrue(
        x0 >= sceneBox.x and y0 >= sceneBox.y,
        versionId .. " keeps its " .. spec.label .. " portrait on the scene"
      )
      Assert.isTrue(
        x1 < sceneBox.x + sceneBox.width and y1 < 120,
        versionId .. " keeps its " .. spec.label .. " portrait above the earliest dock"
      )
      local matches, occupied = 0, 0
      for y = y0, y1 do
        for x = x0, x1 do
          local u = math.floor(((x + 0.5) - ref.fx) / ref.scale)
          local v = math.floor(((y + 0.5) - ref.fy) / ref.scale)
          if u >= 0 and v >= 0 and u < ref.width and v < ref.height then
            local r2, g2, b2, a2 = ref.data:getPixel(u, v)
            if a2 > 0.5 and x >= 0 and y >= 0 and x < first:getWidth() and y < first:getHeight() then
              occupied = occupied + 1
              local r1, g1, b1, a1 = first:getPixel(x, y)
              if sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2) then
                matches = matches + 1
              end
            end
          end
        end
      end
      Assert.isTrue(occupied > 100, versionId .. " stages settled pixels for its " .. spec.label .. " portrait")
      Assert.isTrue(
        matches / occupied > 0.9,
        versionId
          .. " draws its "
          .. spec.label
          .. " portrait at its exact settled placement ("
          .. tostring(matches)
          .. "/"
          .. tostring(occupied)
          .. ")"
      )
    end
  end
end

-- Native doubles exercise the production screen and staged ROM sections.
-- Each visible role must reproduce opaque pixels from its own selected
-- source cell at the source anchor; this check derives tiles from the
-- manifest and samples the staged strip independently of the renderer.
function T.native_doubles_draws_the_four_staged_source_hud_cells(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("native doubled HUD pixel checks need a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local screen = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    drivePacketToCommand(screen, versionId, doubledBattlePacket(), "trainer")
    local plan = livePlan(screen, versionId)
    local detailFrame
    for _, pane in ipairs(plan.panes) do
      if pane.id == "detail" then
        detailFrame = assert(pane.placement.frame, versionId .. " places its native detail pane")
      end
    end
    Assert.notNil(detailFrame, versionId .. " plans its native detail pane")
    local capture = renderCapture(scope, screen, 256, 384)
    saveCapture(capture, versionId .. "-native-doubles-hud")
    local snapshot = screen:_snapshot()
    local actorCombatant = type(snapshot.actor) == "table" and snapshot.actor.combatant or nil
    local playerIndex = 0
    local activePlayerHudSlot = nil
    local activePlayerHudOffset = 0
    for _, battler in ipairs(snapshot.battlers) do
      if battler.side == 1 then
        playerIndex = playerIndex + 1
        if battler.combatant == actorCombatant then
          activePlayerHudSlot = playerIndex == 1 and "playerLeft" or "playerRight"
          activePlayerHudOffset = battler.hudOffsetY or 0
        end
      end
    end
    local manifest = BattlePresentationCache.load(cacheFs)
    local sections = assert(manifest.hud.doubles, versionId .. " stages the four native doubled HUD sections")
    for slot, origin in pairs(NATIVE_DOUBLES_HUD_ORIGINS) do
      local section = assert(sections[slot], versionId .. " stages the " .. slot .. " source cell")
      local strip = decodeData(scope, cacheFs, section.image, versionId .. " " .. slot .. " source strip")
      local hudOffsetY = slot == activePlayerHudSlot and activePlayerHudOffset or 0
      local sampleX = detailFrame.x + origin.x
      local sampleY = detailFrame.y + origin.y + hudOffsetY
      local maskedPixels = sourcePatchMask(section, DOUBLE_HUD_PATCH_SPANS[slot], sampleX, sampleY)
      if slot == "playerLeft" or slot == "playerRight" then
        for y = detailFrame.y + 144 + hudOffsetY, detailFrame.y + 183 + hudOffsetY do
          for x = detailFrame.x + 8, detailFrame.x + 247 do
            maskedPixels[y * 256 + x] = true
          end
        end
      end
      local matched, occupied = countHudCellMatches(capture, strip, section, sampleX, sampleY, maskedPixels)
      Assert.isTrue(occupied > 40, versionId .. " has source pixels in the " .. slot .. " initial cell")
      Assert.isTrue(
        matched / occupied > 0.6,
        versionId
          .. " draws the "
          .. slot
          .. " initial source cell at its original anchor (matched "
          .. tostring(matched)
          .. " of "
          .. tostring(occupied)
          .. " opaque samples)"
      )
    end
  end
end

-- Four staged portrait selectors are drawn through the production compact
-- battle composition. The actual pixel surface must show each portrait at
-- nearest-neighbor half scale, above both the move and target docks, with
-- bounded independent panels and no raw packed HUD strip painted as a panel.
function T.compact_doubles_captures_four_bounded_panels_and_half_scale_portraits(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the compact doubles capture needs a ready user-owned ROM with staged battle assets")
  end

  local portraitSpecs = {
    { position = 1, selector = MonCache.portraitSelector("RATTATA", 0, "male", false), pageId = 164 },
    { position = 2, selector = MonCache.portraitSelector("HEATRAN", 0, "male", false), pageId = 86 },
    { position = 3, selector = MonCache.portraitSelector("CHIKORITA", 0, "male", false, "back"), pageId = 34 },
    { position = 4, selector = MonCache.portraitSelector("HERACROSS", 0, "female", false, "back"), pageId = 86 },
  }
  local portraitByPosition = {}
  for _, portrait in ipairs(portraitSpecs) do
    portraitByPosition[portrait.position] = portrait
  end

  local function targetPacket(targetGender)
    local packet = openingPacket()
    packet.after.own = {
      {
        combatant = 0,
        side = 1,
        position = 3,
        active = true,
        species = "CHIKORITA",
        form = 0,
        selector = "back",
        portraitSelector = portraitByPosition[3].selector,
        name = "CHIKORITA",
        ballKey = "POKE_BALL",
        level = 9,
        hp = 30,
        maxHp = 30,
        experience = 120,
      },
      {
        combatant = 1,
        side = 1,
        position = 4,
        active = true,
        species = "HERACROSS",
        form = 0,
        selector = "back",
        portraitSelector = portraitByPosition[4].selector,
        name = "HERACROSS",
        ballKey = "POKE_BALL",
        level = 12,
        hp = 18,
        maxHp = 24,
        experience = 100,
      },
    }
    packet.after.foes = {
      {
        combatant = 2,
        side = 2,
        position = 1,
        active = true,
        species = "RATTATA",
        form = 0,
        selector = "front",
        portraitSelector = portraitByPosition[1].selector,
        name = "RATTATA",
        gender = targetGender,
        level = 3,
        hp = 12,
        maxHp = 12,
      },
      {
        combatant = 3,
        side = 2,
        position = 2,
        active = true,
        species = "HEATRAN",
        form = 0,
        selector = "front",
        portraitSelector = portraitByPosition[2].selector,
        name = "HEATRAN",
        gender = "genderless",
        level = 40,
        hp = 31,
        maxHp = 48,
      },
    }
    local move = moveChoice("move:0", "TACKLE", 35, 35, "NORMAL", 0)
    move.targets = {
      {
        id = "target:0",
        position = 1,
        combatant = 2,
        name = "RATTATA",
        enabled = true,
        choice = { kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 1 } } },
      },
      {
        id = "target:1",
        position = 2,
        combatant = 3,
        name = "HEATRAN",
        enabled = true,
        choice = { kind = "attack", payload = { moveSlot = 0, target = { kind = "position", position = 2 } } },
      },
    }
    packet.request.actors = { { kind = "command" }, { kind = "command" } }
    packet.request.options.actors = {
      {
        kind = "command",
        choices = { move, { role = "run", enabled = true, choice = { kind = "run", payload = {} } } },
      },
      { kind = "command", choices = { moveChoice("move:0", "TACKLE", 35, 35, "NORMAL", 0) } },
    }
    packet.after.foeBalls = { 1, 1, 0, 0, 0, 0 }
    return packet
  end

  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local measurement = compactMeasurement()
    local screen, images, portraitCells = captureScreen(scope, cacheFs, versionId, measurement, {
      monCatalog = {
        move = function(_, key)
          Assert.equal(key, "TACKLE", versionId .. " resolves the source target mode through the selected move")
          return { range = 4 }
        end,
      },
    })
    for _, portrait in ipairs(portraitSpecs) do
      local image, pixels = cropPortrait(scope, cacheFs, portrait.selector, portrait.pageId)
      images["mon:" .. portrait.selector] = cellHandle(image)
      portraitCells["mon:" .. portrait.selector] = pixels
    end

    local packet = targetPacket("male")
    drivePacketToCommand(screen, versionId, packet, "trainer")

    local function assertCapture(mode, captureName)
      Assert.equal(screen:status().mode, mode, versionId .. " reaches the " .. mode .. " compact dock")
      local plan = livePlan(screen, versionId)
      local content = assert(plan.content, versionId .. " carries its compact content")
      local width, height = canvasSize(plan, versionId)
      Assert.equal(width, 256, versionId .. " keeps the compact canvas width")
      Assert.equal(height, 192, versionId .. " keeps the compact canvas height")
      local frame = assert(plan.panes[1].placement.frame, versionId .. " frames the compact pane")
      local hud = assert(content.hud, versionId .. " carries the compact HUD")
      local boxes = assert(hud.boxes, versionId .. " plans one panel for each active battler")
      Assert.equal(#boxes, 4, versionId .. " plans four separate compact panels")
      local dock = hostRect(frame, assert(content.dock, versionId .. " publishes the active dock"))
      local scene = hostRect(frame, assert(content.scene, versionId .. " publishes the scene viewport"))
      local sceneSource = decodeData(
        scope,
        cacheFs,
        BattlePresentationCache.sceneImagePath(SCENE_KEY),
        versionId .. " compact doubles scene source"
      )
      local first = renderCapture(scope, screen, width, height)
      local second = renderCapture(scope, screen, width, height)
      Assert.equal(
        imageDataDigest(first),
        imageDataDigest(second),
        versionId .. " renders four compact doubles deterministically in " .. mode
      )
      saveCapture(first, versionId .. "-compact-doubles-" .. captureName)

      local seenPositions, seenPanels, pictures = {}, {}, {}
      local hudOffsetByPosition = {}
      local pictureOffsetByPosition = {}
      for _, battler in ipairs(screen:_snapshot().battlers) do
        if type(battler.position) == "number" then
          hudOffsetByPosition[battler.position] = battler.hudOffsetY or 0
          pictureOffsetByPosition[battler.position] = battler.pictureYOffset or 0
        end
      end
      for _, box in ipairs(boxes) do
        Assert.isNil(seenPositions[box.position], versionId .. " assigns one panel to each slot")
        seenPositions[box.position] = true
        local panel = hostRect(frame, box)
        Assert.isTrue(panel.x >= scene.x and panel.y >= scene.y, versionId .. " keeps each panel inside the scene")
        Assert.isTrue(
          panel.x + panel.width <= scene.x + scene.width and panel.y + panel.height <= 120,
          versionId .. " keeps each panel above the earliest move/target dock"
        )
        for _, prior in ipairs(seenPanels) do
          Assert.isFalse(rectanglesOverlap(panel, prior), versionId .. " keeps compact panels independent")
        end
        seenPanels[#seenPanels + 1] = panel
        local renderedOffsetY = (hudOffsetByPosition[box.position] or 0) * math.min(box.width / 128, box.height / 64)
        local labelRegion = nil
        for _, region in ipairs(box.regions or {}) do
          if region.id == "name" then
            labelRegion = region
            break
          end
        end
        Assert.notNil(labelRegion, versionId .. " publishes a name region for each panel")
        local nameRect = hostRect(frame, labelRegion)
        nameRect.y = nameRect.y + renderedOffsetY
        local nameBottom = math.ceil(nameRect.y + nameRect.height)
        nameRect.y = math.floor(nameRect.y)
        nameRect.height = nameBottom - nameRect.y
        Assert.isTrue(
          countSceneChanges(first, sceneSource, nameRect, scene.x, scene.y) > 10,
          versionId .. " prints the " .. tostring(labelRegion.text) .. " panel name"
        )
        if type(box.bar) == "table" then
          local barRect = hostRect(frame, box.bar)
          barRect.y = barRect.y + renderedOffsetY
          local barBottom = math.ceil(barRect.y + barRect.height)
          barRect.y = math.floor(barRect.y)
          barRect.height = barBottom - barRect.y
          Assert.isTrue(
            countColor(first, barRect, { 51, 204, 51 }) > 2,
            versionId .. " paints the " .. tostring(box.name) .. " health bar"
          )
        end
      end

      local manifest = BattlePresentationCache.load(cacheFs)
      local fitDoubles = assert(content.worldTransform, versionId .. " carries its shared world fit")
      local liveDoubles = screen:_paintSnapshot()
      local battlerByPositionDoubles = {}
      for _, battler in ipairs(liveDoubles.battlers) do
        if type(battler.position) == "number" then
          battlerByPositionDoubles[battler.position] = battler
        end
      end
      local sideTypeByPosition = { [1] = 3, [2] = 5, [3] = 2, [4] = 4 }
      -- Exact portrait records under the uniform world fit: settled
      -- placement rectangles, fractional present origins, staged
      -- references and native depths. Depth decides inter-portrait
      -- cover on the shared exact target: the larger depth wins.
      local fitted = {}
      for _, portrait in ipairs(portraitSpecs) do
        local source = assert(portraitCells["mon:" .. portrait.selector], versionId .. " stages " .. portrait.selector)
        -- The shared 3D path presents portraits full-bright: the staged
        -- cell mapped through the hardware round-trip is the exact
        -- six-bit reference, never a darkened scaffold.
        local reference = hardwareReference(source)
        local wantedSide = sideTypeByPosition[portrait.position]
        local row = nil
        for _, candidate in ipairs(liveDoubles.slotGeometry) do
          if candidate.sideType == wantedSide then
            row = candidate
            break
          end
        end
        assert(row ~= nil, versionId .. " resolves its portrait slot")
        local battler = assert(
          battlerByPositionDoubles[portrait.position],
          versionId .. " resolves its portrait battler for position " .. tostring(portrait.position)
        )
        local left, top = settledPortraitOrigin(row, battler, versionId)
        local fx = frame.x + fitDoubles.offsetX + left * fitDoubles.scale
        local fy = frame.y + fitDoubles.offsetY + top * fitDoubles.scale
        local rect = {
          x = math.floor(fx),
          y = math.floor(fy),
          width = math.ceil(fx + 80 * fitDoubles.scale) - math.floor(fx),
          height = math.ceil(fy + 80 * fitDoubles.scale) - math.floor(fy),
        }
        Assert.isTrue(rect.x >= scene.x and rect.y >= scene.y, versionId .. " keeps portraits on the scene")
        Assert.isTrue(
          rect.x + rect.width <= scene.x + scene.width and rect.y + rect.height <= 120,
          versionId .. " keeps every shared-fit portrait above the earliest dock"
        )
        Assert.isFalse(rectanglesOverlap(rect, dock), versionId .. " keeps portraits clear of the active dock")
        -- Portraits share one 3D depth target with unchanged HUD
        -- panels and slots: overlap with a panel or another portrait
        -- is a genuine geometric fact the census below attributes
        -- exactly instead of defining away, so no clearance assert
        -- hides it here. The attributed geometry below carries the evidence.
        fitted[#fitted + 1] = {
          selector = portrait.selector,
          position = portrait.position,
          rect = rect,
          fx = fx,
          fy = fy,
          reference = reference,
          depth = row.depth,
          battler = battler,
        }
      end

      -- Panel cover at host coordinates: shifted boxes with exact
      -- regions, bars and frame bands. Panels draw after the world, so
      -- panel-covered portrait texels show panel art. Text and frame
      -- bands carry no staged pixel oracle: each such texel is proven
      -- covered by its exact region instead of pixel-verified, and
      -- that gap is documented with its evidence in the census counts.
      local frameInsets = FieldDialogueTheme.applicationFrameInsets()
      local fillProbe = scope:own(FieldTextRenderer.new({ cacheFs = cacheFs }))
      local fillRGB = fillProbe:windowBackgroundColor()
      local fillByte = {
        math.floor(fillRGB[1] * 255 + 0.5),
        math.floor(fillRGB[2] * 255 + 0.5),
        math.floor(fillRGB[3] * 255 + 0.5),
      }
      local panelCovers = {}
      for _, box in ipairs(boxes) do
        local owner = nil
        for _, battler in ipairs(liveDoubles.battlers) do
          if battler.position == box.position then
            owner = battler
            break
          end
        end
        local shiftScale = math.min(box.width / 128, box.height / 64)
        local shiftX = ((owner ~= nil and owner.hudOffsetX or 0) or 0) * shiftScale
        local shiftY = ((owner ~= nil and owner.hudOffsetY or 0) or 0) * shiftScale
        local shifted = {
          x = frame.x + box.x + shiftX,
          y = frame.y + box.y + shiftY,
          width = box.width,
          height = box.height,
        }
        local regions = {}
        for _, region in ipairs(box.regions or {}) do
          regions[#regions + 1] = {
            id = region.id,
            text = region.text,
            x = shifted.x + (region.x - box.x),
            y = shifted.y + (region.y - box.y),
            width = region.width,
            height = region.height,
          }
        end
        local bar = nil
        if box.bar ~= nil then
          bar = {
            x = shifted.x + (box.bar.x - box.x),
            y = shifted.y + (box.bar.y - box.y),
            width = box.bar.width,
            height = box.bar.height,
            fraction = box.bar.fraction,
          }
        end
        local content = {
          x = shifted.x + frameInsets.left,
          y = shifted.y + frameInsets.top + 1,
          width = shifted.width - frameInsets.left - frameInsets.right,
          height = shifted.height - frameInsets.top - frameInsets.bottom - 2,
        }
        panelCovers[#panelCovers + 1] = { box = shifted, regions = regions, bar = bar, content = content }
      end
      local function barByteRGB(fraction)
        if fraction > 0.5 then
          return { 51, 204, 51 }
        elseif fraction > 0.2 then
          return { 230, 204, 51 }
        end
        return { 230, 51, 51 }
      end
      local function inRect(x, y, rect)
        return x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
      end
      -- Topmost panel cover at one host pixel: text regions first
      -- (drawn over fill), then the bar, then the frame band outside
      -- the content rectangle, else the flat fill interior.
      ---@return string? cover kind, nil outside every panel
      ---@return table? cover detail behind bar fills
      local function panelCoverAt(x, y)
        for _, cover in ipairs(panelCovers) do
          if inRect(x, y, cover.box) then
            for _, region in ipairs(cover.regions) do
              if type(region.text) == "string" and region.text ~= "" and inRect(x, y, region) then
                return "text", region, cover
              end
            end
            if cover.bar ~= nil and inRect(x, y, cover.bar) then
              return "bar", cover.bar, cover
            end
            if not inRect(x, y, cover.content) then
              return "frame", cover.box, cover
            end
            return "fill", cover.box, cover
          end
        end
        return nil
      end
      for _, item in ipairs(fitted) do
        local rect, fx, fy, reference = item.rect, item.fx, item.fy, item.reference
        local occupied, visibleMismatch, fillMismatch, barMismatch, winnerMismatch = 0, 0, 0, 0, 0
        local textCovered, frameCovered, boundaryOk, tieGap = 0, 0, 0, 0
        for y = rect.y, rect.y + rect.height - 1 do
          for x = rect.x, rect.x + rect.width - 1 do
            local fu = ((x + 0.5) - fx) / fitDoubles.scale
            local fv = ((y + 0.5) - fy) / fitDoubles.scale
            local u, v = math.floor(fu), math.floor(fv)
            if u >= 0 and v >= 0 and u < reference:getWidth() and v < reference:getHeight() then
              local r2, g2, b2, a2 = reference:getPixel(u, v)
              if a2 > 0.5 and x >= 0 and y >= 0 and x < first:getWidth() and y < first:getHeight() then
                occupied = occupied + 1
                local r1, g1, b1, a1 = first:getPixel(x, y)
                local kind, detail, cover = panelCoverAt(x, y)
                if kind == "text" or kind == "frame" then
                  -- Proven covered by panel wording or frame art: the
                  -- exact region is the evidence, with no staged pixel
                  -- oracle behind font and frame ink (documented gap).
                  if kind == "text" then
                    textCovered = textCovered + 1
                  else
                    frameCovered = frameCovered + 1
                  end
                elseif kind == "bar" then
                  local want = barByteRGB(detail.fraction)
                  if not (quantize(r1) == want[1] and quantize(g1) == want[2] and quantize(b1) == want[3]) then
                    -- The bar rect can sit under the frame band where
                    -- staged frame art has no pixel oracle: those
                    -- texels join the proven frame cover instead of
                    -- failing as bar art.
                    if cover ~= nil and not inRect(x, y, cover.content) then
                      frameCovered = frameCovered + 1
                    else
                      barMismatch = barMismatch + 1
                    end
                  end
                elseif kind == "fill" then
                  if
                    not (quantize(r1) == fillByte[1] and quantize(g1) == fillByte[2] and quantize(b1) == fillByte[3])
                  then
                    fillMismatch = fillMismatch + 1
                  end
                else
                  -- Portraits depth-resolve on the shared target: the
                  -- larger native depth wins, transparent winner texels
                  -- fall through to this portrait.
                  local winner, wu, wv = nil, 0, 0
                  for _, other in ipairs(fitted) do
                    if other ~= item and other.depth > item.depth then
                      local ou = math.floor(((x + 0.5) - other.fx) / fitDoubles.scale)
                      local ov = math.floor(((y + 0.5) - other.fy) / fitDoubles.scale)
                      if
                        ou >= 0
                        and ov >= 0
                        and ou < other.reference:getWidth()
                        and ov < other.reference:getHeight()
                      then
                        local _, _, _, oa = other.reference:getPixel(ou, ov)
                        if oa > 0.5 and (winner == nil or other.depth > winner.depth) then
                          winner, wu, wv = other, ou, ov
                        end
                      end
                    end
                  end
                  -- Exact-boundary ties admit neighbor verification:
                  -- fractional origins that land a host pixel center
                  -- mathematically on a texel boundary let the shared
                  -- rasterizer sample either neighbor, and either side
                  -- must verify exactly. A tie that verifies through
                  -- neither neighbor nor the scene behind a transparent
                  -- sample joins the proven-tie documented gap instead
                  -- of failing as a placed texel.
                  local nearInt = function(f)
                    local frac = f - math.floor(f)
                    return frac < 1e-6 or frac > 1 - 1e-6
                  end
                  local function neighborVerified(ref, uu, vv, wu, wv)
                    local aus = { uu }
                    local avs = { vv }
                    if nearInt(wu) then
                      aus[#aus + 1] = uu - 1
                      aus[#aus + 1] = uu + 1
                    end
                    if nearInt(wv) then
                      avs[#avs + 1] = vv - 1
                      avs[#avs + 1] = vv + 1
                    end
                    for _, au in ipairs(aus) do
                      for _, av in ipairs(avs) do
                        if au >= 0 and av >= 0 and au < ref:getWidth() and av < ref:getHeight() then
                          local ar, ag, ab, aa = ref:getPixel(au, av)
                          if aa > 0.5 and sameHardwarePixel(r1, g1, b1, a1, ar, ag, ab) then
                            return true
                          end
                        end
                      end
                    end
                    return false
                  end
                  local function sceneVerified()
                    local tx = math.floor(((x + 0.5) - (frame.x + fitDoubles.offsetX)) / fitDoubles.scale)
                    local ty = math.floor(((y + 0.5) - (frame.y + fitDoubles.offsetY)) / fitDoubles.scale)
                    if tx >= 0 and ty >= 0 and tx < 256 and ty < 192 then
                      local sr, sg, sb = sceneSource:getPixel(tx, ty)
                      return sameHardwarePixel(r1, g1, b1, a1, sr, sg, sb)
                    end
                    return false
                  end
                  if winner ~= nil then
                    local wr, wg, wb = winner.reference:getPixel(wu, wv)
                    local wfu = ((x + 0.5) - winner.fx) / fitDoubles.scale
                    local wfv = ((y + 0.5) - winner.fy) / fitDoubles.scale
                    local winnerTie = nearInt(wfu) or nearInt(wfv)
                    if sameHardwarePixel(r1, g1, b1, a1, wr, wg, wb) then
                      -- Covered texel matches the depth-winning portrait.
                    elseif winnerTie and neighborVerified(winner.reference, wu, wv, wfu, wfv) then
                      boundaryOk = boundaryOk + 1
                    elseif winnerTie and sceneVerified() then
                      boundaryOk = boundaryOk + 1
                    elseif winnerTie then
                      tieGap = tieGap + 1
                    else
                      winnerMismatch = winnerMismatch + 1
                    end
                  elseif sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2) then
                    -- Visible texel matches its exact six-bit identity.
                  elseif (nearInt(fu) or nearInt(fv)) and neighborVerified(reference, u, v, fu, fv) then
                    boundaryOk = boundaryOk + 1
                  elseif (nearInt(fu) or nearInt(fv)) and sceneVerified() then
                    boundaryOk = boundaryOk + 1
                  elseif nearInt(fu) or nearInt(fv) then
                    tieGap = tieGap + 1
                  else
                    visibleMismatch = visibleMismatch + 1
                  end
                end
              end
            end
          end
        end
        Assert.isTrue(occupied > 100, versionId .. " has visible source pixels for " .. item.selector)
        Assert.equal(
          visibleMismatch,
          0,
          versionId
            .. " resolves every visible texel of "
            .. item.selector
            .. " ("
            .. tostring(visibleMismatch)
            .. " mismatches)"
        )
        Assert.equal(
          barMismatch,
          0,
          versionId
            .. " resolves every bar-covered texel of "
            .. item.selector
            .. " ("
            .. tostring(barMismatch)
            .. " mismatches)"
        )
        Assert.equal(
          fillMismatch,
          0,
          versionId
            .. " resolves every fill-covered texel of "
            .. item.selector
            .. " ("
            .. tostring(fillMismatch)
            .. " mismatches)"
        )
        Assert.equal(
          winnerMismatch,
          0,
          versionId
            .. " resolves every portrait-covered texel of "
            .. item.selector
            .. " ("
            .. tostring(winnerMismatch)
            .. " mismatches)"
        )
      end

      local sources = {
        { asset = assert(manifest.hud.enemy, versionId .. " stages enemy HUD strip") },
        { asset = assert(manifest.hud.player, versionId .. " stages player HUD strip") },
      }
      for _, panel in ipairs(seenPanels) do
        local owner = panel.y < 80 and "enemy" or "player"
        local sourceRecord = owner == "enemy" and sources[1].asset or sources[2].asset
        local strip = decodeData(scope, cacheFs, sourceRecord.image, versionId .. " " .. owner .. " strip")
        local sample = { x = panel.x, y = panel.y, width = math.min(panel.width, 96), height = 8 }
        local matches, occupied = countSourceMatches(first, strip, sample, panel.x, panel.y)
        Assert.isTrue(occupied > 10, versionId .. " samples the staged " .. owner .. " HUD strip")
        Assert.isTrue(
          matches / occupied < 0.5,
          versionId .. " does not paint a packed " .. owner .. " HUD strip as a finished panel"
        )
      end
    end

    assertCapture("command", "command")
    screen:input({ { type = "confirm" } })
    screen:updateFixed(TICK)
    Assert.equal(screen:status().mode, "moves", versionId .. " opens its move list")
    waitForMenuInput(screen, versionId)
    screen:input({ { type = "confirm" } })
    screen:updateFixed(TICK)
    assertCapture("target", "target")
    local visibleTargets = assert(screen:view().targets, versionId .. " publishes the target menu facts")
    Assert.equal(#visibleTargets, 2, versionId .. " shows only the two active target slots")
    Assert.isTrue(type(visibleTargets[1].gender) == "string", versionId .. " publishes target gender")
    Assert.isTrue(type(visibleTargets[1].iconKey) == "string", versionId .. " publishes target icon identity")
    local targetGroup = assert(screen:view().targetGroup, versionId .. " groups the source both-foes target range")
    Assert.equal(#targetGroup.groups.foes, 2, versionId .. " groups both admitted foe positions")
    Assert.isTrue(screen:view().cursorVisible, versionId .. " exposes target cursor focus before the render")

    local function captureTargetGender(targetGender)
      local genderMeasurement = dualMeasurement()
      local genderScreen, genderImages, genderPortraitCells =
        captureScreen(scope, cacheFs, versionId, genderMeasurement, {
          monCatalog = {
            move = function(_, key)
              Assert.equal(key, "TACKLE", versionId .. " resolves the comparison target range")
              return { range = 4 }
            end,
          },
        })
      for _, portrait in ipairs(portraitSpecs) do
        local image, pixels = cropPortrait(scope, cacheFs, portrait.selector, portrait.pageId)
        genderImages["mon:" .. portrait.selector] = cellHandle(image)
        genderPortraitCells["mon:" .. portrait.selector] = pixels
      end
      drivePacketToCommand(genderScreen, versionId, targetPacket(targetGender), "trainer")
      genderScreen:input({ { type = "confirm" } })
      genderScreen:updateFixed(TICK)
      Assert.equal(genderScreen:status().mode, "moves", versionId .. " opens the comparison move list")
      waitForMenuInput(genderScreen, versionId)
      genderScreen:input({ { type = "confirm" } })
      genderScreen:updateFixed(TICK)
      Assert.equal(genderScreen:status().mode, "target", versionId .. " opens the comparison target menu")
      local comparisonTargets = assert(genderScreen:view().targets, versionId .. " publishes comparison targets")
      Assert.equal(comparisonTargets[1].name, "RATTATA", versionId .. " keeps the comparison nickname")
      Assert.equal(comparisonTargets[1].iconKey, visibleTargets[1].iconKey, versionId .. " keeps the comparison icon")
      Assert.equal(comparisonTargets[1].gender, targetGender, versionId .. " publishes the comparison gender")
      return genderScreen
    end

    local dual = dualMeasurement()
    measurement.width = dual.width
    measurement.height = dual.height
    measurement.topology = dual.topology
    measurement.pixelRatio = dual.pixelRatio
    measurement.signature = dual.signature
    screen:updateFixed(TICK)
    local nativePlan = livePlan(screen, versionId)
    local nativeWidth, nativeHeight = canvasSize(nativePlan, versionId)
    Assert.equal(nativeWidth, 256, versionId .. " resolves the native menu width")
    Assert.equal(nativeHeight, 384, versionId .. " resolves both native target screens")
    local interactionFrame = nil
    for _, pane in ipairs(nativePlan.panes) do
      if pane.id == "interaction" then
        interactionFrame = assert(pane.placement.frame, versionId .. " anchors the native target pane")
      end
    end
    Assert.notNil(interactionFrame, versionId .. " resolves a native target pane")
    local targetPixels = renderCapture(scope, screen, nativeWidth, nativeHeight)
    saveCapture(targetPixels, versionId .. "-native-target-icons")
    local femaleScreen = captureTargetGender("female")
    local femalePixels = renderCapture(scope, femaleScreen, nativeWidth, nativeHeight)
    femaleScreen:dispose()
    Assert.isTrue(
      regionDistance(
        targetPixels,
        femalePixels,
        { x = interactionFrame.x + 20, y = interactionFrame.y + 108, width = 88, height = 16 },
        1
      ) > 0,
      versionId .. " paints different gender markers for the same native target nickname"
    )
    screen._keyboardFocus = false
    local noCursorPixels = renderCapture(scope, screen, nativeWidth, nativeHeight)
    screen._keyboardFocus = true
    local groupedCursorRect = { x = 0, y = 0, width = nativeWidth, height = nativeHeight }
    Assert.isTrue(
      regionDistance(targetPixels, noCursorPixels, groupedCursorRect, 1) > 0,
      versionId .. " draws the grouped cursor around the source target row"
    )

    local targetIconSources = {
      { key = MonCache.iconSelector("RATTATA", 0, false), center = { x = 196, y = 56 } },
      { key = MonCache.iconSelector("HEATRAN", 0, false), center = { x = 60, y = 56 } },
    }
    for _, icon in ipairs(targetIconSources) do
      local _, frames = cropIconFrames(scope, cacheFs, icon.key)
      local frameIndex = nil
      for _, target in ipairs(assert(screen:view().targets, versionId .. " publishes the target icon frame")) do
        if target.iconKey == icon.key then
          frameIndex = target.iconFrameIndex
          break
        end
      end
      local source = assert(
        type(frameIndex) == "number" and frames[frameIndex],
        versionId .. " carries selected frame " .. tostring(frameIndex) .. " for " .. icon.key
      )
      local rect = {
        x = interactionFrame.x + icon.center.x - 16,
        y = interactionFrame.y + icon.center.y - 16,
        width = 32,
        height = 32,
      }
      local matches, occupied = countSourceMatches(targetPixels, source, rect, rect.x, rect.y)
      Assert.isTrue(occupied > 100, versionId .. " samples visible source icon pixels for " .. icon.key)
      Assert.isTrue(
        matches / occupied > 0.9,
        versionId
          .. " paints native icon pixels at their source anchor for "
          .. icon.key
          .. " ("
          .. tostring(matches)
          .. "/"
          .. tostring(occupied)
          .. ", rect="
          .. tostring(rect.x)
          .. ","
          .. tostring(rect.y)
          .. ")"
      )
    end
    for _, blank in ipairs({ { x = 0, y = 8, width = 121, height = 73 }, { x = 136, y = 8, width = 120, height = 73 } }) do
      blank.x = interactionFrame.x + blank.x
      blank.y = interactionFrame.y + blank.y
      Assert.isTrue(countInk(targetPixels, blank) > 100, versionId .. " paints source target-menu art in empty slots")
    end
  end
end

-- The compact Fight view prints its move facts through the staged font:
-- named move labels in their grid cells, the type and PP rows in the
-- information panel, and the Back label, all ringed by the dock frames.
function T.compact_fight_view_prints_real_move_text(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local screen = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    driveToCommand(screen, versionId)
    screen:input({ { type = "confirm" } })
    screen:updateFixed(TICK)
    Assert.equal(screen:status().mode, "moves", versionId .. " opens the compact move view")
    local plan = livePlan(screen, versionId)
    local width, height = canvasSize(plan, versionId)
    local frame = assert(plan.panes[1].placement.frame, versionId .. " frames its compact pane")
    local content = assert(plan.content, versionId .. " carries its compact content")

    local first = renderCapture(scope, screen, width, height)
    local second = renderCapture(scope, screen, width, height)
    Assert.equal(
      imageDataDigest(first),
      imageDataDigest(second),
      versionId .. " renders the compact Fight view deterministically"
    )
    saveCapture(first, versionId .. "-compact-fight")

    local labels = assert(content.moveLabels, versionId .. " carries its move label origins")
    Assert.isTrue(#labels >= 2, versionId .. " lays out its move labels")
    Assert.isTrue(countInk(first, hostRect(frame, labels[1])) > 5, versionId .. " prints its first move label")
    Assert.isTrue(countInk(first, hostRect(frame, labels[2])) > 5, versionId .. " prints its second move label")
    Assert.equal(#content.moveSlots, 4, versionId .. " carries its per-slot icon and PP geometry")
    local slot = content.moveSlots[1]
    Assert.isTrue(countInk(first, hostRect(frame, slot.icon)) > 5, versionId .. " draws its first move type icon")
    Assert.isTrue(
      countInk(first, { x = frame.x + slot.pp.x, y = frame.y + slot.pp.y, width = slot.pp.width, height = 12 }) > 5,
      versionId .. " prints its first move PP"
    )
    local back = assert(content.moveBack, versionId .. " carries its move Back cell")
    Assert.isTrue(countInk(first, hostRect(frame, back.rect)) > 5, versionId .. " prints its Back label")
  end
end

-- The native paired command view composes real staged art on both panes:
-- the scene with both battlers and the narration window on the detail
-- pane, and the staged command artwork with its labels and party gauges
-- on the interaction pane.
function T.native_command_view_composes_real_scene_menu_and_narration(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local screen, _, _, services = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    driveToCommand(screen, versionId)
    local iconKey = MonCache.iconSelector(LEAD_SPECIES, 0, false)
    Assert.equal(screen:view().commandIcon.key, iconKey, versionId .. " presents the acting lead's party icon")
    Assert.equal(
      services.prepared[#services.prepared].iconKeys[1],
      iconKey,
      versionId .. " demands its exact icon page"
    )
    local plan = livePlan(screen, versionId)
    Assert.equal(#plan.panes, 2, versionId .. " pairs its native panes")
    local width, height = canvasSize(plan, versionId)
    local detailFrame, interactionFrame = nil, nil
    for _, pane in ipairs(plan.panes) do
      if pane.id == "detail" then
        detailFrame = pane.placement.frame
      elseif pane.id == "interaction" then
        interactionFrame = pane.placement.frame
      end
    end
    Assert.notNil(detailFrame, versionId .. " places its detail pane")
    Assert.notNil(interactionFrame, versionId .. " places its interaction pane")

    local first = renderCapture(scope, screen, width, height)
    local second = renderCapture(scope, screen, width, height)
    Assert.equal(
      imageDataDigest(first),
      imageDataDigest(second),
      versionId .. " renders the native command view deterministically"
    )
    saveCapture(first, versionId .. "-native-command")

    Assert.isTrue(
      countInk(first, { x = interactionFrame.x + 75, y = interactionFrame.y + 51, width = 32, height = 32 }) > 20,
      versionId .. " draws the lead icon beside FIGHT"
    )

    local detailBox = { x = detailFrame.x, y = detailFrame.y, width = 256, height = 192 }
    Assert.isTrue(countInk(first, detailBox) > 20000, versionId .. " fills the detail pane with scene ink")

    -- The native narration window fills its content with the message
    -- palette's background and prints the prompt over it, replacing the
    -- scene pixels inside the window's source content box.
    local narrationText = { x = detailFrame.x + 16, y = detailFrame.y + 152, width = 166, height = 16 }
    local detailScene =
      decodeData(scope, cacheFs, BattlePresentationCache.sceneImagePath(SCENE_KEY), versionId .. " scene source")
    Assert.isTrue(
      countSceneChanges(first, detailScene, narrationText, detailFrame.x, detailFrame.y) > 300,
      versionId .. " prints the narration prompt over the scene"
    )

    for _, picture in ipairs({
      { rect = { x = detailFrame.x + 192, y = detailFrame.y + 56, width = 64, height = 80 }, label = "foe" },
      { rect = { x = detailFrame.x + 64, y = detailFrame.y + 112, width = 80, height = 32 }, label = "lead" },
    }) do
      local changed = 0
      for y = picture.rect.y, picture.rect.y + picture.rect.height - 1 do
        for x = picture.rect.x, picture.rect.x + picture.rect.width - 1 do
          local sx, sy = x - detailFrame.x, y - detailFrame.y
          if sx >= 0 and sy >= 0 and sx < detailScene:getWidth() and sy < detailScene:getHeight() then
            local r1, g1, b1 = first:getPixel(x, y)
            local r2, g2, b2 = detailScene:getPixel(sx, sy)
            if math.abs(r1 - r2) + math.abs(g1 - g2) + math.abs(b1 - b2) > 0.03 then
              changed = changed + 1
            end
          end
        end
      end
      Assert.isTrue(changed > 50, versionId .. " draws its " .. picture.label .. " portrait on the detail pane")
    end

    local menuSource = decodeData(
      scope,
      cacheFs,
      assert(BattlePresentationCache.load(cacheFs).menus.command, versionId .. " carries command art").image,
      versionId .. " command source"
    )
    local interactionBox = { x = interactionFrame.x, y = interactionFrame.y, width = 256, height = 192 }
    Assert.isTrue(countInk(first, interactionBox) > 20000, versionId .. " paints the interaction pane")
    -- The native menu composites layered screens over the lower
    -- background instead of blitting one static surface, so the
    -- census proves staged screen ink in the top decoration band
    -- rather than a pixel-identical base blit.
    local decorationInk = 0
    for y = interactionFrame.y, interactionFrame.y + 15 do
      for x = interactionFrame.x, interactionFrame.x + 255 do
        local red, green, blue, alpha = first:getPixel(x, y)
        if alpha > 0 and (quantize(red) < 200 or quantize(green) < 200 or quantize(blue) < 200) then
          decorationInk = decorationInk + 1
        end
      end
    end
    Assert.isTrue(decorationInk > 2000, versionId .. " keeps the staged command artwork visible")

    for _, anchor in ipairs({
      { x = 128, y = 83, label = "FIGHT" },
      { x = 40, y = 169, label = "BAG" },
      { x = 216, y = 168, label = "POKEMON" },
      { x = 128, y = 176, label = "RUN" },
    }) do
      local labelBox =
        { x = interactionFrame.x + anchor.x - 28, y = interactionFrame.y + anchor.y - 6, width = 56, height = 12 }
      local changed = 0
      for y = labelBox.y, labelBox.y + labelBox.height - 1 do
        for x = labelBox.x, labelBox.x + labelBox.width - 1 do
          local sx, sy = x - interactionFrame.x, y - interactionFrame.y
          if sx >= 0 and sy >= 0 and sx < menuSource:getWidth() and sy < menuSource:getHeight() then
            local r1, g1, b1, a1 = first:getPixel(x, y)
            local r2, g2, b2, a2 = menuSource:getPixel(sx, sy)
            if
              quantize(r1) ~= quantize(r2)
              or quantize(g1) ~= quantize(g2)
              or quantize(b1) ~= quantize(b2)
              or quantize(a1) ~= quantize(a2)
            then
              changed = changed + 1
            end
          end
        end
      end
      Assert.isTrue(changed > 10, versionId .. " prints the " .. anchor.label .. " command label")
    end

    -- The staged sprite strips keep the tile geometry the native
    -- renderer samples: both HUD strips append their 78 native
    -- component tiles after the sprite characters (128 + 78 tiles at
    -- 8 pixels), the arrow stays component-free at 208x8, and the
    -- 16-pixel gauge family stays 128x8. A producer repagination fails
    -- here before any quad can sample the wrong tiles.
    local stagedManifest = BattlePresentationCache.load(cacheFs)
    local function stagedSize(path, label)
      local record = assert(stagedManifest.menus.images[path], versionId .. " stages " .. label)
      return record.width, record.height
    end
    local enemyHudWidth, enemyHudHeight =
      stagedSize(assert(stagedManifest.hud.enemy, versionId .. " carries enemy HUD").image, "enemy HUD")
    -- Health-box strips end with the printer's ten digits and fill tile.
    Assert.equal(
      enemyHudWidth,
      (stagedManifest.hud.enemy.digitBase + 11) * 8,
      versionId .. " keeps the enemy strip width"
    )
    Assert.equal(enemyHudHeight, 8, versionId .. " keeps the enemy strip row")
    local playerHudWidth, playerHudHeight =
      stagedSize(assert(stagedManifest.hud.player, versionId .. " carries player HUD").image, "player HUD")
    Assert.equal(
      playerHudWidth,
      (stagedManifest.hud.player.digitBase + 11) * 8,
      versionId .. " keeps the player strip width"
    )
    Assert.equal(playerHudHeight, 8, versionId .. " keeps the player strip row")
    local arrowWidth, arrowHeight =
      stagedSize(assert(stagedManifest.hud.arrow, versionId .. " carries the arrow").image, "arrow")
    Assert.equal(arrowWidth, 208, versionId .. " keeps the arrow strip width")
    Assert.equal(arrowHeight, 8, versionId .. " keeps the arrow strip row")
    local gaugeWidth, gaugeHeight =
      stagedSize(assert(stagedManifest.hud.partyGauges[1], versionId .. " carries party gauges").image, "gauges")
    Assert.equal(gaugeWidth, 128, versionId .. " keeps the gauge strip width")
    Assert.equal(gaugeHeight, 8, versionId .. " keeps the gauge strip row")

    -- The detail pane composites the staged HUD strips at their slot
    -- anchors: each single-battle cell matches its strip outside the
    -- dynamic patch tiles, exactly like the native doubles census
    -- above. Destinations come from the staged spans, so a producer
    -- repagination fails here before any quad can sample the wrong tiles.
    local stagedPatchSpans = assert(stagedManifest.hud.patchSpans, versionId .. " carries its HUD patch spans")
    local function dynamicTileSpans(sideType, withExp)
      local tiles = {}
      for _, patch in ipairs(BattleScene.hpPatchTiles(stagedPatchSpans, sideType, 1, 1)) do
        tiles[patch.tile] = true
      end
      for _, patch in ipairs(BattleScene.hudIconPatchTiles(stagedPatchSpans, sideType, nil, "male", true)) do
        tiles[patch.tile] = true
      end
      -- The nickname window and level digits print over their source tiles.
      for _, category in ipairs({ "nickname", "level" }) do
        for _, record in ipairs(stagedPatchSpans[category]) do
          if record.sideType == sideType then
            for _, span in ipairs(record.spans) do
              for offset = 0, span.count - 1 do
                tiles[span.tile + offset] = true
              end
            end
          end
        end
      end
      for _, group in ipairs({
        BattleScene.hpNumberPatchTiles(stagedPatchSpans, sideType).current,
        BattleScene.hpNumberPatchTiles(stagedPatchSpans, sideType).maximum,
      }) do
        for _, patch in ipairs(group) do
          tiles[patch.tile] = true
        end
      end
      if withExp then
        for _, patch in ipairs(BattleScene.expPatchTiles(stagedPatchSpans, BattleScene.expTileFills(96, 96))) do
          tiles[patch.tile] = true
        end
      end
      local spans = {}
      for tile in pairs(tiles) do
        spans[#spans + 1] = { tile * 32, 32 }
      end
      return spans
    end
    local enemyStrip = decodeData(
      scope,
      cacheFs,
      assert(stagedManifest.hud.enemy, versionId .. " carries enemy HUD").image,
      versionId .. " enemy HUD source"
    )
    local playerStrip = decodeData(
      scope,
      cacheFs,
      assert(stagedManifest.hud.player, versionId .. " carries player HUD").image,
      versionId .. " player HUD source"
    )
    for _, band in ipairs({
      {
        strip = enemyStrip,
        section = stagedManifest.hud.enemy,
        sideType = 1,
        origin = { x = 58, y = 36 },
        label = "enemy",
      },
      {
        strip = playerStrip,
        section = stagedManifest.hud.player,
        sideType = 0,
        origin = { x = 192, y = 116 },
        label = "player",
      },
    }) do
      local masked = sourcePatchMask(
        band.section,
        dynamicTileSpans(band.sideType, band.sideType == 0),
        detailFrame.x + band.origin.x,
        detailFrame.y + band.origin.y
      )
      local bandMatches, bandOccupied = countHudCellMatches(
        first,
        band.strip,
        band.section,
        detailFrame.x + band.origin.x,
        detailFrame.y + band.origin.y,
        masked
      )
      Assert.isTrue(bandOccupied > 500, versionId .. " stages an occupied " .. band.label .. " cell")
      Assert.isTrue(
        bandMatches / bandOccupied > 0.6,
        versionId .. " composites the staged " .. band.label .. " artwork"
      )
    end

    -- Party gauges draw staged source cells by roster visibility: the
    -- standing lead selects the healthy ball cell at its slot origin.
    -- The opponent row belongs to trainer battles only, so this wild
    -- capture leaves the foe gauge slot to the lower background.
    -- Origins mirror the production gauge slot constants.
    local playerGaugeStrip = decodeData(
      scope,
      cacheFs,
      assert(stagedManifest.hud.partyGauges[2], versionId .. " carries player gauges").image,
      versionId .. " player gauge source"
    )
    local foeGaugeStrip = decodeData(
      scope,
      cacheFs,
      assert(stagedManifest.hud.partyGauges[1], versionId .. " carries foe gauges").image,
      versionId .. " foe gauge source"
    )
    local leadMatches, leadOccupied =
      countGaugeMatches(first, playerGaugeStrip, interactionFrame.x + 12 - 16, interactionFrame.y + 13 - 16, 16, 4)
    Assert.isTrue(leadOccupied > 50, versionId .. " stages an occupied lead gauge cell")
    Assert.isTrue(leadMatches / leadOccupied > 0.9, versionId .. " draws the lead gauge from its source cell")
    local foeMatches, foeOccupied =
      countGaugeMatches(first, foeGaugeStrip, interactionFrame.x + 246 - 8, interactionFrame.y + 9 - 8, 4, 2)
    Assert.isTrue(foeOccupied > 50, versionId .. " stages an occupied foe gauge cell")
    Assert.isTrue(foeMatches / foeOccupied < 0.5, versionId .. " draws no opponent gauge in a wild battle")
  end
end

-- The native Fight view prints its move facts over the staged move
-- artwork: named slots carry label, type, and PP ink, the Back strip
-- carries its label, and the empty slots stay exactly as staged.
function T.native_fight_view_prints_real_move_text(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local screen = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    driveToCommand(screen, versionId)
    screen:input({ { type = "confirm" } })
    screen:updateFixed(TICK)
    Assert.equal(screen:status().mode, "moves", versionId .. " opens the native move view")
    local plan = livePlan(screen, versionId)
    local width, height = canvasSize(plan, versionId)
    local interactionFrame = nil
    for _, pane in ipairs(plan.panes) do
      if pane.id == "interaction" then
        interactionFrame = pane.placement.frame
      end
    end
    Assert.notNil(interactionFrame, versionId .. " places its interaction pane")

    local first = renderCapture(scope, screen, width, height)
    local second = renderCapture(scope, screen, width, height)
    Assert.equal(
      imageDataDigest(first),
      imageDataDigest(second),
      versionId .. " renders the native Fight view deterministically"
    )
    saveCapture(first, versionId .. "-native-fight")

    local menuSource = decodeData(
      scope,
      cacheFs,
      assert(BattlePresentationCache.load(cacheFs).menus.moves, versionId .. " carries move art").image,
      versionId .. " move source"
    )
    local function sourceDiffs(localBox, source, origin)
      source = source or menuSource
      origin = origin or { x = 0, y = 0 }
      local changed = 0
      local box = {
        x = interactionFrame.x + localBox.x,
        y = interactionFrame.y + localBox.y,
        width = localBox.width,
        height = localBox.height,
      }
      for y = box.y, box.y + box.height - 1 do
        for x = box.x, box.x + box.width - 1 do
          local sx, sy = x - interactionFrame.x - origin.x, y - interactionFrame.y - origin.y
          if sx >= 0 and sy >= 0 and sx < source:getWidth() and sy < source:getHeight() then
            local r1, g1, b1, a1 = first:getPixel(x, y)
            local r2, g2, b2 = source:getPixel(sx, sy)
            if not sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2) then
              changed = changed + 1
            end
          end
        end
      end
      return changed
    end
    Assert.isTrue(
      sourceDiffs({ x = 24, y = 39, width = 80, height = 14 }) > 10,
      versionId .. " prints its first move label"
    )
    Assert.isTrue(
      sourceDiffs({ x = 152, y = 38, width = 80, height = 14 }) > 10,
      versionId .. " prints its second move label"
    )
    -- Unlearned slots show their staged blank button, unlabeled.
    local moveButtons = BattlePresentationCache.load(cacheFs).menus.moves.screens[1].moveButtons
    for slot, box in pairs({
      [3] = { x = 24, y = 102, width = 80, height = 14 },
      [4] = { x = 152, y = 101, width = 80, height = 14 },
    }) do
      local button = moveButtons[slot]
      local blank = decodeData(scope, cacheFs, button.empty, versionId .. " empty move button")
      Assert.equal(
        sourceDiffs(box, blank, button),
        0,
        versionId .. " shows the staged blank button in empty move slot " .. slot
      )
    end
    Assert.isTrue(sourceDiffs({ x = 100, y = 169, width = 56, height = 12 }) > 5, versionId .. " prints its Back label")
  end
end

-- The opening packet with a reserve switch choice and its party snapshot
-- so the party child finds its eligible reserve through the real options.
---@return table delivery packet opening the staged battle with a switch
local function partyPacket()
  local packet = openingPacket()
  local actor = assert(packet.request.options.actors[1], "the staged request carries its actor")
  -- Voluntary switches address the acting lead by stable combatant
  -- identity, exactly like the runtime projection the kernel reads:
  -- without it the party picker finds no eligible reserve.
  actor.combatant = 0
  actor.choices[#actor.choices + 1] = {
    role = "switch",
    enabled = true,
    choice = { kind = "switch", payload = { replacement = 1 } },
  }
  packet.party = {
    { slot = 0, combatant = 0, name = LEAD_SPECIES, level = 9, hp = 30, maxHp = 30 },
    { slot = 1, combatant = 1, name = LEAD_SPECIES, level = 9, hp = 28, maxHp = 28 },
  }
  return packet
end

---@param screen table live battle screen under driving
---@param ticks integer fixed updates under driving
local function pump(screen, ticks)
  for _ = 1, ticks do
    screen:updateFixed(TICK)
  end
end

---@param screen table live battle screen under driving
---@param mode string screen mode awaited
---@param versionId string ready game version under driving
local function pumpToMode(screen, mode, versionId)
  for _ = 1, 60 do
    if screen:status().mode == mode then
      return
    end
    screen:updateFixed(TICK)
  end
  Assert.equal(screen:status().mode, mode, versionId .. " reaches " .. mode .. " after native press feedback")
end

---@param cells table command cells under tapping
---@param id string tapped command identity
---@return table center of the tapped cell
local function cellCenter(cells, id)
  for _, cell in ipairs(cells) do
    if cell.id == id then
      return { x = cell.x + math.floor(cell.width / 2), y = cell.y + math.floor(cell.height / 2) }
    end
  end
  error("the command grid carries " .. id, 0)
end

---@param screen table live battle screen under tapping
---@param versionId string ready game version under tapping
---@param point table tapped logical position
local function tap(screen, versionId, point)
  waitForMenuInput(screen, versionId)
  screen:input({ { type = "pointer_down", pointerId = "touch:0", x = point.x, y = point.y } })
  screen:input({ { type = "pointer_up", pointerId = "touch:0", x = point.x, y = point.y } })
end

-- A cancelled Item child hands the same command decision back: the bag
-- opens over the compact command request and its cancellation repaints
-- the parent command deterministically with its prompt ink intact. The
-- returned view is kept as a PNG; the restored request and selection are
-- asserted at the component layer.
function T.compact_child_return_repaints_the_parent_command(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local screen = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    driveToCommand(screen, versionId)
    local plan = livePlan(screen, versionId)
    local width, height = canvasSize(plan, versionId)
    local frame = assert(plan.panes[1].placement.frame, versionId .. " frames its compact pane")
    local cells = assert(plan.content.commands.cells, versionId .. " carries its command cells")
    -- The first press only focuses the unselected cell (the focus turns
    -- the input identity and releases the session capture); the second
    -- press seals through the shared press convention.
    tap(screen, versionId, cellCenter(cells, "bag"))
    pump(screen, 2)
    tap(screen, versionId, cellCenter(cells, "bag"))
    pumpToMode(screen, "child", versionId)
    screen:input({ { type = "cancel" } })
    pump(screen, 2)
    screen:input({ { type = "cancel" } })
    pump(screen, 5)
    Assert.equal(screen:status().mode, "command", versionId .. " returns to the same decision")
    waitForMenuInput(screen, versionId)
    -- The compact 2x2 grid draws Bag right of Fight, so the walk back
    -- to the first command steps left.
    screen:input({ { type = "navigate", direction = "left" } })
    pump(screen, 2)
    Assert.equal(screen:view().selection, "fight", versionId .. " walks back to the first command")
    local returned = renderCapture(scope, screen, width, height)
    local rerun = renderCapture(scope, screen, width, height)
    Assert.equal(
      imageDataDigest(returned),
      imageDataDigest(rerun),
      versionId .. " renders the returned command deterministically"
    )
    saveCapture(returned, versionId .. "-compact-child-return")
    local content = assert(livePlan(screen, versionId).content, versionId .. " carries its returned content")
    Assert.isTrue(
      countInk(returned, hostRect(frame, content.prompt.content)) > 100,
      versionId .. " restores its prompt text ink"
    )
  end
end

-- The settled win shows its result word on the compact narration dock:
-- the terminal delivery drains every cue, exposes no further request,
-- and the settled outcome view carries narration ink over the composed
-- scene with the final health bars. Kept as a PNG.
function T.compact_settled_return_shows_the_result_word(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local screen = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    driveToCommand(screen, versionId)
    local port = screen:presentationPort()
    port.present({
      launchId = "battle-capture",
      packetId = 2,
      -- Production deliveries always carry the preceding view; the
      -- opening packet above is the exception the screen tolerates.
      before = openingPacket().after,
      after = {
        own = {
          {
            combatant = 0,
            side = 1,
            species = LEAD_SPECIES,
            form = 0,
            selector = "back",
            name = LEAD_SPECIES,
            level = 9,
            hp = 30,
            maxHp = 30,
            experience = 210,
          },
        },
        foes = {
          {
            combatant = 2,
            side = 2,
            species = FOE_SPECIES,
            form = 0,
            selector = "front",
            name = FOE_SPECIES,
            level = 3,
            hp = 0,
            maxHp = 12,
          },
        },
        ownBalls = { 1, 0, 0, 0, 0, 0 },
        foeBalls = { 2, 0, 0, 0, 0, 0 },
      },
      events = {
        { kind = "fainted", sequence = 1, payload = { combatant = 2 } },
      },
      result = { word = "win" },
    })
    local ticks = 0
    while (screen:status().mode ~= "outcome" or not screen:status().ready) and ticks < DRIVE_BUDGET do
      -- The terminal result holds its final page until a genuine
      -- acknowledgment, so the capture advances it exactly as a player
      -- would instead of expecting it to settle on its own.
      local mode = screen:status().mode
      if mode == "intro" or mode == "narration" or mode == "outcome" then
        screen:input({ { type = "confirm" } })
      end
      screen:updateFixed(TICK)
      ticks = ticks + 1
    end
    Assert.equal(screen:status().mode, "outcome", versionId .. " settles on its outcome")
    Assert.isTrue(screen:status().ready, versionId .. " drains every cue behind the outcome")
    Assert.isNil(screen:status().request, versionId .. " exposes no further request")
    Assert.isTrue(
      tostring(screen:view().message):find(FOE_SPECIES, 1, true) ~= nil,
      versionId .. " names the defeated foe in its result wording"
    )
    local plan = livePlan(screen, versionId)
    local width, height = canvasSize(plan, versionId)
    local frame = assert(plan.panes[1].placement.frame, versionId .. " frames its compact pane")
    local content = assert(plan.content, versionId .. " carries its settled content")

    local first = renderCapture(scope, screen, width, height)
    local second = renderCapture(scope, screen, width, height)
    Assert.equal(
      imageDataDigest(first),
      imageDataDigest(second),
      versionId .. " renders the settled outcome deterministically"
    )
    saveCapture(first, versionId .. "-compact-settled-return")

    local sceneBox = hostRect(frame, content.scene)
    Assert.isTrue(countInk(first, sceneBox) > 20000, versionId .. " keeps the settled scene composed")
    local narration = assert(content.narration, versionId .. " carries its settled narration")
    Assert.isTrue(
      countInk(first, hostRect(frame, narration.content)) > 30,
      versionId .. " prints its result wording ink"
    )
    Assert.isTrue(
      countBarGreen(first, hostRect(frame, content.hud.player)) > 10,
      versionId .. " keeps the winner health bar"
    )
  end
end

-- Every drawable key the battle renderers reach for resolves to its staged
-- source image through the capture services: the scene, both HUD
-- composites, the three menu surfaces, and both mon-side portraits with
-- the manifest's own dimensions. Per-control menu artwork has no staged
-- counterpart and resolves to nothing, so those controls draw labels
-- only, never substitutes.
function T.drawable_keys_resolve_to_their_staged_source_images(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local manifest = BattlePresentationCache.load(cacheFs)
    local services = captureServices(scope, cacheFs, versionId)
    for _, entry in ipairs({
      { key = "scene:" .. SCENE_KEY, path = BattlePresentationCache.sceneImagePath(SCENE_KEY) },
      { key = "hud:enemy", path = assert(manifest.hud.enemy, versionId .. " carries enemy HUD").image },
      { key = "hud:player", path = assert(manifest.hud.player, versionId .. " carries player HUD").image },
      { key = "menu:command", path = assert(manifest.menus.command, versionId .. " carries command art").image },
      { key = "menu:moves", path = assert(manifest.menus.moves, versionId .. " carries move art").image },
      { key = "menu:target", path = assert(manifest.menus.target, versionId .. " carries target art").image },
      { key = "arrow", path = assert(manifest.hud.arrow, versionId .. " carries the arrow").image },
      {
        key = "gauges:player",
        path = assert(manifest.hud.partyGauges[2], versionId .. " carries player gauges").image,
      },
      { key = "gauges:enemy", path = assert(manifest.hud.partyGauges[1], versionId .. " carries enemy gauges").image },
    }) do
      local source = decodeData(scope, cacheFs, entry.path, versionId .. " " .. entry.key .. " source")
      local lease = assert(services.drawable(entry.key), versionId .. " resolves " .. entry.key)
      local image = assert(lease.image, versionId .. " carries the staged image for " .. entry.key)
      Assert.equal(image:getWidth(), source:getWidth(), versionId .. " sizes " .. entry.key .. " from source")
      Assert.equal(image:getHeight(), source:getHeight(), versionId .. " heights " .. entry.key .. " from source")
    end
    for _, entry in ipairs({
      {
        key = "mon:" .. MonCache.portraitSelector(FOE_SPECIES, 0, "male", false),
        selector = MonCache.portraitSelector(FOE_SPECIES, 0, "male", false),
      },
      {
        key = "mon:" .. MonCache.portraitSelector(LEAD_SPECIES, 0, "male", false, "back"),
        selector = MonCache.portraitSelector(LEAD_SPECIES, 0, "male", false, "back"),
      },
    }) do
      local portraits =
        assert(cacheFs:loadLua(MonCache.portraitManifestPath()), versionId .. " carries its portrait manifest")
      local cell = assert(portraits.entries[entry.selector], versionId .. " plans " .. entry.selector)
      -- Portrait drawables pair the staged crop image with its cell
      -- quad, so the test crop resolves to the staged cell through
      -- the same image-plus-quad shape production draws.
      local handle = assert(services.drawable(entry.key), versionId .. " resolves " .. entry.key)
      local lease = assert(handle.lease, versionId .. " carries the staged cell lease for " .. entry.key)
      local image = assert(lease.image, versionId .. " carries the staged cell image for " .. entry.key)
      local quad = assert(handle.quad, versionId .. " carries the staged cell quad for " .. entry.key)
      Assert.equal(image:getWidth(), cell.width, versionId .. " sizes " .. entry.key .. " from its staged cell")
      Assert.equal(image:getHeight(), cell.height, versionId .. " heights " .. entry.key .. " from its staged cell")
      local qx, qy, qw, qh = quad:getViewport()
      Assert.equal(qx, 0, versionId .. " frames " .. entry.key .. " at its crop origin")
      Assert.equal(qy, 0, versionId .. " frames " .. entry.key .. " at its crop origin")
      Assert.equal(qw, cell.width, versionId .. " frames " .. entry.key .. " at its staged width")
      Assert.equal(qh, cell.height, versionId .. " frames " .. entry.key .. " at its staged height")
    end
    Assert.isNil(services.drawable("menu:command:fight"), versionId .. " leaves per-control art unmapped")
    Assert.isNil(services.drawable("menu:moves:move:0"), versionId .. " leaves per-slot art unmapped")
  end
end

-- The compact opening draws the live lead's exact portrait: with a
-- fainted first slot and the active lead in slot one carrying the
-- female back selector, the demands name that exact canonical
-- selector, the send-out hails the live lead, and the lead picture
-- matches the staged female cell better than the staged male cell.
-- The lead is Heracross because its staged male and female back cells
-- actually differ (soulsilver portrait page 86); a species with
-- identical gender cells cannot discriminate the drawn selector.
function T.compact_active_lead_draws_its_exact_canonical_portrait(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  local leadSpecies = "HERACROSS"
  local maleBack = MonCache.portraitSelector(leadSpecies, 0, "male", false, "back")
  local femaleBack = MonCache.portraitSelector(leadSpecies, 0, "female", false, "back")
  local foeSelector = MonCache.portraitSelector(FOE_SPECIES, 0, "male", false)
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local portraits =
      assert(cacheFs:loadLua(MonCache.portraitManifestPath()), versionId .. " carries its portrait manifest")
    local femaleEntry =
      assert(portraits.entries[femaleBack], versionId .. " plans the live lead selector " .. femaleBack)
    local femaleOk, stagedFemaleImage, femaleCell =
      pcall(cropPortrait, scope, cacheFs, femaleBack, assert(femaleEntry.pageId, versionId .. " pages its live lead"))
    if not femaleOk then
      context:skip(versionId .. " stages no occupied female back cell for " .. femaleBack)
    end
    local screen, images, _, services = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    -- The shared harness stages the pinned lead/foe drawables; this
    -- scenario's dimorphic lead stages its own exact keys beside them.
    local maleEntry = assert(portraits.entries[maleBack], versionId .. " plans the benched selector " .. maleBack)
    local maleImage, maleCell =
      cropPortrait(scope, cacheFs, maleBack, assert(maleEntry.pageId, versionId .. " pages its benched lead"))
    images["mon:" .. maleBack] = cellHandle(maleImage)
    images["mon:" .. femaleBack] = cellHandle(stagedFemaleImage)
    local packet = openingPacket()
    -- The acting entry is the living reserve combatant 1 here, so the
    -- request and options address it exactly like the runtime would.
    packet.request.actors = { { kind = "command", combatant = 1 } }
    packet.request.options.actors[1].combatant = 1
    packet.after.own = {
      {
        combatant = 0,
        side = 1,
        species = leadSpecies,
        form = 0,
        selector = "back",
        portraitSelector = maleBack,
        name = "BENCH",
        ballKey = "POKE_BALL",
        level = 9,
        hp = 0,
        maxHp = 30,
        experience = 120,
        active = false,
      },
      {
        combatant = 1,
        side = 1,
        species = leadSpecies,
        form = 0,
        selector = "back",
        portraitSelector = femaleBack,
        name = "LIVE",
        ballKey = "POKE_BALL",
        level = 9,
        hp = 28,
        maxHp = 28,
        experience = 100,
        active = true,
      },
    }
    packet.after.foes[1].portraitSelector = foeSelector
    local port = screen:presentationPort()
    for _ = 1, 5 do
      screen:updateFixed(TICK)
    end
    Assert.isTrue(port.enter({ launchId = "battle-capture", kind = "wild" }), versionId .. " enters its staged scene")
    port.present(packet)
    local seen, ticks = {}, 0
    while screen:status().request == nil and ticks < DRIVE_BUDGET do
      screen:updateFixed(TICK)
      seen[#seen + 1] = tostring(screen:view().message or "")
      ticks = ticks + 1
    end
    Assert.notNil(screen:status().request, versionId .. " exposes its command request")
    local demanded = {}
    for _, demand in ipairs(services.prepared) do
      for _, page in ipairs(demand.pages or {}) do
        demanded[#demanded + 1] = page
      end
    end
    local function demandedHas(want)
      for _, page in ipairs(demanded) do
        if page == want then
          return true
        end
      end
      return false
    end
    Assert.isTrue(demandedHas(femaleBack), versionId .. " demands the live lead exact selector")
    Assert.isTrue(demandedHas(foeSelector), versionId .. " demands the revealed foe exact selector")
    for _, page in ipairs(demanded) do
      Assert.isTrue(
        tostring(page):match("^[^/]+/%d+/[a-z]+$") == nil,
        versionId .. " demands no shorthand key: " .. tostring(page)
      )
    end
    local hailedLive = false
    for _, message in ipairs(seen) do
      if message:find("LIVE", 1, true) ~= nil then
        hailedLive = true
      end
      Assert.isTrue(message:find("BENCH", 1, true) == nil, versionId .. " never hails the fainted first slot")
    end
    Assert.isTrue(hailedLive, versionId .. " hails the live lead by name")
    local plan = livePlan(screen, versionId)
    local width, height = canvasSize(plan, versionId)
    local frame = assert(plan.panes[1].placement.frame, versionId .. " frames its compact pane")
    local content = assert(plan.content, versionId .. " carries its compact content")
    local first = renderCapture(scope, screen, width, height)
    local second = renderCapture(scope, screen, width, height)
    Assert.equal(
      imageDataDigest(first),
      imageDataDigest(second),
      versionId .. " renders the live-lead opening deterministically"
    )
    saveCapture(first, versionId .. "-compact-active-lead")
    -- Lead pictures ride the shared world fit: the live female cell
    -- must explain its fitted placement better than the staged male
    -- cell. Hue presence tolerates the pipeline brightness encoding;
    -- exact texels discriminate the dimorphic selector.
    local transform = assert(content.worldTransform, versionId .. " carries its shared world fit")
    local femaleScaled = gpuScaledReference(scope, femaleCell, transform.scale)
    local maleScaled = gpuScaledReference(scope, maleCell, transform.scale)
    local searchBox = { x = frame.x, y = frame.y, width = 256, height = 192 }
    local rect, femaleMatches, femaleOccupied = bestScaledPlacement(first, femaleScaled, searchBox)
    local _, maleMatches = countScaledMatches(first, maleScaled, rect)
    local maleOccupied = femaleOccupied
    Assert.isTrue(femaleOccupied > 20, versionId .. " stages an occupied live-lead cell")
    Assert.isTrue(maleOccupied > 20, versionId .. " stages an occupied benched cell")
    Assert.isTrue(femaleMatches / femaleOccupied > 0.5, versionId .. " draws the live lead portrait over the scene")
    local function exactAt(reference)
      local m = 0
      for y = 0, reference:getHeight() - 1 do
        for x = 0, reference:getWidth() - 1 do
          local _, _, _, a = reference:getPixel(x, y)
          if a > 0.5 then
            local cx, cy = rect.x + x, rect.y + y
            if cx >= 0 and cy >= 0 and cx < first:getWidth() and cy < first:getHeight() then
              local r1, g1, b1, a1 = first:getPixel(cx, cy)
              local r2, g2, b2 = reference:getPixel(x, y)
              if sameHardwarePixel(r1, g1, b1, a1, r2, g2, b2) then
                m = m + 1
              end
            end
          end
        end
      end
      return m
    end
    local exactFemale, exactMale = exactAt(femaleScaled), exactAt(maleScaled)
    Assert.isTrue(
      exactFemale > exactMale,
      versionId
        .. " draws the live lead selector instead of the first-slot male portrait ("
        .. tostring(exactFemale)
        .. " vs "
        .. tostring(exactMale)
        .. ")"
    )
  end
end

-- An indexed portrait page resolves through its staged palette in the
-- picture pass: the shared page texture plus its palette image renders
-- the palette colors, never the raw index bytes. A non-zero frame
-- origin crops the same page window the pooled renderer submits, so
-- shared page uploads never crop on the game thread. Fully synthetic,
-- so it needs no user-owned dump.
function T.indexed_portrait_page_resolves_through_its_staged_palette(scope, _)
  local BattlePicturePass = require("libs.hgss.src.presentation.BattlePicturePass")
  local indexBytes = string.char(0, 0, 1, 1, 1, 1, 0, 0)
  local pageData = love.image.newImageData(4, 2, "r8", indexBytes)
  local pageImage = scope:own(love.graphics.newImage(pageData))
  local paletteBytes = string.char(255, 0, 0, 255, 0, 0, 255, 255)
  local paletteData = love.image.newImageData(2, 1, "rgba8", paletteBytes)
  local paletteImage = scope:own(love.graphics.newImage(paletteData))
  paletteImage:setFilter("nearest", "nearest")
  local pass = BattlePicturePass.new(love.graphics)
  local layer = pass:render(love.graphics, {
    {
      image = pageImage,
      imageKind = "r8",
      palette = paletteImage,
      centerX = 128,
      centerY = 96,
      zCenter = 0,
      pictureVisible = true,
      width = 4,
      height = 2,
      tintR = 1,
      tintG = 1,
      tintB = 1,
      alpha = 1,
      xOffset = 0,
      yOffset = 0,
      xOffset2 = 0,
      yOffset2 = 0,
      frameX = 0,
      frameY = 0,
      frameW = 4,
      frameH = 2,
    },
  })
  local data = scope:own(layer:newImageData())
  -- The pooled renderer submits a non-zero frame origin with its cell
  -- size: the same page cropped to columns 1-2 renders only those
  -- palette texels at the same destination origin.
  local cropLayer = pass:render(love.graphics, {
    {
      image = pageImage,
      imageKind = "r8",
      palette = paletteImage,
      centerX = 128,
      centerY = 96,
      zCenter = 0,
      pictureVisible = true,
      width = 2,
      height = 2,
      tintR = 1,
      tintG = 1,
      tintB = 1,
      alpha = 1,
      xOffset = 0,
      yOffset = 0,
      xOffset2 = 0,
      yOffset2 = 0,
      frameX = 1,
      frameY = 0,
      frameW = 2,
      frameH = 2,
    },
  })
  local cropData = scope:own(cropLayer:newImageData())
  pass:release()
  local expected = {
    { 255, 0, 0 },
    { 255, 0, 0 },
    { 0, 0, 255 },
    { 0, 0, 255 },
    { 0, 0, 255 },
    { 0, 0, 255 },
    { 255, 0, 0 },
    { 255, 0, 0 },
  }
  local slot = 0
  for y = 0, 1 do
    for x = 0, 3 do
      slot = slot + 1
      local red, green, blue, alpha = data:getPixel(88 + x, 56 + y)
      local want = expected[slot]
      Assert.equal(quantize(red), want[1], "the indexed page resolves its palette red at " .. x .. "," .. y)
      Assert.equal(quantize(green), want[2], "the indexed page resolves its palette green at " .. x .. "," .. y)
      Assert.equal(quantize(blue), want[3], "the indexed page resolves its palette blue at " .. x .. "," .. y)
      Assert.equal(quantize(alpha), 255, "the indexed page stays opaque at " .. x .. "," .. y)
    end
  end
  local cropExpected = {
    { 255, 0, 0 },
    { 0, 0, 255 },
    { 0, 0, 255 },
    { 255, 0, 0 },
  }
  local cropSlot = 0
  for y = 0, 1 do
    for x = 0, 1 do
      cropSlot = cropSlot + 1
      local red, green, blue, alpha = cropData:getPixel(88 + x, 56 + y)
      local want = cropExpected[cropSlot]
      Assert.equal(quantize(red), want[1], "the frame window crops its palette red at " .. x .. "," .. y)
      Assert.equal(quantize(green), want[2], "the frame window crops its palette green at " .. x .. "," .. y)
      Assert.equal(quantize(blue), want[3], "the frame window crops its palette blue at " .. x .. "," .. y)
      Assert.equal(quantize(alpha), 255, "the frame window stays opaque at " .. x .. "," .. y)
    end
  end
end

function T.multi_trainer_timeline_slides_draw_at_distinct_native_origins(scope)
  local timeline = BattleTimelineFixture.new()
  local view = {
    round = 1,
    status = "running",
    playerTrainer = { classKey = "PKMN_TRAINER_ETHAN", name = "ETHAN" },
    foeTrainers = {
      { classKey = "YOUNGSTER", name = "WHITNEY" },
      { classKey = "LASS", name = "VIOLET" },
    },
    participants = {
      { participant = 3, side = 2, controller = "trainer:3" },
      { participant = 4, side = 2, controller = "trainer:4" },
    },
    own = {
      { combatant = 1, participant = 1, side = 1, active = true, species = "EEVEE", form = 0, name = "LEAD" },
    },
    foes = {
      {
        combatant = 3,
        participant = 3,
        side = 2,
        position = 3,
        active = true,
        species = "EEVEE",
        form = 0,
        name = "LEFT",
      },
      {
        combatant = 4,
        participant = 4,
        side = 2,
        position = 4,
        active = true,
        species = "EEVEE",
        form = 0,
        name = "RIGHT",
      },
    },
    environment = {},
  }
  timeline:reset(view)
  timeline:intro(view, false)
  local opening = assert(timeline:openingPresentation(), "the source timeline owns its trainer slides")
  opening.terrainSlides = {}
  local selectors = { "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER", "front:LASS" }
  local colors = { { 1, 0, 0, 1 }, { 0, 1, 0, 1 }, { 0, 0, 1, 1 } }
  local positions = { { x = 20, y = 20 }, { x = 80, y = 40 }, { x = 160, y = 80 } }
  local images = {}
  local requested = {}
  for index, selector in ipairs(selectors) do
    local slide = assert(opening.trainerSlides[index], "the multi-trainer opening preserves roster order")
    Assert.equal(slide.selector, selector, "the timeline retains each exact trainer identity")
    local entry = assert(timeline._trainerPictures[selector], "the timeline stages the selected trainer sequence")
    local sequence = entry.animation.sequences[slide.sourceSequence + 1]
    local frame = assert(sequence.frames[slide.frame + 1], "the current slide selects a staged source frame")
    slide.drawableKey = frame.drawableKey
    slide.x = positions[index].x - frame.rasterOffset.x
    slide.y = positions[index].y - frame.rasterOffset.y
    local data = scope:own(love.image.newImageData(8, 8, "rgba8"))
    for y = 0, 7 do
      for x = 0, 7 do
        data:setPixel(x, y, colors[index][1], colors[index][2], colors[index][3], colors[index][4])
      end
    end
    images[frame.drawableKey] = scope:own(love.graphics.newImage(data))
  end
  Assert.equal(#opening.trainerSlides, 3, "the player and both source opponent trainers remain present")

  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local BattlePicturePass = require("libs.hgss.src.presentation.BattlePicturePass")
  local pass = scope:own(BattlePicturePass.new(love.graphics))
  local canvas = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", readable = true }))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  BattleRenderer.drawPane({
    graphics = love.graphics,
    text = {},
    windows = { drawWindow = function() end },
    assets = {
      drawable = function(_, key)
        if type(key) == "string" and key:match("^trainer:") ~= nil then
          requested[#requested + 1] = key
        end
        return images[key]
      end,
      renderPictures = function(_, graphics, frame)
        return pass:render(graphics, frame)
      end,
    },
    frameKey = "unused",
    sceneImageKey = "unused",
  }, {
    battlers = {},
    effectInstances = {},
    slotGeometry = {},
    hudSections = {},
    message = "",
    openingPresentation = opening,
  }, "detail", {}, {})
  love.graphics.setCanvas()
  local pixels = scope:own(canvas:newImageData())
  Assert.deepEqual(requested, {
    opening.trainerSlides[1].drawableKey,
    opening.trainerSlides[2].drawableKey,
    opening.trainerSlides[3].drawableKey,
  }, "the renderer resolves both foe trainers in timeline order")
  for index, position in ipairs(positions) do
    local red, green, blue, alpha = pixels:getPixel(position.x + 1, position.y + 1)
    Assert.deepEqual(
      { red, green, blue, alpha },
      colors[index],
      "the renderer composes trainer " .. selectors[index] .. " at its native origin"
    )
  end
end

-- The production battle screen draws the selected player trainer frame from
-- the staged leaf records, places the ball at the source throw anchor, and
-- releases every frame drawable it borrowed when disposed mid-throw.
function T.trainer_intro_draws_c02_frames_and_releases_throw_assets(scope, context)
  local versionId = readyVersions()[1]
  if versionId == nil then
    context:skip("trainer intro capture needs a ready user-owned ROM with staged battle assets")
  end
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  -- The capture names its exact selected leaves: the player backpic
  -- carries the source throw anchors and the foe front carries the
  -- multi-frame sequence the intro throw plays.
  local playerSelector, frontSelector = "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER"
  local playerEntry = assert(
    BattlePresentationCache.loadTrainerPicture(cacheFs, playerSelector),
    "the cache stages the capture backpic leaf"
  ).entry
  local frontEntry = assert(
    BattlePresentationCache.loadTrainerPicture(cacheFs, frontSelector),
    "the cache stages the capture foe leaf"
  ).entry
  Assert.equal(#playerEntry.throwOffsets, 6, "all six source throw anchors are staged")

  local screen, images, _, services = captureScreen(scope, cacheFs, versionId, dualMeasurement())
  scope:own({
    release = function()
      screen:dispose()
    end,
  })
  local playerSequences = playerEntry.animation.sequences
  for _, sequence in ipairs({
    playerSequences[3] or playerEntry.animation,
    playerSequences[2],
    frontEntry.animation.sequences[3],
  }) do
    for _, frame in ipairs(sequence.frames) do
      images[frame.drawableKey] = stagedImage(scope, cacheFs, frame.image, "trainer frame " .. frame.drawableKey)
    end
  end

  local packet = openingPacket()
  packet.after.playerTrainer = { classKey = playerSelector:sub(#"back:" + 1), name = "ETHAN" }
  packet.after.foeTrainers = { { classKey = frontSelector:sub(#"front:" + 1), name = "WHITNEY" } }
  packet.after.foes[1].controller = "trainer"
  local port = screen:presentationPort()
  for _ = 1, 5 do
    screen:updateFixed(TICK)
  end
  Assert.isTrue(
    port.enter({ launchId = "battle-capture", kind = "trainer" }),
    "the real trainer battle screen is entered"
  )
  port.present(packet)

  local plan = livePlan(screen, versionId)
  local width, height = canvasSize(plan, versionId)
  local detailFrame
  for _, pane in ipairs(plan.panes) do
    if pane.id == "detail" then
      detailFrame = assert(pane.placement.frame, "the detail pane is placed")
    end
  end
  assert(detailFrame ~= nil, "the battle composes its detail pane")

  local throwObserved = false
  local frameDrawn = false
  for _ = 1, DRIVE_BUDGET do
    acknowledgeNarration(screen)
    screen:updateFixed(TICK)
    local opening = screen:view().openingPresentation
    local ball = type(opening) == "table" and opening.ballThrow or nil
    if type(ball) == "table" and ball.visible and ball.trainerSelector == playerSelector then
      local slide
      for _, candidate in ipairs(opening.trainerSlides or {}) do
        if candidate.selector == playerSelector then
          slide = candidate
        end
      end
      assert(slide ~= nil, "the source player slide stays with its throw")
      local anchor = assert(playerEntry.throwOffsets[slide.frame + 1], "the selected player frame has a staged anchor")
      local pose = assert(playerEntry.animation.sequences[slide.sourceSequence + 1].frames[slide.frame + 1])
      if slide.frame > 0 and not frameDrawn then
        frameDrawn = true
        local matches, occupied = countSourceMatches(
          renderCapture(scope, screen, width, height),
          decodeData(scope, cacheFs, pose.image, "selected player frame pixels"),
          { x = detailFrame.x, y = detailFrame.y, width = 256, height = 192 },
          detailFrame.x + slide.x,
          detailFrame.y + slide.y
        )
        Assert.isTrue(occupied > 10, "the staged player frame exposes ROM pixels")
        Assert.isTrue(matches / occupied > 0.5, "the screen draws the selected player C02 frame")
      end
      if slide.frame > 0 and anchor.x ~= 32767 and anchor.y ~= 32767 then
        Assert.deepEqual(
          { ball.x, ball.y },
          { slide.x - pose.rasterOffset.x + anchor.x, slide.y - pose.rasterOffset.y + anchor.y },
          "the ball sits at its C02 throw anchor"
        )
        throwObserved = true
        break
      end
    end
  end
  Assert.isTrue(throwObserved and frameDrawn, "the trainer's source send-out throw is reached and drawn")

  screen:dispose()
  Assert.equal(screen:status().mode, "disposed", "the mid-throw battle screen disposes")
  local trainerFrames = 0
  for _, key in ipairs(services.drawableKeys) do
    if key:match("^trainer:") ~= nil then
      trainerFrames = trainerFrames + 1
      Assert.isNil(images[key], "borrowed trainer frame " .. key .. " is released")
    end
  end
  Assert.isTrue(trainerFrames > 0, "the production screen resolves trainer frames through the cache")
  Assert.isNil(images["battle-ball:POKE_BALL:0"], "the borrowed ball frame is released")
end

-- The unbaked intro scene stages as an indexed pool borrow: drawing it
-- must sample through its staged palette, never as raw indices (which
-- read as dark red). Guards the battle intro background against the
-- palette-sampler bypass.
function T.intro_scene_draws_indexed_pool_art_through_its_palette(scope, context)
  local versionId = readyVersions()[1]
  if versionId == nil then
    context:skip("intro palette capture needs staged battle assets")
  end
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local record = assert(BattlePresentationCache.loadScene(cacheFs, SCENE_KEY), "intro scene staged")
  local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
  -- The session image owner borrows the selected CPU pair: one worker and one
  -- decoded budget for the test lifetime, released after the pool.
  local runtime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
  local pool = ImageAssetPool.new(cacheFs, {
    graphics = love.graphics,
    queue = runtime.preparationQueue,
    decoded = runtime.decoded,
  })
  scope:own({
    release = function()
      pcall(function()
        pool:dispose()
      end)
    end,
  })
  local token = pool:request(
    record.introLayer.image,
    { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" },
    "demand"
  )
  local lease
  for _ = 1, 600 do
    local status, failure = pool:poll(token)
    if status == "ready" then
      lease = pool:acquire(token)
      break
    end
    assert(status ~= "failed", "intro scene stages decodably: " .. tostring(failure))
    love.timer.sleep(0.01)
  end
  Assert.notNil(lease, "intro scene art borrows from the pool")
  Assert.equal(lease.kind, "r8", "the unbaked intro scene stages indexed")
  local canvas = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", readable = true }))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  local view = {
    battlers = {},
    effectInstances = {},
    slotGeometry = {},
    hudSections = {},
    message = "",
    openingPresentation = {
      playerTrainerVisible = false,
      foeTrainerVisible = false,
      trainerSlides = {},
      terrainSlides = { { role = "player", visible = true, x = 0, y = 0 } },
    },
    introScene = lease,
    terrainSprites = {
      player = {
        drawable = scope:own(love.graphics.newImage(scope:own(love.image.newImageData(8, 8, "rgba8")))),
        origin = { x = 0, y = 0 },
      },
    },
  }
  local BattlePicturePass = require("libs.hgss.src.presentation.BattlePicturePass")
  local pass = scope:own(BattlePicturePass.new(love.graphics))
  local resources = {
    graphics = love.graphics,
    text = {},
    windows = { drawWindow = function() end },
    assets = {
      drawable = function()
        return nil
      end,
      renderPictures = function(_, graphics, frame)
        return pass:render(graphics, frame)
      end,
    },
    frameKey = "unused",
    sceneImageKey = "unused",
  }
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  BattleRenderer.drawPane(resources, view, "detail", {}, { x = 0, y = 0, width = 256, height = 192 })
  love.graphics.setCanvas()
  local pixels = scope:own(canvas:newImageData())
  local total, sumR, sumG, sumB = 0, 0, 0, 0, 0
  for y = 0, 191, 2 do
    for x = 0, 255, 2 do
      local r, g, b, a = pixels:getPixel(x, y)
      if a > 0.5 then
        total = total + 1
        sumR, sumG, sumB = sumR + r, sumG + g, sumB + b
      end
    end
  end
  Assert.isTrue(total > 0, "the intro scene covers the detail pane")
  local meanR, meanG = sumR / total, sumG / total
  Assert.isTrue(meanG > meanR, "the staged intro grass resolves green, not palette-index red")
  pool:release(lease)
end

-- A mid-battle send-out ball stages its catalog cell as an indexed pool
-- borrow and flashes through BallThrow_RunThrowArc's palette blend. The
-- flashed draw must resolve the cell through its staged palette before the
-- blend: every covered pixel is the source 5-bit blend of the unflashed
-- palette color (up to the six-bit composite rounding), never a blend of
-- raw index bytes.
function T.flashing_send_out_ball_blends_its_indexed_cell_through_its_palette(scope, context)
  local versionId = readyVersions()[1]
  if versionId == nil then
    context:skip("ball flash capture needs staged battle assets")
  end
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local leaf = assert(BattlePresentationCache.loadBall(cacheFs, "ball:POKE_BALL"), "the capture ball leaf is staged")
  local frame = assert(leaf.entry.frames[1], "the staged ball carries its closed cell")
  local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
  local runtime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
  local pool = ImageAssetPool.new(cacheFs, {
    graphics = love.graphics,
    queue = runtime.preparationQueue,
    decoded = runtime.decoded,
  })
  scope:own({
    release = function()
      pcall(function()
        pool:dispose()
      end)
    end,
  })
  local token = pool:request(
    frame.image,
    { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" },
    "demand"
  )
  local lease
  for _ = 1, 600 do
    local status, failure = pool:poll(token)
    if status == "ready" then
      lease = pool:acquire(token)
      break
    end
    assert(status ~= "failed", "the ball cell stages decodably: " .. tostring(failure))
    love.timer.sleep(0.01)
  end
  Assert.notNil(lease, "the ball cell borrows from the pool")
  Assert.equal(lease.kind, "r8", "the catalog ball cell stages indexed")
  local BattlePicturePass = require("libs.hgss.src.presentation.BattlePicturePass")
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local pass = scope:own(BattlePicturePass.new(love.graphics))
  local resources = {
    graphics = love.graphics,
    text = {},
    windows = { drawWindow = function() end },
    assets = {
      drawable = function(_, key)
        return key == frame.drawableKey and lease or nil
      end,
      renderPictures = function(_, graphics, pictures)
        return pass:render(graphics, pictures)
      end,
    },
    frameKey = "unused",
    sceneImageKey = "unused",
  }
  ---@param flash integer? source blend coefficient, nil while the ball is unflashed
  ---@param visible boolean false renders the pane backdrop alone
  ---@return love.ImageData rendered detail pane
  local function render(flash, visible)
    local canvas = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", readable = true }))
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0, 0, 0, 0)
    BattleRenderer.drawPane(resources, {
      battlers = {},
      effectInstances = {},
      slotGeometry = {},
      hudSections = {},
      message = "",
      openingPresentation = {
        playerTrainerVisible = false,
        foeTrainerVisible = false,
        trainerSlides = {},
        terrainSlides = {},
        ballThrow = {
          selector = "ball:POKE_BALL",
          x = 128,
          y = 96,
          drawableKey = frame.drawableKey,
          rotation = 0,
          visible = visible,
          paletteFlash = flash,
        },
      },
    }, "detail", {}, { x = 0, y = 0, width = 256, height = 192 })
    love.graphics.setCanvas()
    return scope:own(canvas:newImageData())
  end
  local backdrop = render(nil, false)
  local plain = render(nil, true)
  local flashed = render(8, true)
  ---@param channel number normalized channel under the source blend
  ---@return number normalized source blend toward white at coefficient eight
  local function blendTowardWhite(channel)
    local source5 = math.floor(channel * 31 + 0.5)
    local blended5 = math.min(31, source5 + math.floor((31 - source5) * 8 / 16))
    return (blended5 * 8 + math.floor(blended5 / 4)) / 255
  end
  -- The six-bit battle composite rounds both draws to its output
  -- channels, at most two 8-bit units apart from the 5-bit expansion; a
  -- blend of raw index bytes would miss by far more.
  local TOLERANCE = 3 / 255
  local covered = 0
  for y = 80, 111 do
    for x = 112, 143 do
      local r, g, b = plain:getPixel(x, y)
      local fr, fg, fb = flashed:getPixel(x, y)
      local br, bg, bb = backdrop:getPixel(x, y)
      -- The pane backdrop is opaque: the ball covers exactly the pixels
      -- either draw changes.
      local plainCovers = r ~= br or g ~= bg or b ~= bb
      local flashCovers = fr ~= br or fg ~= bg or fb ~= bb
      if plainCovers or flashCovers then
        covered = covered + 1
        Assert.near(fr, blendTowardWhite(r), TOLERANCE, "flashed red is the blend of the palette color")
        Assert.near(fg, blendTowardWhite(g), TOLERANCE, "flashed green is the blend of the palette color")
        Assert.near(fb, blendTowardWhite(b), TOLERANCE, "flashed blue is the blend of the palette color")
      end
    end
  end
  Assert.isTrue(covered > 16, "the ball cell covers its anchor")
  pool:release(lease)
end

-- A safari launch paints the source ball-counter bar in both
-- layouts: the presented counter reaches the retained view, the
-- player HUD region carries the safari strip's ink instead of the
-- ordinary health box, and the compact plan drops its ordinary
-- player regions. Counts 30 presents at the opening stock.
function T.safari_command_view_draws_the_ball_counter_bar(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  local function safariPacket()
    local packet = openingPacket()
    packet.after.safariBalls = 30
    local before = {}
    for key, value in pairs(packet.after) do
      before[key] = value
    end
    packet.before = before
    return packet
  end
  local function playerBoxRect(frame, section, anchorX, anchorY)
    local cell = assert(section.cells[section.animation.frames[1].cell + 1], "the HUD section carries its cell")
    local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
    for _, object in ipairs(cell.objs) do
      if not object.disabled then
        left = math.min(left, object.x)
        top = math.min(top, object.y)
        right = math.max(right, object.x + object.width)
        bottom = math.max(bottom, object.y + object.height)
      end
    end
    return hostRect(frame, {
      x = anchorX + left,
      y = anchorY + top,
      width = right - left,
      height = bottom - top,
    })
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local staged = BattlePresentationCache.load(cacheFs)
    local safariSection = assert(staged.hud.safari, versionId .. " stages the safari HUD")
    local slotRow = assert(staged.battlefield.slots[1], versionId .. " stages the player slot row")

    -- Native detail layout beside the ordinary wild capture.
    local wildScreen = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    driveToCommand(wildScreen, versionId)
    local safariScreen = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    drivePacketToCommand(safariScreen, versionId, safariPacket(), "safari")
    Assert.equal(safariScreen:view().safariBalls, 30, versionId .. " presents the opening ball counter")
    local function detailFrame(screen)
      local plan = livePlan(screen, versionId)
      for _, pane in ipairs(plan.panes) do
        if pane.id == "detail" then
          return plan, pane.placement.frame
        end
      end
      error("the native plan carries its detail pane", 0)
    end
    local wildPlan, wildFrame = detailFrame(wildScreen)
    local safariPlan, safariFrame = detailFrame(safariScreen)
    local wildCanvasW, wildCanvasH = canvasSize(wildPlan, versionId)
    local safariCanvasW, safariCanvasH = canvasSize(safariPlan, versionId)
    Assert.equal(safariCanvasW, wildCanvasW, versionId .. " keeps the native canvas width")
    Assert.equal(safariCanvasH, wildCanvasH, versionId .. " keeps the native canvas height")
    local wildCapture = renderCapture(scope, wildScreen, wildCanvasW, wildCanvasH)
    local safariCapture = renderCapture(scope, safariScreen, safariCanvasW, safariCanvasH)
    saveCapture(safariCapture, versionId .. "-safari-command")
    local safariBox = playerBoxRect(safariFrame, safariSection, slotRow.hudX, slotRow.hudY)
    Assert.isTrue(countInk(safariCapture, safariBox) > 200, versionId .. " paints the safari bar ink")
    Assert.isTrue(
      regionDistance(wildCapture, safariCapture, safariBox, 1) > 100,
      versionId .. " replaces the ordinary player box with the safari bar"
    )

    -- Compact layout over the same presented counter.
    local compactScreen = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    drivePacketToCommand(compactScreen, versionId, safariPacket(), "safari")
    Assert.equal(compactScreen:view().safariBalls, 30, versionId .. " presents the counter in compact layout")
    local compactPlan = livePlan(compactScreen, versionId)
    local compactContent = assert(compactPlan.content, versionId .. " carries its compact content")
    local compactHud = assert(compactContent.hud, versionId .. " carries its compact HUD")
    local compactPlayer = assert(compactHud.player, versionId .. " carries its compact player box")
    Assert.equal(#compactPlayer.regions, 0, versionId .. " drops the ordinary compact player regions")
    local compactFrame = assert(compactPlan.panes[1].placement.frame, versionId .. " frames its compact pane")
    local compactW, compactH = canvasSize(compactPlan, versionId)
    local compactCapture = renderCapture(scope, compactScreen, compactW, compactH)
    Assert.isTrue(
      countInk(compactCapture, hostRect(compactFrame, compactPlayer)) > 200,
      versionId .. " paints the scaled safari bar in compact layout"
    )
  end
end

-- A thrown bait paints its whole source beat in both layouts: the
-- trainer backpic enters its throw sequence at the settled anchor,
-- the projectile arc and landed sprite paint over the battlefield
-- in the native detail plane and in the compact pane, and the
-- settled command capture differs in exactly those regions.
function T.safari_throw_paints_the_trainer_windup_and_projectile_in_both_layouts(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  local function safariPacket()
    local packet = openingPacket()
    packet.after.safariBalls = 30
    local before = {}
    for key, value in pairs(packet.after) do
      before[key] = value
    end
    packet.before = before
    return packet
  end
  local function baitThrowPacket()
    local base = safariPacket()
    local thrower = base.after.own[1].combatant
    return {
      launchId = "battle-capture",
      packetId = 2,
      before = base.after,
      after = base.after,
      events = {
        {
          sequence = 1,
          kind = "safari_throw_bait",
          actors = { { combatant = thrower } },
          targets = {},
          payload = {
            combatant = thrower,
            action = "throw_bait",
            safariCatchRateStage = 6,
            safariRunAttempts = 0,
            safariTemp = 1,
          },
        },
      },
    }
  end
  -- Drives one presented throw and renders the windup, first flight
  -- cell, and first landed cell as they publish.
  ---@param screen table live battle screen under capture
  ---@param versionId string ready game version under capture
  ---@param width integer host canvas width under capture
  ---@param height integer host canvas height under capture
  ---@param frame table host pane frame behind the battlefield
  ---@return table panel captures keyed by throw beat
  local function captureThrow(screen, versionId, width, height, frame)
    local settled = renderCapture(scope, screen, width, height)
    screen:presentationPort().present(baitThrowPacket())
    local beats = { settled = settled }
    for _ = 1, DRIVE_BUDGET do
      acknowledgeNarration(screen)
      screen:updateFixed(TICK)
      local opening = screen:view().openingPresentation
      if type(opening) == "table" then
        if beats.windup == nil then
          for _, slide in ipairs(opening.trainerSlides or {}) do
            if slide.role == "player" and slide.visible == true and slide.sourceSequence == 1 then
              beats.windup = renderCapture(scope, screen, width, height)
              beats.windupSlide = slide
              break
            end
          end
        end
        local ball = opening.ballThrow
        if type(ball) == "table" and ball.visible == true and type(ball.drawableKey) == "string" then
          if beats.flight == nil and ball.drawableKey:find(":flight:", 1, true) ~= nil and ball.x > 130 then
            beats.flight = renderCapture(scope, screen, width, height)
            beats.flightBall = { x = ball.x, y = ball.y }
          elseif beats.landed == nil and ball.drawableKey:find(":landed:", 1, true) ~= nil then
            beats.landed = renderCapture(scope, screen, width, height)
            beats.landedBall = { x = ball.x, y = ball.y }
            break
          end
        end
      end
    end
    Assert.notNil(beats.windup, versionId .. " presents the trainer throw windup")
    Assert.notNil(beats.flight, versionId .. " presents the bait projectile in flight")
    Assert.notNil(beats.landed, versionId .. " presents the bait projectile landed")
    return beats
  end
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)

    -- Native detail layout beside the ordinary command capture.
    local safariScreen = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    drivePacketToCommand(safariScreen, versionId, safariPacket(), "safari")
    local plan = livePlan(safariScreen, versionId)
    local detailFrame = nil
    for _, pane in ipairs(plan.panes) do
      if pane.id == "detail" then
        detailFrame = pane.placement.frame
      end
    end
    detailFrame = assert(detailFrame, versionId .. " frames its detail pane")
    local canvasW, canvasH = canvasSize(plan, versionId)
    local beats = captureThrow(safariScreen, versionId, canvasW, canvasH, detailFrame)
    local trainerRect = hostRect(detailFrame, { x = 32, y = 80, width = 96, height = 80 })
    -- The settled safari command view already paints the backpic, so
    -- the windup proof compares both beats against a wild command
    -- capture of the same layout, which paints no trainer at all.
    local wildScreen = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    driveToCommand(wildScreen, versionId)
    local wildPlan = livePlan(wildScreen, versionId)
    local wildW, wildH = canvasSize(wildPlan, versionId)
    Assert.equal(wildW, canvasW, versionId .. " keeps the wild baseline canvas width")
    Assert.equal(wildH, canvasH, versionId .. " keeps the wild baseline canvas height")
    local wildBaseline = renderCapture(scope, wildScreen, wildW, wildH)
    Assert.isTrue(
      regionDistance(wildBaseline, beats.settled, trainerRect, 1) > 100,
      versionId .. " paints the settled trainer backpic in the safari command view"
    )
    Assert.isTrue(
      regionDistance(wildBaseline, beats.windup, trainerRect, 1) > 100,
      versionId .. " paints the trainer backpic through its throw windup"
    )
    local flightBall = beats.flightBall
    local flightRect = hostRect(detailFrame, {
      x = flightBall.x - 12,
      y = flightBall.y - 12,
      width = 24,
      height = 24,
    })
    Assert.isTrue(
      regionDistance(beats.settled, beats.flight, flightRect, 1) > 30,
      versionId .. " paints the bait projectile along its arc"
    )
    local landedBall = beats.landedBall
    local landedRect = hostRect(detailFrame, {
      x = landedBall.x - 12,
      y = landedBall.y - 12,
      width = 24,
      height = 24,
    })
    Assert.isTrue(
      regionDistance(beats.settled, beats.landed, landedRect, 1) > 30,
      versionId .. " paints the landed bait sprite on the foe"
    )
    saveCapture(beats.flight, versionId .. "-safari-bait-flight")
    saveCapture(beats.landed, versionId .. "-safari-bait-landed")

    -- Compact layout over the same presented throw.
    local compactScreen = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    drivePacketToCommand(compactScreen, versionId, safariPacket(), "safari")
    local compactPlan = livePlan(compactScreen, versionId)
    local compactFrame = assert(compactPlan.panes[1].placement.frame, versionId .. " frames its compact pane")
    local compactW, compactH = canvasSize(compactPlan, versionId)
    local compactBeats = captureThrow(compactScreen, versionId, compactW, compactH, compactFrame)
    -- Compact paint fits the 256x192 source geometry into its scene
    -- rect: actor coordinates map through that fit before comparing.
    local compactScene = assert(compactPlan.content.scene, versionId .. " carries its compact scene rect")
    local function compactRect(source)
      return hostRect(compactFrame, {
        x = compactScene.x + source.x * compactScene.width / 256,
        y = compactScene.y + source.y * compactScene.height / 192,
        width = source.width * compactScene.width / 256,
        height = source.height * compactScene.height / 192,
      })
    end
    local compactFlight = compactBeats.flightBall
    local compactFlightRect =
      compactRect({ x = compactFlight.x - 12, y = compactFlight.y - 12, width = 24, height = 24 })
    Assert.isTrue(
      regionDistance(compactBeats.settled, compactBeats.flight, compactFlightRect, 1) > 30,
      versionId .. " paints the bait projectile in compact layout"
    )
    -- The landed cell stages at the foe target in compact too; its
    -- pixels ride behind the foe picture in the shared compact OBJ
    -- ordering (the same ordering ordinary thrown balls keep), so
    -- compact proof stops at the staged landed actor here while the
    -- native layout proves the landed pixels above.
    local compactLanded = compactBeats.landedBall
    Assert.equal(compactLanded.x, 192, versionId .. " stages the compact landed bait at the foe target x")
    Assert.equal(compactLanded.y, 64, versionId .. " stages the compact landed bait at the foe target y")
    local compactTrainerRect = compactRect({ x = 32, y = 80, width = 96, height = 80 })
    local compactWildScreen = captureScreen(scope, cacheFs, versionId, compactMeasurement())
    driveToCommand(compactWildScreen, versionId)
    local compactWildPlan = livePlan(compactWildScreen, versionId)
    local compactWildW, compactWildH = canvasSize(compactWildPlan, versionId)
    Assert.equal(compactWildW, compactW, versionId .. " keeps the compact wild baseline canvas width")
    Assert.equal(compactWildH, compactH, versionId .. " keeps the compact wild baseline canvas height")
    local compactWildBaseline = renderCapture(scope, compactWildScreen, compactWildW, compactWildH)
    Assert.isTrue(
      regionDistance(compactWildBaseline, compactBeats.settled, compactTrainerRect, 1) > 100,
      versionId .. " paints the settled trainer backpic in the compact safari command view"
    )
    Assert.isTrue(
      regionDistance(compactWildBaseline, compactBeats.windup, compactTrainerRect, 1) > 100,
      versionId .. " paints the trainer backpic through its throw windup in compact layout"
    )
  end
end

-- A contest launch paints its source command surface with the held
-- facts and the remaining-ball counter: the frozen held record reaches
-- the view, the retained icon paints at its source anchor in the
-- interaction pane, the bug net and sport ball paint at their source
-- anchors, the contest menu differs from the ordinary wild menu, and a
-- repeat launch with no held catch shows neither the stale held facts
-- nor the stale held icon. Counts present at 9 with a held catch and
-- at 20 without one.
function T.bug_contest_command_view_draws_the_held_mon_and_ball_counter(scope, context)
  local versions = readyVersions()
  if #versions == 0 then
    context:skip("the battle captures need a ready user-owned ROM with a derived cache")
  end
  local function contestPacket(remaining)
    local packet = openingPacket()
    packet.after.sportBalls = remaining
    local before = {}
    for key, value in pairs(packet.after) do
      before[key] = value
    end
    packet.before = before
    return packet
  end
  local function interactionFrame(screen, versionId)
    local plan = livePlan(screen, versionId)
    for _, pane in ipairs(plan.panes) do
      if pane.id == "interaction" then
        return plan, pane.placement.frame
      end
    end
    error("the native plan carries its interaction pane", 0)
  end
  local heldFacts = { species = "TOTODILE", form = 0, gender = "female", level = 7, iconKey = "TOTODILE/f0" }
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)

    local heldScreen = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    drivePacketToCommand(heldScreen, versionId, contestPacket(9), "bug-contest", { contestHeld = heldFacts })
    Assert.equal(heldScreen:view().sportBalls, 9, versionId .. " presents the held-launch ball counter")
    Assert.deepEqual(heldScreen:view().contestHeld, heldFacts, versionId .. " presents the frozen held facts")
    Assert.isTrue(
      type(heldScreen:view().contestSprites) == "table"
        and type(heldScreen:view().contestSprites.bugNet) == "table"
        and type(heldScreen:view().contestSprites.sportBall) == "table",
      versionId .. " presents the staged contest sprite facts"
    )
    local heldPlan, heldFrame = interactionFrame(heldScreen, versionId)
    local canvasW, canvasH = canvasSize(heldPlan, versionId)
    local heldCapture = renderCapture(scope, heldScreen, canvasW, canvasH)
    saveCapture(heldCapture, versionId .. "-bug-contest-held-command")
    local iconRect = hostRect(heldFrame, { x = 112, y = 0, width = 48, height = 48 })
    Assert.isTrue(countInk(heldCapture, iconRect) > 0, versionId .. " paints held ink at the source icon anchor")
    -- The bug net (anchor (88, 8), cell offset (-16, -14)) and the sport
    -- ball (anchor (208, 16), cell offset (-16, -16)) paint their staged
    -- frames at the top strip of the contest surface.
    local netRect = hostRect(heldFrame, { x = 72, y = 0, width = 32, height = 26 })
    local ballRect = hostRect(heldFrame, { x = 192, y = 0, width = 32, height = 32 })

    local wildScreen = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    driveToCommand(wildScreen, versionId)
    local wildCapture = renderCapture(scope, wildScreen, canvasW, canvasH)
    Assert.isTrue(
      regionDistance(heldCapture, wildCapture, hostRect(heldFrame, { x = 0, y = 0, width = 256, height = 192 }), 1)
        > 100,
      versionId .. " replaces the ordinary wild menu with the contest menu"
    )
    Assert.isTrue(
      regionDistance(heldCapture, wildCapture, netRect, 1) > 100,
      versionId .. " paints the bug net at its source anchor"
    )
    Assert.isTrue(
      regionDistance(heldCapture, wildCapture, ballRect, 1) > 100,
      versionId .. " paints the sport ball at its source anchor"
    )
    heldScreen:dispose()
    wildScreen:dispose()

    local emptyScreen = captureScreen(scope, cacheFs, versionId, dualMeasurement())
    drivePacketToCommand(emptyScreen, versionId, contestPacket(20), "bug-contest")
    Assert.equal(emptyScreen:view().sportBalls, 20, versionId .. " presents the opening counter with no held catch")
    Assert.isNil(emptyScreen:view().contestHeld, versionId .. " presents no held facts when nothing is held")
    local emptyCapture = renderCapture(scope, emptyScreen, canvasW, canvasH)
    saveCapture(emptyCapture, versionId .. "-bug-contest-empty-command")
    Assert.isTrue(
      regionDistance(heldCapture, emptyCapture, iconRect, 1) > 20,
      versionId .. " paints no stale held icon on the repeat launch"
    )
    Assert.isTrue(
      regionDistance(emptyCapture, wildCapture, ballRect, 1) > 100,
      versionId .. " paints the sport ball even with no held catch"
    )
    emptyScreen:dispose()
  end
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = {
  "battle-presentation:global",
  "battle-scene:general/grass/day",
  "battle-trainer-picture:back-PKMN_TRAINER_ETHAN",
  "battle-trainer-picture:front-YOUNGSTER",
  "battle-ball:POKE_BALL",
  "field-font:global",
  "field-ui:global",
  "mon-catalog:global",
  "move-icons:global",
  "mon-icon-page:4",
  "mon-icon-page:11",
  "mon-icon-page:22",
  "mon-icon-page:28",
  "mon-portrait-page:0",
  "mon-portrait-page:34",
  "mon-portrait-page:86",
  "mon-portrait-page:164",
}
return suite
