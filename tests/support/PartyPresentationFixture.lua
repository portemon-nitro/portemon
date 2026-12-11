-- Synthetic source-shaped party presentation manifest for unit and
-- component tests: the validated v3 sections the native layout,
-- controller, and renderer consume, without ROM-derived pixels. Icon
-- timelines use the array shape (loopFrom/playback plus one record per
-- frame); context menus carry per-count entries with frame/text
-- rectangles, touch targets, wrap navigation, and lateral links on the
-- top-level section only; numeric placement points follow the compiled
-- convention (level/current/slash/max origins inside the HP window, the
-- current value right-aligning inside its three-digit field). Geometry is
-- internally consistent but invented: exact source values are proved
-- against the real manifest in the graphics layer, never here.

local PartyPresentationFixture = {}

local function image(path, width, height)
  return { image = path, width = width, height = height }
end

local function frame(path, width, height)
  return {
    image = path,
    width = width,
    height = height,
    offset = { x = 0, y = 0 },
    durationTicks = 1,
  }
end

local function sequence(path, width, height)
  return { frames = { frame(path, width, height) }, loopFrom = 1, playback = "static" }
end

local function color(r, g, b)
  return { r = r, g = g, b = b }
end

local function textRole(fr, fg, fb, sr, sg, sb, br, bg, bb)
  return {
    foreground = color(fr, fg, fb),
    shadow = color(sr, sg, sb),
    background = color(br, bg, bb),
  }
end

local ORIGINS = { { 0, 0 }, { 128, 8 }, { 0, 48 }, { 128, 56 }, { 0, 96 }, { 128, 104 } }

local function panels()
  local out = {}
  for slot, origin in ipairs(ORIGINS) do
    out[slot] = {
      origin = { x = origin[1], y = origin[2] },
      iconAnchor = { x = origin[1] + 30, y = origin[2] + 16 },
      ballAnchor = { x = origin[1] + 16, y = origin[2] + 14 },
      heldAnchor = { x = origin[1] + 38, y = origin[2] + 24 },
      capsuleAnchor = { x = origin[1] + 46, y = origin[2] + 24 },
      statusRect = { x = origin[1] + 24, y = origin[2] + 40, width = 24, height = 8 },
      cursorSequence = 1,
      size = { width = 128, height = 48 },
      chrome = {
        normal = image("assets/generated/party/panel.g4im", 128, 48),
        selected = image("assets/generated/party/panel-selected.g4im", 128, 48),
        fainted = image("assets/generated/party/panel-fainted.g4im", 128, 48),
        selectedFainted = image("assets/generated/party/panel-selected-fainted.g4im", 128, 48),
      },
      text = {
        name = { x = origin[1] + 48, y = origin[2] + 8, width = 72, height = 16 },
        level = { x = origin[1] + 0, y = origin[2] + 32, width = 48, height = 16 },
        gender = { x = origin[1] + 112, y = origin[2] + 8 },
      },
      hp = {
        bar = { x = origin[1] + 64, y = origin[2] + 24, width = 48, height = 8 },
        number = { x = origin[1] + 56, y = origin[2] + 32, width = 64, height = 16 },
      },
      compat = { x = origin[1] + 48, y = origin[2] + 32, width = 80, height = 16 },
    }
  end
  return out
end

