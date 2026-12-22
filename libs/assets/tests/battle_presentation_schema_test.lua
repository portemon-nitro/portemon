-- Runtime-facing validation for the battle presentation family: the
-- staged global manifest, one composed scene record, and exact launch
-- demands. Fixtures are synthetic; the ROM suite proves the staged
-- compiler output satisfies the same contract.

local Assert = require("tests.support.Assert")
local Schema = require("libs.assets.src.battle.BattlePresentationSchema")
local ParticlesFixture = require("tests.support.BattleEncounterParticlesFixture")

local T = {}

local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local manifest = ManifestFixture.coreManifest
local makeIntroMusic = ManifestFixture.makeIntroMusic
local scriptMessageProgramContext = ManifestFixture.scriptMessageProgramContext

function T.transition_routes_require_semantic_context_and_staged_resources()
  local missingResource = manifest()
  missingResource.transitions.routes["trainer/red"].assetGroups.sprite.palette = "missing"
  Assert.isFalse(Schema.isValidManifest(missingResource), "transition asset groups must reference staged resources")

  local nativeInput = manifest()
  nativeInput.transitions.routes["trainer/red"].sourceSelector = 46
  Assert.isFalse(Schema.isValidManifest(nativeInput), "transition routes must not expose native selector indexes")
end

function T.animation_frames_require_integer_translation()
  local valid = manifest()
  local validResult, validError = Schema.isValidManifest(valid)
  Assert.isTrue(
    validResult,
    "the manifest carries explicit zero translation where frames are static: " .. tostring(validError)
  )

  local missing = manifest()
  missing.hud.cursor.animations[1].frames[1].x = nil
  Assert.isFalse(Schema.isValidManifest(missing), "animation translation is required even when it is zero")

  local fractional = manifest()
  fractional.hud.cursor.animations[1].frames[1].y = 0.5
  Assert.isFalse(Schema.isValidManifest(fractional), "animation translation must be integer pixels")
end

function T.wild_fallback_routes_require_the_staged_cell_grid_order_contract()
  local valid = manifest()
  local key = "transition/data/wild-cell-grid-orders/test"
  valid.resources[key] = {
    kind = "transition-data",
    contentIdentity = string.rep("a", 40),
    format = "hgss-wild-cell-grid-orders-v1",
    geometry = { gridWidth = 8, gridHeight = 6, orderCount = 24 },
    path = "data/generated/battle/resources/wild-cell-grid-orders.lua",
  }
  local route = valid.transitions.routes["trainer/red"]
  route.role = "plain-wild-fallback"
  route.resources[#route.resources + 1] = key
  route.assetGroups.wildCellOrders = key
  local admission = valid.coverage["transition/trainer/red"]
  admission.resources[#admission.resources + 1] = key
  admission.operations[1] = "plain-wild-fallback"
  local routeValid, routeError = Schema.isValidManifest(valid)
  Assert.isTrue(
    routeValid,
    "plain wild routes load strict producer-staged retail cell orders: " .. tostring(routeError)
  )

  local missing = manifest()
  missing.transitions.routes["trainer/red"].role = "plain-wild-fallback"
  Assert.isFalse(Schema.isValidManifest(missing), "wild routes cannot omit source cell grid orders")

  local malformed = manifest()
  malformed.resources[key] = {
    kind = "transition-data",
    contentIdentity = string.rep("a", 40),
    format = "hgss-wild-cell-grid-orders-v1",
    geometry = { gridWidth = 8, gridHeight = 5, orderCount = 24 },
    path = "data/generated/battle/resources/wild-cell-grid-orders.lua",
  }
  Assert.isFalse(
    Schema.isValidManifest(malformed),
    "wild cell order geometry rejects mismatched retail grid dimensions"
  )
end

function T.trainer_pictures_validate_semantic_role_selectors_and_staged_images()
  Assert.isTrue(
    pcall(Schema.assertTrainerPicture, ManifestFixture.trainerPictureRecord("front:YOUNGSTER")),
    "semantic front trainer leaf images validate"
  )
  Assert.isTrue(
    pcall(Schema.assertTrainerPicture, ManifestFixture.trainerPictureRecord("back:PKMN_TRAINER_ETHAN")),
    "player backpic leaf images validate"
  )

  local badDrawable = ManifestFixture.trainerPictureRecord("front:YOUNGSTER")
  badDrawable.entry.drawableKey = "trainer:front:POKEBALL"
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, badDrawable),
    "a trainer selector cannot point at another drawable identity"
  )

  local missingOffset = ManifestFixture.trainerPictureRecord("front:YOUNGSTER")
  missingOffset.entry.rasterOffset = nil
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, missingOffset),
    "trainer pictures require their source raster offset"
  )

  local missingAnimation = ManifestFixture.trainerPictureRecord("front:YOUNGSTER")
  missingAnimation.entry.animation = nil
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, missingAnimation),
    "every trainer picture retains its source frame sequence"
  )
  local fractionalOffset = ManifestFixture.trainerPictureRecord("front:YOUNGSTER")
  fractionalOffset.entry.rasterOffset.x = -40.5
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, fractionalOffset),
    "trainer raster offsets are integer source coordinates"
  )
  local foreignImage = ManifestFixture.trainerPictureRecord("front:YOUNGSTER")
  foreignImage.entry.image = "assets/generated/battle/trainer-pictures/front-LEADER_FALKNER-0.g4im"
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, foreignImage),
    "a trainer leaf never stages through a sibling selector prefix"
  )
end

function T.trainer_picture_sequences_validate_ordered_staged_source_frames()
  local leafPrefix = "assets/generated/battle/trainer-pictures/back-PKMN_TRAINER_ETHAN"
  local image0 = leafPrefix .. "-0.g4im"
  local image1 = leafPrefix .. "-1.g4im"
  local sequenceImage = leafPrefix .. "-sequence-1-frame-0.g4im"
  local function frameSourceIndices(image)
    return {
      format = "source-index-rgba8",
      plane = "mainObj",
      width = 8,
      height = 8,
      variants = {
        ["slot:48"] = {
          path = image:gsub("%.g4im$", "-slot48.rgba8"),
          firstSlot = 48,
        },
      },
    }
  end
  local function leafRecord(entry)
    return {
      schema = Schema.TRAINER_PICTURE_SCHEMA,
      selector = "back:PKMN_TRAINER_ETHAN",
      catalogIdentity = "synthetic-catalog",
      entry = entry,
    }
  end
  local function entryFixture()
    local frames = {
      {
        drawableKey = "trainer:back:PKMN_TRAINER_ETHAN",
        image = image0,
        rasterOffset = { x = -40, y = -40 },
        durationTicks = 2,
        sourceFrame = 0,
        userAttr = 0,
        sourceIndices = frameSourceIndices(image0),
      },
      {
        drawableKey = "trainer:back:PKMN_TRAINER_ETHAN:frame:1",
        image = image1,
        rasterOffset = { x = -24, y = -40 },
        durationTicks = 5,
        sourceFrame = 1,
        userAttr = 1,
        sourceIndices = frameSourceIndices(image1),
      },
    }
    return {
      drawableKey = "trainer:back:PKMN_TRAINER_ETHAN",
      image = image0,
      width = 8,
      height = 8,
      rasterOffset = { x = -40, y = -40 },
      paletteSource = {
        words = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
      },
      animation = {
        sourceSequence = 0,
        playMode = "forward_loop",
        loopStartFrameIdx = 0,
        frames = frames,
        sequences = {
          { sourceSequence = 0, playMode = "forward_loop", loopStartFrameIdx = 0, frames = frames },
          {
            sourceSequence = 1,
            playMode = "forward",
            loopStartFrameIdx = 0,
            frames = {
              {
                drawableKey = "trainer:back:PKMN_TRAINER_ETHAN:sequence:1:frame:0",
                image = sequenceImage,
                rasterOffset = { x = -40, y = -40 },
                durationTicks = 3,
                sourceFrame = 0,
                userAttr = 0xFFF,
                sourceIndices = frameSourceIndices(sequenceImage),
              },
            },
          },
        },
      },
      throwOffsets = {
        { x = 0, y = 128 },
        { x = -34, y = 4 },
        { x = -28, y = -11 },
        { x = 50, y = -12 },
        { x = 32767, y = 32767 },
        { x = 32767, y = 32767 },
      },
    }
  end
  local validResult, validError = pcall(Schema.assertTrainerPicture, leafRecord(entryFixture()))
  Assert.isTrue(
    validResult,
    "two source-order trainer frames and their leaf image closure validate: " .. tostring(validError)
  )

  local missingEntry = entryFixture()
  missingEntry.animation.frames[2].image = "assets/generated/battle/missing-trainer-frame.g4im"
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, leafRecord(missingEntry)),
    "every source frame image must stage under the leaf prefix"
  )

  local duplicateEntry = entryFixture()
  duplicateEntry.animation.frames[2].sourceFrame = 0
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, leafRecord(duplicateEntry)),
    "source frame indices are unique and ordered"
  )

  local invalidEntry = entryFixture()
  invalidEntry.animation.frames[2].durationTicks = 0.5
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, leafRecord(invalidEntry)),
    "source frame durations are integer ticks"
  )

  local invalidAttrEntry = entryFixture()
  invalidAttrEntry.animation.sequences[2].frames[1].userAttr = -1
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, leafRecord(invalidAttrEntry)),
    "UAAT values are unsigned source integers"
  )

  local oversizedAttrEntry = entryFixture()
  oversizedAttrEntry.animation.sequences[2].frames[1].userAttr = 0x100000000
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, leafRecord(oversizedAttrEntry)),
    "UAAT values fit their source u32 representation"
  )

  local missingSequenceEntry = entryFixture()
  missingSequenceEntry.animation.sequences[2].frames[1].image =
    "assets/generated/battle/missing-trainer-sequence-frame.g4im"
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, leafRecord(missingSequenceEntry)),
    "every selected source sequence frame must stage under the leaf prefix"
  )

  local skippedSequenceEntry = entryFixture()
  skippedSequenceEntry.animation.sequences[2].sourceSequence = 2
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, leafRecord(skippedSequenceEntry)),
    "source sequence IDs remain ordered and explicit"
  )

  local missingAnchorEntry = entryFixture()
  missingAnchorEntry.throwOffsets = nil
  Assert.isFalse(
    pcall(Schema.assertTrainerPicture, leafRecord(missingAnchorEntry)),
    "animated backpics require source throw attachments"
  )
