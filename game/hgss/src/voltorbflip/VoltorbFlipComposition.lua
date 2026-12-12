-- The sole ordinary field card game factory: borrows the live profile,
-- score, and random owners from the field runtime, constructs the
-- retail workflow controller over the session model, acquires the
-- late-bound per-open lease, and builds the per-open screen. Only the
-- controller, screen, and lease are newly owned; construction is
-- exception safe: a failed open releases what it acquired and raises
-- the real cause before host input is captured.

local VoltorbFlipController = require("game.hgss.src.voltorbflip.VoltorbFlipController")
local VoltorbFlipScreenState = require("game.hgss.src.voltorbflip.VoltorbFlipScreenState")
local VoltorbFlip = require("libs.hgss.src.field.VoltorbFlip")

---@class VoltorbFlipComposition
local VoltorbFlipComposition = {}

---@param runtime table<string, unknown> the owning field runtime
---@param request table<string, unknown> validated open request
---@return table<string, unknown> the complete usable field card game screen
function VoltorbFlipComposition.open(runtime, request)
  assert(type(runtime) == "table", "the card game factory needs its owning runtime")
  assert(type(request) == "table", "the card game factory requires its open request")
  local playerData = assert(runtime.playerData, "the card game factory borrows the live player data")
  local profile = assert(playerData.profile, "the card game factory borrows the live player profile")
  assert(type(profile.coins) == "number", "the live profile carries its coin balance")
  local gameStats = assert(runtime.gameStats, "the card game factory borrows its score owner")
  assert(type(gameStats.awardScriptScoreEvent) == "function", "the score owner awards script events")
  local random = assert(runtime.pokegearRandom, "the card game factory borrows the live source random")
  assert(type(random.mt) == "function", "the source random answers labelled draws")
  local function draw(label)
    return random:mt(label)
  end
  local uiManifest = assert(runtime.uiManifest, "the card game factory reads the field UI manifest")
  local yesNo = assert(uiManifest.yesNoPrompt, "the field UI manifest carries its prompt section")
  local shapes = assert(yesNo.shapes, "the prompt section carries its shapes")
  local compact = assert(shapes.compact, "the prompt section carries its compact shape")
  local function playSequence(sequence)
    local audio = runtime.audio
    if audio == nil then
      return
    end
    if sequence == "scene:70" then
      if type(audio.playMusic) == "function" then
        audio:playMusic("BANK_SE_COIN")
      end
    elseif sequence == "scene:64" then
      if type(audio.playMusic) == "function" then
        audio:playMusic("GROUP_SE_SLOT")
      end
    elseif sequence:sub(1, 8) == "SEQ_ME_" and type(audio.playFanfare) == "function" then
      audio:playFanfare(sequence)
    elseif type(audio.play) == "function" then
      audio:play(sequence)
    end
  end
  -- Completion queries behind the source fanfare and effect waits;
  -- an audio owner without them reads as already finished.
  local function audioIsEffectPlaying(sequence)
    local audio = runtime.audio
    if type(audio) == "table" and type(audio.isEffectPlaying) == "function" then
      return audio:isEffectPlaying(sequence) == true
    end
    return false
  end
  local function audioIsFanfarePlaying()
    local audio = runtime.audio
    if type(audio) == "table" and type(audio.isFanfarePlaying) == "function" then
      return audio:isFanfarePlaying() == true
    end
    return false
  end
  local model = VoltorbFlip.new(draw)
  local controller = VoltorbFlipController.new({
    model = model,
    draw = draw,
    profile = profile,
    gameStats = gameStats,
    effect = playSequence,
    isEffectPlaying = audioIsEffectPlaying,
    isFanfarePlaying = audioIsFanfarePlaying,
    promptShape = compact,
  })
  local binding = runtime._voltorbFlipPreparation
  if type(binding) ~= "table" or type(binding.acquire) ~= "function" then
    controller:dispose()
    error("card game opens require the bound preparation seam", 0)
  end
  local okLease, lease = pcall(binding.acquire)
  if not okLease then
    controller:dispose()
    error(lease, 0)
  end
  assert(type(lease) == "table", "the preparation binding acquires a per-open lease")
  local function measureDisplay()
    return assert(runtime.presentationDisplay, "the card game screen measures its display")
  end
  local overrides = runtime.presentationOverrides
  local gameOverrides = nil
  if type(overrides) == "table" then
    gameOverrides = overrides.voltorbFlip
  end
  local okScreen, screen = pcall(VoltorbFlipScreenState.new, {
    controller = controller,
    lease = lease,
    measureDisplay = measureDisplay,
    effect = playSequence,
    overrides = gameOverrides,
  })
  if not okScreen then
    local okRelease, releaseFailure = pcall(lease.release, lease)
    controller:dispose()
    if not okRelease then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    if releaseFailure ~= nil then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    error(screen, 0)
  end
  return screen
end

return VoltorbFlipComposition
