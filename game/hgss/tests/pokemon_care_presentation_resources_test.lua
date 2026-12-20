-- The field's hatch presentation owner: one lease prepares the generated
-- hatch family through the shared scoped image lane, commits one renderer
-- bundle, and returns every acquired image lease exactly once. A missing
-- manifest fails the lease instead of drawing a blank scene, a second
-- concurrent acquire is a composition error, and the field-lifetime release
-- is idempotent.

local Assert = require("tests.support.Assert")
local AudioCache = require("libs.assets.src.audio.AudioCache")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local MonCache = require("libs.assets.src.MonCache")
local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local T = { tests = {} }

local HATCH_SELECTOR = MonCache.portraitSelector("PICHU", 0, "male", false)
local HATCH_PAGE = MonCache.portraitPagePath(0)

-- A minimal but schema-valid hatch manifest whose images are staged paths the
-- pool fake resolves without any real pixels.
local function manifest()
  local dir = PokemonCareCache.hatchDir()
  local image = function(name)
    return { image = dir .. "/" .. name .. ".png", width = 64, height = 32 }
  end
  local frame = function(name, offsetX, offsetY)
    return {
      image = dir .. "/" .. name .. ".png",
      width = 64,
      height = 32,
      offsetX = offsetX or 0,
      offsetY = offsetY or 0,
      durationTicks = 4,
    }
  end
  local clip = function(playback, frames)
    local total = 0
    for _, entry in ipairs(frames) do
      total = total + entry.durationTicks
    end
    return { playback = playback, loopFrom = 1, totalTicks = total, frames = frames }
  end
  local particles = function(name)
    return {
      emitters = { { id = 0, textureImage = dir .. "/" .. name .. "-texture.png" } },
      textures = { { image = dir .. "/" .. name .. "-texture.png", width = 64, height = 32 } },
    }
  end
  local triple = function()
    return {
      foreground = { r = 255, g = 255, b = 255 },
      shadow = { r = 88, g = 88, b = 88 },
      background = { r = 0, g = 0, b = 0 },
    }
  end
  local steps = {}
  for index = 1, 10 do
    steps[index] = { next = -1, duration = 0, xOffset = 0 }
  end
  local tokens = { { kind = "glyph", code = 65 }, { kind = "substitution" } }
  return {
    schema = PokemonCareCache.HATCH_SCHEMA,
    background = image("background"),
    window = { x = 16, y = 152, width = 216, height = 32 },
    egg = { frames = { frame("egg-0", -4, -4), frame("egg-1", -4, -4) } },
    bars = { frames = { frame("bars-0", 0, 0) } },
    sub = {
      background = image("sub-background"),
      overlay = image("sub-overlay"),
      windows = {
        yes = { x = 32, y = 64, width = 192, height = 16 },
        no = { x = 32, y = 112, width = 192, height = 16 },
      },
      cursor = {
        idle = clip("loop", { frame("cursor-idle-0", -4, -4) }),
        press = clip("once", { frame("cursor-press-0", -4, -4), frame("cursor-press-1", -4, -4) }),
      },
    },
    texts = {
      hatched = { id = 0, tokens = tokens },
      nicknameQuestion = { id = 1, tokens = tokens },
      yes = { id = 2, tokens = { { kind = "glyph", code = 65, text = "Yes" } } },
      no = { id = 3, tokens = { { kind = "glyph", code = 65, text = "No" } } },
    },
    textColors = { window = triple(), answer = triple() },
    pictures = {
      heights = { [HATCH_SELECTOR] = 32 },
      animations = { PICHU = { cryDelay = 20, steps = steps } },
      motion = {
        species = {
          PICHU = { program = 0, delay = 0, totalTicks = 1 },
        },
        programs = {
          [0] = {
            samples = {
              { durationTicks = 1, dx = 0, dy = 0, scaleX = 1, scaleY = 1, rotationTurns = 0, visible = true },
            },
          },
        },
      },
    },
    particles = { egg = particles("egg"), manaphy = particles("manaphy") },
  }
end

local function graphics()
  return {
    draw = function() end,
    setColor = function() end,
    newQuad = function(x, y, width, height, textureWidth, textureHeight)
      return {
        getViewport = function()
          return x, y, width, height
        end,
        getTextureDimensions = function()
          return textureWidth, textureHeight
        end,
      }
    end,
  }
end

local function recordingWindow()
  return {
    drawWindow = function() end,
    drawStandardWindow = function() end,
    standardFramePalette = function()
      return {}
    end,
  }
end

