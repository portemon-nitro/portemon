-- Kurt's house conversation shell. Follows the source event flow, but
-- opens the Apricorn Box selector over the visible field instead of
-- fading the screen out and back in around it: the script screen fade
-- draws over every foreground application, so the vanilla fade pair
-- would cover the open selector with opaque black.

local S = require("gen4.script")

return S.script({
  api = 1,
  id = "vanilla.hgss.scr_seq.0874.script_001",
  steps = {
    {
      op = "goto_if",
      condition = { condition = "flag", expected = true, id = "FLAG_UNK_07C" },
      target = "_011A",
    },
    { op = "play_sound", sound = "SEQ_SE_DP_SELECT" },
    { op = "lock_all" },
    { op = "face_player" },
    {
      op = "buffer_text",
      slot = 0,
      value = { text = "player_name" },
    },
    { op = "message", message = "msg.hgss.0571.00000", waitForPrint = true },
    {
      op = "wait_input",
      buttons = { "a", "b" },
    },
    { op = "close_message", erase = true },
    {
      op = "get_player_facing",
      result = { id = "VAR_TEMP_x4001", value = "var" },
    },
    {
      op = "if",
      condition = {
        condition = "compare",
        left = { id = "VAR_TEMP_x4001", value = "var" },
        operator = "eq",
        right = 0,
      },
      no = {
        {
          op = "apply_movement",
          actor = { mapIndex = 0, ref = "actor" },
          movement = {
            { action = "walk", direction = "south", speed = "fast", tiles = 5 },
          },
        },
        { op = "wait_movement" },
        { op = "label", name = "_00B1" },
        { op = "release_all" },
        { op = "yield_tick" },
        {
          op = "hide_object",
          actor = { mapIndex = 0, ref = "actor" },
        },
        { op = "wait_fanfare" },
        { op = "set_flag", flag = "FLAG_UNK_077" },
        { op = "set_flag", flag = "FLAG_UNK_19E" },
        { op = "set_flag", flag = "FLAG_UNK_19F" },
        { op = "stop" },
      },
      yes = {
        { op = "goto", target = "_00C7" },
      },
    },
    { op = "label", name = "_00C7" },
    { op = "follower_set_paused", paused = 0 },
    { op = "follower_wait" },
    { op = "follower_set_movement_type", movementType = "follow_transition_b" },
    {
      op = "get_object_coords",
      actor = { ref = "actor", special = "partner" },
      x = { id = "VAR_TEMP_x4002", value = "var" },
      z = { id = "VAR_TEMP_x4003", value = "var" },
    },
    {
      op = "if",
      condition = {
        condition = "compare",
        left = { id = "VAR_TEMP_x4002", value = "var" },
        operator = "eq",
        right = 5,
      },
      no = {
        { op = "play_sound", sound = "SEQ_SE_DP_WALL_HIT" },
        {
          op = "apply_movement",
          actor = { mapIndex = 0, ref = "actor" },
          movement = {
            { action = "walk", direction = "south", speed = "fast", tiles = 5 },
          },
        },
        {
          op = "apply_movement",
          actor = { ref = "actor", special = "player" },
          movement = {
            { action = "walk", direction = "west", speed = "fast", tiles = 1 },
            { action = "delay", count = 1, ticks = 16 },
          },
        },
      },
      yes = {
        {
          op = "apply_movement",
          actor = { mapIndex = 0, ref = "actor" },
          movement = {
            { action = "walk", direction = "west", speed = "fast", tiles = 1 },
            { action = "walk", direction = "south", speed = "fast", tiles = 2 },
            { action = "walk", direction = "east", speed = "fast", tiles = 1 },
            { action = "walk", direction = "south", speed = "fast", tiles = 3 },
          },
        },
        { op = "goto", target = "_0108" },
      },
    },
    { op = "label", name = "_0108" },
    { op = "wait_movement" },
    { op = "follower_wait" },
    { op = "follower_set_paused", paused = 1 },
    { op = "follower_set_movement_type", movementType = "follow_player" },
    { op = "goto", target = "_00B1" },
    { op = "label", name = "_011A" },
    { op = "play_sound", sound = "SEQ_SE_DP_SELECT" },
    { op = "lock_all" },
    { op = "face_player" },
    {
      op = "apricorn_kurt_quantity",
      result = { id = "VAR_SPECIAL_x8000", value = "var" },
    },
    {
      op = "goto_if",
      condition = {
        condition = "compare",
        left = { id = "VAR_SPECIAL_x8000", value = "var" },
        operator = "ne",
        right = 0,
      },
      target = "_01A5",
    },
    {
      op = "apricorn_total",
      result = { id = "VAR_SPECIAL_RESULT", value = "var" },
    },
    {
      op = "goto_if",
      condition = {
        condition = "compare",
        left = { id = "VAR_SPECIAL_RESULT", value = "var" },
        operator = "eq",
        right = 0,
      },
      target = "_020F",
    },
    {
      op = "apply_movement",
      actor = { mapIndex = 0, ref = "actor" },
      movement = {
        { action = "emote", count = 1, name = "exclamation" },
        { action = "delay", count = 1, ticks = 8 },
      },
    },
    { op = "wait_movement" },
    { op = "message", message = "msg.hgss.0571.00004", waitForPrint = true },
    { op = "close_message", erase = true },
    { op = "apricorn_box_select" },
    { op = "restore_overworld" },
    {
      op = "apricorn_kurt_quantity",
      result = { id = "VAR_SPECIAL_RESULT", value = "var" },
    },
    {
      op = "if",
      condition = {
        condition = "compare",
        left = { id = "VAR_SPECIAL_RESULT", value = "var" },
        operator = "eq",
        right = 0,
      },
      no = {
        { op = "set_flag", flag = "FLAG_DAILY_KURT_MAKING_BALLS" },
        { op = "message", message = "msg.hgss.0571.00005", waitForPrint = true },
      },
      yes = {
        { op = "message", message = "msg.hgss.0571.00006", waitForPrint = true },
        { op = "goto", target = "_0190" },
      },
    },
    { op = "label", name = "_0190" },
    {
      op = "wait_input",
      allowDpad = true,
      buttons = { "a", "b" },
      turnPlayerOnDpad = true,
    },
    { op = "close_message", erase = true },
    {
      op = "goto_if",
      condition = {
        condition = "compare",
        left = { id = "VAR_UNK_4080", value = "var" },
        operator = "eq",
        right = 3,
      },
      target = "_022D",
    },
    { op = "release_all" },
    { op = "yield_tick" },
    { op = "stop" },
    { op = "label", name = "_01A5" },
    {
      op = "goto_if",
      condition = { condition = "flag", expected = true, id = "FLAG_DAILY_KURT_MAKING_BALLS" },
      target = "_0204",
    },
    {
      op = "buffer_text",
      slot = 0,
      value = { text = "player_name" },
    },
    { op = "message", message = "msg.hgss.0571.00008", waitForPrint = true },
    {
      op = "apricorn_kurt_ball",
      result = { id = "VAR_SPECIAL_x8004", value = "var" },
    },
    {
      op = "bag_has_space",
      item = { id = "VAR_SPECIAL_x8004", value = "var" },
      quantity = { id = "VAR_SPECIAL_x8000", value = "var" },
      result = { id = "VAR_SPECIAL_RESULT", value = "var" },
    },
    {
      op = "copy_var",
      destination = { id = "VAR_SPECIAL_x8005", value = "var" },
      source = { id = "VAR_SPECIAL_x8000", value = "var" },
    },
    { op = "call_common", target = "common.give_item_verbose" },
    { op = "apricorn_kurt_clear" },
    {
      op = "if",
      condition = {
        condition = "compare",
        left = { id = "VAR_UNK_413B", value = "var" },
        operator = "lt",
        right = 10,
      },
      no = {
        { op = "message", message = "msg.hgss.0571.00010", waitForPrint = true },
        { op = "goto", target = "_021F" },
        { op = "label", name = "_0204" },
        { op = "message", message = "msg.hgss.0571.00007", waitForPrint = true },
        { op = "goto", target = "_021F" },
        { op = "label", name = "_020F" },
        { op = "message", message = "msg.hgss.0571.00003", waitForPrint = true },
        {
          op = "goto_if",
          condition = {
            condition = "compare",
            left = { id = "VAR_UNK_4080", value = "var" },
            operator = "eq",
            right = 3,
          },
          target = "_022D",
        },
      },
      yes = {
        {
          op = "add_var",
          amount = 1,
          variable = { id = "VAR_UNK_413B", value = "var" },
        },
        {
          op = "if",
          condition = {
            condition = "compare",
            left = { id = "VAR_UNK_413B", value = "var" },
            operator = "ge",
            right = 10,
          },
          no = {},
          yes = {
            { op = "call", target = "_0227" },
          },
        },
        { op = "label", name = "_01EE" },
        { op = "message", message = "msg.hgss.0571.00010", waitForPrint = true },
        { op = "goto", target = "_021F" },
      },
    },
    { op = "label", name = "_021F" },
    {
      op = "wait_input",
      allowDpad = true,
      buttons = { "a", "b" },
      turnPlayerOnDpad = true,
    },
    { op = "close_message", erase = true },
    { op = "release_all" },
    { op = "yield_tick" },
    { op = "stop" },
    { op = "label", name = "_0227" },
    { op = "set_flag", flag = "FLAG_UNK_127" },
    { op = "return" },
    { op = "label", name = "_022D" },
    {
      op = "set_var",
      value = 4,
      variable = { id = "VAR_UNK_4080", value = "var" },
    },
    {
      op = "apply_movement",
      actor = { mapIndex = 1, ref = "actor" },
      movement = {
        { action = "walk", direction = "west", speed = "normal", tiles = 1 },
      },
    },
    { op = "wait_movement" },
    {
      op = "apply_movement",
      actor = { ref = "actor", special = "player" },
      movement = {
        { action = "walk_in_place", count = 1, direction = "east", speed = "fast" },
        { action = "face", count = 1, direction = "east" },
      },
    },
    { op = "wait_movement" },
    { op = "message", message = "msg.hgss.0571.00015", waitForPrint = true },
    { op = "label", name = "_024A" },
    { op = "set_auxiliary_ui_visible", visible = false },
    {
      op = "context_choice",
      result = { id = "VAR_SPECIAL_RESULT", value = "var" },
    },
    { op = "set_auxiliary_ui_visible", visible = true },
    {
      op = "goto_if",
      condition = {
        condition = "compare",
        left = { id = "VAR_SPECIAL_RESULT", value = "var" },
        operator = "eq",
        right = 0,
      },
      target = "_026E",
    },
    {
      op = "goto_if",
      condition = {
        condition = "compare",
        left = { id = "VAR_SPECIAL_RESULT", value = "var" },
        operator = "ge",
        right = 1,
      },
      target = "_0289",
    },
    { op = "stop" },
    { op = "label", name = "_026E" },
    {
      op = "buffer_text",
      slot = 0,
      value = { text = "player_name" },
    },
    { op = "message", message = "msg.hgss.0571.00016", waitForPrint = true },
    { op = "play_fanfare", fanfare = "SEQ_ME_POKEGEAR_REGIST" },
    { op = "wait_fanfare" },
    { op = "pokegear_update", contact = 5, kind = "register_contact" },
    { op = "say", message = "msg.hgss.0571.00017" },
    { op = "release_all" },
    { op = "yield_tick" },
    { op = "stop" },
    { op = "label", name = "_0289" },
    { op = "say", message = "msg.hgss.0571.00018" },
    { op = "release_all" },
    { op = "yield_tick" },
    { op = "stop" },
    { op = "label", name = "_02A2" },
    { op = "message", message = "msg.hgss.0571.00019", waitForPrint = true },
    { op = "goto", target = "_024A" },
  },
})
