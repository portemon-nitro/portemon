-- Authoritative executable schema for the gen4 field-script DSL, API 1. This
-- is the single source of truth for operation names, field names, types,
-- defaults, enums, and the normative constructor index. Field shapes, enums,
-- and the constructor index live here and nowhere else.
local Schema = {}

Schema.API_VERSION = 1
Schema.SCRIPT_KIND = "field_script"
Schema.SCHEMA_NAME = "gen4-script-schema-v1"

-- Declared param/local value types.
Schema.PARAM_TYPES = {
  "bool",
  "integer",
  "number",
  "string",
  "id",
  "actor_ref",
  "map_ref",
  "message_ref",
  "movement_ref",
  "serializable",
}

-- Enum values. Field specs reference these as "enum:<name>".
Schema.ENUMS = {
  script_kind = { Schema.SCRIPT_KIND },
  direction = { "north", "south", "west", "east" },
  speed = {
    "slower",
    "slow",
    "normal",
    "fast",
    "faster",
    "slightly_fast",
    "slightly_faster",
    "fastest",
    "run",
    "hgss_96",
    "hgss_97",
    "hgss_98",
    "hgss_99",
  },
  jump_distance = { "zero", "near", "far", "farther" },
  text_pad = { "none", "zero", "space" },
  movement_scope = { "environment", "actors" },
  compare_operator = { "lt", "eq", "gt", "le", "ge", "ne" },
  -- The composed dialogue fonts a message may select: 0/absent is the
  -- ordinary field font; 3 is the MsgFont3 Unown glyph font lowering
  -- emits. No other source font has a composed field renderer.
  message_font = { 0, 3 },
  emote = { "exclamation", "exclamation_alt", "question" },
  gesture = { "warp_out", "warp_in", "nurse_bow", "give", "receive" },
  fade_direction = { "in", "out" },
  fade_color = { "black", "white" },
  button = { "a", "b" },
  -- The five MAPSIGNCOMMAND_* values as the semantic command enum; numeric
  -- source codes never appear at runtime (lowering converts them).
  signpost_command = { "nop", "show", "wipe_out", "wipe_in", "hide" },
  mart_kind = { "standard", "special", "seal", "decoration", "athlete", "data_cards", "custom", "sell" },
  mart_query = { "athlete_available", "card_prefix" },
  -- The source money family's two mutations and three box commands.
  money_action = { "add", "subtract" },
  -- The closed native gym mechanisms; every kind of the source union is
  -- named here.
  gym_mechanism = {
    "violet",
    "azalea",
    "ecruteak",
    "cianwood",
    "blackthorn",
    "vermilion",
    "fuchsia",
    "viridian",
    "sinjoh",
  },
  money_box_action = { "show", "update", "hide" },
  -- The source coin wallet's two mutations and its two affordability queries.
  coin_action = { "give", "take" },
  coin_check_action = { "balance", "can_give" },
  -- The source points window and the Battle Point wallet actions.
  points_box_action = { "show", "update", "hide" },
  battle_points_action = { "give", "take" },
  pc_application = { "storage", "mailbox", "photoAlbum", "hallOfFame", "pokewalker" },
  -- The three boxed ribbon bit fields retail stores (GBA contest, DS1, DS2).
  ribbon_field = { "gba", "ds1", "ds2" },
  -- The foreground phone call direction across the shared menu/script
  -- application lane; numeric source selectors never appear past the
  -- producer boundary.
  phone_direction = { "incoming", "outgoing" },
  -- The foreground phone call kind. A menu or staged script request names
  -- one of these; the conversation engine resolves the caller program
  -- from the kind and the contact identity.
  phone_kind = { "ordinary", "rematch", "predefined", "incoming" },
  -- Closed phone query vocabulary: read-only questions the injected
  -- companion service answers synchronously, never through a task.
  pokegear_query_kind = { "rematch_trainer", "contact_registered" },
  -- Closed phone update vocabulary: single validated mutations the
  -- injected companion service commits synchronously.
  pokegear_update_kind = { "register_contact", "clear_rematch_seeking" },
  -- Explicit companion application modes a script may open through the
  -- shared feature lease. Call and the view-only town map have concrete
  -- children; fly stays named but unavailable until its field-move
  -- selection arrives, and a bare fly open fails before any effect.
  pokegear_open_mode = { "call", "townMap", "fly" },
  -- Companion card identities: the base phone card plus the two optional
  -- registered-card bits. Numeric source selectors never appear past the
  -- producer boundary.
  pokegear_card = { "phone", "map", "radio" },
  -- Contact gift query kinds: the random berry draw or the fixed gift
  -- item. Both write the item key or numeric zero when no gift waits.
  phone_gift_kind = { "berry", "item" },
  -- Live radio music effects a script may query: the audio-derived enum
  -- including valid silence. A missing audio service fails; silence
  -- compares like any other effect.
  radio_music_effect = { "march", "lullaby", "hoenn", "sinnoh", "unown", "pokeflute", "none" },
  pc_count_kind = { "mailbox", "photos", "seals", "pokewalker" },
  -- The closed party-screen selection policies: the ordinary occupied-slot
  -- pick and the Day Care store/Summary context the source opens for a
  -- deposit.
  party_select_policy = { "occupied", "daycare_store", "npc_trade" },
  pc_terminal_action = { "start", "on", "off", "wait", "release" },
  -- The three persistent follower map-object movement modes opcode 604 may
  -- select; raw source selectors never appear past the generated boundary.
  follower_movement_type = { "follow_player", "follow_transition_a", "follow_transition_b" },
  -- Presentation gestures the field-move cue service may play on the
  -- following mon: a spot jump (a = repeat count), the grow-and-shrink
  -- billboard pulse, and the flash blink (a = step, b = period).
  follower_gesture = { "jump", "grow_shrink", "flash" },
  -- Battle launch kinds: wild encounters, trainer battles, staged script
  -- fights, and fully explicit scenarios. Numeric source codes never
  -- appear at runtime (lowering converts them).
  battle_kind = { "wild", "trainer", "scripted", "scenario", "tutorial" },
  -- Battle result read contexts: the ordinary won check, the static wild
  -- won-or-caught check, and the source's native outcome query that reports a
  -- loss or a draw as not-won and every other native outcome as won.
  battle_result_context = {
    "battle_won",
    "static_wild_won_or_caught",
    "native_won",
    "latis_caught",
    "static_encounter_outcome",
  },
  -- Dex display modes: the explicit generated johto and national orders.
  pokedex_mode = { "johto", "national" },
  -- Dex count kinds: historical sightings or captures.
  pokedex_count_kind = { "seen", "caught" },
  -- National dex flag actions: publish ownership or read it.
  national_pokedex_action = { "enable", "check" },
  prop_animation_direction = { "forward", "reverse" },
  -- Primo password reward families: wallpaper unlocks behind opcode 498
  -- and egg answers behind 499. Numeric source opcodes never appear past
  -- the producer boundary.
  primo_password_kind = { "wallpaper", "egg" },
  -- Union avatar choice projections: the trainer class behind opcode 288
  -- or the native sprite behind 558.
  union_avatar_attribute = { "class", "sprite" },
  -- Menu families a script builder may name. The touchscreen list family is
  -- the historical default and keeps its absent discriminator; the foreground
  -- multichoice family carries native window geometry.
  menu_kind = { "multichoice" },
}

Schema.ACTOR_SPECIALS = { "player", "self", "last_talked", "partner", "camera_target" }

-- Script resource schema . `kind` is constructor-supplied;
-- direct tables may omit it.
Schema.SCRIPT = {
  fields = {
    kind = { type = "enum:script_kind", default = Schema.SCRIPT_KIND },
    api = { type = "integer", required = true },
    id = { type = "string", required = true },
    params = { type = "params" },
    locals = { type = "locals" },
    replaces = { type = "string" },
    steps = { type = "steps", required = true },
    -- Optional assets the scanner cannot see from ops (see AssetNeeds).
    needs = { type = "asset_needs" },
    metadata = { type = "serializable" },
  },
}

-- General value references. Each kind's fields
-- are validated against its own spec; unknown kinds are invalid references.
Schema.VALUES = {
  var = { fields = { id = { type = "string", required = true } } },
  ["local"] = { fields = { name = { type = "string", required = true } } },
  arg = { fields = { name = { type = "string", required = true } } },
  -- Flag reads accept a value that resolves to a flag id, so a source
  -- trainer number stays a live operand instead of a compile-time id.
  flag_value = { fields = { flag = { type = "flag_id", required = true } } },
  trainer_flag_id = { fields = { trainer = { type = "scalar_or_value", required = true } } },
  player_gender_value = { fields = {} },
  friend_sprite_value = { fields = {} },
  object_id = { fields = { ref = { type = "actor", required = true } } },
  trigger_background_id = { fields = {} },
  trigger_direction = { fields = {} },
  scaled_coordinate = {
    fields = {
      coordinate = { type = "scalar_or_value", required = true },
      chunkOffset = { type = "integer", required = true },
    },
  },
}

-- Text-value descriptors. Descriptors are never
-- eagerly rendered strings.
Schema.TEXT_VALUES = {
  player_name = { fields = {} },
  rival_name = { fields = {} },
  friend_name = { fields = {} },
  integer = {
    fields = {
      value = { type = "scalar_or_value", required = true },
      width = { type = "integer" },
      pad = { type = "enum:text_pad", default = "none" },
      sign = { type = "boolean", default = false },
    },
  },
  item_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  item_name_indefinite = { fields = { value = { type = "scalar_or_value", required = true } } },
  item_name_plural = { fields = { value = { type = "scalar_or_value", required = true } } },
  berry_name = {
    fields = {
      item = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
    },
  },
  pocket_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  move_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  tmhm_move_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  species_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  party_species_name = { fields = { position = { type = "scalar_or_value", required = true } } },
  party_nickname = { fields = { position = { type = "scalar_or_value", required = true } } },
  -- The stored boxed mon's nickname, named by its source box slot
  -- (src/scrcmd_strbuf.c::ScrCmd_BufferBoxMonNick).
  box_mon_nickname = { fields = { boxSlot = { type = "scalar_or_value", required = true } } },
  party_mon_move_name = {
    fields = {
      position = { type = "scalar_or_value", required = true },
      moveSlot = { type = "scalar_or_value", required = true },
    },
  },
  nature_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  trainer_class_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  trainer_class_name_indefinite = { fields = { value = { type = "scalar_or_value", required = true } } },
  starter_species_name = { fields = {} },
  -- The source storey label of one department-store floor, read from the
  -- generated floor-label bank (src/message_format.c::BufferDeptStoreFloorNo):
  -- floor 0 is the basement, floors 1..6 are 1F..6F.
  dept_store_floor_no = { fields = { floor = { type = "integer", required = true } } },
  pokeathlon_course_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  fashion_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  fashion_name_indefinite = { fields = { value = { type = "scalar_or_value", required = true } } },
  background_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  map_name = { fields = { value = { type = "scalar_or_value", required = true } } },
  easy_chat_word = {
    fields = {
      value = { type = "scalar_or_value", required = true },
    },
  },
  gendered_message = {
    fields = {
      male = { type = "message", required = true },
      female = { type = "message", required = true },
    },
  },
}

-- Condition references.
Schema.CONDITIONS = {
  compare = {
    fields = {
      operator = { type = "enum:compare_operator", required = true },
      left = { type = "scalar_or_value", required = true },
      right = { type = "scalar_or_value", required = true },
    },
  },
  flag = {
    fields = {
      id = { type = "id_or_var", required = true },
      expected = { type = "boolean", default = true },
    },
  },
  ["not"] = { fields = { operand = { type = "condition", required = true } } },
  all = { fields = { conditions = { type = "condition_list", default = {} } } },
  any = { fields = { conditions = { type = "condition_list", default = {} } } },
  actor_exists = { fields = { ref = { type = "actor", required = true } } },
  truthy = { fields = { value = { type = "scalar_or_value", required = true } } },
}

-- Movement actions. A movement sequence is an
-- array of these. `reveal_trainer` and `trajectory_segment` are generated
-- import carriers: they validate and execute like any other action but have
-- no public constructor.
Schema.MOVEMENT_ACTIONS = {
  face = {
    fields = {
      direction = { type = "enum:direction", required = true },
      count = { type = "integer", default = 1 },
    },
  },
  walk = {
    fields = {
      direction = { type = "enum:direction", required = true },
      speed = { type = "enum:speed", default = "normal" },
      tiles = { type = "integer", default = 1 },
    },
  },
  walk_in_place = {
    fields = {
      direction = { type = "enum:direction", required = true },
      speed = { type = "enum:speed", default = "normal" },
      count = { type = "integer", default = 1 },
    },
  },
  jump = {
    fields = {
      direction = { type = "enum:direction", required = true },
      distance = { type = "enum:jump_distance", default = "zero" },
      speed = { type = "enum:speed", default = "fast" },
      count = { type = "integer", default = 1 },
    },
  },
  delay = {
    fields = {
      ticks = { type = "integer", required = true },
      count = { type = "integer", default = 1 },
    },
  },
  set_visible = { fields = { visible = { type = "boolean", required = true } } },
  lock_facing = { fields = {} },
  unlock_facing = { fields = {} },
  pause_animation = { fields = {} },
  resume_animation = { fields = {} },
  emote = {
    fields = {
      name = { type = "enum:emote", required = true },
      count = { type = "integer", default = 1 },
    },
  },
  gesture = {
    fields = {
      name = { type = "enum:gesture", required = true },
      count = { type = "integer", default = 1 },
    },
  },
  reveal_trainer = {
    fields = {
      count = { type = "integer", default = 1 },
    },
  },
  trajectory_segment = {
    fields = {
      deltaX = { type = "integer", required = true },
      deltaZ = { type = "integer", required = true },
      surfaceBandDelta = { type = "integer", required = true },
      direction = { type = "enum:direction", required = true },
      ticks = { type = "integer", required = true },
    },
  },
  unsupported = {
    fields = {
      code = { type = "integer", required = true },
      count = { type = "integer", default = 1 },
      originalName = { type = "string" },
    },
  },
}

-- Canonical operations: every step is a table with `op` set
-- to one of these names and the declared fields; unknown fields are rejected.
-- The one asset the Bell Tower / Whirl Islands appearance scene needs; every
-- legend cutscene op declares it (see AssetNeeds).
local LEGEND_SCENE_ASSETS = { kind = "field-effect", id = "ho_oh_appearance" }
local LUGIA_SCENE_ASSETS = { kind = "field-effect", id = "lugia_appearance" }
local function cinematicAssets(step)
  return { step.destination == 1 and LUGIA_SCENE_ASSETS or LEGEND_SCENE_ASSETS }
end

