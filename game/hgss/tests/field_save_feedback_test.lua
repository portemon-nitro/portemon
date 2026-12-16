-- Manual save feedback: the saving pose brackets the publish, the saved
-- message opens modally, and the save jingle plays after the print with a
-- retail-style hold before the pose restores (touch_save_app.c + game_clear.c).

local Assert = require("tests.support.Assert")
local FieldDialogueController = require("libs.hgss.src.ui.FieldDialogueController")
local FieldPlayerAvatarState = require("libs.hgss.src.actors.FieldPlayerAvatarState")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")

local T = {}

local VISUAL_STATES = {
  "walking",
  "cycling",
  "surfing",
  "watering",
  "fishing",
  "poketch",
  "saving",
  "heal",
  "ladder",
  "rocket",
  "rocket_heal",
  "pokeathlon",
  "apricorn_shake",
  "rocket_saving",
}

local CURSOR = { cycle = { 0, 1, 2, 1 }, framePrinterTicks = 9 }

local function capability()
  local states = {}
  for index, name in ipairs(VISUAL_STATES) do
    states[name] = 1000 + index
  end
  return { id = "hero", gender = 0, states = states }
end

local function surfPresentation()
  return {
    initialPlayerOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
    oscillator = { initialY = 1 / 16, minY = 1 / 16, maxY = 4 / 16, stepY = (1 / 4) / 16 },
    playerBaseOffset = { x = 0, y = 4 / 16, z = 4 / 16 },
    attachmentBaseOffset = { x = 0, y = -1 / 16, z = 0 },
    yawDegrees = { north = 180, south = 0, west = 270, east = 90 },
  }
end

local function glyph(text, code)
  return { kind = "glyph", code = code, text = text, raw = { code } }
end

local function dialogue()
  return FieldDialogueController.new({
    layout = function()
      return {
        pages = {
          {
            lines = { { tokens = { glyph("A", 1), glyph("B", 2) }, width = 0 } },
            breakKind = "eos",
          },
        },
        warnings = {},
        lineHeight = 16,
        lineSpacing = 0,
      }
    end,
    policy = { interGlyphDelay = 0, glyphBudget = 1, abAcceleration = true, holdAdvanceTicks = 0 },
    audio = { play = function() end },
    continueCursor = CURSOR,
  })
end

