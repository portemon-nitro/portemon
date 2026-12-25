-- Script lowering handlers for field interactions and actor/UI operations.
local Operands = require("romdump.src.digest.script.lowering.Operands")
local FieldServiceHandlers = require("romdump.src.digest.script.lowering.FieldServiceHandlers")
local BattleHandlers = require("romdump.src.digest.script.lowering.BattleHandlers")
local MovementDecoder = require("romdump.src.digest.script.MovementDecoder")
local SignpostCommands = require("romdump.src.catalog.hgss.signpost_commands")
local PlayerAvatar = require("romdump.src.catalog.hgss.player_avatar")
local Errors = require("libs.errors.src.Errors")
local HgssObjectMovement = require("romdump.src.digest.field.HgssObjectMovement")
local FieldMoveSources = require("romdump.src.config.FieldMoveSources")

-- Field-only message-symbol normalization; actor references and directions
-- come from the shared source-operand leaf.
local actorRef = Operands.actorRef
local directionRef = Operands.directionRef

local function messageRef(symbol)
  if type(symbol) ~= "string" then
    return symbol
  end
  local bank, index = symbol:match("^msg_(%d+)_%w+_(%d+)$")
  if bank == nil then
    return symbol
  end
  return string.format("msg.hgss.%04d.%05d", tonumber(bank), tonumber(index))
end

local function movementFor(movementLabel, memberIr, _)
  local offset = tonumber(movementLabel:sub(2), 16)
  local block = memberIr.movements[offset]
  if block == nil then
    return { { action = "unsupported", code = 0, count = 0, originalName = movementLabel } },
      false,
      { code = 0, originalName = movementLabel, reason = "movement block not found" }
  end
  local actions = {}
  local unsupported = nil
  for _, action in ipairs(block.actions) do
    local decoded, err = MovementDecoder.decode(action)
    if err ~= nil then
      if unsupported == nil then
        unsupported = err
      end
      actions[#actions + 1] = {
        action = "unsupported",
        code = action.movementCode or 0,
        count = action.count,
        originalName = action.name,
      }
    else
      assert(decoded ~= nil)
      for _, step in ipairs(decoded) do
        actions[#actions + 1] = step
      end
    end
  end
  return actions, unsupported == nil, unsupported
end

local function nonNpcMessage(ins)
  return {
    op = "message",
    message = messageRef(Operands.operandValue(ins.operands[1])),
    waitForPrint = false,
  }
end

local function npcMessage(ins)
  return { op = "npc_msg", message = messageRef(Operands.operandValue(ins.operands[1])) }
end

local function variableMessageReference(ins, memberIr)
  assert(memberIr.messageBank ~= nil, "variable message requires a script message bank")
  return {
    message = "external",
    bank = memberIr.messageBank,
    id = Operands.varRef(ins.operands[1]),
  }
end

local function nonNpcMessageVar(ins, memberIr)
  return {
    op = "message",
    message = variableMessageReference(ins, memberIr),
    waitForPrint = false,
  }
end

local function npcMessageVar(ins, memberIr)
  return { op = "npc_msg_var", message = variableMessageReference(ins, memberIr) }
end

local function waitInput()
  return { op = "wait_input", buttons = { "a", "b" } }
end

local function waitInputTurn()
  return { op = "wait_input", buttons = { "a", "b" }, allowDpad = true, turnPlayerOnDpad = true }
end

local function waitInputNoTurn()
  return { op = "wait_input", buttons = { "a", "b" }, allowDpad = true, turnPlayerOnDpad = false }
end

local function openMessage()
  return { op = "open_message" }
end

local function closeMessage()
  return "unfolded"
end -- consumed by the say fold

local function holdMessage()
  return { op = "hold_message" }
end

local function directionSignpost(ins, memberIr)
  -- DirectionSignpost message, type, map: the source handler never reads
  -- or writes the final operand (audited unused), so it is erased here —
  -- the raw decoded instruction operands keep it for source auditing, the
  -- semantic node does not. The message id is a direct index into the
  -- member's message bank (the decoder does not bank-resolve 55); the
  -- runtime resolves it.
  assert(memberIr.messageBank ~= nil, "direction signpost requires a script message bank")
  return {
    op = "signpost_direction",
    message = { message = "external", bank = memberIr.messageBank, id = Operands.operandValue(ins.operands[1]) },
    sourceAppearance = {
      game = "hgss",
      type = Operands.operandValue(ins.operands[2]),
      map = Operands.operandValue(ins.operands[3]),
    },
  }
end

local function setSignpostMap(ins)
  -- SetSignpostMap type, map: writes the source appearance and queues
  -- SHOW without executing it (the field signpost update runs it later).
  return {
    op = "signpost_set",
    sourceAppearance = {
      game = "hgss",
      type = Operands.operandValue(ins.operands[1]),
      map = Operands.operandValue(ins.operands[2]),
    },
  }
end

local function setSignpostAction(ins)
  -- SetSignpostAction command: the raw MAPSIGNCOMMAND_* code 0..4 lowers
  -- to the semantic command enum (nop/show/wipe_out/wipe_in/hide). An
  -- unknown code is malformed source and never defaults to nop.
  local raw = Operands.operandValue(ins.operands[1])
  local command = SignpostCommands.semanticName(raw)
  assert(command ~= nil, "unknown signpost command code " .. tostring(raw))
  return { op = "signpost_command", command = command }
end

local function waitSignpostAction()
  -- WaitSignpostAction: blocks until the command returns to nop; the
  -- runtime wait task polls the signpost host's command.
  return { op = "wait_signpost_action" }
end

local function trainerTipsPrint(ins, memberIr)
  -- TrainerTips message, resultVar: prints into the existing signpost
  -- window at the player's text speed. The message id is a direct index
  -- into the member's message bank (the decoder does not bank-resolve
  -- 59); the runtime resolves it. The result var rides the task result.
  assert(memberIr.messageBank ~= nil, "trainer tips requires a script message bank")
  return {
    op = "trainer_tips_print",
    message = { message = "external", bank = memberIr.messageBank, id = Operands.operandValue(ins.operands[1]) },
    result = Operands.varRef(ins.operands[2]),
  }
end

local function waitSignpost(ins)
  -- WaitSignpost resultVar: waits for A/B/directional dismissal of the
  -- presented signpost window; the result var rides the task result.
  return {
    op = "wait_signpost",
    result = Operands.varRef(ins.operands[1]),
  }
end