end

function T.battle_ball_frames_validate_ordered_semantic_drawables_and_staged_images()
  local valid = ManifestFixture.ballRecord("ball:POKE_BALL")
  Assert.isTrue(pcall(Schema.assertBall, valid), "the source-shaped ball frame leaf validates")
  local missingImage = ManifestFixture.ballRecord("ball:POKE_BALL")
  missingImage.entry.frames[1].image = "assets/generated/battle/missing.g4im"
  Assert.isFalse(pcall(Schema.assertBall, missingImage), "ball frames must stage under the item-owned leaf prefix")
  local wrongFrame = ManifestFixture.ballRecord("ball:POKE_BALL")
  wrongFrame.entry.frames[1].drawableKey = "battle-ball:POKE_BALL:1"
  Assert.isFalse(pcall(Schema.assertBall, wrongFrame), "ball frame drawables follow the zero-based source order")
  local foreignImage = ManifestFixture.ballRecord("ball:POKE_BALL")
  foreignImage.entry.frames[1].image = "assets/generated/battle/balls/GREAT_BALL-0.g4im"
  Assert.isFalse(pcall(Schema.assertBall, foreignImage), "a ball leaf never stages through a sibling item prefix")
end

-- The ball's opening animation is part of its leaf contract: the source
-- cells, their order, and their frame durations stage beside the throw
-- frames so the runtime never invents an open beat.
function T.battle_ball_opening_animation_carries_ordered_source_cells()
  local valid = ManifestFixture.ballRecord("ball:POKE_BALL")
  Assert.isTrue(pcall(Schema.assertBall, valid), "the source-shaped ball opening leaf validates")
  local missingDuration = ManifestFixture.ballRecord("ball:POKE_BALL")
  missingDuration.entry.opening.frames[1].durationTicks = nil
  Assert.isFalse(pcall(Schema.assertBall, missingDuration), "opening frames keep their source durations")
  local wrongCell = ManifestFixture.ballRecord("ball:POKE_BALL")
  wrongCell.entry.opening.frames[2].drawableKey = "battle-ball-open:POKE_BALL:0"
  Assert.isFalse(pcall(Schema.assertBall, wrongCell), "opening cells follow their zero-based source order")
  local foreignPrefix = ManifestFixture.ballRecord("ball:POKE_BALL")
  foreignPrefix.entry.opening.frames[1].image = "assets/generated/battle/balls/GREAT_BALL-open-0.g4im"
  Assert.isFalse(pcall(Schema.assertBall, foreignPrefix), "opening cells never stage through a sibling item prefix")
  local emptyOpening = ManifestFixture.ballRecord("ball:POKE_BALL")
  emptyOpening.entry.opening.frames = {}
  Assert.isFalse(pcall(Schema.assertBall, emptyOpening), "a ball leaf stages its opening animation or none")
end

function T.transition_routes_accept_strict_normalized_camera_task_data()
  local valid = manifest()
  local poses = {}
  for index = 1, 16 do
    poses[index] = {
      distanceFx32 = 2731713,
      angleXRaw = 54786,
      angleYRaw = 0,
      perspectiveRaw = 1473,
      waitTicks = 4,
    }
  end
  valid.transitions.routes["trainer/red"].task = {
    kind = "field-camera-pose-sequence",
    parameters = {
      poses = poses,
      fadeTicks = 10,
      graphicsMode = { mode = 3, bank = 15 },
    },
  }
  Assert.isTrue(Schema.isValidManifest(valid), "a source-normalized task and its typed parameters are valid")

  local missingPose = manifest()
  missingPose.transitions.routes["trainer/red"].task = {
    kind = "field-camera-pose-sequence",
    parameters = { poses = {}, fadeTicks = 10, graphicsMode = { mode = 3, bank = 15 } },
  }
  Assert.isFalse(Schema.isValidManifest(missingPose), "camera task schema requires the complete source pose sequence")

  local nativeId = manifest()
  nativeId.transitions.routes["trainer/red"].task = {
    kind = "field-camera-pose-sequence",
    callback = 34,
    parameters = {
      poses = poses,
      fadeTicks = 10,
      graphicsMode = { mode = 3, bank = 15 },
    },
  }
  Assert.isFalse(
    Schema.isValidManifest(nativeId),
    "normalized transition tasks do not publish native callback ordinals"
  )
end

function T.overlay115_task_parameters_are_source_normalized_and_strict()
  local gym = manifest()
  gym.transitions.routes["trainer/red"].task = {
    kind = "overlay115-gym-rival-intro",
    parameters = { endXFx32 = 214 * 4096 },
  }
  local gymValid, gymError = Schema.isValidManifest(gym)
  Assert.isTrue(gymValid, "gym route keeps its source FX32 endpoint: " .. tostring(gymError))

  local elite = manifest()
  elite.transitions.routes["trainer/red"].task = {
    kind = "overlay115-elite-intro",
    parameters = { shakeTicks = 9 },
  }
  Assert.isTrue(Schema.isValidManifest(elite), "elite route keeps its source shake duration")

  local pixels = manifest()
  pixels.transitions.routes["trainer/red"].task = {
    kind = "overlay115-gym-rival-intro",
    parameters = { endXFx32 = 214 },
  }
  Assert.isFalse(Schema.isValidManifest(pixels), "FX32 endpoints are not silently interpreted as pixels")
end

function T.transition_trainer_name_routes_bind_a_semantic_trainer_context()
  local valid = manifest()
  local route = valid.transitions.routes["trainer/red"]
  route.trainer = { key = "will" }
  route.requiredContext = { "battleType", "transitionTrainer" }
  Assert.isTrue(Schema.isValidManifest(valid), "a transition route may bind a source-selected semantic trainer")

  local missingContext = manifest()
  missingContext.transitions.routes["trainer/red"].trainer = { key = "will" }
  Assert.isFalse(
    Schema.isValidManifest(missingContext),
    "a trainer identity requires its typed transitionTrainer context"
  )

  local sourceId = manifest()
  sourceId.transitions.routes["trainer/red"].trainer = { key = "will", trainerId = 0xf5 }
  sourceId.transitions.routes["trainer/red"].requiredContext = { "battleType", "transitionTrainer" }
  Assert.isFalse(Schema.isValidManifest(sourceId), "a native trainer ID cannot enter a transition route")
end

function T.rival_transition_keeps_its_source_name_context_and_route()
  local rival = manifest()
  rival.messages.routes["transition/rival-name"] = {
    template = "transition/trainer-name",
    inputs = { "rivalName" },
  }
  rival.transitions.routes["trainer/red"].requiredContext = { "battleType", "rivalName" }
  rival.transitions.routes["trainer/red"].messages = { "transition/rival-name" }
  Assert.isTrue(
    Schema.isValidManifest(rival),
    "the selector-specific rival-name route keeps its typed source context and normalized message route"
  )
end

function T.red_transition_does_not_require_a_source_absent_name_route()
  local red = manifest()
  local route = red.transitions.routes["trainer/red"]
  route.trainer = { key = "red" }
  route.requiredContext = { "battleType", "transitionTrainer" }
  route.messages = nil
  Assert.isTrue(
    Schema.isValidManifest(red),
    "a typed transition trainer can select the source-authored Red route without a name message"
  )
end

function T.coverage_closes_each_transition_route_with_semantic_resources()
  local missing = manifest()
  missing.coverage["transition/trainer/red"] = nil
  Assert.isFalse(Schema.isValidManifest(missing), "every transition route requires an admission closure")

  local unstaged = manifest()
  unstaged.coverage["transition/trainer/red"].resources[1] = "transition/missing"
  Assert.isFalse(Schema.isValidManifest(unstaged), "transition admission cannot reference an unstaged resource")

  local incomplete = manifest()
  incomplete.coverage["transition/trainer/red"].closureIdentity = "not-a-content-identity"
  Assert.isFalse(Schema.isValidManifest(incomplete), "transition admission requires a closure identity")

  local genericOperation = manifest()
  genericOperation.coverage["transition/trainer/red"].operations = { "transition-route" }
  Assert.isFalse(
    Schema.isValidManifest(genericOperation),
    "transition coverage identifies the source callback's semantic operation"
  )
end

function T.coverage_requires_semantic_menu_message_roots()
  local missingMenu = manifest()
  missingMenu.coverage.command = nil
  Assert.isFalse(Schema.isValidManifest(missingMenu), "every menu route requires an admission closure")

  local missingMessage = manifest()
  missingMessage.coverage["battle/script-message"] = nil
  Assert.isFalse(Schema.isValidManifest(missingMessage), "every semantic message route requires an admission closure")
