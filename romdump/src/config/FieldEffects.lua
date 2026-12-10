-- HGSS field-effect source selections. These are producer-only facts from
-- the curated field_static_models archive; generated assets carry semantic
-- definitions and cache references instead of source archive details.
--
-- Surf attachment presentation (retail ROM): the surf resource loader attaches the field
-- model selected below, starts player presentation at {0, 0x4000, 0x4000},
-- and bounces an oscillator height between 0x1000 and 0x4000 in 0x400 steps.
-- Player presentation Y is the oscillator plus 0x4000, player Z stays 0x4000,
-- and the attachment Y is the oscillator minus 0x1000 relative to logical
-- player Y. Source geometry uses 16 model units per world tile.

local MODEL_UNITS_PER_TILE = 16
local SURF_OSCILLATOR_MIN = 0x1000 / (0x1000 * MODEL_UNITS_PER_TILE)
local SURF_OSCILLATOR_MAX = 0x4000 / (0x1000 * MODEL_UNITS_PER_TILE)
local SURF_OSCILLATOR_STEP = 0x400 / (0x1000 * MODEL_UNITS_PER_TILE)
local SURF_PLAYER_BASE = 0x4000 / (0x1000 * MODEL_UNITS_PER_TILE)
local SURF_ATTACHMENT_BASE = -0x1000 / (0x1000 * MODEL_UNITS_PER_TILE)

