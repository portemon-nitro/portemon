-- Locator metadata for the HGSS field-actor graphics tables. The overlay 1
-- tables are addressed by their original
-- runtime (RAM) addresses; the importer converts them to overlay offsets using
-- the load address the ROM's own overlay table reports, so no raw .nds file
-- offset is ever hardcoded. Addresses are taken from the retail ROM's overlay 1 sprite and field data
-- and validated byte-for-byte against every supported ROM at import time. Pure data; no love dependency.

return {
  schema = 1,

  provenance = {
    repo = "retail ROM",
  },

  -- Overlay 1 (ARM9) holds every field-actor table. Runtime addresses only.
  overlay = { cpu = "arm9", overlayId = 1 },

  tables = {
    -- ObjectEvent_GetGraphicsInfo scans this in six-byte steps to the 0xFFFF
    -- terminator. The expectations are invariants, not a substitute for parsing.
    graphics = {
      address = 0x022074A8,
      expectedRecordCount = 901,
      expectedTerminatorOffset = 0x151E,
    },
    -- ov01_02207318: 24 eight-byte visual descriptors selected by packed bits 10-15.
    descriptors = { address = 0x02207318, count = 24 },
    -- Flat u16 (key, memberId) pair arrays, terminated by key 255.
    modelKeys = { address = 0x02207294 },
    timelineKeys = { address = 0x022072CC },
    -- gSpriteEffectFlags: ten u16 MapObjectEffectFlags words selected by
    -- packed bits 0-4.
    effectFlags = { address = 0x02206D00, count = 10 },
  },

  -- The NitroFS path of the field-actor archive (`data/mmodel/mmodel`).
  archive = { alias = "field_actor_models", path = "a/0/8/1" },

  -- Descriptor 63 is a sentinel for the separate static map-object renderer.
  -- ov01_02208E30 maps those sprite IDs to self-contained NSBMD members.
  staticModels = {
    descriptor = 63,
    table = { address = 0x02208E30, count = 12 },
    archive = { alias = "field_static_models", path = "a/1/0/3" },
  },

  -- EmoteExclamationMark loads the self-contained exclamation model from the
  -- field static-model archive.
  emotes = { exclamationMemberId = 118 },

  -- Reflection_LoadGfx binds these static-model members as the reflection
  -- geometry: `mirror` for every map object, `mirror_p` for a large following
  -- Pokemon (its LARGE reflection kinds).
  reflection = { memberId = 0x23, largeMemberId = 0x69 },

  -- global_fieldmap.h direction order. The index is the animation-range index
  -- inside a descriptor's range table; east is never a mirror of west.
  directionOrder = { "north", "south", "west", "east" },

  -- FieldSystem_ResolveObjectSpriteID redirects this inclusive range through
  -- field variables before the graphics lookup, so these
  -- IDs are absent from the table by design. spriteId `s` reads variable
  -- `variableVarBase + (s - first)` once, at object creation
  -- Every variable defaults to 0, the hero graphic.
  variableSpriteRange = { first = 101, last = 117 },
  -- VAR_OBJ_GFX_BASE. The retail ROM flags spriteId
  -- 117 as an off-by-one reading the variable past the sixteen VAR_OBJ_* slots;
  -- the var-base formula above reproduces that original behavior.
  variableVarBase = 0x4020,

  -- The player identities available to a field session. Gender uses the same
  -- validated player-profile values as PlayerData (0 = male, 1 = female).
  -- Visuals resolve through the producer player-avatar reference by gender,
  -- so no sprite selection lives here.
  avatars = {
    { id = "hero", gender = 0 },
    { id = "heroine", gender = 1 },
  },

  -- Common placement recovered from the field-actor loader and billboard models:
  -- a bottom-center local origin, the Nitro SBC full camera-facing billboard
  -- command, and the loader's six-model-unit Y offset. Frame dimensions come
  -- from each resource; the ordinary actor model is 32x32 and rocks are 16x16.
  placement = {
    pivot = { x = 0.5, y = 1.0 },
    modelOffset = { x = 0, y = 0, z = 6 },
    billboardMode = "cameraFacingFull",
    mirrorEastWest = false,
  },

  -- The retail no-visual sentinel: sprite 8192 (0x2000) owns a graphics-table
  -- record selecting the static-model descriptor but maps to no static model
  -- member, and no map references it. It is the only table entry without a
  -- visual, so actor selection skips exactly this sprite.
  noVisualSpriteId = 8192,

  -- Source gesture bindings: actor family + visual descriptor -> semantic
  -- gesture name + 1-based decoded range index + normalized fixed display
  -- offset. Family 12 + descriptor 5 (SPRITE_PCWOMAN1) range 5 is Nurse Joy
  -- bow (state 9 selects animation 4). Family 10 + descriptor 13
  -- (SPRITE_BANZAIHERO/HEROINE, 200/201 via PLAYER_STATE_HEAL) ranges 1 and
  -- 2 are give/receive (states 0/1 select animations 0/1, single-level); the
  -- source HEAL/BANZAI callback applies facing-vector Z of 2<<10 (retail
  -- ROM), normalized to runtime tiles as 2048 / (16 * 4096) = 0.03125.
  -- Family 13 + descriptor 17/18 (SPRITE_HOU_OBJ01/SPRITE_LUG_OBJ01, the
  -- legendary-bird objects) holds two looping sequences picked by the
  -- object's animation number: range 1 is the idle loop, range 2 the flap.
  -- SoulSilver places LUG_OBJ01 on descriptor 18 while HOU_OBJ01 stays on 17,
  -- so both keys bind the same flap gesture. The 32-frame shake interval
  -- matches the looping 16-frame descriptor range; the 8-frame expel samples
  -- the following one-shot range. The source's numeric action parameters are
  -- opaque and are not used as clip identities.
  gestures = {
    legendBirdKeys = { ["13:17"] = true, ["13:18"] = true },
    bindings = {
      ["13:17"] = {
        { rangeIndex = 2, name = "legend_flap", displayOffset = { x = 0, y = 0, z = 0 } },
      },
      ["13:18"] = {
        { rangeIndex = 2, name = "legend_flap", displayOffset = { x = 0, y = 0, z = 0 } },
      },
      ["18:21"] = {
        { rangeIndex = 2, name = "apricorn_tree_wiggle", displayOffset = { x = 0, y = 0, z = 0 } },
        { rangeIndex = 3, name = "apricorn_tree_expel", displayOffset = { x = 0, y = 0, z = 0 } },
      },
      ["12:5"] = {
        { rangeIndex = 5, name = "nurse_bow", displayOffset = { x = 0, y = 0, z = 0 } },
      },
      ["10:13"] = {
        { rangeIndex = 1, name = "give", displayOffset = { x = 0, y = 0, z = 0.03125 } },
        { rangeIndex = 2, name = "receive", displayOffset = { x = 0, y = 0, z = 0.03125 } },
      },
    },
  },

  -- Source: the retail ROM. Families 16 and 17 reach the taskless path and
  -- bob; the other families use callbacks without that follower idle
  -- behavior. The callback-struct table itself shows the split: 16/17 share
  -- one distinct struct while every other family, including the player-state
  -- families below, uses a callback struct. A family absent here has no
  -- normalized idle behavior and fails compilation.
  idleModeByActorFamily = {
    [0] = "static",
    [1] = "static",
    [3] = "static",
    [4] = "static",
    [5] = "static",
    [6] = "static",
    [7] = "static",
    [8] = "static",
    [9] = "static",
    [10] = "static",
    [11] = "static",
    [12] = "static",
    [13] = "static",
    [15] = "static",
    [16] = "animated",
    [17] = "animated",
    [18] = "static",
    [19] = "static",
  },

  -- The mon draw callback shifts the drawn position per facing, in source
  -- model units. Model key 0xA is the large mon model.
  largePokemonModelKey = 0x0A,
  facingShiftUnits = {
    large = {
      north = { x = 0, z = 1 },
      south = { x = 0, z = -1 },
      west = { x = 10, z = 0 },
      east = { x = -10, z = 0 },
    },
    standard = {
      north = { x = 0, z = 0 },
      south = { x = 0, z = 0 },
      west = { x = 2, z = 0 },
      east = { x = -2, z = 0 },
    },
  },
}