end

function T.dynamic_menu_asset_roles_require_a_semantic_catalog_binding()
  local missingBinding = manifest()
  missingBinding.menus.routes.command.assetRoles = { "pokemonIcon" }
  missingBinding.coverage.command.assetRoles = { "pokemonIcon" }
  missingBinding.coverage.command.assetBindings = {}
  Assert.isFalse(
    Schema.isValidManifest(missingBinding),
    "a dynamic icon role must identify its semantic selector catalog and context inputs"
  )
end

function T.message_catalog_routes_reference_staged_semantic_banks()
  local incomplete = manifest()
  incomplete.messages.banks.scriptController = 197
  Assert.isFalse(Schema.isValidManifest(incomplete), "message bank role must not expose a native member ID")

  local missingResource = manifest()
  missingResource.messages.banks.scriptController = "message-bank/missing"
  Assert.isFalse(Schema.isValidManifest(missingResource), "message bank roles must reference staged message resources")

  local badRange = manifest()
  badRange.messages.dynamicRoutes.captureShake.maximum = 5
  Assert.isFalse(
    Schema.isValidManifest(badRange),
    "capture shake route must stay within its source-derived record range"
  )
end

function T.message_source_routes_reject_unstaged_and_native_references()
  local missingBank = manifest()
  missingBank.messages.sourceRoutes["battle/script-message"].banks[1] = "message-bank/missing"
  Assert.isFalse(Schema.isValidManifest(missingBank), "source routes must reference staged semantic banks")

  local missingIndex = manifest()
  missingIndex.messages.sourceRoutes["battle/trainer-pair-speech"].resources[1] = "trainer-index/missing"
  Assert.isFalse(Schema.isValidManifest(missingIndex), "trainer pair routes must reference staged decoded indexes")

  local nativeOperand = manifest()
  nativeOperand.messages.sourceRoutes["battle/script-message"].sourceSelector = 19
  Assert.isFalse(Schema.isValidManifest(nativeOperand), "message route runtime data cannot leak a native selector")

  local wrongPlaceholder = manifest()
  wrongPlaceholder.messages.placeholders.species.bank = "message-bank/missing"
  Assert.isFalse(Schema.isValidManifest(wrongPlaceholder), "placeholder roles must reference their staged bank")
end

function T.message_source_routes_may_link_staged_message_selection_routes()
  local linked = manifest()
  local route = linked.messages.sourceRoutes["battle/trainer-pair-speech"]
  route.routes = { "menu/vs-recorder-feedback" }
  route.resources = { "trainer-message-index/offsets", "trainer-message-index/pairs" }
  Assert.isTrue(
    Schema.isValidManifest(linked),
    "message source route dependencies may point at staged normalized message selection routes"
  )
end

function T.unsupported_template_inputs_require_a_reason_without_inventing_an_input()
  local unsupported = manifest()
  unsupported.messages.templateInputs.poffin = { supported = false, reason = "unused-in-HGSS" }
  Assert.isTrue(
    Schema.isValidManifest(unsupported),
    "an explicitly unsupported template input may omit a runtime input and retain its source reason"
  )

  local contradictory = manifest()
  contradictory.messages.templateInputs.poffin = {
    input = "invented-value",
    supported = false,
    reason = "unused-in-HGSS",
  }
  Assert.isFalse(Schema.isValidManifest(contradictory), "unsupported template inputs cannot publish runtime values")
end

function T.script_message_route_binds_record_and_placeholder_inputs_to_battle_context()
  local missing = manifest()
  missing.messages.sourceRoutes["battle/script-message"].programContext = nil
  missing.coverage["battle/script-message"].programContext = nil
  Assert.isFalse(
    Schema.isValidManifest(missing),
    "script-message coverage must bind its record and tag operands to a typed battle context"
  )

  local linked = manifest()
  Assert.isTrue(
    Schema.isValidManifest(linked),
    "the script record, tag schema, context resolvers, and placeholder expansion route form one linked context"
  )

  local missingExpansion = manifest()
  missingExpansion.coverage["battle/script-message"].messageRoutes = {}
  Assert.isFalse(
    Schema.isValidManifest(missingExpansion),
    "script-message coverage must include the linked placeholder expansion route"
  )

  local missingTagResolver = manifest()
  missingTagResolver.messages.tagInputs.move = nil
  Assert.isFalse(Schema.isValidManifest(missingTagResolver), "every tag slot requires its source context resolver")

  local missingTagBuffer = manifest()
  missingTagBuffer.messages.placeholders.move = nil
  missingTagBuffer.messages.placeholderBanks.move = nil
  Assert.isFalse(
    Schema.isValidManifest(missingTagBuffer),
    "every tag slot requires a source message buffer or formatted-template contract"
  )

  local wrongRecordBank = manifest()
  wrongRecordBank.messages.sourceRoutes["battle/script-message"].programContext.record.bank = "message-bank/missing"
  wrongRecordBank.coverage["battle/script-message"].programContext.record.bank = "message-bank/missing"
  Assert.isFalse(Schema.isValidManifest(wrongRecordBank), "script record context must use its staged bank")

  local nativeMessageId = manifest()
  nativeMessageId.messages.sourceRoutes["battle/script-message"].programContext.record.messageId = 197
  Assert.isFalse(Schema.isValidManifest(nativeMessageId), "source message record IDs cannot leak into runtime context")

  local mismatchedCoverage = manifest()
  mismatchedCoverage.coverage["battle/script-message"].programContext = {
    program = "battle-script",
    context = "battle-message",
  }
  Assert.isFalse(Schema.isValidManifest(mismatchedCoverage), "coverage must preserve the linked message context")
end

function T.global_script_message_route_preserves_global_delivery_semantics()
  local candidate = manifest()
  local programContext = scriptMessageProgramContext()
  programContext.delivery = "message-scope-global"
  candidate.messages.sourceRoutes["battle/global-script-message"] = {
    banks = { "message-bank/script-controller" },
    inputs = { "messageRecordReference", "messageTagSymbol", "tagTypedParameters" },
    recordSelection = "literal-at-script-callsite",
    placeholderPlan = "battleMessageTags",
    programContext = programContext,
  }
  candidate.coverage["battle/global-script-message"] = {
    kind = "message-route",
    route = "battle/global-script-message",
    closureIdentity = string.rep("f", 40),
    resources = { "message-bank/script-controller" },
    operations = { "message-route" },
    messageRoutes = { "battle/message-template" },
    programContext = programContext,
  }
  local valid, failure = Schema.isValidManifest(candidate)
  Assert.isTrue(valid, "global script messages preserve their shared tag expansion path: " .. tostring(failure))

  local missingDelivery = manifest()
  local missingContext = scriptMessageProgramContext()
  missingContext.delivery = nil
  missingDelivery.messages.sourceRoutes["battle/global-script-message"] = {
    banks = { "message-bank/script-controller" },
    inputs = { "messageRecordReference", "messageTagSymbol", "tagTypedParameters" },
    recordSelection = "literal-at-script-callsite",
    placeholderPlan = "battleMessageTags",
    programContext = missingContext,
  }
  missingDelivery.coverage["battle/global-script-message"] = {
    kind = "message-route",
    route = "battle/global-script-message",
    closureIdentity = string.rep("f", 40),
    resources = { "message-bank/script-controller" },
    operations = { "message-route" },
    messageRoutes = { "battle/message-template" },
    programContext = missingContext,
  }
  Assert.isFalse(
    Schema.isValidManifest(missingDelivery),
    "global delivery must be explicit in normalized message context"
  )

  local wrongDelivery = manifest()
  local localContext = scriptMessageProgramContext()
  localContext.delivery = "message-scope-local"
  wrongDelivery.messages.sourceRoutes["battle/global-script-message"] = {
    banks = { "message-bank/script-controller" },
    inputs = { "messageRecordReference", "messageTagSymbol", "tagTypedParameters" },
    recordSelection = "literal-at-script-callsite",
    placeholderPlan = "battleMessageTags",
    programContext = localContext,
  }
  wrongDelivery.coverage["battle/global-script-message"] = {
    kind = "message-route",
    route = "battle/global-script-message",
    closureIdentity = string.rep("f", 40),
    resources = { "message-bank/script-controller" },
    operations = { "message-route" },
    messageRoutes = { "battle/message-template" },
    programContext = localContext,
  }
  Assert.isFalse(Schema.isValidManifest(wrongDelivery), "global route cannot claim local message delivery")
end

function T.staged_manifests_validate()
  local valid, failure = Schema.isValidManifest(manifest())
  Assert.isTrue(valid, "a complete staged manifest validates: " .. tostring(failure))
end

function T.evolution_particle_contract_requires_thirteen_ordered_emitters_and_staged_textures()
  Assert.isTrue(
    pcall(Schema.assertEvolution, ManifestFixture.evolutionRecord()),
    "the normalized EvolutionScene SPL payload validates"
  )

  local wrongCount = ManifestFixture.evolutionRecord()
  table.remove(wrongCount.particles.emitters)
  Assert.isFalse(pcall(Schema.assertEvolution, wrongCount), "the payload requires all thirteen retail emitters")

  local wrongOrder = ManifestFixture.evolutionRecord()
  wrongOrder.particles.emitters[1].id = 1
  Assert.isFalse(pcall(Schema.assertEvolution, wrongOrder), "the payload preserves ordered retail emitter IDs")

  local wrongImage = ManifestFixture.evolutionRecord()
  wrongImage.particles.textures[1].image = "assets/generated/battle/source-narc-member-0.g4im"
  Assert.isFalse(pcall(Schema.assertEvolution, wrongImage), "texture paths use the normalized evolution asset contract")