local function fontDef()
  return {
    charmap = {},
    lineHeight = 16,
    glyphs = { [0] = { advance = 8 } },
  }
end

local function textRenderer()
  return {
    fontDef = fontDef(),
    windowBackgroundColor = function()
      return { 0, 0, 0 }
    end,
    prepareLineQuads = function() end,
    drawLineWithPalette = function() end,
    drawTextWithPalette = function() end,
  }
end

-- The audio index entries the hatch scene's variant sound effects resolve
-- through, plus an optional override per symbol (false drops the symbol).
---@param overrides table<string, integer|boolean>?
---@return table<string, unknown> index
local function hatchAudioIndex(overrides)
  local symbols = {
    { key = "SEQ_SE_DP_EGG01", id = 10, bankId = 751 },
    { key = "SEQ_SE_DP_BOWA3", id = 11, bankId = 751 },
    { key = "SEQ_SE_DP_W278", id = 12, bankId = 751 },
    { key = "SEQ_SE_DP_W080C", id = 13, bankId = 751 },
    { key = "SEQ_SE_DP_W361", id = 14, bankId = 751 },
  }
  local sequences = {
    [2] = { id = 2, bankId = 1, symbol = "SEQ_PV" },
  }
  local sequenceBySymbol = {
    SEQ_PV = 2,
  }
  for _, entry in ipairs(symbols) do
    local bankId = overrides and overrides[entry.key]
    if bankId == nil then
      bankId = entry.bankId
    end
    if bankId ~= false then
      sequences[entry.id] = { id = entry.id, bankId = bankId, symbol = entry.key }
      sequenceBySymbol[entry.key] = entry.id
    end
  end
  return { schema = "g4-audio-index-v5", sequences = sequences, sequenceBySymbol = sequenceBySymbol }
end

-- One cache holding the hatch family and its portrait subject page.
---@param seedManifest boolean
---@param options { audioIndex: table<string, unknown>?, derivedAssets: table<string, unknown>? }?
---@return table owner, table pool
local function owner(seedManifest, options)
  options = options or {}
  local cacheFs = CacheFs.forVersion("soulsilver", FakeCache.new())
  cacheFs:writeLua(MonCache.portraitManifestPath(), {
    entries = {
      [HATCH_SELECTOR] = {
        pageId = 0,
        frames = {
          { x = 0, y = 0, width = 8, height = 8 },
          { x = 8, y = 0, width = 8, height = 8 },
        },
      },
    },
  })
  if options ~= nil and options.audioIndex ~= nil then
    cacheFs:writeLua(AudioCache.indexPath(), options.audioIndex)
  end
  if seedManifest then
    cacheFs:writeLua(PokemonCareCache.hatchManifestPath(), manifest())
  end
  local PokemonCarePresentationResources = require("game.hgss.src.field.PokemonCarePresentationResources")
  local pool = SharedImagePoolFake.new()
  local text = textRenderer()
  return PokemonCarePresentationResources.new({
    cacheFs = cacheFs,
    graphics = graphics(),
    imagePool = pool,
    text = text,
    text1 = text,
    text4 = text,
    window = recordingWindow(),
    fontDef = fontDef(),
    frameIndex = 0,
    measureDisplay = function()
      return {}
    end,
    derivedAssets = options ~= nil and options.derivedAssets or nil,
  }),
    pool
end

local function request()
  return {
    kind = "hatch",
    variant = "egg",
    species = 172,
    speciesKey = "PICHU",
    form = 0,
    gender = "male",
    shiny = false,
    nickname = "PICHU",
  }
end

function T.tests.a_lease_prepares_and_commits_one_bundle()
  local resources = owner(true)
  local lease = resources:acquire(request())
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "ready", "the prepared family commits one bundle")
  Assert.notNil(outcome.presentation.renderer, "the bundle carries its renderer")
  Assert.equal(outcome.presentation.name, "PICHU", "the bundle carries the hatched default name")
  Assert.notNil(lease:presentation(), "the committed bundle stays readable")
  local again = lease:prepare()
  Assert.equal(again.kind, "ready", "a repeated prepare serves the committed bundle")
  Assert.equal(again.presentation, outcome.presentation, "the same bundle is never rebuilt")
  lease:release()
  Assert.isNil(lease:presentation(), "a released lease serves no bundle")
  lease:release()
end

function T.tests.a_missing_family_fails_the_lease()
  local resources = owner(false)
  local lease = resources:acquire(request())
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "failed", "a missing hatch family fails instead of drawing nothing")
  Assert.isTrue(tostring(outcome.error):find("manifest", 1, true) ~= nil, "the failure names the missing manifest")
  Assert.isNil(lease:presentation(), "a failed lease commits no bundle")
  lease:release()
