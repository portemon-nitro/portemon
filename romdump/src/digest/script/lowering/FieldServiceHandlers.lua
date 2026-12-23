-- Field service, lifecycle, menu-builder, query, prop-animation, and heal
-- lowerings. They live here so their names never become more file-scoped
-- locals in the main field-handler chunk.

local Errors = require("libs.errors.src.Errors")
local Operands = require("romdump.src.digest.script.lowering.Operands")

---@class FieldServiceHandlers
local FieldServiceHandlers = {}

-- Source flag-action commands (set 1, clear 0, check 2 into a result var).
function FieldServiceHandlers.flagAction(ins, flag)
  local mode = Operands.operandValue(ins.operands[1])
  if mode == 0 then
    return { op = "clear_flag", flag = flag }
  end
  if mode == 1 then
    return { op = "set_flag", flag = flag }
  end
  if mode == 2 then
    return {
      op = "set_var",
      variable = Operands.varRef(ins.operands[2]),
      value = { value = "flag_value", flag = flag },
    }
  end
  Errors.raise("SCRIPT_UNKNOWN_FLAG_ACTION", "unknown flag action mode", {
    sourceOffset = ins.offset,
    opcode = ins.opcode,
    mode = mode,
  })
end

function FieldServiceHandlers.strengthFlagAction(ins)
  return FieldServiceHandlers.flagAction(ins, "FLAG_STRENGTH_ACTIVE")
end