local function build()
  local avatar = FieldPlayerAvatarState.new({
    capability = capability(),
    surfPresentation = surfPresentation(),
    initialState = "walking",
  })
  local visual = { spriteId = avatar:currentSpriteId(), swaps = {} }
  function visual:setAvatar(spriteId)
    visual.swaps[#visual.swaps + 1] = spriteId
    visual.spriteId = spriteId
  end
  local audio = { played = {} }
  function audio:play(sound)
    audio.played[#audio.played + 1] = sound
  end
  local resolved = {}
  local dialogueHost = {
    resolveMessage = function(_, message, bindings, textArgs)
      resolved[#resolved + 1] = { message = message, bindings = bindings, textArgs = textArgs }
      return {
        bankId = 40,
        messageId = 16,
        text = "",
        tokens = {},
        hadUnresolvedSubstitutions = false,
      }
    end,
  }
  local stores = { publishes = 0, updates = 0 }
  local battleCoordinator = {
    activeBattle = function()
      return nil
    end,
    hasLaunch = function()
      return false
    end,
  }
  local runtime = setmetatable({
    battleCoordinator = battleCoordinator,
    savePublished = false,
    saveStore = {
      publishFirst = function(_, _)
        stores.publishes = stores.publishes + 1
      end,
      save = function(_, _)
        stores.updates = stores.updates + 1
      end,
    },
    playerAvatar = avatar,
    playerVisual = visual,
    audio = audio,
    session = { dialogue = dialogue() },
    scripts = { dialogueHost = dialogueHost },
    playerData = { options = { textFrame = 0 } },
  }, FieldRuntime)
  runtime.saveCoordinator = FieldSaveCoordinator.new(runtime)
  function runtime:_captureManualSaveFromMenu()
    return { saveId = "save-00000001" }
  end
  return { runtime = runtime, avatar = avatar, visual = visual, audio = audio, resolved = resolved, stores = stores }
end

local function stepDialogueToPrinterDone(fixture)
  local controller = fixture.runtime.session.dialogue
  for _ = 1, 16 do
    controller:step({})
    if controller:status().state == "WAITING_CLOSE" then
      break
    end
  end
  return controller:status()
end

function T.manual_save_holds_the_saving_pose_across_the_saved_message_and_jingle()
  local fixture = build()
  local runtime = fixture.runtime
  Assert.equal(fixture.avatar:status().visualState, "walking", "the avatar starts settled")
  runtime:_saveCheckpoint()
  Assert.equal(fixture.stores.publishes, 1, "the manual save must still publish exactly once")
  Assert.equal(runtime.savePublished, true)
  Assert.equal(
    fixture.avatar:status().visualState,
    "saving",
    "the publish must leave the retail saving pose held, not restored same-tick"
  )
  Assert.isTrue(runtime.session.dialogue:isModal(), "the saved message must hold the field modally")
  local status = runtime.session.dialogue:status()
  Assert.equal(status.bankId, 40, "the saved message reads bank 40")
  Assert.equal(status.messageId, 16, "the saved message reads msg 0040:16 Game Saved")
  Assert.equal(
    fixture.resolved[1].message,
    "msg.hgss.0040.00016",
    "the message resolves by reference, never copied text"
  )
  Assert.deepEqual(
    fixture.resolved[1].textArgs,
    { [0] = { text = "player_name" } },
    "the saved message buffers the live player name like BufferPlayersName"
  )
  Assert.equal(#fixture.audio.played, 0, "the jingle must wait for the print, never fire on the save tick")
  local printer = stepDialogueToPrinterDone(fixture)
  Assert.equal(printer.state, "WAITING_CLOSE", "the printer must finish before the jingle")
  runtime:_stepSaveFeedback()
  Assert.deepEqual(fixture.audio.played, { "SEQ_SE_DP_SAVE" }, "the save jingle plays after the print")
  Assert.isTrue(runtime.session.dialogue:isModal(), "the hold must keep the message readable after the jingle")
  for _ = 1, 36 do
    runtime:_stepSaveFeedback()
  end
  Assert.isTrue(runtime.session.dialogue:isModal(), "the full-jingle hold must not release early")
  runtime:_stepSaveFeedback()
  Assert.isFalse(runtime.session.dialogue:isModal(), "the hold must auto-close like the retail close task")
  Assert.equal(
    fixture.avatar:status().visualState,
    "walking",
    "the pose must restore only after the hold, never same-tick"
  )
  Assert.isNil(runtime.saveFeedback, "the feedback owner must release")
end

function T.manual_save_holds_the_saving_pose_until_the_jingle_ends()
  local fixture = build()
  local runtime = fixture.runtime
  runtime:_saveCheckpoint()
  stepDialogueToPrinterDone(fixture)
  runtime:_stepSaveFeedback()
  Assert.deepEqual(fixture.audio.played, { "SEQ_SE_DP_SAVE" }, "the save jingle plays after the print")
  -- The audible jingle outlasts the old 30-tick boundary: the pose must
  -- stay held past it instead of restoring mid-jingle.
  for _ = 1, 30 do
    runtime:_stepSaveFeedback()
  end
  Assert.isTrue(
    runtime.session.dialogue:isModal(),
    "the message must stay open past the old hold while the jingle plays out"
  )
  Assert.equal(
    fixture.avatar:status().visualState,
    "saving",
    "the saving pose must stay held past the old hold"
  )
  for _ = 1, 6 do
    runtime:_stepSaveFeedback()
  end
  Assert.isTrue(runtime.session.dialogue:isModal(), "the full-jingle hold must not release early")
  runtime:_stepSaveFeedback()
  Assert.isFalse(runtime.session.dialogue:isModal(), "the hold must auto-close once the jingle ends")
  Assert.equal(
    fixture.avatar:status().visualState,
    "walking",
    "the pose must restore only after the jingle ends"
  )
  Assert.isNil(runtime.saveFeedback, "the feedback owner must release with the jingle")
end

-- The direct planter route through the same gate: while the host
-- owns a direct application (no retained menu), manual capture
-- refuses before any snapshot owner runs; the refusal lifts only
-- when the host returns to the field. The gate reads the host's
-- active phase, so neither the Bag excursion nor the registered
-- direct route can describe a half-open planter in a save.
function T.manual_capture_is_refused_while_a_direct_application_owns_the_field()
  local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
  local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
  local child = { disposeCount = 0 }
  function child:updateFixed() end
  function child:status()
    return { open = true }
  end
  function child:takeResult()
    return nil
  end
  function child:dispose()
    self.disposeCount = self.disposeCount + 1
  end
  local registry = {}
  function registry:create(id)
    Assert.equal(id, FieldApplicationIds.BERRY_POTS, "the direct launch stages the planter destination")
    return child
  end
  local begun, cleared = 0, 0
  local input = {
    beginUi = function()
      begun = begun + 1
    end,
    clearUi = function()
      cleared = cleared + 1
    end,
  }
  local host = FieldApplicationHost.new({
    registry = registry,
    menuFactory = function()
      error("a direct launch must never construct a Start Menu", 0)
    end,
    input = input,
    fieldAction = function() end,
  })
  local session = {
    player = { motion = "idle" },
    transition = { phase = "idle" },
    mapEntryController = {
      isActive = function()
        return false
      end,
    },
    applicationHost = host,
  }
  local runtime = {
    session = session,
    battleCoordinator = {
      activeBattle = function()
        return nil
      end,
      hasLaunch = function()
        return false
      end,
    },
  }
  local coordinator = FieldSaveCoordinator.new(runtime)
  Assert.equal(host:requestLaunch(10, FieldApplicationIds.BERRY_POTS), true, "the direct launch consumes its tick")
  Assert.equal(begun, 1, "the direct launch begins the modal lifetime once")
  local snapshot, reason = coordinator:captureManual()
  Assert.isNil(snapshot, "no manual save captures under the direct planter")
  Assert.equal(reason, "Save deferred: the field is not stable", "the refusal names field stability")
  local snapshot2, reason2 = coordinator:capture(true)
  Assert.isNil(snapshot2, "no menu-allowed capture admits the direct application phase either")
  Assert.equal(reason2, "Save deferred: movement, transition, map entry, or modal state is active")
  Assert.equal(cleared, 0, "the modal lifetime stays held while the planter runs")
end

return { tests = T }