end

function T.tests.one_lease_owns_the_presented_lifetime()
  local resources = owner(true)
  local lease = resources:acquire(request())
  Assert.notNil(lease)
  local ok, err = pcall(resources.acquire, resources, request())
  Assert.isFalse(ok, "one hatch application owns the presentation")
  assert(type(err) == "string", "the refusal names the owner")
  lease:release()
  local nextLease = resources:acquire(request())
  Assert.notNil(nextLease, "a released lease frees the owner for the next application")
  nextLease:release()
  resources:release()
  resources:release()
end

-- Records the semantic audio-bank demands and answers according to the
-- configured ready set or terminal failure bank.
---@param config { ready: boolean|table<integer, boolean>, failureBank: integer? }
---@return table record
local function audioDemandHost(config)
  local record = {
    calls = {},
    ready = config.ready,
    failureBank = config.failureBank,
    derivedAssets = {},
  }
  function record.derivedAssets.requestAudioBank(bankId, urgency)
    record.calls[#record.calls + 1] = { bankId = bankId, urgency = urgency }
    if record.failureBank == bankId then
      return nil, "audio bank " .. tostring(bankId) .. " could not compile"
    end
    if record.ready == true or (type(record.ready) == "table" and record.ready[bankId] == true) then
      return true, nil
    end
    return nil, nil
  end
  return record
end

function T.tests.the_hatch_lease_demands_its_scene_and_cry_audio_banks_before_committing()
  local audio = audioDemandHost({ ready = false })
  local resources = owner(true, { audioIndex = hatchAudioIndex(), derivedAssets = audio.derivedAssets })
  local lease = resources:acquire(request())
  local pending = lease:prepare()
  Assert.equal(pending.kind, "pending", "the lease waits for its audio banks before committing")
  Assert.isNil(lease:presentation(), "no renderer commits while the audio banks are still pending")
  local demanded = {}
  for _, call in ipairs(audio.calls) do
    demanded[call.bankId] = call.urgency
  end
  Assert.equal(demanded[1], "required", "the standard cry sequence bank is demanded at required urgency")
  Assert.equal(demanded[172], "required", "the hatched species cry bank is demanded at required urgency")
  Assert.equal(demanded[751], "required", "the hatch scene sound-effect bank is demanded at required urgency")
  audio.ready = true
  local ready = lease:prepare()
  Assert.equal(ready.kind, "ready", "the lease commits once its audio banks are ready")
  Assert.notNil(ready.presentation.renderer, "the committed bundle carries its renderer")
  lease:release()
end

function T.tests.a_failed_hatch_cry_bank_fails_the_lease_before_the_scene_runs()
  local audio = audioDemandHost({ ready = false, failureBank = 172 })
  local resources = owner(true, { audioIndex = hatchAudioIndex(), derivedAssets = audio.derivedAssets })
  local lease = resources:acquire(request())
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "failed", "a missing cry bank fails the lease instead of starting the scene")
  Assert.isTrue(tostring(outcome.error):find("172", 1, true) ~= nil, "the failure names the missing bank")
  Assert.isNil(lease:presentation(), "a failed lease commits no renderer bundle")
  lease:release()
end

function T.tests.release_returns_every_image_lease_once()
  local resources, pool = owner(true)
  local lease = resources:acquire(request())
  Assert.equal(lease:prepare().kind, "ready")
  local expectedPaths = PokemonCareCache.referencedHatchPaths(manifest())
  local expected = {}
  for _, path in ipairs(expectedPaths) do
    expected[path] = true
  end
  expected[HATCH_PAGE] = true
  local expectedCount = 0
  for _ in pairs(expected) do
    expectedCount = expectedCount + 1
  end
  local stats = pool:stats()
  Assert.equal(stats.outstandingLeases, expectedCount, "every referenced image and the subject page are borrowed")
  local releases = {}
  local originalRelease = pool.release
  pool.release = function(self, handle)
    releases[#releases + 1] = handle
    return originalRelease(self, handle)
  end
  resources:release()
  Assert.equal(#releases, expectedCount, "every borrowed image lease is returned exactly once")
  local seen = {}
  for _, handle in ipairs(releases) do
    Assert.isNil(seen[handle], "no image lease is returned twice")
    seen[handle] = true
  end
  Assert.equal(pool:stats().outstandingLeases, 0, "the pool publishes no outstanding borrow after release")
  Assert.equal(lease:prepare().kind, "failed", "a released lifetime serves no further lease")
end

return T