local function requestStartMenu()
  -- ScrCmd_ReopenStartMenuOnEnd (std_signpost's hide-branch tail): no operands; installs
  -- the Start Menu reopen end callback and returns FALSE, ending the
  -- script context. The runtime request_start_menu handler routes the
  -- reopen request through the startMenuReopen service and stops.
  return { op = "request_start_menu" }
end

local function askYesNo(ins)
  return { op = "ask_yes_no", result = Operands.varRef(ins.operands[1] or 0) }
end

local function applyMovement(ins, memberIr, provenance)
  local movementLabel = Operands.operandValue(ins.operands[2])
  local actions, complete, unsupported = movementFor(movementLabel, memberIr, provenance)
  return {
    op = "apply_movement",
    actor = actorRef(ins.operands[1]),
    movement = actions,
    movementComplete = complete,
    movementUnsupported = unsupported,
  }
end

local function waitMovement()
  return { op = "wait_movement" }
end

local function lockAll()
  return { op = "lock_all" }
end

local function releaseAll()
  return { op = "release_all" }
end

local function lockActor(ins)
  return { op = "lock_actor", actor = actorRef(ins.operands[1]) }
end

local function releaseActor(ins)
  return { op = "release_actor", actor = actorRef(ins.operands[1]) }
end

local function showObject(ins)
  return { op = "show_object", actor = actorRef(ins.operands[1]) }
end

local function hideObject(ins)
  return { op = "hide_object", actor = actorRef(ins.operands[1]) }
end

local function facePlayer()
  return { op = "face_player" }
end

local function getPlayerCoords(ins)
  return {
    op = "get_player_coords",
    x = Operands.varRef(ins.operands[1]),
    z = Operands.varRef(ins.operands[2]),
  }
end

local function getObjectCoords(ins)
  return {
    op = "get_object_coords",
    actor = actorRef(ins.operands[1]),
    x = Operands.varRef(ins.operands[2]),
    z = Operands.varRef(ins.operands[3]),
  }
end

local function getObjectFacing(ins)
  return {
    op = "get_object_facing",
    actor = actorRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function genderedMessage(ins)
  return {
    op = "npc_msg",
    message = {
      text = "gendered_message",
      male = messageRef(Operands.operandValue(ins.operands[1])),
      female = messageRef(Operands.operandValue(ins.operands[2])),
    },
  }
end

local function yieldFollowerCheck()
  -- ScrCmd_FollowMonResetMovement resets the follower trail state
  -- and yields one scheduler tick (the source TRUE return). The runtime
  -- owns both the reset and the yield so the verifier sees one
  -- yield-boundary node for the yield-classified instruction.
  return { op = "follower_reset_movement" }
end

-- ScrCmd_SetAvatarBits (188): fully supported masks queue one semantic
-- transition per set source bit in fixed source bit order, then yield one
-- script update exactly like the source TRUE return. Bit 15 has no transition
-- handler and selects nothing; bit 3 has an unmodeled movement side effect
-- and makes the whole source instruction unsupported. The raw mask never
-- survives into the generated graph. The mask validates as a u16 producer
-- invariant with no clamping.
local function setAvatarBits(ins)
  local mask = Operands.operandValue(ins.operands[1])
  local transitions, unsupportedBits = PlayerAvatar.transitionsForMask(mask)
  if #unsupportedBits > 0 then
    return {
      op = "unsupported",
      command = 188,
      originalName = "ScrCmd_SetAvatarBits",
      arguments = { mask },
      sourceOffset = ins.offset,
      reason = "PLAYER_TRANSITION_x0008 has an unmodeled movement side effect",
    }
  end
  local steps = {}
  for _, transition in ipairs(transitions) do
    steps[#steps + 1] = { op = "queue_avatar_transition", transition = transition }
  end
  steps[#steps + 1] = { op = "yield_tick" }
  return { steps = steps }
end

-- ScrCmd_UpdateAvatarState (189): applies the pending transition set in
-- source order and continues in the same script tick (the source FALSE
-- return); never a yield or a block.
local function updateAvatarState(_)
  return { op = "apply_avatar_transitions" }
end

-- Follower lowering. Every operation below routes to the one field
-- following controller through the injected collaborator; the node op
-- already names the behavior, so the runtime never switches on opcodes.
-- Opcode 604 selects one of the three persistent follower map-object
-- movement modes; raw selectors never reach the generated boundary.
local function followerPartnerState(ins)
  -- ScrCmd_FollowMonIsLarge writes the partner-state query into its result variable.
  return { op = "follower_partner_state", result = Operands.varRef(ins.operands[1]) }
end

local function followerFacePlayer()
  return { op = "follower_face_player" }
end

local function followerSetPaused(ins)
  -- ScrCmd_ToggleFollowingPokemonMovement carries 0 (resume) or 1 (pause);
  -- the value rides through so scripts driving it from a variable keep
  -- working.
  return { op = "follower_set_paused", paused = Operands.varRef(ins.operands[1]) }
end

local function followerWait()
  return { op = "follower_wait" }
end

local FOLLOWER_MOVEMENT_TYPES = {
  follow_player = true,
  follow_transition_a = true,
  follow_transition_b = true,
}

local function followerSetMovementType(ins)
  -- ScrCmd_FollowingPokemonMovement carries a persistent map-object movement
  -- selector (the source clears the controller and sets
  -- the movement directly, never a movement-script command). Normalize
  -- through the shared object-movement table and keep only the three
  -- follower modes; anything else is attributed unsupported source.
  local raw = Operands.operandValue(ins.operands[1])
  local ok, movementType = pcall(HgssObjectMovement.semanticType, raw)
  if ok and FOLLOWER_MOVEMENT_TYPES[movementType] then
    return { op = "follower_set_movement_type", movementType = movementType }
  end
  return {
    op = "unsupported",
    command = 604,
    arguments = { raw },
    sourceOffset = ins.offset,
    reason = "ScrCmd_FollowingPokemonMovement selector is not a follower movement mode",
  }
end

local function followerReposition(ins)
  -- The player-relative partner placement carries two bytes: the first
  -- selects the tile offset around the player (0 north, 1 south, 2 west,
  -- 3 east, anything else the player tile itself) and the second faces the
  -- partner. Both ride through for the controller's direct placement on the
  -- same tick.
  return {
    op = "follower_reposition",
    a = Operands.operandValue(ins.operands[1]),
    b = Operands.operandValue(ins.operands[2]),
  }
end

local function followerIsEventTrigger(ins)
  -- ScrCmd_FollowerPokeIsEventTrigger carries its kind, a trigger parameter,
  -- and the result variable (corpus kinds 1/2 with two variable operands).
  return {
    op = "follower_is_event_trigger",
    kind = Operands.operandValue(ins.operands[1]),
    param = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
  }
end

local function followerInteract(_)
  return { op = "follower_interact" }
end

local function followerIsActive(ins)
  -- ScrCmd_FollowMonIsActive writes the live active-state query into its result variable.
  return { op = "follower_is_active", result = Operands.varRef(ins.operands[1]) }
end

local function followerTransition()
  -- The follower transition carries no operands. It starts one transient
  -- visual through the transition owner and continues in the same tick; the
  -- field fixed tick advances the visual afterwards.
  return { op = "follower_transition" }
end

local function followerRecall()
  -- ScrCmd_FollowMonRecall starts the recall task and blocks until
  -- it settles (the source TRUE return yields while the TaskManager child
  -- runs; FALSE continues when there is nothing to do). The blocking
  -- task owns the visible-follower choreography.
  return { op = "follower_recall" }
end

local function placeStarterBalls()
  return { op = "place_starter_balls" }
end

local function setSpecialSpawn(ins)
  return {
    op = "set_special_spawn",
    map = Operands.varRef(ins.operands[1]),
    fieldX = Operands.varRef(ins.operands[2]),
    fieldZ = Operands.varRef(ins.operands[3]),
    warpId = -1,
    direction = "south",
  }
end

local function badgeKey(ins, position)
  local index = Operands.operandValue(ins.operands[position])
  local key = FieldMoveSources.badgeKeyForIndex(index)
  assert(key ~= nil, "badge command carries an unknown source badge index")
  return key
end

local function checkBadge(ins)
  -- ScrCmd_CheckBadge badge, result: the source comparison becomes the
  -- semantic badge check writing 1 or 0 in the same tick.
  return {
    op = "check_badge",
    badge = badgeKey(ins, 1),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function awardBadge(ins)
  -- ScrCmd_GiveBadge badge: idempotent durable award, no result.
  return { op = "award_badge", badge = badgeKey(ins, 1) }
end

local function countBadges(ins)
  -- ScrCmd_CountBadges result: the exact owned count.
  return { op = "count_badges", result = Operands.varRef(ins.operands[1]) }
end

local function awardRunningShoes()
  -- ScrCmd_GiveRunningShoes: idempotent durable gift, no operands or result.
  return { op = "award_running_shoes" }
end

local function checkRunningShoes(ins)
  -- ScrCmd_CheckRunningShoes result: 1 or 0 from the player's shoes flag.
  return { op = "check_running_shoes", result = Operands.varRef(ins.operands[1]) }
end

local function setFriendSprite(ins)
  return { op = "set_var", variable = Operands.varRef(ins.operands[1]), value = { value = "friend_sprite_value" } }
end

local function warp(ins)
  -- Warp map, warp, x, z, dir: every operand is read through ScriptGetVar, so
  -- coordinates and direction may be variables and a literal direction code
  -- normalizes to the cardinal direction it names.
  return {
    op = "warp",
    map = Operands.varRef(ins.operands[1]),
    warp = Operands.varRef(ins.operands[2]),
    fieldX = Operands.varRef(ins.operands[3]),
    fieldZ = Operands.varRef(ins.operands[4]),
    facing = directionRef(ins.operands[5]),
  }
end

local function bufferPlayerName(ins)
  return { op = "buffer_text", slot = Operands.operandValue(ins.operands[1]), value = { text = "player_name" } }
end

local function bufferRivalName(ins)
  return { op = "buffer_text", slot = Operands.operandValue(ins.operands[1]), value = { text = "rival_name" } }
end

local function bufferFriendName(ins)
  return { op = "buffer_text", slot = Operands.operandValue(ins.operands[1]), value = { text = "friend_name" } }
end

local function bufferPartySpeciesName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "party_species_name", position = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferItemName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "item_name", value = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferPocketName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "pocket_name", value = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferTmhmMoveName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "tmhm_move_name", value = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferBerryName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = {
      text = "berry_name",
      item = Operands.varRef(ins.operands[2]),
      quantity = Operands.varRef(ins.operands[3]),
    },
  }
end

local function bufferItemNameIndef(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "item_name_indefinite", value = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferItemNamePlural(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "item_name_plural", value = Operands.varRef(ins.operands[2]) },
  }
end

-- Bag and item lowering. Every handler converts source operands to semantic
-- DSL values: item and quantity ride value-or-variable references (the
-- source reads them through ScriptGetVar), native identities ride through
-- as scalars for the service to resolve once through the catalog, and the
-- result pointer rides the trailing output variable reference. Source
-- timing stays immediate: every node below is a same-tick operation. No
-- handler lowers a boolean into a branch; the runtime writes the numeric
-- source result, and no runtime branch switches on the source opcode
-- afterwards.
local function giveItem(ins)
  return {
    op = "bag_add_item",
    item = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
  }
end

local function takeItem(ins)
  return {
    op = "bag_take_item",
    item = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
  }
end

local function hasSpaceForItem(ins)
  return {
    op = "bag_has_space",
    item = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
  }
end

local function hasItem(ins)
  return {
    op = "bag_has_item",
    item = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
  }
end

local function itemIsTmhm(ins)
  return {
    op = "item_is_tmhm",
    item = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function getItemPocket(ins)
  return {
    op = "item_get_pocket",
    item = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function getItemQuantity(ins)
  return {
    op = "bag_get_quantity",
    item = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function apricornTreeAnim(ins)
  return { op = "apricorn_tree_anim", result = Operands.varRef(ins.operands[1]) }
end

local function apricornTreeColor(ins)
  return { op = "apricorn_tree_color", result = Operands.varRef(ins.operands[1]) }
end

local function kurtApricornQuantity(ins)
  return { op = "apricorn_kurt_quantity", result = Operands.varRef(ins.operands[1]) }
end

local function kurtApricornClear(_)
  return { op = "apricorn_kurt_clear" }
end

local function kurtApricornBall(ins)
  return { op = "apricorn_kurt_ball", result = Operands.varRef(ins.operands[1]) }
end

local function totalApricornCount(ins)
  return { op = "apricorn_total", result = Operands.varRef(ins.operands[1]) }
end

local function kurtApricornBoxSelect(_)
  return { op = "apricorn_box_select" }
end

-- ScrCmd_AddSpecialGameStat (515) names one score event from the source's
-- 40-entry sScoreMods table (src/game_stats.c) and credits it in the same
-- tick (GameStats_AddScore). The weight and the ceiling stay in the live
-- GameStats owner, so the translator emits the source event index unchanged
-- and never an amount; an index outside that table is not a source event.
local function addSpecialGameStat(ins)
  local event = Operands.operandValue(ins.operands[1])
  if type(event) == "number" and event >= 0 and event < 40 then
    return { op = "game_score_event", event = event }
  end
  return {
    op = "unsupported",
    command = ins.opcode,
    originalName = "ScrCmd_AddSpecialGameStat",
    arguments = { event },
    sourceOffset = ins.offset,
    reason = "special game-stat event is outside the source score table",
  }
end

local function giveApricornFromTree(ins)
  return {
    op = "apricorn_give",
    color = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
  }
end

local function bufferApricornName(ins)
  return {
    op = "apricorn_name",
    slot = Operands.operandValue(ins.operands[1]),
    color = Operands.varRef(ins.operands[2]),
  }
end

local function bufferMoveName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "move_name", value = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferInteger(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "integer", value = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferPartyNickname(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "party_nickname", position = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferTrainerClassName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "trainer_class_name", value = Operands.varRef(ins.operands[2]) },
  }
end

-- ScrCmd_BufferSpeciesName reads its species through ScriptGetVar: the
-- operand is a variable reference whose live value names the species, so it
-- lowers as a value reference and never as the variable's own symbol.
local function bufferSpeciesName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "species_name", value = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferStarterSpeciesName(ins)
  return { op = "buffer_text", slot = Operands.operandValue(ins.operands[1]), value = { text = "starter_species_name" } }
end

-- Mon and party lowering. Every handler converts source operands to
-- semantic DSL values: party/move slots ride value-or-variable references,
-- native species/move/item/ability identities ride through as scalars for
-- the service to resolve once through the catalog, and result operands
-- ride output variable references. Source timing stays immediate: every
-- node below is a same-tick operation. No handler fabricates a fallback
-- write and no runtime branch switches on the source opcode afterwards.

-- The source default-ability sentinels: 0 (observed in every vanilla
-- gift) and 0xFFFF both keep the PID-selected ability instead of naming
-- one. A nonzero operand is a native ability identity.
local DEFAULT_ABILITY_SENTINELS = { [0] = true, [0xFFFF] = true }

local function abilityOrNil(operand)
  local raw = Operands.operandValue(operand)
  if DEFAULT_ABILITY_SENTINELS[raw] then
    return nil
  end
  return Operands.varRef(operand)
end

-- ScrCmd_ChooseStarter carries no operands. It lowers to the blocking
-- starter operation: the runtime pre-creates all three candidates, runs
-- the modal choice, and publishes the confirmed instance before the
-- script continues with its own story flags.
local function chooseStarter(_)
  return { op = "choose_starter" }
end

-- The retained-catch slot 255 lowers to the same blocking naming
-- operation as a party slot: the runtime task discriminates the
-- contest target at execution time, so the caught mon never reaches
-- a party nickname slot.
local function nicknameInput(ins)
  return {
    op = "pokemon_nickname_input",
    slot = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_SetStarterChoice carries one value-or-variable operand. It stores
-- the operand into the player-starter script variable and continues in the
-- same tick (retail ROM behavior). The
-- starter scene already published the party, so the command reuses the
-- existing variable store; the symbolic name resolves through the field
-- variable catalog at runtime.
local function setStarterChoice(ins)
  return {
    op = "set_var",
    variable = "VAR_PLAYER_STARTER",
    value = Operands.varRef(ins.operands[1]),
  }
end

-- ScrCmd_GetStarterChoice is the read side: it copies the player-starter
-- script variable into the result operand and continues in the same tick.
local function getStarterChoice(ins)
  return {
    op = "copy_var",
    destination = Operands.varRef(ins.operands[1]),
    source = "VAR_PLAYER_STARTER",
  }
end

local function giveMon(ins)
  -- ScrCmd_GiveMon species, level, held item, form, ability, result: the
  -- current map section resolves at the service before creation, creation
  -- consumes its exact draws even when the party is full, and explicit
  -- receipt publishes the admitted mon with its caught fact when a dex
  -- owner is wired.
  return {
    op = "give_mon",
    species = Operands.varRef(ins.operands[1]),
    level = Operands.varRef(ins.operands[2]),
    heldItem = Operands.varRef(ins.operands[3]),
    form = Operands.varRef(ins.operands[4]),
    ability = abilityOrNil(ins.operands[5]),
    result = Operands.varRef(ins.operands[6]),
  }
end

local function giveSpikyEarPichu(_)
  -- ScrCmd_GiveSpikyEarPichu carries no operands: the source checks
  -- party room in the script, creates the fixed event distribution
  -- through the service, and publishes it, all in the same tick.
  return { op = "give_spiky_ear_pichu" }
end

local function returnLoanMon(ins)
  return {
    op = "return_loan_mon",
    slot = Operands.varRef(ins.operands[1]),
  }
end

local function setMonMove(ins)
  return {
    op = "set_mon_move",
    slot = Operands.varRef(ins.operands[1]),
    moveSlot = Operands.varRef(ins.operands[2]),
    move = Operands.varRef(ins.operands[3]),
  }
end

local function monHasMove(ins)
  -- ScrCmd_MonHasMove result, move, slot: the result comes first.
  return {
    op = "mon_has_move",
    result = Operands.varRef(ins.operands[1]),
    move = Operands.varRef(ins.operands[2]),
    slot = Operands.varRef(ins.operands[3]),
  }
end

local function partySlotWithMove(ins)
  -- ScrCmd_GetPartySlotWithMove result, move.
  return {
    op = "party_slot_with_move",
    result = Operands.varRef(ins.operands[1]),
    move = Operands.varRef(ins.operands[2]),
  }
end

local function countMonMoves(ins)
  -- ScrCmd_CountMonMoves result, slot.
  return {
    op = "count_mon_moves",
    result = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
  }
end

local function monForgetMove(ins)
  return {
    op = "mon_forget_move",
    slot = Operands.varRef(ins.operands[1]),
    moveSlot = Operands.varRef(ins.operands[2]),
  }
end

local function monGetMove(ins)
  -- ScrCmd_MonGetMove result, slot, move slot.
  return {
    op = "mon_get_move",
    result = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
    moveSlot = Operands.varRef(ins.operands[3]),
  }
end

local function partyCount(ins)
  return { op = "party_count", result = Operands.varRef(ins.operands[1]) }
end

local function partyCountNotEgg(ins)
  return { op = "party_count_not_egg", result = Operands.varRef(ins.operands[1]) }
end

local function partyCountEgg(ins)
  return { op = "party_count_egg", result = Operands.varRef(ins.operands[1]) }
end

local function partyCountAtOrBelowLevel(ins)
  -- ScrCmd_PartyCountMonsAtOrBelowLevel result, level.
  return {
    op = "party_count_at_or_below_level",
    result = Operands.varRef(ins.operands[1]),
    level = Operands.varRef(ins.operands[2]),
  }
end

local function countSpecies(ins)
  -- ScrCmd_CountPartyMonsOfSpecies result, species.
  return {
    op = "count_species",
    result = Operands.varRef(ins.operands[1]),
    species = Operands.varRef(ins.operands[2]),
  }
end

local function partySlotWithSpecies(ins)
  -- ScrCmd_GetPartySlotWithSpecies result, species.
  return {
    op = "party_slot_with_species",
    result = Operands.varRef(ins.operands[1]),
    species = Operands.varRef(ins.operands[2]),
  }
end

local function partySlotWithNature(ins)
  -- ScrCmd_GetPartySlotWithNature result, nature, matching the other
  -- party search commands. The command is unreached in the vanilla
  -- corpus; the order follows the search family.
  return {
    op = "party_slot_with_nature",
    result = Operands.varRef(ins.operands[1]),
    nature = Operands.varRef(ins.operands[2]),
  }
end

local function partySlotWithFatefulEncounter(ins)
  -- ScrCmd_GetPartySlotWithFatefulEncounter result, species.
  return {
    op = "party_slot_with_fateful_encounter",
    result = Operands.varRef(ins.operands[1]),
    species = Operands.varRef(ins.operands[2]),
  }
end

local function countAliveMons(ins)
  -- ScrCmd_CountAliveMons result, excluded slot: the count covers every
  -- conscious non-egg party mon except the slot operand, which carries
  -- the party size when nothing is excluded.
  return {
    op = "count_alive_mons",
    result = Operands.varRef(ins.operands[1]),
    excludeSlot = Operands.varRef(ins.operands[2]),
  }
end

local function partyMonSpecies(ins)
  return {
    op = "party_mon_species",
    slot = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function partyMonTypes(ins)
  return {
    op = "party_mon_types",
    type1 = Operands.varRef(ins.operands[1]),
    type2 = Operands.varRef(ins.operands[2]),
    slot = Operands.varRef(ins.operands[3]),
  }
end

local function partyMonLevel(ins)
  return {
    op = "party_mon_level",
    result = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
  }
end

local function setMonForm(ins)
  return {
    op = "set_mon_form",
    slot = Operands.varRef(ins.operands[1]),
    form = Operands.varRef(ins.operands[2]),
  }
end

local function partyHasHeldItem(ins)
  return {
    op = "party_has_held_item",
    item = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function partyMonIsMine(ins)
  return {
    op = "party_mon_is_mine",
    slot = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function partyMonNature(ins)
  return {
    op = "party_mon_nature",
    slot = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function partyMonFriendship(ins)
  -- ScrCmd_MonGetFriendship result, slot.
  return {
    op = "party_mon_friendship",
    result = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
  }
end

local function monAddFriendship(ins)
  -- ScrCmd_MonAddFriendship amount, slot: the amount comes first.
  return {
    op = "mon_add_friendship",
    amount = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
  }
end

local function monSubFriendship(ins)
  -- ScrCmd_MonSubtractFriendship amount, slot, matching the addition.
  return {
    op = "mon_sub_friendship",
    amount = Operands.varRef(ins.operands[1]),
    slot = Operands.varRef(ins.operands[2]),
  }
end

local function partyMonGender(ins)
  return {
    op = "party_mon_gender",
    slot = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function partyMonContestValue(ins)
  return {
    op = "party_mon_contest_value",
    slot = Operands.varRef(ins.operands[1]),
    contestType = Operands.varRef(ins.operands[2]),
    result = Operands.varRef(ins.operands[3]),
  }
end

local function monAddContestValue(ins)
  return {
    op = "mon_add_contest_value",
    slot = Operands.varRef(ins.operands[1]),
    contestType = Operands.varRef(ins.operands[2]),
    amount = Operands.varRef(ins.operands[3]),
  }
end

local function partyMonForm(ins)
  return {
    op = "party_mon_form",
    slot = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function partyMonRibbonCount(ins)
  return {
    op = "party_mon_ribbon_count",
    slot = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function partyMonShinyLeafCount(ins)
  return {
    op = "party_mon_shiny_leaf_count",
    slot = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function tryGiveShinyLeafCrown(ins)
  return {
    op = "try_give_shiny_leaf_crown",
    slot = Operands.varRef(ins.operands[1]),
  }
end

local function partyRibbonCount(ins)
  return { op = "party_ribbon_count", result = Operands.varRef(ins.operands[1]) }
end

local function partyHasPokerus(ins)
  return { op = "party_has_pokerus", result = Operands.varRef(ins.operands[1]) }
end

local function partyLead(ins)
  return { op = "party_lead", result = Operands.varRef(ins.operands[1]) }
end

local function partyLeadAlive(ins)
  return { op = "party_lead_alive", result = Operands.varRef(ins.operands[1]) }
end

-- The shared party-screen selection context. Opcode 349 opens the screen
-- in selection mode (PARTY_MENU_CONTEXT_3: every occupied slot selects, B
-- cancels) and blocks; the completed slot parks on the script instance
-- (the same instance-scoped handoff the menu builder uses) for the
-- companion result command. Opcode 351 reads that handoff into its result
-- variable.
local function partySelectUI()
  return { op = "party_select" }
end

local function partySelectionResult(ins)
  return { op = "party_select_result", result = Operands.varRef(ins.operands[1]) }
end
local function partyLegalCheck(ins)
  return { op = "party_legal_check", result = Operands.varRef(ins.operands[1]) }
end

local function checkKyogreGroudon(ins)
  return { op = "check_kyogre_groudon", result = Operands.varRef(ins.operands[1]) }
end

local function healParty()
  return { op = "heal_party" }
end

local function bufferNatureName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "nature_name", value = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferPartyMonMoveName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = {
      text = "party_mon_move_name",
      position = Operands.varRef(ins.operands[2]),
      moveSlot = Operands.varRef(ins.operands[3]),
    },
  }
end

local function bufferPartyMonSpeciesNameIndef(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "party_species_name", position = Operands.varRef(ins.operands[2]) },
  }
end

local function bufferMapName(ins)
  return {
    op = "buffer_text",
    slot = Operands.operandValue(ins.operands[1]),
    value = { text = "map_name", value = Operands.operandValue(ins.operands[2]) },
  }
end

local function setObjectPosition(ins)
  return {
    op = "set_object_position",
    actor = actorRef(ins.operands[1]),
    fieldX = Operands.varRef(ins.operands[2]),
    fieldZ = Operands.varRef(ins.operands[3]),
  }
end

local function flashEffect()
  return {
    steps = {
      { op = "change_weather", weatherId = 12 },
      { op = "yield_tick" },
    },
  }
end

local function flashAction(ins)
  return FieldServiceHandlers.flagAction(ins, "FLAG_SYS_FLASH")
end

local function defogAction(ins)
  return FieldServiceHandlers.flagAction(ins, "FLAG_SYS_DEFOG")
end

-- Source field-use commands read the party slot through ScriptGetVar and
-- act in the player's facing direction: lowering preserves the single
-- variable operand, the zero-based mon slot, and blocking task behavior.
-- Traversal execution lands later; the runtime answers honestly meanwhile.
local function explicitFieldMove(move)
  local function lower(ins)
    return {
      op = "field_move",
      source = "explicit",
      move = move,
      slot = Operands.varRef(ins.operands[1]),
    }
  end
  return lower
end

local function movePersonFacing(ins)
  -- ScrCmd_MovePersonFacing reads objectId, x, y, z, direction.
  -- The live compound positioning operation: both steps require the active
  -- object, never the event template.
  local actor = actorRef(ins.operands[1])
  return {
    steps = {
      {
        op = "set_object_position",
        actor = actor,
        fieldX = Operands.varRef(ins.operands[2]),
        worldY = Operands.varRef(ins.operands[3]),
        fieldZ = Operands.varRef(ins.operands[4]),
      },
      {
        op = "set_object_facing",
        actor = actor,
        direction = directionRef(ins.operands[5]),
      },
    },
  }
end

local function setObjectMovementType(ins)
  return {
    op = "set_object_movement_type",
    actor = actorRef(ins.operands[1]),
    movementType = Operands.movementType(ins),
  }
end

local function setObjectFacing(ins)
  return {
    op = "set_object_default_facing",
    actor = actorRef(ins.operands[1]),
    direction = directionRef(ins.operands[2]),
  }
end

local function showWaitingIcon()
  return { op = "show_waiting_icon" }
end

local function hideWaitingIcon()
  return { op = "hide_waiting_icon" }
end

local function restoreOverworld()
  return { op = "restore_overworld" }
end

local function openPcStorage(ins)
  return { op = "pc_open", app = "storage", mode = Operands.varRef(ins.operands[1]) }
end

local function openPcMailbox()
  return { op = "pc_open", app = "mailbox" }
end

local function openPcPhotoAlbum()
  return { op = "pc_open", app = "photoAlbum" }
end

local function countPcMailbox(ins)
  return { op = "pc_count", kind = "mailbox", result = Operands.varRef(ins.operands[1]) }
end

local function countPcPhotos(ins)
  return { op = "pc_count", kind = "photos", result = Operands.varRef(ins.operands[1]) }
end

local function pcCapsules()
  return { op = "pc_capsules" }
end

-- Source map-prop animation slot ScrCmd_PCPropLoadAnimation binds to the PC terminal model.
-- Wait and release on that slot are the terminal effect; every other slot is
-- a script-loaded map prop.
local PC_TERMINAL_SLOT = 90

local function pcTerminalWait(ins)
  if Operands.operandValue(ins.operands[1]) ~= PC_TERMINAL_SLOT then
    return FieldServiceHandlers.propAnimationWait(ins)
  end
  return { op = "pc_terminal_effect", action = "wait", prop = "pc_terminal" }
end

local function pcTerminalRelease(ins)
  if Operands.operandValue(ins.operands[1]) ~= PC_TERMINAL_SLOT then
    return FieldServiceHandlers.propAnimationUnload(ins)
  end
  return { op = "pc_terminal_effect", action = "release", prop = "pc_terminal" }
end

local function pcTerminalStart(_)
  return { op = "pc_terminal_effect", action = "start", prop = "pc_terminal" }
end

local function pcTerminalOn(_)
  return { op = "pc_terminal_effect", action = "on", prop = "pc_terminal" }
end

local function pcTerminalOff(_)
  return { op = "pc_terminal_effect", action = "off", prop = "pc_terminal" }
end

local function pcHallOfFameStatus(ins)
  return { op = "pc_hof_status", result = Operands.varRef(ins.operands[1]) }
end

local function pcHallOfFameOpen()
  return { op = "pc_hof_open" }
end

local function waitInputOrTicks(ins)
  return { op = "wait_input_or_ticks", ticks = Operands.operandValue(ins.operands[1]) }
end

-- ScrCmd_MakeObjectVisible clears the object's invisible flag and
-- ScrCmd_MakeObjectInvisible sets it.
local ObjectDrawFlag = {}

function ObjectDrawFlag.makeVisible(ins)
  return { op = "set_object_hidden", actor = actorRef(ins.operands[1]), hidden = false }
end

function ObjectDrawFlag.makeInvisible(ins)
  return { op = "set_object_hidden", actor = actorRef(ins.operands[1]), hidden = true }
end

-- Retail ScrCmd_GetStdMsgNaix (opcode 438): the destination variable receives
-- the msgdata bank for the std index, or zero when the index falls outside
-- the retail table. The get_std_message runtime operation mirrors the
-- source's ScriptGetVar read (immediate or variable index) and its table
-- lookup exactly; the companion MsgBoxExtern reads the destination variable
-- back as its message bank. Source authority: pokeheartgold
-- src/field/scrcmd_message.c gScriptStdMsgBanks.
local function getStdMsgNaix(ins)
  return {
    op = "get_std_message",
    index = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

local function externalMessage(ins)
  return {
    op = "message",
    message = { message = "external", bank = Operands.varRef(ins.operands[1]), id = Operands.varRef(ins.operands[2]) },
    waitForPrint = false,
  }
end

local function externalMessageWait(ins)
  return {
    op = "message",
    message = { message = "external", bank = Operands.varRef(ins.operands[1]), id = Operands.varRef(ins.operands[2]) },
    waitForPrint = true,
  }
end

-- ScrCmd_MenuInitStdGmm/MenuInit (749/750) and ScrCmd_MultichoiceInitStdGmm/
-- MultichoiceInit (64/65) share Script_CreateMenuFromArgs: four bytes of
-- window geometry, cursor and cancellability followed by the result
-- halfword. The multichoice family is the foreground framed window, so it
-- keeps the source tile position the list family deliberately discards.
local function standardMenuBegin(ins)
  local multichoice = ins.opcode == 64
  return {
    op = "menu_begin",
    kind = multichoice and "multichoice" or nil,
    tileX = multichoice and Operands.operandValue(ins.operands[1]) or nil,
    tileY = multichoice and Operands.operandValue(ins.operands[2]) or nil,
    messageSource = "standard",
    initialCursor = Operands.operandValue(ins.operands[3]),
    cancellable = Operands.operandValue(ins.operands[4]) ~= 0,
    -- Only the multichoice family carries the source B-cancel result (the
    -- unsigned halfword behind the -2 sentinel). The list family has no
    -- cancellation value: B selects its last row at runtime, which the
    -- menu host resolves when no value is carried here.
    cancelValue = multichoice and 0xFFFE or nil,
    result = Operands.varRef(ins.operands[5]),
  }
end

local function scriptMenuBegin(ins, memberIr)
  assert(memberIr.messageBank ~= nil, "script menu requires a current script message bank")
  local multichoice = ins.opcode == 65
  return {
    op = "menu_begin",
    kind = multichoice and "multichoice" or nil,
    tileX = multichoice and Operands.operandValue(ins.operands[1]) or nil,
    tileY = multichoice and Operands.operandValue(ins.operands[2]) or nil,
    messageSource = { kind = "script", bank = memberIr.messageBank },
    initialCursor = Operands.operandValue(ins.operands[3]),
    cancellable = Operands.operandValue(ins.operands[4]) ~= 0,
    -- Only the multichoice family carries the source B-cancel result (the
    -- unsigned halfword behind the -2 sentinel). The list family has no
    -- cancellation value: B selects its last row at runtime, which the
    -- menu host resolves when no value is carried here.
    cancelValue = multichoice and 0xFFFE or nil,
    result = Operands.varRef(ins.operands[5]),
  }
end

-- ScrCmd_MenuItemAdd (751) reads three script-value operands including the
-- list family's help-metadata selector; ScrCmd_MultichoiceItemAdd (66) reads
-- the message id and result byte as two immediates and stores them as is.
local function menuAdd(ins)
  if ins.opcode == 66 then
    return {
      op = "menu_add",
      messageId = Operands.operandValue(ins.operands[1]),
      value = Operands.operandValue(ins.operands[2]),
    }
  end
  return {
    op = "menu_add",
    messageId = Operands.varRef(ins.operands[1]),
    vanillaMetadata = Operands.varRef(ins.operands[2]),
    value = Operands.varRef(ins.operands[3]),
  }
end

local function menuExecute()
  return { op = "menu_exec" }
end

local function lockLastTalkedActor()
  return { op = "lock_actor", actor = { ref = "actor", special = "last_talked" }, waitUntilPausable = true }
end

local function hideAuxiliaryUi()
  return { op = "set_auxiliary_ui_visible", visible = false }
end

local function showAuxiliaryUi()
  return { op = "set_auxiliary_ui_visible", visible = true }
end

local function contextChoice(ins)
  return { op = "context_choice", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_SetSavedBottomScreenApp reads an immediate selector and only sets the
-- field display-return target. Selector zero names the touchscreen-menu
-- return and selector three the choice-menu return, the two bottom-screen
-- apps with an auxiliary visibility equivalent: the auxiliary owner records
-- the target and the next overworld restore applies it, exactly like the
-- retail bottom-screen manager recreation. Other selectors name
-- bottom-screen apps (touch save/mart, dowsing, number entry, friend
-- roster, comm club, union chat) with no auxiliary equivalent and remain
-- explicitly unsupported.
local function setDefaultFieldReturn(ins)
  if ins.operands[1].raw == 0 then
    return { op = "set_saved_auxiliary_ui_visible", visible = true }
  end
  if ins.operands[1].raw == 3 then
    return { op = "set_saved_auxiliary_ui_visible", visible = false }
  end
  return {
    op = "unsupported",
    command = 815,
    arguments = { Operands.operandValue(ins.operands[1]) },
    sourceOffset = ins.offset,
    reason = "ScrCmd_SetSavedBottomScreenApp supports only the immediate touchscreen-menu and choice-menu return selectors",
  }
end

local function actorOscillate(ins)
  local sourceAmplitudeX = Operands.varRef(ins.operands[4])
  local sourceAmplitudeZ = Operands.varRef(ins.operands[5])
  if type(sourceAmplitudeX) ~= "number" or type(sourceAmplitudeZ) ~= "number" then
    return {
      op = "unsupported",
      command = 523,
      arguments = {
        Operands.operandValue(ins.operands[1]),
        Operands.operandValue(ins.operands[2]),
        Operands.operandValue(ins.operands[3]),
        Operands.operandValue(ins.operands[4]),
        Operands.operandValue(ins.operands[5]),
      },
      sourceOffset = ins.offset,
      reason = "ScrCmd_SpinObject variable amplitude operands are unsupported",
    }
  end
  return {
    op = "actor_oscillate",
    actor = actorRef(ins.operands[1]),
    cycles = Operands.varRef(ins.operands[2]),
    degreesPerTick = Operands.varRef(ins.operands[3]),
    amplitudeX = sourceAmplitudeX / 16,
    amplitudeZ = sourceAmplitudeZ / 16,
  }
end

-- Bounded pocket-gear inventory lowerings: opcodes 142, 145, 146, 147, 148,
-- 149, 157, 430, 431, 460, 461, 462, 613, 614, 779, 813, and 821. Source
-- operand widths live in the pinned command table; ScriptGetVar semantics
-- keep var-range operands as references and immediates as values.
-- Contact operands are source phonebook numbers; the runtime translates
-- them through the compiled contact index at the script boundary, so
-- both immediates and variable references pass through untouched.
-- Card, trigger-slot, music-effect, and message-kind selectors translate
-- here to closed semantic keys; anything outside the observed source
-- vocabulary fails lowering loudly instead of emitting a plausible node.
-- The 461/613/614 entry under discussion rides the source entry temp
-- (VAR_TEMP_x4010 at every real use: 460 writes it, 142/146/147/462 read
-- it); the lowering names that temp explicitly so the convention stays
-- inspectable instead of hiding inside native call state. One table (not
-- one local per helper): this file sits near LuaJIT's local budget.
local GearLowering = {
  cardByCode = { [0] = "phone", [1] = "map", [2] = "radio" },
  musicEffectByCode = { [5] = "pokeflute" },
  entryTemp = "VAR_TEMP_x4010",
}

function GearLowering.gearCard(ins)
  local code = Operands.operandValue(ins.operands[1])
  local card = GearLowering.cardByCode[code]
  if card == nil then
    Errors.raise("SCRIPT_UNKNOWN_GEAR_CARD", "RegisterPokegearCard names a known card selector", {
      sourceOffset = ins.offset,
      opcode = ins.opcode,
      code = code,
    })
  end
  return card --[[@as string]]
end

function GearLowering.gearTrigger(ins, position)
  local slot = Operands.operandValue(ins.operands[position or 1])
  if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or slot > 255 then
    Errors.raise("SCRIPT_UNKNOWN_PHONE_TRIGGER", "phone triggers name a source slot", {
      sourceOffset = ins.offset,
      opcode = ins.opcode,
      slot = slot,
    })
  end
  return string.format("gear.trigger.%d", slot)
end

-- GetPhoneBookRematch writes the native trainer identity the contact's saved
-- invitation resolves to, or numeric zero when nothing is on offer.
function GearLowering.getPhoneBookRematch(ins)
  return {
    op = "pokegear_query",
    kind = "rematch_trainer",
    contact = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

-- ClearPhoneRematchSeeking ends the contact's saved invitation.
function GearLowering.clearPhoneRematchSeeking(ins)
  return {
    op = "pokegear_update",
    kind = "clear_rematch_seeking",
    contact = Operands.varRef(ins.operands[1]),
  }
end

function GearLowering.registerPokegearCard(ins)
  return { op = "pokegear_register_card", card = GearLowering.gearCard(ins) }
end

-- ScrCmd_SetPokegearMapUnlockLevel reads one immediate byte; values at
-- or above three are ignored by the source setter.
function GearLowering.setPokegearMapUnlockLevel(ins)
  return { op = "pokegear_set_map_unlock_level", level = Operands.operandValue(ins.operands[1]) }
end

function GearLowering.registerGearNumber(ins)
  return {
    op = "pokegear_update",
    kind = "register_contact",
    contact = Operands.varRef(ins.operands[1]),
  }
end

function GearLowering.checkRegisteredPhoneNumber(ins)
  return {
    op = "pokegear_query",
    kind = "contact_registered",
    contact = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_SetPhoneCallTrigger always sets its flag: the second source byte
-- is the ring-manager ringSoon hurry, never an on/off switch (the single
-- in-ROM use sets the Elm pokerus call with a zero hurry). Clearing is the
-- separate UnsetPhoneCallTrigger row below.
function GearLowering.setPhoneTrigger(ins)
  local ringSoon = Operands.operandValue(ins.operands[2])
  if type(ringSoon) ~= "number" or ringSoon % 1 ~= 0 or ringSoon < 0 or ringSoon > 255 then
    Errors.raise("SCRIPT_UNKNOWN_PHONE_TRIGGER", "phone trigger switches carry a source switch value", {
      sourceOffset = ins.offset,
      opcode = ins.opcode,
      active = ringSoon,
    })
  end
  return {
    op = "pokegear_set_trigger",
    trigger = GearLowering.gearTrigger(ins, 1),
    active = true,
    ringSoon = ringSoon ~= 0,
  }
end

function GearLowering.unsetPhoneCallTrigger(ins)
  return { op = "pokegear_set_trigger", trigger = GearLowering.gearTrigger(ins, 1), active = false, ringSoon = false }
end

function GearLowering.openTownMap()
  return { op = "pokegear_open", mode = "townMap" }
end

-- SetPhoneCall stages one evaluated setup request without blocking: the
-- three operands stay value references (the single real use stages them
-- through script variables). Source operands are the caller number, the
-- scripted-call marker (ScrCmd_SetPhoneCall's isScriptedCall, 2 for a
-- map-script call) and the predefined phone-script identity; the launch
-- itself always opens the call as incoming (PokegearArgs isScriptedLaunch).
function GearLowering.setPhoneCall(ins)
  return {
    op = "phone_set_call",
    contact = Operands.varRef(ins.operands[1]),
    scriptedCall = Operands.varRef(ins.operands[2]),
    callScriptID = Operands.varRef(ins.operands[3]),
  }
end

function GearLowering.runPhoneCall()
  return { op = "phone_run_call" }
end

function GearLowering.loadPhoneDat(ins)
  return {
    op = "phone_resolve_contact",
    trainer = Operands.varRef(ins.operands[1]),
    result = Operands.varRef(ins.operands[2]),
  }
end

function GearLowering.getPhoneContactMsgIds(ins)
  local kind = Operands.operandValue(ins.operands[1])
  if type(kind) ~= "number" or kind % 1 ~= 0 or kind < 0 or kind > 4 then
    Errors.raise("SCRIPT_UNKNOWN_PHONE_MESSAGE", "contact messages name a source message kind", {
      sourceOffset = ins.offset,
      opcode = ins.opcode,
      kind = kind,
    })
  end
  return {
    op = "phone_contact_message",
    contact = { value = "var", id = GearLowering.entryTemp },
    kind = kind,
    bank = Operands.varRef(ins.operands[2]),
    entry = Operands.varRef(ins.operands[3]),
  }
end

function GearLowering.phoneContactGiftBerry(ins)
  return {
    op = "phone_contact_gift",
    contact = { value = "var", id = GearLowering.entryTemp },
    kind = "berry",
    result = Operands.varRef(ins.operands[1]),
  }
end

function GearLowering.phoneContactGiftItem(ins)
  return {
    op = "phone_contact_gift",
    contact = { value = "var", id = GearLowering.entryTemp },
    kind = "item",
    result = Operands.varRef(ins.operands[1]),
  }
end

function GearLowering.radioMusicIsPlaying(ins)
  local code = Operands.operandValue(ins.operands[1])
  local effect = GearLowering.musicEffectByCode[code]
  if effect == nil then
    Errors.raise("SCRIPT_UNKNOWN_RADIO_EFFECT", "radio music queries name a known source effect code", {
      sourceOffset = ins.offset,
      opcode = ins.opcode,
      code = code,
    })
  end
  return {
    op = "radio_music_query",
    effect = effect,
    result = Operands.varRef(ins.operands[2]),
  }
end

function GearLowering.momGiftCheck(ins)
  return { op = "mom_gift_check", result = Operands.varRef(ins.operands[1]) }
end

function GearLowering.momGiftHead(ins)
  return {
    op = "mom_gift_head",
    item = Operands.varRef(ins.operands[1]),
    quantity = Operands.varRef(ins.operands[2]),
  }
end

function GearLowering.momGiftTake()
  return { op = "mom_gift_take" }
end

function GearLowering.getBuenasPassword(ins)
  return {
    op = "buena_password",
    firstWord = Operands.varRef(ins.operands[1]),
    correct = Operands.varRef(ins.operands[2]),
  }
end

-- The native roamer creation and the field Pokémon picture window lower
-- through one helper table: this file sits near LuaJIT's local budget, so the
-- new handlers cost a table instead of three top-level locals.
local FieldWindowLowering = {}

-- ScrCmd_CreateRoamer (src/scrcmd_encounter.c): one raw source slot index the
-- field roamer owner materializes and activates in the same source tick.
function FieldWindowLowering.createRoamer(ins)
  return { op = "create_roamer", slot = Operands.operandValue(ins.operands[1]) }
end

-- ScrCmd_ShowPokemonPicWindow (src/scrcmd_c.c): both operands are source
-- literals (species number and gender), the command draws the species picture
-- on the field's own window layer and records the shown species as seen,
-- returning without a wait.
function FieldWindowLowering.showMonPicture(ins)
  return {
    op = "mon_picture_show",
    species = Operands.operandValue(ins.operands[1]),
    gender = Operands.operandValue(ins.operands[2]),
  }
end

-- ScrCmd_ClosePokemonPicWindow (src/scrcmd_c.c): no operands; releases the
-- open picture window and returns TRUE, so the script resumes on the next
-- source tick.
function FieldWindowLowering.closeMonPicture()
  return { op = "mon_picture_close" }
end

-- The save's own two event keys, in source order: ScrCmd_CheckEventKey
-- (src/scrcmd_c.c) reads the raw key selector and compares that key's stored
-- script variable against its magic word. The table is a field, not a module
-- local: this file sits exactly at LuaJIT's 200-local budget.
FieldWindowLowering.EVENT_KEYS = {
  { variable = "VAR_UNK_4043", magic = 0x06F2 },
  { variable = "VAR_UNK_4044", magic = 0xAD7C },
}

-- ScrCmd_CheckEventKey: one raw key byte selects the stored event key, and the
-- answer lands in the caller's output variable in the same tick.
function FieldWindowLowering.checkEventKey(ins)
  local key = Operands.operandValue(ins.operands[1])
  local source = assert(FieldWindowLowering.EVENT_KEYS[key + 1], "event key selector names a source event key")
  return {
    op = "check_event_key",
    variable = source.variable,
    magic = source.magic,
    result = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_ShowLegendaryWing (src/field/script_field_effects.c): reads its kind
-- through ScriptGetVar and blocks on the effect's own begin/loop/end clips and
-- on the map child script the loop starts.
function FieldWindowLowering.showLegendaryWing(ins)
  return { op = "legend_wing", kind = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_LanceFlyAway (src/field/scrcmd_pokemon_misc.c): two object ids read
-- through ScriptGetVar, then the source fly-with-object take-off blocks the
-- script until the cut-in finished.
function FieldWindowLowering.lanceFlyAway(ins)
  return {
    op = "lance_departure",
    first = Operands.varRef(ins.operands[1]),
    second = Operands.varRef(ins.operands[2]),
  }
end

-- ScrCmd_UnownCircle / ScrCmd_SinjohGetEggCutscene (src/scrcmd_c.c): the first
-- takes no operand, the second reads its source variant byte. Both block until
-- the scene returned.
function FieldWindowLowering.unownCircle()
  return { op = "sinjoh_unown_circle" }
end

function FieldWindowLowering.sinjohEggCutscene(ins)
  return { op = "sinjoh_egg_cutscene", choice = Operands.operandValue(ins.operands[1]) }
end

-- ScrCmd_MystriStageGymmickInit installs the Sinjoh union, ScrCmd_
-- SinjohFreezeAllModels clears the stage objects' active flags and ScrCmd_
-- SinjohSetChosenLegend reads one raw choice byte and blocks on the stage's
-- common animation boundary.
function FieldWindowLowering.sinjohInit()
  return { op = "gym_init", kind = "sinjoh" }
end

function FieldWindowLowering.sinjohFreeze()
  return { op = "gym_sinjoh_freeze" }
end

function FieldWindowLowering.sinjohChoose(ins)
  return { op = "gym_sinjoh_choose", choice = Operands.operandValue(ins.operands[1]) }
end

-- ScrCmd_CheckGameClearFlag: reads the save's game-clear flag into the output
-- variable and returns FALSE.
function FieldWindowLowering.checkGameClearFlag(ins)
  return { op = "check_game_clear", flag = "FLAG_GAME_CLEAR", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_SetGameClearFlag: sets that same flag and returns FALSE.
function FieldWindowLowering.setGameClearFlag()
  return { op = "set_game_clear", flag = "FLAG_GAME_CLEAR" }
end

-- ScrCmd_PhotoAlbumIsFull: reads whether the saved photo album is at
-- capacity into the output variable in the same tick.
-- ScrCmd_MsgFont3 (src/field/scrcmd_message.c): the blocking message
-- print in the Unown glyph font (font ID 3), the same print wait as
-- NPCMsg with the font the dialogue pipeline selects for this node.
function FieldWindowLowering.msgFont3(ins)
  return {
    op = "message",
    message = messageRef(Operands.operandValue(ins.operands[1])),
    waitForPrint = true,
    font = 3,
  }
end

function FieldWindowLowering.pcPhotoFull(ins)
  return { op = "pc_photo_full", result = Operands.varRef(ins.operands[1]) }
end

-- ScrCmd_CameronPhoto reads one literal halfword photo index and waits
-- for the native capture with no result; an index no authored photo row
-- carries (or a variable-shaped operand) is unsupported, never a capture.
function FieldWindowLowering.cameronPhoto(ins)
  local photoId = Operands.operandValue(ins.operands[1])
  if type(photoId) ~= "number" or photoId % 1 ~= 0 or photoId < 0 or photoId > 92 then
    return {
      op = "unsupported",
      command = 615,
      originalName = "ScrCmd_CameronPhoto",
      arguments = { photoId },
      sourceOffset = ins.offset,
      reason = "ScrCmd_CameronPhoto needs a literal photo index in 0..92",
    }
  end
  return { op = "cameron_photo", photoId = photoId }
end

local FieldHandlers = {
  [44] = nonNpcMessage,
  [45] = npcMessage,
  [46] = nonNpcMessageVar,
  [47] = npcMessageVar,
  [527] = FieldWindowLowering.msgFont3,
  [49] = waitInput,
  [50] = waitInputTurn,
  [51] = waitInputNoTurn,
  [52] = openMessage,
  [53] = closeMessage,
  [54] = holdMessage,
  [55] = directionSignpost,
  [56] = setSignpostMap,
  [57] = setSignpostAction,
  [58] = waitSignpostAction,
  [59] = trainerTipsPrint,
  [60] = waitSignpost,
  [815] = setDefaultFieldReturn,
  [61] = requestStartMenu,
  [63] = askYesNo,
  [94] = applyMovement,
  [95] = waitMovement,
  [96] = lockAll,
  [97] = releaseAll,
  [98] = lockActor,
  [99] = releaseActor,
  [100] = showObject,
  [101] = hideObject,
  [452] = FieldWindowLowering.showMonPicture,
  [453] = FieldWindowLowering.closeMonPicture,
  [464] = FieldWindowLowering.createRoamer,
  [305] = FieldWindowLowering.checkGameClearFlag,
  [306] = FieldWindowLowering.setGameClearFlag,
  [546] = FieldWindowLowering.checkEventKey,
  [774] = FieldWindowLowering.showLegendaryWing,
  [775] = FieldWindowLowering.lanceFlyAway,
  [816] = FieldWindowLowering.unownCircle,
  [817] = FieldWindowLowering.sinjohEggCutscene,
  [818] = FieldWindowLowering.sinjohInit,
  [819] = FieldWindowLowering.sinjohFreeze,
  [820] = FieldWindowLowering.sinjohChoose,
  [104] = facePlayer,
  [105] = getPlayerCoords,
  [106] = getObjectCoords,
  [622] = getObjectFacing,
  [132] = genderedMessage,
  [144] = setFriendSprite,
  [176] = warp,
  [188] = setAvatarBits,
  [189] = updateAvatarState,
  [190] = bufferPlayerName,
  [191] = bufferRivalName,
  [192] = bufferFriendName,
  [193] = bufferPartySpeciesName,
  [194] = bufferItemName,
  [195] = bufferPocketName,
  [196] = bufferTmhmMoveName,
  [336] = bufferBerryName,
  [843] = bufferItemNameIndef,
  [844] = bufferItemNamePlural,
  [197] = bufferMoveName,
  [198] = bufferInteger,
  [199] = bufferPartyNickname,
  [200] = bufferTrainerClassName,
  [202] = bufferSpeciesName,
  [203] = bufferStarterSpeciesName,
  [137] = giveMon,
  [138] = FieldServiceHandlers.giveEgg,
  [778] = giveSpikyEarPichu,
  [125] = giveItem,
  [126] = takeItem,
  [127] = hasSpaceForItem,
  [128] = hasItem,
  [129] = itemIsTmhm,
  [130] = getItemPocket,
  [669] = getItemQuantity,
  [623] = apricornTreeAnim,
  [624] = apricornTreeColor,
  [515] = addSpecialGameStat,
  [735] = kurtApricornQuantity,
  [736] = kurtApricornClear,
  [737] = kurtApricornBall,
  [738] = totalApricornCount,
  [739] = kurtApricornBoxSelect,
  [625] = giveApricornFromTree,
  [626] = bufferApricornName,
  [167] = chooseStarter,
  [173] = nicknameInput,
  [131] = setStarterChoice,
  [206] = getStarterChoice,
  [139] = setMonMove,
  [140] = monHasMove,
  [141] = partySlotWithMove,
  [238] = partyHasPokerus,
  [239] = partyMonGender,
  [282] = healParty,
  [332] = partyCount,
  [349] = partySelectUI,
  [351] = partySelectionResult,
  [337] = bufferNatureName,
  [354] = partyMonSpecies,
  [497] = partyMonTypes,
  [355] = partyMonIsMine,
  [356] = partyCountNotEgg,
  [359] = partyCountEgg,
  [357] = countAliveMons,
  [364] = returnLoanMon,
  [382] = partyMonFriendship,
  [383] = monAddFriendship,
  [384] = monSubFriendship,
  [396] = countMonMoves,
  [397] = monForgetMove,
  [398] = monGetMove,
  [399] = bufferPartyMonMoveName,
  [434] = partyCountAtOrBelowLevel,
  [457] = partyMonNature,
  [458] = partySlotWithNature,
  [478] = partyMonRibbonCount,
  [825] = partyMonShinyLeafCount,
  [826] = tryGiveShinyLeafCrown,
  [479] = partyRibbonCount,
  [496] = partyLead,
  [529] = partyLeadAlive,
  -- ScrCmd_GetFollowPokePartyIndex answers the first alive party slot, the
  -- same query as ScrCmd_GetPartyLeadAlive.
  [727] = partyLeadAlive,
  [535] = partyMonLevel,
  [542] = partyMonContestValue,
  [584] = partyLegalCheck,
  [632] = countSpecies,
  [647] = partySlotWithSpecies,
  [659] = setMonForm,
  [676] = partyMonForm,
  [688] = partySlotWithFatefulEncounter,
  [701] = partyHasHeldItem,
  [827] = partyMonForm,
  [828] = monAddContestValue,
  [836] = checkKyogreGroudon,
  [845] = bufferPartyMonSpeciesNameIndef,
  [210] = bufferMapName,
  [338] = setObjectPosition,
  [339] = movePersonFacing,
  [340] = setObjectMovementType,
  [341] = setObjectFacing,
  [168] = FieldServiceHandlers.trainerApproachStart,
  [169] = FieldServiceHandlers.trainerApproachStep,
  [170] = FieldServiceHandlers.trainerEncounterType,
  [171] = FieldServiceHandlers.trainerEngagementNumber,
  [212] = FieldServiceHandlers.trainerActiveNumber,
  [214] = FieldServiceHandlers.trainerMessage,
  [215] = FieldServiceHandlers.trainerMessageParams,
  [216] = FieldServiceHandlers.trainerRematchMessageParams,
  [217] = FieldServiceHandlers.trainerIsDouble,
  [218] = FieldServiceHandlers.trainerEncounterMusic,
  [222] = FieldServiceHandlers.partyCanDoubleBattle,
  [454] = FieldServiceHandlers.trainerLastTalkedMovement,
  [574] = FieldServiceHandlers.objectMovementType,
  [345] = showWaitingIcon,
  [346] = hideWaitingIcon,
  [150] = restoreOverworld,
  [348] = waitInputOrTicks,
  [156] = pcCapsules,
  [158] = openPcStorage,
  [164] = pcHallOfFameOpen,
  [308] = pcTerminalWait,
  [309] = pcTerminalRelease,
  [376] = openPcMailbox,
  [377] = countPcMailbox,
  [500] = pcTerminalStart,
  [501] = pcTerminalOn,
  [502] = pcTerminalOff,
  [615] = FieldWindowLowering.cameronPhoto,
  [616] = countPcPhotos,
  [617] = openPcPhotoAlbum,
  [618] = FieldWindowLowering.pcPhotoFull,
  [724] = FieldServiceHandlers.pokeathlonStat,
  [725] = FieldServiceHandlers.pokeathlonAdjustFanCount,
  [745] = FieldServiceHandlers.pokeathlonCourseName,
  [706] = pcHallOfFameStatus,
  [374] = ObjectDrawFlag.makeVisible,
  [375] = ObjectDrawFlag.makeInvisible,
  [438] = getStdMsgNaix,
  [439] = externalMessage,
  [440] = externalMessageWait,
  [749] = standardMenuBegin,
  [750] = scriptMenuBegin,
  [751] = menuAdd,
  [752] = menuExecute,
  [64] = standardMenuBegin,
  [65] = scriptMenuBegin,
  [66] = menuAdd,
  [67] = menuExecute,
  -- The multichoice anchor leaf rides the field-service leaf like the other
  -- exhausted-budget leaves: this chunk is at LuaJIT's 200-local budget, so it
  -- declares no further file-scoped local.
  [841] = FieldServiceHandlers.multichoiceSetAnchorRight,
  [581] = lockLastTalkedActor,
  [582] = setSpecialSpawn,
  [596] = followerPartnerState,
  [599] = FieldServiceHandlers.followerHopIntoBall,
  [600] = followerRecall,
  [495] = FieldServiceHandlers.gameVersion,
  [573] = FieldServiceHandlers.setMysteryGiftActive,
  [601] = followerFacePlayer,
  [602] = followerSetPaused,
  [603] = followerWait,
  [604] = followerSetMovementType,
  [605] = followerReposition,
  [606] = FieldServiceHandlers.followerReleaseNextToPlayer,
  [607] = FieldServiceHandlers.followerMoveToPlayer,
  [755] = FieldServiceHandlers.legendCutsceneBellBegin,
  [756] = FieldServiceHandlers.legendCutsceneBellEnd,
  [757] = FieldServiceHandlers.legendCutsceneBellRise,
  [758] = FieldServiceHandlers.legendCutsceneBellShimmer,
  [759] = FieldServiceHandlers.legendCutsceneLugiaEyeGlimmer,
  [761] = FieldServiceHandlers.legendCutsceneCameraMove,
  [762] = FieldServiceHandlers.legendCutsceneCameraPan,
  [763] = FieldServiceHandlers.legendCutsceneCameraWait,
  [764] = FieldServiceHandlers.legendCutsceneBirdApproach,
  [765] = FieldServiceHandlers.legendCutsceneEffectBegin,
  [766] = FieldServiceHandlers.legendCutsceneEffectEnd,
  [767] = FieldServiceHandlers.legendCutsceneLugiaArrivesBegin,
  [768] = FieldServiceHandlers.legendCutsceneLugiaArrivesEnd,
  [769] = FieldServiceHandlers.legendCutsceneLugiaArrivesCameraPan,
  [773] = FieldServiceHandlers.legendCinematic,
  [780] = FieldServiceHandlers.voltorbFlip,
  [805] = FieldServiceHandlers.loadEventSoundEffects,
  [608] = followerTransition,
  [621] = placeStarterBalls,
  [609] = yieldFollowerCheck,
  [698] = followerIsEventTrigger,
  [711] = followerInteract,
  [729] = followerIsActive,
  [294] = checkBadge,
  [295] = awardBadge,
  [296] = countBadges,
  [292] = checkRunningShoes,
  [293] = awardRunningShoes,
  [213] = BattleHandlers.trainerBattle,
  [562] = BattleHandlers.multiBattle,
  [220] = BattleHandlers.checkBattleWon,
  [221] = BattleHandlers.staticWildWonOrCaughtCheck,
  [588] = BattleHandlers.latiCaughtCheck,
  [683] = BattleHandlers.getStaticEncounterOutcome,
  [686] = BattleHandlers.fatefulWildBattle,
  [249] = BattleHandlers.rocketTrapBattle,
  [589] = BattleHandlers.wildBattle,
  [251] = BattleHandlers.catchingTutorial,
  [219] = FieldServiceHandlers.whiteout,
  [279] = FieldServiceHandlers.whiteout,
  [810] = FieldServiceHandlers.celebiTimeTravel,
  [746] = hideAuxiliaryUi,
  [747] = showAuxiliaryUi,
  [748] = contextChoice,
  [523] = actorOscillate,
  [561] = FieldServiceHandlers.screenShake,
  [726] = FieldServiceHandlers.processSoundplate,
  [181] = flashEffect,
  [401] = flashAction,
  [402] = defogAction,
  [400] = FieldServiceHandlers.strengthFlagAction,
  [299] = FieldServiceHandlers.checkEscortMode,
  [183] = FieldServiceHandlers.fieldMoveCutIn,
  [560] = FieldServiceHandlers.fieldMoveEffect,
  [598] = FieldServiceHandlers.swapPlayerAndFollower,
  [728] = FieldServiceHandlers.followerFlash,
  [730] = FieldServiceHandlers.followerInactiveOrVisible,
  [731] = FieldServiceHandlers.followerGrowAndShrink,
  [732] = FieldServiceHandlers.followerAddMood,
  [733] = FieldServiceHandlers.partyLeadHasType,
  [734] = FieldServiceHandlers.followerJumpOnSpot,
  [851] = FieldServiceHandlers.bufferCapitalize,
  [852] = FieldServiceHandlers.bufferDeptStoreFloorNo,
  [829] = FieldServiceHandlers.followerIsNextToPlayer,
  [753] = FieldServiceHandlers.rockSmashItemCheck,
  [754] = FieldServiceHandlers.tryHeadbuttEncounter,
  [177] = explicitFieldMove("rock_climb"),
  [178] = explicitFieldMove("surf"),
  [179] = explicitFieldMove("waterfall"),
  [182] = explicitFieldMove("whirlpool"),
  [102] = FieldServiceHandlers.createCameraTarget,
  [103] = FieldServiceHandlers.removeCameraTarget,
  [184] = FieldServiceHandlers.playerOnBikeCheck,
  [185] = FieldServiceHandlers.playerOnBikeSet,
  [186] = FieldServiceHandlers.bikeStateLock,
  [187] = FieldServiceHandlers.playerState,
  [275] = FieldServiceHandlers.martBuy,
  [276] = FieldServiceHandlers.martSpecial,
  [277] = FieldServiceHandlers.martDecoration,
  [278] = FieldServiceHandlers.martSeal,
  [307] = FieldServiceHandlers.propAnimationLoad,
  [310] = FieldServiceHandlers.propAnimationPlayForward,
  [311] = FieldServiceHandlers.propAnimationPlayReverse,
  [379] = FieldServiceHandlers.timeOfDay,
  [484] = FieldServiceHandlers.weekday,
  [436] = FieldServiceHandlers.overworldLeave,
  [142] = GearLowering.getPhoneBookRematch,
  [145] = GearLowering.registerPokegearCard,
  [804] = GearLowering.setPokegearMapUnlockLevel,
  [146] = GearLowering.registerGearNumber,
  [147] = GearLowering.checkRegisteredPhoneNumber,
  [148] = GearLowering.setPhoneTrigger,
  [149] = GearLowering.unsetPhoneCallTrigger,
  [157] = GearLowering.openTownMap,
  [430] = GearLowering.setPhoneCall,
  [431] = GearLowering.runPhoneCall,
  [460] = GearLowering.loadPhoneDat,
  [462] = GearLowering.clearPhoneRematchSeeking,
  [461] = GearLowering.getPhoneContactMsgIds,
  [613] = GearLowering.phoneContactGiftBerry,
  [614] = GearLowering.phoneContactGiftItem,
  [779] = GearLowering.radioMusicIsPlaying,
  [811] = GearLowering.momGiftHead,
  [812] = GearLowering.momGiftTake,
  [813] = GearLowering.momGiftCheck,
  [821] = GearLowering.getBuenasPassword,
  [437] = FieldServiceHandlers.discardValue,
  -- ScrCmd_NopVar490 is essentially a nop over one variable operand
  -- (retail ROM): it shares the
  -- discard_value semantic exactly like opcodes 219/279 share whiteout.
  [490] = FieldServiceHandlers.discardValue,
  [446] = FieldServiceHandlers.currentMapId,
  [489] = FieldServiceHandlers.mysteryGift,
  [487] = FieldServiceHandlers.pokemonCenterHeal,
  [590] = FieldServiceHandlers.trainerCardStars,
  [771] = FieldServiceHandlers.martAthlete,
  [772] = FieldServiceHandlers.martDataCards,
  [782] = FieldServiceHandlers.martSell,
  [834] = FieldServiceHandlers.martAthleteAvailable,
  [835] = FieldServiceHandlers.martCardPrefix,
  -- The source money family (110-115, 360, 368) rides the same field-service
  -- leaf: this chunk sits at LuaJIT's 200-local budget, so the handlers stay
  -- named there and are registered here by reference.
  [110] = FieldServiceHandlers.addMoney,
  [111] = FieldServiceHandlers.subtractMoneyImmediate,
  [360] = FieldServiceHandlers.subtractMoneyVar,
  [112] = FieldServiceHandlers.hasEnoughMoneyImmediate,
  [368] = FieldServiceHandlers.hasEnoughMoneyVar,
  [113] = FieldServiceHandlers.showMoneyBox,
  [114] = FieldServiceHandlers.hideMoneyBox,
  [115] = FieldServiceHandlers.updateMoneyBox,
  -- The transient points window and the Battle Point wallet ride the same
  -- source-service leaf: the window takes a raw type byte plus two value
  -- operands, and the wallet commands take their amounts and answers through
  -- script variables.
  [116] = FieldServiceHandlers.showPointsBox,
  [117] = FieldServiceHandlers.hidePointsBox,
  [118] = FieldServiceHandlers.updatePointsBox,
  [119] = FieldServiceHandlers.getCoinAmount,
  [120] = FieldServiceHandlers.giveCoins,
  [121] = FieldServiceHandlers.takeCoins,
  [569] = FieldServiceHandlers.takeCoinsVar,
  [532] = FieldServiceHandlers.checkCoinsImmediate,
  [533] = FieldServiceHandlers.checkGiveCoins,
  [570] = FieldServiceHandlers.checkCoinsVar,
  [122] = FieldServiceHandlers.giveAthletePoints,
  [123] = FieldServiceHandlers.takeAthletePoints,
  [124] = FieldServiceHandlers.checkAthletePoints,
  -- The specialty-NPC family rides the same source-service leaf for the same
  -- budget reason: the size record, the ribbon reads and names, the effort-value
  -- total, the Kenya Mail checks, the stat judge and the Hidden Power type.
  [390] = FieldServiceHandlers.sizeRecordCompare,
  [391] = FieldServiceHandlers.sizeRecordUpdate,
  [392] = FieldServiceHandlers.bufferMonSize,
  [393] = FieldServiceHandlers.bufferRecordSize,
  [480] = FieldServiceHandlers.monHasRibbon,
  [482] = FieldServiceHandlers.bufferRibbonName,
  [483] = FieldServiceHandlers.evTotal,
  [426] = FieldServiceHandlers.kenyaCheck,
  [781] = FieldServiceHandlers.kenyaCheckPartyOrMailbox,
  [657] = FieldServiceHandlers.statJudge,
  [658] = FieldServiceHandlers.bufferStatName,
  [668] = FieldServiceHandlers.bufferTypeName,
  [670] = FieldServiceHandlers.hiddenPowerType,
  [389] = FieldServiceHandlers.playerHasSpecies,
  [429] = FieldServiceHandlers.countFossils,
  [432] = FieldServiceHandlers.getFossilPokemon,
  [433] = FieldServiceHandlers.getFossilMinimumAmount,
  -- The lottery family rides the same source-service leaf for the same budget
  -- reason: the saved identity get, the two-draw roll, the party-then-box
  -- search and the shared daily variable read.
  [503] = FieldServiceHandlers.lotoIdGet,
  [504] = FieldServiceHandlers.lotoIdSearch,
  [505] = FieldServiceHandlers.lotoIdSet,
  [534] = FieldServiceHandlers.getVar4041,
  [506] = FieldServiceHandlers.bufferBoxMonNick,
  [541] = FieldServiceHandlers.bufferIntEx,
  [403] = FieldServiceHandlers.giveAccessory,
  [404] = FieldServiceHandlers.canGiveAccessory,
  [405] = FieldServiceHandlers.hasAccessoryCount,
  [406] = FieldServiceHandlers.giveContestBackground,
  [407] = FieldServiceHandlers.hasWallpaper,
  [516] = FieldServiceHandlers.bufferFashionName,
  [526] = FieldServiceHandlers.getRandomGivableAccessory,
  [531] = FieldServiceHandlers.bufferBackgroundName,
  [536] = FieldServiceHandlers.takeFashionAccessory,
  [830] = FieldServiceHandlers.checkGiftAccessoriesFull,
  [831] = FieldServiceHandlers.getRandomGiftAccessory,
  [832] = FieldServiceHandlers.checkHasAllBackdrops,
  [833] = FieldServiceHandlers.getRandomMissingBackdrop,
  [848] = FieldServiceHandlers.bufferFashionNameIndef,
  [447] = FieldServiceHandlers.safariZoneAction,
  [507] = FieldServiceHandlers.countPCEmptySpace,
  [824] = FieldServiceHandlers.safariLinkedCheck,
  [713] = FieldServiceHandlers.launchAlphPuzzle,
  [714] = FieldServiceHandlers.openAlphHiddenRoom,
  [716] = FieldServiceHandlers.launchSafariAreaCustomizer,
  [717] = FieldServiceHandlers.launchSafariDecoration,
  [718] = FieldServiceHandlers.bufferSafariObjectName,
  [721] = FieldServiceHandlers.checkSafariObjectPlacement,
  [719] = FieldServiceHandlers.getFacingSafariObject,
  [720] = FieldServiceHandlers.removeSafariObject,
  [791] = FieldServiceHandlers.checkSafariZoneChallengeCompleted,
  [792] = FieldServiceHandlers.updateSafariZoneIGT,
  [785] = FieldServiceHandlers.bugContestAction,
  [786] = FieldServiceHandlers.bugContestWinnerBuffer,
  [787] = FieldServiceHandlers.bugContestJudge,
  [788] = FieldServiceHandlers.bugContestNicknameBuffer,
  [789] = FieldServiceHandlers.bugContestTimeBuffer,
  [790] = FieldServiceHandlers.bugContestRegistered,
  [793] = FieldServiceHandlers.bankTransaction,
  [794] = FieldServiceHandlers.checkBankBalance,
  [795] = FieldServiceHandlers.showSavingsBox,
  [796] = FieldServiceHandlers.hideSavingsBox,
  [797] = FieldServiceHandlers.updateSavingsBox,
  [838] = FieldServiceHandlers.bankOrWalletIsFull,
  [554] = FieldServiceHandlers.getBattlePoints,
  [555] = FieldServiceHandlers.giveBattlePoints,
  [556] = FieldServiceHandlers.takeBattlePoints,
  [557] = FieldServiceHandlers.checkBattlePoints,
}

-- NameRival (143), SetTrainerFlag/ClearTrainerFlag (36/37) and
-- CheckTrainerFlag (38) lower through the cohesive field-service leaf, which
-- keeps their names off this chunk's exhausted 200-local budget. They are
-- single-operand lowerings: 36/37/38 read one ScriptGetVar trainer number into
-- the numeric trainer event flag and 143 blocks on the shared naming screen.
FieldHandlers[36] = FieldServiceHandlers.setTrainerFlag
FieldHandlers[37] = FieldServiceHandlers.clearTrainerFlag
FieldHandlers[38] = FieldServiceHandlers.checkTrainerFlag
FieldHandlers[143] = FieldServiceHandlers.nameRival

-- Source object and travel commands whose operand classes differ from their
-- siblings: ChangeObjectMovement reinitializes the object's own movement with
-- an immediate selector, SetObjectFacingAndUpdateDraw reads both its operands
-- from script variables and redraws immediately, and the dynamic-warp, floor
-- box, elevator and clock commands take ScriptGetVar operands. This chunk sits
-- at LuaJIT's 200-local budget, so they ride the field-service leaf like the
-- other source service commands.
FieldHandlers[109] = FieldServiceHandlers.changeObjectMovement
FieldHandlers[344] = FieldServiceHandlers.setObjectFacingAndUpdateDraw
FieldHandlers[240] = FieldServiceHandlers.setDynamicWarp
FieldHandlers[241] = FieldServiceHandlers.getDynamicWarpFloorNo
FieldHandlers[342] = FieldServiceHandlers.moveWarp
FieldHandlers[242] = FieldServiceHandlers.elevatorCurFloorBox
FieldHandlers[488] = FieldServiceHandlers.elevatorAnim
FieldHandlers[522] = FieldServiceHandlers.getCurrentHour
-- The Battle Tower record-milestone pair and the FLAG_UNK_975 setters ride
-- the same leaf assignment form for the local-budget reason above.
FieldHandlers[414] = FieldServiceHandlers.claimBattleTowerRecordMilestone
FieldHandlers[415] = FieldServiceHandlers.getBattleTowerRecordMilestone
FieldHandlers[520] = FieldServiceHandlers.setFlagUnk975
FieldHandlers[521] = FieldServiceHandlers.clearFlagUnk975
-- The Day Care family rides its own cohesive care leaf for the same budget
-- reason: the buffer and selector operands are ScriptGetVar reads, the result
-- and cost operands are output pointers, and the party-selection pair reuses
-- the shared party-screen nodes with the care context. ScrCmd_
-- CountAliveMonsAndPC (358) is the same conscious party count including every
-- stored PC box mon, which the same deposit screen reads.
FieldHandlers[740] = require("romdump.src.digest.script.lowering.JuiceStandHandlers").juiceStandLaunch
FieldHandlers[741] = require("romdump.src.digest.script.lowering.JuiceStandHandlers").juiceStandOffer
FieldHandlers[358] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").countAliveMonsAndPc
FieldHandlers[312] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").monNicknames
FieldHandlers[313] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").state
FieldHandlers[361] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").retrieveMon
FieldHandlers[367] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").withdrawCost
FieldHandlers[371] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").growth
FieldHandlers[372] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").tailMon
FieldHandlers[373] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").deposit
FieldHandlers[385] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").monStats
FieldHandlers[551] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").choosePartyMon
FieldHandlers[552] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").partySelection
FieldHandlers[365] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").resetEgg
FieldHandlers[366] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").giveEgg
FieldHandlers[387] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").compatibility
FieldHandlers[388] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").checkEgg
FieldHandlers[369] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").hatchAnim
FieldHandlers[776] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").giveTogepiEgg
FieldHandlers[777] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").monIsFromTogepiEgg
FieldHandlers[690] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").sanitizeMon
FieldHandlers[715] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").updateObjects
-- The Summary and move-reminder family: the scripted Summary and its result
-- read, the deletion picker and its result, the relearn eligibility query, and
-- the reminder/tutor application launches with their single result read.
FieldHandlers[352] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").pokemonSummaryScreen
FieldHandlers[353] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").getMoveSelection
FieldHandlers[394] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").openLearnForgetMove
FieldHandlers[395] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").getLearnForgetMoveResult
FieldHandlers[466] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").monHasRelearnableMoves
FieldHandlers[467] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").moveRelearnerInit
FieldHandlers[468] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").moveTutorInit
FieldHandlers[469] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").moveRelearnerGetResult
-- The NPC exchange and loan family: the trade context, its three queries, the
-- blocking exchange, the release, the in-game-trade party picker, and the two
-- loan commands.
FieldHandlers[470] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").loadNpcTrade
FieldHandlers[471] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").offeredSpecies
FieldHandlers[472] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").requestedSpecies
FieldHandlers[612] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").unusedFlag
FieldHandlers[473] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").npcTradeExec
FieldHandlers[474] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").npcTradeEnd
FieldHandlers[566] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").choosePartyMonForTrade
FieldHandlers[362] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").giveLoanMon
FieldHandlers[363] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").checkReturnLoanMon
-- The Frontier move tutor family rides the cohesive care leaf for the same
-- budget reason: the slot, tutor, page and move operands are ScriptGetVar
-- reads, the four result operands are output pointers, and the list menu
-- blocks the script on the generated page.
FieldHandlers[652] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").tutorMoveListPageCount
FieldHandlers[653] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").moveTutorChooseMove
FieldHandlers[654] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").tutorMoveTeachInSlot
FieldHandlers[655] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").tutorMoveGetPrice
FieldHandlers[656] = require("romdump.src.digest.script.lowering.PokemonCareHandlers").monCanLearnHeadbuttFromTutor

-- The gym mechanism family rides the cohesive StoryHandlers leaf for the same
-- local-budget reason: the init commands install their own closed kind, the
-- lift and candle binding carry no operands, the selector-driven commands read
-- literal source bytes, and the winch writes the output variable it names.
FieldHandlers[324] = require("romdump.src.digest.script.lowering.StoryHandlers").violetGymInit
FieldHandlers[325] = require("romdump.src.digest.script.lowering.StoryHandlers").violetGymElevator
FieldHandlers[326] = require("romdump.src.digest.script.lowering.StoryHandlers").azaleaGymInit
FieldHandlers[327] = require("romdump.src.digest.script.lowering.StoryHandlers").azaleaGymSpinarak
FieldHandlers[328] = require("romdump.src.digest.script.lowering.StoryHandlers").azaleaGymSwitch
FieldHandlers[314] = require("romdump.src.digest.script.lowering.StoryHandlers").ecruteakGymInit
FieldHandlers[315] = require("romdump.src.digest.script.lowering.StoryHandlers").ecruteakGymBindCandle
FieldHandlers[316] = require("romdump.src.digest.script.lowering.StoryHandlers").ecruteakGymUnbindCandle
FieldHandlers[317] = require("romdump.src.digest.script.lowering.StoryHandlers").ecruteakGymExtinguishCandle
FieldHandlers[318] = require("romdump.src.digest.script.lowering.StoryHandlers").cianwoodGymInit
FieldHandlers[319] = require("romdump.src.digest.script.lowering.StoryHandlers").cianwoodGymTurnWinch
FieldHandlers[329] = require("romdump.src.digest.script.lowering.StoryHandlers").blackthornGymInit
FieldHandlers[320] = require("romdump.src.digest.script.lowering.StoryHandlers").vermilionGymInit
FieldHandlers[321] = require("romdump.src.digest.script.lowering.StoryHandlers").vermilionGymLockAction
FieldHandlers[322] = require("romdump.src.digest.script.lowering.StoryHandlers").vermilionGymCanCheck
FieldHandlers[323] = require("romdump.src.digest.script.lowering.StoryHandlers").vermilionGymResample
FieldHandlers[330] = require("romdump.src.digest.script.lowering.StoryHandlers").fuchsiaGymInit
FieldHandlers[331] = require("romdump.src.digest.script.lowering.StoryHandlers").viridianGymInit
FieldHandlers[814] = FieldServiceHandlers.setFlag99A
FieldHandlers[459] = require("romdump.src.digest.script.lowering.StoryHandlers").lighthouseLightUp
-- The Rocket hideout's own commands ride the same cohesive leaf: the trap
-- selector and the map event key are ScriptGetVar operands, the alarm and the
-- powered-prop projection carry none, and the costume and inhibit selectors are
-- raw source bytes.
FieldHandlers[708] = require("romdump.src.digest.script.lowering.StoryHandlers").playTrapEffect
FieldHandlers[709] = require("romdump.src.digest.script.lowering.StoryHandlers").playHideoutAlarm
FieldHandlers[710] = require("romdump.src.digest.script.lowering.StoryHandlers").updateMapPropAnimsFromFlag96B
FieldHandlers[530] = require("romdump.src.digest.script.lowering.StoryHandlers").mapEventKeyAction
FieldHandlers[619] = require("romdump.src.digest.script.lowering.StoryHandlers").rocketCostumeFlagCheck
FieldHandlers[620] = require("romdump.src.digest.script.lowering.StoryHandlers").rocketCostumeFlagAction
FieldHandlers[783] = require("romdump.src.digest.script.lowering.StoryHandlers").setFollowMonInhibitState
-- The Hall of Fame entry-count query and the League ending ride the same leaf
-- for the local-budget reason: the count writes the output variable it names,
-- the machine animation reads its party count through ScriptGetVar, and the
-- credits read one raw halfword.
FieldHandlers[550] = require("romdump.src.digest.script.lowering.StoryHandlers").hallOfFameEntryCount
FieldHandlers[481] = require("romdump.src.digest.script.lowering.StoryHandlers").giveRibbon
FieldHandlers[514] = require("romdump.src.digest.script.lowering.StoryHandlers").hallOfFameAnim
FieldHandlers[163] = require("romdump.src.digest.script.lowering.StoryHandlers").hofCredits
FieldHandlers[784] = FieldServiceHandlers.scriptOverlayCmd

-- The seventeen dex entries ride the cohesive PokedexHandlers leaf. This
-- chunk sits at LuaJIT's 200-local budget, so the leaf is referenced
-- through cached inline requires that declare no new locals.
FieldHandlers[243] = require("romdump.src.digest.script.lowering.PokedexHandlers").countJohtoDexSeen
FieldHandlers[244] = require("romdump.src.digest.script.lowering.PokedexHandlers").countJohtoDexOwned
FieldHandlers[245] = require("romdump.src.digest.script.lowering.PokedexHandlers").countNationalDexSeen
FieldHandlers[246] = require("romdump.src.digest.script.lowering.PokedexHandlers").countNationalDexOwned
FieldHandlers[248] = require("romdump.src.digest.script.lowering.PokedexHandlers").getDexEvalResult
FieldHandlers[290] = require("romdump.src.digest.script.lowering.PokedexHandlers").checkPokedex
FieldHandlers[291] = require("romdump.src.digest.script.lowering.PokedexHandlers").givePokedex
FieldHandlers[423] = require("romdump.src.digest.script.lowering.PokedexHandlers").checkJohtoDexComplete
FieldHandlers[424] = require("romdump.src.digest.script.lowering.PokedexHandlers").checkNationalDexComplete
FieldHandlers[476] = require("romdump.src.digest.script.lowering.PokedexHandlers").enablePokedexFormDetection
FieldHandlers[477] = require("romdump.src.digest.script.lowering.PokedexHandlers").natDexFlagAction
FieldHandlers[518] = require("romdump.src.digest.script.lowering.PokedexHandlers").setPartyDeoxysForm
FieldHandlers[545] = require("romdump.src.digest.script.lowering.PokedexHandlers").countUnownLettersRegistered
FieldHandlers[675] = require("romdump.src.digest.script.lowering.PokedexHandlers").updateRotomForm
FieldHandlers[687] = require("romdump.src.digest.script.lowering.PokedexHandlers").setMonSeenFlag
FieldHandlers[707] = require("romdump.src.digest.script.lowering.PokedexHandlers").checkMonSeen
FieldHandlers[770] = require("romdump.src.digest.script.lowering.PokedexHandlers").checkSeenAllLetterUnown

-- The fourteen word entries ride the cohesive EasyChatHandlers leaf. This
-- chunk sits at LuaJIT's 200-local budget, so the leaf is referenced
-- through cached inline requires that declare no new locals.
FieldHandlers[256] = require("romdump.src.digest.script.lowering.EasyChatHandlers").fashionTitleWord
FieldHandlers[260] = require("romdump.src.digest.script.lowering.EasyChatHandlers").unionOwnChatMessage
FieldHandlers[264] = require("romdump.src.digest.script.lowering.EasyChatHandlers").unionPartnerLanguage
FieldHandlers[441] = require("romdump.src.digest.script.lowering.EasyChatHandlers").nonNpcMessageEasyChat
FieldHandlers[442] = require("romdump.src.digest.script.lowering.EasyChatHandlers").msgBoxEasyChat
FieldHandlers[443] = require("romdump.src.digest.script.lowering.EasyChatHandlers").frontierOpponentIntro
FieldHandlers[492] = require("romdump.src.digest.script.lowering.EasyChatHandlers").promptEasyChatOneWord
FieldHandlers[493] = require("romdump.src.digest.script.lowering.EasyChatHandlers").promptEasyChat
FieldHandlers[494] = require("romdump.src.digest.script.lowering.EasyChatHandlers").bufferEasyChatWord
FieldHandlers[498] = require("romdump.src.digest.script.lowering.EasyChatHandlers").primoPasswordCheck1
FieldHandlers[499] = require("romdump.src.digest.script.lowering.EasyChatHandlers").primoPasswordCheck2
-- The local avatar and article-bearing trainer-text entries ride the
-- cohesive FieldServiceHandlers leaf with the other service lowerings.
FieldHandlers[201] = FieldServiceHandlers.bufferUnionAvatarClass
FieldHandlers[287] = FieldServiceHandlers.bufferUnionAvatarChoices
FieldHandlers[288] = FieldServiceHandlers.unionAvatarChoiceClass
FieldHandlers[289] = FieldServiceHandlers.setUnionAvatar
FieldHandlers[558] = FieldServiceHandlers.unionAvatarChoiceSprite
FieldHandlers[849] = FieldServiceHandlers.bufferTrainerClassNameIndefinite
FieldHandlers[538] = require("romdump.src.digest.script.lowering.EasyChatHandlers").unlockRandomTrendySaying
FieldHandlers[540] = require("romdump.src.digest.script.lowering.EasyChatHandlers").checkAllTrendySayingsUnlocked
FieldHandlers[571] = require("romdump.src.digest.script.lowering.EasyChatHandlers").checkEasyChatWordsMatchFixedPhrase
FieldHandlers[681] = require("romdump.src.digest.script.lowering.EasyChatHandlers").editBattleGreeting
FieldHandlers[809] = require("romdump.src.digest.script.lowering.EasyChatHandlers").showTrainerHouseIntroMessage

return FieldHandlers
