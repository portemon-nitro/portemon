-- Focused coverage for the scripted care leases: the reminder and trade
-- applications resolve their subject pictures from the generated portrait
-- family before the renderer commits, so the per-open lease publishes the
-- picture (reminder) or the per-subject pictures (trade) even when the
-- renderer's own family is thin.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local MonCache = require("libs.assets.src.MonCache")
local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")
local SummaryCache = require("libs.assets.src.SummaryCache")

local T = { tests = {} }

local REMINDER_SURFACE = PokemonCareCache.reminderDir() .. "/main.png"

---@param selector string
---@return integer pageId, table frame
local function portraitEntry(pageId)
  return pageId, { x = 0, y = 0, width = 64, height = 64 }, { x = 64, y = 0, width = 64, height = 64 }
end

-- The generated families a scripted lease reads: the summary family the child
-- screen draws, the reminder family, and the portrait entry for every subject
-- selector the lease resolves.
---@param subjects { speciesKey: string, form: integer, gender: string, shiny: boolean }[]
---@return CacheFs
local function scriptedCache(subjects)
  local cacheFs = CacheFs.forVersion("soulsilver", FakeCache.new())
  cacheFs:writeLua(SummaryCache.manifestPath(), { schema = SummaryCache.SCHEMA })
  cacheFs:writeLua(FieldUiAssetCache.manifestPath(), FieldUiFixture.manifest())
  local icons = { schema = MoveIconCache.SCHEMA, types = {}, categories = {} }
  for _, key in ipairs(MoveIconCache.TYPE_KEYS) do
    icons.types[key] = { image = MoveIconCache.assetDir() .. "/type-" .. key .. ".g4im", width = 32, height = 16 }
  end
  for _, key in ipairs(MoveIconCache.CATEGORY_KEYS) do
    icons.categories[key] = { image = MoveIconCache.assetDir() .. "/category-" .. key .. ".g4im", width = 32, height = 16 }
  end
  cacheFs:writeLua(MoveIconCache.manifestPath(), icons)
  cacheFs:writeLua(PokemonCareCache.reminderManifestPath(), {
    schema = PokemonCareCache.REMINDER_SCHEMA,
    main = { image = REMINDER_SURFACE },
    sub = { image = PokemonCareCache.reminderDir() .. "/sub.png" },
    buttons = { image = PokemonCareCache.reminderDir() .. "/buttons.png" },
    scrollArrows = {
      up = { image = PokemonCareCache.reminderDir() .. "/arrow-up.png" },
      down = { image = PokemonCareCache.reminderDir() .. "/arrow-down.png" },
    },
    windows = {},
    messages = { { id = 0, text = "Which move should be remembered?" } },
  })
  local entries = {}
  for _, subject in ipairs(subjects) do
    local pageId, frame, second = portraitEntry(0)
    entries[MonCache.portraitSelector(subject.speciesKey, subject.form, subject.gender, subject.shiny)] = {
      pageId = pageId,
      frames = { frame, second },
    }
  end
  cacheFs:writeLua(MonCache.portraitManifestPath(), { entries = entries })
  return cacheFs
end

---@param cacheFs CacheFs
---@param derivedAssets table<string, unknown>?
---@return table resources, table pool
local function resources(cacheFs, derivedAssets)
  local PokemonCarePresentationResources = require("game.hgss.src.field.PokemonCarePresentationResources")
  local pool = SharedImagePoolFake.new()
  return PokemonCarePresentationResources.new({
    cacheFs = cacheFs,
    graphics = {
      draw = function() end,
      newShader = function()
        return { send = function() end, release = function() end }
      end,
    },
    imagePool = pool,
    text = {
      windowBackgroundColor = function()
        return { 0, 0, 0 }
      end,
      drawTextWithPalette = function() end,
      drawFocusIndicator = function() end,
    },
    text1 = {
      fontDef = { charmap = {}, lineHeight = 16, glyphs = { [0] = { advance = 8 } } },
      windowBackgroundColor = function()
        return { 0, 0, 0 }
      end,
      prepareLineQuads = function() end,
      drawLineWithPalette = function() end,
    },
    text4 = {
      fontDef = { charmap = {}, lineHeight = 16, glyphs = { [0] = { advance = 8 } } },
      windowBackgroundColor = function()
        return { 0, 0, 0 }
      end,
      prepareLineQuads = function() end,
      drawLineWithPalette = function() end,
    },
    window = { drawWindow = function() end },
    fontDef = {},
    frameIndex = 0,
    measureDisplay = function()
      return { top = { width = 256, height = 192 }, bottom = { width = 256, height = 192 } }
    end,
    derivedAssets = derivedAssets,
  }),
    pool
end

-- The trade family's staged surfaces: every source phase carries one layer
-- and each sprite sheet one frame, so the lease requests the whole set.
---@return table
local function tradeManifest(heights)
  local path = PokemonCareCache.tradeDir() .. "/surface.png"
  local scenes = {}
  for _, phase in ipairs({ "send", "depart", "recede", "exchange", "approach", "arrive", "receive" }) do
    scenes[phase] = { layers = { { image = path } } }
  end
  return {
    schema = PokemonCareCache.TRADE_SCHEMA,
    pictures = { heights = heights },
    scenes = scenes,
    sprites = {
      effect = { sequences = { { frames = { { image = path } } } } },
      streak = { sequences = { { frames = { { image = path } } } } },
    },
  }
end

local SUBJECT = { speciesKey = "PICHU", speciesName = "PICHU", form = 0, gender = "male", shiny = false }