Schema.OPERATIONS = {
  noop = { fields = {} },
  stop = { fields = {} },
  yield_tick = { fields = {} },
  change_weather = {
    fields = {
      weatherId = { type = "integer", required = true },
    },
  },
  set_auxiliary_ui_visible = {
    fields = {
      visible = { type = "boolean", required = true },
    },
  },
  set_saved_auxiliary_ui_visible = {
    fields = {
      visible = { type = "boolean", required = true },
    },
  },
  context_choice = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  mart_open = {
    fields = {
      kind = { type = "enum:mart_kind", required = true },
      selector = { type = "scalar_or_value" },
      stock = { type = "serializable" },
    },
  },
  mart_query = {
    fields = {
      kind = { type = "enum:mart_query", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  apricorn_kurt_quantity = { fields = { result = { type = "writable_value", required = true } } },
  apricorn_kurt_ball = { fields = { result = { type = "writable_value", required = true } } },
  apricorn_kurt_clear = { fields = {} },
  apricorn_total = { fields = { result = { type = "writable_value", required = true } } },
  apricorn_box_select = { fields = {} },
  juice_stand_offer = {
    fields = {
      source = { type = "scalar_or_value", required = true },
      juiceIndex = { type = "writable_value", required = true },
      price = { type = "writable_value", required = true },
      richness = { type = "writable_value", required = true },
    },
  },
  juice_stand_launch = {
    fields = {
      juiceIndex = { type = "scalar_or_value", required = true },
      used = { type = "writable_value", required = true },
    },
  },
  pc_open = {
    fields = {
      app = { type = "enum:pc_application", required = true },
      mode = { type = "scalar_or_value" },
    },
  },
  -- ScrCmd_CasinoGame launches the card game natively and waits with no
  -- result: the source machine and city bytes cross literally (city is
  -- 0 or 1) and select no game mode.
  voltorb_flip = {
    fields = {
      machine = { type = "integer", required = true },
      city = { type = "integer", required = true },
    },
  },
  -- ScrCmd_CameronPhoto carries one literal photo index (0..92) and
  -- publishes no result; the range is enforced at lowering and by the
  -- blocking task's creation validation.
  cameron_photo = {
    fields = {
      photoId = { type = "integer", required = true },
    },
  },
  pc_count = {
    fields = {
      kind = { type = "enum:pc_count_kind", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  pc_capsules = { fields = {} },
  pc_photo_full = { fields = { result = { type = "writable_value", required = true } } },
  pokeathlon_stat = {
    fields = {
      stat = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  pokeathlon_adjust_fan_count = {
    fields = {
      subtract = { type = "boolean", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  pc_terminal_effect = {
    fields = {
      action = { type = "enum:pc_terminal_action", required = true },
      prop = { type = "string" },
    },
  },
  pc_hof_status = { fields = { result = { type = "writable_value", required = true } } },
  -- ScrCmd_GetHallOfFameEntryCount writes the newest recorded number and
  -- yields its source tick; ScrCmd_OpenHallOfFameShowcase blocks on the
  -- shared PC application task.
  pc_hof_count = { fields = { result = { type = "writable_value", required = true } } },
  pc_hof_open = { fields = {} },
  restore_overworld = { fields = {} },
  -- Staged foreground phone call setup: evaluates its operands and stores
  -- one pending source request on the calling script session without
  -- taking the feature lease or blocking. The run operation below consumes
  -- it. Contact, scripted marker, and predefined script identity accept
  -- evaluated value references so intervening commands observe the staging
  -- order. The source stores the caller parameters on the ring manager and
  -- always launches the call as incoming, so no direction operand exists.
  phone_set_call = {
    fields = {
      contact = { type = "scalar_or_value", required = true },
      scriptedCall = { type = "scalar_or_value", required = true },
      callScriptID = { type = "scalar_or_value", required = true },
    },
  },
  -- Blocking foreground phone call run: consumes the pending request
  -- staged by phone_set_call and blocks on the shared application task.
  -- Running without a staged request faults with its script context.
  phone_run_call = { fields = {} },
  -- Synchronous companion queries: read-only questions answered from the
  -- injected companion service in the same tick. Contact-scoped kinds
  -- require the contact operand; runtime enforces the per-kind shape.
  pokegear_query = {
    fields = {
      kind = { type = "enum:pokegear_query_kind", required = true },
      contact = { type = "scalar_or_value" },
      result = { type = "writable_value", required = true },
    },
  },
  -- Synchronous companion updates: single validated mutations committed
  -- through the injected companion service in the same tick.
  pokegear_update = {
    fields = {
      kind = { type = "enum:pokegear_update_kind", required = true },
      contact = { type = "scalar_or_value" },
    },
  },
  -- Explicit companion application open: blocks on the shared feature
  -- task for the named mode. The call mode carries its full request and
  -- opens immediately; modes without a concrete child fail before any
  -- source effect.
  pokegear_open = {
    fields = {
      mode = { type = "enum:pokegear_open_mode", required = true },
      contact = { type = "scalar_or_value" },
      direction = { type = "scalar_or_value" },
      kind = { type = "scalar_or_value" },
    },
  },
  -- Companion card registration: commits one card bit through the
  -- durable companion owner in the same tick. Registering the base
  -- phone card clears the two optional bits; map and radio set theirs.
  pokegear_register_card = {
    fields = {
      card = { type = "enum:pokegear_card", required = true },
    },
  },
  -- Companion map unlock tier: commits the saved mapUnlockLevel in the
  -- same tick. Source tiers are 0..2; levels at or above three are
  -- ignored like the source setter.
  pokegear_set_map_unlock_level = {
    fields = {
      level = { type = "integer", required = true },
    },
  },
  -- Companion trigger switch: sets or clears one durable phone trigger
  -- in the same tick. The trigger names a source trigger slot; active
  -- commits the pending call, inactive clears it. A set may hurry the
  -- transient incoming-call clock like the source ringSoon; clearing
  -- never hurries.
  pokegear_set_trigger = {
    fields = {
      trigger = { type = "scalar_or_value", required = true },
      active = { type = "boolean", required = true },
      ringSoon = { type = "boolean", required = false },
    },
  },
  -- Phonebook entry resolution: reads a trainer number and writes the
  -- matching phonebook contact number, or the source none sentinel when
  -- no contact answers for that trainer.
  phone_resolve_contact = {
    fields = {
      trainer = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- Contact message lookup: writes the loaded caller's message bank and the
  -- per-kind entry into two result variables.
  phone_contact_message = {
    fields = {
      contact = { type = "scalar_or_value", required = true },
      kind = { type = "scalar_or_value", required = true },
      bank = { type = "writable_value", required = true },
      entry = { type = "writable_value", required = true },
    },
  },
  -- Contact gift query: writes the fixed gift or the source berry draw, and
  -- the destructively read pending gift, or numeric zero when none waits.
  phone_contact_gift = {
    fields = {
      contact = { type = "scalar_or_value", required = true },
      kind = { type = "enum:phone_gift_kind", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- Live radio music query: compares one audio-derived effect and
  -- writes 1 or 0. Silence compares as its own effect; a missing
  -- audio service fails instead of answering empty.
  radio_music_query = {
    fields = {
      effect = { type = "enum:radio_music_effect", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- Saved-money gift check: writes the waiting parent gift item key,
  -- or numeric zero when no gift waits.
  mom_gift_check = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  mom_gift_head = {
    fields = {
      item = { type = "writable_value", required = true },
      quantity = { type = "writable_value", required = true },
    },
  },
  mom_gift_take = { fields = {} },
  -- Mystery Gift queue query: this product distributes no Mystery Gifts, so
  -- the source waiting-gift check always writes the FALSE convention.
  mystery_gift_has_gift = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  -- Broadcast password service: writes the first of three consecutive
  -- password-word message entries and the winning choice index.
  buena_password = {
    fields = {
      firstWord = { type = "writable_value", required = true },
      correct = { type = "writable_value", required = true },
    },
  },
  wait_ticks = {
    fields = {
      ticks = { type = "integer", required = true },
      -- Observable countdown mirror : when the source
      -- destination variable is read elsewhere, the task mirrors the
      -- countdown into it exactly like ScrCmd_Wait + RunPauseTimer (initial
      -- write at creation, one decrement per poll). Without this field the
      -- countdown stays internal to the task state.
      countdownVariable = { type = "id_or_var" },
    },
  },
  ["if"] = {
    fields = {
      condition = { type = "condition", required = true },
      yes = { type = "steps", required = true },
      no = { type = "steps", default = {} },
    },
  },
  switch = {
    fields = {
      value = { type = "scalar_or_value", required = true },
      cases = { type = "cases", required = true },
      default = { type = "steps", default = {} },
    },
  },
  call = {
    fields = {
      target = { type = "string", required = true },
      -- Optional cross-script entry label: the call enters the composed
      -- target at this label instead of its entry (shared script tails).
      -- Only valid when the target is not a local label.
      label = { type = "string" },
      args = { type = "args", default = {} },
      result = { type = "value" },
    },
  },
  call_common = {
    fields = {
      target = { type = "string", required = true },
      args = { type = "args", default = {} },
    },
  },
  -- Translator-internal caller-signal operation : lowered from
  -- HGSS `RestartCurrentScript` inside verified common-script contexts. Not
  -- exposed as a public constructor; generated scripts may use it and
  -- handwritten scripts are warned.
  signal_caller = { fields = {} },
  -- Generated HGSS avatar-transition carriers: one opaque queued transition
  -- per selected source bit (opcode 188, always followed by a yield_tick
  -- node) and one same-tick pending-set apply (opcode 189). The transition
  -- name is semantic only; no source bit positions or state numbers survive
  -- lowering, and there is no public constructor for either operation.
  queue_avatar_transition = {
    fields = {
      transition = { type = "string", required = true },
    },
  },
  apply_avatar_transitions = { fields = {} },
  ["return"] = { fields = { value = { type = "scalar_or_value" } } },
  label = { fields = { name = { type = "string", required = true } } },
  ["goto"] = { fields = { target = { type = "string", required = true } } },
  goto_if = {
    fields = {
      condition = { type = "condition", required = true },
      target = { type = "string", required = true },
    },
  },
  -- Cross-script jump (shared script tails, rows 22/28):
  -- a same-context, same-tick jump into another script's graph, resolved
  -- through the composition registry at runtime like the raw-Lua escape
  -- hatch. `label` names an entry point inside the target; without it the
  -- jump lands on the composed target's entry. Handwritten scripts are
  -- warned (same bucket as label/goto fallback).
  goto_script = {
    fields = {
      script = { type = "string", required = true },
      label = { type = "string" },
    },
  },
  compare = {
    fields = {
      left = { type = "scalar_or_value", required = true },
      right = { type = "scalar_or_value", required = true },
    },
  },
  goto_compared = {
    fields = {
      operator = { type = "enum:compare_operator", required = true },
      -- Either a local label `target` or a cross-script reference (`script`
      -- plus optional `label`), resolved through the composition registry at
      -- runtime; the compare state is consumed exactly as the source does.
      target = { type = "string" },
      script = { type = "string" },
      label = { type = "string" },
    },
  },
  call_compared = {
    fields = {
      operator = { type = "enum:compare_operator", required = true },
      target = { type = "string" },
      script = { type = "string" },
      label = { type = "string" },
    },
  },
  next = { fields = {} },
  set_flag = { fields = { flag = { type = "flag_id", required = true } } },
  clear_flag = { fields = { flag = { type = "flag_id", required = true } } },
  set_var = {
    fields = {
      variable = { type = "id_or_var", required = true },
      value = { type = "scalar_or_value", required = true },
    },
  },
  copy_var = {
    fields = {
      destination = { type = "id_or_var", required = true },
      source = { type = "id_or_var", required = true },
    },
  },
  -- Generated-only std-message bank load: lowered from HGSS
  -- ScrCmd_GetStdMsgNaix (opcode 438). The destination variable receives
  -- the msgdata bank for the immediate-or-variable std index, or zero when
  -- the index falls outside the retail table. Not exposed as a public
  -- constructor; generated scripts may use it and handwritten scripts are
  -- warned.
  get_std_message = {
    fields = {
      index = { type = "scalar_or_value", required = true },
      result = { type = "id_or_var", required = true },
    },
  },
  add_var = {
    fields = {
      variable = { type = "id_or_var", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  sub_var = {
    fields = {
      variable = { type = "id_or_var", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  set_local = {
    fields = {
      name = { type = "string", required = true },
      value = { type = "scalar", required = true },
    },
  },
  copy_local = {
    fields = {
      destination = { type = "string", required = true },
      source = { type = "string", required = true },
    },
  },
  add_local = {
    fields = {
      name = { type = "string", required = true },
      amount = { type = "scalar", required = true },
    },
  },
  sub_local = {
    fields = {
      name = { type = "string", required = true },
      amount = { type = "scalar", required = true },
    },
  },
  say = {
    fields = {
      message = { type = "message", required = true },
      bindings = { type = "bindings", default = {} },
    },
  },
  open_message = { fields = {} },
  -- Generated/advanced imported-HGSS signpost operations. The signpost
  -- window is a persistent structure, not a dialogue box; the controller owns
  -- the command state machine. `sourceAppearance` preserves the raw source
  -- type/map presentation data. Opcode 55's final operand is audited as
  -- unused by the source handler and stays in the raw decoded operands;
  -- executable nodes never carry it.
  signpost_direction = {
    fields = {
      message = { type = "message", required = true },
      sourceAppearance = { type = "serializable", required = true },
    },
  },
  signpost_set = {
    fields = {
      sourceAppearance = { type = "serializable", required = true },
    },
  },
  -- Opcode 57: assign one of the five signpost commands to the persistent
  -- signpost window (a bare assignment, no busy guard); the controller
  -- returns it to nop only when the action completes. Opcode 58 waits for
  -- the command to return to nop, continuing in the same tick when it
  -- already is.
  signpost_command = {
    fields = {
      command = { type = "enum:signpost_command", required = true },
    },
  },
  wait_signpost_action = { fields = {} },
  -- Opcode 59: type the message into the existing signpost window at the
  -- player's configured text speed; the result var receives the completion
  -- value through the task result (2 normal, 0 on a directional interrupt).
  trainer_tips_print = {
    fields = {
      message = { type = "message", required = true },
      result = { type = "value", required = true },
    },
  },
  -- Opcode 60: wait for A/B or a directional dismissal of the presented
  -- signpost window; the result var receives 0 through the task result.
  wait_signpost = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  -- High-level handwritten-signpost operations (the mod-facing S.sign /
  -- S.trainerTip API). They present the signpost window with a catalogued
  -- style id or a semantic appearance value -- never source-only type/map
  -- data -- and delegate to the same ScriptSignpostHost /
  -- FieldSignpostController primitives as the imported operations; the
  -- sign task owns the complete open -> dismiss -> close
  -- lifecycle, so S.sign is always blocking. Imported ROM scripts never
  -- lower to these operations.
  sign = {
    fields = {
      message = { type = "message", required = true },
      -- A catalogued style id or the semantic "sign" (resolved to the
      -- hgss.signpost built-in at script execution).
      appearance = { type = "string", default = "sign" },
    },
  },
  trainer_tip = {
    fields = {
      message = { type = "message", required = true },
      appearance = { type = "string", default = "trainer_tip" },
    },
  },
  -- Opcode 61 (ScrCmd_ReopenStartMenuOnEnd, std_signpost's hide-branch tail): no operands.
  -- Ends the script context and requests the Start Menu reopen hook
  -- through the startMenuReopen service; a missing service is an
  -- attributed fault, never a silent close.
  request_start_menu = { fields = {} },
  message = {
    fields = {
      message = { type = "message", required = true },
      waitForPrint = { type = "boolean", default = true },
      instant = { type = "boolean", default = false },
      -- Source font ID for the print: absent/0 is the ordinary field
      -- font; the MsgFont3 command selects the Unown glyph font, 3.
      font = { type = "enum:message_font" },
      bindings = { type = "bindings", default = {} },
    },
  },
  wait_input = {
    fields = {
      buttons = { type = "buttons", default = { "a", "b" } },
      allowDpad = { type = "boolean", default = false },
      turnPlayerOnDpad = { type = "boolean", default = false },
    },
  },
  wait_input_or_ticks = {
    fields = {
      ticks = { type = "integer", required = true },
      buttons = { type = "buttons", default = { "a", "b" } },
      allowDpad = { type = "boolean", default = true },
      turnPlayerOnDpad = { type = "boolean", default = false },
    },
  },
  close_message = { fields = { erase = { type = "boolean", default = true } } },
  hold_message = { fields = {} },
  ask_yes_no = {
    fields = {
      message = { type = "message" },
      result = { type = "value", required = true },
      bindings = { type = "bindings", default = {} },
    },
  },
  -- Public semantic menu. Its result values belong to items, never visual
  -- positions.
  choose = {
    fields = {
      items = { type = "menu_items", required = true },
      result = { type = "value", required = true },
      cancellable = { type = "boolean", default = false },
      cancelValue = { type = "scalar_or_value" },
      initialCursor = { type = "integer", default = 0 },
    },
  },
  -- Generated/advanced HGSS menu-builder operations. Handwritten scripts
  -- use `choose`; these preserve the source protocol's message-bank details.
  menu_begin = {
    fields = {
      -- Absent for the auxiliary touchscreen list family; the foreground
      -- multichoice family names its native tile position.
      kind = { type = "enum:menu_kind" },
      tileX = { type = "integer" },
      tileY = { type = "integer" },
      messageSource = { type = "serializable", required = true },
      initialCursor = { type = "integer", required = true },
      cancellable = { type = "boolean", required = true },
      -- The multichoice family's source B-cancel result: the unsigned
      -- halfword behind the source -2 sentinel, consumed only when the
      -- menu actually cancels. The list family carries no value here;
      -- B selects its last row and the menu host resolves that row's value.
      cancelValue = { type = "scalar_or_value" },
      result = { type = "value", required = true },
    },
  },
  menu_add = {
    fields = {
      -- Exactly one label source per row: a retail message id, or a
      -- literal product text for rows no retail message names.
      messageId = { type = "scalar_or_value" },
      text = { type = "scalar_or_value" },
      -- The list family's help-message selector; the foreground multichoice
      -- family has no item help metadata and leaves it absent.
      vanillaMetadata = { type = "scalar_or_value" },
      value = { type = "scalar_or_value", required = true },
    },
  },
  menu_exec = { fields = {} },
  -- ScrCmd_MultichoiceSetAnchorRight: the anchor selector for the pending
  -- foreground builder. The source command returns TRUE, so the operation
  -- itself is a run-phase boundary.
  menu_anchor_right = { fields = { enabled = { type = "boolean", required = true } } },
  buffer_text = {
    fields = {
      slot = { type = "buffer_slot", required = true },
      value = { type = "text_value", required = true },
    },
  },
  show_waiting_icon = { fields = {} },
  hide_waiting_icon = { fields = {} },
  lock_player = { fields = {} },
  release_player = { fields = {} },
  lock_all = { fields = {} },
  release_all = { fields = {} },
  lock_actor = {
    fields = {
      actor = { type = "actor", required = true },
      waitUntilPausable = { type = "boolean", default = false },
    },
  },
  release_actor = { fields = { actor = { type = "actor", required = true } } },
  face_player = { fields = { actor = { type = "actor", default = "self" } } },
  face = {
    fields = {
      actor = { type = "actor", required = true },
      direction = { type = "enum:direction", required = true },
    },
  },
  show_object = { fields = { actor = { type = "actor", required = true } } },
  hide_object = { fields = { actor = { type = "actor", required = true } } },
  set_object_hidden = {
    fields = {
      actor = { type = "actor", required = true },
      hidden = { type = "boolean", required = true },
    },
  },
  set_object_position = {
    fields = {
      actor = { type = "actor", required = true },
      fieldX = { type = "scalar_or_value", required = true },
      fieldZ = { type = "scalar_or_value", required = true },
      worldY = { type = "scalar_or_value" },
    },
  },
  set_object_facing = {
    fields = {
      actor = { type = "actor", required = true },
      direction = { type = "direction_or_value", required = true },
    },
  },
  set_object_facing_draw = {
    fields = {
      actor = { type = "actor", required = true },
      direction = { type = "direction_or_value", required = true },
    },
  },
  set_object_default_facing = {
    fields = {
      actor = { type = "actor", required = true },
      direction = { type = "direction_or_value", required = true },
    },
  },
  set_object_movement_type = {
    fields = {
      actor = { type = "actor", required = true },
      movementType = { type = "string", required = true },
      changeMovement = { type = "boolean" },
    },
  },
  get_player_coords = {
    fields = {
      x = { type = "value", required = true },
      z = { type = "value", required = true },
    },
  },
  get_object_coords = {
    fields = {
      actor = { type = "actor", required = true },
      x = { type = "value", required = true },
      z = { type = "value", required = true },
    },
  },
  get_player_facing = { fields = { result = { type = "value", required = true } } },
  get_object_facing = {
    fields = {
      actor = { type = "actor", required = true },
      result = { type = "value", required = true },
    },
  },
  apply_movement = {
    fields = {
      actor = { type = "actor", required = true },
      movement = { type = "movement", required = true },
      movementId = { type = "string" },
    },
  },
  wait_movement = {
    fields = {
      scope = { type = "enum:movement_scope", default = "environment" },
      actors = { type = "actor_list" },
    },
  },
  move = {
    fields = {
      actor = { type = "actor", required = true },
      movement = { type = "movement", required = true },
      movementId = { type = "string" },
    },
  },
  play_sound = { fields = { sound = { type = "scalar_or_value", required = true } } },
  stop_sound = { fields = { sound = { type = "scalar_or_value", required = true } } },
  wait_sound = { fields = { sound = { type = "scalar_or_value", required = true } } },
  play_cry = {
    fields = {
      species = { type = "scalar_or_value", required = true },
      pattern = { type = "scalar_or_value", default = 0 },
    },
  },
  wait_cry = { fields = {} },
  play_fanfare = { fields = { fanfare = { type = "scalar_or_value", required = true } } },
  wait_fanfare = { fields = {} },
  play_music = { fields = { music = { type = "string", required = true } } },
  -- The StopBGM operand is an erasure at lowering (ScrCmd_StopBGM ignores
  -- it and stops the currently playing BGM), so the semantic operation
  -- takes no fields: an optional music field would be advertised and
  -- ignored.
  stop_music = { fields = {} },
  reset_music = { fields = {} },
  temporary_music = { fields = { music = { type = "string", required = true } } },
  fade_music_out = {
    fields = {
      target = { type = "integer", default = 0 },
      durationTicks = { type = "integer", required = true },
    },
  },
  fade_music_in = { fields = { durationTicks = { type = "integer", required = true } } },
  process_soundplate = { fields = {} },
  fade_screen = {
    fields = {
      duration = { type = "integer", required = true },
      speed = { type = "integer", required = true },
      direction = { type = "enum:fade_direction", required = true },
      color = { type = "enum:fade_color", required = true },
    },
  },
  wait_fade = { fields = {} },
  warp = {
    fields = {
      map = { type = "scalar_or_value", required = true },
      warp = { type = "scalar_or_value", required = true },
      fieldX = { type = "scalar_or_value", required = true },
      fieldZ = { type = "scalar_or_value", required = true },
      facing = { type = "scalar_or_value", required = true },
    },
  },
  overworld_leave = { fields = {} },
  overworld_restore = { fields = {} },
  whiteout = { fields = {} },
  celebi_time_travel = { fields = {} },
  give_spiky_ear_pichu = { fields = {} },
  follower_release_next_to_player = { fields = {} },
  follower_recall_to_player = { fields = {} },
  follower_is_next_to_player = { fields = { result = { type = "value", required = true } } },
  follower_reset_movement = { fields = {} },
  legend_cutscene_bell_begin = { fields = {}, assets = LEGEND_SCENE_ASSETS },
  legend_cutscene_bell_end = { fields = {}, assets = LEGEND_SCENE_ASSETS },
  legend_cutscene_bell_rise = { fields = {}, assets = LEGEND_SCENE_ASSETS },
  legend_cutscene_bell_shimmer = {
    fields = { destination = { type = "integer", required = true } },
    assets = LEGEND_SCENE_ASSETS,
  },
  legend_cutscene_camera_move = {
    fields = { destination = { type = "integer", required = true } },
    assets = LEGEND_SCENE_ASSETS,
  },
  legend_cutscene_camera_pan = {
    fields = { destination = { type = "integer", required = true } },
    assets = LEGEND_SCENE_ASSETS,
  },
  legend_cutscene_camera_wait = { fields = {}, assets = LEGEND_SCENE_ASSETS },
  legend_cutscene_bird_approach = { fields = {}, assets = LEGEND_SCENE_ASSETS },
  legend_cutscene_effect_begin = { fields = {}, assets = LEGEND_SCENE_ASSETS },
  legend_cutscene_effect_end = { fields = {}, assets = LEGEND_SCENE_ASSETS },
  legend_cutscene_lugia_eye_glimmer = { fields = {}, assets = LUGIA_SCENE_ASSETS },
  legend_cutscene_lugia_arrives_begin = { fields = {}, assets = LUGIA_SCENE_ASSETS },
  legend_cutscene_lugia_arrives_end = { fields = {}, assets = LUGIA_SCENE_ASSETS },
  legend_cutscene_lugia_arrives_camera_pan = { fields = {}, assets = LUGIA_SCENE_ASSETS },
  legend_cinematic = { fields = { destination = { type = "integer", required = true } }, assets = cinematicAssets },
  current_map_id = { fields = { result = { type = "id_or_var", required = true } } },
  player_state = { fields = { result = { type = "id_or_var", required = true } } },
  player_on_bike_check = { fields = { result = { type = "id_or_var", required = true } } },
  -- Retail ScrCmd_PlayerOnBikeSet: mount (bike music and the cycling
  -- avatar) or dismount (walking avatar and the map's own music).
  player_on_bike_set = { fields = { riding = { type = "boolean", required = true } } },
  bike_state_lock = { fields = { locked = { type = "boolean", required = true } } },
  camera_focus_set = {
    fields = {
      fieldX = { type = "scalar_or_value", required = true },
      fieldZ = { type = "scalar_or_value", required = true },
    },
  },
  camera_focus_clear = { fields = {} },
  time_of_day = { fields = { result = { type = "id_or_var", required = true } } },
  weekday = { fields = { result = { type = "id_or_var", required = true } } },
  discard_value = { fields = { value = { type = "scalar_or_value", required = true } } },
  trainer_card_stars = { fields = { result = { type = "id_or_var", required = true } } },
  -- The source money family (scrcmd_money.c) moves the one live profile
  -- wallet, reports affordability into a result variable, and drives the
  -- transient source money window. Amounts and box coordinates are source
  -- integers or value references; the money family validates the operand
  -- shapes its actions allow (Validator).
  money_change = {
    fields = {
      action = { type = "enum:money_action", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  money_check = {
    fields = {
      amount = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  money_box = {
    fields = {
      action = { type = "enum:money_box_action", required = true },
      tileX = { type = "scalar_or_value" },
      tileY = { type = "scalar_or_value" },
    },
  },
  -- The source points window (src/overlay_22.c): show and update read the type
  -- selector as a raw source byte, show carries two tile value references, and
  -- hide carries no operand at all.
  points_box = {
    fields = {
      action = { type = "enum:points_box_action", required = true },
      valueType = { type = "integer" },
      tileX = { type = "scalar_or_value" },
      tileY = { type = "scalar_or_value" },
    },
  },
  -- The source Battle Point commands (src/scrcmd_9.c): the wallet read and the
  -- affordability check write their result variable, and the give/take pair
  -- reads the amount the script asks for.
  battle_points_read = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  battle_points_change = {
    fields = {
      action = { type = "enum:battle_points_action", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  battle_points_check = {
    fields = {
      amount = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- The Battle Tower record milestone (ScrCmd_BattleTowerGetRecordMilestone /
  -- ScrCmd_BattleTowerClaimRecordMilestone): each writes its tier answer to
  -- one result variable; claiming records the tier on the frontier owner.
  battle_tower_milestone_read = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  battle_tower_milestone_claim = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  -- The saved Game Corner wallet (src/overlay_22.c::ScrCmd_GetCoinAmount,
  -- ScrCmd_GiveCoins, ScrCmd_TakeCoins, ScrCmd_CheckCoinsImmediate,
  -- ScrCmd_CheckGiveCoins, ScrCmd_TakeCoinsVar, ScrCmd_CheckCoinsVar). Every
  -- amount is a source u16 operand except the immediate check, whose source
  -- operand is a full u32 word; a result is a written variable.
  coin_read = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  coin_change = {
    fields = {
      action = { type = "enum:coin_action", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  coin_check = {
    fields = {
      action = { type = "enum:coin_check_action", required = true },
      amount = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- The Pokéathlon Athlete Point wallet (src/overlay_22.c): the two mutations
  -- read a ScriptGetVar amount and the compare writes its answer.
  athlete_points_change = {
    fields = {
      action = { type = "enum:battle_points_action", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  athlete_points_check = {
    fields = {
      amount = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- The specialty-NPC query family (src/scrcmd_size_record.c,
  -- src/scrcmd_party.c, src/field/scrcmd_pokemon_misc.c, src/scrcmd_strbuf.c):
  -- the fishing-competition size record, the ribbon reads and names, the effort
  -- value total, the Kenya Mail checks, the stat judge and the Hidden Power
  -- type. Buffer operands name the script's format field, so they are values.
  size_record_compare = {
    fields = {
      result = { type = "writable_value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  size_record_update = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
    },
  },
  buffer_mon_size = {
    fields = {
      wholeBuffer = { type = "scalar_or_value", required = true },
      fractionBuffer = { type = "scalar_or_value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  buffer_record_size = {
    fields = {
      wholeBuffer = { type = "scalar_or_value", required = true },
      fractionBuffer = { type = "scalar_or_value", required = true },
      species = { type = "scalar_or_value", required = true },
    },
  },
  mon_has_ribbon = {
    fields = {
      result = { type = "writable_value", required = true },
      slot = { type = "scalar_or_value", required = true },
      ribbon = { type = "scalar_or_value", required = true },
    },
  },
  buffer_ribbon_name = {
    fields = {
      buffer = { type = "integer", required = true },
      ribbon = { type = "scalar_or_value", required = true },
    },
  },
  ev_total = {
    fields = {
      result = { type = "writable_value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  kenya_check = {
    fields = {
      result = { type = "writable_value", required = true },
      slot = { type = "scalar_or_value", required = true },
      exact = { type = "integer", required = true },
    },
  },
  kenya_check_party = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  stat_judge = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      total = { type = "writable_value", required = true },
      message = { type = "writable_value", required = true },
      highest = { type = "writable_value", required = true },
    },
  },
  buffer_stat_name = {
    fields = {
      buffer = { type = "integer", required = true },
      stat = { type = "scalar_or_value", required = true },
    },
  },
  buffer_type_name = {
    fields = {
      buffer = { type = "integer", required = true },
      type = { type = "scalar_or_value", required = true },
    },
  },
  hidden_power_type = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- ScrCmd_PlayerHasSpecies (src/scrcmd_party.c): a species identity read as a
  -- value, its answer written as a variable.
  player_has_species = {
    fields = {
      result = { type = "writable_value", required = true },
      species = { type = "scalar_or_value", required = true },
    },
  },
  -- The fossil revival queries (src/scrcmd_fossils.c): CountFossils writes one
  -- answer, GetFossilPokemon reads a fossil identity, and
  -- GetFossilMinimumAmount writes the fossil it offers and its own row before
  -- reading the needed amount.
  count_fossils = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  fossil_species = {
    fields = {
      result = { type = "writable_value", required = true },
      item = { type = "scalar_or_value", required = true },
    },
  },
  fossil_minimum_amount = {
    fields = {
      item = { type = "writable_value", required = true },
      index = { type = "writable_value", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  -- The transient savings window shares the money window's actions and tile
  -- coordinates: it prints Mom's savings and the held money.
  savings_box = {
    fields = {
      action = { type = "enum:money_box_action", required = true },
      tileX = { type = "scalar_or_value" },
      tileY = { type = "scalar_or_value" },
    },
  },
  -- The source bank transfer (src/scrcmd_c.c::ScrCmd_BankTransaction) blocks
  -- on the amount screen and writes its result variable; the two balance
  -- queries answer in a written variable.
  bank_transaction = {
    fields = {
      mode = { type = "integer", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  bank_balance_check = {
    fields = {
      amount = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  bank_overflow_check = {
    fields = {
      action = { type = "integer", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- The source safari family (src/scrcmd_c.c::ScrCmd_SafariZoneAction,
  -- src/overlay_03/overlay_03_scrcmds.c): the zone action reads its
  -- action and set bytes, the challenge and facing queries write
  -- their result variables, the facing removal reads the stored
  -- object index from its variable, and the IGT snapshot is bare.
  safari_zone_action = {
    fields = {
      action = { type = "integer", required = true },
      areaSet = { type = "integer", required = true },
    },
  },
  safari_challenge_check = {
    fields = {
      stage = { type = "integer", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  safari_igt_update = { fields = {} },
  -- The source bug-catching contest family
  -- (src/field/scrcmd_pokemon_misc.c::ScrCmd_BugContest*): the action
  -- reads its byte and evaluated weekday, the winner and time buffers
  -- read their literal slot bytes, judging writes placement, prize,
  -- and species in source order, the nickname buffer reads its slot
  -- byte before its result pointer, and the registration query reads
  -- its evaluated contestant identity before its result pointer.
  bug_contest_action = {
    fields = {
      action = { type = "integer", required = true },
      weekday = { type = "scalar_or_value", required = true },
    },
  },
  bug_contest_winner_buffer = {
    fields = {
      rank = { type = "integer", required = true },
    },
  },
  bug_contest_judge = {
    fields = {
      placement = { type = "writable_value", required = true },
      prize = { type = "writable_value", required = true },
      species = { type = "writable_value", required = true },
    },
  },
  bug_contest_nickname_buffer = {
    fields = {
      buffer = { type = "integer", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  bug_contest_time_buffer = {
    fields = {
      buffer = { type = "integer", required = true },
    },
  },
  bug_contest_registered = {
    fields = {
      npcId = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- The bare native area-arrangement application launch: it blocks the
  -- foreground script on the editor child and returns no scalar; the
  -- edited set and the sticky modified flag publish through the zone
  -- owner and the event flags at normal close.
  safari_area_customizer = { fields = {} },
  -- The hidden-room inscription display: it blocks the foreground on the
  -- field-overlay clue window and returns no scalar; the resumed source
  -- script owns every progression effect after the wait.
  alph_inscription = {
    fields = {
      clueId = { type = "integer", required = true },
    },
  },
  -- The chamber picture puzzle: it blocks the foreground on the native
  -- puzzle application; only a solved close publishes the board's flag,
  -- and the resumed source script owns every fall, visit count, and
  -- reward after the wait.
  alph_puzzle = {
    fields = {
      puzzleId = { type = "integer", required = true },
    },
  },
  -- The registered Unown Report launch: a private runtime builtin,
  -- not a source opcode. It blocks the foreground on the report
  -- task and returns no scalar; the book only reads the dex, event,
  -- and profile owners it snapshots at open.
  open_unown_report = {
    fields = {},
  },
  -- The native object arrangement application: it blocks the
  -- foreground script and writes the placed object identity (or the
  -- absent identity on cancel) to its result variable.
  safari_decoration = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  -- The object-name buffer: one buffer-slot byte and the value operand
  -- naming the object whose localized name buffers.
  safari_object_name_buffer = {
    fields = {
      buffer = { type = "integer", required = true },
      objectId = { type = "scalar_or_value", required = true },
    },
  },
  -- The placement preflight: writes the native result code.
  safari_placement_check = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  safari_linked_check = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  pc_empty_space = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  safari_facing_object = {
    fields = {
      resultId = { type = "writable_value", required = true },
      resultIndex = { type = "writable_value", required = true },
    },
  },
  safari_remove_object = {
    fields = {
      objectIndex = { type = "scalar_or_value", required = true },
    },
  },
  -- The source lottery family (src/scrcmd_lottery.c, src/sys_vars.c): the get
  -- and set answer through one written variable, the set draws its two linear
  -- values and writes the retail low halfword, and the search reads its lottery
  -- identity through a value reference before writing the source's three
  -- results -- zero-based slot, matched digit count and zero/one container kind.
  loto_id_get = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  loto_id_set = { fields = {} },
  loto_id_search = {
    fields = {
      position = { type = "writable_value", required = true },
      count = { type = "writable_value", required = true },
      kind = { type = "writable_value", required = true },
      id = { type = "scalar_or_value", required = true },
    },
  },
  -- ScrCmd_GetVar4041 (src/scrcmd_c.c): the shared daily variable.
  get_var_4041 = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  -- The source AddSpecialGameStat command (opcode 515): the node names one
  -- score event from the game-stats owner's authoritative table and the
  -- owner resolves its weight, so no script carries a score amount.
  game_score_event = { fields = { event = { type = "integer", required = true } } },
  prop_animation_load = {
    fields = {
      fieldX = { type = "scalar_or_value", required = true },
      fieldZ = { type = "scalar_or_value", required = true },
      slot = { type = "integer", required = true },
    },
  },
  prop_animation_play = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      direction = { type = "enum:prop_animation_direction", required = true },
    },
  },
  prop_animation_wait = { fields = { slot = { type = "scalar_or_value", required = true } } },
  prop_animation_unload = { fields = { slot = { type = "scalar_or_value", required = true } } },
  pokemon_center_heal = { fields = { count = { type = "scalar_or_value", required = true } } },
  set_spawn = { fields = { spawn = { type = "string", required = true } } },
  -- The source special-spawn setter (opcode 582): records a pending spawn
  -- location distinct from `set_spawn`'s named spawn-point concept. warpId
  -- and direction are source constants (-1, south) at every current call
  -- site, not scalar_or_value operands.
  set_special_spawn = {
    fields = {
      map = { type = "scalar_or_value", required = true },
      fieldX = { type = "scalar_or_value", required = true },
      fieldZ = { type = "scalar_or_value", required = true },
      warpId = { type = "integer", required = true },
      direction = { type = "enum:direction", required = true },
    },
  },
  set_dynamic_warp = {
    fields = {
      map = { type = "scalar_or_value", required = true },
      warpId = { type = "scalar_or_value", required = true },
      fieldX = { type = "scalar_or_value", required = true },
      fieldZ = { type = "scalar_or_value", required = true },
      direction = { type = "direction_or_value", required = true },
    },
  },
  get_dynamic_warp_floor = { fields = { result = { type = "value", required = true } } },
  move_warp_event = {
    fields = {
      warpId = { type = "scalar_or_value", required = true },
      fieldX = { type = "scalar_or_value", required = true },
      fieldZ = { type = "scalar_or_value", required = true },
    },
  },
  floor_window_show = {
    fields = {
      tileX = { type = "integer", required = true },
      tileY = { type = "integer", required = true },
      floor = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  elevator_anim = {
    fields = {
      direction = { type = "scalar_or_value", required = true },
      length = { type = "scalar_or_value", required = true },
    },
  },
  -- Native gym mechanism commands. `gym_init` is the source gym init that
  -- installs one closed kind in the same tick; the lift, spider ride and
  -- switch flip block on the one registered mechanism task. The spider
  -- selector is the source endpoint byte the ride is currently parked on,
  -- and the switch number selects switch 0 or 1 of the Azalea mask.
  gym_init = { fields = { kind = { type = "enum:gym_mechanism", required = true } } },
  gym_elevator = { fields = {} },
  gym_spinarak = { fields = { selector = { type = "integer", required = true } } },
  gym_switch = { fields = { switchNumber = { type = "integer", required = true } } },
  -- The Ecruteak candle commands: binding and unbinding read the engaged
  -- trainer from the mechanism's own script environment and return in their
  -- tick, while extinguishing blocks until the source shrink task finished.
  -- `useLastInteracted` is the source's raw selector byte: nonzero names the
  -- last interacted actor, zero the engaged trainer of slot 0.
  gym_candle_bind = { fields = {} },
  gym_candle_unbind = { fields = {} },
  gym_candle_extinguish = { fields = { useLastInteracted = { type = "integer", required = true } } },
  -- The Cianwood winch: one blocking command that writes its source boolean
  -- into the caller's output variable.
  gym_winch = { fields = { result = { type = "value", required = true } } },
  -- The Vermilion trash-can commands: the lock action blocks on the gate
  -- task with its two raw selector bytes, the can check writes the source
  -- verdict into its output variable in its own tick, and the resample
  -- re-places the switches in its own tick.
  gym_vermilion_lock = {
    fields = {
      lockno = { type = "integer", required = true },
      relock = { type = "integer", required = true },
    },
  },
  gym_vermilion_can_check = {
    fields = {
      canId = { type = "integer", required = true },
      result = { type = "value", required = true },
    },
  },
  gym_vermilion_resample = { fields = {} },
  -- The Olivine lighthouse light-up: one blocking cinematic command with no
  -- operands, driven by the field-effects owner like the Rocket actions.
  lighthouse_light_up = { fields = {} },
  -- The native trainer engagement family. An engagement slot index is read
  -- through ScriptGetVar like the source reads it; the trainer identity and
  -- message kind operands are likewise value-or-literal. Queries write in
  -- their own tick, the approach start returns in its own tick, and the
  -- approach step yields exactly one source tick per poll.
  trainer_approach_start = { fields = { index = { type = "scalar_or_value", required = true } } },
  trainer_approach_step = {
    fields = {
      index = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  trainer_encounter_type = { fields = { result = { type = "value", required = true } } },
  trainer_engagement_number = {
    fields = {
      index = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  -- The running trainer script's own native trainer number, from the detached
  -- context its launch carried.
  trainer_active_number = { fields = { result = { type = "value", required = true } } },
  -- ScrCmd_TrainerMessage prints the source pair's field speech with the
  -- native print-only wait; a missing pair has no speech to print.
  trainer_message = {
    fields = {
      trainer = { type = "scalar_or_value", required = true },
      kind = { type = "scalar_or_value", required = true },
    },
  },
  -- The source's three ordered message-kind outputs: intro, after-battle and
  -- single-mon refusal for an ordinary trainer, or the first/second double
  -- pair variants. The rematch form answers the phone-rematch kinds.
  trainer_message_params = {
    fields = {
      intro = { type = "value", required = true },
      after = { type = "value", required = true },
      shortIntro = { type = "value", required = true },
    },
  },
  trainer_rematch_message_params = {
    fields = {
      intro = { type = "value", required = true },
      after = { type = "value", required = true },
      shortIntro = { type = "value", required = true },
    },
  },
  trainer_is_double = { fields = { result = { type = "value", required = true } } },
  -- ScrCmd_EncounterMusic saves the field music and plays the trainer class's
  -- eyes-meet sequence for the map's native region, then waits one tick.
  trainer_encounter_music = { fields = { trainer = { type = "scalar_or_value", required = true } } },
  party_can_double_battle = { fields = { result = { type = "value", required = true } } },
  -- ScrCmd_SetLastTalkedTrainerMovement rewrites the talked-to trainer's live
  -- movement from its facing, including its double-battle pair partner.
  trainer_last_talked_movement = { fields = {} },
  -- ScrCmd_GetObjectMovementType answers the actor's own current native
  -- movement selector.
  object_movement_type = {
    fields = {
      actor = { type = "actor", default = "last_talked" },
      result = { type = "value", required = true },
    },
  },
  -- The Rocket hideout's own source commands. The trap effect and the alarm are
  -- blocking native animations, so they ride the one registered effect owner and
  -- complete only after their source clips and sound finished. The trap kind is
  -- read through ScriptGetVar (a variable or a literal); the power-prop
  -- projection resolves its three source flags in the same tick.
  rocket_trap_effect = { fields = { kind = { type = "scalar_or_value", required = true } } },
  rocket_alarm = { fields = {} },
  rocket_power_props = { fields = {} },
  -- ScrCmd_MapEventKeyAction reads its key through ScriptGetVar and its action
  -- as a raw byte: a nonzero action writes that key slot's source magic value
  -- into its own world variable, zero writes zero.
  map_event_key = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      action = { type = "integer", required = true },
    },
  },
  -- ScrCmd_RocketCostumeFlagCheck writes the source costume flag into an output
  -- variable; the flag action reads one raw selector byte where nonzero sets and
  -- zero clears it. The flag is the source's own symbolic identity, supplied by
  -- the lowering; neither command touches the avatar.
  rocket_costume_check = {
    fields = {
      flag = { type = "string", required = true },
      result = { type = "value", required = true },
    },
  },
  rocket_costume_action = {
    fields = {
      flag = { type = "string", required = true },
      mode = { type = "integer", required = true },
    },
  },
  -- ScrCmd_SetFollowMonInhibitState reads one raw byte and writes the durable
  -- follower inhibit bit in the same tick.
  follower_set_inhibited = { fields = { inhibited = { type = "integer", required = true } } },
  field_clock_hour = { fields = { result = { type = "value", required = true } } },
  shake_camera = {
    fields = {
      amplitudeX = { type = "number", required = true },
      amplitudeY = { type = "number", required = true },
      intervalTicks = { type = "integer", required = true },
      count = { type = "integer", required = true },
    },
  },
  actor_oscillate = {
    fields = {
      actor = { type = "actor", required = true },
      cycles = { type = "scalar_or_value", required = true },
      degreesPerTick = { type = "scalar_or_value", required = true },
      amplitudeX = { type = "scalar_or_value", required = true },
      amplitudeZ = { type = "scalar_or_value", required = true },
    },
  },
  random = {
    fields = {
      maxExclusive = { type = "integer", required = true },
      result = { type = "value", required = true },
    },
  },
  random_chance = {
    fields = {
      chance = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  -- Mon and party operations. Every node names a semantic service behavior;
  -- no node carries a source opcode, and slot positions are zero-based party
  -- slots. Search results write the zero-based slot or 6 when no mon
  -- matches; boolean results write 1 or 0.
  give_mon = {
    fields = {
      species = { type = "scalar_or_value", required = true },
      level = { type = "scalar_or_value", required = true },
      heldItem = { type = "scalar_or_value" },
      form = { type = "scalar_or_value" },
      ability = { type = "scalar_or_value" },
      result = { type = "value", required = true },
    },
  },
  -- Blocking starter selection. The runtime pre-creates the three
  -- provider-ordered candidates, runs the modal choice, and publishes the
  -- exact confirmed instance; the resumed script owns its story flags.
  choose_starter = { fields = {} },
  place_starter_balls = { fields = {} },
  return_loan_mon = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value" },
    },
  },
  set_mon_move = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      moveSlot = { type = "scalar_or_value", required = true },
      move = { type = "scalar_or_value", required = true },
    },
  },
  mon_has_move = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      move = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_slot_with_move = {
    fields = {
      move = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  count_mon_moves = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  mon_forget_move = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      moveSlot = { type = "scalar_or_value", required = true },
    },
  },
  mon_get_move = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      moveSlot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_count = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  party_count_not_egg = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  party_count_egg = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  count_alive_mons = {
    fields = {
      excludeSlot = { type = "scalar_or_value" },
      result = { type = "value", required = true },
    },
  },
  -- The same conscious non-egg party count including every stored PC box mon
  -- (ScrCmd_CountAliveMonsAndPC).
  count_alive_mons_and_pc = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  party_count_at_or_below_level = {
    fields = {
      level = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  count_species = {
    fields = {
      species = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_slot_with_species = {
    fields = {
      species = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_slot_with_nature = {
    fields = {
      nature = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_slot_with_fateful_encounter = {
    fields = {
      species = { type = "scalar_or_value" },
      result = { type = "value", required = true },
    },
  },
  party_mon_species = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_mon_types = {
    fields = {
      type1 = { type = "value", required = true },
      type2 = { type = "value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  party_mon_level = {
    fields = {
      result = { type = "value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  party_mon_is_mine = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_mon_nature = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_mon_friendship = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  mon_add_friendship = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  mon_sub_friendship = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  party_mon_gender = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_mon_contest_value = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      contestType = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  mon_add_contest_value = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      contestType = { type = "scalar_or_value", required = true },
      amount = { type = "scalar_or_value", required = true },
    },
  },
  party_mon_form = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  set_mon_form = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      form = { type = "scalar_or_value", required = true },
    },
  },
  party_mon_ribbon_count = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  party_mon_shiny_leaf_count = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  try_give_shiny_leaf_crown = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
    },
  },
  party_ribbon_count = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  party_has_pokerus = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  party_has_held_item = {
    fields = {
      item = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  -- Generic Bag/item operations. Every node names a semantic inventory or
  -- catalog behavior; no node carries a source opcode. Item and quantity
  -- operands are value-or-variable references holding native item identities;
  -- the service resolves them once through the catalog. Boolean results
  -- write 1 or 0, pocket queries write the native pocket id, and quantity
  -- queries write the exact owned count.
  bag_add_item = {
    fields = {
      item = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  bag_take_item = {
    fields = {
      item = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  bag_has_space = {
    fields = {
      item = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  bag_has_item = {
    fields = {
      item = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  item_is_tmhm = {
    fields = {
      item = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  item_get_pocket = {
    fields = {
      item = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  bag_get_quantity = {
    fields = {
      item = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  -- Fashion Case inventory operations. Accessory ids 0..99 and contest
  -- background ids 0..17 are native source identities; the injected Fashion
  -- Case owner validates them and the source quantity caps. Boolean queries
  -- write 1 or 0 in the same tick.
  give_accessory = {
    fields = {
      accessory = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
    },
  },
  can_give_accessory = {
    fields = {
      accessory = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  has_accessory_count = {
    fields = {
      accessory = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  take_fashion_accessory = {
    fields = {
      accessory = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
    },
  },
  get_random_givable_accessory = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  check_gift_accessories_full = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  get_random_gift_accessory = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  check_has_all_backdrops = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  get_random_missing_backdrop = {
    fields = {
      result = { type = "writable_value", required = true },
    },
  },
  give_contest_background = {
    fields = {
      background = { type = "scalar_or_value", required = true },
    },
  },
  has_wallpaper = {
    fields = {
      background = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  apricorn_tree_anim = { fields = { result = { type = "value", required = true } } },
  apricorn_tree_color = { fields = { result = { type = "value", required = true } } },
  apricorn_give = {
    fields = {
      color = { type = "scalar_or_value", required = true },
      quantity = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  apricorn_name = {
    fields = {
      slot = { type = "integer", required = true },
      color = { type = "scalar_or_value", required = true },
    },
  },
  party_lead = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  party_lead_alive = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  party_legal_check = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  check_kyogre_groudon = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  -- Durable badge progression: generic validation owns operand shapes
  -- only; badge meanings stay in the injected progression service.
  check_badge = {
    fields = {
      badge = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  award_badge = {
    fields = {
      badge = { type = "scalar_or_value", required = true },
    },
  },
  count_badges = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  award_running_shoes = { fields = {} },
  check_running_shoes = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  heal_party = { fields = {} },
  -- Dex count, rating, grant, and alphabet operations. Every node names
  -- one semantic behavior of the injected dex or mon service; no node
  -- carries a source opcode. Counts read explicit display membership,
  -- evaluation selects generated bands and gendered messages with the
  -- music value written before an aliased message value, grants publish
  -- the owner before their compatibility writes, synthetic sightings
  -- preserve their specimen effects, and the specialized form operations
  -- restage through the mon service. Only the Deoxys change and the
  -- alphabet check yield one tick; the rest continue the same tick.
  pokedex_count = {
    fields = {
      mode = { type = "enum:pokedex_mode", required = true },
      kind = { type = "enum:pokedex_count_kind", required = true },
      result = { type = "value", required = true },
    },
  },
  pokedex_evaluate = {
    fields = {
      mode = { type = "enum:pokedex_mode", required = true },
      result = { type = "value", required = true },
      musicResult = { type = "value", required = true },
    },
  },
  has_pokedex = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  give_pokedex = { fields = {} },
  pokedex_complete = {
    fields = {
      mode = { type = "enum:pokedex_mode", required = true },
      result = { type = "value", required = true },
    },
  },
  enable_pokedex_form_detection = { fields = {} },
  national_pokedex = {
    fields = {
      action = { type = "enum:national_pokedex_action", required = true },
      result = { type = "value", required = true },
    },
  },
  caught_unown_count = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  caught_all_unown_letters = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  observe_species = {
    fields = {
      species = { type = "scalar_or_value", required = true },
    },
  },
  has_seen_species = {
    fields = {
      species = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  set_party_deoxys_form = {
    fields = {
      form = { type = "scalar_or_value", required = true },
    },
  },
  update_rotom_form = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      defaultMoveSlot = { type = "scalar_or_value", required = true },
      unused = { type = "scalar_or_value", required = true },
      form = { type = "scalar_or_value", required = true },
    },
  },
  -- Word editor and learned-word operations. The edit suspends the script
  -- on the script-owned word editor: mode 1 edits two words, modes 2..5
  -- edit the matching Battle Tower phrase slot, and any other kind takes
  -- the single-word default. The single-output wrapper kind 1 has no
  -- second word and never opens. Cancellation and unchanged acceptance
  -- write result zero and leave word outputs pending; changed acceptance
  -- writes result one, then the words in source order. The greeting edits
  -- the separate terminal phrase, restores the field itself, and reports
  -- acceptance even unchanged. Buffering snapshots its evaluated slot
  -- and word (the null identity stays empty), trendy learning draws
  -- exactly once per grant through the labeled random stream, and the
  -- deferred-parent branches read explicit context records. Only the
  -- fashion title yields a tick and only the editor, greeting, opponent
  -- intro, and Trainer House intro block; the rest continue same tick.
  easy_chat_edit = {
    fields = {
      kind = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
      word1 = { type = "value", required = true },
      word2 = { type = "value" },
    },
  },
  easy_chat_buffer = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      word = { type = "scalar_or_value", required = true },
    },
  },
  easy_chat_unlock_trendy = {
    fields = {
      result = { type = "value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  easy_chat_all_trendy = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  easy_chat_fixed_phrase = {
    fields = {
      result = { type = "value", required = true },
      word1 = { type = "scalar_or_value", required = true },
      word2 = { type = "scalar_or_value", required = true },
      word3 = { type = "scalar_or_value", required = true },
      word4 = { type = "scalar_or_value", required = true },
    },
  },
  easy_chat_greeting = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  frontier_intro_message = {
    fields = {
      index = { type = "integer", required = true },
    },
  },
  fashion_title_word = {
    fields = {
      word = { type = "scalar_or_value", required = true },
    },
  },
  union_own_chat_message = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  union_partner_language = {
    fields = {
      mode = { type = "integer", required = true },
    },
  },
  trainer_house_intro_message = {
    fields = {
      index = { type = "scalar_or_value", required = true },
    },
  },
  -- Source gift egg: two u16 operands resolve before the capacity
  -- check, a full party is a same-tick no-op with no result, and a free
  -- slot creates exactly one level-1 unhatched egg without dex, stat,
  -- naming, or hatching effects.
  give_egg = {
    fields = {
      species = { type = "scalar_or_value", required = true },
      locationOffset = { type = "scalar_or_value", required = true },
    },
  },
  -- Primo password checks: the result comes first so aliasing writes
  -- after every input evaluates, exactly like the source same-tick
  -- commands. Wallpaper answers publish through the box owner; egg
  -- answers only report their code.
  primo_password = {
    fields = {
      kind = { type = "enum:primo_password_kind", required = true },
      word1 = { type = "scalar_or_value", required = true },
      word2 = { type = "scalar_or_value", required = true },
      word3 = { type = "scalar_or_value", required = true },
      word4 = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  -- Local avatar text snapshots: the current saved class and the four
  -- offered class names buffer into ordinary text slots same tick.
  buffer_union_avatar_class = {
    fields = {
      slot = { type = "buffer_slot", required = true },
    },
  },
  buffer_union_avatar_choices = { fields = {} },
  -- Offered avatar choice projection: the class behind 288 or the
  -- native sprite behind 558, written to the result same tick.
  union_avatar_choice = {
    fields = {
      choice = { type = "scalar_or_value", required = true },
      attribute = { type = "enum:union_avatar_attribute", required = true },
      result = { type = "value", required = true },
    },
  },
  -- Saved avatar selection: persists the normalized row for the chosen
  -- native sprite same tick, with no visual or network effect.
  set_union_avatar = {
    fields = {
      sprite = { type = "scalar_or_value", required = true },
    },
  },
  -- The Day Care family. Every query writes its source output variable in the
  -- same tick and buffers the source display text; the deposit and withdrawal
  -- move canonical custody, and the sanitize primitive answers its own native
  -- result. Slot and buffer selectors are ScriptGetVar reads; result, cost,
  -- growth, species, and action operands are output variables.
  daycare_mon_nicknames = { fields = {} },
  daycare_state = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  daycare_retrieve_mon = {
    fields = {
      result = { type = "value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  daycare_withdraw_cost = {
    fields = {
      result = { type = "value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  daycare_growth = {
    fields = {
      result = { type = "value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  daycare_tail_mon = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  daycare_deposit = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
    },
  },
  daycare_mon_stats = {
    fields = {
      nicknameBuffer = { type = "scalar_or_value", required = true },
      levelBuffer = { type = "scalar_or_value", required = true },
      genderBuffer = { type = "scalar_or_value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  daycare_sanitize_mon = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  daycare_update_objects = { fields = {} },
  -- The Day Care egg pair: the source reset clears the pending identity and the
  -- cycle progress in the same tick, and the gift hands the resolved egg to the
  -- party. The two queries write the native category and the pending-identity
  -- answer to their output variable in the same tick.
  daycare_reset_egg = { fields = {} },
  daycare_give_egg = { fields = {} },
  daycare_compatibility = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  daycare_check_egg = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  -- The source hatch scene: EggHatchAnim blocks the script on the hatch
  -- application until the presentation, the hatch receipt and the optional
  -- nickname question finish and the field is restored.
  egg_hatch_anim = { fields = {} },
  -- The NPC exchange family. ScrCmd_LoadNPCTrade parks the trade identity on the
  -- script instance; the three queries read that parked record and write their
  -- native identity in the same tick; ScrCmd_NPCTradeExec blocks the script on
  -- the exchange application for one party slot; ScrCmd_NPCTradeEnd releases the
  -- parked context. GiveLoanMon and CheckReturnLoanMon read their own raw
  -- operands: the loaned record is handed out in the same tick, and the return
  -- check writes the source priority code.
  npc_trade_load = {
    fields = {
      tradeId = { type = "integer", required = true },
    },
  },
  npc_trade_offered_species = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  npc_trade_requested_species = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  npc_trade_unused_flag = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  npc_trade_exec = {
    fields = {
      slot = { type = "value", required = true },
    },
  },
  npc_trade_end = { fields = {} },
  give_loan_mon = {
    fields = {
      tradeId = { type = "integer", required = true },
      level = { type = "integer", required = true },
      mapId = { type = "integer", required = true },
    },
  },
  check_return_loan_mon = {
    fields = {
      tradeId = { type = "integer", required = true },
      slot = { type = "value", required = true },
      result = { type = "value", required = true },
    },
  },
  -- The scripted Summary and move-reminder family. ScrCmd_PokemonSummaryScreen
  -- blocks the script on the Summary application: its byte page selector
  -- chooses the plain Summary or the move-picker page, and the two value
  -- operands name the party slot and the prospective move.
  -- ScrCmd_GetMoveSelection reads that same-tick answer -- the final party
  -- slot, or the picker's move row including 4 for cancellation -- and frees
  -- it. ScrCmd_OpenLearnForgetMove blocks on the deletion picker for one party
  -- slot and ScrCmd_GetLearnForgetMoveResult maps its answer to 255 on
  -- cancellation. ScrCmd_MonHasRelearnableMoves answers the source query in
  -- the same tick with its output variable first. ScrCmd_MoveRelearnerInit and
  -- ScrCmd_MoveTutorInit block on the shared reminder application, and
  -- ScrCmd_MoveRelearnerGetResult writes 0 only when that application
  -- published a move.
  pokemon_summary_screen = {
    fields = {
      mode = { type = "integer", required = true },
      slot = { type = "scalar_or_value", required = true },
      moveToLearn = { type = "scalar_or_value", required = true },
    },
  },
  get_move_selection = {
    fields = {
      mode = { type = "integer", required = true },
      result = { type = "value", required = true },
    },
  },
  open_learn_forget_move = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
    },
  },
  get_learn_forget_move_result = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  mon_has_relearnable_moves = {
    fields = {
      result = { type = "value", required = true },
      slot = { type = "scalar_or_value", required = true },
    },
  },
  move_relearner_init = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
    },
  },
  move_tutor_init = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      move = { type = "scalar_or_value", required = true },
    },
  },
  move_relearner_get_result = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  -- The Frontier move tutor family (src/field/scrcmd_move_tutor.c): the party
  -- slot, tutor selector and page are value references, the result variables
  -- are the script's own outputs, and the taught move is the source move
  -- identity the generated list answered.
  tutor_move_page_count = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      tutorNpc = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  tutor_choose_move = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      tutorNpc = { type = "scalar_or_value", required = true },
      page = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  tutor_move_teach = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      moveSlot = { type = "scalar_or_value", required = true },
      move = { type = "scalar_or_value", required = true },
    },
  },
  tutor_move_price = {
    fields = {
      move = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  headbutt_tutor_eligible = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "writable_value", required = true },
    },
  },
  -- The original Togepi gift carries no operands and runs in the same tick:
  -- the source checks party room before any creation draw.
  give_togepi_egg = { fields = {} },
  -- ScrCmd_MonIsFromTogepiEgg reads the party slot it names and writes the
  -- source matcher answer to its output variable in the same tick.
  mon_is_from_togepi_egg = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  -- Party-screen selection. The launch node blocks on the party_select
  -- task with the source selection policy and opening slot; the completed
  -- slot parks on the script instance for the companion result node, which
  -- copies it (or the source cancellation value) into its variable and
  -- rejects anything else. The Day Care context also reports the source
  -- action, so the result node writes the action variable only when the
  -- script names one.
  party_select = {
    fields = {
      policy = { type = "enum:party_select_policy", default = "occupied" },
      initialSlot = { type = "scalar_or_value" },
    },
  },
  party_select_result = {
    fields = {
      result = { type = "value", required = true },
      action = { type = "value" },
    },
  },
  pokemon_nickname_input = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  -- Rival naming blocks the parent script on the shared field naming screen
  -- and returns the source no-input result to the destination variable.
  rival_naming = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  -- Field-task request. The pending form claims the runtime-owned queue
  -- for the menu-to-field builtin; the explicit form carries a source
  -- move key plus the zero-based mon slot for source lowering. No
  -- map/badge/HGSS constants here: only the source tag, exact keys, and
  -- scalar/value operands are validated, with mixed forms rejected.
  field_move = {
    fields = {
      source = { type = "string", required = true },
      move = { type = "string" },
      slot = { type = "scalar_or_value" },
    },
  },
  -- Battle launch and result. A launch suspends the script on the battle
  -- task: the injected battle host owns the lifetime and the commit, and
  -- the completed task writes the script-visible outcome code into the
  -- result variable. The result read answers from the host's latest
  -- committed outcome (1 for a won or caught battle, else 0), so scripts
  -- branch on real results without touching battle internals. No numeric
  -- source flags here: only the semantic kind, opaque kind-specific
  -- details validated by the host, and variable references.
  battle_launch = {
    fields = {
      launchId = { type = "scalar_or_value" },
      kind = { type = "enum:battle_kind", required = true },
      details = { type = "serializable" },
      result = { type = "value" },
    },
  },
  battle_result = {
    fields = {
      result = { type = "value", required = true },
      context = { type = "enum:battle_result_context", default = "battle_won" },
      useResultVariable = { type = "boolean" },
    },
  },
  -- The source field Pokémon picture window (opcodes 452/453): show reads its
  -- species and gender as values through the field's own presentation owner,
  -- and close releases the open window with no operands.
  mon_picture_show = {
    fields = {
      species = { type = "scalar_or_value", required = true },
      gender = { type = "scalar_or_value", required = true },
    },
  },
  mon_picture_close = { fields = {} },
  -- ScrCmd_CheckEventKey compares one stored event-key variable against its
  -- source magic word and writes the answer into the caller's output variable.
  -- The key's variable identity and magic come from the lowering, so the raw
  -- key selector never reaches the runtime.
  check_event_key = {
    fields = {
      variable = { type = "string", required = true },
      magic = { type = "integer", required = true },
      result = { type = "value", required = true },
    },
  },
  -- ScrCmd_CheckGameClearFlag/ScrCmd_SetGameClearFlag read and set the save's
  -- own game-clear flag in their tick.
  -- ScrCmd_GiveRibbon reads the party slot and the source ribbon identity
  -- through ScriptGetVar; the producer resolves the identity to the stored
  -- boxed ribbon bit, so the node carries only that semantic binding.
  give_ribbon = {
    fields = {
      slot = { type = "scalar_or_value", required = true },
      ribbonField = { type = "enum:ribbon_field", required = true },
      ribbonBit = { type = "integer", required = true },
    },
  },
  check_game_clear = {
    fields = {
      flag = { type = "string", required = true },
      result = { type = "value", required = true },
    },
  },
  set_game_clear = { fields = { flag = { type = "string", required = true } } },
  -- The source legendary-story scenes. ScrCmd_ShowLegendaryWing reads its kind
  -- through ScriptGetVar; ScrCmd_LanceFlyAway names two object ids the same
  -- way; ScrCmd_Cinematic reads one halfword scene number; the Sinjoh circle
  -- and egg cutscenes take no operand and one raw variant byte.
  legend_wing = { fields = { kind = { type = "scalar_or_value", required = true } } },
  -- ScrCmd_HallOfFameAnim reads the non-Egg party count through ScriptGetVar and
  -- blocks on the machine's own ball effect.
  hall_of_fame_anim = { fields = { count = { type = "scalar_or_value", required = true } } },
  -- ScrCmd_HOFCredits carries one raw halfword: the Red battle outcome the
  -- shared game-clear policy branches on.
  hof_credits = { fields = { vsRed = { type = "integer", required = true } } },
  lance_departure = {
    fields = {
      first = { type = "scalar_or_value", required = true },
      second = { type = "scalar_or_value", required = true },
    },
  },
  sinjoh_unown_circle = { fields = {} },
  sinjoh_egg_cutscene = { fields = { choice = { type = "integer", required = true } } },
  -- ScrCmd_SinjohFreezeAllModels clears the stage objects' active flags and
  -- ScrCmd_SinjohSetChosenLegend reads one raw choice byte and blocks on the
  -- stage's common animation boundary. ScrCmd_MystriStageGymmickInit reuses the
  -- closed gym init node with its own kind.
  gym_sinjoh_freeze = { fields = {} },
  gym_sinjoh_choose = { fields = { choice = { type = "integer", required = true } } },
  -- The source native-roamer creation (opcode 464): one raw source slot index
  -- the field roamer owner materializes and activates.
  create_roamer = { fields = { slot = { type = "integer", required = true } } },
  -- Follower operations. Every node routes to the one field following
  -- controller through the injected collaborator; boolean results write 1
  -- or 0, and the movement mode carries one semantic mode string.
  follower_is_active = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  follower_partner_state = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  follower_face_player = { fields = {} },
  follower_set_paused = {
    fields = {
      paused = { type = "scalar_or_value", required = true },
    },
  },
  follower_wait = { fields = {} },
  follower_interact = { fields = {} },
  follower_set_movement_type = {
    fields = {
      movementType = { type = "enum:follower_movement_type", required = true },
    },
  },
  follower_reposition = {
    fields = {
      a = { type = "scalar_or_value", required = true },
      b = { type = "scalar_or_value", required = true },
    },
  },
  follower_is_event_trigger = {
    fields = {
      kind = { type = "scalar_or_value", required = true },
      param = { type = "scalar_or_value", required = true },
      result = { type = "value", required = true },
    },
  },
  follower_transition = { fields = {} },
  follower_recall = { fields = {} },
  follower_hop_into_ball = { fields = {} },
  follower_move_to_player = { fields = {} },
  game_version = {
    fields = {
      result = { type = "value", required = true },
    },
  },
  set_mystery_gift_active = { fields = {} },
  load_event_sound_effects = { fields = {} },
  -- Field-move cue operations. The cut-in blocks until the cue service
  -- reports its blocking cue finished; the effect cue clears the done
  -- variable and the service completes it, the script only polls it.
  field_move_cut_in = { fields = { slot = { type = "scalar_or_value", required = true } } },
  field_move_effect = {
    fields = {
      effect = { type = "integer", required = true },
      done = { type = "value", required = true },
    },
  },
  follower_gesture = {
    fields = {
      gesture = { type = "enum:follower_gesture", required = true },
      a = { type = "integer" },
      b = { type = "integer" },
    },
  },
  -- Field-move aftermath: the Rock Smash wild-encounter-then-item roll writes
  -- the found flag and item; a started battle suspends the script on the
  -- battle task. The Headbutt attempt writes whether a battle started.
  rock_smash_item_check = {
    fields = {
      followerUsing = { type = "scalar_or_value", required = true },
      found = { type = "value", required = true },
      item = { type = "value", required = true },
    },
  },
  -- Sweet Scent: blocks on the scent task, which writes the outcome code
  -- (0 nothing, 1 faded weather, 2 a wild encounter is prepared).
  sweet_scent = {
    fields = {
      result = { type = "value", required = true },
      slot = { type = "scalar_or_value" },
      honey = { type = "boolean" },
    },
  },
  -- Ice block push: blocks on the push task until the block faced by the
  -- stopped slide settles.
  ice_block_push = { fields = {} },
  -- Fishing rod: the cast stage blocks through the cast, bite, and reel and
  -- writes the outcome (0 no bite, 1 reeled too soon, 2 got away, 3 landed);
  -- the put_away stage stows the rod before the result is acted on.
  fishing = {
    fields = {
      stage = { type = "string", required = true },
      rod = { type = "string" },
      result = { type = "value" },
    },
  },
  try_headbutt_encounter = { fields = { result = { type = "value", required = true } } },
  follower_add_mood = { fields = { amount = { type = "integer", required = true } } },
  follower_swap_with_player = { fields = {} },
  follower_inactive_or_visible = { fields = { result = { type = "value", required = true } } },
  party_lead_has_type = {
    fields = {
      type = { type = "integer", required = true },
      result = { type = "value", required = true },
    },
  },
  buffer_capitalize = { fields = { slot = { type = "buffer_slot", required = true } } },
  unsupported = {
    fields = {
      command = { type = "integer", required = true },
      originalName = { type = "string" },
      arguments = { type = "scalar_list", default = {} },
      sourceOffset = { type = "integer" },
      reason = { type = "string" },
    },
  },
}

-- Step-level fields shared by every operation . `key`
-- stabilizes a node's identity in the node map across non-semantic edits;
-- `provenance` carries source offsets/opcodes and drives generated `src:`
-- node IDs (the compiler maps it onto the node's `source` field). The step
-- field is named `provenance` because `copy_var` owns the `source` operand
-- name; the compiler keeps an operation-owned `source` operand and never
-- lets the provenance payload clobber it. Both are additive API 1 fields:
-- identity and provenance, never runtime semantics. Both drive node IDs,
-- and node IDs are revision inputs: the graph revision hashes a projection
-- keyed by node ID, so author `key` edits change the revision, and
-- provenance identity edits do too for generated `src:` nodes. Only the
-- node `source` provenance payload (opcodes, ...) is excluded from that
-- hash.
Schema.STEP_FIELDS = {
  key = { type = "string" },
  provenance = { type = "source_provenance" },
}
for _, op in pairs(Schema.OPERATIONS) do
  for name, spec in pairs(Schema.STEP_FIELDS) do
    op.fields[name] = spec
  end
end

-- Normative constructor index. Grouped exactly like the schema tables.
Schema.CONSTRUCTORS = {
  {
    section = "Resource and reference constructors",
    rows = {
      {
        signature = "S.script(spec)",
        canonical = 'kind="field_script"',
        notes = "Requires api, id, and steps; supplies kind.",
      },
      { signature = "S.var(id)", canonical = 'value="var"', notes = "Persistent/project-owned variable reference." },
      {
        signature = "S.local_(name)",
        canonical = 'value="local"',
        notes = "Instance-local reference. Trailing underscore is part of API.",
      },
      { signature = "S.arg(name)", canonical = 'value="arg"', notes = "Call argument reference." },
      { signature = "S.actor(id)", canonical = 'ref="actor", id=id', notes = "Map/public actor ID." },
      { signature = "S.player()", canonical = 'ref="actor", special="player"', notes = "" },
      { signature = "S.self()", canonical = 'ref="actor", special="self"', notes = "Trigger-owning object." },
      { signature = "S.lastTalked()", canonical = 'ref="actor", special="last_talked"', notes = "" },
      { signature = "S.partner()", canonical = 'ref="actor", special="partner"', notes = "" },
      { signature = "S.cameraTarget()", canonical = 'ref="actor", special="camera_target"', notes = "" },
      {
        signature = "S.actorIndex(index)",
        canonical = 'ref="actor", mapIndex=index',
        notes = "Numeric local map-object index resolved against the current map at runtime.",
      },
      {
        signature = "S.externalMessage(bank, id)",
        canonical = 'message="external"',
        notes = "Both operands may be values.",
      },
    },
  },
  {
    section = "Text-value constructors",
    rows = {
      { signature = "S.playerName()", canonical = "text=player_name", notes = "" },
      { signature = "S.rivalName()", canonical = "text=rival_name", notes = "" },
      { signature = "S.friendName()", canonical = "text=friend_name", notes = "" },
      { signature = "S.integerText(value)", canonical = "text=integer", notes = "" },
      { signature = "S.itemName(value)", canonical = "text=item_name", notes = "" },
      { signature = "S.itemNameIndefinite(value)", canonical = "text=item_name_indefinite", notes = "" },
      { signature = "S.itemNamePlural(value)", canonical = "text=item_name_plural", notes = "" },
      {
        signature = "S.berryName(item, quantity)",
        canonical = "text=berry_name",
        notes = "Quantity selects the source singular/plural berry form.",
      },
      { signature = "S.pocketName(value)", canonical = "text=pocket_name", notes = "" },
      { signature = "S.moveName(value)", canonical = "text=move_name", notes = "" },
      { signature = "S.tmhmMoveName(value)", canonical = "text=tmhm_move_name", notes = "" },
      { signature = "S.speciesName(value)", canonical = "text=species_name", notes = "" },
      {
        signature = "S.partySpeciesName(position)",
        canonical = "text=party_species_name",
        notes = "Read-only party lookup.",
      },
      { signature = "S.partyNickname(position)", canonical = "text=party_nickname", notes = "Read-only party lookup." },
      {
        signature = "S.partyMonMoveName(position, moveSlot)",
        canonical = "text=party_mon_move_name",
        notes = "Read-only party lookup.",
      },
      { signature = "S.natureName(value)", canonical = "text=nature_name", notes = "Native 0..24 nature identity." },
      { signature = "S.trainerClassName(value)", canonical = "text=trainer_class_name", notes = "" },
      {
        signature = "S.starterSpeciesName()",
        canonical = "text=starter_species_name",
        notes = "Read-only world-state lookup.",
      },
      { signature = "S.mapName(value)", canonical = "text=map_name", notes = "" },
      {
        signature = "S.pokeathlonCourseName(value)",
        canonical = "text=pokeathlon_course_name",
        notes = "Course-name message for the source course id.",
      },
      {
        signature = "S.fashionName(value)",
        canonical = "text=fashion_name",
        notes = "Plain accessory name for source accessory id 0..99.",
      },
      {
        signature = "S.fashionNameIndefinite(value)",
        canonical = "text=fashion_name_indefinite",
        notes = "Article-bearing accessory name for source accessory id 0..99.",
      },
      {
        signature = "S.backgroundName(value)",
        canonical = "text=background_name",
        notes = "Contest background name for source background id 0..17.",
      },
      {
        signature = "S.gendered(maleMessage, femaleMessage)",
        canonical = "text=gendered_message",
        notes = "Message selection, not rendered text concatenation.",
      },
    },
  },
  {
    section = "General value constructors",
    rows = {
      {
        signature = "S.flagValue(flag)",
        canonical = "value=flag_value",
        notes = "Returns numeric 1 or 0; flag may be static or dynamic.",
      },
      {
        signature = "S.playerGenderValue()",
        canonical = "value=player_gender_value",
        notes = "HGSS-compatible numeric value.",
      },
      {
        signature = "S.friendSpriteValue()",
        canonical = "value=friend_sprite_value",
        notes = "Opposite-gender friend NPC sprite constant.",
      },
      {
        signature = "S.objectIdValue(ref)",
        canonical = "value=object_id",
        notes = "Used by imported trigger comparisons.",
      },
      {
        signature = "S.backgroundIdValue()",
        canonical = "value=trigger_background_id",
        notes = "Reads current trigger context.",
      },
      {
        signature = "S.triggerDirectionValue()",
        canonical = "value=trigger_direction",
        notes = "Reads normalized trigger direction.",
      },
    },
  },
  {
    section = "Condition constructors",
    rows = {
      { signature = "S.eq(a, b)", canonical = "compare eq", notes = "" },
      { signature = "S.ne(a, b)", canonical = "compare ne", notes = "" },
      { signature = "S.lt(a, b)", canonical = "compare lt", notes = "" },
      { signature = "S.le(a, b)", canonical = "compare le", notes = "" },
      { signature = "S.gt(a, b)", canonical = "compare gt", notes = "" },
      { signature = "S.ge(a, b)", canonical = "compare ge", notes = "" },
      { signature = "S.flag(idOrValue)", canonical = "flag", notes = "expected true." },
      { signature = "S.not_(condition)", canonical = "not", notes = "Trailing underscore is part of API." },
      { signature = "S.all(conditions)", canonical = "all", notes = "Empty list is true." },
      { signature = "S.any(conditions)", canonical = "any", notes = "Empty list is false." },
      { signature = "S.exists(actorRef)", canonical = "actor_exists", notes = "" },
      { signature = "S.truthy(value)", canonical = "truthy", notes = "Only false and nil are false." },
    },
  },
  {
    section = "Control-flow constructors",
    notes = "All step constructors take one canonical spec table (the schema field names); generated scripts emit raw canonical step tables and never call these.",
    rows = {
      { signature = "S.noop(spec)", canonical = "op=noop", notes = "spec optional." },
      { signature = "S.stop(spec)", canonical = "op=stop", notes = "Normal script completion; spec optional." },
      {
        signature = "S.yieldTick(spec)",
        canonical = "op=yield_tick",
        notes = "Generated/advanced explicit one-tick source yield; spec optional.",
      },
      {
        signature = "S.setAuxiliaryUiVisible(spec)",
        canonical = "op=set_auxiliary_ui_visible",
        notes = "spec={visible=boolean}; imported HGSS visibility synchronization blocks as needed.",
      },
      {
        signature = "S.setSavedAuxiliaryUiVisible(spec)",
        canonical = "op=set_saved_auxiliary_ui_visible",
        notes = "spec={visible=boolean}; names the auxiliary return target the next overworld restore applies, without changing current visibility or blocking.",
      },
      {
        signature = "S.choose(spec)",
        canonical = "op=choose",
        notes = "Semantic field menu; spec={items,result,cancellable=false,cancelValue=nil,initialCursor=0}. Cancellable menus require cancelValue (false is valid); initialCursor must identify an item. Directional navigation follows the resolved layout: single-column left/right is a no-op and multi-column movement uses neighboring rows and columns. No callbacks.",
      },
      {
        signature = "S.waitTicks(spec)",
        canonical = "op=wait_ticks",
        notes = "spec={ticks>=1,countdownVariable=nil}; first poll next tick, continuation one tick after completion; countdownVariable mirrors the countdown into an observable variable like the source engine.",
      },
      { signature = "S.if_(spec)", canonical = "op=if", notes = "spec={condition,yes={},no={}}." },
      { signature = "S.switch(spec)", canonical = "op=switch", notes = "spec={value,cases,default={}}." },
      {
        signature = "S.call(spec)",
        canonical = "op=call",
        notes = "spec={target,args={},result=nil,label=nil}; label enters the composed target at a label instead of its entry.",
      },
      {
        signature = "S.callCommon(spec)",
        canonical = "op=call_common",
        notes = "Generated/advanced common child context; spec={target,args={}}.",
      },
      {
        signature = "S.return_(spec)",
        canonical = "op=return",
        notes = "Trailing underscore is part of API; spec={value=nil}.",
      },
      { signature = "S.label(spec)", canonical = "op=label", notes = "spec={name}; generated fallback." },
      { signature = "S.goto_(spec)", canonical = "op=goto", notes = "spec={target}; generated fallback." },
      {
        signature = "S.gotoIf(spec)",
        canonical = "op=goto_if",
        notes = "spec={condition,target}; generated fallback.",
      },
      {
        signature = "S.gotoScript(spec)",
        canonical = "op=goto_script",
        notes = "spec={script,label=nil}; cross-script same-context jump (shared script tails); resolved through the composition registry at runtime; handwritten scripts are warned.",
      },
      {
        signature = "S.compare(spec)",
        canonical = "op=compare",
        notes = "spec={left,right}; generated low-level fallback.",
      },
      {
        signature = "S.gotoCompared(spec)",
        canonical = "op=goto_compared",
        notes = "spec={operator,target=nil,script=nil,label=nil}; the script/label form is cross-script, resolved through the composition registry at runtime.",
      },
      {
        signature = "S.callCompared(spec)",
        canonical = "op=call_compared",
        notes = "spec={operator,target=nil,script=nil,label=nil}; the script/label form is cross-script.",
      },
      { signature = "S.next(spec)", canonical = "op=next", notes = "Wrapper resources only; spec optional." },
    },
  },
  {
    section = "Field-menu constructors",
    rows = {
      {
        signature = "S.choice(messageRef, value, opts=nil)",
        canonical = "{text=messageRef,value=value}",
        notes = "opts={metadata=nil}; metadata is serializable opaque item data. Placement modes: auto, floating, docked; anchors: auto, top_left, top_right, bottom_left, bottom_right, bottom, side; surfaces: auto, main, auxiliary.",
      },
      {
        signature = "S.menuBegin(spec)",
        canonical = "op=menu_begin",
        notes = "Generated/advanced imported-HGSS builder form.",
      },
      {
        signature = "S.menuAdd(spec)",
        canonical = "op=menu_add",
        notes = "Generated/advanced imported-HGSS builder form.",
      },
      {
        signature = "S.menuExec(spec)",
        canonical = "op=menu_exec",
        notes = "Generated/advanced imported-HGSS builder form.",
      },
    },
  },
  {
    section = "PC application constructors",
    notes = "Typed generated field-script operations for the retained PC applications and terminal services.",
    rows = {
      {
        signature = "S.pcOpen(spec)",
        canonical = "op=pc_open",
        notes = "spec={app,mode}; app is storage, mailbox, or photoAlbum. Mode carries the source storage selector.",
      },
      {
        signature = "S.voltorbFlip(spec)",
        canonical = "op=voltorb_flip",
        notes = "spec={machine,city}; blocks on the card game application and publishes no result.",
      },
      {
        signature = "S.cameronPhoto(spec)",
        canonical = "op=cameron_photo",
        notes = "spec={photoId}; blocks on the native photograph capture and publishes no result.",
      },
      {
        signature = "S.pcCount(spec)",
        canonical = "op=pc_count",
        notes = "spec={kind,result}; kind is mailbox, photos, or seals.",
      },
      {
        signature = "S.pcPhotoFull(spec)",
        canonical = "op=pc_photo_full",
        notes = "spec={result}; writes one exactly when the saved photo album is full.",
      },
      {
        signature = "S.pokeathlonStat(spec)",
        canonical = "op=pokeathlon_stat",
        notes = "spec={stat,result}; writes the clamped source statistic the stat id names.",
      },
      {
        signature = "S.pokeathlonAdjustFanCount(spec)",
        canonical = "op=pokeathlon_adjust_fan_count",
        notes = "spec={subtract,amount}; saturates or floors the fan count.",
      },
      { signature = "S.pcCapsules()", canonical = "op=pc_capsules", notes = "Runs the immediate Capsule UI handler." },
      {
        signature = "S.pcTerminalEffect(spec)",
        canonical = "op=pc_terminal_effect",
        notes = "spec={action,prop}; action is start, on, off, wait, or release.",
      },
      {
        signature = "S.pcHallOfFameStatus(spec)",
        canonical = "op=pc_hof_status",
        notes = "spec={result}; writes the source status result.",
      },
      {
        signature = "S.pcHallOfFameCount(spec)",
        canonical = "op=pc_hof_count",
        notes = "spec={result}; writes the newest recorded clear number after its source tick.",
      },
      {
        signature = "S.pcHallOfFameOpen()",
        canonical = "op=pc_hof_open",
        notes = "Blocks on the shared Hall of Fame showcase child until it closes.",
      },
      {
        signature = "S.restoreOverworld()",
        canonical = "op=restore_overworld",
        notes = "Completes the source application's return boundary.",
      },
    },
  },
  {
    section = "Phone application constructors",
    notes = "Typed field-script operations for the shared foreground phone lane: setup stages one pending request without blocking, run consumes it and blocks, queries and updates resolve synchronously through the injected companion service, and open enters an explicit application mode.",
    rows = {
      {
        signature = "S.phoneSetCall(spec)",
        canonical = "op=phone_set_call",
        notes = "spec={contact,scriptedCall,callScriptID}; the source caller number, its isScriptedCall marker (2 opens the caller's map-script branch) and predefined phone-script identity. The launch is always incoming. Each operand accepts an evaluated value reference.",
      },
      {
        signature = "S.phoneRunCall(spec=nil)",
        canonical = "op=phone_run_call",
        notes = "Consumes the staged request and blocks; faults without one. Takes no operands.",
      },
      {
        signature = "S.pokegearQuery(spec)",
        canonical = "op=pokegear_query",
        notes = "spec={kind,result,contact=nil}; kind is rematch_trainer or contact_registered. Contact-scoped kinds require contact; rematch_trainer writes the resolved native trainer identity or numeric zero, contact_registered writes 1 or 0.",
      },
      {
        signature = "S.pokegearUpdate(spec)",
        canonical = "op=pokegear_update",
        notes = "spec={kind,contact=nil}; kind is register_contact or clear_rematch_seeking, both requiring contact.",
      },
      {
        signature = "S.pokegearOpen(spec)",
        canonical = "op=pokegear_open",
        notes = "spec={mode,contact=nil,direction=nil,kind=nil}; mode is call, townMap, or fly. The call mode requires its full request; modes without a concrete child fail before any effect.",
      },
      {
        signature = "S.pokegearRegisterCard(spec)",
        canonical = "op=pokegear_register_card",
        notes = "spec={card}; card is phone, map, or radio. Phone clears the optional bits; map and radio set theirs.",
      },
      {
        signature = "S.pokegearSetMapUnlockLevel(spec)",
        canonical = "op=pokegear_set_map_unlock_level",
        notes = "spec={level}; level is the source map unlock tier 0..2. Levels at or above three are ignored like the source setter.",
      },
      {
        signature = "S.pokegearSetTrigger(spec)",
        canonical = "op=pokegear_set_trigger",
        notes = "spec={trigger,active,ringSoon?}; trigger names a source slot, active switches it, ringSoon hurries the call like the source. Clearing never replays.",
      },
      {
        signature = "S.phoneResolveContact(spec)",
        canonical = "op=phone_resolve_contact",
        notes = "spec={trainer,result}; writes the matching phonebook number or the none sentinel.",
      },
      {
        signature = "S.phoneContactMessage(spec)",
        canonical = "op=phone_contact_message",
        notes = "spec={contact,kind,bank,entry}; loads one per-kind message pair for the entry under discussion.",
      },
      {
        signature = "S.phoneContactGift(spec)",
        canonical = "op=phone_contact_gift",
        notes = "spec={contact,kind,result}; kind is berry or item. Writes the item key or numeric zero.",
      },
      {
        signature = "S.radioMusicQuery(spec)",
        canonical = "op=radio_music_query",
        notes = "spec={effect,result}; compares one audio-derived effect, writes 1 or 0.",
      },
      {
        signature = "S.momGiftCheck(spec)",
        canonical = "op=mom_gift_check",
        notes = "spec={result}; writes the waiting parent gift key or numeric zero.",
      },
      {
        signature = "S.momGiftHead(spec)",
        canonical = "op=mom_gift_head",
        notes = "spec={item,quantity}; writes the native FIFO head item and quantity, or zero values.",
      },
      {
        signature = "S.momGiftTake()",
        canonical = "op=mom_gift_take",
        notes = "Pops the gift already granted by the source Bag command.",
      },
      {
        signature = "S.buenaPassword(spec)",
        canonical = "op=buena_password",
        notes = "spec={firstWord,correct}; writes the first of three password-word entries and the winning index.",
      },
    },
  },
  {
    section = "Signpost constructors",
    notes = "S.sign and S.trainerTip are the high-level semantic surface: they present the signpost window with a catalogued style id or the semantic appearance value (never source-only type/map data) and delegate to the same signpost host/controller primitives as the imported operations. The six generated/advanced forms map 1:1 onto the imported signpost operations.",
    rows = {
      {
        signature = "S.sign(spec)",
        canonical = "op=sign",
        notes = 'spec={message,appearance="sign"}; appearance is a catalogued style id or the semantic "sign".',
      },
      {
        signature = "S.trainerTip(spec)",
        canonical = "op=trainer_tip",
        notes = 'spec={message,appearance="trainer_tip"}; types at the player text speed and waits for dismissal.',
      },
      {
        signature = "S.signpostSet(spec)",
        canonical = "op=signpost_set",
        notes = "Generated/advanced imported-HGSS form; spec={sourceAppearance={game,type,map}}.",
      },
      {
        signature = "S.signpostCommand(spec)",
        canonical = "op=signpost_command",
        notes = "Generated/advanced; spec={command}; command is one of the semantic strings (nop/show/wipe_out/wipe_in/hide).",
      },
      {
        signature = "S.waitSignpostAction(spec)",
        canonical = "op=wait_signpost_action",
        notes = "Generated/advanced imported-HGSS form; spec optional.",
      },
      {
        signature = "S.signpostDirection(spec)",
        canonical = "op=signpost_direction",
        notes = "Generated/advanced imported-HGSS form.",
      },
      {
        signature = "S.trainerTipsPrint(spec)",
        canonical = "op=trainer_tips_print",
        notes = "Generated/advanced imported-HGSS form.",
      },
      {
        signature = "S.waitSignpost(spec)",
        canonical = "op=wait_signpost",
        notes = "Generated/advanced imported-HGSS form.",
      },
    },
  },
  {
    section = "State constructors",
    rows = {
      { signature = "S.setFlag(spec)", canonical = "op=set_flag", notes = "spec={flag}." },
      { signature = "S.clearFlag(spec)", canonical = "op=clear_flag", notes = "spec={flag}." },
      { signature = "S.setVar(spec)", canonical = "op=set_var", notes = "spec={variable,value}." },
      {
        signature = "S.copyVar(spec)",
        canonical = "op=copy_var",
        notes = "spec={destination,source}; source is a variable ID.",
      },
      { signature = "S.addVar(spec)", canonical = "op=add_var", notes = "spec={variable,amount}." },
      { signature = "S.subVar(spec)", canonical = "op=sub_var", notes = "spec={variable,amount}." },
      { signature = "S.setLocal(spec)", canonical = "op=set_local", notes = "spec={name,value}." },
      { signature = "S.copyLocal(spec)", canonical = "op=copy_local", notes = "spec={destination,source}." },
      { signature = "S.addLocal(spec)", canonical = "op=add_local", notes = "spec={name,amount}." },
      { signature = "S.subLocal(spec)", canonical = "op=sub_local", notes = "spec={name,amount}." },
    },
  },
  {
    section = "Dialogue constructors",
    rows = {
      {
        signature = "S.say(spec)",
        canonical = "op=say",
        notes = "spec={message,bindings={}}.",
      },
      { signature = "S.openMessage(spec)", canonical = "op=open_message", notes = "spec optional." },
      {
        signature = "S.message(spec)",
        canonical = "op=message",
        notes = "spec={message,waitForPrint=true,bindings={}}; generated scripts emit waitForPrint explicitly.",
      },
      { signature = "S.waitInput(spec)", canonical = "op=wait_input", notes = "spec={buttons={a,b},allowDpad=false}." },
      {
        signature = "S.waitInputOrTicks(spec)",
        canonical = "op=wait_input_or_ticks",
        notes = 'spec={ticks,buttons={"a","b"},allowDpad=true,turnPlayerOnDpad=false}.',
      },
      { signature = "S.closeMessage(spec)", canonical = "op=close_message", notes = "spec={erase=true}." },
      { signature = "S.holdMessage(spec)", canonical = "op=hold_message", notes = "spec optional." },
      {
        signature = "S.askYesNo(spec)",
        canonical = "op=ask_yes_no",
        notes = "spec={message=nil,result,bindings={}}; message=nil uses current box.",
      },
      { signature = "S.bufferText(spec)", canonical = "op=buffer_text", notes = "spec={slot 0..7,value}." },
      { signature = "S.showWaitingIcon(spec)", canonical = "op=show_waiting_icon", notes = "spec optional." },
      { signature = "S.hideWaitingIcon(spec)", canonical = "op=hide_waiting_icon", notes = "spec optional." },
    },
  },
  {
    section = "Lock and actor constructors",
    rows = {
      {
        signature = "S.lockPlayer(spec)",
        canonical = "op=lock_player",
        notes = "Player input and interaction only; spec optional.",
      },
      { signature = "S.releasePlayer(spec)", canonical = "op=release_player", notes = "spec optional." },
      {
        signature = "S.lockAll(spec)",
        canonical = "op=lock_all",
        notes = "Player plus autonomous behavior; returns yield_tick or blocks until pausable; spec optional.",
      },
      {
        signature = "S.releaseAll(spec)",
        canonical = "op=release_all",
        notes = "Handwritten semantic is immediate; imported HGSS emits a following yield_tick; spec optional.",
      },
      {
        signature = "S.lockActor(spec)",
        canonical = "op=lock_actor",
        notes = "spec={actor,waitUntilPausable=false}; imported LockLastTalked sets true.",
      },
      { signature = "S.releaseActor(spec)", canonical = "op=release_actor", notes = "spec={actor}." },
      {
        signature = "S.facePlayer(spec)",
        canonical = "op=face_player",
        notes = 'spec={actor=nil}; actor defaults to "self" when omitted.',
      },
      {
        signature = "S.face(spec)",
        canonical = "op=face",
        notes = "spec={actor,direction}; immediate facing operation.",
      },
      { signature = "S.showObject(spec)", canonical = "op=show_object", notes = "spec={actor}." },
      { signature = "S.hideObject(spec)", canonical = "op=hide_object", notes = "spec={actor}." },
      {
        signature = "S.setObjectHidden(spec)",
        canonical = "op=set_object_hidden",
        notes = "spec={actor,hidden}; toggles the object's draw-hidden flag without removing it.",
      },
      {
        signature = "S.setObjectPosition(spec)",
        canonical = "op=set_object_position",
        notes = "spec={actor,fieldX,fieldZ,worldY=nil}.",
      },
      {
        signature = "S.setObjectFacing(spec)",
        canonical = "op=set_object_facing",
        notes = "spec={actor,direction}; turns the live actor.",
      },
      {
        signature = "S.setObjectDefaultFacing(spec)",
        canonical = "op=set_object_default_facing",
        notes = "spec={actor,direction}; writes the map event default, never the live actor.",
      },
      {
        signature = "S.setObjectMovementType(spec)",
        canonical = "op=set_object_movement_type",
        notes = "spec={actor,movementType}.",
      },
      { signature = "S.getPlayerCoords(spec)", canonical = "op=get_player_coords", notes = "spec={x,z} result refs." },
      {
        signature = "S.getObjectCoords(spec)",
        canonical = "op=get_object_coords",
        notes = "spec={actor,x,z} result refs.",
      },
      { signature = "S.getPlayerFacing(spec)", canonical = "op=get_player_facing", notes = "spec={result}." },
      {
        signature = "S.getObjectFacing(spec)",
        canonical = "op=get_object_facing",
        notes = "spec={actor,result} result ref.",
      },
    },
  },
  {
    section = "Movement constructors",
    rows = {
      {
        signature = "S.applyMovement(spec)",
        canonical = "op=apply_movement",
        notes = "spec={actor,movement,{movementId=nil}}; non-blocking.",
      },
      {
        signature = "S.waitMovement(spec)",
        canonical = "op=wait_movement",
        notes = 'spec=nil means current environment generation; actor scope uses {scope="actors",actors={...}}.',
      },
      { signature = "S.move(spec)", canonical = "op=move", notes = "spec={actor,movement}; blocking convenience." },
    },
  },
  {
    section = "Movement action namespace",
    rows = {
      { signature = "S.m.face(spec)", canonical = "action=face", notes = "spec={direction,count=1}." },
      { signature = "S.m.walk(spec)", canonical = "action=walk", notes = 'spec={direction,speed="normal",tiles=1}.' },
      {
        signature = "S.m.walkInPlace(spec)",
        canonical = "action=walk_in_place",
        notes = 'spec={direction,speed="normal",count=1}.',
      },
      {
        signature = "S.m.jump(spec)",
        canonical = "action=jump",
        notes = 'spec={direction,distance="zero",speed="fast",count=1}.',
      },
      { signature = "S.m.delay(spec)", canonical = "action=delay", notes = "spec={ticks,count=1}." },
      { signature = "S.m.setVisible(spec)", canonical = "action=set_visible", notes = "spec={visible}." },
      { signature = "S.m.lockFacing(spec)", canonical = "action=lock_facing", notes = "spec optional." },
      { signature = "S.m.unlockFacing(spec)", canonical = "action=unlock_facing", notes = "spec optional." },
      { signature = "S.m.pauseAnimation(spec)", canonical = "action=pause_animation", notes = "spec optional." },
      { signature = "S.m.resumeAnimation(spec)", canonical = "action=resume_animation", notes = "spec optional." },
      { signature = "S.m.emote(spec)", canonical = "action=emote", notes = "spec={name,count=1}." },
      { signature = "S.m.gesture(spec)", canonical = "action=gesture", notes = "spec={name,count=1}." },
      {
        signature = "S.m.unsupported(spec)",
        canonical = "action=unsupported",
        notes = "Requires source code/count metadata.",
      },
    },
  },
  {
    section = "Audio constructors",
    rows = {
      { signature = "S.playSound(spec)", canonical = "op=play_sound", notes = "spec={sound}." },
      { signature = "S.stopSound(spec)", canonical = "op=stop_sound", notes = "spec={sound}." },
      { signature = "S.waitSound(spec)", canonical = "op=wait_sound", notes = "spec={sound}." },
      { signature = "S.playCry(spec)", canonical = "op=play_cry", notes = "spec={species,pattern=0}." },
      { signature = "S.waitCry(spec)", canonical = "op=wait_cry", notes = "spec optional." },
      { signature = "S.playFanfare(spec)", canonical = "op=play_fanfare", notes = "spec={fanfare}." },
      { signature = "S.waitFanfare(spec)", canonical = "op=wait_fanfare", notes = "spec optional." },
      { signature = "S.playMusic(spec)", canonical = "op=play_music", notes = "spec={music}." },
      {
        signature = "S.stopMusic(spec)",
        canonical = "op=stop_music",
        notes = "spec optional; stops the active field BGM.",
      },
      { signature = "S.resetMusic(spec)", canonical = "op=reset_music", notes = "spec optional." },
      { signature = "S.temporaryMusic(spec)", canonical = "op=temporary_music", notes = "spec={music}." },
      { signature = "S.fadeMusicOut(spec)", canonical = "op=fade_music_out", notes = "spec={target=0,durationTicks}." },
      { signature = "S.fadeMusicIn(spec)", canonical = "op=fade_music_in", notes = "spec={durationTicks}." },
      { signature = "S.processSoundplate(spec)", canonical = "op=process_soundplate", notes = "spec optional." },
    },
  },
  {
    section = "Screen, camera, and map constructors",
    rows = {
      {
        signature = "S.fadeScreen(spec)",
        canonical = "op=fade_screen",
        notes = "Requires source kind/speed/direction/color or normalized equivalents.",
      },
      { signature = "S.waitFade(spec)", canonical = "op=wait_fade", notes = "spec optional." },
      {
        signature = "S.warp(spec)",
        canonical = "op=warp",
        notes = "Requires map, warp, and fieldX/fieldZ in global field tile coordinates.",
      },
      { signature = "S.setSpawn(spec)", canonical = "op=set_spawn", notes = "spec={spawn}." },
      {
        signature = "S.shakeCamera(spec)",
        canonical = "op=shake_camera",
        notes = "Requires amplitude/interval/count fields.",
      },
    },
  },
  {
    section = "Random and diagnostic constructors",
    rows = {
      { signature = "S.random(spec)", canonical = "op=random", notes = "spec={maxExclusive,result}." },
      {
        signature = "S.randomChance(spec)",
        canonical = "op=random_chance",
        notes = "spec={chance,result}; writes 1 when the modulo-101 roll is at most the clamped chance.",
      },
      {
        signature = "S.unsupported(spec)",
        canonical = "op=unsupported",
        notes = "Requires command/name/source metadata sufficient for diagnostics.",
      },
    },
  },
  {
    section = "Mon and party constructors",
    notes = "Semantic mon/party operations executed through the injected mons service. Slots are zero-based party positions; search results write the slot or 6 when no mon matches; boolean results write 1 or 0.",
    rows = {
      {
        signature = "S.giveMon(spec)",
        canonical = "op=give_mon",
        notes = "spec={species,level,heldItem?,form?,ability?,result}.",
      },
      {
        signature = "S.returnLoanMon(spec)",
        canonical = "op=return_loan_mon",
        notes = "spec={slot,result?}.",
      },
      {
        signature = "S.setMonMove(spec)",
        canonical = "op=set_mon_move",
        notes = "spec={slot,moveSlot,move}.",
      },
      {
        signature = "S.monHasMove(spec)",
        canonical = "op=mon_has_move",
        notes = "spec={slot,move,result}.",
      },
      {
        signature = "S.partySlotWithMove(spec)",
        canonical = "op=party_slot_with_move",
        notes = "spec={move,result}.",
      },
      {
        signature = "S.countMonMoves(spec)",
        canonical = "op=count_mon_moves",
        notes = "spec={slot,result}.",
      },
      {
        signature = "S.monForgetMove(spec)",
        canonical = "op=mon_forget_move",
        notes = "spec={slot,moveSlot}.",
      },
      {
        signature = "S.monGetMove(spec)",
        canonical = "op=mon_get_move",
        notes = "spec={slot,moveSlot,result}; the result is the native move identity.",
      },
      {
        signature = "S.partyCount(spec)",
        canonical = "op=party_count",
        notes = "spec={result}.",
      },
      {
        signature = "S.partyCountNotEgg(spec)",
        canonical = "op=party_count_not_egg",
        notes = "spec={result}.",
      },
      {
        signature = "S.partyCountEgg(spec)",
        canonical = "op=party_count_egg",
        notes = "spec={result}.",
      },
      {
        signature = "S.countAliveMons(spec)",
        canonical = "op=count_alive_mons",
        notes = "spec={excludeSlot?,result}; party members only, never PC storage.",
      },
      {
        signature = "S.partyCountAtOrBelowLevel(spec)",
        canonical = "op=party_count_at_or_below_level",
        notes = "spec={level,result}.",
      },
      {
        signature = "S.countSpecies(spec)",
        canonical = "op=count_species",
        notes = "spec={species,result}.",
      },
      {
        signature = "S.partySlotWithSpecies(spec)",
        canonical = "op=party_slot_with_species",
        notes = "spec={species,result}.",
      },
      {
        signature = "S.partySlotWithNature(spec)",
        canonical = "op=party_slot_with_nature",
        notes = "spec={nature,result}.",
      },
      {
        signature = "S.partySlotWithFatefulEncounter(spec)",
        canonical = "op=party_slot_with_fateful_encounter",
        notes = "spec={species?,result}.",
      },
      {
        signature = "S.partyMonSpecies(spec)",
        canonical = "op=party_mon_species",
        notes = "spec={slot,result}; the result is the native species identity.",
      },
      {
        signature = "S.partyMonIsMine(spec)",
        canonical = "op=party_mon_is_mine",
        notes = "spec={slot,result}.",
      },
      {
        signature = "S.partyMonNature(spec)",
        canonical = "op=party_mon_nature",
        notes = "spec={slot,result}.",
      },
      {
        signature = "S.partyMonFriendship(spec)",
        canonical = "op=party_mon_friendship",
        notes = "spec={slot,result}.",
      },
      {
        signature = "S.monAddFriendship(spec)",
        canonical = "op=mon_add_friendship",
        notes = "spec={slot,amount}; clamped to 0..255.",
      },
      {
        signature = "S.monSubFriendship(spec)",
        canonical = "op=mon_sub_friendship",
        notes = "spec={slot,amount}; clamped to 0..255.",
      },
      {
        signature = "S.partyMonGender(spec)",
        canonical = "op=party_mon_gender",
        notes = "spec={slot,result}; 0 male, 1 female, 2 genderless.",
      },
      {
        signature = "S.partyMonContestValue(spec)",
        canonical = "op=party_mon_contest_value",
        notes = "spec={slot,contestType,result}.",
      },
      {
        signature = "S.monAddContestValue(spec)",
        canonical = "op=mon_add_contest_value",
        notes = "spec={slot,contestType,amount}; clamped to 0..255.",
      },
      {
        signature = "S.partyMonForm(spec)",
        canonical = "op=party_mon_form",
        notes = "spec={slot,result}.",
      },
      {
        signature = "S.partyMonRibbonCount(spec)",
        canonical = "op=party_mon_ribbon_count",
        notes = "spec={slot,result}.",
      },
      {
        signature = "S.partyMonShinyLeafCount(spec)",
        canonical = "op=party_mon_shiny_leaf_count",
        notes = "spec={slot,result}; count includes the crown.",
      },
      {
        signature = "S.tryGiveShinyLeafCrown(spec)",
        canonical = "op=try_give_shiny_leaf_crown",
        notes = "spec={slot}.",
      },
      {
        signature = "S.partyRibbonCount(spec)",
        canonical = "op=party_ribbon_count",
        notes = "spec={result}.",
      },
      {
        signature = "S.partyHasPokerus(spec)",
        canonical = "op=party_has_pokerus",
        notes = "spec={result}.",
      },
      {
        signature = "S.partyLead(spec)",
        canonical = "op=party_lead",
        notes = "spec={result}; 6 when the party is empty.",
      },
      {
        signature = "S.partyLeadAlive(spec)",
        canonical = "op=party_lead_alive",
        notes = "spec={result}; 6 when no mon is conscious.",
      },
      {
        signature = "S.partyLegalCheck(spec)",
        canonical = "op=party_legal_check",
        notes = "spec={result}.",
      },
      {
        signature = "S.checkKyogreGroudon(spec)",
        canonical = "op=check_kyogre_groudon",
        notes = "spec={result}.",
      },
      {
        signature = "S.checkBadge(spec)",
        canonical = "op=check_badge",
        notes = "spec={badge,result}; badge is a semantic key, result writes 1 or 0.",
      },
      {
        signature = "S.awardBadge(spec)",
        canonical = "op=award_badge",
        notes = "spec={badge}; idempotent, no result.",
      },
      {
        signature = "S.countBadges(spec)",
        canonical = "op=count_badges",
        notes = "spec={result}.",
      },
      {
        signature = "S.awardRunningShoes(spec)",
        canonical = "op=award_running_shoes",
        notes = "spec={}; idempotent, no result.",
      },
      {
        signature = "S.checkRunningShoes(spec)",
        canonical = "op=check_running_shoes",
        notes = "spec={result}; result writes 1 or 0.",
      },
      { signature = "S.healParty(spec)", canonical = "op=heal_party", notes = "Restores HP, status, and PP." },
      {
        signature = "S.pokedexCount(spec)",
        canonical = "op=pokedex_count",
        notes = "spec={mode, kind, result}; counts explicit display members.",
      },
      {
        signature = "S.pokedexEvaluate(spec)",
        canonical = "op=pokedex_evaluate",
        notes = "spec={mode, result, musicResult}; music writes before an aliased message.",
      },
      {
        signature = "S.hasPokedex(spec)",
        canonical = "op=has_pokedex",
        notes = "spec={result}; result writes 1 or 0.",
      },
      {
        signature = "S.givePokedex()",
        canonical = "op=give_pokedex",
        notes = "Publishes the owner, then writes the story flag.",
      },
      {
        signature = "S.pokedexComplete(spec)",
        canonical = "op=pokedex_complete",
        notes = "spec={mode, result}; result writes 1 or 0.",
      },
      {
        signature = "S.enablePokedexFormDetection()",
        canonical = "op=enable_pokedex_form_detection",
        notes = "Enables only the form-detection owner flag.",
      },
      {
        signature = "S.nationalPokedex(spec)",
        canonical = "op=national_pokedex",
        notes = "spec={action, result}; enable reports 0, check writes 1 or 0.",
      },
      {
        signature = "S.caughtUnownCount(spec)",
        canonical = "op=caught_unown_count",
        notes = "spec={result}; counts every caught Unown form, including the punctuation forms.",
      },
      {
        signature = "S.caughtAllUnownLetters(spec)",
        canonical = "op=caught_all_unown_letters",
        notes = "spec={result}; yields one tick.",
      },
      {
        signature = "S.observeSpecies(spec)",
        canonical = "op=observe_species",
        notes = "spec={species}; records the generated specimen sighting.",
      },
      {
        signature = "S.hasSeenSpecies(spec)",
        canonical = "op=has_seen_species",
        notes = "spec={species, result}; result writes 1 or 0.",
      },
      {
        signature = "S.setPartyDeoxysForm(spec)",
        canonical = "op=set_party_deoxys_form",
        notes = "spec={form}; yields one tick after completing.",
      },
      {
        signature = "S.updateRotomForm(spec)",
        canonical = "op=update_rotom_form",
        notes = "spec={slot, defaultMoveSlot, unused, form}.",
      },
      {
        signature = "S.easyChatEdit(spec)",
        canonical = "op=easy_chat_edit",
        notes = "spec={kind, result, word1, word2?}; kind 1 pairs two words, 2..5 edit tower slots.",
      },
      {
        signature = "S.easyChatBuffer(spec)",
        canonical = "op=easy_chat_buffer",
        notes = "spec={slot 0..7, word}; snapshots its evaluated operands.",
      },
      {
        signature = "S.easyChatUnlockTrendy(spec)",
        canonical = "op=easy_chat_unlock_trendy",
        notes = "spec={result, slot}; learns one trendy word, buffers it, writes its index or 0xFFFF.",
      },
      {
        signature = "S.easyChatAllTrendy(spec)",
        canonical = "op=easy_chat_all_trendy",
        notes = "spec={result}; result writes 1 exactly when all words are learned.",
      },
      {
        signature = "S.easyChatFixedPhrase(spec)",
        canonical = "op=easy_chat_fixed_phrase",
        notes = "spec={result, word1..word4}; result writes 1 on an exact phrase match.",
      },
      {
        signature = "S.easyChatGreeting(spec)",
        canonical = "op=easy_chat_greeting",
        notes = "spec={result}; edits the terminal phrase, accepts even unchanged.",
      },
      {
        signature = "S.easyChatMessage(bank, number, word1, word2)",
        canonical = 'message="easy_chat"',
        notes = "literal bank/number/words word reference.",
      },
      {
        signature = "S.frontierIntroMessage(spec)",
        canonical = "op=frontier_intro_message",
        notes = "spec={index}; no-ops same tick without its opponent context.",
      },
      {
        signature = "S.fashionTitleWord(spec)",
        canonical = "op=fashion_title_word",
        notes = "spec={word}; mutates the validated fashion entry, yields one tick.",
      },
      {
        signature = "S.unionOwnChatMessage(spec)",
        canonical = "op=union_own_chat_message",
        notes = "spec={result}; selects the contextual message and writes its number.",
      },
      {
        signature = "S.unionPartnerLanguage(spec)",
        canonical = "op=union_partner_language",
        notes = "spec={mode}; buffers partner, local, and language names.",
      },
      {
        signature = "S.trainerHouseIntroMessage(spec)",
        canonical = "op=trainer_house_intro_message",
        notes = "spec={index}; index 10 reads the source default.",
      },
      {
        signature = "S.giveEgg(spec)",
        canonical = "op=give_egg",
        notes = "spec={species, locationOffset}; full party no-ops same tick with no result.",
      },
      {
        signature = "S.primoPassword(spec)",
        canonical = "op=primo_password",
        notes = "spec={kind, word1..word4, result}; wallpaper 255/0/1..8, egg 255/8..10.",
      },
      {
        signature = "S.bufferUnionAvatarClass(spec)",
        canonical = "op=buffer_union_avatar_class",
        notes = "spec={slot 0..7}; snapshots the saved avatar class with its article.",
      },
      {
        signature = "S.bufferUnionAvatarChoices(spec)",
        canonical = "op=buffer_union_avatar_choices",
        notes = "spec optional; snapshots the four offered class names into slots 0..3.",
      },
      {
        signature = "S.unionAvatarChoice(spec)",
        canonical = "op=union_avatar_choice",
        notes = "spec={choice, attribute, result}; class or sprite of the offered choice.",
      },
      {
        signature = "S.setUnionAvatar(spec)",
        canonical = "op=set_union_avatar",
        notes = "spec={sprite}; persists the normalized row for the chosen sprite.",
      },
      {
        signature = "S.trainerClassNameIndefinite(v)",
        canonical = 'text="trainer_class_name_indefinite"',
        notes = "article-bearing class name from bank 731.",
      },
      {
        signature = "S.chooseStarter(spec)",
        canonical = "op=choose_starter",
        notes = "spec optional; the blocking starter application publishes the confirmed candidate.",
      },
      {
        signature = "S.partySelect(spec)",
        canonical = "op=party_select",
        notes = "Blocks on the party screen in selection mode.",
      },
      {
        signature = "S.partySelectResult(spec)",
        canonical = "op=party_select_result",
        notes = "spec={result}; copies the slot or 255 on cancel.",
      },
      {
        signature = "S.fieldMove(spec)",
        canonical = "op=field_move",
        notes = "spec={source}; pending claims the runtime queue, explicit adds move and slot.",
      },
      {
        signature = "S.fishing(spec)",
        canonical = "op=fishing",
        notes = "spec={stage,rod?,result?}; cast blocks on the rod and writes 0 no bite, 1 too soon, 2 got away, 3 landed; put_away stows the rod.",
      },
      {
        signature = "S.playerOnBikeCheck(spec)",
        canonical = "op=player_on_bike_check",
        notes = "spec={result}; writes 1 while the player rides the bike.",
      },
      {
        signature = "S.playerOnBikeSet(spec)",
        canonical = "op=player_on_bike_set",
        notes = "spec={riding}; mounts or dismounts the bike with its music.",
      },
      {
        signature = "S.bikeStateLock(spec)",
        canonical = "op=bike_state_lock",
        notes = "spec={locked}; the Cycling Road lock refuses the Bicycle and rolls an idle rider down the deck.",
      },
      {
        signature = "S.sweetScent(spec)",
        canonical = "op=sweet_scent",
        notes = "spec={result}; blocks on the scent task and writes 0 nothing, 1 faded weather, 2 prepared encounter.",
      },
      {
        signature = "S.iceBlockPush(spec)",
        canonical = "op=ice_block_push",
        notes = "spec={}; blocks while the faced ice block slides and settles.",
      },
      {
        signature = "S.pokemonNicknameInput(spec)",
        canonical = "op=pokemon_nickname_input",
        notes = "spec={slot,result}; blocks on the field mon naming screen.",
      },
      {
        signature = "S.battleLaunch(spec)",
        canonical = "op=battle_launch",
        notes = "spec={kind,details=nil,result=nil,launchId=nil}; blocks on the battle task owned by the injected host.",
      },
      {
        signature = "S.battleResult(spec)",
        canonical = "op=battle_result",
        notes = "spec={result,context=battle_won}; reads the host latest committed outcome as 1 or 0.",
      },
    },
  },
  {
    section = "Follower constructors",
    notes = "Ordinary follower interactions block on the live HGSS field task.",
    rows = {
      {
        signature = "S.followerInteract()",
        canonical = "op=follower_interact",
        notes = "Starts one blocking follower interaction.",
      },
    },
  },
  {
    section = "Bag and item constructors",
    notes = "Semantic Bag/item operations executed through the injected Bag service. Item operands hold native item identities resolved once through the catalog; boolean results write 1 or 0.",
    rows = {
      {
        signature = "S.bagAddItem(spec)",
        canonical = "op=bag_add_item",
        notes = "spec={item,quantity,result}.",
      },
      {
        signature = "S.bagTakeItem(spec)",
        canonical = "op=bag_take_item",
        notes = "spec={item,quantity,result}.",
      },
      {
        signature = "S.bagHasSpace(spec)",
        canonical = "op=bag_has_space",
        notes = "spec={item,quantity,result}.",
      },
      {
        signature = "S.bagHasItem(spec)",
        canonical = "op=bag_has_item",
        notes = "spec={item,quantity,result}.",
      },
      {
        signature = "S.itemIsTmhm(spec)",
        canonical = "op=item_is_tmhm",
        notes = "spec={item,result}.",
      },
      {
        signature = "S.itemGetPocket(spec)",
        canonical = "op=item_get_pocket",
        notes = "spec={item,result}; the result is the native pocket identity.",
      },
      {
        signature = "S.bagGetQuantity(spec)",
        canonical = "op=bag_get_quantity",
        notes = "spec={item,result}.",
      },
    },
  },
  {
    section = "Fashion Case constructors",
    notes = "Fashion Case inventory operations executed through the injected Fashion Case service. Accessory and contest-background operands hold native source identities; boolean results write 1 or 0.",
    rows = {
      {
        signature = "S.giveAccessory(spec)",
        canonical = "op=give_accessory",
        notes = "spec={accessory,quantity}; adds up to the source accessory cap.",
      },
      {
        signature = "S.canGiveAccessory(spec)",
        canonical = "op=can_give_accessory",
        notes = "spec={accessory,quantity,result}; writes 1 when the addition fits.",
      },
      {
        signature = "S.hasAccessoryCount(spec)",
        canonical = "op=has_accessory_count",
        notes = "spec={accessory,quantity,result}; writes 1 when the owned count reaches the threshold.",
      },
      {
        signature = "S.giveContestBackground(spec)",
        canonical = "op=give_contest_background",
        notes = "spec={background}; records an unowned contest background's receipt order.",
      },
      {
        signature = "S.hasWallpaper(spec)",
        canonical = "op=has_wallpaper",
        notes = "spec={background,result}; writes 1 when the contest background is owned.",
      },
      {
        signature = "S.takeFashionAccessory(spec)",
        canonical = "op=take_fashion_accessory",
        notes = "spec={accessory,quantity}; subtracts up to the owned quantity and clears uniques.",
      },
      {
        signature = "S.getRandomGivableAccessory(spec)",
        canonical = "op=get_random_givable_accessory",
        notes = "spec={result}; writes a givable accessory 34..49 or 0xFFFF when exhausted.",
      },
      {
        signature = "S.checkGiftAccessoriesFull(spec)",
        canonical = "op=check_gift_accessories_full",
        notes = "spec={result}; writes 1 when every source gift accessory is at its cap.",
      },
      {
        signature = "S.getRandomGiftAccessory(spec)",
        canonical = "op=get_random_gift_accessory",
        notes = "spec={result}; writes one source gift accessory id.",
      },
      {
        signature = "S.checkHasAllBackdrops(spec)",
        canonical = "op=check_has_all_backdrops",
        notes = "spec={result}; writes 1 when backgrounds 0..13 are owned.",
      },
      {
        signature = "S.getRandomMissingBackdrop(spec)",
        canonical = "op=get_random_missing_backdrop",
        notes = "spec={result}; writes one missing gift background id 0..13.",
      },
    },
  },
}

-- Production reads only fixed asset declarations. Step-dependent rules remain
-- attached to their owning operation until a native lowering consumes them.
function Schema.productionNeeds()
  local records = {}
  for operation, spec in pairs(Schema.OPERATIONS) do
    if type(spec.assets) == "table" then
      records[#records + 1] = {
        operation = operation,
        needs = { { kind = spec.assets.kind, id = spec.assets.id } },
      }
    end
  end
  table.sort(records, function(left, right)
    return left.operation < right.operation
  end)
  return records
end

return Schema
