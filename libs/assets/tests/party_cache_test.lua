-- Readiness scenarios for the party presentation family: the family is
-- ready only with an exact marker, a valid manifest, and every referenced
-- artifact present. Fixtures are synthetic; the ROM suite proves the real
-- family.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local PartyCache = require("libs.assets.src.PartyCache")

local T = {}

local function imageRef(path, width, height)
  return { image = path, width = width, height = height }
end

local function frameRef(path, width, height, durationTicks)
  return { image = path, width = width, height = height, durationTicks = durationTicks }
end

local function rect(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

local function touch(top, bottom, left, right)
  return { top = top, bottom = bottom, left = left, right = right }
end

local function manifest()
  local panels = {}
  local origins = { { 0, 0 }, { 128, 8 }, { 0, 48 }, { 128, 56 }, { 0, 96 }, { 128, 104 } }
  for slot, origin in ipairs(origins) do
    panels[slot] = {
      origin = { x = origin[1], y = origin[2] },
      size = { width = 128, height = 48 },
      iconAnchor = { x = origin[1] + 30, y = origin[2] + 16 },
      ballAnchor = { x = origin[1] + 16, y = origin[2] + 14 },
      heldAnchor = { x = origin[1] + 38, y = origin[2] + 24 },
      capsuleAnchor = { x = origin[1] + 46, y = origin[2] + 24 },
      statusRect = rect(origin[1] + 24, origin[2] + 40, 24, 8),
      cursorSequence = 1,
      chrome = {
        normal = imageRef("assets/generated/party/panel-normal.g4im", 128, 48),
        selected = imageRef("assets/generated/party/panel-selected.g4im", 128, 48),
        fainted = imageRef("assets/generated/party/panel-fainted.g4im", 128, 48),
        selectedFainted = imageRef("assets/generated/party/panel-selected-fainted.g4im", 128, 48),
        switchSelection = imageRef("assets/generated/party/panel-switch-selection.g4im", 128, 48),
      },
      text = {
        name = rect(origin[1] + 48, origin[2] + 8, 72, 16),
        level = rect(origin[1] + 0, origin[2] + 32, 48, 16),
        gender = { x = origin[1] + 112, y = origin[2] + 8 },
      },
      hp = {
        bar = rect(origin[1] + 64, origin[2] + 24, 48, 8),
        number = rect(origin[1] + 56, origin[2] + 32, 64, 16),
      },
      compat = rect(origin[1] + 48, origin[2] + 32, 80, 16),
    }
  end
  local digits = {}
  for digit = 0, 9 do
    digits[digit + 1] = imageRef("assets/generated/party/digit-" .. digit .. ".g4im", 8, 8)
  end
  local anchors = {}
  for leaf = 0, 4 do
    anchors[leaf + 1] = { x = 91 + leaf * 10, y = 182 }
  end
  local dpadRow = {}
  for entry = 1, 8 do
    dpadRow[entry] =
      { left = 64, top = 25, width = 0, height = 0, up = 7, down = 2, leftNeighbor = 7, rightNeighbor = 1 }
  end
  local sequences = {}
  for sequenceNo = 1, 6 do
    sequences[sequenceNo] =
      { { iconFrame = 1, durationTicks = 1, translateX = 0, translateY = 0 }, loopFrom = 1, playback = "static" }
  end
  local function role()
    return {
      foreground = { r = 248, g = 248, b = 248, a = 255 },
      shadow = { r = 88, g = 88, b = 88, a = 255 },
      background = { r = 0, g = 0, b = 0, a = 255 },
    }
  end
  local function layout(count, lateral)
    local entries = {}
    for index = 1, count do
      entries[index] = {
        textRect = rect(8, 8, 112, 16),
        frameRect = rect(0, 0, 128, 32),
        frameShape = "standard",
        style = "raised",
        touch = touch(0, 32, 0, 128),
        up = 1,
        down = 1,
      }
      if lateral then
        entries[index].left = 1
        entries[index].right = 1
      end
    end
    return entries
  end
  local topLevel = {}
  for count = 2, 8 do
    topLevel[count] = layout(count, true)
  end
  local subcontext = {}
  for count = 2, 5 do
    subcontext[count] = layout(count, false)
  end
  local function frameVisual(path, width, height)
    return { image = path, width = width, height = height }
  end
  return {
    schema = "g4-party-presentation-v9",
    panes = {
      main = { width = 256, height = 192 },
      sub = { width = 256, height = 192 },
    },
    panels = panels,
    windows = {
      browse = rect(16, 168, 160, 16),
      context = rect(16, 152, 104, 32),
      action = rect(16, 152, 216, 32),
      prompt = { x = 200, y = 80 },
    },
    contextMenu = {
      topLevel = topLevel,
      subcontext = subcontext,
      textRoles = {
        command = { raised = role(), depressed = role() },
        field = { raised = role(), depressed = role() },
        cancel = { raised = role(), depressed = role() },
      },
      frames = {
        standard = {
          raised = frameVisual("assets/generated/party/context-standard-raised.g4im", 128, 32),
          selected = frameVisual("assets/generated/party/context-standard-selected.g4im", 128, 32),
          pressed = frameVisual("assets/generated/party/context-standard-pressed.g4im", 128, 32),
        },
        cancel = {
          raised = frameVisual("assets/generated/party/context-cancel-raised.g4im", 56, 40),
          selected = frameVisual("assets/generated/party/context-cancel-selected.g4im", 56, 40),
          pressed = frameVisual("assets/generated/party/context-cancel-pressed.g4im", 56, 40),
        },
      },
    },
    visuals = {
      cursor = {
        sequences = {
          {
            frames = { { image = "assets/generated/party/cursor-0.g4im", width = 32, height = 32, durationTicks = 8 } },
            loopFrom = 1,
            playback = "static",
          },
        },
      },
      balls = {
        sequences = {
          {
            frames = { { image = "assets/generated/party/ball-0.g4im", width = 32, height = 32, durationTicks = 8 } },
            loopFrom = 1,
            playback = "static",
          },
          {
            frames = { { image = "assets/generated/party/ball-1.g4im", width = 32, height = 32, durationTicks = 8 } },
            loopFrom = 1,
            playback = "static",
          },
        },
      },
      buttons = {
        sequences = {
          {
            frames = { { image = "assets/generated/party/button-0.g4im", width = 32, height = 32, durationTicks = 8 } },
            loopFrom = 1,
            playback = "static",
          },
          {
            frames = { { image = "assets/generated/party/button-1.g4im", width = 32, height = 32, durationTicks = 8 } },
            loopFrom = 1,
            playback = "static",
          },
        },
      },
      held = {
        sequences = {
          {
            frames = { { image = "assets/generated/party/held-0.g4im", width = 8, height = 8, durationTicks = 8 } },
            loopFrom = 1,
            playback = "static",
          },
          {
            frames = { { image = "assets/generated/party/held-1.g4im", width = 8, height = 8, durationTicks = 8 } },
            loopFrom = 1,
            playback = "static",
          },
          {
            frames = { { image = "assets/generated/party/held-2.g4im", width = 8, height = 8, durationTicks = 8 } },
            loopFrom = 1,
            playback = "static",
          },
        },
      },
      status = {
        paralysis = imageRef("assets/generated/party/status-paralysis.g4im", 24, 8),
        freeze = imageRef("assets/generated/party/status-freeze.g4im", 24, 8),
        sleep = imageRef("assets/generated/party/status-sleep.g4im", 24, 8),
        poison = imageRef("assets/generated/party/status-poison.g4im", 24, 8),
        burn = imageRef("assets/generated/party/status-burn.g4im", 24, 8),
        faint = imageRef("assets/generated/party/status-faint.g4im", 24, 8),
      },
      feedback = {
        frames = {
          { image = "assets/generated/party/feedback-0.g4im", width = 16, height = 16, durationTicks = 3 },
          { image = "assets/generated/party/feedback-1.g4im", width = 16, height = 16, durationTicks = 2 },
        },
        loopFrom = 1,
        playback = "once",
        hideAtFrame = 3,
      },
      backdropMain = { image = "assets/generated/party/backdrop-main.g4im", width = 256, height = 256 },
      backdropSub = { image = "assets/generated/party/backdrop-sub.g4im", width = 256, height = 256 },
      detailSub = { image = "assets/generated/party/detail-sub.g4im", width = 256, height = 256 },
      decoration = { image = "assets/generated/party/decoration.g4im", width = 128, height = 16 },
      auxPanel = { image = "assets/generated/party/panel-aux.g4im", width = 128, height = 48 },
      hpBars = {
        green = imageRef("assets/generated/party/hp-green.g4im", 48, 4),
        yellow = imageRef("assets/generated/party/hp-yellow.g4im", 48, 4),
        red = imageRef("assets/generated/party/hp-red.g4im", 48, 4),
      },
    },
    controls = {
      cancel = {
        anchor = { x = 232, y = 176 },
        label = "Cancel",
        textRect = rect(200, 168, 48, 16),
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
    iconAnimations = { sequences = sequences },
    navigation = { dpad = { default = dpadRow, alternate = dpadRow, union = dpadRow, contest = dpadRow } },
    hitboxes = {
      touch = {
        default = { touch(0, 48, 0, 128) },
        alternate = { touch(0, 48, 0, 128) },
        context = { touch(0, 48, 0, 128) },
      },
    },
    text = {
      labels = { cancel = "Cancel", male = "M", female = "F", item = "ITEM" },
      templates = {
        switchPrompt = { segments = { { kind = "text", value = "Switch?" } } },
        chooseMon = { segments = { { kind = "text", value = "Choose a POKEMON." } } },
        moveTarget = { segments = { { kind = "text", value = "Move to where?" } } },
        giveTarget = { segments = { { kind = "text", value = "Give to which POKEMON?" } } },
        useTarget = { segments = { { kind = "text", value = "Use on which POKEMON?" } } },
        teachTarget = { segments = { { kind = "text", value = "Teach which POKEMON?" } } },
        itemAction = { segments = { { kind = "text", value = "What to do with the item?" } } },
        takeNoItem = { segments = { { kind = "text", value = "Nothing held." } } },
        takeHeldItem = { segments = { { kind = "text", value = "Received the item." } } },
        bagFull = { segments = { { kind = "text", value = "The Bag is full." } } },
        switchHeldPrompt = { segments = { { kind = "text", value = "Switch the held items?" } } },
        switchHeldResult = { segments = { { kind = "text", value = "Switched the held items." } } },
        heldMail = { segments = { { kind = "text", value = "That POKEMON already holds Mail." } } },
        giveHeldItem = { segments = { { kind = "text", value = "Gave the item to hold." } } },
        cannotHold = { segments = { { kind = "text", value = "Cannot hold." } } },
        fieldMoveNotHere = { segments = { { kind = "text", value = "You cannot use that here." } } },
        fieldMoveNeedBadge = { segments = { { kind = "text", value = "Need a Badge." } } },
        fieldMoveHaveFollower = { segments = { { kind = "text", value = "Someone is with you." } } },
        fieldMoveAlreadySurfing = { segments = { { kind = "text", value = "Already surfing." } } },
        fieldMoveNotNow = { segments = { { kind = "text", value = "Not the place." } } },
      },
      roles = { ordinary = role(), male = role(), female = role() },
      messageRole = role(),
    },
    numberGlyphs = {
      advance = 8,
      height = 8,
      digits = digits,
      slash = imageRef("assets/generated/party/slash.g4im", 8, 8),
      level = imageRef("assets/generated/party/level.g4im", 16, 8),
      placement = {
        level = { x = 5, y = 2 },
        current = { x = 0, y = 2 },
        slash = { x = 28, y = 2 },
        max = { x = 36, y = 2 },
      },
    },
    shinyLeaves = {
      anchors = anchors,
      crownAnchor = { x = 111, y = 182 },
      leafSequence = 6,
      crownSequence = 7,
      paletteBank = 1,
      leaves = {
        frames = { frameRef("assets/generated/party/leaf-0.g4im", 16, 16, 4) },
        loopFrom = 1,
        playback = "loop",
      },
      crown = {
        frames = { frameRef("assets/generated/party/crown-0.g4im", 16, 16, 4) },
        loopFrom = 1,
        playback = "loop",
      },
    },
  }
end

local function writeReady(cache, marker)
  local data = manifest()
  cache:writeLua(PartyCache.manifestPath(), data)
  for _, path in ipairs(PartyCache.referencedPaths(data)) do
    cache:write(path, "pixels")
  end
  cache:writeLua(PartyCache.provenancePath(), { cacheFormat = PartyCache.FORMAT, schema = "g4-party-presentation-v9" })
  cache:write(PartyCache.markerPath(), marker)
end

function T.incomplete_family_is_not_ready()
  local marker = PartyCache.marker("abc", "dep")
  local ready = CacheFs.forVersion("heartgold", FakeCache.new())
  writeReady(ready, marker)
  Assert.isTrue(PartyCache.isReady(ready, marker), "the complete family reads as ready")
  ready:remove(PartyCache.referencedPaths(manifest())[1])
  Assert.isFalse(PartyCache.isReady(ready, marker), "referenced images must all exist")
  writeReady(ready, marker)
  ready:remove("assets/generated/party/context-standard-raised.g4im")
  Assert.isFalse(PartyCache.isReady(ready, marker), "every generated frame visual must exist")
  local noMarker = CacheFs.forVersion("heartgold", FakeCache.new())
  local data = manifest()
  noMarker:writeLua(PartyCache.manifestPath(), data)
  for _, path in ipairs(PartyCache.referencedPaths(data)) do
    noMarker:write(path, "pixels")
  end
  noMarker:writeLua(
    PartyCache.provenancePath(),
    { cacheFormat = PartyCache.FORMAT, schema = "g4-party-presentation-v9" }
  )
  Assert.isFalse(PartyCache.isReady(noMarker, PartyCache.marker("abc", "dep")), "no marker means not ready")
end

function T.format_mismatch_is_not_ready()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  writeReady(cache, PartyCache.marker("abc", "dep"))
  Assert.isFalse(PartyCache.isReady(cache, "party-v0:abc:dep"), "a marker from another format never reads as current")
end

-- The presentation contract under test extends the synthetic family with
-- exact icon timelines, text roles, numeric placement, semantic windows,
-- count-complete menu layouts, and the six generated frame visuals.
-- Values are synthetic; only readiness participation is under test.
local function v7manifest()
  local data = manifest()
  data.schema = "g4-party-presentation-v9"
  local sequences = {}
  for sequenceNo = 1, 6 do
    sequences[sequenceNo] =
      { { iconFrame = 1, durationTicks = 1, translateX = 0, translateY = 0 }, loopFrom = 1, playback = "static" }
  end
  data.iconAnimations = { sequences = sequences }
  local function role()
    return {
      foreground = { r = 248, g = 248, b = 248, a = 255 },
      shadow = { r = 88, g = 88, b = 88, a = 255 },
      background = { r = 0, g = 0, b = 0, a = 255 },
    }
  end
  data.text.roles = { ordinary = role(), male = role(), female = role() }
  data.text.messageRole = role()
  data.text.labels.male = "M"
  data.text.labels.female = "F"
  data.text.labels.item = "ITEM"
  data.numberGlyphs.placement = {
    level = { x = 5, y = 2 },
    current = { x = 0, y = 2 },
    slash = { x = 28, y = 2 },
    max = { x = 36, y = 2 },
  }
  data.windows = {
    browse = rect(16, 168, 160, 16),
    context = rect(8, 64, 128, 24),
    action = rect(8, 120, 160, 16),
    prompt = { x = 200, y = 80 },
  }
  local function layout(count, lateral)
    local entries = {}
    for index = 1, count do
      entries[index] = {
        textRect = rect(8, 8, 112, 16),
        frameRect = rect(0, 0, 128, 32),
        frameShape = "standard",
        style = "raised",
        touch = touch(0, 32, 0, 128),
        up = 1,
        down = 1,
      }
      if lateral then
        entries[index].left = 1
        entries[index].right = 1
      end
    end
    return entries
  end
  local topLevel = {}
  for count = 2, 8 do
    topLevel[count] = layout(count, true)
  end
  local subcontext = {}
  for count = 2, 5 do
    subcontext[count] = layout(count, false)
  end
  local function frameVisual(path, width, height)
    return { image = path, width = width, height = height }
  end
  data.contextMenu = {
    topLevel = topLevel,
    subcontext = subcontext,
    textRoles = {
      command = { raised = role(), depressed = role() },
      field = { raised = role(), depressed = role() },
      cancel = { raised = role(), depressed = role() },
    },
    frames = {
      standard = {
        raised = frameVisual("assets/generated/party/context-standard-raised.g4im", 128, 32),
        selected = frameVisual("assets/generated/party/context-standard-selected.g4im", 128, 32),
        pressed = frameVisual("assets/generated/party/context-standard-pressed.g4im", 128, 32),
      },
      cancel = {
        raised = frameVisual("assets/generated/party/context-cancel-raised.g4im", 56, 40),
        selected = frameVisual("assets/generated/party/context-cancel-selected.g4im", 56, 40),
        pressed = frameVisual("assets/generated/party/context-cancel-pressed.g4im", 56, 40),
      },
    },
  }
  data.controls.cancel.label = "Cancel"
  data.controls.cancel.textRect = rect(200, 168, 48, 16)
  data.controls.cancel.align = "center"
  return data
end

local function contextFramePaths()
  return {
    "assets/generated/party/context-standard-raised.g4im",
    "assets/generated/party/context-standard-selected.g4im",
    "assets/generated/party/context-standard-pressed.g4im",
    "assets/generated/party/context-cancel-raised.g4im",
    "assets/generated/party/context-cancel-selected.g4im",
    "assets/generated/party/context-cancel-pressed.g4im",
  }
end

local function writeReadyV6(cache, marker)
  local data = v7manifest()
  cache:writeLua(PartyCache.manifestPath(), data)
  for _, path in ipairs(PartyCache.referencedPaths(data)) do
    cache:write(path, "pixels")
  end
  cache:writeLua(PartyCache.provenancePath(), { cacheFormat = PartyCache.FORMAT, schema = "g4-party-presentation-v9" })
  cache:write(PartyCache.markerPath(), marker)
end

function T.complete_v7_family_is_ready()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  local marker = PartyCache.marker("abc", "dep")
  writeReadyV6(cache, marker)
  Assert.isTrue(PartyCache.isReady(cache, marker), "the complete v7 family reads as ready")
  local loaded = PartyCache.loadManifest(cache)
  Assert.equal(loaded.schema, "g4-party-presentation-v9")
end

function T.context_frame_paths_are_referenced_exactly_once()
  local counts = {}
  for _, path in ipairs(PartyCache.referencedPaths(v7manifest())) do
    counts[path] = (counts[path] or 0) + 1
  end
  for _, path in ipairs(contextFramePaths()) do
    Assert.equal(counts[path], 1, path .. " participates in readiness exactly once")
  end
end

return { tests = T }
