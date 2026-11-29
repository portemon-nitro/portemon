-- Legend-event save stability: an active legend scene denies capture through
-- its own predicate, and a settled scene re-enables it. The scene owns
-- presented models, a screen cover and a child-script handoff, so a capture
-- taken while it runs would describe a field whose scene has not returned
-- control.

local Assert = require("tests.support.Assert")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")

local T = {}

---@return table minimal stable runtime whose only gate is the legend scene
local function runtimeWithLegend(stable)
  return {
    gameClear = nil,
    pcApplicationHost = nil,
    easyChatScriptHost = nil,
    daycare = nil,
    pokemonCareHost = nil,
    pokegear = nil,
    battleCoordinator = {
      activeBattle = function()
        return nil
      end,
      hasLaunch = function()
        return false
      end,
    },
    partyMenu = nil,
    gymMechanism = nil,
    rocketHideoutEffects = nil,
    martHost = nil,
    bankHost = nil,
    kurtBoxHost = nil,
    playerAvatar = nil,
    legendEventScene = {
      isStableForSave = function()
        return stable
      end,
    },
    session = {
      player = { motion = "idle" },
      transition = { phase = "idle" },
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      signpost = {
        isModal = function()
          return false
        end,
      },
      applicationHost = nil,
    },
  }
end

function T.active_legend_scene_denies_capture()
  local coordinator = FieldSaveCoordinator.new(runtimeWithLegend(false))
  local record, reason = coordinator:capture(true)
  Assert.isNil(record, "an active legend scene captures no record")
  Assert.notNil(reason, "an active legend scene names its refusal")
  Assert.isTrue(
    tostring(reason):find("legend", 1, true) ~= nil,
    "the refusal names the legend scene, got: " .. tostring(reason)
  )
end

function T.settled_legend_scene_does_not_deny_at_the_legend_gate()
  local coordinator = FieldSaveCoordinator.new(runtimeWithLegend(true))
  local ok, record, reason = pcall(function()
    return coordinator:capture(true)
  end)
  if ok then
    -- A fully stubbed runtime cannot complete a real snapshot; the only
    -- acceptable outcomes are success or a later gate/refusal. What must
    -- never happen is a legend refusal for a settled scene.
    if record == nil then
      Assert.isTrue(
        tostring(reason):find("legend", 1, true) == nil,
        "a settled legend scene must not refuse at the legend gate, got: " .. tostring(reason)
      )
    end
  else
    -- Missing snapshot collaborators fail loudly after the legend gate.
    -- That proves the gate passed; a legend refusal would have returned,
    -- not raised.
    Assert.isTrue(
      tostring(record):find("legend", 1, true) == nil,
      "a settled legend scene must pass the legend gate, got: " .. tostring(record)
    )
  end
end

return { tests = T }
