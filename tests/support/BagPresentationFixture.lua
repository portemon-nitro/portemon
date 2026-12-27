-- Current synthetic bag presentation manifest shared by the tests that
-- need a valid bag artifact: the schema-valid shapes the asset contract
-- requires, with synthetic image paths each consumer seeds itself.
-- Pure manifest data only; consumers own bytes, caches, and publication.

local BagAssetSchema = require("libs.assets.src.BagAssetSchema")
local ModelAsset = require("libs.assets.src.model.ModelAsset")

local BagPresentationFixture = {}

---@param path string
---@return table<string, unknown>
local function bagImageRef(path)
  return { image = path, width = 256, height = 192 }
end

---@param x integer
---@param y integer
---@param width integer
---@param height integer
---@return table<string, integer>
local function bagRect(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

local function bagConstantChannel()
  return { source = "constant", value = 0 }
end

---@param id string
---@param semanticName string
---@return table<string, unknown>
local function bagClip(id, semanticName)
  return {
    id = id,
    name = id,
    category = "joint",
    kind = "trs",
    frameCount = 4,
    tracks = { { target = 0, targetIndex = 0 } },
    semanticNames = { semanticName },
    compiled = {
      anmFlags = 0,
      rotData = {},
      pivotData = { { 0, 0, 0, 0, 0 } },
      targets = {
        {
          nodeIndex = 0,
          channels = {
            trans = { x = bagConstantChannel(), y = bagConstantChannel(), z = bagConstantChannel() },
            rot = bagConstantChannel(),
            scale = { x = bagConstantChannel(), y = bagConstantChannel(), z = bagConstantChannel() },
          },
        },
      },
    },
  }
end

---@return table<string, unknown>
local function bagDynamicMaterial()
  return {
    id = 0,
    name = "widget",
    baseColor = { r = 255, g = 255, b = 255, a = 255 },
    colors = {
      diffuse = { r = 255, g = 255, b = 255 },
      ambient = { r = 255, g = 255, b = 255 },
      specular = { r = 255, g = 255, b = 255 },
      emission = { r = 0, g = 0, b = 0 },
    },
    alphaMode = "opaque",
    polygonMode = "modulation",
    doubleSided = false,
    polygonAlpha = 31,
    texMtxMode = 0,
    texWidth = 64,
    texHeight = 64,
    wrap = { x = "clamp", y = "clamp" },
    flip = { x = false, y = false },
    diffuse = { r = 255, g = 255, b = 255, a = 255 },
  }
end

---@return table<string, unknown>
local function bagMoveSummary()
  return {
    background = bagImageRef("assets/generated/bag/hero-move-summary.g4im"),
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
end

---@param gender string
---@return table<string, unknown>
local function bagHeroDescriptor(gender)
  local clips = {}
  for _, pocket in ipairs(BagAssetSchema.POCKETS) do
    clips[#clips + 1] = bagClip(gender .. ".pose." .. pocket, "pocket." .. pocket .. ".pose")
    clips[#clips + 1] = bagClip(gender .. ".pattern." .. pocket, "pocket." .. pocket .. ".pattern")
  end
  clips[#clips + 1] = bagClip(gender .. ".material", "bag.material")
  return {
    schema = ModelAsset.SCHEMA,
    kind = "nitro-dynamic",
    dynamic = { nodes = {}, transformProgram = {}, batches = {} },
    materials = { bagDynamicMaterial() },
    animations = clips,
  }
end

-- Fresh schema-valid bag manifest on every call: every nested array and
-- map is newly allocated, so callers own the returned graph and may
-- mutate it without affecting later calls.
---@return table<string, unknown>
function BagPresentationFixture.manifest()
  local states = {}
  for _, pocket in ipairs(BagAssetSchema.POCKETS) do
    states[#states + 1] = {
      pocket = pocket,
      pose = "pocket." .. pocket .. ".pose",
      pattern = "pocket." .. pocket .. ".pattern",
    }
  end
  local tabs = {}
  for i = 0, 7 do
    tabs[#tabs + 1] = bagRect(i * 32, 0, 32, 32)
  end
  local tabStrips = {}
  for _, pocket in ipairs(BagAssetSchema.POCKETS) do
    tabStrips[pocket] = { image = "assets/generated/bag/tabs-" .. pocket .. ".g4im", width = 256, height = 32 }
  end
  local slotShapes = {
    { rect = { 0, 32, 128, 42 }, text = { 32, 40, 88, 32 }, center = { 48, 56 } },
    { rect = { 128, 32, 128, 42 }, text = { 160, 40, 88, 32 }, center = { 176, 56 } },
    { rect = { 0, 74, 128, 44 }, text = { 32, 80, 88, 32 }, center = { 48, 96 } },
    { rect = { 128, 74, 128, 44 }, text = { 160, 80, 88, 32 }, center = { 176, 96 } },
    { rect = { 0, 118, 128, 36 }, text = { 32, 120, 88, 32 }, center = { 48, 136 } },
    { rect = { 128, 118, 128, 36 }, text = { 160, 120, 88, 32 }, center = { 176, 136 } },
  }
  local slots = {}
  for _, shape in ipairs(slotShapes) do
    slots[#slots + 1] = {
      rect = bagRect(shape.rect[1], shape.rect[2], shape.rect[3], shape.rect[4]),
      textRect = bagRect(shape.text[1], shape.text[2], shape.text[3], shape.text[4]),
      iconCenter = { x = shape.center[1], y = shape.center[2] },
      nameAt = { x = 0, y = 0 },
      quantityAt = { x = 48, y = 16 },
    }
  end
  local backgrounds = {}
  for _, state in ipairs({ "actionOverlay", "quantityOverlay" }) do
    local overlayName = state == "actionOverlay" and "action" or "quantity"
    local pockets = {}
    for _, pocket in ipairs(BagAssetSchema.POCKETS) do
      pockets[pocket] =
        bagImageRef("assets/generated/bag/background-" .. overlayName .. "-overlay-" .. pocket .. ".g4im")
    end
    backgrounds[state] = pockets
  end
  do
    local pockets = {}
    for _, pocket in ipairs(BagAssetSchema.POCKETS) do
      pockets[pocket] = bagImageRef("assets/generated/bag/background-sale-quantity-" .. pocket .. ".g4im")
    end
    backgrounds.saleOverlay = pockets
  end
  do
    local pockets = {}
    for _, pocket in ipairs(BagAssetSchema.POCKETS) do
      pockets[pocket] = bagImageRef("assets/generated/bag/background-sale-quantity-" .. pocket .. ".g4im")
    end
    backgrounds.saleOverlay = pockets
  end
  do
    local move = {}
    for _, pocket in ipairs(BagAssetSchema.POCKETS) do
      local counts = {}
      for count = 0, 4 do
        counts[count] = bagImageRef("assets/generated/bag/background-move-" .. pocket .. "-count-" .. count .. ".g4im")
      end
      counts[5] = counts[0]
      counts[6] = counts[0]
      move[pocket] = counts
    end
    backgrounds.move = move
  end
  do
    local images = {}
    for _, pocket in ipairs(BagAssetSchema.POCKETS) do
      images[pocket] = {
        low = { image = "assets/generated/bag/move-marker-" .. pocket .. "-low.g4im", width = 128, height = 48 },
        high = { image = "assets/generated/bag/move-marker-" .. pocket .. "-high.g4im", width = 128, height = 48 },
      }
    end
    backgrounds.moveMarker = {
      images = images,
      rects = {
        bagRect(0, 32, 128, 48),
        bagRect(128, 32, 128, 48),
        bagRect(0, 72, 128, 48),
        bagRect(128, 72, 128, 48),
        bagRect(0, 112, 128, 48),
        bagRect(128, 112, 128, 48),
      },
    }
  end
  do
    local browse = {}
    for _, pocket in ipairs(BagAssetSchema.POCKETS) do
      local rows = {}
      for row = 0, 2 do
        rows[#rows + 1] = {
          image = "assets/generated/bag/background-browse-row-" .. pocket .. "-" .. row .. ".g4im",
          width = 124,
          height = 38,
        }
      end
      browse[pocket] = {
        base = bagImageRef("assets/generated/bag/background-browse-base-" .. pocket .. ".g4im"),
        rows = rows,
      }
    end
    backgrounds.browse = browse
    backgrounds.browseCells = {
      bagRect(2, 37, 124, 38),
      bagRect(130, 37, 124, 38),
      bagRect(2, 77, 124, 38),
      bagRect(130, 77, 124, 38),
      bagRect(2, 117, 124, 38),
      bagRect(130, 117, 124, 38),
    }
  end
  local function framingRecord()
    return { angleXDegrees = 328.4, angleYDegrees = 28.3, distance = 21.2, modelY = -2.8 }
  end
  local framingByGender = {}
  for _, gender in ipairs({ "male", "female" }) do
    local records = {}
    for _, pocket in ipairs(BagAssetSchema.POCKETS) do
      records[pocket] = framingRecord()
    end
    framingByGender[gender] = records
  end
  return {
    schema = BagAssetSchema.SCHEMA,
    logicalSize = { width = 256, height = 192 },
    hero = {
      background = {
        male = bagImageRef("assets/generated/bag/hero-male.g4im"),
        female = bagImageRef("assets/generated/bag/hero-female.g4im"),
      },
      description = {
        frame = {
          image = "assets/generated/bag/description-frame.g4im",
          rect = bagRect(0, 144, 256, 48),
        },
        textRect = bagRect(20, 144, 228, 40),
      },
      moveSummary = bagMoveSummary(),
      model = { male = bagHeroDescriptor("male"), female = bagHeroDescriptor("female") },
      animations = {
        states = states,
        material = { male = "male.material", female = "female.material" },
      },
      presentation = {
        camera = {
          target = { x = 0, y = 0, z = 0 },
          distance = 339.9,
          angleXDegrees = 328.4,
          angleYDegrees = 28.3,
          perspectiveType = 0,
          perspectiveAngle = 256,
          clipNear = 123.0,
          clipFar = 1700.0,
        },
        transform = {
          translation = { x = 0, y = -45, z = 0 },
          rotation = { 1, 0, 0, 0, 1, 0, 0, 0, 1 },
          scale = { x = 1, y = 1, z = 1 },
        },
        lights = {
          count = 4,
          color = { r = 31, g = 31, b = 31 },
          vectors = {
            { x = 1, y = 0, z = 0 },
            { x = 1, y = 0, z = 0 },
            { x = 1, y = 0, z = 0 },
            { x = 1, y = 0, z = 0 },
          },
        },
        materials = {
          diffuse = { r = 15, g = 15, b = 15 },
          ambient = { r = 10, g = 10, b = 10 },
          specular = { r = 15, g = 15, b = 15 },
          emission = { r = 15, g = 15, b = 15 },
        },
        framing = {
          transitionTicks = 7,
          baseline = { male = framingRecord(), female = framingRecord() },
          byGender = framingByGender,
        },
        edgeColors = {
          { r = 10, g = 10, b = 10 },
          { r = 15, g = 9, b = 4 },
          { r = 20, g = 20, b = 20 },
          { r = 0, g = 0, b = 0 },
          { r = 0, g = 0, b = 0 },
          { r = 0, g = 0, b = 0 },
          { r = 0, g = 0, b = 0 },
          { r = 0, g = 0, b = 0 },
        },
      },
    },
    interactive = {
      backgrounds = backgrounds,
      sale = {
        pressTicks = 2,
        digits = { bagRect(128, 112, 16, 24), bagRect(160, 112, 16, 24) },
        controls = {
          { delta = 10, role = "increment", center = { x = 136, y = 104 }, hitRect = bagRect(120, 88, 32, 24) },
          { delta = 1, role = "increment", center = { x = 168, y = 104 }, hitRect = bagRect(152, 88, 32, 24) },
          { delta = -10, role = "decrement", center = { x = 136, y = 152 }, hitRect = bagRect(120, 136, 32, 24) },
          { delta = -1, role = "decrement", center = { x = 168, y = 152 }, hitRect = bagRect(152, 136, 32, 24) },
        },
        confirm = {
          visual = bagImageRef("assets/generated/bag/quantity-confirm.g4im"),
          center = { x = 136, y = 176 },
          hitRect = bagRect(96, 168, 78, 24),
          labelAt = { x = 117, y = 168 },
        },
        cancel = {
          visual = bagImageRef("assets/generated/bag/quantity-cancel.g4im"),
          center = { x = 224, y = 176 },
          hitRect = bagRect(178, 168, 78, 24),
          labelAt = { x = 197, y = 168 },
        },
        selectedItem = {
          iconCenter = { x = 86, y = 76 },
          textRect = bagRect(96, 56, 88, 32),
          nameAt = { x = 0, y = 0 },
          quantityAt = { x = 48, y = 16 },
        },
        money = {
          x = 0,
          y = 16,
          width = 60,
          height = 16,
          fontId = 0,
          textX = 0,
          textY = 0,
          alignment = "right",
          paletteRole = "foreground",
        },
        total = {
          x = 192,
          y = 112,
          width = 64,
          height = 24,
          fontId = 0,
          textX = 0,
          textY = 4,
          alignment = "right",
          paletteRole = "foreground",
        },
        compactPrompt = { x = 200, y = 48, shape = "compact", initialSelection = "yes" },
        moneyLabelAt = { x = 4, y = 0 },
        labels = { money = "Money", sell = "SELL" },
        messages = {
          notSellable = { segments = { { kind = "item" }, { kind = "text", value = " cannot be sold." } } },
          quantity = { segments = { { kind = "item" }, { kind = "text", value = "? Quantity?" } } },
          offer = { segments = { { kind = "text", value = "Offer: " }, { kind = "total" } } },
          result = {
            segments = {
              { kind = "quantity" },
              { kind = "text", value = " " },
              { kind = "item" },
              { kind = "text", value = " sold for " },
              { kind = "total" },
            },
          },
        },
      },
      pocketTabs = {
        rects = tabs,
        strips = tabStrips,
        singlePocketStrips = {
          items = { image = "assets/generated/bag/tabs-single-items.g4im", width = 256, height = 32 },
          berries = { image = "assets/generated/bag/tabs-single-berries.g4im", width = 256, height = 32 },
        },
      },
      focus = {
        tabs = {
          visual = { image = "assets/generated/bag/focus-tabs.g4im", width = 32, height = 32 },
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
          visual = { image = "assets/generated/bag/focus-items.g4im", width = 96, height = 40 },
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
          visual = { image = "assets/generated/bag/focus-cancel.g4im", width = 64, height = 24 },
          target = { x = 224, y = 176 },
        },
        actions = {
          visual = { image = "assets/generated/bag/focus-actions.g4im", width = 96, height = 24 },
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
          slot1 = { image = "assets/generated/bag/registration-slot-1.g4im", width = 40, height = 16 },
          slot2 = { image = "assets/generated/bag/registration-slot-2.g4im", width = 40, height = 16 },
          offset = { x = 0, y = 16 },
        },
      },
      pageIndicator = { rect = bagRect(80, 168, 56, 16), textAt = { x = 0, y = 0 } },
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
        rect = bagRect(192, 168, 64, 24),
        textRect = bagRect(192, 168, 56, 16),
        labelRect = bagRect(200, 168, 48, 16),
      },
      text = {
        actions = {
          toss = "TOSS",
          move = "MOVE",
          register = "REGISTER",
          unregister = "DESELECT",
          cancel = "CANCEL",
          confirm = "YES",
          use = "USE",
          give = "GIVE",
        },
        movePrompt = {
          segments = { { kind = "text", value = "Move " }, { kind = "item" }, { kind = "text", value = "?" } },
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
        berryPotsCannotChoose = {
          segments = {
            { kind = "text", value = "You cannot choose " },
            { kind = "item" },
            { kind = "text", value = "." },
          },
        },
      },
      selectionEntry = {
        frames = {
          {
            image = "assets/generated/bag/selection-entry-0.g4im",
            width = 32,
            height = 32,
            durationTicks = 1,
          },
          {
            image = "assets/generated/bag/selection-entry-1.g4im",
            width = 32,
            height = 32,
            durationTicks = 2,
          },
        },
        playback = "once",
        totalTicks = 3,
      },
      overlays = {
        actionMenu = {
          face = bagImageRef("assets/generated/bag/action-face.g4im"),
          slots = {
            { center = { x = 48, y = 144 }, textRect = bagRect(8, 136, 80, 16), hitRect = bagRect(0, 128, 94, 32) },
            { center = { x = 144, y = 144 }, textRect = bagRect(104, 136, 80, 16), hitRect = bagRect(96, 128, 96, 32) },
            { center = { x = 48, y = 176 }, textRect = bagRect(8, 168, 80, 16), hitRect = bagRect(0, 160, 94, 32) },
            { center = { x = 144, y = 176 }, textRect = bagRect(104, 168, 80, 16), hitRect = bagRect(96, 160, 96, 32) },
          },
        },
        quantity = {
          digits = { bagRect(128, 112, 16, 24), bagRect(160, 112, 16, 24), bagRect(192, 112, 16, 24) },
          controls = {
            { delta = 100, role = "increment", center = { x = 136, y = 104 }, hitRect = bagRect(120, 88, 32, 24) },
            { delta = 10, role = "increment", center = { x = 168, y = 104 }, hitRect = bagRect(152, 88, 32, 24) },
            { delta = 1, role = "increment", center = { x = 200, y = 104 }, hitRect = bagRect(184, 88, 32, 24) },
            { delta = -100, role = "decrement", center = { x = 136, y = 152 }, hitRect = bagRect(120, 136, 32, 24) },
            { delta = -10, role = "decrement", center = { x = 168, y = 152 }, hitRect = bagRect(152, 136, 32, 24) },
            { delta = -1, role = "decrement", center = { x = 200, y = 152 }, hitRect = bagRect(184, 136, 32, 24) },
          },
          visuals = {
            increment = {
              normal = bagImageRef("assets/generated/bag/quantity-increment-normal.g4im"),
              pressed = bagImageRef("assets/generated/bag/quantity-increment-pressed.g4im"),
            },
            decrement = {
              normal = bagImageRef("assets/generated/bag/quantity-decrement-normal.g4im"),
              pressed = bagImageRef("assets/generated/bag/quantity-decrement-pressed.g4im"),
            },
          },
          pressTicks = 2,
          confirm = {
            visual = bagImageRef("assets/generated/bag/quantity-confirm.g4im"),
            center = { x = 136, y = 176 },
            hitRect = bagRect(96, 168, 78, 24),
            labelAt = { x = 117, y = 168 },
          },
          cancel = {
            visual = bagImageRef("assets/generated/bag/quantity-cancel.g4im"),
            center = { x = 224, y = 176 },
            labelAt = { x = 197, y = 168 },
          },
          cancelHitRect = bagRect(178, 168, 78, 24),
        },
        descriptionFallback = { frame = bagRect(0, 144, 256, 48), textRect = bagRect(20, 144, 228, 40) },
        tossPrompt = { x = 200, y = 48, shape = "compact", initialSelection = "yes" },
        selectedItem = {
          iconCenter = { x = 86, y = 76 },
          textRect = bagRect(96, 56, 88, 32),
          nameAt = { x = 0, y = 0 },
          quantityAt = { x = 48, y = 16 },
        },
        messages = {
          selected = { contentRect = bagRect(16, 8, 216, 16) },
          modal = { contentRect = bagRect(16, 8, 216, 32) },
          wide = { contentRect = bagRect(88, 8, 144, 32) },
        },
      },
      feedback = {
        totalTicks = 4,
        actionFace = {
          normal = bagImageRef("assets/generated/bag/action-face.g4im"),
          selected = bagImageRef("assets/generated/bag/action-face-selected.g4im"),
        },
        cancelFace = {
          normal = bagImageRef("assets/generated/bag/cancel-face.g4im"),
          selected = bagImageRef("assets/generated/bag/cancel-face-selected.g4im"),
        },
        quantityConfirm = {
          normal = bagImageRef("assets/generated/bag/quantity-confirm.g4im"),
          selected = bagImageRef("assets/generated/bag/quantity-confirm-selected.g4im"),
        },
        quantityCancel = {
          normal = bagImageRef("assets/generated/bag/quantity-cancel.g4im"),
          selected = bagImageRef("assets/generated/bag/quantity-cancel-selected.g4im"),
        },
        pagePrevious = {
          normal = bagImageRef("assets/generated/bag/page-arrow-previous.g4im"),
          selected = bagImageRef("assets/generated/bag/page-arrow-previous-selected.g4im"),
        },
        pageNext = {
          normal = bagImageRef("assets/generated/bag/page-arrow-next.g4im"),
          selected = bagImageRef("assets/generated/bag/page-arrow-next-selected.g4im"),
        },
      },
      moveTransition = {
        unchanged = {
          frames = {
            {
              image = "assets/generated/bag/move-unchanged-0.g4im",
              width = 32,
              height = 32,
              durationTicks = 2,
            },
          },
          playback = "once",
          totalTicks = 2,
        },
        changed = {
          frames = {
            {
              image = "assets/generated/bag/move-changed-0.g4im",
              width = 32,
              height = 32,
              durationTicks = 3,
            },
          },
          playback = "once",
          totalTicks = 3,
        },
      },
      moveCursor = {
        original = bagImageRef("assets/generated/bag/move-cursor-original.g4im"),
        candidate = bagImageRef("assets/generated/bag/move-cursor-candidate.g4im"),
      },
    },
  }
end

return BagPresentationFixture