-- Synthetic top-level topology: vertical wrap plus a lateral relation
-- that differs from the vertical one, so tests can tell which neighbor
-- map an implementation followed.
---@param count integer entries in 2..8
---@return table[]
local function topLevelEntries(count)
  local half = math.floor(count / 2)
  local entries = {}
  for index = 1, count do
    local column = (index - 1) % 2
    local row = math.floor((index - 1) / 2)
    entries[index] = {
      textRect = { x = column * 128 + 8, y = 24 + row * 32 + 8, width = 112, height = 16 },
      frameRect = { x = column * 128, y = 24 + row * 32, width = 128, height = 32 },
      frameShape = "standard",
      style = index == count and "cancel" or "command",
      touch = {
        top = 24 + row * 32,
        bottom = 24 + row * 32 + 32,
        left = column * 128,
        right = column == 1 and 0 or 128,
      },
      up = ((index - 2) % count) + 1,
      down = (index % count) + 1,
      left = ((index - 1 + half) % count) + 1,
      right = ((index - 1 - half) % count) + 1,
    }
    -- The odd tail entry has no same-row partner; it keeps the wrap
    -- neighbor instead of addressing itself.
    if count % 2 == 1 and index == count then
      entries[index].left = ((index - 2) % count) + 1
      entries[index].right = (index % count) + 1
    end
  end
  return entries
end

---@param count integer entries in 2..5
---@return table[]
local function subcontextEntries(count)
  local entries = {}
  for index = 1, count do
    entries[index] = {
      textRect = { x = 160, y = 96 + (index - 1) * 18 + 2, width = 80, height = 14 },
      frameRect = { x = 152, y = 96 + (index - 1) * 18, width = 96, height = 18 },
      frameShape = "standard",
      style = index == count and "cancel" or "command",
      touch = { top = 96 + (index - 1) * 18, bottom = 96 + index * 18, left = 152, right = 0 },
      up = ((index - 2) % count) + 1,
      down = (index % count) + 1,
    }
  end
  return entries
end

local function dpadBox(up, down, leftNeighbor, rightNeighbor)
  return {
    left = 0,
    top = 0,
    width = 0,
    height = 0,
    up = up,
    down = down,
    leftNeighbor = leftNeighbor,
    rightNeighbor = rightNeighbor,
  }
end

local function touch(top, bottom, left, right)
  return { top = top, bottom = bottom, left = left, right = right }
end

local function defaultTouch()
  return {
    touch(0, 48, 0, 128),
    touch(8, 56, 128, 0),
    touch(48, 96, 0, 128),
    touch(56, 104, 128, 0),
    touch(96, 144, 0, 128),
    touch(104, 152, 128, 0),
    touch(152, 192, 200, 0),
  }
end

---@param totalTicks integer timeline length
---@param secondFrame integer? atlas frame for the second keyframe
---@param secondDuration integer? ticks for the second keyframe
---@return table timeline in array shape
local function timeline(totalTicks, secondFrame, secondDuration)
  if secondFrame == nil then
    return {
      loopFrom = 1,
      playback = "static",
      { iconFrame = 1, durationTicks = totalTicks, translateX = 0, translateY = 0 },
    }
  end
  local firstDuration = totalTicks - (secondDuration or 0)
  return {
    loopFrom = 1,
    playback = "loop",
    { iconFrame = 1, durationTicks = firstDuration, translateX = 0, translateY = 0 },
    { iconFrame = secondFrame, durationTicks = (secondDuration or 0), translateX = 1, translateY = 0 },
  }
end

