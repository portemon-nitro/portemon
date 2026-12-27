-- Bag renderer contracts, driven through an injected graphics namespace,
-- stub text/icons, and an in-memory cache so no GPU resource is created.
-- Covers pane composition order, occupied/empty cells, tab and cell cursor
-- placement, page and cancel labels, the constrained description overlay,
-- generated action/quantity/confirmation state presentation, semantic action
-- labels and contextual templates, the closed no-op, graphics-state
-- restoration, nearest filtering, and idempotent disposal. Text content
-- rides the presentation records and the generated semantic text record; the
-- fake graphics namespace records call structure, not glyphs.

local Assert = require("tests.support.Assert")
local BagLayout = require("libs.hgss.src.ui.BagLayout")
local BagRenderer = require("libs.hgss.src.ui.BagRenderer")
local CacheFs = require("libs.storage.src.CacheFs")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local FakeCache = require("tests.support.FakeCache")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")
local BagPresentationFixture = require("tests.support.BagPresentationFixture")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local PromptController = require("libs.hgss.src.ui.YesNoPromptController")

local FakeGraphics = require("tests.support.FakeGraphics").new

local T = {}

local IMAGE_SIZES = {}
for _ = 1, 20 do
  IMAGE_SIZES[#IMAGE_SIZES + 1] = { 256, 192 }
end
-- The prompt button art is acquired after the bag visuals, so the four
-- compact button images close the size sequence.
for _ = 1, 4 do
  IMAGE_SIZES[#IMAGE_SIZES + 1] = { 48, 32 }
end

local function manifest()
  local tabs = {}
  for index = 0, 7 do
    tabs[index + 1] = { x = index * 32, y = 0, width = 32, height = 32 }
  end
  local normals = {}
  for _, pocket in ipairs({ "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }) do
    normals[pocket] = {
      image = "bag/strip-" .. pocket .. ".png",
      width = 256,
      height = 32,
    }
  end
  local pockets = { "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }
  local backgrounds = {}
  for _, state in ipairs({ "action", "quantity" }) do
    local variants = {}
    for _, pocket in ipairs(pockets) do
      variants[pocket] = {
        image = "bag/background-" .. state .. "-overlay-" .. pocket .. ".png",
        width = 256,
        height = 192,
      }
    end
    backgrounds[state .. "Overlay"] = variants
  end
  do
    local variants = {}
    for _, pocket in ipairs(pockets) do
      variants[pocket] = {
        image = "bag/background-sale-quantity-" .. pocket .. ".png",
        width = 256,
        height = 192,
      }
    end
    backgrounds.saleOverlay = variants
  end
  do
    local move = {}
    for _, pocket in ipairs(pockets) do
      local counts = {}
      for count = 0, 6 do
        counts[count] = {
          image = "bag/background-move-" .. pocket .. "-" .. count .. ".png",
          width = 256,
          height = 192,
        }
      end
      move[pocket] = counts
    end
    backgrounds.move = move
  end
  do
    local images = {}
    for _, pocket in ipairs(pockets) do
      images[pocket] = {
        low = { image = "bag/move-marker-" .. pocket .. "-low.png", width = 128, height = 48 },
        high = { image = "bag/move-marker-" .. pocket .. "-high.png", width = 128, height = 48 },
      }
    end
    backgrounds.moveMarker = {
      images = images,
      rects = {
        { x = 0, y = 32, width = 128, height = 48 },
        { x = 128, y = 32, width = 128, height = 48 },
        { x = 0, y = 72, width = 128, height = 48 },
        { x = 128, y = 72, width = 128, height = 48 },
        { x = 0, y = 112, width = 128, height = 48 },
        { x = 128, y = 112, width = 128, height = 48 },
      },
    }
  end
  do
    local browse = {}
    for _, pocket in ipairs(pockets) do
      local rows = {}
      for row = 0, 2 do
        rows[row + 1] = {
          image = "bag/background-browse-row-" .. pocket .. "-" .. row .. ".png",
          width = 124,
          height = 38,
        }
      end
      browse[pocket] = {
        base = {
          image = "bag/background-browse-base-" .. pocket .. ".png",
          width = 256,
          height = 192,
        },
        rows = rows,
      }
    end
    backgrounds.browse = browse
    backgrounds.browseCells = {
      { x = 2, y = 37, width = 124, height = 38 },
      { x = 130, y = 37, width = 124, height = 38 },
      { x = 2, y = 77, width = 124, height = 38 },
      { x = 130, y = 77, width = 124, height = 38 },
      { x = 2, y = 117, width = 124, height = 38 },
      { x = 130, y = 117, width = 124, height = 38 },
    }
  end
  local slots = {}
  local shapes = {
    { { 0, 32, 128, 42 }, { 32, 40, 88, 32 }, { 48, 56 } },
    { { 128, 32, 128, 42 }, { 160, 40, 88, 32 }, { 176, 56 } },
    { { 0, 74, 128, 44 }, { 32, 80, 88, 32 }, { 48, 96 } },
    { { 128, 74, 128, 44 }, { 160, 80, 88, 32 }, { 176, 96 } },
    { { 0, 118, 128, 36 }, { 32, 120, 88, 32 }, { 48, 136 } },
    { { 128, 118, 128, 36 }, { 160, 120, 88, 32 }, { 176, 136 } },
  }
  for index, shape in ipairs(shapes) do
    slots[index] = {
      rect = { x = shape[1][1], y = shape[1][2], width = shape[1][3], height = shape[1][4] },
      textRect = { x = shape[2][1], y = shape[2][2], width = shape[2][3], height = shape[2][4] },
      iconCenter = { x = shape[3][1], y = shape[3][2] },
      nameAt = { x = 0, y = 0 },
      quantityAt = { x = 48, y = 16 },
    }
  end
  local sale = BagPresentationFixture.manifest().interactive.sale
  sale.confirm.visual.image = "bag/quantity-confirm.png"
  sale.cancel.visual.image = "bag/quantity-cancel.png"
  return {
    hero = {
      background = {
        male = { image = "bag/hero-male.png", width = 256, height = 192 },
        female = { image = "bag/hero-female.png", width = 256, height = 192 },
      },
      description = {
        frame = { image = "bag/description.png", rect = { x = 0, y = 144, width = 256, height = 48 } },
        textRect = { x = 20, y = 144, width = 236, height = 48 },
      },
    },
    interactive = {
      backgrounds = backgrounds,
      sale = sale,
      pocketTabs = {
        rects = tabs,
        strips = normals,
      },
      focus = {
        tabs = {
          visual = { image = "bag/focus-tabs.png", width = 32, height = 32, offset = { x = -16, y = -16 } },
          targets = {
            { x = 16, y = 16 },
            { x = 48, y = 16 },
            { x = 80, y = 16 },
            { x = 112, y = 16 },
            { x = 144, y = 16 },
            { x = 176, y = 16 },
            { x = 208, y = 16 },
            { x = 240, y = 16 },
          },
        },
        items = {
          visual = { image = "bag/focus-items.png", width = 96, height = 40, offset = { x = -48, y = -20 } },
          targets = {
            { x = 16, y = 48 },
            { x = 144, y = 48 },
            { x = 16, y = 88 },
            { x = 144, y = 88 },
            { x = 16, y = 128 },
            { x = 144, y = 128 },
          },
        },
        cancel = {
          visual = { image = "bag/focus-cancel.png", width = 64, height = 24, offset = { x = -32, y = -12 } },
          target = { x = 224, y = 176 },
        },
        actions = {
          visual = { image = "bag/focus-actions.png", width = 96, height = 24, offset = { x = -48, y = -12 } },
          targets = {
            { x = 48, y = 144 },
            { x = 144, y = 144 },
            { x = 48, y = 176 },
            { x = 144, y = 176 },
          },
        },
      },
      itemSlots = {
        slots = slots,
        registration = {
          slot1 = { image = "bag/registration-slot-1.png", width = 40, height = 16 },
          slot2 = { image = "bag/registration-slot-2.png", width = 40, height = 16 },
          offset = { x = 0, y = 16 },
        },
      },
      pageIndicator = { rect = { x = 80, y = 168, width = 56, height = 16 }, textAt = { x = 0, y = 0 } },
      pageArrows = {
        previous = {
          visual = { image = "bag/page-arrow-previous", width = 16, height = 16 },
          center = { x = 24, y = 176 },
          hitRect = { x = 0, y = 168, width = 40, height = 24 },
        },
        next = {
          visual = { image = "bag/page-arrow-next", width = 16, height = 16 },
          center = { x = 64, y = 176 },
          hitRect = { x = 40, y = 168, width = 40, height = 24 },
        },
      },
      cancel = {
        rect = { x = 192, y = 168, width = 64, height = 24 },
        textRect = { x = 192, y = 168, width = 56, height = 16 },
        labelRect = { x = 200, y = 168, width = 48, height = 16 },
      },
      text = {
        actions = {
          toss = "TRASH",
          move = "MOVE",
          register = "REGISTER",
          unregister = "DESELECT",
          cancel = "BACK OUT",
          confirm = "YES",
        },
        movePrompt = {
          segments = { { kind = "text", value = "Move " }, { kind = "item" }, { kind = "text", value = "." } },
        },
        tmBoot = { segments = { { kind = "text", value = "Booted up a TM." } } },
        hmBoot = { segments = { { kind = "text", value = "Booted up an HM." } } },
        teachConfirm = {
          segments = {
            { kind = "text", value = "It contained\n" },
            { kind = "move" },
            { kind = "text", value = ".\rTeach " },
            { kind = "move" },
            { kind = "text", value = "\nto a Pokémon?" },
          },
        },
        tossQuantity = {
          segments = { { kind = "text", value = "Toss " }, { kind = "item" }, { kind = "text", value = "?" } },
        },
        tossConfirm = {
          segments = {
            { kind = "text", value = "Toss " },
            { kind = "quantity" },
            { kind = "text", value = " " },
            { kind = "item" },
            { kind = "text", value = "?" },
          },
        },
        tossResult = {
          segments = {
            { kind = "text", value = "Threw away " },
            { kind = "quantity" },
            { kind = "text", value = " " },
            { kind = "item" },
            { kind = "text", value = "." },
          },
        },
        escapeRopeHaveFollower = { segments = { { kind = "text", value = "with you" } } },
        escapeRopeNotNow = { segments = { { kind = "text", value = "not now" } } },
        escapeRopeNotHere = {
          segments = {
            { kind = "text", value = "words echoed... " },
            { kind = "player" },
            { kind = "text", value = "! But not now." },
          },
        },
        selectedItem = {
          segments = {
            { kind = "text", value = "The " },
            { kind = "item" },
            { kind = "text", value = " is selected." },
          },
        },
      },
      selectionEntry = {
        frames = {
          { image = "bag/selection-entry-0.png", width = 96, height = 40, durationTicks = 2 },
          { image = "bag/selection-entry-1.png", width = 96, height = 40, durationTicks = 1 },
          { image = "bag/selection-entry-2.png", width = 96, height = 40, durationTicks = 2 },
        },
        playback = "once",
        totalTicks = 5,
      },
      feedback = {
        totalTicks = 4,
        actionFace = {
          normal = { image = "bag/action-face.png", width = 96, height = 24 },
          selected = { image = "bag/action-face-selected.png", width = 96, height = 24 },
        },
        cancelFace = {
          normal = { image = "bag/cancel-face.png", width = 64, height = 24 },
          selected = { image = "bag/cancel-face-selected.png", width = 64, height = 24 },
        },
        quantityConfirm = {
          normal = { image = "bag/quantity-confirm.png", width = 64, height = 24 },
          selected = { image = "bag/quantity-confirm-selected.png", width = 64, height = 24 },
        },
        quantityCancel = {
          normal = { image = "bag/quantity-cancel.png", width = 64, height = 24 },
          selected = { image = "bag/quantity-cancel-selected.png", width = 64, height = 24 },
        },
        pagePrevious = {
          normal = { image = "bag/page-arrow-previous", width = 16, height = 16 },
          selected = { image = "bag/page-arrow-previous-selected.png", width = 16, height = 16 },
        },
        pageNext = {
          normal = { image = "bag/page-arrow-next", width = 16, height = 16 },
          selected = { image = "bag/page-arrow-next-selected.png", width = 16, height = 16 },
        },
      },
      moveTransition = {
        unchanged = {
          frames = { { image = "bag/move-unchanged-0.png", width = 32, height = 32, durationTicks = 2 } },
          playback = "once",
          totalTicks = 2,
        },
        changed = {
          frames = { { image = "bag/move-changed-0.png", width = 32, height = 32, durationTicks = 3 } },
          playback = "once",
          totalTicks = 3,
        },
      },
      moveCursor = {
        original = { image = "bag/move-cursor-original.png", width = 96, height = 40 },
        candidate = { image = "bag/move-cursor-candidate.png", width = 96, height = 40 },
      },
      overlays = {
        tossPrompt = { x = 200, y = 48, shape = "compact", initialSelection = "yes" },
        selectedItem = {
          iconCenter = { x = 86, y = 76 },
          textRect = { x = 96, y = 56, width = 88, height = 32 },
          nameAt = { x = 0, y = 0 },
          quantityAt = { x = 48, y = 16 },
        },
        messages = {
          selected = { contentRect = { x = 16, y = 8, width = 216, height = 16 } },
          modal = { contentRect = { x = 16, y = 8, width = 216, height = 32 } },
          wide = { contentRect = { x = 88, y = 8, width = 144, height = 32 } },
        },
        descriptionFallback = {
          frame = { x = 0, y = 144, width = 256, height = 48 },
          textRect = { x = 20, y = 144, width = 236, height = 48 },
        },
        actionMenu = {
          face = { image = "bag/action-face.png", width = 96, height = 24 },
          slots = {
            {
              center = { x = 48, y = 144 },
              textRect = { x = 32, y = 140, width = 32, height = 16 },
              hitRect = { x = 0, y = 128, width = 96, height = 32 },
            },
            {
              center = { x = 144, y = 144 },
              textRect = { x = 128, y = 140, width = 32, height = 16 },
              hitRect = { x = 96, y = 128, width = 96, height = 32 },
            },
            {
              center = { x = 48, y = 176 },
              textRect = { x = 32, y = 172, width = 32, height = 16 },
              hitRect = { x = 0, y = 160, width = 96, height = 32 },
            },
            {
              center = { x = 144, y = 176 },
              textRect = { x = 128, y = 172, width = 32, height = 16 },
              hitRect = { x = 96, y = 160, width = 96, height = 32 },
            },
          },
        },
        quantity = {
          digits = {
            { x = 128, y = 112, width = 16, height = 24 },
            { x = 160, y = 112, width = 16, height = 24 },
            { x = 192, y = 112, width = 16, height = 24 },
          },
          controls = {
            {
              delta = 100,
              role = "increment",
              center = { x = 32, y = 144 },
              hitRect = { x = 0, y = 128, width = 32, height = 32 },
            },
            {
              delta = 10,
              role = "increment",
              center = { x = 64, y = 144 },
              hitRect = { x = 32, y = 128, width = 32, height = 32 },
            },
            {
              delta = 1,
              role = "increment",
              center = { x = 96, y = 144 },
              hitRect = { x = 64, y = 128, width = 32, height = 32 },
            },
            {
              delta = -100,
              role = "decrement",
              center = { x = 32, y = 176 },
              hitRect = { x = 0, y = 160, width = 32, height = 32 },
            },
            {
              delta = -10,
              role = "decrement",
              center = { x = 64, y = 176 },
              hitRect = { x = 32, y = 160, width = 32, height = 32 },
            },
            {
              delta = -1,
              role = "decrement",
              center = { x = 96, y = 176 },
              hitRect = { x = 64, y = 160, width = 32, height = 32 },
            },
          },
          visuals = {
            increment = {
              normal = { image = "bag/quantity-increment.png", width = 24, height = 24 },
              pressed = { image = "bag/quantity-increment-pressed.png", width = 24, height = 24 },
            },
            decrement = {
              normal = { image = "bag/quantity-decrement.png", width = 24, height = 24 },
              pressed = { image = "bag/quantity-decrement-pressed.png", width = 24, height = 24 },
            },
          },
          pressTicks = 2,
          confirm = {
            visual = { image = "bag/quantity-confirm.png", width = 64, height = 24 },
            center = { x = 144, y = 176 },
            hitRect = { x = 112, y = 160, width = 64, height = 32 },
            labelAt = { x = 117, y = 168 },
          },
          cancel = {
            visual = { image = "bag/quantity-cancel.png", width = 64, height = 24 },
            center = { x = 224, y = 176 },
            labelAt = { x = 197, y = 168 },
          },
          cancelHitRect = { x = 178, y = 168, width = 78, height = 24 },
        },
      },
    },
  }
end

local function seedCache()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  local paths = {
    "bag/hero-male.png",
    "bag/hero-female.png",
    "bag/description.png",
  }
  for _, state in ipairs({ "action", "quantity" }) do
    for _, pocket in ipairs({ "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }) do
      paths[#paths + 1] = "bag/background-" .. state .. "-overlay-" .. pocket .. ".png"
    end
  end
  for _, pocket in ipairs({ "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }) do
    for count = 0, 6 do
      paths[#paths + 1] = "bag/background-move-" .. pocket .. "-" .. count .. ".png"
    end
    for _, band in ipairs({ "low", "high" }) do
      paths[#paths + 1] = "bag/move-marker-" .. pocket .. "-" .. band .. ".png"
    end
  end
  for _, pocket in ipairs({ "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }) do
    paths[#paths + 1] = "bag/background-browse-base-" .. pocket .. ".png"
    for row = 0, 2 do
      paths[#paths + 1] = "bag/background-browse-row-" .. pocket .. "-" .. row .. ".png"
    end
  end
  for _, pocket in ipairs({ "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }) do
    paths[#paths + 1] = "bag/strip-" .. pocket .. ".png"
  end
  paths[#paths + 1] = "bag/focus-tabs.png"
  paths[#paths + 1] = "bag/focus-items.png"
  paths[#paths + 1] = "bag/focus-cancel.png"
  paths[#paths + 1] = "bag/focus-actions.png"
  paths[#paths + 1] = "bag/action-face.png"
  paths[#paths + 1] = "bag/action-face-selected.png"
  paths[#paths + 1] = "bag/cancel-face.png"
  paths[#paths + 1] = "bag/cancel-face-selected.png"
  paths[#paths + 1] = "bag/quantity-confirm-selected.png"
  paths[#paths + 1] = "bag/quantity-cancel.png"
  paths[#paths + 1] = "bag/quantity-cancel-selected.png"
  paths[#paths + 1] = "bag/page-arrow-previous"
  paths[#paths + 1] = "bag/page-arrow-next"
  paths[#paths + 1] = "bag/page-arrow-previous-selected.png"
  paths[#paths + 1] = "bag/page-arrow-next-selected.png"
  paths[#paths + 1] = "bag/move-unchanged-0.png"
  paths[#paths + 1] = "bag/move-changed-0.png"
  paths[#paths + 1] = "bag/move-cursor-original.png"
  paths[#paths + 1] = "bag/move-cursor-candidate.png"
  for index = 0, 2 do
    paths[#paths + 1] = "bag/selection-entry-" .. index .. ".png"
  end
  for _, path in ipairs({
    "bag/quantity-increment.png",
    "bag/quantity-increment-pressed.png",
    "bag/quantity-decrement.png",
    "bag/quantity-decrement-pressed.png",
    "bag/quantity-confirm.png",
  }) do
    paths[#paths + 1] = path
  end
  for _, path in ipairs({
    "assets/generated/bag/background-sale-quantity.g4im",
    "assets/generated/bag/quantity-confirm.g4im",
    "assets/generated/bag/quantity-cancel.g4im",
  }) do
    paths[#paths + 1] = path
  end
  paths[#paths + 1] = "bag/registration-slot-1.png"
  paths[#paths + 1] = "bag/registration-slot-2.png"
  for _, path in ipairs(paths) do
    cache:write(path, "png-bytes")
  end
  cache:write(FieldUiFixture.PROMPT_YES_NORMAL_PATH, FieldUiFixture.promptButtonBytes("yes_normal"))
  cache:write(FieldUiFixture.PROMPT_YES_SELECTED_PATH, FieldUiFixture.promptButtonBytes("yes_selected"))
  cache:write(FieldUiFixture.PROMPT_NO_NORMAL_PATH, FieldUiFixture.promptButtonBytes("no_normal"))
  cache:write(FieldUiFixture.PROMPT_NO_SELECTED_PATH, FieldUiFixture.promptButtonBytes("no_selected"))
  return cache
end

local function moveSummaryManifest()
  local manifested = manifest()
  manifested.hero.moveSummary = {
    background = { image = "bag/hero-move-summary.png", width = 256, height = 192 },
    labels = {
      type = "TYPE",
      pp = "PP",
      category = "CATEGORY",
      power = "POWER",
      accuracy = "ACCURACY",
      unavailable = "---",
    },
    text = {
      type = { x = 0, y = 104 },
      pp = { x = 16, y = 120 },
      category = { x = 72, y = 104 },
      power = { x = 168, y = 104 },
      accuracy = { x = 168, y = 120 },
      ppValue = { x = 48, y = 120 },
      powerValue = { x = 232, y = 104 },
      accuracyValue = { x = 232, y = 120 },
    },
    typeCenter = { x = 48, y = 112 },
    categoryCenter = { x = 144, y = 112 },
  }
  return manifested
end

local function moveSummaryCache(reads)
  local cache = seedCache()
  local wrapped = {}
  function wrapped:read(path)
    reads[#reads + 1] = path
    return cache:read(path)
  end
  function wrapped:write(path, data)
    return cache:write(path, data)
  end
  function wrapped:loadLua(path)
    return cache:loadLua(path)
  end
  wrapped:write("bag/hero-move-summary.png", "png-bytes")
  -- The shared move-icons family supplies the type and category images.
  local function icons(keys, prefix)
    local records = {}
    for _, key in ipairs(keys) do
      local path = MoveIconCache.assetDir() .. "/" .. prefix .. "-" .. key .. ".png"
      records[key] = { image = path, width = 64, height = 16, offset = { x = -32, y = -8 } }
      wrapped:write(path, "png-bytes")
    end
    return records
  end
  local manifested = {
    schema = MoveIconCache.SCHEMA,
    types = icons(MoveIconCache.TYPE_KEYS, "type"),
    categories = icons(MoveIconCache.CATEGORY_KEYS, "category"),
  }
  cache:writeLua(MoveIconCache.manifestPath(), manifested)
  return wrapped
end

local function text()
  local printed = {}
  local palette = {}
  for index = 1, 16 do
    palette[index] = { r = 255, g = 255, b = 255 }
  end
  return {
    printed = printed,
    fontDef = { palette = palette },
    drawText = function(_, content, x, y)
      printed[#printed + 1] = { text = content, x = x, y = y }
    end,
    drawTextWithPalette = function(_, content, x, y, paletteRecord)
      printed[#printed + 1] = { text = content, x = x, y = y, palette = paletteRecord }
    end,
    textWidth = function(_, content)
      return #content * 8
    end,
    windowBackgroundColor = function(_)
      local slot = palette[16]
      local function unit(component)
        if component > 1 then
          return component / 255
        end
        return component
      end
      return { unit(slot.r), unit(slot.g), unit(slot.b), 1 }
    end,
  }
end

local function icons(calls)
  return {
    image = function()
      return "atlas"
    end,
    -- The eager unit double carries no pooled lease, so draws stay on
    -- the raw path exactly like the unmigrated provider seam.
    handle = function()
      return nil
    end,
    quadFor = function(_, key)
      if calls ~= nil then
        calls.quadFor = calls.quadFor + 1
        calls.keys[#calls.keys + 1] = key
      end
      return { key = key }
    end,
    dimensions = function(_)
      if calls ~= nil then
        calls.dimensions = calls.dimensions + 1
      end
      return { width = 32, height = 32 }
    end,
  }
end

local function wasDrawn(graphics, image)
  for _, entry in ipairs(graphics.draws) do
    if entry.image == image then
      return true
    end
  end
  return false
end

-- Static visual draws carry no quad: the fake normalizes draw(image, x, y)
-- to quad=nil, x, y. Every focus assertion below resolves its expected
-- position from the manifest record, never from production internals.
local function staticDrawnAt(graphics, x, y)
  for _, entry in ipairs(graphics.draws) do
    if entry.quad == nil and entry.x == x and entry.y == y then
      return true
    end
  end
  return false
end

local function staticDrawCount(graphics)
  local count = 0
  for _, entry in ipairs(graphics.draws) do
    if type(entry.quad) ~= "table" then
      count = count + 1
    end
  end
  return count
end

local function focusOrigin(focusClass, target)
  local offset = focusClass.visual.offset or { x = 0, y = 0 }
  local point = target or focusClass.target
  return point.x + offset.x, point.y + offset.y
end

-- In-memory cache that records every image path read during construction so
-- acquisition tests prove which generated visuals are bound without reading
-- production internals.
local function trackingCache(reads)
  local cache = seedCache()
  local wrapped = {}
  function wrapped:read(path)
    reads[#reads + 1] = path
    return cache:read(path)
  end
  function wrapped:write(path, data)
    return cache:write(path, data)
  end
  return wrapped
end

local function readPathsContaining(reads, needle)
  local found = {}
  for _, path in ipairs(reads) do
    if path:find(needle, 1, true) ~= nil then
      found[#found + 1] = path
    end
  end
  return found
end

-- Pumps one demand to readiness through the prepare entry, like the
-- active screen does before the first present on a semantic change.
local function pumpReady(draw, record)
  for _ = 1, 1000 do
    if draw:prepare(record) then
      return true
    end
  end
  return false
end

-- Admits one composition before asserting its pixels: production prepares
-- Bag leaves in the update phase and draws only admitted signatures, so
-- every composition below resolves its demand before its first present.
-- Closed presentations stay a pure no-op without enrolling demand.
local function admitted(draw, record, pane, collaborators)
  if record.open ~= false then
    Assert.isTrue(pumpReady(draw, record), "the drawn status admits before drawing")
  end
  draw:draw(record, pane, collaborators)
end

local function clearDraws(graphics)
  for key in pairs(graphics.draws) do
    graphics.draws[key] = nil
  end
  for key in pairs(graphics.rectangles) do
    graphics.rectangles[key] = nil
  end
end

-- Demand enrollment observer: records every generated path the renderer
-- enrolls with the shared owner in enrollment order, backed by the
-- synchronous fake so draws resolve immediately. Acquisition tests assert
-- on enrolled demand instead of construction-time cache reads.
local function observingPool(requested)
  local inner = SharedImagePoolFake.new()
  local pool = {}
  function pool:request(path, sampler, priority)
    requested[#requested + 1] = path
    return inner:request(path, sampler, priority)
  end
  function pool:poll(token)
    return inner:poll(token)
  end
  function pool:acquire(token)
    return inner:acquire(token)
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  function pool:cancel(token)
    return inner:cancel(token)
  end
  function pool:prune()
    return inner:prune()
  end
  function pool:dispose()
    return inner:dispose()
  end
  function pool:stats()
    return inner:stats()
  end
  return pool, inner
end

local function slot(item, quantity)
  return {
    item = item,
    nativeId = 1,
    name = item,
    namePlural = item .. "s",
    quantity = quantity or 1,
    description = item .. " description",
    icon = item,
  }
end

local function ackSelected(name, namePlural, quantity)
  return {
    item = "POTION",
    nativeId = 1,
    name = name,
    namePlural = namePlural,
    quantity = quantity,
    description = "POTION description",
    icon = "POTION",
  }
end

local function visibleSlots()
  local cells = {
    slot("POTION", 5),
    slot("POKE_BALL", 3),
  }
  for index = 3, 6 do
    cells[index] = { empty = true, visibleIndex = index - 1 }
  end
  return cells
end

local function pockets()
  local keys = { "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }
  local tabs = {}
  for index, key in ipairs(keys) do
    tabs[index] = { pocket = key, nativeId = index - 1, name = key }
  end
  return tabs
end

-- The hero spy models the staged hero contract: the bag preparation admits the
-- state only once the hero reports ready, so draw is the observed handoff.
local function heroSpy(order)
  local spy = { draws = {}, releaseCount = 0, prepares = {} }
  function spy:prepare(gender, maxWorkUnits)
    self.prepares[#self.prepares + 1] = { gender = gender, maxWorkUnits = maxWorkUnits }
    return true
  end
  function spy:isReady(_)
    return true
  end
  function spy:draw(gender, heroStatus, heroPlacement)
    self.draws[#self.draws + 1] = { gender = gender, status = heroStatus, placement = heroPlacement }
    if order ~= nil then
      order[#order + 1] = "hero"
    end
  end
  function spy:release()
    self.releaseCount = self.releaseCount + 1
  end
  return spy
end

local function heroStatusRecord()
  return { pocket = "balls", pose = "pocket.balls.pose", pattern = "pocket.balls.pattern", frame = 3 }
end

local function status(overrides)
  local record = {
    open = true,
    state = "browsing",
    focus = "items",
    pocket = "balls",
    tabFocusPocket = "balls",
    pocketName = "Balls",
    pockets = pockets(),
    slots = { slot("POTION", 5), slot("POKE_BALL", 3) },
    selectedAbsoluteIndex = 0,
    visibleStart = 0,
    focusedAbsoluteIndex = 0,
    focusedVisibleIndex = 0,
    visibleSlots = visibleSlots(),
    page = { current = 1, count = 1 },
    selected = slot("POTION", 5),
    heroGender = "male",
    hero = heroStatusRecord(),
  }
  for key, value in pairs(overrides or {}) do
    record[key] = value
  end
  if record.tabFocusPocket == nil then
    record.tabFocusPocket = record.pocket
  end
  return record
end

local function placement()
  return {
    frame = { x = 0, y = 0, width = 512, height = 384 },
    origin = { x = 0, y = 0 },
    scale = 2,
    logicalWidth = 256,
    logicalHeight = 192,
    clipRect = { x = 0, y = 0, width = 512, height = 384 },
    pixelScale = 2,
    pixelRatio = 1,
    visibleLogicalRect = { x = 0, y = 0, width = 256, height = 192 },
    crop = { left = 0, right = 0, top = 0, bottom = 0 },
  }
end

local function plan(heroVisible)
  local panes = {}
  if heroVisible then
    panes[#panes + 1] = { id = "hero", placement = placement(), interactive = false }
  end
  panes[#panes + 1] = { id = "interaction", placement = placement(), interactive = true }
  local fallback = nil
  local textRect = nil
  if not heroVisible then
    fallback = { x = 0, y = 144, width = 256, height = 48 }
    textRect = { x = 20, y = 144, width = 236, height = 48 }
  end
  return {
    panes = panes,
    content = {
      heroVisible = heroVisible,
      descriptionFallback = fallback,
      descriptionTextRect = textRect,
      hitTest = function()
        return nil
      end,
    },
    inputKey = "bag",
    render = function(_, _, _) end,
    mapInput = function()
      return nil
    end,
    coverage = {},
    backgroundColor = { r = 0, g = 0, b = 0, a = 1 },
  }
end

local function promptManifest()
  return FieldUiFixture.manifest()
end

local function promptStatusAt(x, y, selected)
  local control = PromptController.new(FieldUiFixture.promptCompactSection().shapes.compact)
  control:open({ x = x, y = y, shape = "compact", initialSelection = selected })
  return control:status()
end

local function renderer(graphics)
  return BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
end

local function printedText(content, needle)
  for _, entry in ipairs(content.printed) do
    if entry.text == needle then
      return true
    end
  end
  return false
end

local function printedAt(content, needle)
  for _, entry in ipairs(content.printed) do
    if entry.text == needle then
      return entry
    end
  end
  return nil
end

function T.closed_status_draws_nothing()
  local graphics = FakeGraphics({ color = { 0.2, 0.3, 0.4, 1 }, imageSizes = IMAGE_SIZES })
  local draw = renderer(graphics)
  admitted(draw, { open = false }, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "a closed presentation draws no images")
  Assert.equal(#graphics.primitives, 0, "a closed presentation draws no primitives")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.hero_switches_between_machine_summary_and_ordinary_description()
  local requested = {}
  local content = text()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = BagRenderer.new({
    cacheFs = moveSummaryCache({}),
    manifest = moveSummaryManifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = observingPool(requested),
  })
  local machine = slot("TM01", 1)
  machine.description = "TM01 description"
  machine.moveSummary = {
    moveType = "normal",
    category = "physical",
    pp = 35,
    power = 40,
    accuracy = 100,
  }
  local machineCells = visibleSlots()
  machineCells[1] = machine
  admitted(draw, status({ selected = machine, visibleSlots = machineCells }), plan(true), { icons = icons() })
  local summaryRequests = 0
  for _, path in ipairs(requested) do
    if path == "bag/hero-move-summary.png" then
      summaryRequests = summaryRequests + 1
    end
  end
  Assert.equal(summaryRequests, 1, "a machine selection enrolls the semantic summary background once")
  for _, label in ipairs({ "TYPE", "35", "CATEGORY", "40", "100" }) do
    Assert.isTrue(printedText(content, label), "the machine summary prints " .. label)
  end
  Assert.isTrue(printedText(content, "TM01 description"), "the machine summary keeps the move description text")
  draw:release()

  local lowerContent = text()
  local lowerDraw = BagRenderer.new({
    cacheFs = moveSummaryCache({}),
    manifest = moveSummaryManifest(),
    promptManifest = promptManifest(),
    text = lowerContent,
    graphics = FakeGraphics({ imageSizes = IMAGE_SIZES }),
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(lowerDraw, status({ selected = machine, visibleSlots = machineCells }), plan(false), { icons = icons() })
  Assert.isFalse(printedText(lowerContent, "TYPE"), "lower-only topology does not invent the hidden summary")
  Assert.isTrue(printedText(lowerContent, "TM01 description"), "lower-only topology keeps compact ordinary description")
  lowerDraw:release()
end

function T.two_pane_mode_draws_hero_and_interactive_content()
  local graphics = FakeGraphics({ color = { 0.2, 0.3, 0.4, 1 }, imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status(), plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws >= 6, "both panes compose backgrounds, strip, icons, and cursors")
  Assert.isTrue(printedText(content, "POTION"), "occupied cells print their item name")
  Assert.isTrue(printedText(content, "x5"), "occupied cells print their quantity")
  Assert.isTrue(printedText(content, "BACK OUT"), "the generated cancel affordance prints its label")
  Assert.isTrue(printedText(content, "1/1"), "the page indicator prints its derived page")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  local red, green, blue, alpha = 0.2, 0.3, 0.4, 1
  local kept = { graphics.getColor() }
  Assert.deepEqual(kept, { red, green, blue, alpha }, "the draw restores the graphics color")
  for _, image in ipairs(graphics.images) do
    Assert.deepEqual(image.filters[1], { min = "nearest", mag = "nearest" }, "art keeps pixel-art filtering")
  end
  draw:release()
end

function T.page_indicator_prints_inside_its_manifest_rectangle()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status(), plan(true), { icons = icons() })
  local rect = manifested.interactive.pageIndicator.rect
  local entry = assert(printedAt(content, "1/1"), "the page indicator prints its derived page")
  Assert.isTrue(entry.x >= rect.x, "the page text starts inside its indicator rectangle")
  Assert.isTrue(entry.y >= rect.y, "the page text stays below the tab row")
  Assert.isTrue(entry.x < rect.x + rect.width, "the page text ends inside its indicator rectangle")
  Assert.isTrue(entry.y < rect.y + rect.height, "the page text stays inside its indicator rectangle")
  draw:release()
end

-- The prev/next page arrows stand beside the page readout only while the
-- pocket spans more than one six-cell page, at their manifest centers.
function T.page_arrows_draw_only_when_the_pocket_spans_pages()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status(), plan(true), { icons = icons() })
  Assert.isFalse(
    wasDrawn(graphics, draw._images["pageArrowPrevious"]),
    "a one-page pocket draws no previous arrow"
  )
  Assert.isFalse(wasDrawn(graphics, draw._images["pageArrowNext"]), "a one-page pocket draws no next arrow")
  for key in pairs(graphics.draws) do
    graphics.draws[key] = nil
  end
  admitted(draw, status({ page = { current = 1, count = 2 } }), plan(true), { icons = icons() })
  Assert.isTrue(
    wasDrawn(graphics, draw._images["pageArrowPrevious"]),
    "a two-page pocket draws the previous arrow"
  )
  Assert.isTrue(wasDrawn(graphics, draw._images["pageArrowNext"]), "a two-page pocket draws the next arrow")
  local previous = manifested.interactive.pageArrows.previous
  local previousOffset = previous.visual.offset or { x = 0, y = 0 }
  Assert.isTrue(
    staticDrawnAt(graphics, previous.center.x + previousOffset.x, previous.center.y + previousOffset.y),
    "the previous arrow draws at its manifest center"
  )
  draw:release()
end

-- A latched page turn flashes the pressed arrow with its selected
-- palette visual while the other arrow keeps its normal art.
function T.page_arrow_feedback_draws_the_pressed_arrow_selected()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local function clearDraws()
    for key in pairs(graphics.draws) do
      graphics.draws[key] = nil
    end
  end
  admitted(
    draw,
    status({ page = { current = 1, count = 2 }, feedback = { kind = "pageNext" } }),
    plan(true),
    { icons = icons() }
  )
  Assert.isTrue(
    wasDrawn(graphics, draw._images["feedback:pageNext:selected"]),
    "the latched next turn draws the next arrow selected"
  )
  Assert.isFalse(
    wasDrawn(graphics, draw._images["pageArrowNext"]),
    "the latched next turn replaces the normal next arrow"
  )
  Assert.isTrue(
    wasDrawn(graphics, draw._images["pageArrowPrevious"]),
    "the previous arrow keeps its normal art during the next flash"
  )
  clearDraws()
  admitted(
    draw,
    status({ page = { current = 2, count = 2 }, feedback = { kind = "pagePrevious" } }),
    plan(true),
    { icons = icons() }
  )
  Assert.isTrue(
    wasDrawn(graphics, draw._images["feedback:pagePrevious:selected"]),
    "the latched previous turn draws the previous arrow selected"
  )
  Assert.isFalse(
    wasDrawn(graphics, draw._images["pageArrowPrevious"]),
    "the latched previous turn replaces the normal previous arrow"
  )
  Assert.isTrue(
    wasDrawn(graphics, draw._images["pageArrowNext"]),
    "the next arrow keeps its normal art during the previous flash"
  )
  draw:release()
end

-- The TM teach confirmation pages on its prompt break: under the Yes/No
-- prompt the window shows the teach question, not the contained line.
function T.machine_prompt_pages_to_the_teach_question()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({ state = "machine_use" })
  record.lowerMessage = {
    visibleText = "It contained\nDIG.\rTeach DIG\nto a Pokémon?",
    fullText = "It contained\nDIG.\rTeach DIG\nto a Pokémon?",
  }
  record.yesNoPrompt = promptStatusAt(200, 48, "yes")
  admitted(draw, record, plan(true), { icons = icons() })
  Assert.isTrue(printedText(content, "Teach DIG"), "the prompt window shows the teach question")
  Assert.isTrue(printedText(content, "to a Pokémon?"), "the prompt window completes the teach question")
  Assert.isFalse(printedText(content, "It contained"), "the first page leaves the window at the prompt break")
  draw:release()
end

function T.semantic_visuals_drive_tabs_focus_and_state_backgrounds()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local calls = { quadFor = 0, dimensions = 0, keys = {} }
  local requested = {}
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = observingPool(requested),
  })
  admitted(draw, status(), plan(true), { icons = icons(calls) })
  local focusRequests = readPathsContaining(requested, "focus-")
  table.sort(focusRequests)
  Assert.deepEqual(
    focusRequests,
    { "bag/focus-actions.png", "bag/focus-cancel.png", "bag/focus-items.png", "bag/focus-tabs.png" },
    "one status enrolls every generated focus visual exactly once"
  )
  Assert.equal(#readPathsContaining(requested, "highlight"), 0, "no retired tab highlight is ever enrolled")
  local ballsStrip = assert(draw._images["strip:balls"], "the current pocket strip is bound")
  Assert.isTrue(wasDrawn(graphics, ballsStrip), "browse draws its pocket-specific strip")
  for _, pocket in ipairs({ "items", "medicine", "tmhm", "berries", "mail", "battle_items", "key_items" }) do
    Assert.isFalse(
      wasDrawn(graphics, draw._images["strip:" .. pocket]),
      "browse never borrows the " .. pocket .. " strip"
    )
  end
  Assert.isTrue(
    wasDrawn(graphics, draw._images["background:browse:balls:base"]),
    "browse uses the pocket-specific background"
  )
  Assert.isTrue(wasDrawn(graphics, draw._images["browseRow:balls:0"]), "browse draws its visible row patch")
  Assert.equal(#graphics.rectangles, 0, "item focus never falls back to primitive outlines")
  local itemFocus = manifested.interactive.focus.items
  local focusX, focusY = focusOrigin(itemFocus, itemFocus.targets[1])
  Assert.isTrue(staticDrawnAt(graphics, focusX, focusY), "browse item focus lands on its generated target")
  Assert.equal(calls.quadFor, 2, "the renderer keeps the existing item icon lookup count")
  Assert.deepEqual(calls.keys, { "POTION", "POKE_BALL" }, "the renderer keeps the existing icon keys")

  for _, state in ipairs({ "action_menu", "toss_quantity", "toss_confirm", "move_select" }) do
    for key in pairs(graphics.draws) do
      graphics.draws[key] = nil
    end
    local record = status({
      state = state,
      quantity = 2,
      quantityMax = 5,
      moveTarget = 1,
      moveOrigin = 0,
      tossBase = "action",
    })
    if state == "action_menu" then
      record.actions = { { id = "toss", slot = 1 } }
      record.actionNode = 0
    end
    admitted(draw, record, plan(true), { icons = icons() })
    local keys = state == "action_menu"
        and { "background:browse:balls:base", "browseRow:balls:0", "overlay:action:balls" }
      or state == "toss_quantity" and { "background:browse:balls:base", "browseRow:balls:0", "overlay:quantity:balls" }
      or state == "toss_confirm" and { "background:browse:balls:base", "browseRow:balls:0", "overlay:action:balls" }
      or { "background:move:balls:2", "moveMarker:balls:low" }
    for _, key in ipairs(keys) do
      Assert.isTrue(wasDrawn(graphics, draw._images[key]), state .. " draws its pocket-specific layer " .. key)
    end
  end
  draw:release()
end

-- Layered-background smoke: action composites its browse base before its
-- pocket overlay at the pane origin, and move selection composites its
-- count base before its origin marker at the generated marker rect. Draw
-- order is the composition contract: the overlay/marker must cover the
-- base exactly like the retired baked variants did.
function T.layered_backgrounds_composite_base_before_overlay_and_marker()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({ state = "action_menu", quantity = 2, quantityMax = 5 })
  record.actions = { { id = "toss", slot = 1 } }
  record.actionNode = 0
  admitted(draw, record, plan(true), { icons = icons() })
  local base = assert(draw._images["background:browse:balls:base"], "action binds its browse base")
  local row = assert(draw._images["browseRow:balls:0"], "action binds its visible row patch")
  local overlay = assert(draw._images["overlay:action:balls"], "action binds its pocket overlay")
  local cancelFace = assert(draw._images["cancelFace"], "action binds its retained Cancel face")
  local baseAt, rowAt, overlayAt, cancelAt = nil, nil, nil, nil
  for index, entry in ipairs(graphics.draws) do
    if entry.image == base and entry.x == 0 and entry.y == 0 then
      baseAt = baseAt or index
    end
    if entry.image == row and entry.x == 2 and entry.y == 37 then
      rowAt = rowAt or index
    end
    if entry.image == overlay and entry.x == 0 and entry.y == 0 then
      overlayAt = overlayAt or index
    end
    if entry.image == cancelFace and entry.x == 224 and entry.y == 176 then
      cancelAt = cancelAt or index
    end
  end
  Assert.isTrue(baseAt ~= nil, "action draws its browse base at the pane origin")
  Assert.isTrue(rowAt ~= nil, "action draws its row patch at the first cell rect")
  Assert.isTrue(overlayAt ~= nil, "action draws its pocket overlay at the pane origin")
  Assert.isTrue(cancelAt ~= nil, "action draws its Cancel face at the Cancel target")
  Assert.isTrue(baseAt < rowAt, "the row patch composites over the base")
  Assert.isTrue(rowAt < overlayAt, "the overlay composites over the row patch")
  Assert.isTrue(overlayAt < cancelAt, "the Cancel face composites over the overlay")
  clearDraws(graphics)
  local move = status({ state = "move_select", moveTarget = 1, moveOrigin = 0 })
  admitted(draw, move, plan(true), { icons = icons() })
  local moveBase = assert(draw._images["background:move:balls:2"], "move binds its count base")
  local marker = assert(draw._images["moveMarker:balls:low"], "move binds its origin marker")
  local moveBaseAt, markerAt = nil, nil
  for index, entry in ipairs(graphics.draws) do
    if entry.image == moveBase and entry.x == 0 and entry.y == 0 then
      moveBaseAt = moveBaseAt or index
    end
    if entry.image == marker and entry.x == 0 and entry.y == 32 then
      markerAt = markerAt or index
    end
  end
  Assert.isTrue(moveBaseAt ~= nil, "move draws its count base at the pane origin")
  Assert.isTrue(markerAt ~= nil, "move draws its origin marker at the first origin rect")
  Assert.isTrue(moveBaseAt < markerAt, "the marker composites over the base")
  draw:release()
end

function T.browse_keeps_generated_chrome()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local requested = {}
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = observingPool(requested),
  })
  admitted(draw, status(), plan(true), { icons = icons() })
  Assert.isTrue(wasDrawn(graphics, draw._images["strip:balls"]), "browse draws its pocket-specific strip")
  Assert.equal(#readPathsContaining(requested, "highlight"), 0, "the selected pocket enrolls no synthetic highlight")
  Assert.isTrue(
    wasDrawn(graphics, draw._images["background:browse:balls:base"]),
    "browse uses its pocket-specific background"
  )
  Assert.isTrue(printedText(content, "BACK OUT"), "the generated cancel affordance prints its label")
  Assert.isTrue(printedText(content, "1/1"), "the page indicator prints its derived page")
  Assert.equal(#graphics.rectangles, 0, "browse chrome never falls back to primitive outlines")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.graphics_state_is_restored_after_semantic_draw()
  local graphics =
    FakeGraphics({ color = { 0.2, 0.3, 0.4, 1 }, scissor = { 1, 2, 300, 180 }, imageSizes = IMAGE_SIZES })
  local draw = renderer(graphics)
  admitted(draw, status(), plan(true), { icons = icons() })
  Assert.deepEqual({ graphics.getScissor() }, { 1, 2, 300, 180 }, "the draw restores the caller scissor")
  Assert.deepEqual({ graphics.getColor() }, { 0.2, 0.3, 0.4, 1 }, "the draw restores the caller color")
  Assert.equal(graphics.pushDepth(), 0, "the draw restores the caller transform stack")
  draw:release()
end

-- A pane composition failure is terminal: the error propagates unwrapped
-- without generic state restoration, so the two unpopped scopes (renderer
-- and surface) stay on the stack for the host to observe.
function T.draw_failure_propagates_without_generic_restore()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = renderer(graphics)
  local record = status()
  record.visibleSlots[1].registrationSlot = 3
  local err = Assert.throws(function()
    admitted(draw, record, plan(true), { icons = icons() })
  end, "an invalid cell fails during pane composition")
  Assert.isTrue(
    tostring(err):find("occupied cells carry a registration slot of 1, 2, or nil", 1, true) ~= nil,
    "the invalid cell fails at its own dereference"
  )
  Assert.equal(graphics.pushDepth(), 2, "the failed draw leaks exactly its two unpopped scopes (renderer and surface)")
  draw:release()
end

function T.image_filter_failure_releases_the_new_image()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  -- Fixed prompt chrome binds through the shared owner at construction, so
  -- the failure is injected on the first borrowed image instead of a
  -- directly built one; the unwind contract is unchanged.
  local inner = SharedImagePoolFake.new()
  local failFilter = true
  local pool = {}
  function pool:request(path, sampler, priority)
    return inner:request(path, sampler, priority)
  end
  function pool:poll(token)
    return inner:poll(token)
  end
  function pool:acquire(token)
    local lease = inner:acquire(token)
    if failFilter then
      failFilter = false
      local image = assert(lease.image, "shared borrows carry their resolved image")
      image.setFilter = function()
        error("injected image filter failure")
      end
    end
    return lease
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  function pool:cancel(token)
    return inner:cancel(token)
  end
  Assert.throws(function()
    BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifest(),
      promptManifest = promptManifest(),
      text = text(),
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = pool,
    })
  end, "an image filter failure unwinds construction")
  Assert.equal(inner:stats().outstandingLeases, 0, "the failed chrome lease is released exactly once")
end

function T.empty_pockets_draw_no_icons_but_keep_navigation_labels()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local cells = {}
  for index = 1, 6 do
    cells[index] = { empty = true, visibleIndex = index - 1 }
  end
  local record = status({ slots = {}, visibleSlots = cells, selectedAbsoluteIndex = 0 })
  record.selected = nil
  admitted(draw, record, plan(true), { icons = icons() })
  for _, entry in ipairs(graphics.draws) do
    local quad = entry.quad
    Assert.isTrue(type(quad) ~= "table" or quad.key == nil, "empty cells draw no item icons")
  end
  Assert.isTrue(printedText(content, "BACK OUT"), "empty pockets keep the generated cancel affordance")
  for key in pairs(graphics.draws) do
    graphics.draws[key] = nil
  end
  local manifested = manifest()
  local tabbed = status({ slots = {}, visibleSlots = cells, selectedAbsoluteIndex = 0, focus = "tabs" })
  tabbed.selected = nil
  admitted(draw, tabbed, plan(true), { icons = icons() })
  local tabFocus = manifested.interactive.focus.tabs
  local tabX, tabY = focusOrigin(tabFocus, tabFocus.targets[3])
  Assert.isTrue(staticDrawnAt(graphics, tabX, tabY), "empty pockets still resolve tab focus")
  local itemFocus = manifested.interactive.focus.items
  for index, target in ipairs(itemFocus.targets) do
    local itemX, itemY = focusOrigin(itemFocus, target)
    Assert.isFalse(staticDrawnAt(graphics, itemX, itemY), "empty pockets draw no item focus at target " .. index)
  end
  Assert.equal(#graphics.rectangles, 0, "empty pockets emit no primitive focus")
  draw:release()
end

function T.constrained_overlay_draws_the_description_panel()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status({ state = "description_overlay" }), plan(false), { icons = icons() })
  local panel = false
  for _, rectangle in ipairs(graphics.rectangles) do
    if rectangle.mode == "fill" and rectangle.x == 0 and rectangle.y == 144 then
      panel = true
    end
  end
  Assert.isTrue(panel, "the overlay fills the canonical fallback frame")
  Assert.isTrue(printedText(content, "POTION"), "the overlay names the selected item")
  Assert.isTrue(printedText(content, "B Back"), "the overlay keeps its back hint")
  draw:release()
end

local function actionStatus(overrides)
  local record = status({
    state = "action_menu",
    actions = {
      { id = "toss", enabled = true, slot = 1 },
      { id = "move", enabled = true, slot = 3 },
    },
    actionNode = 1,
    lowerMessage = { visibleText = "The POTION is selected.", fullText = "The POTION is selected." },
  })
  for key, value in pairs(overrides or {}) do
    record[key] = value
  end
  return record
end

-- Borrowed shared frame renderer: records every framed window with its
-- content box and player-selected style without owning any pixels.
local function windowSpy()
  local spy = { calls = {}, releaseCount = 0 }
  function spy:drawWindow(box, frameIndex, background)
    self.calls[#self.calls + 1] = { box = box, frameIndex = frameIndex, background = background }
  end
  function spy:release()
    self.releaseCount = self.releaseCount + 1
  end
  return spy
end

local function joinedText(content)
  local parts = {}
  for _, entry in ipairs(content.printed) do
    parts[#parts + 1] = entry.text
  end
  return table.concat(parts, "\n")
end

local function fillCount(graphics)
  local count = 0
  for _, rectangle in ipairs(graphics.rectangles) do
    if rectangle.mode == "fill" then
      count = count + 1
    end
  end
  return count
end

-- Background/state image draws only: table images drawn without a quad.
-- Icon and cursor draws carry quads and are excluded.
local function stateImages(graphics)
  local found = {}
  for _, entry in ipairs(graphics.draws) do
    if type(entry.image) == "table" and type(entry.quad) ~= "table" then
      found[#found + 1] = entry.image
    end
  end
  return found
end

local function sameImageSet(a, b)
  if #a ~= #b then
    return false
  end
  local seen = {}
  for _, image in ipairs(a) do
    seen[image] = (seen[image] or 0) + 1
  end
  for _, image in ipairs(b) do
    if (seen[image] or 0) == 0 then
      return false
    end
    seen[image] = seen[image] - 1
  end
  return true
end

-- Snapshots the state-image set for one state through a single shared
-- renderer, so image identity stays comparable across states.
local function snapshotImages(records, mode)
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local snaps = {}
  for _, record in ipairs(records) do
    for key in pairs(graphics.draws) do
      graphics.draws[key] = nil
    end
    admitted(draw, record, plan(mode ~= "interactive_only"), { icons = icons() })
    snaps[#snaps + 1] = stateImages(graphics)
  end
  draw:release()
  return snaps
end

function T.action_menu_draws_generated_labels_and_never_raw_ids()
  for _, mode in ipairs({ "horizontal", "vertical" }) do
    local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
    local content = text()
    local manifested = manifest()
    local window = windowSpy()
    local draw = BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifested,
      promptManifest = promptManifest(),
      text = content,
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
      window = window,
      frameIndex = 3,
    })
    admitted(draw, actionStatus(), plan(mode ~= "interactive_only"), { icons = icons() })
    Assert.isTrue(printedText(content, "TRASH"), "the menu labels its toss action in " .. mode)
    Assert.isTrue(printedText(content, "MOVE"), "the menu labels its move action in " .. mode)
    Assert.isFalse(printedText(content, "toss"), "the raw toss id never reaches the screen in " .. mode)
    Assert.isFalse(printedText(content, "move"), "the raw move id never reaches the screen in " .. mode)
    Assert.isFalse(printedText(content, "cancel"), "the raw cancel id never reaches the screen in " .. mode)
    local actionFocus = manifested.interactive.focus.actions
    local selectedX, selectedY = focusOrigin(actionFocus, actionFocus.targets[2])
    Assert.isTrue(
      staticDrawnAt(graphics, selectedX, selectedY),
      "the action focus follows the selected action in " .. mode
    )
    for index, target in ipairs(actionFocus.targets) do
      if index ~= 2 then
        local otherX, otherY = focusOrigin(actionFocus, target)
        Assert.isFalse(
          staticDrawnAt(graphics, otherX, otherY),
          "no stale action focus remains at target " .. index .. " in " .. mode
        )
      end
    end
    Assert.equal(#graphics.rectangles, 0, "the action menu emits no primitive focus in " .. mode)
    Assert.equal(fillCount(graphics), 0, "no generic fill covers the generated action screen in " .. mode)
    Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced in " .. mode)
    local framed = assert(window.calls[1], "the lower message borrows the shared frame in " .. mode)
    Assert.deepEqual(
      framed.box,
      { x = 16, y = 8, width = 216, height = 16 },
      "the action message uses the generated short content rect in " .. mode
    )
    Assert.equal(framed.frameIndex, 3, "the lower message keeps the player-selected frame in " .. mode)
    draw:release()
    Assert.equal(window.releaseCount, 0, "the borrowed frame renderer is never released in " .. mode)
  end
end

function T.selection_entry_suppresses_static_focus_and_animates_generated_frames()
  local manifested = manifest()
  local entry = manifested.interactive.selectionEntry
  local target = manifested.interactive.focus.items.targets[1]
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local function entryImageAt(elapsed, x, y)
    local mark = #graphics.draws
    admitted(
      draw,
      status({ state = "item_select", itemSelectElapsed = elapsed, itemSelectTotal = entry.totalTicks }),
      plan(true),
      { icons = icons() }
    )
    for index = mark + 1, #graphics.draws do
      local entryDraw = graphics.draws[index]
      if entryDraw.quad == nil and entryDraw.x == x and entryDraw.y == y then
        return entryDraw.image
      end
    end
    return nil
  end
  -- Generated frame visuals carry no fixture offset, so every frame draws
  -- at the focused target itself; the static browse focus below draws at
  -- the same target plus its own visual offset.
  local first = assert(entryImageAt(0, target.x, target.y), "the entry draws its opening frame at the focused target")
  local second = assert(entryImageAt(2, target.x, target.y), "the entry advances its frame with the controller clock")
  Assert.isTrue(first ~= second, "the clock selects distinct generated frames")
  local final = assert(entryImageAt(4, target.x, target.y), "the entry reaches its final frame")
  Assert.isTrue(second ~= final, "later ticks keep advancing the sequence")
  Assert.isTrue(entryImageAt(5, target.x, target.y) == final, "the completion boundary clamps to the final frame")
  Assert.isFalse(printedText(content, "TRASH"), "the entry exposes no stable action while browsing composition stays")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  local mark = #graphics.draws
  admitted(draw, status(), plan(true), { icons = icons() })
  local itemFocus = manifested.interactive.focus.items
  local focusX, focusY = focusOrigin(itemFocus, target)
  local browseFocus = nil
  for index = mark + 1, #graphics.draws do
    local focusDraw = graphics.draws[index]
    if focusDraw.quad == nil and focusDraw.x == focusX and focusDraw.y == focusY then
      browseFocus = focusDraw.image
    end
  end
  Assert.isTrue(browseFocus ~= nil, "browsing draws its static focus at the target")
  Assert.isTrue(first ~= browseFocus, "the entry suppresses the static browse focus for the animation")
  draw:release()
end

function T.action_menu_shows_selected_item_message_and_icon_at_generated_center()
  for _, mode in ipairs({ "horizontal", "vertical", "interactive_only" }) do
    local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
    local content = text()
    local draw = BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifest(),
      promptManifest = promptManifest(),
      text = content,
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
    })
    admitted(draw, actionStatus(), plan(mode ~= "interactive_only"), { icons = icons() })
    local joined = joinedText(content)
    Assert.isTrue(
      joined:find("The POTION is selected.", 1, true) ~= nil,
      "the action menu formats the selected-item message in " .. mode
    )
    local iconDraw = nil
    for _, entry in ipairs(graphics.draws) do
      if type(entry.quad) == "table" and entry.quad.key == "POTION" then
        iconDraw = entry
      end
    end
    local icon = assert(iconDraw, "the action menu draws the selected icon in " .. mode)
    Assert.equal(icon.x, 86 - 16, "the selected icon centers at the generated action position in " .. mode)
    Assert.equal(icon.y, 76 - 16, "the selected icon keeps the generated vertical action position in " .. mode)
    Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced in " .. mode)
    draw:release()
  end
end

function T.action_menu_acquires_faces_and_uses_physical_focus_nodes()
  local requested = {}
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = observingPool(requested),
  })
  local record = actionStatus({
    actions = { { id = "toss", enabled = true, slot = 1 }, { id = "move", enabled = true, slot = 3 } },
    actionNode = 3,
  })
  admitted(draw, record, plan(true), { icons = icons() })
  Assert.equal(
    #readPathsContaining(requested, "bag/action-face.png"),
    1,
    "the shared normal face enrolls once for the action control and the feedback latch"
  )
  Assert.isTrue(printedText(content, "TRASH"), "the populated slot keeps its semantic label")
  draw:release()
end

function T.action_focus_indexes_from_the_selected_action_without_clamping()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local actionFocus = manifested.interactive.focus.actions
  local lastX, lastY = focusOrigin(actionFocus, actionFocus.targets[4])
  local fullMenu = actionStatus({
    actions = { { id = "toss", slot = 1 }, { id = "move", slot = 3 }, { id = "register", slot = 0 } },
    actionNode = 3,
  })
  admitted(draw, fullMenu, plan(true), { icons = icons() })
  Assert.isTrue(staticDrawnAt(graphics, lastX, lastY), "the last action resolves to the fourth target")
  admitted(draw, actionStatus({ actionNode = 4 }), plan(true), { icons = icons() })
  draw:release()
end

function T.action_menu_resolves_register_and_unregister_labels_independently()
  for _, case in ipairs({
    { id = "register", label = "REGISTER" },
    { id = "unregister", label = "DESELECT" },
  }) do
    local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
    local content = text()
    local draw = BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifest(),
      promptManifest = promptManifest(),
      text = content,
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
    })
    local record = actionStatus({
      actions = { { id = case.id, enabled = true, slot = 1 } },
      actionNode = 0,
    })
    admitted(draw, record, plan(true), { icons = icons() })
    Assert.isTrue(printedText(content, case.label), "the menu labels " .. case.id .. " independently")
    Assert.isFalse(printedText(content, case.id), "the raw " .. case.id .. " id never reaches the screen")
    draw:release()
  end
end

function T.action_menu_without_generated_labels_is_a_composition_error()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local broken = manifest()
  broken.interactive.text.actions.toss = nil
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = broken,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  Assert.throws(function()
    admitted(draw, actionStatus(), plan(true), { icons = icons() })
  end, "an offered action without a generated label fails instead of printing its raw id")
  draw:release()
end

function T.action_menu_without_generated_buttons_is_a_composition_error()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local plain = manifest()
  plain.interactive.overlays.actionMenu = nil
  Assert.throws(function()
    BagRenderer.new({
      cacheFs = seedCache(),
      manifest = plain,
      promptManifest = promptManifest(),
      text = content,
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
    })
  end, "an action menu without generated geometry fails instead of falling back to a list")
end

function T.browse_and_action_states_composite_distinct_generated_backgrounds()
  local snaps = snapshotImages({ status(), actionStatus() }, "horizontal")
  Assert.isFalse(sameImageSet(snaps[1], snaps[2]), "browse and action states draw distinct generated layer stacks")
  Assert.isTrue(#snaps[1] >= 4, "the browse state composites its generated layers")
  Assert.isTrue(#snaps[2] >= 4, "the action state composites its generated layers")
end

function T.quantity_state_draws_generated_layers_digits_and_prompt()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status({ state = "toss_quantity", quantity = 2, quantityMax = 5 }), plan(true), {
    icons = icons(),
  })
  Assert.isTrue(printedText(content, "TRASH"), "the quantity confirm prints its generated toss label")
  Assert.isTrue(printedText(content, "BACK OUT"), "the quantity cancel prints its generated cancel label")
  Assert.isFalse(printedText(content, "x2"), "the quantity state never reuses the legacy amount panel text")
  local digits = manifest().interactive.overlays.quantity.digits
  local cell = digits[3]
  local digit = false
  for _, entry in ipairs(content.printed) do
    if
      entry.text == "2"
      and entry.x >= cell.x
      and entry.x <= cell.x + cell.width
      and entry.y >= cell.y
      and entry.y <= cell.y + cell.height
    then
      digit = true
    end
  end
  Assert.isTrue(digit, "the picked quantity renders inside the generated digit geometry")
  local exact = printedAt(content, "2")
  Assert.isTrue(exact ~= nil, "the picked digit prints")
  Assert.deepEqual(
    { x = exact.x, y = exact.y },
    { x = cell.x, y = cell.y + 4 },
    "the picked digit prints at the source window-local (0, 4) origin"
  )
  Assert.equal(fillCount(graphics), 0, "no generic fill covers the generated quantity layers")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.quantity_state_acquires_six_controls_and_no_text_surrogates()
  local requested = {}
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = observingPool(requested),
  })
  admitted(
    draw,
    status({ state = "toss_quantity", quantity = 2, quantityMax = 25, quantityPressedControl = 3 }),
    plan(true),
    {
      icons = icons(),
    }
  )
  Assert.equal(#readPathsContaining(requested, "bag/quantity-increment.png"), 1, "increment visuals are enrolled")
  Assert.equal(#readPathsContaining(requested, "bag/quantity-decrement.png"), 1, "decrement visuals are enrolled")
  Assert.equal(
    #readPathsContaining(requested, "bag/quantity-confirm.png"),
    1,
    "the shared confirm visual enrolls once for the control and the feedback latch"
  )
  Assert.isFalse(printedText(content, "-"), "quantity controls are not textual minus signs")
  Assert.isFalse(printedText(content, "+"), "quantity controls are not textual plus signs")
  Assert.isFalse(printedText(content, "YES"), "quantity controls are not textual YES")
  draw:release()
end

-- Quantity picker with source-authored faces and text origins: the
-- confirm face and its own cancel face carry generated label origins that
-- are independent of the touch rectangles, and cancel activation flashes
-- the quantity-specific face rather than the generic cancel face.
local function quantityManifest()
  local manifested = manifest()
  local quantity = manifested.interactive.overlays.quantity
  quantity.confirm = {
    visual = { image = "bag/quantity-confirm.png", width = 64, height = 24 },
    center = { x = 136, y = 176 },
    hitRect = { x = 96, y = 168, width = 78, height = 24 },
    labelAt = { x = 117, y = 168 },
  }
  quantity.cancel = {
    visual = { image = "bag/quantity-cancel.png", width = 64, height = 24 },
    center = { x = 224, y = 176 },
    labelAt = { x = 197, y = 168 },
  }
  quantity.cancelHitRect = { x = 178, y = 168, width = 78, height = 24 }
  manifested.interactive.feedback.quantityCancel = {
    normal = { image = "bag/quantity-cancel.png", width = 64, height = 24 },
    selected = { image = "bag/quantity-cancel-selected.png", width = 64, height = 24 },
  }
  return manifested
end

local function quantityCache(reads)
  local cache = trackingCache(reads)
  cache:write("bag/quantity-cancel.png", "png-bytes")
  cache:write("bag/quantity-cancel-selected.png", "png-bytes")
  return cache
end

function T.action_and_move_states_keep_the_fixed_cancel_label()
  for _, state in ipairs({ "action_menu", "move_select" }) do
    local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
    local content = text()
    local draw = BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifest(),
      promptManifest = promptManifest(),
      text = content,
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
      window = windowSpy(),
      frameIndex = 3,
    })
    local record = status({ state = state, quantity = 2, quantityMax = 5, moveTarget = 1, moveOrigin = 0 })
    if state == "action_menu" then
      record.actions = { { id = "toss", slot = 1 } }
      record.actionNode = 0
    end
    record.lowerMessage = { visibleText = "The POTION is selected.", fullText = "The POTION is selected." }
    admitted(draw, record, plan(true), { icons = icons() })
    Assert.isTrue(printedText(content, "BACK OUT"), state .. " keeps the fixed cancel label")
    Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced in " .. state)
    draw:release()
  end
end

function T.quantity_labels_draw_at_their_generated_origins()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = quantityCache({}),
    manifest = quantityManifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status({ state = "toss_quantity", quantity = 2, quantityMax = 5 }), plan(true), {
    icons = icons(),
  })
  local toss = assert(printedAt(content, "TRASH"), "the quantity confirm prints its generated toss label")
  Assert.deepEqual({ x = toss.x, y = toss.y }, { x = 117, y = 168 }, "the toss label keeps its generated origin")
  local cancel = assert(printedAt(content, "BACK OUT"), "the quantity cancel prints its generated cancel label")
  Assert.deepEqual({ x = cancel.x, y = cancel.y }, { x = 197, y = 168 }, "the cancel label keeps its generated origin")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.quantity_cancel_feedback_uses_its_own_face()
  local requested = {}
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = quantityManifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = observingPool(requested),
  })
  admitted(
    draw,
    status({ state = "toss_quantity", quantity = 2, quantityMax = 5, feedback = { kind = "quantityCancel" } }),
    plan(true),
    { icons = icons() }
  )
  Assert.equal(
    #readPathsContaining(requested, "bag/quantity-cancel.png"),
    1,
    "the quantity cancel visual enrolls once for the control and the feedback latch"
  )
  Assert.equal(
    #readPathsContaining(requested, "bag/quantity-cancel-selected.png"),
    1,
    "the quantity cancel flash is enrolled"
  )
  local manifested = quantityManifest()
  local cancelCenter = manifested.interactive.overlays.quantity.cancel.center
  Assert.isTrue(
    staticDrawnAt(graphics, cancelCenter.x, cancelCenter.y),
    "cancel activation draws the quantity-specific face"
  )
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.confirmation_state_draws_its_own_screen_and_prompt()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local window = windowSpy()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
    window = window,
    frameIndex = 3,
  })
  local record = status({ state = "toss_confirm", quantity = 2, quantityMax = 5, tossBase = "action" })
  record.lowerMessage = { visibleText = "Toss 2 POTIONs?", fullText = "Toss 2 POTIONs?" }
  admitted(draw, record, plan(true), {
    icons = icons(),
  })
  local joined = joinedText(content)
  Assert.isTrue(joined:find("Toss 2 POTIONs?", 1, true) ~= nil, "the confirmation state formats item and quantity")
  Assert.isFalse(printedText(content, "x2"), "the confirmation state never reuses the legacy amount panel text")
  Assert.equal(fillCount(graphics), 0, "no generic fill covers the generated confirmation screen")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- A single tossed copy keeps the singular item name in the same
-- generated confirmation template that names the plural for several.
function T.confirmation_state_keeps_the_singular_name_for_one_copy()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({ state = "toss_confirm", quantity = 1, quantityMax = 5, tossBase = "action" })
  record.lowerMessage = { visibleText = "Toss 1 POTION?", fullText = "Toss 1 POTION?" }
  admitted(draw, record, plan(true), {
    icons = icons(),
  })
  local joined = joinedText(content)
  Assert.isTrue(joined:find("Toss 1 POTION?", 1, true) ~= nil, "the confirmation names the singular for one copy")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.quantity_and_confirmation_states_are_visually_distinct()
  local confirmed = status({ state = "toss_confirm", quantity = 2, quantityMax = 5, tossBase = "action" })
  confirmed.lowerMessage = { visibleText = "Toss 2 POTIONs?", fullText = "Toss 2 POTIONs?" }
  local snaps = snapshotImages({
    status({ state = "toss_quantity", quantity = 2, quantityMax = 5 }),
    confirmed,
  }, "horizontal")
  Assert.isFalse(sameImageSet(snaps[1], snaps[2]), "quantity and confirmation composite distinct generated screens")
end

function T.move_state_communicates_the_generated_move_prompt()
  for _, mode in ipairs({ "horizontal", "vertical", "interactive_only" }) do
    local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
    local content = text()
    local draw = BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifest(),
      promptManifest = promptManifest(),
      text = content,
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
    })
    local cells = {}
    for index = 1, 6 do
      cells[index] = slot("ITEM_" .. index, 1)
    end
    local record =
      status({ state = "move_select", visibleStart = 0, visibleSlots = cells, moveTarget = 1, moveOrigin = 0 })
    record.selected = slot("POTION", 5)
    record.lowerMessage = { visibleText = "Move POTION.", fullText = "Move POTION." }
    admitted(draw, record, plan(mode ~= "interactive_only"), { icons = icons() })
    local joined = joinedText(content)
    Assert.isTrue(joined:find("Move POTION.", 1, true) ~= nil, "the move prompt names the item in " .. mode)
    Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced in " .. mode)
    draw:release()
  end
end

function T.toss_states_communicate_their_prompts_in_every_topology()
  local cases = {
    { state = "toss_quantity", quantity = 2, expected = "TRASH" },
    { state = "toss_confirm", quantity = 2, expected = "Toss 2 POTIONs?", tossBase = "action" },
  }
  for _, case in ipairs(cases) do
    for _, mode in ipairs({ "horizontal", "vertical", "interactive_only" }) do
      local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
      local content = text()
      local draw = BagRenderer.new({
        cacheFs = seedCache(),
        manifest = manifest(),
        promptManifest = promptManifest(),
        text = content,
        graphics = graphics,
        heroRenderer = heroSpy(nil),
        imagePool = SharedImagePoolFake.new(),
      })
      local record = status({ state = case.state, quantity = case.quantity, quantityMax = 5, tossBase = case.tossBase })
      if case.state == "toss_confirm" then
        record.lowerMessage = { visibleText = case.expected, fullText = case.expected }
      end
      admitted(draw, record, plan(mode ~= "interactive_only"), { icons = icons() })
      local joined = joinedText(content)
      Assert.isTrue(joined:find(case.expected, 1, true) ~= nil, case.state .. " formats its prompt in " .. mode)
      Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced in " .. mode)
      draw:release()
    end
  end
end

function T.move_highlight_marks_the_target_across_a_page_boundary()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local cells = {}
  for index = 1, 6 do
    cells[index] = slot("ITEM_" .. index, 1)
  end
  local record =
    status({ state = "move_select", visibleStart = 2, visibleSlots = cells, moveTarget = 7, moveOrigin = 7 })
  admitted(draw, record, plan(true), { icons = icons() })
  local highlight = false
  for _, rectangle in ipairs(graphics.rectangles) do
    if rectangle.mode == "line" and rectangle.x == 160 and rectangle.y == 120 then
      highlight = rectangle.w == 88 and rectangle.h == 32
    end
  end
  Assert.isFalse(highlight, "the target cell no longer uses a primitive highlight")
  Assert.equal(#graphics.rectangles, 0, "move selection uses the generated focus visual")
  local itemFocus = manifested.interactive.focus.items
  local targetX, targetY = focusOrigin(itemFocus, itemFocus.targets[6])
  Assert.isTrue(staticDrawnAt(graphics, targetX, targetY), "the move target carries the item focus visual")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

local function textInRect(content, needle, rect)
  for _, entry in ipairs(content.printed) do
    if
      entry.text == needle
      and entry.x >= rect.x
      and entry.x <= rect.x + rect.width
      and entry.y >= rect.y
      and entry.y <= rect.y + rect.height
    then
      return true
    end
  end
  return false
end

function T.nested_states_label_their_responsive_buttons()
  local actionSlots = manifest().interactive.overlays.actionMenu.slots
  local function drawFor(state, manifestRecord)
    local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
    local content = text()
    local manifested = manifestRecord or manifest()
    local draw = BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifested,
      promptManifest = promptManifest(),
      text = content,
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
      window = windowSpy(),
      frameIndex = 3,
    })
    local record = status({ state = state, quantity = 2, quantityMax = 5, moveTarget = 1, moveOrigin = 0 })
    if state == "toss_confirm" then
      record.tossBase = "action"
      record.lowerMessage = { visibleText = "Toss 2 POTIONs?", fullText = "Toss 2 POTIONs?" }
    elseif state == "move_select" then
      record.lowerMessage = { visibleText = "Move POTION.", fullText = "Move POTION." }
    end
    admitted(draw, record, plan(true), {
      icons = icons(),
    })
    draw:release()
    return graphics, content
  end
  local graphics, content = drawFor("toss_quantity")
  Assert.isFalse(printedText(content, "-"), "the quantity state has no textual decrement button")
  Assert.isFalse(printedText(content, "+"), "the quantity state has no textual increment button")
  Assert.isFalse(printedText(content, "YES"), "the quantity state has no textual confirm button")
  Assert.equal(#graphics.rectangles, 0, "nested states never fall back to primitive outlines")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  local confirmGraphics, confirmContent = drawFor("toss_confirm")
  Assert.isFalse(
    textInRect(confirmContent, "YES", actionSlots[3].textRect),
    "the toss confirmation never labels a Bag action slot"
  )
  Assert.equal(#confirmGraphics.rectangles, 0, "the confirmation state never falls back to primitive outlines")
  local moveGraphics, moveContent = drawFor("move_select")
  Assert.isFalse(
    textInRect(moveContent, "YES", actionSlots[3].textRect),
    "move selection carries no invented confirm button"
  )
  Assert.isTrue(
    joinedText(moveContent):find("Move POTION.", 1, true) ~= nil,
    "move selection names the moved item in its lower message"
  )
  Assert.equal(#moveGraphics.rectangles, 0, "move selection never falls back to primitive outlines")
  -- The visible YES label and the pointer confirmation target must agree:
  -- a point inside the slot-3 region where YES renders resolves through
  -- the same generated action-slot record the renderer draws.
  local sharedManifest = manifest()
  local _, sharedContent = drawFor("toss_confirm", sharedManifest)
  local sharedSlot = sharedManifest.interactive.overlays.actionMenu.slots[3]
  Assert.isFalse(
    textInRect(sharedContent, "YES", sharedSlot.textRect),
    "the confirmation state labels no Bag action slot in the shared manifest"
  )
  local pointX = sharedSlot.textRect.x + sharedSlot.textRect.width / 2
  local pointY = sharedSlot.textRect.y + sharedSlot.textRect.height / 2
  local layout = BagLayout.resolve({ manifest = sharedManifest, heroVisible = true })
  Assert.isNil(
    layout.hitTest(pointX, pointY, { state = "toss_confirm" }),
    "the retired slot region resolves no confirmation target"
  )
end

function T.release_returns_every_borrowed_lease_exactly_once()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local pool, inner = observingPool({})
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = pool,
  })
  admitted(draw, status(), plan(true), { icons = icons() })
  Assert.isTrue(inner:stats().outstandingLeases > 0, "the ready state holds borrowed leases")
  draw:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "release returns every borrowed handle exactly once")
  for _, image in ipairs(graphics.images) do
    Assert.equal(image.releaseCount, 1, "every owned prompt image releases exactly once")
  end
  draw:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "a second release stays a safe no-op")
  for _, image in ipairs(graphics.images) do
    Assert.equal(image.releaseCount, 1, "owned prompt images still release exactly once")
  end
end

local function heroPresentation(overrides)
  local record = status(overrides)
  record.hero = heroStatusRecord()
  return record
end
local function rendererWithHero(graphics, order)
  local spy = heroSpy(order)
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = spy,
    imagePool = SharedImagePoolFake.new(),
  })
  return draw, spy
end

function T.construction_requires_the_borrowed_hero_model_renderer()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  Assert.throws(function()
    BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifest(),
      promptManifest = promptManifest(),
      text = text(),
      graphics = graphics,
      imagePool = SharedImagePoolFake.new(),
    })
  end, "the pane composer borrows its hero model renderer")
end

function T.hero_pane_delegates_the_model_draw_between_background_and_foreground()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local order = {}
  local originalDraw = graphics.draw
  graphics.draw = function(...)
    order[#order + 1] = "image"
    return originalDraw(...)
  end
  local draw, spy = rendererWithHero(graphics, order)
  local presentation = heroPresentation()
  local resolved = plan(true)
  admitted(draw, presentation, resolved, { icons = icons() })
  Assert.equal(#spy.draws, 1, "the hero pane delegates exactly one model draw")
  Assert.equal(spy.draws[1].gender, "male", "the model draw follows the presentation gender")
  Assert.equal(spy.draws[1].status.frame, 3, "the model draw follows the semantic frame")
  local heroPlacement
  for _, pane in ipairs(resolved.panes) do
    if not pane.interactive then
      heroPlacement = pane.placement
    end
  end
  Assert.isTrue(spy.draws[1].placement == heroPlacement, "the model draw uses the hero placement")
  local heroAt = nil
  for index, entry in ipairs(order) do
    if entry == "hero" then
      heroAt = index
    end
  end
  Assert.notNil(heroAt, "the model draw composes between pane surfaces")
  Assert.isTrue(heroAt > 1, "the gender background composes beneath the model")
  Assert.isTrue(heroAt < #order, "the description foreground composes above the model")
  Assert.equal(presentation.hero.frame, 3, "the delegation never advances the semantic frame")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.single_pane_mode_never_delegates_the_model_draw()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw, spy = rendererWithHero(graphics, nil)
  admitted(draw, heroPresentation(), plan(false), { icons = icons() })
  Assert.equal(#spy.draws, 0, "the single-pane mode draws no hero model")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.release_never_releases_the_borrowed_hero_model_renderer()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw, spy = rendererWithHero(graphics, nil)
  draw:release()
  draw:release()
  Assert.equal(spy.releaseCount, 0, "the borrowed collaborator stays owned by its composer")
  for _, image in ipairs(graphics.images) do
    Assert.equal(image.releaseCount, 1, "the pane renderer still frees exactly its own images")
  end
end

function T.unknown_registration_slot_is_a_composition_error()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status()
  record.visibleSlots[1].registrationSlot = 3
  Assert.throws(function()
    admitted(draw, record, plan(true), { icons = icons() })
  end, "a registration slot outside 1, 2, or nil fails instead of borrowing a marker")
  draw:release()
end

-- A demand install failure releases its staged leases and keeps the
-- installed state drawable: the replacement never publishes partially.
function T.demand_install_failure_releases_staged_leases_and_keeps_the_installed_state()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local inner = SharedImagePoolFake.new()
  local acquired = 0
  local failAfter = nil
  local pool = {}
  function pool:request(path, sampler, priority)
    return inner:request(path, sampler, priority)
  end
  function pool:poll(token)
    return inner:poll(token)
  end
  function pool:acquire(token)
    acquired = acquired + 1
    if failAfter ~= nil and acquired > failAfter then
      error("injected lease install failure")
    end
    return inner:acquire(token)
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  function pool:cancel(token)
    return inner:cancel(token)
  end
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = pool,
  })
  local browse = status()
  Assert.isTrue(pumpReady(draw, browse), "the live demand resolves before the failure probe")
  local held = inner:stats().outstandingLeases
  Assert.isTrue(held > 0, "the live demand holds its installed leases")
  admitted(draw, browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the live demand draws before the failure probe")
  acquired = 0
  failAfter = 1
  local switched = status({ pocket = "items", tabFocusPocket = "items" })
  -- The replacement keeps failing while its leases stage: preparation
  -- reports the named cause, keeps the installed leases, and publishes
  -- nothing, so the failed replacement paints nothing on its own.
  local err = nil
  for _ = 1, 20 do
    local ok, result = pcall(function()
      return draw:prepare(switched)
    end)
    if not ok then
      err = result
      break
    end
    Assert.isFalse(result, "a failing install never reports ready")
  end
  Assert.notNil(err, "a failed install surfaces its cause from the preparation phase")
  Assert.isTrue(
    tostring(err):find("injected lease install failure", 1, true) ~= nil,
    "the install failure surfaces unwrapped"
  )
  Assert.equal(
    inner:stats().outstandingLeases,
    held,
    "the failed install returns its staged leases and keeps the installed state"
  )
  clearDraws(graphics)
  draw:draw(switched, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "the failed replacement paints nothing")
  Assert.equal(graphics.pushDepth(), 0, "the refused replacement leaves the transform stack balanced")
  clearDraws(graphics)
  admitted(draw, browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the installed state stays drawable after the failed replacement")
  draw:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "release returns every borrowed handle")
end

function T.registration_markers_follow_live_service_slot_identities()
  local BagCursor = require("libs.hgss.src.items.BagCursor")
  local BagModel = require("libs.hgss.src.ui.BagModel")
  local HgssBagService = require("libs.hgss.src.items.HgssBagService")
  local ItemCatalog = require("libs.items.src.ItemCatalog")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local root = ItemFixture.buildAssetRoot()
  root.items.ITEM_5.selectable = true
  local catalog = ItemCatalog.new(root)
  local bag = HgssBagService.new({ catalog = catalog })
  Assert.isTrue(bag:add("BICYCLE", 1))
  Assert.isTrue(bag:add("ITEM_5", 1))
  Assert.isTrue(bag:add("ITEM_23", 1), "setup stocks an unregistered key item in the same pocket")
  Assert.equal(bag:tryRegister("BICYCLE"), "slot1")
  Assert.equal(bag:tryRegister("ITEM_5"), "slot2")
  local cursor = BagCursor.new()
  cursor:setPocket("key_items")
  local view = BagModel.build(bag, cursor)
  local expectedByItem = {}
  for slotNumber, itemKey in ipairs(bag:registeredItems()) do
    expectedByItem[itemKey] = slotNumber
  end
  Assert.deepEqual(expectedByItem, { BICYCLE = 1, ITEM_5 = 2 }, "the live service orders two registrations")
  local cache = seedCache()
  cache:write("bag/registration-slot-1.png", "png-bytes")
  cache:write("bag/registration-slot-2.png", "png-bytes")
  local sizes = {}
  for _, size in ipairs(IMAGE_SIZES) do
    sizes[#sizes + 1] = size
  end
  sizes[#sizes + 1] = { 40, 16 }
  sizes[#sizes + 1] = { 40, 16 }
  local graphics = FakeGraphics({ imageSizes = sizes })
  local draw = BagRenderer.new({
    cacheFs = cache,
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({
    slots = view.slots,
    visibleSlots = view.visibleSlots,
    selected = view.selected,
    selectedAbsoluteIndex = view.selectedAbsoluteIndex,
    visibleStart = view.visibleStart,
    pocket = view.pocket,
  })
  admitted(draw, record, plan(true), { icons = icons() })
  local slots = manifest().interactive.itemSlots.slots
  local offset = manifest().interactive.itemSlots.registration.offset
  local function markerAt(x, y)
    local found = {}
    for _, entry in ipairs(graphics.draws) do
      if type(entry.image) == "table" and type(entry.quad) ~= "table" then
        if entry.x == x and entry.y == y then
          found[#found + 1] = entry.image
        end
      end
    end
    return found
  end
  local firstRect = slots[1].rect
  local secondRect = slots[2].rect
  local thirdRect = slots[3].rect
  local firstMarks = markerAt(firstRect.x + offset.x, firstRect.y + offset.y)
  local secondMarks = markerAt(secondRect.x + offset.x, secondRect.y + offset.y)
  local thirdMarks = markerAt(thirdRect.x + offset.x, thirdRect.y + offset.y)
  Assert.equal(#firstMarks, 1, "the first registration draws its marker in its own cell")
  Assert.equal(#secondMarks, 1, "the second registration draws its marker in its own cell")
  Assert.isTrue(firstMarks[1] ~= secondMarks[1], "the two slots stay visually distinct")
  Assert.equal(#thirdMarks, 0, "an unregistered occupied cell draws no marker")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- Palette-aware text double: records plain and palette-driven calls
-- separately and carries a 16-entry field font palette with distinct colors
-- in every audited slot.
local function paletteText()
  local printed = {}
  local paletted = {}
  local palette = {}
  for index = 1, 16 do
    palette[index] = { r = (index * 37) % 256, g = (index * 91) % 256, b = (index * 53) % 256 }
  end
  local fake = {
    printed = printed,
    paletted = paletted,
    fontDef = { palette = palette },
  }
  function fake:drawText(content, x, y)
    printed[#printed + 1] = { text = content, x = x, y = y }
  end
  function fake:drawTextWithPalette(content, x, y, paletteRecord)
    paletted[#paletted + 1] = { text = content, x = x, y = y, palette = paletteRecord }
  end
  function fake:textWidth(content)
    return #content * 8
  end
  function fake:windowBackgroundColor()
    local slot = palette[16]
    local function unit(component)
      if component > 1 then
        return component / 255
      end
      return component
    end
    return { unit(slot.r), unit(slot.g), unit(slot.b), 1 }
  end
  return fake
end

-- Expected palette record for zero-based field font slots, following the
-- existing renderer convention of byte-valued colors with a transparent
-- background role so generated pixels stay visible beneath glyph masks.
local function paletteRecord(content, foregroundSlot, shadowSlot)
  local entries = content.fontDef.palette
  local function byte(entry)
    return { r = entry.r, g = entry.g, b = entry.b }
  end
  local background = byte(entries[1])
  background.a = 0
  return {
    foreground = byte(entries[foregroundSlot + 1]),
    shadow = byte(entries[shadowSlot + 1]),
    background = background,
  }
end

local function palettedAt(content, needle)
  for _, entry in ipairs(content.paletted) do
    if entry.text == needle then
      return entry
    end
  end
  return nil
end

local function composedRenderer(graphics, content, reads)
  local manifested = manifest()
  local cache = reads == nil and seedCache() or trackingCache(reads)
  return BagRenderer.new({
    cacheFs = cache,
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  }),
    manifested
end

local function singlePane()
  return {
    panes = {
      {
        id = "interaction",
        placement = {
          frame = { x = 0, y = 0, width = 256, height = 192 },
          origin = { x = 0, y = 0 },
          scale = 1,
          logicalWidth = 256,
          logicalHeight = 192,
          clipRect = { x = 0, y = 0, width = 256, height = 192 },
          pixelScale = 1,
          pixelRatio = 1,
          visibleLogicalRect = { x = 0, y = 0, width = 256, height = 192 },
          crop = { left = 0, right = 0, top = 0, bottom = 0 },
        },
        interactive = true,
      },
    },
    content = {
      heroVisible = false,
      descriptionFallback = { x = 0, y = 144, width = 256, height = 48 },
      descriptionTextRect = { x = 20, y = 144, width = 236, height = 48 },
      hitTest = function()
        return nil
      end,
    },
    inputKey = "bag",
    render = function(_, _, _) end,
    mapInput = function()
      return nil
    end,
    coverage = {},
    backgroundColor = { r = 0, g = 0, b = 0, a = 1 },
  }
end

function T.browse_selects_the_background_of_the_current_pocket()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw, manifested = composedRenderer(graphics, text(), nil)
  admitted(draw, status({ pocket = "items" }), singlePane(), { icons = icons() })
  local itemsBackground = assert(draw._images["background:browse:items:base"], "the items browse background resolves")
  Assert.isTrue(wasDrawn(graphics, itemsBackground), "the items pocket draws its own background")
  Assert.isNil(
    draw._images["background:browse:medicine:base"],
    "the one-step-ahead pocket warms as soft interest without installing"
  )
  for key in pairs(graphics.draws) do
    graphics.draws[key] = nil
  end
  admitted(draw, status({ pocket = "medicine" }), singlePane(), { icons = icons() })
  local medicineBackground =
    assert(draw._images["background:browse:medicine:base"], "the medicine browse background resolves")
  Assert.isTrue(itemsBackground ~= medicineBackground, "pocket variants are distinct bindings")
  Assert.isTrue(wasDrawn(graphics, medicineBackground), "the medicine pocket draws its own background")
  Assert.isFalse(wasDrawn(graphics, itemsBackground), "the medicine pocket never falls back to items")
  Assert.equal(manifested.interactive.backgrounds.browse.items.base.width, 256, "the pocket variant keeps pane size")
  draw:release()
end

function T.tabs_draw_at_source_anchors_with_focus_only_while_tabbed()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({ pocket = "balls", focus = "tabs" })
  record.selected = nil
  admitted(draw, record, singlePane(), { icons = icons() })
  -- Single-pane draws without selection: the browse base and its visible
  -- row patches, then the pocket strip, then the one tab focus visual.
  -- No item focus may appear. Assert relative order rather than an exact
  -- draw count so added background layers do not break the contract.
  local function drawIndex(image)
    for position, entry in ipairs(graphics.draws) do
      if type(entry.quad) ~= "table" and entry.image == image then
        return position
      end
    end
    return nil
  end
  local baseAt = assert(drawIndex(draw._images["background:browse:balls:base"]), "the browse base draws")
  local rowAt = assert(drawIndex(draw._images["browseRow:balls:0"]), "the visible row patch draws")
  local stripAt = assert(drawIndex(draw._images["strip:balls"]), "the pocket strip draws")
  local tabFocus = manifested.interactive.focus.tabs
  local focusOffset = tabFocus.visual.offset or { x = 0, y = 0 }
  local target = tabFocus.targets[3]
  local focusX, focusY = target.x + focusOffset.x, target.y + focusOffset.y
  local focusAt = nil
  for position, entry in ipairs(graphics.draws) do
    if type(entry.quad) ~= "table" and entry.x == focusX and entry.y == focusY then
      focusAt = focusAt or position
    end
  end
  Assert.notNil(focusAt, "the tab focus draws at its generated target")
  Assert.isTrue(baseAt < rowAt, "the row patch composites over the base")
  Assert.isTrue(rowAt < stripAt, "the pocket strip draws after the background layers")
  Assert.isTrue(stripAt < focusAt, "the foreground cursor draws after the pocket strip")
  local secondCell = nil
  for _, entry in ipairs(graphics.draws) do
    if type(entry.quad) ~= "table" and entry.image == draw._images["browseRow:balls:0"] then
      if entry.x == 130 and entry.y == 37 then
        secondCell = entry
      end
    end
  end
  Assert.notNil(secondCell, "the second cell draws the shared row art at its own rect")
  Assert.equal(#graphics.rectangles, 0, "tab selection never uses a primitive outline")
  for key in pairs(graphics.draws) do
    graphics.draws[key] = nil
  end
  local unfocused = status({ pocket = "balls", focus = "items" })
  unfocused.selected = nil
  admitted(draw, unfocused, singlePane(), { icons = icons() })
  Assert.isTrue(wasDrawn(graphics, draw._images["background:browse:balls:base"]), "item focus keeps the browse base")
  Assert.isTrue(wasDrawn(graphics, draw._images["strip:balls"]), "item focus keeps the active pocket strip")
  Assert.isFalse(staticDrawnAt(graphics, focusX, focusY), "the tab focus follows semantic focus, not pocket identity")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.item_rows_use_split_text_geometry_with_unchanged_icons()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = paletteText()
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status({ pocket = "items" }), singlePane(), { icons = icons() })
  local first = manifested.interactive.itemSlots.slots[1]
  local iconDraw = nil
  for _, entry in ipairs(graphics.draws) do
    if type(entry.quad) == "table" and entry.quad.key == "POTION" then
      iconDraw = entry
    end
  end
  local icon = assert(iconDraw, "the occupied cell draws its icon")
  Assert.equal(icon.x, first.iconCenter.x - 16, "the icon stays centered at its source center")
  Assert.equal(icon.y, first.iconCenter.y - 16, "the icon keeps its vertical source center")
  local name = assert(palettedAt(content, "POTION"), "the item name prints through the palette path")
  Assert.equal(name.x, first.textRect.x + 0, "the name starts at the text window origin")
  Assert.equal(name.y, first.textRect.y + 0, "the name keeps the text window top")
  local quantity = assert(palettedAt(content, "x5"), "the quantity prints through the palette path")
  Assert.equal(quantity.x, first.textRect.x + 48, "the quantity uses its explicit anchor")
  Assert.equal(quantity.y, first.textRect.y + 16, "the quantity keeps its explicit vertical anchor")
  Assert.isTrue(first.rect.x + 38 ~= name.x, "the full control rect never contributes a text offset")
  local itemFocus = manifested.interactive.focus.items
  Assert.isTrue(
    icon.x ~= itemFocus.targets[1].x - 16 or icon.y ~= itemFocus.targets[1].y - 16,
    "the icon anchor never doubles as the movable focus target"
  )
  draw:release()
end

function T.item_focus_draws_the_generated_visual_at_the_visible_target()
  local requested = {}
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = paletteText(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = observingPool(requested),
  })
  -- The selection sits two pages in: absolute index 4 with window start 3
  -- must resolve to the second visible target, not the second slot rect.
  local cells = {}
  for index = 1, 6 do
    cells[index] = slot("ITEM_" .. index, 1)
  end
  admitted(
    draw,
    status({
      pocket = "items",
      focus = "items",
      selectedAbsoluteIndex = 4,
      focusedAbsoluteIndex = 4,
      focusedVisibleIndex = 1,
      visibleStart = 3,
      visibleSlots = cells,
    }),
    plan(true),
    { icons = icons() }
  )
  Assert.equal(#readPathsContaining(requested, "focus"), 4, "one status enrolls every generated focus visual")
  local itemFocus = manifested.interactive.focus.items
  local focusX, focusY = focusOrigin(itemFocus, itemFocus.targets[2])
  Assert.isTrue(staticDrawnAt(graphics, focusX, focusY), "item focus lands on the visible window target")
  for index, target in ipairs(itemFocus.targets) do
    if index ~= 2 then
      local otherX, otherY = focusOrigin(itemFocus, target)
      Assert.isFalse(staticDrawnAt(graphics, otherX, otherY), "no stale focus remains at target " .. index)
    end
  end
  local firstRect = manifested.interactive.itemSlots.slots[1].rect
  Assert.isFalse(
    staticDrawnAt(graphics, firstRect.x + 1, firstRect.y + 1),
    "focus never insets around the full item control rect"
  )
  Assert.equal(#graphics.rectangles, 0, "item focus emits no primitive outline")
  local drawsBefore = #graphics.draws
  draw:release()
  for _, image in ipairs(graphics.images) do
    Assert.equal(image.releaseCount, 1, "every owned image releases exactly once")
  end
  draw:release()
  for _, image in ipairs(graphics.images) do
    Assert.equal(image.releaseCount, 1, "a second release stays a safe no-op")
  end
  Assert.equal(#graphics.draws, drawsBefore, "release draws nothing further")
end

function T.visible_strings_use_source_palette_roles()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = paletteText()
  local draw = composedRenderer(graphics, content, nil)
  admitted(draw, status({ pocket = "items" }), singlePane(), { icons = icons() })
  Assert.equal(#content.printed, 0, "no audited string falls back to plain glyph output")
  local name = assert(palettedAt(content, "POTION"), "the item name prints through the palette path")
  Assert.deepEqual(name.palette, paletteRecord(content, 1, 2), "item names use the list roles")
  local quantity = assert(palettedAt(content, "x5"), "the quantity prints through the palette path")
  Assert.deepEqual(quantity.palette, paletteRecord(content, 1, 2), "quantities use the list roles")
  local page = assert(palettedAt(content, "1/1"), "the page indicator prints through the palette path")
  Assert.deepEqual(page.palette, paletteRecord(content, 15, 1), "the page indicator uses its source roles")
  local description =
    assert(palettedAt(content, "POTION description"), "the description prints through the palette path")
  Assert.deepEqual(description.palette, paletteRecord(content, 15, 14), "descriptions use the window roles")
  local cancel = assert(palettedAt(content, "BACK OUT"), "Cancel prints through the palette path")
  Assert.deepEqual(cancel.palette, paletteRecord(content, 15, 14), "Cancel uses the window roles")
  Assert.equal(description.palette.background.a, 0, "glyph backgrounds stay transparent over source pixels")
  draw:release()
end

function T.cancel_uses_background_chrome_and_its_text_window()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = paletteText()
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status({ pocket = "items" }), plan(true), { icons = icons() })
  Assert.equal(#graphics.rectangles, 0, "unfocused Cancel emits no primitive chrome")
  local cancelFocus = manifested.interactive.focus.cancel
  local unfocusedX, unfocusedY = focusOrigin(cancelFocus)
  Assert.isFalse(staticDrawnAt(graphics, unfocusedX, unfocusedY), "unfocused Cancel draws no focus visual")
  for key in pairs(graphics.draws) do
    graphics.draws[key] = nil
  end
  admitted(draw, status({ pocket = "items", focus = "cancel" }), plan(true), { icons = icons() })
  Assert.isTrue(staticDrawnAt(graphics, unfocusedX, unfocusedY), "Cancel focus lands on its generated target")
  Assert.equal(#graphics.rectangles, 0, "focused Cancel emits no primitive outline")
  local cancel = manifested.interactive.cancel
  local label = assert(palettedAt(content, "BACK OUT"), "Cancel prints through the palette path")
  local width = content:textWidth("BACK OUT")
  Assert.equal(
    label.x,
    cancel.labelRect.x + (cancel.labelRect.width - width) / 2,
    "the Cancel label centers inside its source label area"
  )
  Assert.equal(label.y, cancel.labelRect.y, "the Cancel label keeps the source text-window top")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- Six visible cells with a contiguous occupied prefix of the given length;
-- retail Bag rows never interleave empty cells between occupied ones.
local function occupiedCells(count)
  local cells = {}
  for index = 1, 6 do
    if index <= count then
      cells[index] = slot("ITEM_" .. index, 1)
    else
      cells[index] = { empty = true, visibleIndex = index - 1 }
    end
  end
  return cells
end

function T.browse_background_layers_base_and_visible_row_patches()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  for _, count in ipairs({ 0, 1, 2, 3, 4, 5, 6 }) do
    for key in pairs(graphics.draws) do
      graphics.draws[key] = nil
    end
    local record = status({ pocket = "items", visibleSlots = occupiedCells(count) })
    if count == 0 then
      record.selected = nil
    else
      record.selected = record.visibleSlots[1]
    end
    admitted(draw, record, plan(true), { icons = icons() })
    local base = assert(draw._images["background:browse:items:base"], "the count " .. count .. " base is bound")
    Assert.isTrue(wasDrawn(graphics, base), "the visible count " .. count .. " draws its pocket base")
    for row = 0, 2 do
      local patch = draw._images["browseRow:items:" .. row]
      if count > row * 2 then
        Assert.notNil(patch, "the visible count " .. count .. " binds row " .. row)
        Assert.isTrue(wasDrawn(graphics, patch), "the visible count " .. count .. " draws row " .. row)
      else
        Assert.isTrue(
          patch == nil or not wasDrawn(graphics, patch),
          "the visible count " .. count .. " never draws row " .. row
        )
      end
    end
  end
  local mixed = occupiedCells(3)
  mixed[2] = { empty = true, visibleIndex = 1 }
  mixed[3] = slot("ITEM_3", 1)
  Assert.throws(function()
    admitted(draw, status({ pocket = "items", visibleSlots = mixed }), plan(true), { icons = icons() })
  end, "a non-contiguous visible window fails instead of guessing a count")
  local leadingGap = occupiedCells(0)
  leadingGap[2] = slot("ITEM_2", 1)
  Assert.throws(function()
    admitted(draw, status({ pocket = "items", visibleSlots = leadingGap }), plan(true), { icons = icons() })
  end, "an empty first cell with occupied cells behind it fails instead of guessing a count")
  Assert.equal(#graphics.rectangles, 0, "count chrome never falls back to primitive outlines")
  draw:release()
end

function T.tab_focus_draws_after_the_selected_strip()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({ pocket = "balls", focus = "tabs" })
  record.selected = nil
  admitted(draw, record, singlePane(), { icons = icons() })
  local function drawIndex(image)
    for position, entry in ipairs(graphics.draws) do
      if entry.image == image then
        return position
      end
    end
    return nil
  end
  local focusAt = assert(drawIndex(draw._images["focus:tabs"]), "the tab focus draws while tabs are focused")
  local stripAt = assert(drawIndex(draw._images["strip:balls"]), "the pocket strip draws while tabs are focused")
  Assert.isTrue(stripAt < focusAt, "the foreground cursor draws after the pocket strip")
  Assert.equal(#graphics.rectangles, 0, "tab focus never falls back to primitive outlines")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.cancel_label_centers_inside_its_source_label_area()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = paletteText()
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status({ pocket = "items" }), plan(true), { icons = icons() })
  local label = assert(palettedAt(content, "BACK OUT"), "Cancel prints through the palette path")
  local width = content:textWidth("BACK OUT")
  local area = manifested.interactive.cancel.labelRect
  Assert.equal(label.x, area.x + (area.width - width) / 2, "the Cancel label centers inside its source label area")
  Assert.equal(label.y, area.y, "the Cancel label keeps the source text-window top")
  Assert.deepEqual(label.palette, paletteRecord(content, 15, 14), "Cancel uses the description window roles")
  Assert.equal(#graphics.rectangles, 0, "Cancel emits no primitive button face")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.normal_tab_draws_match_with_and_without_focus()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local function stripDraws(focus)
    for key in pairs(graphics.draws) do
      graphics.draws[key] = nil
    end
    local record = status({ pocket = "balls", focus = focus })
    record.selected = nil
    admitted(draw, record, singlePane(), { icons = icons() })
    local found = {}
    for _, entry in ipairs(graphics.draws) do
      if entry.image == draw._images["strip:balls"] then
        found[#found + 1] = { quad = entry.quad, x = entry.x }
      end
    end
    return found
  end
  local focused = stripDraws("tabs")
  local unfocused = stripDraws("items")
  Assert.equal(#focused, 1, "the focused render draws the pocket strip once")
  Assert.equal(#unfocused, 1, "the unfocused render draws the pocket strip once")
  Assert.equal(focused[1].quad, unfocused[1].quad, "the pocket strip keeps its draw position")
  Assert.equal(focused[1].x, unfocused[1].x, "the pocket strip keeps its draw height")
  Assert.equal(#graphics.rectangles, 0, "tab focus never falls back to primitive outlines")
  draw:release()
end

function T.cancel_focus_draws_after_the_normal_tab_row()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status({ pocket = "items", focus = "cancel" }), singlePane(), { icons = icons() })
  local function drawIndex(image)
    for position, entry in ipairs(graphics.draws) do
      if entry.image == image then
        return position
      end
    end
    return nil
  end
  local cancelAt = assert(drawIndex(draw._images["focus:cancel"]), "Cancel focus draws while cancel is focused")
  local stripAt = assert(drawIndex(draw._images["strip:items"]), "the pocket strip draws while cancel is focused")
  Assert.isTrue(stripAt < cancelAt, "Cancel focus stays above the pocket strip")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

local STRIP_POCKETS = { "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }

local function stripManifest()
  local manifested = manifest()
  local strips = {}
  for _, pocket in ipairs(STRIP_POCKETS) do
    strips[pocket] = { image = "bag/strip-" .. pocket .. ".png", width = 256, height = 32 }
  end
  manifested.interactive.pocketTabs = { rects = manifested.interactive.pocketTabs.rects, strips = strips }
  return manifested
end

local function seedStripCache()
  local cache = seedCache()
  for _, pocket in ipairs(STRIP_POCKETS) do
    cache:write("bag/strip-" .. pocket .. ".png", "png-bytes")
  end
  return cache
end

local function drawCount(graphics, image)
  local count = 0
  for _, entry in ipairs(graphics.draws) do
    if entry.image == image then
      count = count + 1
    end
  end
  return count
end

function T.browse_draws_the_committed_strip_before_tab_focus()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local requested = {}
  local manifested = stripManifest()
  local draw = BagRenderer.new({
    cacheFs = seedStripCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = observingPool(requested),
  })
  -- Every pocket strip enrolls on its own demand: draw each pocket once
  -- and collect the enrolled strip set across all demands.
  for _, pocket in ipairs(STRIP_POCKETS) do
    local record = status({ pocket = pocket, focus = "items" })
    record.selected = nil
    admitted(draw, record, singlePane(), { icons = icons() })
    for key in pairs(graphics.draws) do
      graphics.draws[key] = nil
    end
  end
  local stripRequests = {}
  for _, path in ipairs(readPathsContaining(requested, "strip-")) do
    stripRequests[path] = true
  end
  local expectedStrips = {}
  for _, pocket in ipairs(STRIP_POCKETS) do
    expectedStrips["bag/strip-" .. pocket .. ".png"] = true
  end
  Assert.deepEqual(stripRequests, expectedStrips, "every pocket strip enrolls on its own demand")
  Assert.equal(#readPathsContaining(requested, "tab-normal-"), 0, "no retired per-tab normal visual is ever enrolled")
  local function drawIndex(image)
    for position, entry in ipairs(graphics.draws) do
      if entry.image == image then
        return position
      end
    end
    return nil
  end
  local unfocused = status({ pocket = "balls", focus = "items" })
  unfocused.selected = nil
  admitted(draw, unfocused, singlePane(), { icons = icons() })
  local ballsStrip = assert(draw._images["strip:balls"], "the balls strip is bound")
  Assert.equal(drawCount(graphics, ballsStrip), 1, "the current pocket strip draws exactly once per frame")
  Assert.isNil(drawIndex(draw._images["focus:tabs"]), "item focus draws no tab focus visual")
  for _, pocket in ipairs(STRIP_POCKETS) do
    if pocket ~= "balls" then
      Assert.isNil(drawIndex(draw._images["strip:" .. pocket]), "the unfocused pocket strip never draws")
    end
  end
  for key in pairs(graphics.draws) do
    graphics.draws[key] = nil
  end
  local focused = status({ pocket = "balls", focus = "tabs" })
  focused.selected = nil
  admitted(draw, focused, singlePane(), { icons = icons() })
  local focusAt = assert(drawIndex(draw._images["focus:tabs"]), "the tab focus draws while tabs are focused")
  local stripAt = assert(drawIndex(ballsStrip), "the current pocket strip draws while tabs are focused")
  Assert.isTrue(stripAt < focusAt, "the foreground cursor draws after the pocket strip")
  Assert.equal(drawCount(graphics, ballsStrip), 1, "the focused frame still draws the strip exactly once")
  for key in pairs(graphics.draws) do
    graphics.draws[key] = nil
  end
  local switched = status({ pocket = "medicine", focus = "items" })
  switched.selected = nil
  admitted(draw, switched, singlePane(), { icons = icons() })
  local medicineStrip = assert(draw._images["strip:medicine"], "the medicine strip is bound")
  Assert.equal(drawCount(graphics, medicineStrip), 1, "the switched pocket draws its own strip")
  Assert.isNil(drawIndex(ballsStrip), "the switched pocket never borrows the previous strip")
  Assert.equal(#graphics.rectangles, 0, "strip composition never falls back to primitive outlines")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
  for _, image in ipairs(graphics.images) do
    Assert.equal(image.releaseCount, 1, "every owned image releases exactly once")
  end
end

function T.tabbed_strip_and_focus_resolve_from_separate_pockets()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({ pocket = "balls", focus = "tabs", tabFocusPocket = "medicine" })
  admitted(draw, record, singlePane(), { icons = icons() })
  local ballsStrip = assert(draw._images["strip:balls"], "the committed pocket strip is bound")
  Assert.isTrue(wasDrawn(graphics, ballsStrip), "the committed pocket draws its own strip")
  for _, pocket in ipairs({ "items", "medicine", "tmhm", "berries", "mail", "battle_items", "key_items" }) do
    Assert.isFalse(
      wasDrawn(graphics, draw._images["strip:" .. pocket]),
      "the committed strip never borrows the " .. pocket .. " strip"
    )
  end
  local tabFocus = manifested.interactive.focus.tabs
  local offset = tabFocus.visual.offset or { x = 0, y = 0 }
  local medicineTarget = assert(tabFocus.targets[2], "the candidate resolves its generated target")
  local ballsTarget = assert(tabFocus.targets[3], "the committed pocket resolves its generated target")
  local medicineX, medicineY = medicineTarget.x + offset.x, medicineTarget.y + offset.y
  local ballsX, ballsY = ballsTarget.x + offset.x, ballsTarget.y + offset.y
  Assert.isTrue(staticDrawnAt(graphics, medicineX, medicineY), "the tab focus follows the candidate target")
  Assert.isFalse(staticDrawnAt(graphics, ballsX, ballsY), "the tab focus never aliases the committed pocket")
  local function drawIndex(image)
    for position, entry in ipairs(graphics.draws) do
      if entry.image == image then
        return position
      end
    end
    return nil
  end
  local stripAt = assert(drawIndex(ballsStrip), "the committed strip draws while tabs are focused")
  local focusAt = assert(drawIndex(draw._images["focus:tabs"]), "the tab focus draws while tabs are focused")
  Assert.isTrue(stripAt < focusAt, "the foreground cursor draws after the pocket strip")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

function T.empty_focused_cell_draws_the_normal_item_focus_visual()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = renderer(graphics)
  local manifested = manifest()
  local cells = { slot("POTION", 5) }
  for index = 2, 6 do
    cells[index] = { empty = true, visibleIndex = index - 1 }
  end
  local presentation = status({
    pocket = "balls",
    slots = { slot("POTION", 5) },
    visibleSlots = cells,
    visibleStart = 0,
  })
  presentation.selected = nil
  presentation.selectedAbsoluteIndex = nil
  presentation.focusedAbsoluteIndex = 1
  presentation.focusedVisibleIndex = 1
  admitted(draw, presentation, plan(true), { icons = icons() })
  local itemFocus = manifested.interactive.focus.items
  local focusX, focusY = focusOrigin(itemFocus, itemFocus.targets[2])
  Assert.isTrue(staticDrawnAt(graphics, focusX, focusY), "an empty focused cell draws the normal focus visual")
  for index, target in ipairs(itemFocus.targets) do
    if index ~= 2 then
      local otherX, otherY = focusOrigin(itemFocus, target)
      Assert.isFalse(staticDrawnAt(graphics, otherX, otherY), "no stale focus remains at target " .. index)
    end
  end
  Assert.equal(#graphics.rectangles, 0, "empty focus emits no primitive outline")
  draw:release()
end

function T.empty_pocket_focus_draws_on_the_first_cell_without_icons()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = renderer(graphics)
  local manifested = manifest()
  local cells = {}
  for index = 1, 6 do
    cells[index] = { empty = true, visibleIndex = index - 1 }
  end
  local presentation = status({ pocket = "items", slots = {}, visibleSlots = cells, visibleStart = 0 })
  presentation.selected = nil
  presentation.selectedAbsoluteIndex = nil
  presentation.focusedAbsoluteIndex = 0
  presentation.focusedVisibleIndex = 0
  admitted(draw, presentation, plan(true), { icons = icons() })
  local itemFocus = manifested.interactive.focus.items
  local focusX, focusY = focusOrigin(itemFocus, itemFocus.targets[1])
  Assert.isTrue(staticDrawnAt(graphics, focusX, focusY), "the first empty cell draws the normal focus visual")
  draw:release()
end

-- Compact lower-only browsing shows the selected description through the
-- source Bag description frame and the generated fallback text rectangle,
-- with room for three 16 px lines. No invented fill/border may replace
-- the source art.
local function compactPlan(manifested)
  local fallback =
    assert(manifested.interactive.overlays.descriptionFallback, "the compact plan needs its generated fallback")
  local frame = assert(fallback.frame, "the compact plan needs its fallback frame")
  local textRect = assert(fallback.textRect, "the compact plan needs its fallback text rectangle")
  return {
    panes = {
      {
        id = "interaction",
        placement = placement(),
        interactive = true,
      },
    },
    content = {
      heroVisible = false,
      descriptionFallback = { x = frame.x, y = frame.y, width = frame.width, height = frame.height },
      descriptionTextRect = { x = textRect.x, y = textRect.y, width = textRect.width, height = textRect.height },
      hitTest = function()
        return nil
      end,
    },
    inputKey = "bag",
    render = function(_, _, _) end,
    mapInput = function()
      return nil
    end,
    coverage = {},
    backgroundColor = { r = 0, g = 0, b = 0, a = 1 },
  }
end

local function threeLineSelection()
  local selected = slot("POTION", 5)
  selected.description = "first line\nsecond line\nthird line"
  return selected
end

function T.compact_browsing_description_uses_source_frame_and_three_lines()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = paletteText()
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local selected = threeLineSelection()
  local record = status({ state = "browsing", focus = "items", selected = selected })
  admitted(draw, record, compactPlan(manifested), { icons = icons() })
  local frame = assert(draw._images["descriptionFrame"], "the source description frame is bound")
  Assert.isTrue(wasDrawn(graphics, frame), "the compact description draws the source frame visual")
  Assert.equal(#graphics.rectangles, 0, "the compact description never invents a fill/border rectangle")
  local textRect = manifested.interactive.overlays.descriptionFallback.textRect
  local first = assert(palettedAt(content, "first line"), "the first description line prints")
  local second = assert(palettedAt(content, "second line"), "the second description line prints")
  local third = assert(palettedAt(content, "third line"), "the third description line keeps its 16 px row")
  Assert.equal(first.x, textRect.x, "the first line starts at the generated text rectangle")
  Assert.equal(first.y, textRect.y, "the first line keeps the generated text top")
  Assert.equal(second.x, textRect.x, "the second line starts at the generated text rectangle")
  Assert.equal(second.y, textRect.y + 16, "the second line keeps its 16 px row")
  Assert.equal(third.x, textRect.x, "the third line starts at the generated text rectangle")
  Assert.equal(third.y, textRect.y + 32, "the third line keeps its 16 px row")
  Assert.deepEqual(third.palette, paletteRecord(content, 15, 14), "the third line uses the window roles")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- Ordinary compact descriptions follow item-grid focus ownership while
-- state-owned move/toss prompts keep their own visibility: tab/Cancel
-- focus hides the selected description, but prompt states still render.
function T.compact_browsing_description_follows_item_focus_while_prompts_persist()
  local manifested = manifest()
  local selected = threeLineSelection()
  local function drawWith(presentationRecord)
    local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
    local content = paletteText()
    local draw = BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifested,
      promptManifest = promptManifest(),
      text = content,
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
    })
    admitted(draw, presentationRecord, compactPlan(manifested), { icons = icons() })
    return graphics, content, draw
  end
  local function descriptionDrawn(content, graphics, draw)
    local frame = assert(draw._images["descriptionFrame"], "the source description frame is bound")
    return wasDrawn(graphics, frame) or palettedAt(content, "first line") ~= nil
  end
  do
    local graphics, content, draw = drawWith(status({ state = "browsing", focus = "tabs", selected = selected }))
    Assert.isFalse(descriptionDrawn(content, graphics, draw), "tab focus hides the ordinary compact description")
    Assert.equal(#graphics.rectangles, 0, "hidden descriptions leave no invented rectangle")
    draw:release()
  end
  do
    local graphics, content, draw = drawWith(status({ state = "browsing", focus = "cancel", selected = selected }))
    Assert.isFalse(descriptionDrawn(content, graphics, draw), "cancel focus hides the ordinary compact description")
    Assert.equal(#graphics.rectangles, 0, "hidden descriptions leave no invented rectangle")
    draw:release()
  end
  do
    local record =
      status({ state = "move_select", focus = "tabs", selected = selected, moveTarget = 1, moveOrigin = 0 })
    record.visibleStart = 0
    record.lowerMessage = { visibleText = "Move POTION.", fullText = "Move POTION." }
    local graphics, content, draw = drawWith(record)
    local joined = {}
    for _, entry in ipairs(content.paletted) do
      joined[#joined + 1] = entry.text
    end
    Assert.isTrue(
      table.concat(joined, "\n"):find("Move POTION.", 1, true) ~= nil,
      "the move prompt stays visible while item focus is elsewhere"
    )
    Assert.isFalse(
      wasDrawn(graphics, assert(draw._images["descriptionFrame"])),
      "the move prompt never doubles into the description fallback"
    )
    draw:release()
  end
  do
    local record =
      status({ state = "toss_quantity", focus = "items", selected = selected, quantity = 2, quantityMax = 5 })
    local graphics, content, draw = drawWith(record)
    Assert.isTrue(
      wasDrawn(graphics, assert(draw._images.quantityConfirm)),
      "the toss picker keeps its confirm control in the compact layout"
    )
    Assert.isFalse(
      wasDrawn(graphics, assert(draw._images["descriptionFrame"])),
      "the toss picker never doubles into the description fallback"
    )
    draw:release()
  end
  do
    local record = status({
      state = "toss_confirm",
      focus = "items",
      selected = selected,
      quantity = 2,
      quantityMax = 5,
      tossBase = "action",
    })
    record.lowerMessage = { visibleText = "Toss 2 POTIONs?", fullText = "Toss 2 POTIONs?" }
    local _, content, draw = drawWith(record)
    local joined = {}
    for _, entry in ipairs(content.paletted) do
      joined[#joined + 1] = entry.text
    end
    Assert.isTrue(
      table.concat(joined, "\n"):find("Toss 2 POTIONs?", 1, true) ~= nil,
      "the toss confirmation keeps item and quantity"
    )
    draw:release()
  end
end

-- The modal prompt owns the Toss confirmation buttons: both prompt rows
-- draw from the generated button artwork through quads, and no Bag
-- action slot carries a confirmation label for the Toss flow.
function T.toss_confirm_delegates_its_buttons_to_the_modal_prompt()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = renderer(graphics)
  local record = status({ state = "toss_confirm", quantity = 2, quantityMax = 5, tossBase = "action" })
  record.yesNoPrompt = promptStatusAt(200, 48, "yes")
  record.lowerMessage = { visibleText = "Toss 2 POTIONs?", fullText = "Toss 2 POTIONs?" }
  admitted(draw, record, plan(true), { icons = icons() })
  local rows = {}
  for _, entry in ipairs(graphics.draws) do
    local quad = entry.quad
    if type(quad) == "table" and quad.w == 48 and quad.h == 32 then
      rows[#rows + 1] = entry
    end
  end
  Assert.equal(#rows, 2, "both prompt rows draw from the generated button artwork")
  Assert.isFalse(printedText(content, "YES"), "the toss confirmation draws no Bag action-slot label")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- The generated prompt renderer is a required composition: a Bag renderer
-- without the validated prompt resources fails instead of drawing a
-- prompt-less confirmation.
function T.bag_renderer_without_prompt_resources_is_a_composition_error()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  Assert.throws(function()
    BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifest(),
      text = text(),
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
    })
  end)
end

-- The acknowledgement state presents the generated post-choice text:
-- the picked amount and item expand through the result template while the
-- modal prompt draws nothing more. A multi-copy toss names the catalog
-- plural; a single copy keeps the singular.
function T.toss_ack_presents_the_generated_result_text()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({ state = "toss_ack", quantity = 2, quantityMax = 5, tossBase = "quantity" })
  record.selected = ackSelected("POTION", "POTIONS", 2)
  record.lowerMessage = { visibleText = "Threw away 2 POTIONS.", fullText = "Threw away 2 POTIONS." }
  admitted(draw, record, plan(true), { icons = icons() })
  local joined = joinedText(content)
  Assert.isTrue(
    joined:find("Threw away 2 POTIONS.", 1, true) ~= nil,
    "the acknowledgement names the plural for several copies"
  )
  local rows = 0
  for _, entry in ipairs(graphics.draws) do
    local quad = entry.quad
    if type(quad) == "table" and quad.w == 48 and quad.h == 32 then
      rows = rows + 1
    end
  end
  Assert.equal(rows, 0, "the acknowledgement draws no prompt rows")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- A single tossed copy keeps the singular item name in the same generated
-- result template.
function T.toss_ack_keeps_the_singular_name_for_one_copy()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({ state = "toss_ack", quantity = 1, quantityMax = 5, tossBase = "quantity" })
  record.selected = ackSelected("POTION", "POTIONS", 1)
  record.lowerMessage = { visibleText = "Threw away 1 POTION.", fullText = "Threw away 1 POTION." }
  admitted(draw, record, plan(true), { icons = icons() })
  local joined = joinedText(content)
  Assert.isTrue(
    joined:find("Threw away 1 POTION.", 1, true) ~= nil,
    "the acknowledgement names the singular for one copy"
  )
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- Move selection keeps the item cells that identify the target while
-- hiding the surrounding list chrome: names print, the page stays off
-- while the fixed cancel label prints, tab and cancel focus never paint,
-- browse item focus never follows the browse cursor, and the move target
-- carries the focus with its confirm affordance.
function T.move_select_keeps_cells_but_hides_browse_chrome()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local calls = { quadFor = 0, dimensions = 0, keys = {} }
  local record = status({
    state = "move_select",
    focus = "items",
    focusedVisibleIndex = 1,
    visibleStart = 0,
    moveTarget = 0,
    moveOrigin = 0,
  })
  record.lowerMessage = { visibleText = "Move POTION.", fullText = "Move POTION." }
  record.visibleSlots[1].registrationSlot = 1
  admitted(draw, record, plan(true), { icons = icons(calls) })
  Assert.isTrue(printedText(content, "POTION"), "move selection keeps the item cells that identify the target")
  Assert.isTrue(calls.quadFor >= 1, "move selection still resolves item icons")
  Assert.isTrue(
    wasDrawn(graphics, draw._images.registrationSlot1),
    "move selection keeps the registration marker with its cell"
  )
  Assert.isFalse(printedText(content, "1/1"), "move selection hides the browse page indicator")
  Assert.isTrue(printedText(content, "BACK OUT"), "move selection keeps the fixed cancel label")
  local itemFocus = manifested.interactive.focus.items
  local browseX, browseY = focusOrigin(itemFocus, itemFocus.targets[2])
  Assert.isFalse(staticDrawnAt(graphics, browseX, browseY), "move selection never follows the browse cursor")
  local targetX, targetY = focusOrigin(itemFocus, itemFocus.targets[1])
  Assert.isTrue(staticDrawnAt(graphics, targetX, targetY), "the move target carries the item focus visual")
  local actionSlots = manifested.interactive.overlays.actionMenu.slots
  Assert.isFalse(
    textInRect(content, "YES", actionSlots[3].textRect),
    "move selection carries no invented confirm affordance"
  )
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()

  local tabbed = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local tabDraw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = tabbed,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(
    tabDraw,
    status({
      state = "move_select",
      focus = "tabs",
      tabFocusPocket = "medicine",
      visibleStart = 0,
      moveTarget = 0,
      moveOrigin = 0,
    }),
    plan(true),
    { icons = icons() }
  )
  local tabFocus = manifested.interactive.focus.tabs
  local tabX, tabY = focusOrigin(tabFocus, tabFocus.targets[2])
  Assert.isFalse(staticDrawnAt(tabbed, tabX, tabY), "move selection hides the tab focus cursor")
  tabDraw:release()

  local cancelled = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local cancelDraw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = cancelled,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(
    cancelDraw,
    status({ state = "move_select", focus = "cancel", visibleStart = 0, moveTarget = 0, moveOrigin = 0 }),
    plan(true),
    { icons = icons() }
  )
  local chrome = manifested.interactive.focus.cancel
  local chromeX, chromeY = focusOrigin(chrome, chrome.target)
  Assert.isFalse(staticDrawnAt(cancelled, chromeX, chromeY), "move selection hides the cancel focus cursor")
  cancelDraw:release()
end

-- The description overlay keeps the browse base it covers: cells, page,
-- cancel, and browse focus all paint in two-pane mode while the overlay
-- panel itself waits for the compact single-pane layout.
function T.description_overlay_keeps_the_browse_base_layers()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local manifested = manifest()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  admitted(draw, status({ state = "description_overlay" }), plan(true), { icons = icons() })
  Assert.isTrue(printedText(content, "POTION"), "the overlay keeps the browse cells it covers")
  Assert.isTrue(printedText(content, "1/1"), "the overlay keeps the browse page indicator")
  Assert.isTrue(printedText(content, "BACK OUT"), "the overlay keeps the generic cancel label")
  local itemFocus = manifested.interactive.focus.items
  local focusX, focusY = focusOrigin(itemFocus, itemFocus.targets[1])
  Assert.isTrue(staticDrawnAt(graphics, focusX, focusY), "the overlay keeps the browse item focus")
  Assert.equal(fillCount(graphics), 0, "the two-pane overlay adds no fallback panel of its own")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- The acknowledgement owns no interactive widgets: no cells, icons, page,
-- cancel label, or prompt rows reach the lower pane while the generated
-- confirmation background and result text still present the outcome.
function T.toss_ack_hides_interactive_widgets_but_keeps_its_result()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local calls = { quadFor = 0, dimensions = 0, keys = {} }
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local record = status({ state = "toss_ack", quantity = 2, quantityMax = 5, tossBase = "action" })
  record.selected = ackSelected("POTION", "POTIONS", 2)
  record.lowerMessage = { visibleText = "Threw away 2 POTIONS.", fullText = "Threw away 2 POTIONS." }
  admitted(draw, record, plan(true), { icons = icons(calls) })
  Assert.isTrue(calls.quadFor >= 1, "the acknowledgement keeps the retained selected-item icon")
  Assert.isTrue(printedText(content, "POTION"), "the acknowledgement keeps the retained selected-item name")
  Assert.isFalse(printedText(content, "1/1"), "the acknowledgement draws no page indicator")
  Assert.isFalse(printedText(content, "BACK OUT"), "the acknowledgement draws no cancel label")
  Assert.isTrue(
    wasDrawn(graphics, draw._images["background:browse:balls:base"]),
    "the acknowledgement retains its browse base"
  )
  Assert.isTrue(
    wasDrawn(graphics, draw._images["overlay:action:balls"]),
    "the acknowledgement retains its action overlay"
  )
  local joined = joinedText(content)
  Assert.isTrue(
    joined:find("Threw away 2 POTIONS.", 1, true) ~= nil,
    "the acknowledgement still presents its generated result text"
  )
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- The selected-item message fills its generated short window with the
-- source field-window fill and prints through the source list roles with
-- its first glyph at the content-box origin: no invented dark fill and no
-- helper-invented inset may survive.
function T.selected_message_uses_the_source_fill_role_and_origin()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = paletteText()
  local manifested = manifest()
  local window = windowSpy()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
    window = window,
    frameIndex = 3,
  })
  admitted(draw, actionStatus(), plan(true), { icons = icons() })
  local framed = assert(window.calls[1], "the selected message borrows the shared frame")
  local box = assert(manifested.interactive.overlays.messages.selected.contentRect, "the message owns its content rect")
  Assert.deepEqual(
    framed.box,
    { x = box.x, y = box.y, width = box.width, height = box.height },
    "the selected message uses the generated short content rect"
  )
  Assert.equal(framed.frameIndex, 3, "the selected message keeps the player-selected frame")
  local slot15 = assert(content.fontDef.palette[16], "the font carries its field-window slot")
  local function unit(component)
    if component > 1 then
      return component / 255
    end
    return component
  end
  Assert.deepEqual(
    framed.background,
    { unit(slot15.r), unit(slot15.g), unit(slot15.b), 1 },
    "the selected message fills with the source field-window slot"
  )
  local message =
    assert(palettedAt(content, "The POTION is selected."), "the selected message prints through the palette path")
  Assert.equal(message.x, box.x, "the first glyph starts at the content-box origin")
  Assert.equal(message.y, box.y, "the first glyph keeps the content-box top")
  local entries = content.fontDef.palette
  local foreground = assert(entries[2], "the font carries its first list slot")
  local shadow = assert(entries[3], "the font carries its second list slot")
  Assert.deepEqual(
    message.palette.foreground,
    { r = foreground.r, g = foreground.g, b = foreground.b },
    "the selected message uses the source foreground slot"
  )
  Assert.deepEqual(
    message.palette.shadow,
    { r = shadow.r, g = shadow.g, b = shadow.b },
    "the selected message uses the source shadow slot"
  )
  Assert.equal(message.palette.background.r, slot15.r, "the selected message text shares the source fill red")
  Assert.equal(message.palette.background.g, slot15.g, "the selected message text shares the source fill green")
  Assert.equal(message.palette.background.b, slot15.b, "the selected message text shares the source fill blue")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
end

-- Cancel feedback flashes at the generated target plus exactly the
-- descriptor-owned offset: the caller passes the raw anchor and the visual
-- path applies its offset once, in both the action menu and the quantity
-- picker. A doubled offset drifts the flash off its source target.
function T.cancel_feedback_applies_the_generated_offset_exactly_once()
  local manifested = manifest()
  manifested.interactive.feedback.cancelFace.selected.offset = { x = 5, y = -3 }
  manifested.interactive.feedback.quantityCancel.selected.offset = { x = 5, y = -3 }
  local cancelFocus = manifested.interactive.focus.cancel
  local target = assert(cancelFocus.target, "the cancel focus carries its target")
  local quantityCancel =
    assert(manifested.interactive.overlays.quantity.cancel, "the quantity overlay carries its cancel face")
  local quantityTarget = assert(quantityCancel.center, "the quantity cancel carries its center")
  local function flashDraws(record, visualKey)
    local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
    local draw = BagRenderer.new({
      cacheFs = seedCache(),
      manifest = manifested,
      promptManifest = promptManifest(),
      text = text(),
      graphics = graphics,
      heroRenderer = heroSpy(nil),
      imagePool = SharedImagePoolFake.new(),
    })
    admitted(draw, record, plan(true), { icons = icons() })
    local flash = assert(draw._visuals[visualKey], "the cancel flash is bound")
    local flashImage = assert(flash.handle.image, "the cancel flash resolves its lease image")
    local found = {}
    for _, entry in ipairs(graphics.draws) do
      if entry.image == flashImage then
        found[#found + 1] = entry
      end
    end
    draw:release()
    return found
  end
  do
    local record = actionStatus({ feedback = { kind = "cancel" } })
    local found = flashDraws(record, "feedback:cancel:selected")
    Assert.equal(#found, 1, "the action menu flashes Cancel exactly once")
    Assert.equal(found[1].x, target.x + 5, "the action flash applies the generated horizontal offset once")
    Assert.equal(found[1].y, target.y - 3, "the action flash applies the generated vertical offset once")
  end
  do
    local record = status({
      state = "toss_quantity",
      quantity = 2,
      quantityMax = 5,
      feedback = { kind = "quantityCancel" },
    })
    local found = flashDraws(record, "feedback:quantityCancel:selected")
    Assert.equal(#found, 1, "the quantity picker flashes Cancel exactly once")
    Assert.equal(found[1].x, quantityTarget.x + 5, "the quantity flash applies the generated horizontal offset once")
    Assert.equal(found[1].y, quantityTarget.y - 3, "the quantity flash applies the generated vertical offset once")
  end
end

-- An unknown lower-pane state is a composition error: demand admission
-- fails before any graphics scope is pushed, so the refused draw leaves
-- the transform stack exactly balanced.
function T.unknown_interactive_state_is_a_composition_error()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
  })
  local err = Assert.throws(function()
    admitted(draw, status({ state = "nebula" }), plan(true), { icons = icons() })
  end, "an unknown lower-pane state fails instead of borrowing another screen")
  Assert.isTrue(
    tostring(err):find("the bag renderer draws a known lower-pane state", 1, true) ~= nil,
    "the unknown state fails at its own policy lookup"
  )
  Assert.equal(graphics.pushDepth(), 0, "the refused demand leaves the transform stack balanced")
  draw:release()
end

-- State visuals follow demand through churn: the renderer exposes a demand
-- entry that enrolls every visual for one Bag status before reporting
-- readiness, drawing admits only a complete ready state (never a blank or
-- partial publish), rapid status changes abandon stale interest without
-- uploading it, an idle trim between complete views re-resolves exactly the
-- evicted visuals, repeated preparation uploads nothing twice, and release
-- returns every borrowed handle exactly once. The shared image owner below
-- is the injectable demand fixture: synchronous like the real owner once
-- its work is staged, with an explicit pending gate so the test observes
-- the pending path instead of assuming instant readiness.
local function demandPool()
  local inner = SharedImagePoolFake.new()
  local gate = { open = false, requests = 0 }
  local pool = {}
  function pool:request(path, sampler, priority)
    gate.requests = gate.requests + 1
    return inner:request(path, sampler, priority)
  end
  function pool:poll(token)
    if not gate.open then
      return "pending"
    end
    return inner:poll(token)
  end
  function pool:acquire(token)
    return inner:acquire(token)
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  function pool:cancel(token)
    return inner:cancel(token)
  end
  function pool:prune()
    return inner:prune()
  end
  function pool:dispose()
    return inner:dispose()
  end
  function pool:stats()
    return inner:stats()
  end
  return pool, gate, inner
end

local function demandRenderer(graphics, pool, content)
  return BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content or text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = pool,
  })
end

-- One structural fingerprint of a draw: every image draw reduced to its
-- placement and quad identity plus the primitive rectangles. Image object
-- identity is kept only in the strict mode, so a re-uploaded state can
-- still prove identical layers and geometry after an idle trim.
-- Stable cross-call image identity for strict fingerprints: each image
-- table keeps one label for the life of the test process, so redraws of
-- the same leases digest equal while different leases digest different.
-- (Per-call positional labels cannot express pure image swaps at identical
-- geometry.) Non-strict fingerprints still collapse every image to one
-- token for structural comparisons after re-uploads.
local digestIds = {}
local digestNextId = 0

local function drawDigest(graphics, strict)
  local function idOf(image)
    if type(image) ~= "table" then
      return tostring(image)
    end
    if not strict then
      return "image"
    end
    if digestIds[image] == nil then
      digestNextId = digestNextId + 1
      digestIds[image] = "image:" .. tostring(digestNextId)
    end
    return digestIds[image]
  end
  local function quadKey(quad)
    if type(quad) ~= "table" then
      return "static"
    end
    if quad.key ~= nil then
      return "icon:" .. tostring(quad.key)
    end
    return "quad:" .. tostring(quad.x) .. "," .. tostring(quad.y) .. "," .. tostring(quad.w) .. "," .. tostring(quad.h)
  end
  local fingerprint = { draws = {}, rectangles = {} }
  for _, entry in ipairs(graphics.draws) do
    fingerprint.draws[#fingerprint.draws + 1] = {
      image = idOf(entry.image),
      quad = quadKey(entry.quad),
      x = entry.x,
      y = entry.y,
    }
  end
  for _, rectangle in ipairs(graphics.rectangles) do
    fingerprint.rectangles[#fingerprint.rectangles + 1] =
      { rectangle.mode, rectangle.x, rectangle.y, rectangle.w, rectangle.h }
  end
  return fingerprint
end

-- Images the renderer built itself through the injected graphics namespace
-- instead of borrowing from the shared owner. Post-demand every generated
-- visual arrives as a borrowed lease, so this census stays empty.
local function directlyBuiltCount(graphics, entries)
  local count = 0
  for _, entry in ipairs(entries) do
    if type(entry.image) == "table" then
      for _, built in ipairs(graphics.images) do
        if built == entry.image then
          count = count + 1
          break
        end
      end
    end
  end
  return count
end

function T.state_visuals_follow_demand_through_churn_without_blank_stale_or_leaked_handles()
  local pool, gate, inner = demandPool()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  -- Fixed prompt chrome binds synchronously through the same pool at
  -- construction; the gate models stalled state-visual classification, so
  -- it stays open while chrome binds, then closes for the demand below.
  gate.open = true
  local draw = demandRenderer(graphics, pool, content)
  gate.open = false
  Assert.isTrue(
    type(draw.prepare) == "function",
    "state visuals resolve through a demand entry that enrolls each visual before polling"
  )
  -- Construction binds no eager state population: a few dozen directly
  -- built images at most, two orders of magnitude below the hundreds of
  -- mutually exclusive pocket/count/origin variants the eager path pins.
  Assert.isTrue(
    #graphics.images < 64,
    "construction keeps only bounded chrome instead of every state variant (" .. #graphics.images .. ")"
  )
  local chromeUploads = inner.uploads
  Assert.isTrue(chromeUploads > 0, "construction binds only the fixed prompt chrome before the first demand")

  local browseBalls = status()
  local browseItems = status({ pocket = "items", tabFocusPocket = "items" })
  local tossQuantity = status({ state = "toss_quantity", quantity = 2, quantityMax = 5 })

  -- A state that was never prepared cannot publish: no blank face, no
  -- partial chrome; the unadmitted draw paints nothing while the field
  -- keeps rendering beneath it.
  draw:draw(browseBalls, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "drawing without a ready demand paints nothing")
  Assert.equal(graphics.pushDepth(), 0, "the refused draw leaves the transform stack balanced")
  clearDraws(graphics)

  -- While classification is in flight the demand stays pending and the
  -- refused draw still publishes nothing.
  Assert.isFalse(draw:prepare(browseBalls), "the demand stays pending while its visuals are in flight")
  local enrolledFirst = gate.requests
  Assert.isTrue(enrolledFirst > 1, "one demand enrolls several independent visuals before the first poll")
  draw:draw(browseBalls, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "a pending demand still paints nothing")
  Assert.equal(graphics.pushDepth(), 0, "the refused draw leaves the transform stack balanced")
  clearDraws(graphics)

  -- Opening the gate resolves the whole enrolled set with no duplicate
  -- submissions, and the ready draw borrows every visual from the owner.
  gate.open = true
  Assert.isTrue(pumpReady(draw, browseBalls), "the enrolled demand resolves once its work is staged")
  Assert.equal(gate.requests, enrolledFirst, "promoting outstanding work submits no duplicate demand")
  local uploadsAfterBrowse = inner.uploads
  Assert.isTrue(uploadsAfterBrowse > 0, "the ready state resolved its visuals through the shared owner")
  admitted(draw, browseBalls, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the ready browse state draws its composition")
  Assert.equal(directlyBuiltCount(graphics, graphics.draws), 0, "the browse composition borrows every visual")
  Assert.isTrue(printedText(content, "BACK OUT"), "the demanded browse keeps its generated cancel label")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  local digestBrowse = drawDigest(graphics, true)
  clearDraws(graphics)

  -- Normal frame redraws reuse the retained leases: no new demand,
  -- byte-identical draw structure, and uploads bounded by the post-readiness
  -- settle of the one-step-ahead pair (predicted background plus strip,
  -- each adopted at most once), never a repeated pair upload.
  admitted(draw, browseBalls, plan(true), { icons = icons() })
  Assert.deepEqual(drawDigest(graphics, true), digestBrowse, "redraws reuse the retained handles exactly")
  Assert.equal(gate.requests, enrolledFirst, "redraws enroll no new demand")
  Assert.isTrue(inner.uploads <= uploadsAfterBrowse + 2, "redraws upload at most the settling predicted pair")
  clearDraws(graphics)

  -- The selection animation advances through its generated frames from the
  -- single demand: one enrollment covers the whole tick range.
  local animated = status({ state = "item_select", itemSelectElapsed = 0, itemSelectTotal = 5 })
  Assert.isTrue(pumpReady(draw, animated), "the selection demand resolves")
  local requestsAfterAnimate = gate.requests
  local frames = {}
  for _, elapsed in ipairs({ 0, 2, 4 }) do
    clearDraws(graphics)
    animated.itemSelectElapsed = elapsed
    admitted(draw, animated, plan(true), { icons = icons() })
    frames[#frames + 1] = drawDigest(graphics, true)
  end
  local function digestsDiffer(first, second)
    if #first.draws ~= #second.draws then
      return true
    end
    for index, entry in ipairs(first.draws) do
      local other = second.draws[index]
      if entry.image ~= other.image or entry.quad ~= other.quad or entry.x ~= other.x or entry.y ~= other.y then
        return true
      end
    end
    return false
  end
  Assert.isTrue(#frames[1].draws > 0, "every selection tick draws its composition")
  Assert.isTrue(digestsDiffer(frames[1], frames[2]), "the selection clock advances its generated frame")
  Assert.isTrue(digestsDiffer(frames[2], frames[3]), "later ticks keep advancing the selection sequence")
  Assert.equal(gate.requests, requestsAfterAnimate, "animation ticks reuse the enrolled demand without re-preparing")
  clearDraws(graphics)

  -- A pocket swap resolves a distinct ready state: the composition differs
  -- from the previous pocket instead of showing stale visuals.
  gate.open = false
  Assert.isFalse(draw:prepare(browseItems), "the pocket swap demand starts pending")
  gate.open = true
  Assert.isTrue(pumpReady(draw, browseItems), "the pocket swap demand resolves")
  admitted(draw, browseItems, plan(true), { icons = icons() })
  local digestItems = drawDigest(graphics, true)
  Assert.isTrue(digestsDiffer(digestBrowse, digestItems), "the pocket swap paints its own state visuals")
  Assert.equal(directlyBuiltCount(graphics, graphics.draws), 0, "the swapped pocket borrows every visual")
  local uploadsAfterItems = inner.uploads
  Assert.isTrue(
    uploadsAfterItems >= uploadsAfterBrowse,
    "the pocket swap resolves its own visuals without re-uploading shared chrome"
  )
  clearDraws(graphics)

  -- Rapid changes abandon stale interest: a demand superseded before
  -- readiness never uploads its visuals, and the ready state draws alone.
  local freshGraphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local freshPool, freshGate, freshInner = demandPool()
  freshGate.open = true
  local fresh = demandRenderer(freshGraphics, freshPool)
  freshGate.open = false
  Assert.isTrue(type(fresh.prepare) == "function", "the fresh renderer exposes its demand entry")
  local staleStatus = status({ pocket = "medicine", tabFocusPocket = "medicine" })
  Assert.isFalse(fresh:prepare(staleStatus), "the first rapid demand starts pending")
  Assert.isFalse(fresh:prepare(tossQuantity), "the superseding demand starts pending too")
  freshGate.open = true
  Assert.isTrue(pumpReady(fresh, tossQuantity), "the latest demand resolves")
  local uploadsForQuantity = freshInner.uploads
  admitted(fresh, tossQuantity, plan(true), { icons = icons() })
  local digestQuantity = drawDigest(freshGraphics, true)
  Assert.isTrue(#freshGraphics.draws > 0, "the superseding state draws its composition")
  -- Re-demanding the abandoned pocket uploads its visuals for the first
  -- time now, proving the stale interest never resolved them earlier.
  Assert.isTrue(
    fresh:prepare(staleStatus),
    "the abandoned pocket reuses retained chrome and resolves its new visuals at once"
  )
  Assert.isTrue(pumpReady(fresh, staleStatus), "the abandoned pocket resolves on re-demand")
  Assert.isTrue(
    freshInner.uploads > uploadsForQuantity,
    "the abandoned pocket uploads only once it becomes the live demand"
  )
  clearDraws(freshGraphics)
  admitted(fresh, staleStatus, plan(true), { icons = icons() })
  Assert.isTrue(
    digestsDiffer(digestQuantity, drawDigest(freshGraphics, true)),
    "the re-demanded pocket paints its own visuals, not the stale quantity state"
  )
  fresh:release()
  Assert.equal(freshInner:stats().outstandingLeases, 0, "release returns every borrowed handle")
  fresh:release()
  Assert.equal(freshInner:stats().outstandingLeases, 0, "repeat release stays a safe no-op")
  clearDraws(freshGraphics)

  -- Closing the menu keeps the renderer warm: no draw, no dropped leases,
  -- and the live state draws identically without re-enrolling.
  local requestsBeforeClose = gate.requests
  admitted(draw, { open = false }, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "a closed presentation draws no images")
  Assert.isTrue(pumpReady(draw, browseItems), "the live demand stays ready across the close")
  Assert.equal(gate.requests, requestsBeforeClose, "the close drops no lease and enrolls nothing anew")
  Assert.isTrue(inner.uploads <= uploadsAfterItems + 2, "the close uploads at most the settling predicted pair")
  admitted(draw, browseItems, plan(true), { icons = icons() })
  Assert.deepEqual(drawDigest(graphics, true), digestItems, "the live state survives the close byte-identically")
  clearDraws(graphics)

  -- An idle trim between complete views reclaims only unborrowed visuals:
  -- re-demanding the trimmed pocket re-uploads exactly the evicted pairs
  -- and draws the identical layers and geometry.
  Assert.isTrue(pumpReady(draw, browseBalls), "the earlier pocket re-resolves after churn")
  admitted(draw, browseBalls, plan(true), { icons = icons() })
  Assert.deepEqual(
    drawDigest(graphics, true),
    digestBrowse,
    "the earlier pocket keeps its exact composition across churn"
  )
  Assert.isTrue(pumpReady(draw, browseItems), "the live pocket stays ready")
  local uploadsBeforeTrim = inner.uploads
  local evicted = pool:prune()
  Assert.isTrue(evicted >= 0, "the idle trim reports its evicted count")
  local structuralBrowse = drawDigest(graphics, false)
  Assert.isTrue(pumpReady(draw, browseBalls), "the trimmed pocket re-resolves")
  Assert.isTrue(
    inner.uploads <= uploadsBeforeTrim + evicted + 2,
    "the trimmed pocket re-uploads its evicted visuals plus at most the settling predicted pair"
  )
  clearDraws(graphics)
  admitted(draw, browseBalls, plan(true), { icons = icons() })
  Assert.deepEqual(
    drawDigest(graphics, false),
    structuralBrowse,
    "the re-resolved pocket keeps identical layers and geometry"
  )
  for _, entry in ipairs(graphics.draws) do
    if type(entry.image) == "table" then
      Assert.isFalse(entry.image.released == true, "no draw borrows a reclaimed visual")
    end
  end
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")

  -- Re-preparing the live state enrolls nothing anew and uploads at most
  -- the settling predicted pair; settled updates allocate nothing.
  local uploadsBeforeRepeat = inner.uploads
  local requestsBeforeRepeat = gate.requests
  Assert.isTrue(pumpReady(draw, browseBalls), "the live demand stays ready")
  Assert.equal(gate.requests, requestsBeforeRepeat, "re-preparing the live state enrolls nothing anew")
  Assert.isTrue(
    inner.uploads <= uploadsBeforeRepeat + 2,
    "re-preparing the live state uploads at most the settling predicted pair"
  )

  draw:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "release returns every borrowed handle exactly once")
  draw:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "repeat release stays a safe no-op")
end

-- Nonblocking required-only admission: the predicted next-pocket visuals
-- may stall forever without delaying the current pocket. The stalled owner
-- below serves demand work immediately and holds every prefetch token
-- pending, so only required art can publish the current state. Every pool
-- effect is counted, so settled draws prove they borrow nothing new.
local function stalledPrefetchPool(counts)
  local inner = SharedImagePoolFake.new()
  local priorities = {}
  local paths = {}
  local pool = {}
  function pool:request(path, sampler, priority)
    local token = inner:request(path, sampler, priority)
    priorities[token] = priority
    paths[token] = path
    counts.requests = counts.requests + 1
    local seen = counts.priorities[path]
    if seen == nil then
      counts.priorities[path] = { priority }
    else
      seen[#seen + 1] = priority
    end
    return token
  end
  function pool:poll(token)
    counts.polls = counts.polls + 1
    if priorities[token] == "prefetch" then
      return "pending"
    end
    return inner:poll(token)
  end
  function pool:acquire(token)
    counts.acquires = counts.acquires + 1
    counts.acquiredPaths[#counts.acquiredPaths + 1] = assert(paths[token], "every token resolves its path")
    return inner:acquire(token)
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  function pool:cancel(token)
    counts.cancels = counts.cancels + 1
    return inner:cancel(token)
  end
  function pool:prune()
    return inner:prune()
  end
  function pool:dispose()
    return inner:dispose()
  end
  function pool:stats()
    return inner:stats()
  end
  return pool, inner
end

local function stalledCounts()
  return { requests = 0, polls = 0, acquires = 0, cancels = 0, acquiredPaths = {}, priorities = {} }
end

-- A bounded preparation batch: at most `rounds` prepare calls, so a hung
-- speculative worker fails the test instead of hanging the suite.
local function prepareBounded(draw, record, rounds)
  for _ = 1, rounds do
    if draw:prepare(record) then
      return true
    end
  end
  return false
end

-- A true priority census: every acquired path was enrolled at least once
-- as required demand, so no predicted-only visual ever backs the state.
local function assertAcquiredOnlyDemand(counts)
  Assert.isTrue(#counts.acquiredPaths > 0, "the admitted state acquired its visuals")
  for _, path in ipairs(counts.acquiredPaths) do
    local seen = assert(counts.priorities[path], "every acquired visual was enrolled")
    local demanded = false
    local onlyPrefetch = true
    for _, priority in ipairs(seen) do
      if priority == "demand" then
        demanded = true
        onlyPrefetch = false
      elseif priority ~= "prefetch" then
        onlyPrefetch = false
      end
    end
    Assert.isTrue(demanded, "every acquired visual enrolled as required demand (" .. path .. ")")
    Assert.isFalse(onlyPrefetch, "no predicted-only visual is acquired (" .. path .. ")")
  end
end

function T.current_browse_admits_while_the_predicted_pocket_stalls()
  local counts = stalledCounts()
  local pool = stalledPrefetchPool(counts)
  local reads = {}
  local cache = seedCache()
  local wrapped = {}
  function wrapped:read(path)
    reads[#reads + 1] = path
    return cache:read(path)
  end
  function wrapped:write(path, data)
    return cache:write(path, data)
  end
  function wrapped:loadLua(path)
    return cache:loadLua(path)
  end
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = BagRenderer.new({
    cacheFs = wrapped,
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = pool,
  })
  local browse = status()
  -- One update admits only a bounded batch of required leases: the whole
  -- current set resolves across a few preparation rounds, never in one
  -- unbounded acquisition. The prompt chrome binds at construction, so the
  -- round bound counts only acquisitions the preparation round performs.
  local acquiredBeforePrepare = counts.acquires
  Assert.isFalse(draw:prepare(browse), "the first round enrolls before anything is admitted")
  Assert.isTrue(
    counts.acquires - acquiredBeforePrepare <= 8,
    "one preparation round acquires at most eight required leases"
  )
  Assert.isTrue(prepareBounded(draw, browse, 20), "the current pocket admits without waiting on the predicted pocket")
  assertAcquiredOnlyDemand(counts)
  clearDraws(graphics)
  draw:draw(browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the admitted browse draws its composition")
  Assert.equal(directlyBuiltCount(graphics, graphics.draws), 0, "the composition borrows every visual")
  Assert.isTrue(printedText(content, "BACK OUT"), "the admitted browse keeps its generated cancel label")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  local digest = drawDigest(graphics, true)
  -- A settled frame draws with zero pool, cache, or GPU effects.
  local before = { counts.requests, counts.polls, counts.acquires, #reads, #graphics.images }
  clearDraws(graphics)
  draw:draw(browse, plan(true), { icons = icons() })
  Assert.deepEqual(
    { counts.requests, counts.polls, counts.acquires, #reads, #graphics.images },
    before,
    "redrawing the admitted state performs no pool, cache, or GPU work"
  )
  Assert.deepEqual(drawDigest(graphics, true), digest, "the settled frame redraws identically")
  draw:release()
  Assert.equal(pool:stats().outstandingLeases, 0, "release returns every borrowed handle exactly once")
  draw:release()
  Assert.equal(pool:stats().outstandingLeases, 0, "repeat release stays a safe no-op")
end

function T.predicted_pocket_failure_never_blocks_the_current_state()
  local inner = SharedImagePoolFake.new()
  local priorities = {}
  local pool = {}
  function pool:request(path, sampler, priority)
    local token = inner:request(path, sampler, priority)
    priorities[token] = priority
    return token
  end
  function pool:poll(token)
    if priorities[token] == "prefetch" then
      return "failed", "injected predicted-pocket worker failure"
    end
    return inner:poll(token)
  end
  function pool:acquire(token)
    return inner:acquire(token)
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  function pool:cancel(token)
    return inner:cancel(token)
  end
  function pool:prune()
    return inner:prune()
  end
  function pool:dispose()
    return inner:dispose()
  end
  function pool:stats()
    return inner:stats()
  end
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = demandRenderer(graphics, pool)
  Assert.isTrue(prepareBounded(draw, status(), 20), "the current pocket admits despite the predicted worker failure")
  draw:draw(status(), plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the admitted state draws after its predicted work failed")
  Assert.equal(graphics.pushDepth(), 0, "the transform stack stays balanced")
  draw:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "release returns every borrowed handle exactly once")
end

function T.superseded_demands_abandon_staged_work_without_partial_draws()
  local pool, gate, inner = demandPool()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  -- Fixed prompt chrome binds synchronously through the same pool at
  -- construction; the gate models stalled state-visual classification, so
  -- it stays open while chrome binds, then closes for the demand below.
  gate.open = true
  local draw = demandRenderer(graphics, pool)
  gate.open = false
  local sampler = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
  gate.open = true
  local first = status()
  Assert.isTrue(prepareBounded(draw, first, 20), "the first pocket admits")
  Assert.notNil(inner:findPhysical("bag/strip-balls.png", sampler), "the first pocket resolved its own strip")
  clearDraws(graphics)
  draw:draw(first, plan(true), { icons = icons() })
  local digestFirst = drawDigest(graphics, true)
  Assert.isTrue(#digestFirst.draws > 0, "the first pocket draws its composition")
  -- A superseded demand never publishes: while the replacement stays
  -- pending, drawing it paints nothing instead of a partial menu.
  gate.open = false
  local second = status({ pocket = "items", tabFocusPocket = "items" })
  Assert.isFalse(draw:prepare(second), "the superseding pocket starts pending")
  clearDraws(graphics)
  draw:draw(second, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "the pending replacement draws nothing")
  Assert.equal(graphics.pushDepth(), 0, "the refused draw leaves the transform stack balanced")
  -- Switching again abandons the middle demand; only the latest complete
  -- set publishes, and the abandoned pocket uploads nothing.
  local third = status({ pocket = "medicine", tabFocusPocket = "medicine" })
  Assert.isFalse(draw:prepare(third), "the latest pocket starts pending")
  gate.open = true
  Assert.isTrue(prepareBounded(draw, third, 20), "the latest pocket admits")
  Assert.isNil(inner:findPhysical("bag/strip-items.png", sampler), "the abandoned pocket uploaded nothing")
  clearDraws(graphics)
  draw:draw(third, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the latest pocket draws its composition")
  local held = inner:stats().outstandingLeases
  Assert.isTrue(held > 0, "the latest pocket holds its installed leases")
  -- The replaced pocket draws nothing once superseded: only the current
  -- admitted signature ever paints.
  clearDraws(graphics)
  draw:draw(first, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "the replaced pocket draws nothing once superseded")
  -- The script sale state prepares through the same entry and draws its
  -- own admitted composition.
  local sale = status({
    state = "sale_quantity",
    quantity = 1,
    quantityMax = 5,
    saleBalance = 12345,
    saleTotal = 2,
  })
  Assert.isTrue(prepareBounded(draw, sale, 20), "the script sale state prepares through the same entry")
  clearDraws(graphics)
  draw:draw(sale, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the admitted sale state draws its composition")
  draw:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "release returns every borrowed handle exactly once")
  draw:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "repeat release stays a safe no-op")
end

function T.shared_visuals_between_current_and_predicted_pockets_count_as_required()
  local counts = stalledCounts()
  local pool = stalledPrefetchPool(counts)
  local manifested = manifest()
  manifested.interactive.pocketTabs.strips.tmhm = manifested.interactive.pocketTabs.strips.balls
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = pool,
  })
  Assert.isTrue(
    prepareBounded(draw, status(), 20),
    "the shared strip resolves as required art while the predicted pocket stalls"
  )
  local shared = "bag/strip-balls.png"
  local seen = assert(counts.priorities[shared], "the shared strip was enrolled")
  local demanded = false
  for _, priority in ipairs(seen) do
    if priority == "demand" then
      demanded = true
    end
  end
  Assert.isTrue(demanded, "the shared visual enrolls as required demand")
  draw:draw(status(), plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the admitted state draws with its shared strip")
  draw:release()
end

function T.required_failure_surfaces_from_preparation_while_the_installed_state_draws()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local inner = SharedImagePoolFake.new()
  local acquired = 0
  local failAfter = nil
  local pool = {}
  function pool:request(path, sampler, priority)
    return inner:request(path, sampler, priority)
  end
  function pool:poll(token)
    return inner:poll(token)
  end
  function pool:acquire(token)
    acquired = acquired + 1
    if failAfter ~= nil and acquired > failAfter then
      error("injected lease install failure")
    end
    return inner:acquire(token)
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  function pool:cancel(token)
    return inner:cancel(token)
  end
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = pool,
  })
  local browse = status()
  Assert.isTrue(prepareBounded(draw, browse, 20), "the live demand resolves before the failure probe")
  local held = inner:stats().outstandingLeases
  Assert.isTrue(held > 0, "the live demand holds its installed leases")
  draw:draw(browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the live demand draws before the failure probe")
  -- The replacement fails while its leases stage: preparation reports the
  -- named cause, keeps the installed leases, and publishes nothing.
  acquired = 0
  failAfter = 1
  local switched = status({ pocket = "items", tabFocusPocket = "items" })
  -- Bounded preparation rounds: the replacement keeps failing while its
  -- leases stage, so the loop exits with the reported cause, never with
  -- a published partial state.
  local err = nil
  for _ = 1, 20 do
    local ok, result = pcall(function()
      return draw:prepare(switched)
    end)
    if not ok then
      err = result
      break
    end
    Assert.isFalse(result, "a failing install never reports ready")
  end
  Assert.notNil(err, "a failed install surfaces its cause from the preparation phase")
  Assert.isTrue(
    tostring(err):find("injected lease install failure", 1, true) ~= nil,
    "the install failure surfaces unwrapped"
  )
  Assert.equal(
    inner:stats().outstandingLeases,
    held,
    "the failed install returns its staged leases and keeps the installed state"
  )
  clearDraws(graphics)
  draw:draw(switched, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "the failed replacement draws nothing")
  Assert.equal(graphics.pushDepth(), 0, "the refused replacement leaves the transform stack balanced")
  clearDraws(graphics)
  draw:draw(browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the installed state stays drawable after the failed replacement")
  draw:release()
  Assert.equal(inner:stats().outstandingLeases, 0, "release returns every borrowed handle")
end

-- The Bag-owned modal prompt borrows the same session image owner as its
-- host renderer instead of privately uploading button art: the nested
-- prompt holds the identical pool object, and release still returns
-- every borrowed handle exactly once.
function T.nested_prompt_borrows_the_shared_image_pool()
  local pool = SharedImagePoolFake.new()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = text(),
    graphics = FakeGraphics({ imageSizes = IMAGE_SIZES }),
    heroRenderer = heroSpy(nil),
    imagePool = pool,
  })
  local prompt = assert(draw._promptRenderer, "the Bag owns its modal prompt renderer")
  Assert.isTrue(prompt._pool == pool, "the nested prompt renderer borrows the shared image owner")
  draw:release()
  Assert.equal(pool:stats().outstandingLeases, 0, "release returns the nested prompt leases")
end

-- Demand census pool: counts every enrollment and borrow effect while
-- optionally holding back genuinely new demand art. Paths already
-- enrolled as demand stay resolvable, so the hold models a slow worker
-- for new visuals without disturbing the installed set.
local function censusPool()
  local inner = SharedImagePoolFake.new()
  local seen = {}
  local state = {
    inner = inner,
    holdUnseenDemand = false,
    failedPaths = {},
    requests = 0,
    demandRequests = {},
    acquires = 0,
    releases = 0,
    cancels = 0,
    byToken = {},
  }
  local pool = {}
  function pool:request(path, sampler, priority)
    local token = inner:request(path, sampler, priority)
    state.requests = state.requests + 1
    state.byToken[token] = { path = path, priority = priority }
    if priority == "demand" then
      state.demandRequests[#state.demandRequests + 1] = path
    end
    return token
  end
  function pool:poll(token)
    local record = assert(state.byToken[token], "every polled token was requested")
    if state.failedPaths[record.path] then
      return "failed", "injected new-art worker failure"
    end
    if state.holdUnseenDemand and record.priority == "demand" and not seen[record.path] then
      return "pending"
    end
    return inner:poll(token)
  end
  function pool:acquire(token)
    state.acquires = state.acquires + 1
    return inner:acquire(token)
  end
  function pool:release(lease)
    state.releases = state.releases + 1
    return inner:release(lease)
  end
  function pool:cancel(token)
    state.cancels = state.cancels + 1
    state.byToken[token] = nil
    return inner:cancel(token)
  end
  function pool:prune()
    return inner:prune()
  end
  function pool:dispose()
    return inner:dispose()
  end
  function pool:stats()
    return inner:stats()
  end
  local function markSeen()
    for _, path in ipairs(state.demandRequests) do
      seen[path] = true
    end
  end
  local function unseenDemand()
    local missing = {}
    for _, path in ipairs(state.demandRequests) do
      if not seen[path] then
        missing[#missing + 1] = path
      end
    end
    return missing
  end
  return pool, state, markSeen, unseenDemand
end

local function censusRenderer(graphics, pool, content)
  return BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifest(),
    promptManifest = promptManifest(),
    text = content or text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = pool,
  })
end

-- Revisiting an admitted menu resolves in a single update: only the
-- genuinely new background enrolls as demand, common chrome keeps its
-- installed leases without re-requests or re-uploads, the next frame
-- draws the new state instead of a blank pane, and returning draws the
-- identical browsing composition again.
function T.revisiting_an_admitted_menu_keeps_common_art_and_draws_at_once()
  local pool, state = censusPool()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local content = text()
  local draw = censusRenderer(graphics, pool, content)
  local browse = status()
  local action = actionStatus()
  Assert.isTrue(pumpReady(draw, browse), "the browsing menu resolves before the revisit probe")
  -- Both states admit previously so the measured revisit reuses resident
  -- art: the warm-transition setup draws its new-state background without
  -- uploading anything again.
  Assert.isTrue(pumpReady(draw, action), "the action menu admits previously so the revisit reuses resident art")
  Assert.isTrue(pumpReady(draw, browse), "returning to browsing resolves before the revisit probe")
  clearDraws(graphics)
  draw:draw(browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the admitted browsing menu draws its composition")
  local browseDigest = drawDigest(graphics, true)
  local browseBackground =
    assert(draw._images["background:browse:balls:base"], "the browsing menu binds its pocket background")
  local stripInstalled = assert(draw._images["strip:balls"], "the browsing menu binds its pocket strip")
  local uploadsBefore = state.inner.uploads
  local held = pool:stats().outstandingLeases
  Assert.isTrue(held > 0, "the admitted menu holds its installed leases")
  local requestsBefore = state.requests
  local demandBefore = #state.demandRequests
  local acquiresBefore = state.acquires

  Assert.isTrue(draw:prepare(action), "the revisited menu resolves in one update")
  local newDemand = {}
  for index = demandBefore + 1, #state.demandRequests do
    newDemand[#newDemand + 1] = state.demandRequests[index]
  end
  Assert.isTrue(
    #newDemand <= 2,
    "the revisit enrolls at most its genuinely new visuals as demand (" .. #newDemand .. ")"
  )
  Assert.isTrue(state.acquires - acquiresBefore <= 2, "the revisit acquires at most its genuinely new visuals")
  Assert.equal(state.inner.uploads, uploadsBefore, "the revisit uploads no common art again")
  Assert.isTrue(
    draw._images["strip:balls"] == stripInstalled,
    "the revisit keeps the installed strip lease instead of releasing and reborrowing it"
  )
  clearDraws(graphics)
  draw:draw(action, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the revisited menu draws instead of a blank pane")
  Assert.isTrue(
    wasDrawn(graphics, draw._images["overlay:action:balls"]),
    "the revisited menu draws its new-state overlay"
  )
  Assert.isTrue(wasDrawn(graphics, browseBackground), "the revisited menu keeps drawing the shared browse base")
  Assert.isTrue(directlyBuiltCount(graphics, graphics.draws) == 0, "the revisited composition borrows every visual")
  Assert.isTrue(
    state.requests - requestsBefore < 8,
    "the revisit stays far below a full re-enrollment (" .. (state.requests - requestsBefore) .. ")"
  )

  Assert.isTrue(draw:prepare(browse), "returning to browsing resolves in one update")
  clearDraws(graphics)
  draw:draw(browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the returned menu draws its composition")
  Assert.deepEqual(
    drawDigest(graphics, true),
    browseDigest,
    "returning redraws the browsing composition with the same borrowed handles"
  )
  Assert.equal(pool:stats().outstandingLeases, held, "the round trip holds exactly its installed leases")
  draw:release()
  Assert.equal(pool:stats().outstandingLeases, 0, "release returns every borrowed handle exactly once")
end

-- Stalled, superseded, and failed replacement art never disturbs the
-- admitted view: pending states draw nothing, abandoned interest uploads
-- nothing and stages no extra leases, a failed install surfaces loudly
-- while the old menu stays drawable with its leases, and the valid
-- revisit still resolves in one update once the worker unsticks.
function T.stalled_superseded_and_failed_new_art_leaves_the_admitted_view_untouched()
  local pool, state, markSeen, unseenDemand = censusPool()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = censusRenderer(graphics, pool)
  local browse = status()
  Assert.isTrue(pumpReady(draw, browse), "the browsing menu resolves before the stall probe")
  local held = pool:stats().outstandingLeases
  Assert.isTrue(held > 0, "the admitted menu holds its installed leases")
  local stripInstalled = assert(draw._images["strip:balls"], "the browsing menu binds its pocket strip")
  local uploadsBefore = state.inner.uploads
  markSeen()
  state.holdUnseenDemand = true

  local action = actionStatus()
  Assert.isFalse(draw:prepare(action), "the action menu stays pending while its new background stalls")
  clearDraws(graphics)
  draw:draw(action, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "the pending replacement draws nothing")
  clearDraws(graphics)
  draw:draw(browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the admitted menu stays drawable while the replacement stalls")

  local itemsBrowse = status({ pocket = "items", tabFocusPocket = "items" })
  Assert.isFalse(draw:prepare(itemsBrowse), "the superseding pocket starts pending")
  local medicineBrowse = status({ pocket = "medicine", tabFocusPocket = "medicine" })
  Assert.isFalse(draw:prepare(medicineBrowse), "the latest pocket starts pending too")
  Assert.equal(state.inner.uploads, uploadsBefore, "superseded interest uploads nothing")
  Assert.equal(
    pool:stats().outstandingLeases,
    held,
    "stalled replacements stage no extra leases on top of the installed set"
  )
  clearDraws(graphics)
  draw:draw(itemsBrowse, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "the superseded pocket draws nothing")
  clearDraws(graphics)
  draw:draw(browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the admitted menu stays drawable across supersessions")

  for _, path in ipairs(unseenDemand()) do
    state.failedPaths[path] = true
  end
  local err = Assert.throws(function()
    draw:prepare(medicineBrowse)
  end, "the failed install surfaces from the preparation phase")
  Assert.isTrue(
    tostring(err):find("bag state image is not ready", 1, true) ~= nil,
    "the install failure surfaces its named cause"
  )
  Assert.equal(
    pool:stats().outstandingLeases,
    held,
    "the failed install returns its staged leases and keeps the installed set"
  )
  Assert.isTrue(draw._images["strip:balls"] == stripInstalled, "the failure keeps the installed strip lease")
  clearDraws(graphics)
  draw:draw(medicineBrowse, plan(true), { icons = icons() })
  Assert.equal(#graphics.draws, 0, "the failed state draws nothing")
  clearDraws(graphics)
  draw:draw(browse, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the admitted menu stays drawable after the failure")

  state.failedPaths = {}
  state.holdUnseenDemand = false
  Assert.isTrue(draw:prepare(action), "the valid revisit resolves in one update once its art unsticks")
  Assert.isTrue(
    draw._images["strip:balls"] == stripInstalled,
    "the recovery keeps the installed strip lease instead of churning it"
  )
  clearDraws(graphics)
  draw:draw(action, plan(true), { icons = icons() })
  Assert.isTrue(#graphics.draws > 0, "the recovered menu draws its new state")
  Assert.isTrue(
    wasDrawn(graphics, draw._images["overlay:action:balls"]),
    "the recovered menu draws its new-state overlay"
  )
  Assert.equal(
    pool:stats().outstandingLeases,
    held + 1,
    "the recovery keeps the shared base lease and adds exactly one overlay lease"
  )
  draw:release()
  Assert.equal(pool:stats().outstandingLeases, 0, "release returns every borrowed handle exactly once")
  draw:release()
  Assert.equal(pool:stats().outstandingLeases, 0, "repeat release stays a safe no-op")
end

-- Shared chrome survives the smaller lifecycle transitions: visual
-- aliases share one borrow, the background-free sale state publishes
-- without re-enrolling chrome, pocket overlap keeps shared focus art,
-- and disposal after a pending update returns every handle.
function T.shared_chrome_survives_alias_sale_pocket_and_dispose_transitions()
  local rows = {
    {
      label = "aliases share one borrow",
      run = function()
        local pool, state = censusPool()
        local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
        local draw = censusRenderer(graphics, pool)
        Assert.isTrue(pumpReady(draw, status()), "the browsing menu resolves")
        local confirmations = 0
        for _, path in ipairs(state.demandRequests) do
          if path == "bag/quantity-confirm.png" then
            confirmations = confirmations + 1
          end
        end
        Assert.equal(confirmations, 1, "the shared confirm path enrolls exactly once")
        Assert.isTrue(
          draw._visuals.saleConfirm.handle == draw._visuals.quantityConfirm.handle,
          "the sale alias reuses the quantity borrow"
        )
        local cancels = 0
        for _, path in ipairs(state.demandRequests) do
          if path == "bag/quantity-cancel.png" then
            cancels = cancels + 1
          end
        end
        Assert.equal(cancels, 1, "the shared cancel path enrolls exactly once")
        Assert.isTrue(
          draw._visuals.saleCancel.handle == draw._visuals.quantityCancel.handle,
          "the sale cancel alias reuses the quantity borrow"
        )
        draw:release()
        Assert.equal(pool:stats().outstandingLeases, 0, "release returns every borrowed handle")
      end,
    },
    {
      label = "the pocket-realized sale state swaps its obsolete background",
      run = function()
        local pool, state = censusPool()
        local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
        local draw = censusRenderer(graphics, pool)
        local browse = status()
        Assert.isTrue(pumpReady(draw, browse), "the browsing menu resolves")
        local held = pool:stats().outstandingLeases
        local sale = status({
          state = "sale_quantity",
          quantity = 1,
          quantityMax = 5,
          saleBalance = 12345,
          saleTotal = 2,
        })
        Assert.isTrue(draw:prepare(sale), "the sale state publishes its pocket screen")
        local saleDemands = 0
        for _, path in ipairs(state.demandRequests) do
          if path == "bag/background-sale-quantity-balls.png" then
            saleDemands = saleDemands + 1
          end
        end
        Assert.equal(saleDemands, 1, "the sale state demands exactly its pocket-realized screen")
        Assert.isNil(draw._images["background:browse:balls:base"], "the sale state drops the obsolete background")
        Assert.isNil(draw._images["browseRow:balls:0"], "the sale state drops the obsolete row patch")
        Assert.equal(
          pool:stats().outstandingLeases,
          held - 1,
          "the sale state returns its two obsolete background leases for one screen lease"
        )
        clearDraws(graphics)
        draw:draw(sale, plan(true), { icons = icons() })
        Assert.isTrue(#graphics.draws > 0, "the sale state draws its chrome")
        Assert.isTrue(
          wasDrawn(graphics, draw._images["overlay:sale:balls"]),
          "the sale state draws its pocket-realized screen"
        )
        draw:release()
        Assert.equal(pool:stats().outstandingLeases, 0, "release returns every borrowed handle")
      end,
    },
    {
      label = "pocket overlap keeps shared focus art",
      run = function()
        local pool, _ = censusPool()
        local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
        local draw = censusRenderer(graphics, pool)
        Assert.isTrue(pumpReady(draw, status()), "the browsing menu resolves")
        local focusInstalled = assert(draw._images["focus:tabs"], "the browsing menu binds its shared tab focus")
        local itemsBrowse = status({ pocket = "items", tabFocusPocket = "items" })
        Assert.isTrue(pumpReady(draw, itemsBrowse), "the overlapping pocket resolves")
        Assert.isTrue(draw._images["focus:tabs"] == focusInstalled, "the pocket swap keeps the shared focus lease")
        clearDraws(graphics)
        draw:draw(itemsBrowse, plan(true), { icons = icons() })
        Assert.isTrue(#graphics.draws > 0, "the swapped pocket draws")
        Assert.isTrue(wasDrawn(graphics, draw._images["strip:items"]), "the swapped pocket draws its own strip")
        draw:release()
        Assert.equal(pool:stats().outstandingLeases, 0, "release returns every borrowed handle")
      end,
    },
    {
      label = "dispose after a pending update returns every handle",
      run = function()
        local pool, state, markSeen = censusPool()
        local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
        local draw = censusRenderer(graphics, pool)
        Assert.isTrue(pumpReady(draw, status()), "the browsing menu resolves")
        markSeen()
        state.holdUnseenDemand = true
        Assert.isFalse(draw:prepare(actionStatus()), "the stalled replacement starts pending")
        draw:release()
        Assert.equal(pool:stats().outstandingLeases, 0, "dispose after pending returns every handle")
        draw:release()
        Assert.equal(pool:stats().outstandingLeases, 0, "repeat release stays a safe no-op")
      end,
    },
  }
  local failures = {}
  for _, row in ipairs(rows) do
    local ok, err = pcall(row.run)
    if not ok then
      failures[#failures + 1] = row.label .. ": " .. tostring(err)
    end
  end
  Assert.equal(#failures, 0, "every lifecycle row holds (" .. table.concat(failures, " | ") .. ")")
end

-- The retail sale quantity panel (bag_app display): the two amount digits
-- sit in the first two digit windows, the wallet "$" and total "+$"
-- prefixes stay at their window origins while the digits right-align,
-- and the two-line prompt prints in the wide message window beside the
-- wallet.
function T.sale_quantity_matches_the_source_amount_and_message_windows()
  local content = paletteText()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = composedRenderer(graphics, content)
  local sale = status({
    state = "sale_quantity",
    quantity = 12,
    quantityMax = 99,
    saleBalance = 12345,
    saleTotal = 2,
    lowerMessage = { visibleText = "Potion?\nHow many?", full = "Potion?\nHow many?" },
  })
  Assert.isTrue(prepareBounded(draw, sale, 20), "the sale quantity state admits")
  draw:draw(sale, plan(true), { icons = icons() })
  local ones = printedAt(content, "1")
  Assert.isTrue(ones ~= nil, "the tens digit prints")
  Assert.deepEqual({ x = ones.x, y = ones.y }, { x = 128, y = 116 }, "the tens digit uses its source cell")
  local twos = printedAt(content, "2")
  Assert.isTrue(twos ~= nil, "the ones digit prints")
  Assert.deepEqual({ x = twos.x, y = twos.y }, { x = 160, y = 116 }, "the ones digit uses its source cell")
  local prefix = palettedAt(content, "$")
  Assert.isTrue(prefix ~= nil, "the wallet prefix prints at its window origin")
  Assert.deepEqual({ x = prefix.x, y = prefix.y }, { x = 0, y = 16 }, "the wallet prefix stays left")
  local balance = palettedAt(content, "12345")
  Assert.isTrue(balance ~= nil, "the wallet digits print")
  Assert.deepEqual(
    { x = balance.x, y = balance.y },
    { x = 20, y = 16 },
    "the wallet digits right-align in the money window"
  )
  local totalPrefix = palettedAt(content, "+$")
  Assert.isTrue(totalPrefix ~= nil, "the quoted total prints its source plus-sign prefix")
  Assert.deepEqual(
    { x = totalPrefix.x, y = totalPrefix.y },
    { x = 192, y = 116 },
    "the total prefix stays at its window origin"
  )
  local total = palettedAt(content, "2")
  Assert.isTrue(total ~= nil, "the quoted total digits print")
  Assert.deepEqual(
    { x = total.x, y = total.y },
    { x = 248, y = 116 },
    "the total digits right-align in their own window"
  )
  local moneyLabel = palettedAt(content, "Money")
  Assert.isTrue(moneyLabel ~= nil, "the wallet label prints")
  Assert.deepEqual(
    { x = moneyLabel.x, y = moneyLabel.y },
    { x = 4, y = 0 },
    "the wallet label prints at its source window origin"
  )
  local sell = palettedAt(content, "SELL")
  Assert.isTrue(sell ~= nil, "the sale confirm prints its generated sell label")
  Assert.deepEqual(
    { x = sell.x, y = sell.y },
    { x = 117, y = 168 },
    "the sale confirm label prints at its generated origin"
  )
  local prompt = palettedAt(content, "Potion?")
  Assert.isTrue(prompt ~= nil, "the quantity prompt prints")
  Assert.deepEqual(
    { x = prompt.x, y = prompt.y },
    { x = 88, y = 8 },
    "the quantity prompt prints in the wide message window"
  )
  draw:release()
end

-- The completed sale result stays in its two-line window through
-- acknowledgement: retail clears the message window only on the ack
-- press, so the ack state must not shrink it to the single-line
-- selected window and drop the received line.
function T.sale_result_acknowledgement_keeps_the_completed_message_window()
  local content = paletteText()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local manifested = manifest()
  local window = windowSpy()
  local draw = BagRenderer.new({
    cacheFs = seedCache(),
    manifest = manifested,
    promptManifest = promptManifest(),
    text = content,
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = SharedImagePoolFake.new(),
    window = window,
    frameIndex = 0,
  })
  local showing = status({
    state = "sale_ack",
    pocket = "medicine",
    saleQuantity = 2,
    saleBalance = 1450,
    saleTotal = 300,
    lowerMessage = {
      visibleText = "Turned over the POTION\nand received $300.",
      full = "Turned over the POTION\nand received $300.",
    },
  })
  admitted(draw, showing, plan(true), { icons = icons() })
  local modal =
    assert(manifested.interactive.overlays.messages.modal.contentRect, "the messages carry the two-line window")
  local selected =
    assert(manifested.interactive.overlays.messages.selected.contentRect, "the messages carry the single-line window")
  local framed
  for _, call in ipairs(window.calls) do
    Assert.isFalse(
      call.box.width == selected.width and call.box.height == selected.height,
      "the kept result never shrinks to the single-line window"
    )
    if call.box.width == modal.width and call.box.height == modal.height then
      framed = call
    end
  end
  framed = assert(framed, "the kept result keeps its two-line window")
  Assert.equal(framed.box.x, modal.x, "the kept result keeps the window origin")
  Assert.equal(framed.box.y, modal.y, "the kept result keeps the window top")
  local first = palettedAt(content, "Turned over the POTION")
  Assert.isTrue(first ~= nil, "the kept result still prints its first line")
  Assert.deepEqual({ x = first.x, y = first.y }, { x = 16, y = 8 }, "the first line keeps its row")
  local second = palettedAt(content, "and received $300.")
  Assert.isTrue(second ~= nil, "the kept result still prints the received line")
  Assert.deepEqual({ x = second.x, y = second.y }, { x = 16, y = 24 }, "the received line keeps its row")
  draw:release()
end

-- The retail sale flow keeps its own full-pane screen through every sale
-- state: the pocket-realized sale quantity screen, never the browse base
-- or the action overlay, and the pocket tab buttons stay hidden with the
-- rest of the tab chrome.
function T.sale_states_keep_the_pocket_realized_sale_screen_without_tabs()
  local content = paletteText()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = composedRenderer(graphics, content)
  local states = {
    sale_quantity = {
      quantity = 1,
      quantityMax = 99,
      saleBalance = 2400,
      saleTotal = 150,
      lowerMessage = { visibleText = "Potion?\nHow many?", full = "Potion?\nHow many?" },
    },
    sale_offer = {
      saleQuantity = 1,
      saleBalance = 2400,
      saleTotal = 150,
      yesNoPrompt = promptStatusAt(200, 48, "yes"),
      lowerMessage = { visibleText = "Offer: 150", full = "Offer: 150" },
    },
  }
  for state, extra in pairs(states) do
    local overrides = { state = state, pocket = "medicine" }
    for key, value in pairs(extra) do
      overrides[key] = value
    end
    local showing = status(overrides)
    Assert.isTrue(prepareBounded(draw, showing, 20), state .. " admits its sale screen")
    clearDraws(graphics)
    draw:draw(showing, plan(true), { icons = icons() })
    Assert.isTrue(
      wasDrawn(graphics, draw._images["overlay:sale:medicine"]),
      state .. " draws its pocket-realized sale screen"
    )
    Assert.isFalse(wasDrawn(graphics, draw._images["strip:medicine"]), state .. " hides the pocket tab buttons")
    Assert.isFalse(
      wasDrawn(graphics, draw._images["background:browse:medicine:base"]),
      state .. " never falls back to the browse base"
    )
    Assert.isFalse(
      wasDrawn(graphics, draw._images["overlay:action:medicine"]),
      state .. " never borrows the action overlay"
    )
  end
  draw:release()
end

-- The retail digit windows always print two glyphs with a leading zero,
-- and they persist through the offer once shown: a single-unit sale
-- skips the picker yet still shows "01" behind its offer.
function T.sale_offer_keeps_zero_padded_digits_for_single_unit_stacks()
  local content = paletteText()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local draw = composedRenderer(graphics, content)
  local showing = status({
    state = "sale_offer",
    saleQuantity = 1,
    saleBalance = 2400,
    saleTotal = 150,
    yesNoPrompt = promptStatusAt(200, 48, "yes"),
    lowerMessage = { visibleText = "Offer: 150", full = "Offer: 150" },
  })
  Assert.isTrue(prepareBounded(draw, showing, 20), "the single-unit offer admits")
  draw:draw(showing, plan(true), { icons = icons() })
  local zero = printedAt(content, "0")
  Assert.isTrue(zero ~= nil, "the tens digit prints its leading zero")
  Assert.deepEqual({ x = zero.x, y = zero.y }, { x = 128, y = 116 }, "the leading zero uses the tens cell")
  local one = printedAt(content, "1")
  Assert.isTrue(one ~= nil, "the ones digit prints")
  Assert.deepEqual({ x = one.x, y = one.y }, { x = 160, y = 116 }, "the ones digit uses the ones cell")
  draw:release()
end

-- The restricted planter Bag draws the generated single-pocket strip
-- rather than a normal pocket strip, and enrolls that strip as demand.
function T.restricted_planter_bag_demands_its_single_pocket_strip()
  local graphics = FakeGraphics({ imageSizes = IMAGE_SIZES })
  local requested = {}
  local manifested = stripManifest()
  manifested.interactive.pocketTabs.singlePocketStrips = {
    items = { image = "bag/single-strip-items.png", width = 256, height = 32 },
    berries = { image = "bag/single-strip-berries.png", width = 256, height = 32 },
  }
  local cache = seedStripCache()
  cache:write("bag/single-strip-items.png", "png-bytes")
  cache:write("bag/single-strip-berries.png", "png-bytes")
  local draw = BagRenderer.new({
    cacheFs = cache,
    manifest = manifested,
    promptManifest = promptManifest(),
    text = text(),
    graphics = graphics,
    heroRenderer = heroSpy(nil),
    imagePool = observingPool(requested),
  })
  local record = status({ pocket = "items", focus = "items", singlePocket = "items" })
  record.selected = nil
  admitted(draw, record, singlePane(), { icons = icons() })
  local strip = assert(draw._images["singleStrip:items"], "the restricted context binds its single-pocket strip")
  Assert.isTrue(wasDrawn(graphics, strip), "the restricted context draws its single-pocket strip")
  Assert.equal(#readPathsContaining(requested, "bag/strip-"), 0, "the restricted demand enrolls no normal pocket strip")
  Assert.isTrue(
    #readPathsContaining(requested, "bag/single-strip-items.png") > 0,
    "the restricted demand enrolls its single-pocket strip"
  )
  draw:release()
end

return { tests = T }