-- ScrCmd_SetFlag99A takes no operands: the source sets FLAG_UNK_99A (the surf
-- music suppression flag Cerulean's map init raises) and returns FALSE.
function FieldServiceHandlers.setFlag99A(_)
  return { op = "set_flag", flag = "FLAG_UNK_99A" }
end

-- ScrCmd_SetTrainerFlag/ClearTrainerFlag/CheckTrainerFlag (36/37/38) read one
-- ScriptGetVar trainer number into the same numeric event flags as every other
-- flag command, because the retail trainer flag is TRAINER_FLAG_BASE + trainer
-- (src/script_manager.c::TrainerFlagSet/Check/Clear). Set and clear are
-- same-tick writes, and the check publishes that flag's native comparison
-- state against 1 (ctx->comparisonResult) for the following branch, never a
-- result variable.
local function trainerFlagValue(ins)
  return { value = "trainer_flag_id", trainer = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.setTrainerFlag(ins)
  return { op = "set_flag", flag = trainerFlagValue(ins) }
end

function FieldServiceHandlers.clearTrainerFlag(ins)
  return { op = "clear_flag", flag = trainerFlagValue(ins) }
end

function FieldServiceHandlers.checkTrainerFlag(ins)
  return { op = "compare", left = { value = "flag_value", flag = trainerFlagValue(ins) }, right = 1 }
end

-- The native standard-trainer command family (src/scrcmd_battle.c and
-- src/scrcmd_c.c). Slot indices, trainer identities and message kinds are read
-- through ScriptGetVar; slots 0 and 1 name the two possible simultaneous
-- engagements of one native trainer scene. The running script's own trainer
-- context queries (212/215/216/217) read the detached launch trigger, not an
-- operand. 574 reads its destination variable first and the object operand
-- second, exactly like the source.
function FieldServiceHandlers.trainerApproachStart(ins)
  return { op = "trainer_approach_start", index = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.trainerApproachStep(ins)
  return {
    op = "trainer_approach_step",
    index = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.trainerEncounterType(ins)
  return { op = "trainer_encounter_type", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.trainerEngagementNumber(ins)
  return {
    op = "trainer_engagement_number",
    index = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.trainerActiveNumber(ins)
  return { op = "trainer_active_number", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.trainerMessage(ins)
  return {
    op = "trainer_message",
    trainer = Operands.varRef(ins.operands[1]),
    kind = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.trainerMessageParams(ins)
  return {
    op = "trainer_message_params",
    intro = Operands.varRef(ins.operands[1]),
    after = Operands.varRef(ins.operands[2]),
    shortIntro = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.trainerRematchMessageParams(ins)
  return {
    op = "trainer_rematch_message_params",
    intro = Operands.varRef(ins.operands[1]),
    after = Operands.varRef(ins.operands[2]),
    shortIntro = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.trainerIsDouble(ins)
  return { op = "trainer_is_double", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.trainerEncounterMusic(ins)
  return { op = "trainer_encounter_music", trainer = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.partyCanDoubleBattle(ins)
  return { op = "party_can_double_battle", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.trainerLastTalkedMovement()
  return { op = "trainer_last_talked_movement" }
end

function FieldServiceHandlers.objectMovementType(ins)
  return {
    op = "object_movement_type",
    actor = Operands.actorRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[1]),
  }
end

-- ScrCmd_NameRival (143) blocks the parent script on the shared field naming
-- screen and returns the native no-input result to its destination variable.
function FieldServiceHandlers.nameRival(ins)
  return { op = "rival_naming", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_CheckEscortMode reads FLAG_HAVE_FOLLOWER into its result variable.
function FieldServiceHandlers.checkEscortMode(ins)
  return {
    op = "set_var",
    variable = Operands.varRef(ins.operands[1]),
    value = { value = "flag_value", flag = "FLAG_HAVE_FOLLOWER" },
  }
end

local function unsupportedNode(ins, reason)
  local arguments = {}
  for index, operand in ipairs(ins.operands) do
    arguments[index] = Operands.operandValue(operand)
  end
  return {
    op = "unsupported",
    command = ins.opcode,
    arguments = arguments,
    sourceOffset = ins.offset,
    reason = reason,
  }
end

-- ScrCmd_PlayFieldMoveCutIn reads the party slot of the move user.
function FieldServiceHandlers.fieldMoveCutIn(ins)
  return { op = "field_move_cut_in", slot = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_StartFieldMoveEffect takes the effect kind (0..5) and the variable
-- the effect task completes. Scripts only poll that variable, so it must be
-- a variable operand.
function FieldServiceHandlers.fieldMoveEffect(ins)
  local effect = Operands.operandValue(ins.operands[1])
  local done = Operands.varRef(ins.operands[2])
  if type(effect) ~= "number" or effect < 0 or effect > 5 or type(done) ~= "table" then
    return unsupportedNode(ins, "ScrCmd_StartFieldMoveEffect needs a literal effect kind and a variable operand")
  end
  return { op = "field_move_effect", effect = effect, done = done }
end

-- ScrCmd_SwapPlayerAndFollowMonPositions mode 1 steps the player into the
-- follower's tile; mode 2 (follower first) has no corpus caller.
function FieldServiceHandlers.swapPlayerAndFollower(ins)
  if Operands.operandValue(ins.operands[1]) ~= 1 then
    return unsupportedNode(ins, "ScrCmd_SwapPlayerAndFollowMonPositions follower-first mode is unsupported")
  end
  return { op = "follower_swap_with_player" }
end

function FieldServiceHandlers.followerFlash(ins)
  return {
    op = "follower_gesture",
    gesture = "flash",
    a = Operands.operandValue(ins.operands[1]),
    b = Operands.operandValue(ins.operands[2]),
  }
end

function FieldServiceHandlers.followerGrowAndShrink(_)
  return { op = "follower_gesture", gesture = "grow_shrink" }
end

function FieldServiceHandlers.followerJumpOnSpot(ins)
  return { op = "follower_gesture", gesture = "jump", a = Operands.operandValue(ins.operands[1]) }
end

function FieldServiceHandlers.followerAddMood(ins)
  return { op = "follower_add_mood", amount = Operands.operandValue(ins.operands[1]) }
end

-- ScrCmd_FollowMonIsInactiveOrVisible: true without a follower, else the
-- follower's "visible flag" (retail's invisible bit: true while hidden).
function FieldServiceHandlers.followerInactiveOrVisible(ins)
  return { op = "follower_inactive_or_visible", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_FirstAliveMonHasType: native type id against the first alive mon.
function FieldServiceHandlers.partyLeadHasType(ins)
  return {
    op = "party_lead_has_type",
    type = Operands.operandValue(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_Capitalize upper-cases the first character of one message buffer.
function FieldServiceHandlers.bufferCapitalize(ins)
  return { op = "buffer_capitalize", slot = Operands.operandValue(ins.operands[1]) }
end

-- ScrCmd_BufferDeptStoreFloorNo reads both operands as source bytes and buffers
-- the storey's own label: src/message_format.c::BufferDeptStoreFloorNo reads
-- generated floor-label bank 191, where floor 0 is the basement and floors 1..6
-- are 1F..6F.
function FieldServiceHandlers.bufferDeptStoreFloorNo(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "dept_store_floor_no", floor = Operands.operandValue(ins.operands[2]) },
  }
end

-- ScrCmd_GetPokeathlonStat statId, result: the source reads the statistic
-- id through ScriptGetVar and writes the clamped owner answer into the
-- result variable in the same tick; the id map and u16 clamp stay with
-- the achievements owner.
function FieldServiceHandlers.pokeathlonStat(ins)
  return {
    op = "pokeathlon_stat",
    stat = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_AdjustPokeathlonStat11 subtract, amount: the source reads the
-- subtract byte immediately and the amount through ScriptGetVar, then
-- saturates or floors the fan count on the achievements owner.
function FieldServiceHandlers.pokeathlonAdjustFanCount(ins)
  return {
    op = "pokeathlon_adjust_fan_count",
    subtract = Operands.operandValue(ins.operands[1]) ~= 0,
    amount = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_BufferPokeathlonCourseName slot, course: the slot is a source
-- byte and the course id reads through ScriptGetVar; the name resolves
-- lazily from the generated course-name messages like every other
-- buffered text.
function FieldServiceHandlers.pokeathlonCourseName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "pokeathlon_course_name", value = Operands.varRef(ins.operands[2]) },
  }
end

-- ScrCmd_GiveEgg species, gift-location offset: both operands resolve
-- like any variable-or-value source operand, there is no result, and
-- the capacity check inside the service precedes any creation.
function FieldServiceHandlers.giveEgg(ins)
  return {
    op = "give_egg",
    species = Operands.varRef(ins.operands[1]),
    locationOffset = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_BufferPlayerUnionAvatarClassName reads the immediate slot and
-- snapshots the saved avatar's article-bearing class behind it.
function FieldServiceHandlers.bufferUnionAvatarClass(ins)
  return { op = "buffer_union_avatar_class", slot = Operands.operandValue(ins.operands[1]) }
end

-- ScrCmd_BufferUnionRoomAvatarChoices carries no operands: the four
-- offered plain class names snapshot into slots 0..3 at run time.
function FieldServiceHandlers.bufferUnionAvatarChoices(_)
  return { op = "buffer_union_avatar_choices" }
end

-- ScrCmd_UnionRoomAvatarIdxToTrainerClass (288) and
-- ScrCmd_UnionRoomAvatarIdxToSprite (558) share the offered-choice
-- projection: the evaluated choice resolves through the source trainer
-- table while the writable result carries the class or the native
-- sprite.
local function unionAvatarChoice(attribute, ins)
  return {
    op = "union_avatar_choice",
    choice = Operands.varRef(ins.operands[1]),
    attribute = attribute,
    result = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.unionAvatarChoiceClass(ins)
  return unionAvatarChoice("class", ins)
end

function FieldServiceHandlers.unionAvatarChoiceSprite(ins)
  return unionAvatarChoice("sprite", ins)
end

-- ScrCmd_SetPlayerProfileAvatar persists the evaluated native sprite as
-- the normalized profile row: no result, same tick, no visual change.
function FieldServiceHandlers.setUnionAvatar(ins)
  return { op = "set_union_avatar", sprite = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_BufferTrainerClassNameIndef buffers the article-bearing class
-- name behind the immediate slot, mirroring the plain trainer-class
-- buffer with the indefinite text form.
function FieldServiceHandlers.bufferTrainerClassNameIndefinite(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "trainer_class_name_indefinite", value = Operands.varRef(ins.operands[2]) },
  }
end

-- ScrCmd_RockSmashItemCheck: whether the follower used the move, then the
-- found flag and item result variables.
function FieldServiceHandlers.rockSmashItemCheck(ins)
  return {
    op = "rock_smash_item_check",
    followerUsing = Operands.varRef(ins.operands[1]),
    found = Operands.varRef(ins.operands[2]),
    item = Operands.varRef(ins.operands[3]),
  }
end

-- ScrCmd_TryHeadbuttEncounter: the result variable answers whether a battle
-- started.
function FieldServiceHandlers.tryHeadbuttEncounter(ins)
  return { op = "try_headbutt_encounter", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_FollowMonRecall: the follower returns to the player's tile hidden.
function FieldServiceHandlers.followerRecallToPlayer(_)
  return { op = "follower_recall_to_player" }
end

-- ScrCmd_FollowMonIsNextToPlayer: whether a visible follower stands on a
-- cardinally adjacent tile.
function FieldServiceHandlers.followerIsNextToPlayer(ins)
  return { op = "follower_is_next_to_player", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.whiteout(_)
  return { op = "whiteout" }
end

function FieldServiceHandlers.celebiTimeTravel(_)
  -- ScrCmd_CelebiTimeTravel carries no operands: the source starts its
  -- cutscene task and waits for it.
  return { op = "celebi_time_travel" }
end

function FieldServiceHandlers.legendCutscene(op, ins)
  local step = { op = op }
  if ins.operands[1] ~= nil then
    step.destination = Operands.operandValue(ins.operands[1])
  end
  return step
end

function FieldServiceHandlers.legendCutsceneBellBegin(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_bell_begin", ins)
end
function FieldServiceHandlers.legendCutsceneBellEnd(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_bell_end", ins)
end
function FieldServiceHandlers.legendCutsceneBellRise(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_bell_rise", ins)
end
function FieldServiceHandlers.legendCutsceneBellShimmer(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_bell_shimmer", ins)
end
function FieldServiceHandlers.legendCutsceneCameraMove(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_camera_move", ins)
end
function FieldServiceHandlers.legendCutsceneCameraPan(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_camera_pan", ins)
end
function FieldServiceHandlers.legendCutsceneCameraWait(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_camera_wait", ins)
end
function FieldServiceHandlers.legendCutsceneBirdApproach(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_bird_approach", ins)
end
function FieldServiceHandlers.legendCutsceneLugiaEyeGlimmer(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_lugia_eye_glimmer", ins)
end
function FieldServiceHandlers.legendCutsceneLugiaArrivesBegin(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_lugia_arrives_begin", ins)
end
function FieldServiceHandlers.legendCutsceneLugiaArrivesEnd(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_lugia_arrives_end", ins)
end
function FieldServiceHandlers.legendCutsceneLugiaArrivesCameraPan(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_lugia_arrives_camera_pan", ins)
end
function FieldServiceHandlers.legendCutsceneEffectBegin(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_effect_begin", ins)
end
function FieldServiceHandlers.legendCutsceneEffectEnd(ins)
  return FieldServiceHandlers.legendCutscene("legend_cutscene_effect_end", ins)
end
function FieldServiceHandlers.legendCinematic(ins)
  return FieldServiceHandlers.legendCutscene("legend_cinematic", ins)
end
function FieldServiceHandlers.screenShake(ins)
  -- ScrCmd_ScreenShake amplitudeX, amplitudeY, repeats, period: the source
  -- returns TRUE at once while its shake task runs beside the script, so
  -- the script-owned shake_camera operation is a pinned same-tick
  -- passthrough and the caller's own waits cover the shake. Variable
  -- operands stay explicit like the other value-or-variable lowerings.
  local amplitudeX = Operands.varRef(ins.operands[1])
  local amplitudeY = Operands.varRef(ins.operands[2])
  local repeats = Operands.varRef(ins.operands[3])
  local period = Operands.varRef(ins.operands[4])
  if
    type(amplitudeX) ~= "number"
    or type(amplitudeY) ~= "number"
    or type(repeats) ~= "number"
    or type(period) ~= "number"
  then
    return {
      op = "unsupported",
      command = 561,
      arguments = {
        Operands.operandValue(ins.operands[1]),
        Operands.operandValue(ins.operands[2]),
        Operands.operandValue(ins.operands[3]),
        Operands.operandValue(ins.operands[4]),
      },
      sourceOffset = ins.offset,
      reason = "ScrCmd_ScreenShake variable shake operands are unsupported",
    }
  end
  return {
    op = "shake_camera",
    amplitudeX = amplitudeX,
    amplitudeY = amplitudeY,
    intervalTicks = period,
    count = repeats,
  }
end

function FieldServiceHandlers.followMonResetMovement(_)
  return { op = "follower_reset_movement" }
end

function FieldServiceHandlers.followerHopIntoBall(_)
  -- ScrCmd_FollowMonHopIntoBall starts its own field task and yields one
  -- script tick while that presentation continues in the field owner.
  return { op = "follower_hop_into_ball" }
end

function FieldServiceHandlers.followerMoveToPlayer(_)
  return { op = "follower_move_to_player" }
end

function FieldServiceHandlers.gameVersion(ins)
  return { op = "game_version", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.setMysteryGiftActive(_)
  return { op = "set_mystery_gift_active" }
end

function FieldServiceHandlers.loadEventSoundEffects(_)
  return { op = "load_event_sound_effects" }
end

function FieldServiceHandlers.processSoundplate()
  return { op = "process_soundplate" }
end

-- ScrCmd_CasinoGame launches the card game natively: the source reads a
-- machine byte and a city byte (0 is one corner, 1 the other) and waits
-- for the launched application with no result. Both bytes cross into the
-- semantic node literally; a city the source never sends is unsupported,
-- never a distinct game mode.
function FieldServiceHandlers.voltorbFlip(ins)
  local machine = Operands.operandValue(ins.operands[1])
  local city = Operands.operandValue(ins.operands[2])
  if type(machine) ~= "number" or machine % 1 ~= 0 or machine < 0 or machine > 255 or (city ~= 0 and city ~= 1) then
    return unsupportedNode(ins, "ScrCmd_CasinoGame needs a literal machine byte and a city byte of 0 or 1")
  end
  return { op = "voltorb_flip", machine = machine, city = city }
end

function FieldServiceHandlers.overworldLeave(_)
  return { op = "overworld_leave" }
end

function FieldServiceHandlers.currentMapId(ins)
  return { op = "current_map_id", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.playerState(ins)
  return { op = "player_state", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.playerOnBikeCheck(ins)
  -- ScrCmd_PlayerOnBikeCheck result: the source comparison against the
  -- cycling avatar state becomes the semantic bike query writing 1 or 0
  -- in the same tick.
  return { op = "player_on_bike_check", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.playerOnBikeSet(ins)
  -- ScrCmd_PlayerOnBikeSet flag: TRUE mounts with the bike music, anything
  -- else dismounts back to the map's music.
  return { op = "player_on_bike_set", riding = Operands.operandValue(ins.operands[1]) == 1 }
end

function FieldServiceHandlers.bikeStateLock(ins)
  -- ScrCmd_SetBikeStateLock byte: TRUE locks the bike state, anything else
  -- clears the lock.
  return { op = "bike_state_lock", locked = Operands.operandValue(ins.operands[1]) == 1 }
end

function FieldServiceHandlers.createCameraTarget(ins)
  -- ScrCmd_CreateCameraTarget x, y: the source pins its invisible focus
  -- object on the tile and fixes the camera on it. The focus object
  -- itself never moves, so the semantic operation carries the tile the
  -- camera holds; focus height resolves against the bound map at run time.
  return {
    op = "camera_focus_set",
    fieldX = Operands.varRef(ins.operands[1]),
    fieldZ = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.removeCameraTarget(_)
  return { op = "camera_focus_clear" }
end

function FieldServiceHandlers.followerReleaseNextToPlayer(_)
  -- ScrCmd_FollowMonReleaseNextToPlayer carries no operands: with an
  -- active permitted follower it moves next to the player hidden until
  -- its first step, otherwise it is a same-tick no-op.
  return { op = "follower_release_next_to_player" }
end

function FieldServiceHandlers.timeOfDay(ins)
  return { op = "time_of_day", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.weekday(ins)
  return { op = "weekday", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.discardValue(ins)
  return { op = "discard_value", value = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.trainerCardStars(ins)
  return { op = "trainer_card_stars", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.propAnimationLoad(ins)
  local chunkX = Operands.operandValue(ins.operands[1])
  local chunkZ = Operands.operandValue(ins.operands[2])
  local localX = Operands.varRef(ins.operands[3])
  local localZ = Operands.varRef(ins.operands[4])
  assert(type(chunkX) == "number" and type(chunkZ) == "number", "prop animation chunks must be numeric")
  return {
    op = "prop_animation_load",
    fieldX = { value = "scaled_coordinate", coordinate = localX, chunkOffset = chunkX },
    fieldZ = { value = "scaled_coordinate", coordinate = localZ, chunkOffset = chunkZ },
    slot = Operands.operandValue(ins.operands[5]),
  }
end

function FieldServiceHandlers.propAnimationPlay(ins, direction)
  return { op = "prop_animation_play", slot = Operands.varRef(ins.operands[1]), direction = direction }
end

function FieldServiceHandlers.propAnimationPlayForward(ins)
  return FieldServiceHandlers.propAnimationPlay(ins, "forward")
end

function FieldServiceHandlers.propAnimationPlayReverse(ins)
  return FieldServiceHandlers.propAnimationPlay(ins, "reverse")
end

function FieldServiceHandlers.propAnimationWait(ins)
  return { op = "prop_animation_wait", slot = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.propAnimationUnload(ins)
  return { op = "prop_animation_unload", slot = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.pokemonCenterHeal(ins)
  return { op = "pokemon_center_heal", count = Operands.varRef(ins.operands[1]) }
end

-- Source money commands (scrcmd_money.c) move the one live profile wallet:
-- AddMoney and SubMoneyImmediate read a u32 amount, SubMoneyVar and
-- HasEnoughMoneyVar read their amount through ScriptGetVar, and both money
-- checks read their result pointer before the amount. ShowMoneyBox carries two
-- source tile coordinates, while hide and update carry no operand. Every
-- command returns in the same tick.
function FieldServiceHandlers.addMoney(ins)
  return { op = "money_change", action = "add", amount = Operands.operandValue(ins.operands[1]) }
end

function FieldServiceHandlers.subtractMoneyImmediate(ins)
  return { op = "money_change", action = "subtract", amount = Operands.operandValue(ins.operands[1]) }
end

function FieldServiceHandlers.subtractMoneyVar(ins)
  return { op = "money_change", action = "subtract", amount = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.hasEnoughMoneyImmediate(ins)
  return {
    op = "money_check",
    amount = Operands.operandValue(ins.operands[2]),
    result = Operands.varRef(ins.operands[1]),
  }
end

function FieldServiceHandlers.hasEnoughMoneyVar(ins)
  return {
    op = "money_check",
    amount = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[1]),
  }
end

function FieldServiceHandlers.showMoneyBox(ins)
  return {
    op = "money_box",
    action = "show",
    tileX = Operands.varRef(ins.operands[1]),
    tileY = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.hideMoneyBox()
  return { op = "money_box", action = "hide" }
end

function FieldServiceHandlers.updateMoneyBox()
  return { op = "money_box", action = "update" }
end

-- The source points window (src/overlay_22.c, src/field/script_menu.c):
-- ScrCmd_ShowPointsBox reads its type as a raw byte and its two tile
-- coordinates through ScriptGetVar, ScrCmd_UpdatePointsBox reads the type byte
-- again, and ScrCmd_HidePointsBox carries no operand. Every command returns in
-- the same tick.
function FieldServiceHandlers.showPointsBox(ins)
  return {
    op = "points_box",
    action = "show",
    valueType = Operands.operandValue(ins.operands[1]),
    tileX = Operands.varRef(ins.operands[2]),
    tileY = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.hidePointsBox()
  return { op = "points_box", action = "hide" }
end

function FieldServiceHandlers.updatePointsBox(ins)
  return { op = "points_box", action = "update", valueType = Operands.operandValue(ins.operands[1]) }
end

-- The source Battle Point commands (src/scrcmd_9.c): every amount is a
-- ScriptGetVar operand, the read and the compare write their result pointer,
-- and all four return in the same tick.
function FieldServiceHandlers.getBattlePoints(ins)
  return { op = "battle_points_read", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.giveBattlePoints(ins)
  return { op = "battle_points_change", action = "give", amount = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.takeBattlePoints(ins)
  return { op = "battle_points_change", action = "take", amount = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.checkBattlePoints(ins)
  return {
    op = "battle_points_check",
    amount = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

-- The Battle Tower record-milestone commands
-- (src/frontier_field_support.c): each reads one result pointer and
-- returns in the same tick; the streak counter and claim flags stay
-- with the frontier-records owner at runtime.
function FieldServiceHandlers.getBattleTowerRecordMilestone(ins)
  return { op = "battle_tower_milestone_read", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.claimBattleTowerRecordMilestone(ins)
  return { op = "battle_tower_milestone_claim", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_SetFlagUnk975 / ScrCmd_ClearFlagUnk975 take no operands: the
-- source sets or clears FLAG_UNK_975 and returns FALSE.
function FieldServiceHandlers.setFlagUnk975(_)
  return { op = "set_flag", flag = "FLAG_UNK_975" }
end

function FieldServiceHandlers.clearFlagUnk975(_)
  return { op = "clear_flag", flag = "FLAG_UNK_975" }
end

-- The saved Game Corner wallet (src/overlay_22.c): GetCoinAmount reads one
-- result pointer, GiveCoins/TakeCoins read a ScriptGetVar amount,
-- CheckCoinsImmediate reads its result pointer then a full u32 word,
-- CheckGiveCoins reads its result pointer then a ScriptGetVar amount,
-- TakeCoinsVar reads one amount pointer and CheckCoinsVar reads its result
-- pointer before the amount pointer. Every command returns in the same tick.
function FieldServiceHandlers.getCoinAmount(ins)
  return { op = "coin_read", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.giveCoins(ins)
  return { op = "coin_change", action = "give", amount = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.takeCoins(ins)
  return { op = "coin_change", action = "take", amount = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.takeCoinsVar(ins)
  return { op = "coin_change", action = "take", amount = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.checkCoinsImmediate(ins)
  return {
    op = "coin_check",
    action = "balance",
    amount = Operands.operandValue(ins.operands[2]),
    result = Operands.varRef(ins.operands[1]),
  }
end

function FieldServiceHandlers.checkGiveCoins(ins)
  return {
    op = "coin_check",
    action = "can_give",
    amount = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[1]),
  }
end

function FieldServiceHandlers.checkCoinsVar(ins)
  return {
    op = "coin_check",
    action = "balance",
    amount = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[1]),
  }
end

-- The Athlete Point wallet (src/overlay_22.c): both mutations read a
-- ScriptGetVar amount and the compare reads its result pointer before the
-- amount. The wallet is the Pokéathlon balance, not the Battle Point wallet,
-- so the nodes name it directly.
function FieldServiceHandlers.giveAthletePoints(ins)
  return { op = "athlete_points_change", action = "give", amount = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.takeAthletePoints(ins)
  return { op = "athlete_points_change", action = "take", amount = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.checkAthletePoints(ins)
  return {
    op = "athlete_points_check",
    amount = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[1]),
  }
end

-- The Mom bank (src/scrcmd_c.c, src/field/headbutt.c): BankTransaction reads
-- its mode halfword before the result pointer and blocks on the amount screen,
-- CheckBankBalance reads its result pointer then a u32 word, the savings window
-- shares the money box's two tile value operands, and BankOrWalletIsFull reads
-- its wallet selector halfword before the result pointer.
function FieldServiceHandlers.bankTransaction(ins)
  return {
    op = "bank_transaction",
    mode = Operands.operandValue(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.checkBankBalance(ins)
  return {
    op = "bank_balance_check",
    amount = Operands.operandValue(ins.operands[2]),
    result = Operands.varRef(ins.operands[1]),
  }
end

function FieldServiceHandlers.showSavingsBox(ins)
  return {
    op = "savings_box",
    action = "show",
    tileX = Operands.varRef(ins.operands[1]),
    tileY = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.hideSavingsBox()
  return { op = "savings_box", action = "hide" }
end

function FieldServiceHandlers.updateSavingsBox()
  return { op = "savings_box", action = "update" }
end

-- The safari family (src/scrcmd_c.c::ScrCmd_SafariZoneAction,
-- src/overlay_03/overlay_03_scrcmds.c): the zone action reads its
-- two source bytes (both legal actions lower; the host refuses the
-- unsupported guest set before any effect), the facing query writes
-- id then index, the removal reads the stored index from its
-- variable, the challenge reads its stage byte before the result
-- pointer, the linked check writes its result pointer, and the IGT
-- snapshot takes no operands.
function FieldServiceHandlers.safariZoneAction(ins)
  return {
    op = "safari_zone_action",
    action = Operands.operandValue(ins.operands[1]),
    areaSet = Operands.operandValue(ins.operands[2]),
  }
end

function FieldServiceHandlers.safariLinkedCheck(ins)
  return {
    op = "safari_linked_check",
    result = Operands.varRef(ins.operands[1]),
  }
end

-- ScrCmd_CountPCEmptySpace (src/scrcmd_c.c): one result pointer,
-- answered in the same tick from the live mon owner.
-- ScrCmd_LaunchSafariAreaCustomizer (src/overlay_03/overlay_03_scrcmds.c):
-- the bare blocking launch of the native area-arrangement application;
-- it carries no operands and no result.
function FieldServiceHandlers.launchSafariAreaCustomizer()
  return { op = "safari_area_customizer" }
end

-- ScrCmd_OpenAlphHiddenRoom (src/field/scrcmd_pokemon_misc.c): the blocking
-- hidden-room inscription display; its one operand byte is the authored
-- clue ID, carried as a numeric immediate (never a variable reference).
-- Only the four authored inscriptions lower: an unauthored byte refuses
-- here instead of failing at the runtime task, mirroring the puzzle.
function FieldServiceHandlers.openAlphHiddenRoom(ins)
  local clueId = Operands.operandValue(ins.operands[1])
  assert(
    type(clueId) == "number" and clueId % 1 == 0 and clueId >= 0 and clueId <= 3,
    "alph inscription lowers only its four authored clues"
  )
  return {
    op = "alph_inscription",
    clueId = clueId,
  }
end

-- ScrCmd_AlphPuzzle (src/field/scrcmd_pokemon_misc.c): the blocking
-- picture-puzzle application; its one operand byte is the authored
-- puzzle ID, carried as a numeric immediate (never a variable
-- reference). Only the four authored boards lower: the retail table
-- has no entry past them, so an unauthored byte refuses here instead
-- of indexing past the board set at runtime.
function FieldServiceHandlers.launchAlphPuzzle(ins)
  local puzzleId = Operands.operandValue(ins.operands[1])
  assert(
    type(puzzleId) == "number" and puzzleId % 1 == 0 and puzzleId >= 0 and puzzleId <= 3,
    "alph puzzle lowers only its four authored boards"
  )
  return { op = "alph_puzzle", puzzleId = puzzleId }
end

-- ScrCmd_StartSafariDecoration: the blocking arrangement application;
-- its result pointer receives the placed object identity, or the
-- absent identity on cancel.
function FieldServiceHandlers.launchSafariDecoration(ins)
  return {
    op = "safari_decoration",
    result = Operands.varRef(ins.operands[1]),
  }
end

-- ScrCmd_BufferSafariZoneObjectName: one buffer-slot byte and the
-- value operand naming the object whose localized name buffers.
function FieldServiceHandlers.bufferSafariObjectName(ins)
  return {
    op = "safari_object_name_buffer",
    buffer = Operands.operandValue(ins.operands[1]),
    objectId = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_CheckSafariObjectPlacement: one result pointer receiving
-- the native preflight code.
function FieldServiceHandlers.checkSafariObjectPlacement(ins)
  return {
    op = "safari_placement_check",
    result = Operands.varRef(ins.operands[1]),
  }
end

function FieldServiceHandlers.countPCEmptySpace(ins)
  return {
    op = "pc_empty_space",
    result = Operands.varRef(ins.operands[1]),
  }
end

function FieldServiceHandlers.getFacingSafariObject(ins)
  return {
    op = "safari_facing_object",
    resultId = Operands.varRef(ins.operands[1]),
    resultIndex = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.removeSafariObject(ins)
  return {
    op = "safari_remove_object",
    objectIndex = Operands.varRef(ins.operands[1]),
  }
end

function FieldServiceHandlers.checkSafariZoneChallengeCompleted(ins)
  return {
    op = "safari_challenge_check",
    stage = Operands.operandValue(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.updateSafariZoneIGT()
  return { op = "safari_igt_update" }
end

-- The bug-catching contest family (src/field/scrcmd_pokemon_misc.c::
-- ScrCmd_BugContestAction, ScrCmd_BufferBugContestWinner,
-- ScrCmd_JudgeBugContest, ScrCmd_BufferBugContestMonNick,
-- ScrCmd_BugContestGetTimeLeft, ScrCmd_IsBugContestantRegistered):
-- the action reads its byte and evaluated weekday, the winner and
-- time buffers read their literal slot bytes, judging writes its
-- three pointers in placement/prize/species order, the nickname
-- buffer reads its slot byte before its result pointer, and the
-- registration query reads its evaluated contestant identity before
-- its result pointer. All answer in the same tick.
function FieldServiceHandlers.bugContestAction(ins)
  return {
    op = "bug_contest_action",
    action = Operands.operandValue(ins.operands[1]),
    weekday = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.bugContestWinnerBuffer(ins)
  return {
    op = "bug_contest_winner_buffer",
    rank = Operands.operandValue(ins.operands[1]),
  }
end

function FieldServiceHandlers.bugContestJudge(ins)
  return {
    op = "bug_contest_judge",
    placement = Operands.varRef(ins.operands[1]),
    prize = Operands.varRef(ins.operands[2]),
    species = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.bugContestNicknameBuffer(ins)
  return {
    op = "bug_contest_nickname_buffer",
    buffer = Operands.operandValue(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.bugContestTimeBuffer(ins)
  return {
    op = "bug_contest_time_buffer",
    buffer = Operands.operandValue(ins.operands[1]),
  }
end

function FieldServiceHandlers.bugContestRegistered(ins)
  return {
    op = "bug_contest_registered",
    npcId = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

-- The Fashion Case inventory family (src/scrcmd_c.c::ScrCmd_GiveAccessory,
-- ScrCmd_CanGiveAccessory, ScrCmd_HasAccessoryCount,
-- ScrCmd_GiveContestBackground, ScrCmd_HasWallpaper): accessory ids,
-- quantities and contest-background ids are read through ScriptGetVar,
-- and the three query commands write their evaluated result pointer in the
-- same tick.
function FieldServiceHandlers.giveAccessory(ins)
  return {
    op = "give_accessory",
    accessory = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.canGiveAccessory(ins)
  return {
    op = "can_give_accessory",
    accessory = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.hasAccessoryCount(ins)
  return {
    op = "has_accessory_count",
    accessory = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.giveContestBackground(ins)
  return { op = "give_contest_background", background = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.hasWallpaper(ins)
  return {
    op = "has_wallpaper",
    background = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.bufferFashionName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "fashion_name", value = Operands.varRef(ins.operands[2]) },
  }
end

function FieldServiceHandlers.bufferFashionNameIndef(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "fashion_name_indefinite", value = Operands.varRef(ins.operands[2]) },
  }
end

function FieldServiceHandlers.bufferBackgroundName(ins)
  return {
    steps = {
      {
        op = "buffer_text",
        slot = Operands.operandValue(ins.operands[1]),
        value = { text = "background_name", value = Operands.varRef(ins.operands[2]) },
      },
      { op = "yield_tick" },
    },
  }
end

function FieldServiceHandlers.takeFashionAccessory(ins)
  return {
    op = "take_fashion_accessory",
    accessory = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.getRandomGivableAccessory(ins)
  return { op = "get_random_givable_accessory", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.checkGiftAccessoriesFull(ins)
  return { op = "check_gift_accessories_full", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.getRandomGiftAccessory(ins)
  return { op = "get_random_gift_accessory", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.checkHasAllBackdrops(ins)
  return { op = "check_has_all_backdrops", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.getRandomMissingBackdrop(ins)
  return { op = "get_random_missing_backdrop", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.bankOrWalletIsFull(ins)
  return {
    op = "bank_overflow_check",
    action = Operands.operandValue(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

-- The specialty-NPC family. ScrCmd_SizeRecordCompare/SizeRecordUpdate and
-- BufferMonSize/BufferRecordSize read their party slot, format-field values and
-- species identity through ScriptGetVar (src/scrcmd_size_record.c);
-- MonHasRibbon reads its result pointer before the slot and ribbon identity,
-- while BufferRibbonName reads its format-field byte before the identity
-- (src/scrcmd_party.c, src/scrcmd_strbuf.c); the stat judge writes three
-- pointers after its slot and BufferStatName reads a byte before its stat id
-- (src/field/scrcmd_pokemon_misc.c, src/scrcmd_strbuf.c).
function FieldServiceHandlers.sizeRecordCompare(ins)
  return {
    op = "size_record_compare",
    result = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.sizeRecordUpdate(ins)
  return { op = "size_record_update", slot = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.bufferMonSize(ins)
  return {
    op = "buffer_mon_size",
    wholeBuffer = Operands.varRef(ins.operands[1]),
    fractionBuffer = Operands.varRef(ins.operands[2]),
    slot = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.bufferRecordSize(ins)
  return {
    op = "buffer_record_size",
    wholeBuffer = Operands.varRef(ins.operands[1]),
    fractionBuffer = Operands.varRef(ins.operands[2]),
    species = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.monHasRibbon(ins)
  return {
    op = "mon_has_ribbon",
    result = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
    ribbon = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.bufferRibbonName(ins)
  local buffer = Operands.operandValue(ins.operands[1])
  assert(type(buffer) == "number", "a ribbon-name buffer names its source format field")
  return { op = "buffer_ribbon_name", buffer = buffer, ribbon = Operands.varRef(ins.operands[2]) }
end

function FieldServiceHandlers.evTotal(ins)
  return {
    op = "ev_total",
    result = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_KenyaCheck reads its result pointer, the party slot, and then a raw
-- byte selecting the exact Mail comparison.
function FieldServiceHandlers.kenyaCheck(ins)
  local exact = Operands.operandValue(ins.operands[3])
  assert(type(exact) == "number", "the Kenya check names its exact-Mail selector byte")
  return {
    op = "kenya_check",
    result = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
    exact = exact,
  }
end

function FieldServiceHandlers.kenyaCheckPartyOrMailbox(ins)
  return { op = "kenya_check_party", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.statJudge(ins)
  return {
    op = "stat_judge",
    slot = Operands.varRef(ins.operands[1]),
    total = Operands.varRef(ins.operands[2]),
    message = Operands.varRef(ins.operands[3]),
    highest = Operands.varRef(ins.operands[4]),
  }
end

function FieldServiceHandlers.bufferStatName(ins)
  local buffer = Operands.operandValue(ins.operands[1])
  assert(type(buffer) == "number", "a stat-name buffer names its source format field")
  return { op = "buffer_stat_name", buffer = buffer, stat = Operands.varRef(ins.operands[2]) }
end

function FieldServiceHandlers.bufferTypeName(ins)
  local buffer = Operands.operandValue(ins.operands[1])
  assert(type(buffer) == "number", "a type-name buffer names its source format field")
  return { op = "buffer_type_name", buffer = buffer, type = Operands.varRef(ins.operands[2]) }
end

-- ScrCmd_PlayerHasSpecies reads its result pointer before the species identity
-- (src/scrcmd_party.c).
function FieldServiceHandlers.playerHasSpecies(ins)
  return {
    op = "player_has_species",
    result = Operands.varRef(ins.operands[1]),
    species = Operands.varRef(ins.operands[2]),
  }
end

-- The fossil revival queries (src/scrcmd_fossils.c): CountFossils reads its
-- result pointer, GetFossilPokemon reads that pointer then the fossil identity,
-- and GetFossilMinimumAmount reads the offered fossil's two output pointers
-- before the needed amount.
function FieldServiceHandlers.countFossils(ins)
  return { op = "count_fossils", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.getFossilPokemon(ins)
  return {
    op = "fossil_species",
    result = Operands.varRef(ins.operands[1]),
    item = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.getFossilMinimumAmount(ins)
  return {
    op = "fossil_minimum_amount",
    item = Operands.varRef(ins.operands[1]),
    index = Operands.varRef(ins.operands[2]),
    amount = Operands.varRef(ins.operands[3]),
  }
end

function FieldServiceHandlers.hiddenPowerType(ins)
  return {
    op = "hidden_power_type",
    slot = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

-- The source lottery family (src/scrcmd_lottery.c). LotoIDGet writes the saved
-- identity into one result variable, LotoIDSearch names its three result
-- pointers before reading its lottery identity through ScriptGetVar, LotoIDSet
-- takes no operand, and GetVar4041 writes the shared daily variable
-- (src/scrcmd_c.c).
function FieldServiceHandlers.lotoIdGet(ins)
  return { op = "loto_id_get", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.lotoIdSearch(ins)
  return {
    op = "loto_id_search",
    position = Operands.varRef(ins.operands[1]),
    count = Operands.varRef(ins.operands[2]),
    kind = Operands.varRef(ins.operands[3]),
    id = Operands.varRef(ins.operands[4]),
  }
end

function FieldServiceHandlers.lotoIdSet()
  return { op = "loto_id_set" }
end

function FieldServiceHandlers.getVar4041(ins)
  return { op = "get_var_4041", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_BufferIntEx reads its format slot and source printing mode/maxDigits
-- bytes immediately and the number through ScriptGetVar (src/scrcmd_strbuf.c).
-- src/scrcmd_strbuf.c::ScrCmd_BufferIntEx gives left align the number's own
-- digit count and ignores maxDigits, while right align and leading zeros use
-- maxDigits as the fixed width (src/message_format.c::BufferIntegerAsString,
-- src/pm_string.c::String16_FormatInteger).
function FieldServiceHandlers.bufferIntEx(ins)
  local slot = Operands.operandValue(ins.operands[1])
  local descriptor = { text = "integer", value = Operands.varRef(ins.operands[2]) }
  local mode = Operands.operandValue(ins.operands[3])
  if mode == 1 then
    descriptor.width = Operands.operandValue(ins.operands[4])
    descriptor.pad = "space"
  elseif mode == 2 then
    descriptor.width = Operands.operandValue(ins.operands[4])
    descriptor.pad = "zero"
  elseif mode ~= 0 then
    Errors.raise("SCRIPT_SCHEMA_INVALID", "unknown integer printing mode", {
      sourceOffset = ins.offset,
      opcode = ins.opcode,
      mode = mode,
    })
  end
  return { op = "buffer_text", slot = slot, value = descriptor }
end

-- ScrCmd_BufferBoxMonNick reads its format field as a raw byte and the boxed
-- mon slot through ScriptGetVar (src/scrcmd_strbuf.c).
function FieldServiceHandlers.bufferBoxMonNick(ins)
  local slot = Operands.operandValue(ins.operands[1])
  assert(type(slot) == "number", "a boxed-mon nickname buffer names its source format field")
  return {
    op = "buffer_text",
    slot = slot,
    value = { text = "box_mon_nickname", boxSlot = Operands.varRef(ins.operands[2]) },
  }
end

function FieldServiceHandlers.martOpen(kind, selector)
  local step = { op = "mart_open", kind = kind }
  if selector ~= nil then
    step.selector = selector
  end
  return step
end

function FieldServiceHandlers.martSpecial(ins)
  return FieldServiceHandlers.martOpen("special", Operands.varRef(ins.operands[1]))
end

function FieldServiceHandlers.martDecoration(ins)
  return FieldServiceHandlers.martOpen("decoration", Operands.varRef(ins.operands[1]))
end

function FieldServiceHandlers.martSeal(ins)
  return FieldServiceHandlers.martOpen("seal", Operands.varRef(ins.operands[1]))
end

function FieldServiceHandlers.martAthlete()
  return FieldServiceHandlers.martOpen("athlete")
end

function FieldServiceHandlers.martDataCards()
  return FieldServiceHandlers.martOpen("data_cards")
end

function FieldServiceHandlers.martSell()
  return FieldServiceHandlers.martOpen("sell")
end

function FieldServiceHandlers.martBuy(ins)
  -- The source halfword is consumed but does not select stock.
  assert(ins.operands[1] ~= nil, "MartBuy consumes its source operand")
  return FieldServiceHandlers.martOpen("standard")
end

-- ScrCmd_MysteryGift (489) source variants (scrcmd_mystery_gift.c): the
-- session framing and the waiting-gift query are executable, while the
-- delivery variants need the Mystery Gift distribution system this product
-- does not have. BEGIN/END open and close the queued-gift buffer, which
-- stays empty, so they erase; HAS_GIFT writes through its own operation.
local MYSTERY_GIFT_BEGIN, MYSTERY_GIFT_HAS_GIFT, MYSTERY_GIFT_END = 0, 1, 7

function FieldServiceHandlers.mysteryGift(ins)
  local variant = Operands.operandValue(ins.operands[1])
  if variant == MYSTERY_GIFT_BEGIN or variant == MYSTERY_GIFT_END then
    return { op = "noop" }
  end
  if variant == MYSTERY_GIFT_HAS_GIFT then
    return { op = "mystery_gift_has_gift", result = Operands.varRef(ins.operands[2]) }
  end
  local arguments = {}
  for index, operand in ipairs(ins.operands) do
    arguments[index] = Operands.operandValue(operand)
  end
  return {
    op = "unsupported",
    command = ins.opcode,
    originalName = "ScrCmd_MysteryGift",
    arguments = arguments,
    sourceOffset = ins.offset,
    reason = "unimplemented part (mystery_gift): Mystery Gift delivery needs its distribution system",
  }
end

function FieldServiceHandlers.martAthleteAvailable(ins)
  return { op = "mart_query", kind = "athlete_available", result = Operands.varRef(ins.operands[1]) }
end

function FieldServiceHandlers.martCardPrefix(ins)
  return { op = "mart_query", kind = "card_prefix", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_MultichoiceSetAnchorRight reads one immediate selector and mutates the
-- pending foreground menu builder; the source command returns TRUE, so the
-- caller waits a source phase before the window is executed.
function FieldServiceHandlers.multichoiceSetAnchorRight(ins)
  return { op = "menu_anchor_right", enabled = Operands.operandValue(ins.operands[1]) ~= 0 }
end

-- ScrCmd_ChangeObjectMovement reads the object id through ScriptGetVar and the
-- movement selector as an immediate halfword, then reinitializes the object's
-- own movement. An object the current map does not carry is the source's
-- intentional no-op, which the runtime keeps distinct from SetObjectMovementType.
function FieldServiceHandlers.changeObjectMovement(ins)
  return {
    op = "set_object_movement_type",
    actor = Operands.actorRef(ins.operands[1]),
    movementType = Operands.movementType(ins),
    changeMovement = true,
  }
end

-- ScrCmd_SetObjectFacingAndUpdateDraw reads both operands through ScriptGetVar.
-- The actor manager's facing is the orientation its draw path samples every
-- frame, so the facing write is also the source command's immediate draw
-- refresh; no separate draw request exists. This is the live-object
-- operation, distinct from the event-default writer: it requires an active
-- object and never stages a future default.
function FieldServiceHandlers.setObjectFacingAndUpdateDraw(ins)
  return {
    op = "set_object_facing",
    actor = Operands.actorRef(ins.operands[1]),
    direction = Operands.directionRef(ins.operands[2]),
  }
end

-- ScrCmd_SetDynamicWarp reads map, warp, x, y and direction through
-- ScriptGetVar into the saved LocalFieldData destination.
function FieldServiceHandlers.setDynamicWarp(ins)
  return {
    op = "set_dynamic_warp",
    map = Operands.varRef(ins.operands[1]),
    warpId = Operands.varRef(ins.operands[2]),
    fieldX = Operands.varRef(ins.operands[3]),
    fieldZ = Operands.varRef(ins.operands[4]),
    direction = Operands.directionRef(ins.operands[5]),
  }
end

-- ScrCmd_GetDynamicWarpFloorNo answers the saved destination's source floor.
function FieldServiceHandlers.getDynamicWarpFloorNo(ins)
  return { op = "get_dynamic_warp_floor", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_MoveWarp relocates one warp event of the current map.
function FieldServiceHandlers.moveWarp(ins)
  return {
    op = "move_warp_event",
    warpId = Operands.varRef(ins.operands[1]),
    fieldX = Operands.varRef(ins.operands[2]),
    fieldZ = Operands.varRef(ins.operands[3]),
  }
end

-- ScrCmd_ElevatorCurFloorBox reads the tile placement as bytes and the floor as
-- a script variable; the result operand is the variable pointer the window's
-- lifetime observes, not a value the command writes.
function FieldServiceHandlers.elevatorCurFloorBox(ins)
  return {
    op = "floor_window_show",
    tileX = Operands.operandValue(ins.operands[1]),
    tileY = Operands.operandValue(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
    floor = Operands.varRef(ins.operands[4]),
  }
end

function FieldServiceHandlers.elevatorAnim(ins)
  return {
    op = "elevator_anim",
    direction = Operands.varRef(ins.operands[1]),
    length = Operands.varRef(ins.operands[2]),
  }
end

function FieldServiceHandlers.getCurrentHour(ins)
  return { op = "field_clock_hour", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_ScriptOverlayCmd only loads or unloads Nintendo DS overlays: the
-- command has no gameplay effect in this port, where the generated runtime
-- already carries those providers. Both the load and the unload action, and a
-- selector outside the source overlay table, lower to the same inert same-tick
-- step with the original source instruction in its provenance.
function FieldServiceHandlers.scriptOverlayCmd(_)
  return { op = "noop" }
end

return FieldServiceHandlers