---@return table<string, unknown> synthetic v3-shaped party manifest
function PartyPresentationFixture.manifest()
  local digits = {}
  for digit = 0, 9 do
    digits[digit + 1] = image("assets/generated/party/digit-" .. digit .. ".g4im", 8, 8)
  end
  local topLevel = {}
  for count = 2, 8 do
    topLevel[count] = topLevelEntries(count)
  end
  local subcontext = {}
  for count = 2, 5 do
    subcontext[count] = subcontextEntries(count)
  end
  local dpadDefault = {
    dpadBox(7, 2, 7, 1),
    dpadBox(7, 3, 0, 2),
    dpadBox(0, 4, 1, 3),
    dpadBox(1, 5, 2, 4),
    dpadBox(2, 7, 3, 5),
    dpadBox(3, 7, 4, 7),
    dpadBox(0, 0, 0, 0),
    dpadBox(5, 1, 5, 0),
  }
  return {
    schema = "g4-party-presentation-v3",
    panes = {
      main = { width = 256, height = 192 },
      sub = { width = 256, height = 192 },
    },
    panels = panels(),
    controls = {
      cancel = {
        anchor = { x = 232, y = 176 },
        label = "CANCEL",
        textRect = { x = 208, y = 168, width = 40, height = 16 },
        align = "center",
      },
    },
    detail = {
      iconAnchor = { x = 30, y = 200 },
      statusAnchor = { x = 50, y = 220 },
      nicknameTextOrigin = { x = 56, y = 192 },
      heldItemLabelOrigin = { x = 138, y = 192 },
      heldItemTextOrigin = { x = 138, y = 212 },
    },
    windows = {
      browse = { x = 8, y = 144, width = 176, height = 40 },
      context = { x = 152, y = 120, width = 96, height = 64 },
      action = { x = 8, y = 136, width = 176, height = 48 },
      levelUpStats = { x = 8, y = 8, width = 112, height = 96 },
      prompt = { x = 200, y = 80 },
    },
    visuals = {
      cursor = { sequences = { sequence("assets/generated/party/cursor.g4im", 128, 48) } },
      balls = {
        sequences = {
          sequence("assets/generated/party/ball-0.g4im"),
          sequence("assets/generated/party/ball-1.g4im"),
        },
      },
      buttons = {
        sequences = {
          sequence("assets/generated/party/button-normal.g4im", 56, 32),
          sequence("assets/generated/party/button-selected.g4im", 56, 32),
        },
      },
      held = {
        sequences = {
          sequence("assets/generated/party/held.g4im", 8, 8),
          sequence("assets/generated/party/mail.g4im", 8, 8),
          sequence("assets/generated/party/capsule.g4im", 8, 8),
        },
      },
      status = {
        paralysis = image("assets/generated/party/status-paralysis.g4im", 24, 8),
        freeze = image("assets/generated/party/status-freeze.g4im", 24, 8),
        sleep = image("assets/generated/party/status-sleep.g4im", 24, 8),
        poison = image("assets/generated/party/status-poison.g4im", 24, 8),
        burn = image("assets/generated/party/status-burn.g4im", 24, 8),
        faint = image("assets/generated/party/status-faint.g4im", 24, 8),
      },
      feedback = {
        frames = { frame("assets/generated/party/feedback.g4im", 16, 16) },
        loopFrom = 1,
        playback = "static",
      },
      backdropMain = image("assets/generated/party/backdrop-main.g4im", 256, 256),
      backdropSub = image("assets/generated/party/backdrop-sub.g4im", 256, 256),
      detailSub = image("assets/generated/party/detail-sub.g4im", 256, 256),
      decoration = image("assets/generated/party/decoration.g4im", 32, 32),
      auxPanel = image("assets/generated/party/aux-panel.g4im", 128, 48),
      hpBars = {
        green = image("assets/generated/party/hp-green.g4im", 48, 4),
        yellow = image("assets/generated/party/hp-yellow.g4im", 48, 4),
        red = image("assets/generated/party/hp-red.g4im", 48, 4),
      },
    },
    iconAnimations = {
      sequences = {
        timeline(1),
        timeline(8, 2, 4),
        timeline(12, 2, 6),
        timeline(24, 2, 12),
        timeline(40, 2, 20),
        {
          loopFrom = 1,
          playback = "loop",
          { iconFrame = 1, durationTicks = 32, translateX = 0, translateY = 0 },
          { iconFrame = 1, durationTicks = 2, translateX = 1, translateY = 0 },
          { iconFrame = 1, durationTicks = 2, translateX = -1, translateY = 0 },
        },
      },
    },
    contextMenu = {
      topLevel = topLevel,
      subcontext = subcontext,
      textPalette = {
        raised = color(84, 84, 84),
        depressed = color(248, 248, 248),
      },
      fillPalette = {
        raised = color(232, 216, 184),
        depressed = color(88, 80, 72),
      },
      -- Semantic per-style roles the compiled manifest carries: raised
      -- ink over the raised fill, depressed ink over the depressed fill,
      -- synthesized from the palettes above for every style.
      textRoles = {
        command = {
          raised = textRole(84, 84, 84, 80, 80, 80, 232, 216, 184),
          depressed = textRole(248, 248, 248, 80, 80, 80, 88, 80, 72),
        },
        field = {
          raised = textRole(84, 84, 84, 80, 80, 80, 232, 216, 184),
          depressed = textRole(248, 248, 248, 80, 80, 80, 88, 80, 72),
        },
        cancel = {
          raised = textRole(84, 84, 84, 80, 80, 80, 232, 216, 184),
          depressed = textRole(248, 248, 248, 80, 80, 80, 88, 80, 72),
        },
      },
      frames = {
        standard = {
          raised = image("assets/generated/party/menu-standard-raised.g4im", 128, 32),
          selected = image("assets/generated/party/menu-standard-selected.g4im", 128, 32),
          pressed = image("assets/generated/party/menu-standard-pressed.g4im", 128, 32),
        },
        cancel = {
          raised = image("assets/generated/party/menu-cancel-raised.g4im", 56, 40),
          selected = image("assets/generated/party/menu-cancel-selected.g4im", 56, 40),
          pressed = image("assets/generated/party/menu-cancel-pressed.g4im", 56, 40),
        },
      },
    },
    navigation = {
      dpad = {
        default = dpadDefault,
        alternate = dpadDefault,
        union = dpadDefault,
        contest = dpadDefault,
      },
    },
    hitboxes = {
      touch = {
        default = defaultTouch(),
        alternate = defaultTouch(),
        context = defaultTouch(),
      },
    },
    text = {
      labels = {
        cancel = "CANCEL",
        compatAltAble = "ABLE!",
        compatAltUnable = "UNABLE!",
        compatAltLearned = "LEARNED",
        male = "M",
        female = "F",
        item = "ITEM",
        summary = "SUMMARY",
        quit = "QUIT",
        statMaxHp = "MAX HP",
        statAttack = "ATTACK",
        statDefense = "DEFENSE",
        statSpecialAttack = "SP. ATK",
        statSpecialDefense = "SP. DEF",
        statSpeed = "SPEED",
        statPlus = "+",
      },
      templates = {
        chooseMon = { segments = { { kind = "text", value = "Choose a POKéMON." } } },
        transferDonorLow = { segments = { { kind = "text", value = "The donor cannot give HP." } } },
        transferTargetInvalid = { segments = { { kind = "text", value = "That POKéMON cannot receive HP." } } },
        itemAction = {
          segments = {
            { kind = "text", value = "Do what with" },
            { kind = "lineBreak" },
            { kind = "name" },
            { kind = "text", value = "?" },
          },
        },
        hpRestored = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " recovered " },
            { kind = "quantity", slot = 1 },
            { kind = "text", value = " HP!" },
          },
        },
        revived = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " was revived!" },
          },
        },
        statusCured = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " was cured!" },
          },
        },
        ppRestored = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " PP restored!" },
          },
        },
        ppBoosted = {
          segments = {
            { kind = "move", slot = 1 },
            { kind = "text", value = " PP increased!" },
          },
        },
        learned = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " learned " },
            { kind = "move", slot = 1 },
            { kind = "text", value = "!" },
          },
        },
        teachKnown = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " already knows " },
            { kind = "move", slot = 1 },
            { kind = "text", value = "!" },
          },
        },
        teachIncompatible = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " cannot learn " },
            { kind = "move", slot = 1 },
            { kind = "text", value = "!" },
          },
        },
        levelUp = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " grew to LV " },
            { kind = "quantity", slot = 1 },
            { kind = "text", value = "!" },
          },
        },
        noEffect = { segments = { { kind = "text", value = "It won't have any effect." } } },
        levelUpLearned = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " learned " },
            { kind = "move", slot = 1 },
            { kind = "text", value = "!" },
          },
        },
        -- Retail shape: the countdown page, then the forgotten move, then a
        -- trailing "And..." page before the learned message.
        forgotMove = {
          segments = {
            { kind = "text", value = "1, 2, and... Poof!" },
            { kind = "lineBreak", flow = "prompt" },
            { kind = "name" },
            { kind = "text", value = " forgot " },
            { kind = "move", slot = 1 },
            { kind = "text", value = "." },
            { kind = "lineBreak", flow = "prompt" },
            { kind = "text", value = "And..." },
            { kind = "lineBreak", flow = "prompt" },
          },
        },
        learnMove = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " wants to learn " },
            { kind = "move", slot = 1 },
            { kind = "text", value = "." },
            { kind = "lineBreak", flow = "prompt" },
            { kind = "text", value = "It already knows four moves." },
            { kind = "lineBreak", flow = "prompt" },
            { kind = "text", value = "Delete a move for " },
            { kind = "move", slot = 1 },
            { kind = "text", value = "?" },
          },
        },
        giveHeldItem = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " was given " },
            { kind = "item", slot = 1 },
            { kind = "text", value = "." },
            { kind = "lineBreak", flow = "prompt" },
          },
        },
        switchHeldResult = {
          segments = {
            { kind = "text", value = "Took " },
            { kind = "item", slot = 1 },
            { kind = "text", value = " for " },
            { kind = "item", slot = 2 },
            { kind = "text", value = "." },
            { kind = "lineBreak", flow = "prompt" },
          },
        },
        switchHeldPrompt = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " already holds " },
            { kind = "item", slot = 1 },
            { kind = "text", value = "." },
            { kind = "lineBreak", flow = "prompt" },
            { kind = "text", value = "Switch the items?" },
          },
        },
        forgetMove = { segments = { { kind = "text", value = "Which move should be forgotten?" } } },
        stopTeach = {
          segments = {
            { kind = "text", value = "Stop trying to teach " },
            { kind = "move", slot = 1 },
            { kind = "text", value = "?" },
          },
        },
        didNotLearn = {
          segments = {
            { kind = "name" },
            { kind = "text", value = " did not learn " },
            { kind = "move", slot = 1 },
            { kind = "text", value = "." },
          },
        },
      },
      roles = {
        ordinary = textRole(250, 250, 250, 120, 120, 128, 40, 40, 48),
        male = textRole(80, 144, 248, 32, 48, 120, 40, 40, 48),
        female = textRole(248, 144, 160, 120, 48, 64, 40, 40, 48),
      },
      messageRole = textRole(250, 246, 217, 144, 128, 96, 48, 40, 32),
    },
    numberGlyphs = {
      advance = 8,
      height = 8,
      digits = digits,
      slash = image("assets/generated/party/slash.g4im", 8, 8),
      level = image("assets/generated/party/level.g4im", 16, 8),
      placement = {
        level = { x = 5, y = 2 },
        current = { x = 0, y = 2 },
        slash = { x = 28, y = 2 },
        max = { x = 36, y = 2 },
      },
    },
    shinyLeaves = {
      anchors = { { x = 1, y = 1 }, { x = 2, y = 2 }, { x = 3, y = 3 }, { x = 4, y = 4 }, { x = 5, y = 5 } },
      crownAnchor = { x = 6, y = 6 },
      leafSequence = 6,
      crownSequence = 7,
      paletteBank = 3,
      leaves = {
        frames = { frame("assets/generated/party/leaf.g4im", 8, 8) },
        loopFrom = 1,
        playback = "static",
      },
      crown = {
        frames = { frame("assets/generated/party/crown.g4im", 8, 8) },
        loopFrom = 1,
        playback = "static",
      },
    },
  }
end

return PartyPresentationFixture
