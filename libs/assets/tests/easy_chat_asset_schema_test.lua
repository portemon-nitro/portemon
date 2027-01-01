-- Contract scenarios for the Easy Chat presentation manifest: sequences
-- carry the canonical clip shape (direction, playback, one-based
-- loopFrom, durationTicks frame timing). Fixtures are synthetic; only
-- the manifest shape is under test.

local Assert = require("tests.support.Assert")
local EasyChatAssetSchema = require("libs.assets.src.EasyChatAssetSchema")

local T = {}

local LAYER_ROLES = {
  "controlsBackdrop",
  "categoryPlane",
  "controlsSentence",
  "informationPage",
  "informationSentence",
}

local PATCH_ROLES = {
  "mainButtons",
  "listButton",
  "groupSelected",
  "groupNormal",
  "abcSelected",
  "abcNormal",
}

local SEQUENCE_ROLES = {
  "wordSlotCursorActive",
  "wordSlotCursorInactive",
  "mainButtonCursorActive",
  "mainButtonCursorInactive",
  "categoryCursorActive",
  "initialCursorActive",
  "listWordCursorActive",
  "sentenceCursorActive",
  "sentenceCursorInactive",
  "backCursor",
  "sliderThumb",
  "templateArrowLeft",
  "templateArrowRight",
  "sliderBar",
  "listArrowUp",
  "listArrowDown",
}

local function rgb()
  return { r = 1, g = 2, b = 3 }
end

local function triple(transparent)
  local background = rgb()
  background.a = transparent and 0 or 1
  return { foreground = rgb(), shadow = rgb(), background = background }
end

local function variant()
  local layers = {}
  for _, role in ipairs(LAYER_ROLES) do
    layers[role] = { image = "assets/generated/easy-chat/layer.g4im", width = 8, height = 8 }
  end
  local patches = {}
  for _, role in ipairs(PATCH_ROLES) do
    patches[role] =
      { image = "assets/generated/easy-chat/patch.g4im", width = 8, height = 8, x = 0, y = 0 }
  end
  return {
    layers = layers,
    patches = patches,
    colors = {
      controlsBackdrop = rgb(),
      informationBackdrop = rgb(),
      sentenceFill = rgb(),
      slotFill = rgb(),
      literal = triple(false),
      word = triple(false),
      instruction = triple(false),
      buttons = triple(false),
      categoryEnabled = triple(false),
      categoryDisabled = triple(false),
      listWord = triple(true),
      tab = triple(true),
    },
  }
end

local function frame()
  return {
    image = "assets/generated/easy-chat/sprite.g4im",
    width = 8,
    height = 8,
    offsetX = -1,
    offsetY = 2,
    durationTicks = 4,
  }
end

local function manifest()
  local variants = {}
  for index = 1, 6 do
    variants[index] = variant()
  end
  local sequences = {}
  for index, role in ipairs(SEQUENCE_ROLES) do
    sequences[role] = {
      frames = { frame(), frame() },
      direction = index % 2 == 0 and "reverse" or "forward",
      playback = index % 3 == 0 and "loop" or "once",
      loopFrom = 2,
    }
  end
  return {
    schema = EasyChatAssetSchema.SCHEMA,
    versionId = "heartgold",
    variants = variants,
    sequences = sequences,
  }
end

function T.canonical_sequences_are_valid()
  local validated, err = EasyChatAssetSchema.validateManifest(manifest())
  Assert.isNil(err, "the canonical manifest validates")
  Assert.notNil(validated, "the canonical manifest is returned")
end

function T.legacy_play_mode_sequences_are_rejected()
  local legacy = manifest()
  local sequence = legacy.sequences.wordSlotCursorActive
  sequence.playMode = "forward_loop"
  sequence.loopStartFrameIdx = 1
  sequence.direction = nil
  sequence.playback = nil
  sequence.loopFrom = nil
  for _, legacyFrame in ipairs(sequence.frames) do
    legacyFrame.duration = legacyFrame.durationTicks
    legacyFrame.durationTicks = nil
  end
  local validated, err = EasyChatAssetSchema.validateManifest(legacy)
  Assert.isNil(validated, "the legacy sequence shape is not valid")
  Assert.notNil(err, "the legacy sequence shape names its failure")
end

return { tests = T }
