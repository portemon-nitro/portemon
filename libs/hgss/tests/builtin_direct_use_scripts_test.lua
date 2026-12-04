-- Direct in-place bag dialogs: a successful repel use plays the card
-- effect before its dialog while refusals and flutes play none, and every
-- dialog names the retail Bag-bank message with the player/item buffers.
-- Structural coverage beside the ROM registry compile: the steps are the
-- contract the field admission relies on.

local Assert = require("tests.support.Assert")
local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")

local T = {}

local function steps(id)
  local all = BuiltinScripts.all()
  local script = assert(all[id], "the direct use owns its script: " .. tostring(id))
  assert(type(script.steps) == "table" and #script.steps > 0, "the dialog carries steps")
  return script.steps
end

local function hasOp(scriptSteps, op)
  for _, step in ipairs(scriptSteps) do
    if type(step) == "table" and step.op == op then
      return step
    end
  end
  return nil
end

function T.successful_repel_use_plays_the_card_effect_before_its_dialog()
  local useSteps = steps(BuiltinScripts.REPEL_USE_SCRIPT)
  local sound = assert(hasOp(useSteps, "play_sound"), "repel use plays an effect")
  Assert.equal(sound.sound, "SEQ_SE_DP_CARD2")
  Assert.equal(useSteps[1].op, "play_sound", "the effect plays before the dialog")
  local message = assert(hasOp(useSteps, "message"), "repel use prints its dialog")
  Assert.equal(message.message, "msg.hgss.0010.00062")
end

function T.repel_refusal_and_flutes_print_without_any_effect()
  local cases = {
    { id = BuiltinScripts.REPEL_ACTIVE_SCRIPT, message = "msg.hgss.0010.00063" },
    { id = BuiltinScripts.FLUTE_SCRIPTS.black, message = "msg.hgss.0010.00065" },
    { id = BuiltinScripts.FLUTE_SCRIPTS.white, message = "msg.hgss.0010.00064" },
  }
  for _, case in ipairs(cases) do
    local caseSteps = steps(case.id)
    Assert.isNil(hasOp(caseSteps, "play_sound"), case.id .. " plays no effect")
    local message = assert(hasOp(caseSteps, "message"), case.id .. " prints its dialog")
    Assert.equal(message.message, case.message)
    local buffered = {}
    for _, step in ipairs(caseSteps) do
      if type(step) == "table" and step.op == "buffer_text" then
        buffered[#buffered + 1] = step.slot
      end
    end
    Assert.deepEqual(buffered, { 0, 1 }, case.id .. " buffers the player and the item")
  end
end

return { tests = T }