end

function T.evolution_graphics_require_all_visible_source_rasters()
  Assert.isTrue(
    pcall(Schema.assertEvolution, ManifestFixture.evolutionRecord()),
    "all visible EvolutionScene BG rasters validate"
  )

  local missingMenu = ManifestFixture.evolutionRecord()
  missingMenu.graphics.menu = nil
  Assert.isFalse(pcall(Schema.assertEvolution, missingMenu), "the sub-screen menu BG remains in the source contract")

  local wrongSize = ManifestFixture.evolutionRecord()
  wrongSize.graphics.main.height = 256
  Assert.isFalse(pcall(Schema.assertEvolution, wrongSize), "evolution BG rasters match the visible display size")

  local wrongPath = ManifestFixture.evolutionRecord()
  wrongPath.graphics.sub.image = "assets/generated/battle/fallback.g4im"
  Assert.isFalse(pcall(Schema.assertEvolution, wrongPath), "evolution layers use their semantic staged paths")

  local missingCursor = ManifestFixture.evolutionRecord()
  missingCursor.graphics.cursor = nil
  Assert.isFalse(
    pcall(Schema.assertEvolution, missingCursor),
    "the animated retail menu cursor remains in the source contract"
  )

  local wrongCursorFrame = ManifestFixture.evolutionRecord()
  wrongCursorFrame.graphics.cursor.animations.select.frames[2].sourceFrame = 0
  Assert.isFalse(pcall(Schema.assertEvolution, wrongCursorFrame), "cursor select frames preserve source order")

  local missingTextPalette = ManifestFixture.evolutionRecord()
  missingTextPalette.graphics.menuTextPalette = nil
  Assert.isFalse(pcall(Schema.assertEvolution, missingTextPalette), "the EvolutionScene font palette is required")

  local partialTextPalette = ManifestFixture.evolutionRecord()
  table.remove(partialTextPalette.graphics.menuTextPalette.colors)
  Assert.isFalse(
    pcall(Schema.assertEvolution, partialTextPalette),
    "the EvolutionScene font palette carries one complete color bank"
  )
end

function T.text_roles_reject_native_font_ids()
  local leakedSourceId = manifest()
  leakedSourceId.messages.roles.narration.sourceFontId = 1
  Assert.isFalse(
    Schema.isValidManifest(leakedSourceId),
    "runtime text roles expose the resolved font path without native source IDs"
  )
end

function T.audio_roles_reject_native_narration_bank()
  local nativeBank = manifest()
  nativeBank.audioRoles.narrationBank = 197
  Assert.isFalse(Schema.isValidManifest(nativeBank), "runtime audio roles do not expose native narration-bank IDs")
end

function T.trainer_pair_message_route_requires_both_source_index_tables()
  local valid = Schema.isValidManifest(manifest())
  Assert.isTrue(valid, "trainer-pair lookup declares its decoded offset and pair tables")

  local missingPairs = manifest()
  missingPairs.messages.dynamicRoutes.trainerPairSpeech.selection.pairsResource = nil
  Assert.isFalse(Schema.isValidManifest(missingPairs), "trainer-pair selection cannot omit its pair table")

  local wrongStride = manifest()
  wrongStride.messages.dynamicRoutes.trainerPairSpeech.selection.pairSelection.recordStrideBytes = 2
  Assert.isFalse(Schema.isValidManifest(wrongStride), "trainer-pair rows retain the source four-byte stride")
end

function T.intro_music_requires_source_routes_without_audio_closures()
  local valid = manifest()
  valid.audioRoles.introMusic = makeIntroMusic()
  Assert.isTrue(
    Schema.isValidManifest(valid),
    "source-normalized intro music routes validate without compiled closures"
  )

  local withClosures = manifest()
  withClosures.audioRoles.introMusic = makeIntroMusic()
  withClosures.audioRoles.introMusic.sequenceClosures = {
    ["audio/sequence/SEQ_GS_VS_NORAPOKE"] = {
      bankKey = "audio/bank/content/" .. string.rep("a", 40),
      player = { volume = 100, channelPriority = 64, playerPriority = 64 },
      sampleKeys = { "audio/sample/content/" .. string.rep("b", 40) },
      closureIdentity = string.rep("c", 40),
    },
  }
  Assert.isFalse(Schema.isValidManifest(withClosures), "compiled audio closures are rejected from the shared core")

  local missingRoutes = manifest()
  missingRoutes.audioRoles.introMusic = makeIntroMusic()
  missingRoutes.audioRoles.introMusic.routes = {}
  Assert.isFalse(Schema.isValidManifest(missingRoutes), "the core keeps its semantic music routes")

  local missingSourceRoutes = manifest()
  missingSourceRoutes.audioRoles.introMusic = makeIntroMusic()
  missingSourceRoutes.audioRoles.introMusic.sourceRoutes = {}
  Assert.isFalse(Schema.isValidManifest(missingSourceRoutes), "the core keeps the source route correspondence")

  local badSequenceKey = manifest()
  badSequenceKey.audioRoles.introMusic = makeIntroMusic()
  badSequenceKey.audioRoles.introMusic.routes[1].sequenceKey = "audio/sequence/lower case"
  Assert.isFalse(Schema.isValidManifest(badSequenceKey), "selected sequences keep their semantic keys")

  for _, field in ipairs({ "categoryId", "sequenceId", "bankId", "playerId" }) do
    local nativeId = manifest()
    nativeId.audioRoles.introMusic = makeIntroMusic()
    nativeId.audioRoles.introMusic[field] = 1
    Assert.isFalse(Schema.isValidManifest(nativeId), "intro music runtime records reject native " .. field)
  end
end

-- The minimized shared core carries menu, HUD, messages, transition
-- selection, and semantic music routes without the detached trainer,
-- ball, and evolution sections and without compiled audio closures.
-- Each detached family validates through its own standalone record
-- instead of the global manifest.
function T.core_manifest_excludes_detached_families_and_audio_closures()
  Assert.isTrue(type(Schema.assertTrainerPicture) == "function", "trainer pictures validate as standalone leaf records")
  Assert.isTrue(type(Schema.assertBall) == "function", "ball records validate as standalone leaf records")
  Assert.isTrue(type(Schema.assertEvolution) == "function", "evolution validates as one standalone leaf record")
  local core = manifest()
  core.trainerPictures = nil
  core.battleBalls = nil
  core.evolutionParticles = nil
  core.evolutionGraphics = nil
  local music = makeIntroMusic()
  music.sequenceClosures = nil
  core.audioRoles.introMusic = music
  local valid, failure = Schema.isValidManifest(core)
  Assert.isTrue(valid, "the shared core validates without detached families or audio closures: " .. tostring(failure))
  local produced = makeIntroMusic()
  Assert.deepEqual(core.audioRoles.introMusic.routes, produced.routes, "the core keeps the semantic music routes")
  Assert.deepEqual(
    core.audioRoles.introMusic.sourceRoutes,
    produced.sourceRoutes,
    "the core keeps the source route correspondence"
  )
  Assert.deepEqual(
    core.audioRoles.introMusic.selectionRules,
    produced.selectionRules,
    "music selection semantics are unchanged"
  )
  Assert.deepEqual(
    core.audioRoles.introMusic.selectionSound,
    produced.selectionSound,
    "the core keeps the selection sound key"
  )
end

function T.resources_require_decoded_cache_payloads()
  local incomplete = manifest()
  incomplete.resources["synthetic-transition-palette"].path = "assets/generated/battle/palette.bin"
  Assert.isFalse(
    Schema.isValidManifest(incomplete),
    "resource descriptors identify owned decoded payloads inside the battle cache"
  )
end

function T.particle_resources_require_emitter_and_texture_counts()
  local missing = manifest()
  missing.resources["transition/particle/synthetic"].geometry.textureCount = nil
  Assert.isFalse(Schema.isValidManifest(missing), "particle set descriptors count their staged textures")

  local negative = manifest()
  negative.resources["transition/particle/synthetic"].geometry.emitterCount = -1
  Assert.isFalse(Schema.isValidManifest(negative), "particle set descriptors cannot publish negative emitter counts")
end

function T.effect_resources_accept_every_emitted_semantic_kind()
  for index, kind in ipairs({ "particle-emitter", "multi-cell", "multi-cell-animation" }) do
    local candidate = manifest()
    local contentIdentity = string.rep(tostring(index), 40)
    local key = "battle/effect-resource/" .. contentIdentity
    candidate.resources[key] = {
      kind = kind,
      contentIdentity = contentIdentity,
      format = "battle-effect-resource-v1",
      geometry = {},
      path = "data/generated/battle/resources/effect/content/" .. contentIdentity .. ".lua",
    }
    local valid, failure = Schema.isValidManifest(candidate)
    Assert.isTrue(valid, kind .. " is a producer-emitted semantic resource kind: " .. tostring(failure))
  end

  local unknown = manifest()
  unknown.resources["battle/effect-resource/unknown"] = {
    kind = "future-resource",
    contentIdentity = string.rep("4", 40),
    format = "battle-effect-resource-v1",
    geometry = {},
    path = "data/generated/battle/resources/effect/content/unknown.lua",
  }
  Assert.isFalse(Schema.isValidManifest(unknown), "the resource-kind allowlist remains closed")