function T.tests.a_reminder_lease_resolves_its_subject_picture()
  local cacheFs = scriptedCache({ SUBJECT })
  local owner = resources(cacheFs)
  local lease = owner:acquire(PokemonCareInterface.assertRelearnerRequest({
    kind = PokemonCareInterface.KINDS.move_relearner,
    mode = PokemonCareInterface.RELEARNER_MODES.relearn,
    slot = 0,
    revision = 0,
    nickname = "PICHU",
    moves = { "THUNDERSHOCK" },
    level = 10,
    known = {},
    subject = SUBJECT,
  }))
  Assert.equal(lease:prepare().kind, "ready", "the reminder lease commits its presentation")
  Assert.notNil(lease._picture, "the reminder lease resolves its subject picture before the renderer")
  local picture = assert(lease._picture)
  Assert.equal(picture.page, MonCache.portraitPagePath(0), "the picture names the generated portrait page")
  Assert.equal(picture.frame.width, 64, "the picture carries its source frame extent")
  Assert.notNil(lease._reminderManifest, "the lease holds the reminder family its renderer draws")
  lease:release()
end

function T.tests.the_subject_picture_follows_the_shiny_selector()
  local shiny = { speciesKey = "PICHU", speciesName = "PICHU", form = 0, gender = "male", shiny = true }
  local cacheFs = scriptedCache({ shiny })
  local owner = resources(cacheFs)
  local lease = owner:acquire(PokemonCareInterface.assertRelearnerRequest({
    kind = PokemonCareInterface.KINDS.move_relearner,
    mode = PokemonCareInterface.RELEARNER_MODES.tutor,
    slot = 0,
    revision = 0,
    nickname = "PICHU",
    moves = { "THUNDERSHOCK" },
    level = 10,
    known = {},
    subject = shiny,
  }))
  Assert.equal(lease:prepare().kind, "ready", "the tutor lease commits its presentation")
  Assert.notNil(lease._picture, "a shiny subject resolves through its own selector")
  lease:release()
end

function T.tests.a_trade_lease_resolves_both_subject_pictures()
  local outgoing = { speciesKey = "PICHU", form = 0, gender = "male", shiny = false }
  local incoming = { speciesKey = "PIKACHU", form = 0, gender = "female", shiny = true }
  local cacheFs = scriptedCache({ outgoing, incoming })
  local plainIncoming = MonCache.portraitSelector(incoming.speciesKey, incoming.form, incoming.gender, false)
  cacheFs:writeLua(
    PokemonCareCache.tradeManifestPath(),
    tradeManifest({ [MonCache.portraitSelector("PICHU", 0, "male", false)] = 32, [plainIncoming] = 40 })
  )
  local owner = resources(cacheFs)
  local lease = owner:acquire({
    kind = PokemonCareInterface.KINDS.trade,
    outgoing = outgoing,
    incoming = incoming,
    playerName = "GOLD",
  })
  lease:prepare()
  Assert.notNil(lease._pictures, "the trade lease resolves its subject pictures before the renderer")
  local pictures = assert(lease._pictures)
  Assert.equal(pictures.outgoing.page, MonCache.portraitPagePath(0), "the outgoing picture names its portrait page")
  Assert.equal(pictures.outgoing.height, 32, "the outgoing picture carries the manifest's front height")
  Assert.equal(pictures.incoming.height, 40, "a shiny subject shares its plain entry's front height")
  Assert.equal(#pictures.outgoing.frames, 2, "the picture carries both frames its animation swaps between")
  Assert.equal(pictures.outgoing.frames[2].x, 64, "the second frame keeps its own rectangle")
  lease:release()
end

function T.tests.a_trade_lease_waits_for_cold_portrait_pages()
  local outgoing = { speciesKey = "PICHU", form = 0, gender = "male", shiny = false }
  local incoming = { speciesKey = "PIKACHU", form = 0, gender = "female", shiny = true }
  local cacheFs = scriptedCache({ outgoing, incoming })
  local plainIncoming = MonCache.portraitSelector(incoming.speciesKey, incoming.form, incoming.gender, false)
  cacheFs:writeLua(
    PokemonCareCache.tradeManifestPath(),
    tradeManifest({ [MonCache.portraitSelector("PICHU", 0, "male", false)] = 32, [plainIncoming] = 40 })
  )
  local pending = true
  local demanded = {}
  local derivedAssets = {
    requestMonPortraitPage = function(pageId, urgency)
      Assert.equal(urgency, "required", "trade portraits demand at required urgency")
      demanded[#demanded + 1] = pageId
      if pending then
        return false
      end
      return true
    end,
  }
  local owner = resources(cacheFs, derivedAssets)
  local lease = owner:acquire({
    kind = PokemonCareInterface.KINDS.trade,
    outgoing = outgoing,
    incoming = incoming,
    playerName = "GOLD",
  })
  local first = lease:prepare()
  Assert.equal(first.kind, "pending", "a cold portrait page waits instead of failing on its missing file")
  Assert.notNil(lease._pictures, "pictures resolve before their pages stage")
  Assert.isTrue(#demanded > 0, "cold pages demand through the provisioner")
  Assert.equal(next(lease._tokens), nil, "no image reads enroll before their pages stage")
  pending = false
  local second = lease:prepare()
  Assert.isTrue(
    second.kind == "pending" or second.kind == "ready" or second.kind == "failed",
    "a staged page leaves the missing-file failure behind"
  )
  if second.kind == "failed" then
    Assert.isNil(
      tostring(second.error):find("absent from the installed view", 1, true),
      "a staged page never fails on its missing portrait file: " .. tostring(second.error)
    )
  end
  Assert.notNil(next(lease._tokens), "staged pages enroll their image reads")
  lease:release()
end

return T
