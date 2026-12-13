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
  -- The canonical record carries presentation options beside the
  -- profile, never inside it: borrow that sibling record explicitly
  -- and hand the controller its per-open snapshot. The live profile
  -- stays the sole coin/name owner.
  local options = assert(playerData.options, "the card game factory borrows the saved presentation options")
  assert(type(options.textSpeed) == "string", "the saved options carry their text speed")
  assert(type(options.textFrame) == "number", "the saved options carry their text frame")
  local gameStats = assert(runtime.gameStats, "the card game factory borrows its score owner")
  assert(type(gameStats.awardScriptScoreEvent) == "function", "the score owner awards script events")
  local random = assert(runtime.pokegearRandom, "the card game factory borrows the live source random")
  assert(type(random.mt) == "function", "the source random answers labelled draws")
  -- Draws come from the runtime's persisted pokegear MT stream, not
  -- retail's boot-seeded single global MT: in-session draw order and
  -- count match the source exactly, but the starting state (and so
  -- the exact board sequence for a given save) follows this
  -- project's persisted-stream contract instead.
  local function draw(label)
    return random:mt(label)
  end
  local uiManifest = assert(runtime.uiManifest, "the card game factory reads the field UI manifest")
  local yesNo = assert(uiManifest.yesNoPrompt, "the field UI manifest carries its prompt section")
  local shapes = assert(yesNo.shapes, "the prompt section carries its shapes")
  local compact = assert(shapes.compact, "the prompt section carries its compact shape")
  local audio = assert(
    runtime.audio or (runtime.scriptHosts ~= nil and runtime.scriptHosts.audio or nil),
    "the card game factory borrows the live audio owner"
  )
  assert(type(audio.play) == "function", "the audio owner plays effect sequences")
  assert(type(audio.playFanfare) == "function", "the audio owner plays fanfares")
  assert(type(audio.isEffectPlaying) == "function", "the audio owner reports effect playback")
  assert(type(audio.isAnyEffectPlaying) == "function", "the audio owner reports all-SE playback")
  assert(type(audio.isFanfarePlaying) == "function", "the audio owner reports fanfare playback")
  -- Fanfares route through the fanfare owner so its completion
  -- query governs their waits; every other cue is an effect
  -- sequence.
  local function playSequence(sequence)
    if sequence:sub(1, 7) == "SEQ_ME_" then
      audio:playFanfare(sequence)
    else
      audio:play(sequence)
    end
  end
  -- Completion queries behind the source fanfare and effect waits.
  local function audioIsEffectPlaying(sequence)
    return audio:isEffectPlaying(sequence) == true
  end
  local function audioIsAnyEffectPlaying()
    return audio:isAnyEffectPlaying() == true
  end
  local function audioIsFanfarePlaying()
    return audio:isFanfarePlaying() == true
  end
  local model = VoltorbFlip.new(draw)
  local controller = VoltorbFlipController.new({
    model = model,
    profile = profile,
    options = options,
    gameStats = gameStats,
    effect = playSequence,
    isEffectPlaying = audioIsEffectPlaying,
    isAnyEffectPlaying = audioIsAnyEffectPlaying,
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
  if type(lease) ~= "table" then
    controller:dispose()
    error("the preparation binding acquires a per-open lease", 0)
  end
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