end

function T.manifests_reject_missing_roles_and_bad_geometry()
  local missing = manifest()
  missing.hud.arrow = nil
  Assert.isFalse(Schema.isValidManifest(missing), "a manifest without its arrow role never validates")
  local missingDoubles = manifest()
  missingDoubles.hud.doubles = nil
  Assert.isFalse(
    Schema.isValidManifest(missingDoubles),
    "a manifest without its doubled health-box family never validates"
  )
  local badCell = manifest()
  badCell.hud.player.cells[1].objs[1].width = 0 - (0 / 0)
  Assert.isFalse(Schema.isValidManifest(badCell), "NaN sprite geometry never validates")
  local negative = manifest()
  negative.hud.player.cells[1].objs[1].width = -1
  Assert.isFalse(Schema.isValidManifest(negative), "negative sprite dimensions never validate")
  local unknown = manifest()
  unknown.audioRoles = { wild = "SEQ_MISSING" }
  Assert.isFalse(Schema.isValidManifest(unknown), "an incomplete audio role map never validates")
  local foreign = manifest()
  foreign.extraNative = { memberId = 3 }
  Assert.isFalse(Schema.isValidManifest(foreign), "native-shaped extension data never validates")
  local stale = manifest()
  stale.schema = "g4-battle-presentation-v1"
  Assert.isFalse(Schema.isValidManifest(stale), "an old catalog schema never validates as current")
end

function T.consumed_lower_obj_sprites_require_source_index_descriptors()
  local valid = manifest()
  local cursor = valid.hud.cursor
  local cursorSource = cursor.sourceIndices
  local cursorGeometry = valid.menus.images[cursor.image]
  local gauge = valid.hud.partyGauges[1]
  local gaugeSource = gauge.sourceIndices
  local gaugeGeometry = valid.menus.images[gauge.image]
  local result, failure = Schema.isValidManifest(valid)
  Assert.isTrue(result, "consumed lower OBJ source indices validate: " .. tostring(failure))
  Assert.deepEqual(
    { cursorSource.plane, cursorSource.width, cursorSource.height },
    { "subObj", cursorGeometry.width, cursorGeometry.height },
    "the consumed cursor map names its native plane and exact source extent"
  )
  Assert.deepEqual(
    { gaugeSource.plane, gaugeSource.width, gaugeSource.height },
    { "subObj", gaugeGeometry.width, gaugeGeometry.height },
    "the consumed gauge map names its native plane and exact source extent"
  )

  local missing = manifest()
  missing.hud.cursor.sourceIndices = nil
  Assert.isFalse(Schema.isValidManifest(missing), "the consumed keypad cursor requires source palette indices")

  local wrongPlane = manifest()
  wrongPlane.hud.cursor.sourceIndices.plane = "mainObj"
  Assert.isFalse(Schema.isValidManifest(wrongPlane), "the consumed cursor map identifies SUB_OBJ")

  local mismatchedExtent = manifest()
  mismatchedExtent.hud.partyGauges[1].sourceIndices.width = gaugeGeometry.width + 1
  Assert.isFalse(Schema.isValidManifest(mismatchedExtent), "the consumed gauge map matches its source art extent")
end

function T.party_gauge_families_require_four_state_cells_and_animations()
  local valid = manifest()
  local result, failure = Schema.isValidManifest(valid)
  Assert.isTrue(result, "the staged gauge families validate: " .. tostring(failure))

  local shortCells = manifest()
  shortCells.hud.partyGauges[1].cells[4] = nil
  Assert.isFalse(Schema.isValidManifest(shortCells), "gauge families carry four state cells")

  local shortAnims = manifest()
  shortAnims.hud.partyGauges[2].animations[4] = nil
  Assert.isFalse(Schema.isValidManifest(shortAnims), "gauge families carry four state animations")

  local remapped = manifest()
  remapped.hud.partyGauges[1].animations[3].frames[1].cell = 3
  Assert.isFalse(Schema.isValidManifest(remapped), "gauge state animations hold their own state cell")
end

function T.trainer_source_index_variants_bind_context_to_physical_slots()
  local valid = ManifestFixture.trainerPictureRecord("back:PKMN_TRAINER_ETHAN")
  local sourceIndices = valid.entry.animation.sequences[1].frames[1].sourceIndices
  sourceIndices.variants = {
    ["slot:96"] = {
      path = "assets/generated/battle/trainer-index-slot96.rgba8",
      firstSlot = 96,
    },
  }
  local result, failure = pcall(Schema.assertTrainerPicture, valid)
  Assert.isTrue(result, "a context-selected immutable physical-slot map validates: " .. tostring(failure))

  local invalidSelector = ManifestFixture.trainerPictureRecord("back:PKMN_TRAINER_ETHAN")
  local invalidIndices = invalidSelector.entry.animation.sequences[1].frames[1].sourceIndices
  invalidIndices.variants = {
    ["arbitrary-layout"] = {
      path = "assets/generated/battle/trainer-index-arbitrary.rgba8",
      firstSlot = 80,
    },
  }
  Assert.isFalse(pcall(Schema.assertTrainerPicture, invalidSelector), "layout variants use semantic selectors")

  local invalidRange = ManifestFixture.trainerPictureRecord("back:PKMN_TRAINER_ETHAN")
  local outOfRange = invalidRange.entry.animation.sequences[1].frames[1].sourceIndices
  outOfRange.variants = {
    ["slot:216"] = {
      path = "assets/generated/battle/trainer-index-slot216.rgba8",
      firstSlot = 216,
    },
  }
  Assert.isFalse(pcall(Schema.assertTrainerPicture, invalidRange), "layout palette banks stay inside MAIN_OBJ capacity")

  local ballVariant = ManifestFixture.ballRecord("ball:POKE_BALL")
  local ballIndices = ballVariant.entry.frames[1].sourceIndices
  ballIndices.variants = {
    ["slot:96"] = {
      path = "assets/generated/battle/ball-index-slot96.rgba8",
      firstSlot = 96,
    },
  }
  Assert.isTrue(
    pcall(Schema.assertBall, ballVariant),
    "a ball palette layout variant follows the accepted physical slot"
  )
end

function T.health_box_patch_spans_are_complete_and_stay_in_character_tile_units()
  local missing = manifest()
  missing.hud.patchSpans = nil
  Assert.isFalse(Schema.isValidManifest(missing), "the manifest includes source HUD patch spans")

  local valid = manifest()
  local sourceSpans = require("romdump.src.config.BattlePresentationSources").HUD_PATCH_SPANS
  valid.hud.patchSpans = sourceSpans
  Assert.isTrue(Schema.isValidManifest(valid), "source tile spans normalize into runtime character-buffer units")

  local incompleteNumbers = manifest()
  local numberSpans = {}
  for category, records in pairs(sourceSpans) do
    numberSpans[category] = records
  end
  numberSpans.currentHp = { sourceSpans.currentHp[1], sourceSpans.currentHp[2] }
  incompleteNumbers.hud.patchSpans = numberSpans
  Assert.isFalse(Schema.isValidManifest(incompleteNumbers), "HP numeral spans cover all six native side types")

  local invalidNumberTile = manifest()
  local invalidNumberSpans = {}
  for category, records in pairs(sourceSpans) do
    invalidNumberSpans[category] = records
  end
  invalidNumberSpans.maximumHp = { { sideType = 0, tile = 1022, count = 3 }, unpack(sourceSpans.maximumHp, 2) }
  invalidNumberTile.hud.patchSpans = invalidNumberSpans
  Assert.isFalse(Schema.isValidManifest(invalidNumberTile), "HP numeral spans stay within character tile bounds")

  local physicalOffset = manifest()
  physicalOffset.hud.patchSpans = {
    hp = { { sideType = 0, spans = { { offset = 0x4E0, size = 0 } } } },
    experience = {},
  }
  Assert.isFalse(Schema.isValidManifest(physicalOffset), "byte offsets and physical partial span tables are rejected")

  local incomplete = manifest()
  incomplete.hud.patchSpans = {
    hp = { { sideType = 0, spans = { { tile = 39, count = 0 }, { tile = 97, count = 6 } } } },
    experience = { { tile = 51, count = 5 }, { tile = 112, count = 7 } },
  }
  Assert.isFalse(Schema.isValidManifest(incomplete), "every semantic side type has its own complete patch map")
end

function T.double_player_mode_patch_spans_require_native_tiles_for_both_rows()
  local sourceSpans = require("romdump.src.config.BattlePresentationSources").HUD_PATCH_SPANS
  local valid = manifest()
  valid.hud.patchSpans = sourceSpans
  Assert.isTrue(Schema.isValidManifest(valid), "both double-player mode rows publish native character patches")

  local missing = manifest()
  local patchSpans = {}
  for key, value in pairs(sourceSpans) do
    patchSpans[key] = value
  end
  patchSpans.playerDoubleMode = { sourceSpans.playerDoubleMode[1] }
  missing.hud.patchSpans = patchSpans
  Assert.isFalse(Schema.isValidManifest(missing), "double-player mode patches cover both player rows")

  local badComponent = manifest()
  local invalidModes = { sourceSpans.playerDoubleMode[1], sourceSpans.playerDoubleMode[2] }
  invalidModes[1] = {
    sideType = 2,
    gauge = { { tile = 38, sourceTile = 78 }, unpack(sourceSpans.playerDoubleMode[1].gauge, 2) },
    numbers = sourceSpans.playerDoubleMode[1].numbers,
  }
  patchSpans = {}
  for key, value in pairs(sourceSpans) do
    patchSpans[key] = value
  end
  patchSpans.playerDoubleMode = invalidModes
  badComponent.hud.patchSpans = patchSpans
  Assert.isFalse(Schema.isValidManifest(badComponent), "native mode patches use staged component tiles")
