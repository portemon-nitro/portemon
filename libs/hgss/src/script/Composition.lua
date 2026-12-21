-- HGSS script composition: supplies game semantics, built-in resources, and
-- gameplay task implementations to the generic script platform.

local BuiltinScripts = require("libs.hgss.src.script.BuiltinScripts")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")

---@class HgssMovementPauseTask: TaskImplementation
---@field actorType string
local Composition = {}

local TASK_MODULES = {
  "libs.script.src.tasks.WaitTicksTask",
  "libs.script.src.tasks.ChildScriptTask",
  "libs.hgss.src.script.tasks.WaitInputTask",
  "libs.hgss.src.script.tasks.WaitInputOrTicksTask",
  "libs.hgss.src.script.tasks.WaitSignpostActionTask",
  "libs.hgss.src.script.tasks.TrainerTipsTask",
  "libs.hgss.src.script.tasks.WaitSignpostTask",
  "libs.hgss.src.script.tasks.SignTask",
  "libs.hgss.src.script.tasks.DialogueTask",
  "libs.hgss.src.script.tasks.MovementTask",
  "libs.hgss.src.script.tasks.MovementBarrierTask",
  "libs.hgss.src.script.tasks.MovementPauseTask",
  "libs.hgss.src.script.tasks.FadeTask",
  "libs.hgss.src.script.tasks.SoundWaitTask",
  "libs.hgss.src.script.tasks.MusicFadeTask",
  "libs.hgss.src.script.tasks.WarpTask",
  "libs.hgss.src.script.tasks.AskYesNoTask",
  "libs.hgss.src.script.tasks.AuxiliaryUiTask",
  "libs.hgss.src.script.tasks.ContextChoiceTask",
  "libs.hgss.src.script.tasks.MenuTask",
  "libs.hgss.src.script.tasks.ChooseStarterTask",
  "libs.hgss.src.script.tasks.MonNicknameTask",
  "libs.hgss.src.script.tasks.RivalNamingTask",
  "libs.hgss.src.script.tasks.PartySelectTask",
  "libs.hgss.src.script.tasks.MartTask",
  "libs.hgss.src.script.tasks.FieldMoveTask",
  "libs.hgss.src.script.tasks.ActorOscillationTask",
  "libs.hgss.src.script.tasks.FollowerWaitTask",
  "libs.hgss.src.script.tasks.FieldMoveCueWaitTask",
  "libs.hgss.src.script.tasks.FieldMoveEffectWaitTask",
  "libs.hgss.src.script.tasks.SweetScentTask",
  "libs.hgss.src.script.tasks.IceBlockPushTask",
  "libs.hgss.src.script.tasks.FishingTask",
  "libs.hgss.src.script.tasks.FollowerInteractionTask",
  "libs.hgss.src.script.tasks.PcApplicationTask",
  "libs.hgss.src.script.tasks.KurtApricornBoxTask",
  "libs.hgss.src.script.tasks.JuiceStandTask",
  "libs.hgss.src.script.tasks.FollowerRecallTask",
  "libs.hgss.src.script.tasks.OverworldLifecycleTask",
  "libs.hgss.src.script.tasks.PropAnimationWaitTask",
  "libs.hgss.src.script.tasks.ElevatorAnimTask",
  "libs.hgss.src.script.tasks.GymMechanismTask",
  "libs.hgss.src.script.tasks.LegendEventTask",
  "libs.hgss.src.script.tasks.GameClearTask",
  "libs.hgss.src.script.tasks.MonPictureTask",
  "libs.hgss.src.script.tasks.PokemonCenterHealTask",
  "libs.hgss.src.script.tasks.EggHatchTask",
  "libs.hgss.src.script.tasks.NpcTradeTask",
  "libs.hgss.src.script.tasks.MoveRelearnerTask",
  "libs.hgss.src.script.tasks.SummaryApplicationTask",
  "libs.hgss.src.script.tasks.BattleTask",
  "libs.hgss.src.script.tasks.WhiteoutTask",
  "libs.hgss.src.script.tasks.CelebiTimeTravelTask",
  "libs.hgss.src.script.tasks.ApricornTreeTask",
  "libs.hgss.src.script.tasks.PokegearApplicationTask",
  "libs.hgss.src.script.tasks.EasyChatTask",
  "libs.hgss.src.script.tasks.SafariAreaCustomizerTask",
  "libs.hgss.src.script.tasks.AlphInscriptionTask",
  "libs.hgss.src.script.tasks.AlphPuzzleTask",
  "libs.hgss.src.script.tasks.UnownReportTask",
  "libs.hgss.src.script.tasks.SafariDecorationTask",
  "libs.hgss.src.script.tasks.VoltorbFlipTask",
  "libs.hgss.src.script.tasks.CameronPhotoTask",
  "libs.hgss.src.script.tasks.BankTransactionTask",
}

---@param registry TaskRegistry
---@return TaskRegistry
function Composition.registerTasks(registry)
  for _, moduleName in ipairs(TASK_MODULES) do
    local impl = require(moduleName)
    ---@cast impl TaskImplementation
    registry:register(impl.type, impl.version, impl)
  end
  local movementPause = require("libs.hgss.src.script.tasks.MovementPauseTask")
  ---@cast movementPause HgssMovementPauseTask
  registry:register(movementPause.actorType, movementPause.version, movementPause)
  return registry
end

---@return table<string, unknown>
function Composition.builtins()
  return BuiltinScripts
end

---@return table<string, unknown>
function Composition.semantics()
  return RuntimeValues
end

return Composition