return {
  schema = 1,
  archive = {
    alias = "field_static_models",
    path = "a/1/0/3",
  },
  animationArchive = {
    alias = "field_static_models",
    path = "a/1/0/3",
  },
  -- Field-move effects load model/animation pairs from a/1/3/4. Members
  -- remain producer-side; runtime sees only compiled semantic descriptors.
  scriptMoveEffects = {
    archive = { alias = "NARC_a_1_3_4", path = "a/1/3/4" },
    models = {
      cut = { modelMemberId = 3, animationMembers = { 0, 1, 2 } },
      rock_smash = { modelMemberId = 8, animationMembers = { 4, 5, 6, 7 } },
      headbutt = { modelMemberId = 19, animationMembers = { 17, 18 } },
      sweet_scent = { modelMemberId = 23, animationMembers = { 21, 22, 20 } },
      waterfall_splash = { modelMemberId = 14, animationMembers = { 12, 13 } },
      waterfall_loop = { modelMemberId = 11, animationMembers = { 9, 10 } },
      whirlpool = { modelMemberId = 16, animationMembers = { 15 } },
      rock_climb_attachment = {
        archive = { alias = "field_static_models", path = "a/1/0/3" },
        modelMemberId = 0x57,
        animationMembers = {},
      },
      fly_with_follower = {
        archive = { alias = "field_static_models", path = "a/1/0/3" },
        modelMemberId = 0x83,
        animationMembers = { 0xA7, 0xA5 },
      },
    },
  },
  effects = {
    warp_entrance = {
      renderer = 3,
      modelMembers = { 85 },
      animationMembers = {},
    },
    tall_grass = {
      renderer = 8,
      modelMembers = { 126 },
      animationMembers = { 140 },
      lifecycle = {
        mode = "hold_until_owner_moves",
        holdFrame = 12,
      },
      placementOffset = { x = 0, y = 0, z = 0.625 },
    },
    very_tall_grass = {
      renderer = 12,
      modelMembers = { 122 },
      animationMembers = { 146 },
      lifecycle = {
        mode = "hold_until_owner_moves",
        holdFrame = 12,
      },
      placementOffset = { x = 0, y = 0, z = 0.625 },
    },
    trainer_reveal = {
      renderer = 1,
      modelMembers = { 124 },
      animationMembers = { 148 },
      lifecycle = {
        mode = "once",
        frameCount = 7,
      },
      placementOffset = { x = 0, y = 0, z = 0.5 },
    },
    -- The Apricorn regrowth sparkle (field_apricorn_regrowth.c): billboard
    -- record 13 binds model 128, sequence member 149, and texture member
    -- 26 (the model embeds the same seed_kira textures); the effect plays
    -- its 10-frame sequence five times at speeds 1, 1, 2, 2, 1 and spawns
    -- at the tree's draw position shifted half a tile along +z.
    apricorn_regrowth = {
      renderer = 13,
      modelMembers = { 128 },
      animationMembers = { 149 },
      lifecycle = {
        mode = "once",
        frameCount = 40,
        sequenceEnd = 9,
        playSpeeds = { 1, 1, 2, 2, 1 },
      },
      placementOffset = { x = 0, y = 0, z = 0.5 },
    },
    surf_attachment = {
      modelMembers = { 86 },
      animationMembers = {},
      presentation = {
        initialPlayerOffset = { x = 0, y = SURF_PLAYER_BASE, z = SURF_PLAYER_BASE },
        oscillator = {
          initialY = SURF_OSCILLATOR_MIN,
          minY = SURF_OSCILLATOR_MIN,
          maxY = SURF_OSCILLATOR_MAX,
          stepY = SURF_OSCILLATOR_STEP,
        },
        playerBaseOffset = { x = 0, y = SURF_PLAYER_BASE, z = SURF_PLAYER_BASE },
        attachmentBaseOffset = { x = 0, y = SURF_ATTACHMENT_BASE, z = 0 },
        yawDegrees = { north = 180, south = 0, west = 270, east = 90 },
      },
    },
    -- FlashDarkness_Show loads this static field model from
    -- field_static_models and scales it from 1x to 4x while Flash reveals
    -- the map (field_flash_darkness.c, model file 0x6A).
    flash_darkness = {
      modelMembers = { 0x6A },
      animationMembers = {},
    },
    follower_transition = {
      -- The transient follower effect: source models 129 ("monsterball") and
      -- 104 ("mb_out") plus the texture animation bound to model 104.
      -- animatedModelMember names the clip target explicitly so a swapped or
      -- corrupt companion can never silently rebind the animation.
      -- placementOffset carries the traced source-model-unit vertical offset;
      -- the compiler normalizes it into runtime tiles.
      modelMembers = { 129, 104 },
      animationMembers = { 164 },
      animatedModelMember = 104,
      lifecycle = {
        mode = "once",
        preludeTicks = 2,
      },
      placementOffset = { x = 0, y = 6, z = 0 },
    },
    pokemon_center_heal = {
      mapSymbol = "MAP_CHERRYGROVE_POKECENTER_1F",
      anchorModelMemberId = 36,
      machineModelMemberId = 37,
      ballModelMemberId = 107,
      spawnIntervalSourceFrames = 12,
      placementSound = "SEQ_SE_DP_BOWA",
      fanfare = "SEQ_ME_ASA",
      ballPositionsFx32 = {
        { role = "northwest", x = -0x4800, y = 0xC000, z = -0x4800 },
        { role = "northeast", x = 0x4800, y = 0xC000, z = -0x4800 },
        { role = "west", x = -0x4800, y = 0xC000, z = 0 },
        { role = "east", x = 0x4800, y = 0xC000, z = 0 },
        { role = "southwest", x = -0x4800, y = 0xC000, z = 0x4800 },
        { role = "southeast", x = 0x4800, y = 0xC000, z = 0x4800 },
      },
    },
  },
  -- Source map props a gym mechanism loads at runtime rather than the map
  -- scene placing them (MapPropManager_LoadOne in src/field/gymmick/violet.c
  -- and azalea.c). Both are interior build models of their own map and both
  -- are listed by that area's build config, so the area loader also registers
  -- their anim-list records.
  -- The Ecruteak Gym candle (build model 128, MapPropManager_LoadOne in
  -- src/field/gymmick/ecruteak.c) stands on each medium trainer object. The
  -- Cianwood winch's props are the map scene's own placements, so they need no
  -- role here.
  -- The Blackthorn Gym loads build model 120 on its two 5x7 platforms and 121 on
  -- its 4x8 one (GymmickInit_Blackthorn's modelIDs).
  -- The League ending's Hall of Fame machine effect
  -- (src/field/field_move_effects.c::HallOfFame_StartBallAnim): the room places
  -- its machine as build model 38, and the source spawns one Poké Ball build
  -- model 107 prop per registered party member over the machine's own
  -- translation, then plays that model's one-shot animation and waits for it.
  hallOfFame = {
    mapSymbol = "MAP_POKEMON_LEAGUE_HALL_OF_FAME",
    machineModelMemberId = 38,
    ballModelKey = "hall_of_fame_ball",
    spawnIntervalSourceFrames = 15,
    placementSound = "SEQ_SE_DP_BOWA",
    -- gHallOfFameBallOffsets (asm/field_move_effects_data.s), fx32 units where
    -- one map tile is 16 units: two columns, three depths, above the machine.
    ballPositionsFx32 = {
      { role = "northwest", x = -0x4800, y = 0xC000, z = -0x4800 },
      { role = "northeast", x = 0x4800, y = 0xC000, z = -0x4800 },
      { role = "west", x = -0x4800, y = 0xC000, z = 0 },
      { role = "east", x = 0x4800, y = 0xC000, z = 0 },
      { role = "southwest", x = -0x4800, y = 0xC000, z = 0x4800 },
      { role = "southeast", x = 0x4800, y = 0xC000, z = 0x4800 },
    },
  },
  mechanismPropModels = {
    { key = "violet_gym_car", mapSymbol = "MAP_VIOLET_GYM", modelMemberId = 111 },
    { key = "azalea_gym_spinarak", mapSymbol = "MAP_AZALEA_GYM", modelMemberId = 118 },
    { key = "ecruteak_gym_candle", mapSymbol = "MAP_ECRUTEAK_GYM", modelMemberId = 128 },
    { key = "blackthorn_gym_platform_wide", mapSymbol = "MAP_BLACKTHORN_GYM", modelMemberId = 120 },
    { key = "blackthorn_gym_platform_narrow", mapSymbol = "MAP_BLACKTHORN_GYM", modelMemberId = 121 },
    -- The League ending's Poké Ball: a transient prop of the Hall of Fame room
    -- no placement carries, so only its model and source clip travel here.
    { key = "hall_of_fame_ball", mapSymbol = "MAP_POKEMON_LEAGUE_HALL_OF_FAME", modelMemberId = 107 },
  },
  -- Lance's Lake of Rage departure (Task_LanceFliesAway) uses the source
  -- Dragonite model/animations from field_static_models and the trainer/flyer
  -- sprite resources from choose_starter_sub_res.
  lanceDeparture = {
    modelArchive = "field_static_models",
    model = {
      id = "lance_departure",
      memberId = 131,
      animations = {
        { memberId = 165, format = "NSBCA", id = "lance.departure.joint", category = "joint", kind = "trs" },
        { memberId = 167, format = "NSBMA", id = "lance.departure.color", category = "material", kind = "color" },
      },
    },
    spriteArchive = "NARC_application_choose_starter_choose_starter_sub_res",
    -- Source cut-in tables for trainerGraphics = 2 (Lance):
    -- gCutInTrainerCharFiles[2] = 23, gCutInTrainerPlttFiles[1] = 8,
    -- gCutInTrainerCellFiles[2] = 24, gCutInTrainerAnimFiles[2] = 25.
    -- The flyer reuses the landing effect's own resources: char 11, cell 12.
    trainer = { charMemberId = 23, paletteMemberId = 8, cellMemberId = 24, animationMemberId = 25 },
    flyer = { charMemberId = 11, paletteMemberId = 6, cellMemberId = 12 },
    -- The party-menu Fly cut-in uses trainer graphics 0/1 for the player's
    -- gender and the same generic flyer sprite. The male trainer uses the
    -- common cut-in palette (member 6); female uses trainer palette 0
    -- (member 7), per FieldMoveCutIn_LoadSpriteResources.
    flyCutIn = {
      trainers = {
        male = { charMemberId = 17, paletteMemberId = 6, cellMemberId = 18, animationMemberId = 19 },
        female = { charMemberId = 20, paletteMemberId = 7, cellMemberId = 21, animationMemberId = 22 },
      },
      flyer = { charMemberId = 11, paletteMemberId = 6, cellMemberId = 12 },
      trainerSequences = { 1, 2, 3, 6 },
    },
  },
  -- The Rocket hideout's own script-driven field effects
  -- (src/field/script_field_effects.c sTrapEffects and
  -- Task_ShowHideoutAlarm): the three trap models travel with their own clips
  -- out of the demo/legend archive, and the alarm's red overlay is that same
  -- archive's palette, character data and tilemap.
  hideoutEffectArchive = "NARC_demo_legend",
  hideoutTrapModels = {
    {
      key = "rocket_trap_electric",
      id = "electric",
      memberId = 10,
      animations = {
        { memberId = 11, format = "NSBCA", id = "rocket.trap.electric.joint", category = "joint", kind = "trs" },
      },
    },
    {
      key = "rocket_trap_poison",
      id = "poison",
      memberId = 3,
      animations = {
        { memberId = 4, format = "NSBCA", id = "rocket.trap.poison.joint", category = "joint", kind = "trs" },
        { memberId = 5, format = "NSBMA", id = "rocket.trap.poison.color", category = "material", kind = "color" },
      },
    },
    {
      key = "rocket_trap_rock",
      id = "rock",
      memberId = 6,
      animations = {
        { memberId = 7, format = "NSBCA", id = "rocket.trap.rock.joint", category = "joint", kind = "trs" },
        { memberId = 8, format = "NSBMA", id = "rocket.trap.rock.color", category = "material", kind = "color" },
        { memberId = 9, format = "NSBTA", id = "rocket.trap.rock.srt", category = "material", kind = "texsrt" },
      },
    },
  },
  hideoutAlarmOverlay = {
    key = "rocket_alarm_overlay",
    paletteMemberId = 12,
    charMemberId = 13,
    screenMemberId = 14,
  },
  -- The retail ROM's follower reaction callback table
  -- pairs each reaction's BTX0 texture member with a companion four-frame
  -- selector table. Both source identities stay here; generated keys stay semantic.
  followerReactions = {
    { key = "follower_reaction_1", textureMember = 2, descriptorMember = 150 },
    { key = "follower_reaction_2", textureMember = 3, descriptorMember = 151 },
    { key = "follower_reaction_3", textureMember = 4, descriptorMember = 152 },
    { key = "follower_reaction_4", textureMember = 5, descriptorMember = 153 },
    { key = "follower_reaction_5", textureMember = 6, descriptorMember = 154 },
    { key = "follower_reaction_6", textureMember = 7, descriptorMember = 155 },
    { key = "follower_reaction_7", textureMember = 8, descriptorMember = 156 },
    { key = "follower_reaction_8", textureMember = 9, descriptorMember = 157 },
    { key = "follower_reaction_9", textureMember = 10, descriptorMember = 158 },
    { key = "follower_reaction_10", textureMember = 11, descriptorMember = 159 },
    { key = "follower_reaction_11", textureMember = 12, descriptorMember = 160 },
    { key = "follower_reaction_12", textureMember = 13, descriptorMember = 161 },
    { key = "follower_reaction_13", textureMember = 14, descriptorMember = 162 },
    { key = "follower_reaction_14", textureMember = 15, descriptorMember = 163 },
  },
  followerReactionBase = {
    modelMember = 130,
    textureMember = 28,
    patternMember = 140,
  },
}