end

function T.manifests_require_catalog_identity_and_source_backed_sections()
  local missingIdentity = manifest()
  missingIdentity.catalogIdentity = nil
  Assert.isFalse(Schema.isValidManifest(missingIdentity), "a staged catalog identifies its exact ROM bytes")
  local emptyLayouts = manifest()
  emptyLayouts.layouts = {}
  Assert.isFalse(Schema.isValidManifest(emptyLayouts), "an empty layout section never claims catalog readiness")
  local emptyMessages = manifest()
  emptyMessages.messages.entries = {}
  Assert.isFalse(Schema.isValidManifest(emptyMessages), "an empty message section never claims catalog readiness")
  local oldShape = manifest()
  oldShape.command = oldShape.menus.command
  Assert.isFalse(Schema.isValidManifest(oldShape), "old flat menu fields are rejected by the v2 contract")
end

function T.menu_feedback_patches_are_normalized_screen_assets()
  local nativeFeedback = manifest()
  local screen = nativeFeedback.menus.command.screens[1]
  screen.plane = 1
  screen.feedback = {
    fight = {
      selected = {
        image = screen.image,
        x = 16,
        y = 32,
        width = 224,
        height = 96,
        sourceIndices = {
          path = "assets/generated/battle/command-feedback-selected.source-index.rgba8",
          format = "source-index-rgba8",
          plane = "subBg",
          width = 224,
          height = 96,
        },
      },
      pressed = {
        image = screen.image,
        x = 16,
        y = 32,
        width = 224,
        height = 96,
        sourceIndices = {
          path = "assets/generated/battle/command-feedback.source-index.rgba8",
          format = "source-index-rgba8",
          plane = "subBg",
          width = 224,
          height = 96,
        },
      },
    },
  }
  Assert.isTrue(
    Schema.isValidManifest(nativeFeedback),
    "native feedback states and physical BG plane use staged source bounds"
  )

  local invalidPlane = manifest()
  invalidPlane.menus.command.screens[1].plane = 4
  Assert.isFalse(Schema.isValidManifest(invalidPlane), "a menu screen names one physical BG plane")

  local outsideScreen = manifest()
  outsideScreen.menus.command.screens[1].feedback = nativeFeedback.menus.command.screens[1].feedback
  outsideScreen.menus.command.screens[1].feedback.fight.selected.x = 250
  Assert.isFalse(Schema.isValidManifest(outsideScreen), "a feedback patch stays inside its source screen")

  local unsupportedState = manifest()
  unsupportedState.menus.command.screens[1].feedback = nativeFeedback.menus.command.screens[1].feedback
  unsupportedState.menus.command.screens[1].feedback.fight.disabled =
    unsupportedState.menus.command.screens[1].feedback.fight.selected
  Assert.isFalse(Schema.isValidManifest(unsupportedState), "feedback states are source-selected or pressed only")
end

function T.separate_menu_patches_require_source_index_maps()
  local function sourceIndices(name, width, height)
    return {
      path = "assets/generated/battle/" .. name .. ".source-index.rgba8",
      format = "source-index-rgba8",
      plane = "subBg",
      width = width,
      height = height,
    }
  end
  local missingFeedback = manifest()
  local screen = missingFeedback.menus.command.screens[1]
  screen.plane = 1
  screen.feedback = {
    fight = {
      pressed = {
        image = screen.image,
        x = 0,
        y = 0,
        width = 8,
        height = 8,
      },
    },
  }
  Assert.isFalse(Schema.isValidManifest(missingFeedback), "separately drawn feedback requires exact source indices")
  screen.feedback.fight.pressed.sourceIndices = sourceIndices("feedback", 8, 8)
  Assert.isTrue(Schema.isValidManifest(missingFeedback), "feedback source indices match its cropped drawable")

  local missingButtons = manifest()
  local moves = missingButtons.menus.moves.screens[1]
  moves.moveButtons = {}
  for slot = 1, 4 do
    moves.moveButtons[slot] = {
      x = 0,
      y = 0,
      width = 8,
      height = 8,
      empty = moves.image,
      types = { NORMAL = { normal = moves.image, pressed = moves.image } },
    }
  end
  Assert.isFalse(Schema.isValidManifest(missingButtons), "separately drawn move buttons require exact source indices")
  local button = moves.moveButtons[1]
  button.sourceIndices = {
    empty = sourceIndices("button-empty", 8, 8),
    types = {
      NORMAL = {
        normal = sourceIndices("button-normal", 8, 8),
        pressed = sourceIndices("button-pressed", 8, 8),
      },
    },
  }
  for slot = 2, 4 do
    moves.moveButtons[slot].sourceIndices = button.sourceIndices
  end
  local valid, failure = pcall(Schema.assertManifest, missingButtons)
  Assert.isTrue(valid, "all move-button images carry matching source maps: " .. tostring(failure))

  local targetButtons = manifest()
  local frame = targetButtons.menus.target.screens[1]
  local function patch(name)
    return { image = frame.image, x = 0, y = 0, width = 8, height = 8, sourceIndices = sourceIndices(name, 8, 8) }
  end
  frame.targetButtons = { empty = {}, frames = {}, links = {} }
  for index = 0, 3 do
    frame.targetButtons.empty["target:" .. index] = patch("target-empty-" .. index)
    frame.targetButtons.frames["target:" .. index] = patch("target-frame-" .. index)
  end
  for _, id in ipairs({ "target:0+target:2", "target:0+target:3", "target:1+target:2", "target:1+target:3" }) do
    frame.targetButtons.links[id] = patch("target-link-" .. id:gsub("%W", "-"))
  end
  valid, failure = pcall(Schema.assertManifest, targetButtons)
  Assert.isTrue(
    valid,
    "every target button carries its blank and frame art and every link its tiles: " .. tostring(failure)
  )
  frame.targetButtons.frames["target:2"] = nil
  Assert.isFalse(Schema.isValidManifest(targetButtons), "a staged frame set restores all four button frames")
  frame.targetButtons.frames["target:2"] = patch("target-frame-2")
  frame.targetButtons.links["target:1+target:3"] = nil
  Assert.isFalse(Schema.isValidManifest(targetButtons), "a staged link set carries all four source link strips")
  frame.targetButtons = {}
  Assert.isFalse(Schema.isValidManifest(targetButtons), "target button art is never staged empty")
end

function T.native_slot_geometry_is_complete_unique_and_semantic()
  local missing = manifest()
  missing.battlefield = nil
  Assert.isFalse(Schema.isValidManifest(missing), "slot geometry is required by the current manifest schema")

  local duplicate = manifest()
  duplicate.battlefield.slots[6].sideType = duplicate.battlefield.slots[5].sideType
  Assert.isFalse(Schema.isValidManifest(duplicate), "each native side type occurs exactly once")

  local native = manifest()
  native.battlefield.slots[1].memberId = 24
  Assert.isFalse(Schema.isValidManifest(native), "physical producer identities do not enter runtime geometry")

  local priorities = manifest()
  priorities.battlefield.slots[1].hudPriority = 23
  priorities.battlefield.slots[1].hudBgPriority = 0
  Assert.isTrue(Schema.isValidManifest(priorities), "native HUD plane priorities are normalized")

  local missingPriority = manifest()
  missingPriority.battlefield.slots[1].hudPriority = nil
  Assert.isFalse(Schema.isValidManifest(missingPriority), "HUD OBJ priority is required")

  local invalidPriority = manifest()
  invalidPriority.battlefield.slots[1].hudPriority = 32
  Assert.isFalse(Schema.isValidManifest(invalidPriority), "HUD OBJ priority is bounded")
end

