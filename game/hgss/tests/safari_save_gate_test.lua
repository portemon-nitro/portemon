-- Safari-visit save stability: a live visit denies capture because
-- its transient counters (balls, steps, visit identity) are not part
-- of the saved bucket, so a record taken mid-visit would restore as
-- ordinary play inside the zone. A finished visit captures normally.

local Assert = require("tests.support.Assert")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")

local T = {}

---@return table minimal runtime whose only gate is the safari visit
local function runtimeWithSafari(active)
  return {
    gameClear = nil,
    pcApplicationHost = nil,
    easyChatScriptHost = nil,
    daycare = nil,
    pokemonCareHost = nil,
    pokegear = nil,
    bugContest = nil,
    safariZone = {
      isActive = function()
        return active
      end,
    },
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
    legendEventScene = nil,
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

function T.live_safari_visit_denies_capture()
  local coordinator = FieldSaveCoordinator.new(runtimeWithSafari(true))
  local record, reason = coordinator:capture(true)
  Assert.isNil(record, "a live safari visit captures no record")
  Assert.notNil(reason, "a live safari visit names its refusal")
  Assert.isTrue(
    tostring(reason):find("safari", 1, true) ~= nil,
    "the refusal names the safari visit, got: " .. tostring(reason)
  )
end

function T.finished_safari_visit_does_not_deny_at_the_safari_gate()
  local coordinator = FieldSaveCoordinator.new(runtimeWithSafari(false))
  local ok, record, reason = pcall(function()
    return coordinator:capture(true)
  end)
  -- The gate's own refusal names the visit; a bare substring would
  -- also match this worktree's path in an unrelated downstream error.
  if ok then
    if record == nil then
      Assert.isTrue(
        tostring(reason):find("safari visit", 1, true) == nil,
        "a finished visit must not refuse at the safari gate, got: " .. tostring(reason)
      )
    end
  else
    Assert.isTrue(
      tostring(record):find("safari visit", 1, true) == nil,
      "a finished visit must pass the safari gate, got: " .. tostring(record)
    )
  end
end

return { tests = T }