---@return table valid composed scene record
local function scene()
  return {
    schema = "g4-battle-scene-v9",
    key = "general/grass/day",
    background = "general",
    terrain = "grass",
    time = "day",
    canvasWidth = 512,
    canvasHeight = 256,
    viewport = { x = 0, y = 0, width = 256, height = 192 },
    layers = {
      {
        key = "background",
        backing = { width = 512, height = 256, mapWidth = 64, mapHeight = 32 },
        viewport = { x = 0, y = 0, width = 256, height = 192 },
        scroll = { x = 0, y = 0 },
        characters = {
          key = "battle-scene/general-grass-day/background/characters",
          path = "data/generated/battle/scenes/general-grass-day.bg3.chars",
          format = "indexed8",
        },
        baseCharacters = {
          key = "battle-scene/general-grass-day/intro/characters",
          path = "data/generated/battle/scenes/general-grass-day-intro.bg3.chars",
          format = "indexed8",
        },
        map = {
          key = "battle-scene/general-grass-day/background/map",
          path = "data/generated/battle/scenes/general-grass-day.bg3.map",
          format = "tilemap",
        },
        palette = {
          key = "battle-scene/general-grass-day/background/palette",
          path = "data/generated/battle/scenes/general-grass-day.bg3.palette.lua",
          format = "rgb888",
        },
      },
    },
    imagePath = "assets/generated/battle/scenes/general-grass-day.g4im",
    introLayer = {
      image = "assets/generated/battle/scenes/general-grass-day-intro.g4im",
      width = 512,
      height = 256,
    },
    terrainSprites = {
      player = {
        image = "assets/generated/battle/scenes/general-grass-day-terrain-player.g4im",
        width = 80,
        height = 80,
        origin = { x = -40, y = -40 },
        sourceIndices = {
          path = "assets/generated/battle/scenes/general-grass-day-terrain-player.source-index.rgba8",
          format = "source-index-rgba8",
          plane = "mainObj",
          width = 80,
          height = 80,
          variants = {
            ["slot:48"] = {
              path = "assets/generated/battle/scenes/general-grass-day-terrain-player-slot48.rgba8",
              firstSlot = 48,
            },
          },
        },
      },
      foe = {
        image = "assets/generated/battle/scenes/general-grass-day-terrain-foe.g4im",
        width = 80,
        height = 80,
        origin = { x = -40, y = -40 },
        sourceIndices = {
          path = "assets/generated/battle/scenes/general-grass-day-terrain-foe.source-index.rgba8",
          format = "source-index-rgba8",
          plane = "mainObj",
          width = 80,
          height = 80,
          variants = {
            ["slot:48"] = {
              path = "assets/generated/battle/scenes/general-grass-day-terrain-foe-slot48.rgba8",
              firstSlot = 48,
            },
          },
        },
      },
    },
    paletteSource = {
      key = "battle-scene/general-grass-day/native-palettes",
      path = "data/generated/battle/scenes/general-grass-day.native-palettes.lua",
      format = "native-encounter-palettes-v1",
    },
    encounterParticles = ParticlesFixture.sets("general/grass/day"),
  }
end

function T.scene_records_require_native_palette_and_source_index_descriptors()
  Assert.isTrue(Schema.isValidScene(scene()), "native palette and index descriptors validate")

  local missingPaletteSource = scene()
  missingPaletteSource.paletteSource = nil
  Assert.isFalse(Schema.isValidScene(missingPaletteSource), "a scene cannot omit its native palette source")

  local wrongPaletteFormat = scene()
  wrongPaletteFormat.paletteSource.format = "rgb888"
  Assert.isFalse(Schema.isValidScene(wrongPaletteFormat), "native palette data keeps its strict format")

  local missingIndices = scene()
  missingIndices.terrainSprites.player.sourceIndices = nil
  Assert.isFalse(Schema.isValidScene(missingIndices), "both terrain OBJ images require source indices")

  local wrongPlane = scene()
  wrongPlane.terrainSprites.foe.sourceIndices.plane = "mainBg"
  Assert.isFalse(Schema.isValidScene(wrongPlane), "terrain indices identify their native main OBJ plane")

  local mismatchedDimensions = scene()
  mismatchedDimensions.terrainSprites.player.sourceIndices.width = 79
  Assert.isFalse(Schema.isValidScene(mismatchedDimensions), "source index dimensions match their artwork")

  local missingVariants = scene()
  missingVariants.terrainSprites.player.sourceIndices.variants = nil
  Assert.isFalse(Schema.isValidScene(missingVariants), "a scene without the safari slot:48 variant never validates")

  local missingSafariVariant = scene()
  missingSafariVariant.terrainSprites.foe.sourceIndices.variants = {}
  Assert.isFalse(
    Schema.isValidScene(missingSafariVariant),
    "a scene whose foe terrain lacks slot:48 never validates"
  )

  local staleScene = scene()
  staleScene.schema = "g4-battle-scene-v8"
  Assert.isFalse(Schema.isValidScene(staleScene), "the preceding scene revision never validates as current")
end

function T.encounter_particle_sets_require_resolvable_textures_and_the_retail_start_order()
  Assert.isTrue(Schema.isValidScene(scene()), "plain, texture-animated, and child emitters validate")

  local missingSets = scene()
  missingSets.encounterParticles = nil
  Assert.isFalse(Schema.isValidScene(missingSets), "a scene must stage both encounter emitter sets")

  local oneSet = scene()
  oneSet.encounterParticles[2] = nil
  Assert.isFalse(Schema.isValidScene(oneSet), "the encounter animation always starts two emitter sets")

  local startOrder = scene()
  startOrder.encounterParticles[1].startTick = 20
  Assert.isFalse(Schema.isValidScene(startOrder), "the first set starts on the first retail tick")

  local seeded = scene()
  seeded.encounterParticles[1].seed = 7
  Assert.isFalse(Schema.isValidScene(seeded), "particle sets keep the retail zero seed")

  local emitterTexture = scene()
  emitterTexture.encounterParticles[1].emitters[1].texture = 5
  Assert.isFalse(Schema.isValidScene(emitterTexture), "an emitter must name a staged texture of its set")

  local emitterImage = scene()
  emitterImage.encounterParticles[1].emitters[1].textureImage = "assets/generated/battle/scenes/other.g4im"
  Assert.isFalse(Schema.isValidScene(emitterImage), "an emitter image must be its texture's staged image")

  local animTexture = scene()
  animTexture.encounterParticles[2].emitters[1].textureAnim.textures[2] = 9
  Assert.isFalse(Schema.isValidScene(animTexture), "a texture animation must name staged textures of its set")

  local childTexture = scene()
  childTexture.encounterParticles[2].emitters[1].child.texNo = 9
  Assert.isFalse(Schema.isValidScene(childTexture), "a child emitter must name a staged texture of its set")

  local otherSetTexture = scene()
  otherSetTexture.encounterParticles[1].emitters[1].texture = 3
  Assert.isFalse(Schema.isValidScene(otherSetTexture), "textures resolve inside their own set only")

  local foreignImage = scene()
  foreignImage.encounterParticles[2].textures[2].image = ParticlesFixture.texturePath("general/grass/night", 2, 3)
  Assert.isFalse(Schema.isValidScene(foreignImage), "texture images stay under their own scene and set")

  local duplicate = scene()
  duplicate.encounterParticles[2].textures[2].id = 0
  Assert.isFalse(Schema.isValidScene(duplicate), "a set stages each texture id once")

  local noEmitters = scene()
  noEmitters.encounterParticles[1].emitters = {}
  Assert.isFalse(Schema.isValidScene(noEmitters), "a set carries emitters")

  local unknownField = scene()
  unknownField.encounterParticles[1].emitters[1].mystery = true
  Assert.isFalse(Schema.isValidScene(unknownField), "emitter records reject unknown fields")

  local badBlock = scene()
  badBlock.encounterParticles[1].emitters[1].animations.alpha.start = 99
  Assert.isFalse(Schema.isValidScene(badBlock), "animation blocks keep their five-bit alpha levels")

  local badField = scene()
  badField.encounterParticles[1].emitters[1].fields[1].kind = "wind"
  Assert.isFalse(Schema.isValidScene(badField), "emitter fields keep the observed kinds")

  local badImageSize = scene()
  badImageSize.encounterParticles[1].textures[1].width = 0
  Assert.isFalse(Schema.isValidScene(badImageSize), "texture images keep positive dimensions")
end

function T.scene_layers_stage_indexed8_intro_characters_for_palette_fades()
  local staged = scene()
  staged.layers[1].baseCharacters = {
    key = "battle-scene/general-grass-day/intro/characters",
    path = "data/generated/battle/scenes/general-grass-day-intro.bg3.chars",
    format = "indexed8",
  }
  Assert.isTrue(Schema.isValidScene(staged), "unbaked intro characters validate as a scene resource")

  local missing = scene()
  missing.layers[1].baseCharacters = nil
  Assert.isFalse(Schema.isValidScene(missing), "a scene stages its unbaked intro characters")

  local badFormat = scene()
  badFormat.layers[1].baseCharacters = {
    key = "battle-scene/general-grass-day/intro/characters",
    path = "data/generated/battle/scenes/general-grass-day-intro.bg3.chars",
    format = "tilemap",
  }
  Assert.isFalse(Schema.isValidScene(badFormat), "intro characters keep their 8bpp indexed8 format")
end

function T.scene_records_validate_their_key_and_viewport()
  Assert.isTrue(Schema.isValidScene(scene()), "a composed scene record validates")
  local missingIntroLayer = scene()
  missingIntroLayer.introLayer = nil
  Assert.isFalse(Schema.isValidScene(missingIntroLayer), "a scene must stage its unbaked intro BG3 image")
  local missingTerrainSprites = scene()
  missingTerrainSprites.terrainSprites.foe = nil
  Assert.isFalse(Schema.isValidScene(missingTerrainSprites), "a scene must stage both terrain OBJ images")
  local fractionalOrigin = scene()
  fractionalOrigin.terrainSprites.player.origin.x = 0.5
  Assert.isFalse(Schema.isValidScene(fractionalOrigin), "terrain OBJ origins are integer cell coordinates")
  local escapingImage = scene()
  escapingImage.introLayer.image = "assets/generated/battle/scenes/../outside.g4im"
  Assert.isFalse(Schema.isValidScene(escapingImage), "scene images cannot escape their generated root")
  local escaped = scene()
  escaped.viewport = { x = 300, y = 0, width = 256, height = 192 }
  Assert.isFalse(Schema.isValidScene(escaped), "a viewport escaping its canvas never validates")
  local mismatch = scene()
  mismatch.key = "general/grass/night"
  Assert.isFalse(Schema.isValidScene(mismatch), "a scene key disagreeing with its axes never validates")
  local effect = scene()
  effect.key = "effect/flash/day"
  effect.background = "effect"
  Assert.isFalse(Schema.isValidScene(effect), "an effect background never validates as a scene")
  local stale = scene()
  stale.schema = "g4-battle-scene-v2"
  Assert.isFalse(Schema.isValidScene(stale), "an old scene schema never validates as current")
end

function T.picture_attributes_reject_runtime_unsafe_records()
  local base = manifest()
  Assert.isTrue(Schema.isValidManifest(base), "a native zero height and ordered ten-step animation validate")
  local badHeight = manifest()
  badHeight.pictures.attributes["pokemon/CHIKORITA/form-0/male/back"].height = 256
  Assert.isFalse(Schema.isValidManifest(badHeight), "picture height stays within its source byte")
  local shortAnimation = manifest()
  table.remove(shortAnimation.pictures.attributes["pokemon/CHIKORITA/form-0/male/back"].animation.steps)
  Assert.isFalse(Schema.isValidManifest(shortAnimation), "picture animation keeps all ten ordered entries")
  local badLoop = manifest()
  badLoop.pictures.attributes["pokemon/CHIKORITA/form-0/male/back"].animation.steps[1].next = -12
  Assert.isFalse(Schema.isValidManifest(badLoop), "picture animation loop targets stay inside the script")
  local badAuxiliary = manifest()
  badAuxiliary.pictures.attributes["pokemon/CHIKORITA/form-0/male/back"].animation.steps[1].auxiliary = 128
  Assert.isFalse(Schema.isValidManifest(badAuxiliary), "all signed animation bytes validate their range")
end

function T.pokepic_shadow_regions_require_all_bounded_native_sizes()
  Assert.isTrue(Schema.isValidManifest(manifest()), "the source-selected 64x64 shadow atlas validates")
  local missing = manifest()
  table.remove(missing.pictures.shadow.regions)
  Assert.isFalse(Schema.isValidManifest(missing), "all four native shadow-size regions are required")
  local outside = manifest()
  outside.pictures.shadow.regions[3].y = 60
  Assert.isFalse(Schema.isValidManifest(outside), "a native shadow crop cannot escape its staged image")
  local repeated = manifest()
  repeated.pictures.shadow.regions[4].size = 2
  Assert.isFalse(Schema.isValidManifest(repeated), "each source shadow-size selector occurs once")
end

function T.menu_contexts_publish_typed_source_inputs()
  local valid = manifest()
  Assert.isTrue(Schema.isValidManifest(valid), "source-derived menu context schemas validate")
  local missing = manifest()
  missing.menus.contexts = nil
  Assert.isFalse(Schema.isValidManifest(missing), "a manifest cannot omit typed menu context requirements")
  local invalid = manifest()
  invalid.menus.contexts.bugContest.caughtPokemon.fields.gender.values = { "male", "female" }
  Assert.isFalse(Schema.isValidManifest(invalid), "Bug Contest context preserves genderless caught Pokemon")
end

function T.scene_records_reject_incomplete_layer_closures()
  local missingMap = scene()
  missingMap.layers[1].map = nil
  Assert.isFalse(Schema.isValidScene(missingMap), "a scene cannot omit the BG3 map resource")
  local rasterSized = scene()
  rasterSized.layers[1].backing.width = 256
  Assert.isFalse(Schema.isValidScene(rasterSized), "the BG3 backing retains native map dimensions")
  local leakedProvenance = scene()
  leakedProvenance.layers[1].provenance = { terrainMember = 1 }
  Assert.isFalse(Schema.isValidScene(leakedProvenance), "producer provenance stays outside runtime scene records")
end

function T.launch_demands_carry_exact_deduplicated_members()
  local demand = {
    scenes = { "general/grass/day" },
    pages = { "CHIKORITA/f0/male/plain/back" },
    trainerPictures = { "front:YOUNGSTER", "back:PKMN_TRAINER_ETHAN" },
    battleBalls = { "ball:POKE_BALL" },
    iconKeys = {},
    audio = { roles = { "SEQ_GS_VS_NORAPOKE" }, banks = {}, cries = { "cry:CHIKORITA" } },
  }
  Assert.isTrue(Schema.isValidDemand(demand), "an exact launch demand validates")
  demand.trainerPictures[1] = "front:3"
  Assert.isFalse(Schema.isValidDemand(demand), "trainer demand cannot leak a raw class identifier")
  local empty = {
    scenes = {},
    pages = {},
    trainerPictures = {},
    battleBalls = {},
    iconKeys = {},
    audio = { roles = {}, banks = {}, cries = {} },
  }
  Assert.isFalse(Schema.isValidDemand(empty), "an empty demand never validates")
  local duplicated = {
    scenes = { "general/grass/day", "general/grass/day" },
    pages = {},
    trainerPictures = {},
    battleBalls = {},
    iconKeys = {},
    audio = { roles = {}, banks = {}, cries = {} },
  }
  Assert.isFalse(Schema.isValidDemand(duplicated), "a duplicated scene demand never validates")
end

-- The global manifest carries the two non-item safari projectiles
-- beside the ball-counter HUD: exactly the bait and mud records,
-- each with a flight and a landed clip of staged color frames.
-- Incomplete or extra-thrower shapes never validate, and the
-- preceding manifest revision is stale.
function T.safari_projectiles_carry_both_clips_beside_the_ball_counter_hud()
  local Contract = require("libs.assets.src.DerivedAssetContract")
  Assert.equal(
    Contract.battlePresentation.schema,
    "g4-battle-presentation-v26",
    "the global battle presentation contract advances past the projectile palette revision"
  )
  Assert.equal(
    Contract.battlePresentation.cacheFormat,
    "battle-presentation-cache-v18",
    "the global battle presentation cache advances with the projectile family"
  )
  local function projectileClip(key, clipName, playMode)
    local frames = {}
    for index = 1, 2 do
      local image = "assets/generated/battle/safari-projectile-"
        .. key
        .. "-"
        .. clipName
        .. "-"
        .. (index - 1)
        .. ".g4im"
      frames[index] = {
        drawableKey = "safari-projectile:" .. key .. ":" .. clipName .. ":" .. (index - 1),
        image = image,
        width = 16,
        height = 16,
        durationTicks = 4,
      }
    end
    return { playMode = playMode, loopStartFrameIdx = 0, frames = frames }
  end
  local function projectileRecord(key)
    return {
      flight = projectileClip(key, "flight", "forward_loop"),
      landed = projectileClip(key, "landed", "forward"),
    }
  end
  local function candidateWithProjectiles()
    local candidate = manifest()
    candidate.schema = "g4-battle-presentation-v26"
    candidate.safariProjectiles = { bait = projectileRecord("bait"), mud = projectileRecord("mud") }
    for _, record in pairs(candidate.safariProjectiles) do
      for _, clip in pairs({ flight = record.flight, landed = record.landed }) do
        for _, frame in ipairs(clip.frames) do
          candidate.menus.images[frame.image] = { width = frame.width, height = frame.height }
        end
      end
    end
    return candidate
  end
  local valid, failure = Schema.isValidManifest(candidateWithProjectiles())
  Assert.isTrue(
    valid,
    "a manifest carrying both safari projectiles beside the counter HUD validates: " .. tostring(failure)
  )
  local missingMud = candidateWithProjectiles()
  missingMud.safariProjectiles.mud = nil
  Assert.isFalse(Schema.isValidManifest(missingMud), "the mud projectile never validates as absent")
  local emptyFlight = candidateWithProjectiles()
  emptyFlight.safariProjectiles.bait.flight.frames = {}
  Assert.isFalse(Schema.isValidManifest(emptyFlight), "a projectile without flight cells never validates")
  local bogusMode = candidateWithProjectiles()
  bogusMode.safariProjectiles.bait.flight.playMode = "bogus"
  Assert.isFalse(Schema.isValidManifest(bogusMode), "a projectile clip with an unsupported play mode never validates")
  local missingMode = candidateWithProjectiles()
  missingMode.safariProjectiles.mud.landed.playMode = nil
  Assert.isFalse(Schema.isValidManifest(missingMode), "a projectile clip without a play mode never validates")
  local reverseModes = candidateWithProjectiles()
  reverseModes.safariProjectiles.bait.flight.playMode = "reverse_loop"
  reverseModes.safariProjectiles.mud.landed.playMode = "reverse"
  local reverseValid, reverseFailure = Schema.isValidManifest(reverseModes)
  Assert.isTrue(reverseValid, "the reverse projectile play modes validate: " .. tostring(reverseFailure))
  local loopStartPastCells = candidateWithProjectiles()
  loopStartPastCells.safariProjectiles.bait.flight.loopStartFrameIdx = 2
  Assert.isFalse(
    Schema.isValidManifest(loopStartPastCells),
    "a projectile loop start past its cells never validates"
  )
  local negativeLoopStart = candidateWithProjectiles()
  negativeLoopStart.safariProjectiles.mud.landed.loopStartFrameIdx = -1
  Assert.isFalse(
    Schema.isValidManifest(negativeLoopStart),
    "a negative projectile loop start never validates"
  )
  local stale = candidateWithProjectiles()
  stale.schema = "g4-battle-presentation-v23"
  Assert.isFalse(Schema.isValidManifest(stale), "the preceding manifest revision never validates as current")
end

return { tests = T }
