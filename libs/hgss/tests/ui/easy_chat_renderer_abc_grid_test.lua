-- ABC initial grid geometry: all 27 initials draw exactly once at
-- distinct anchors spread across rows from their authored grid cells.
-- Synthetic menu and recording text owner; no ROM data, no love, no GPU.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local EasyChatRenderer = require("libs.hgss.src.ui.EasyChatRenderer")

local T = {
  metadata = {
    tags = { "easychat" },
  },
  tests = {},
}

local function textOwner(positions)
  return {
    fontDef = {
      glyphs = {},
      letterSpacing = 0,
      palette = { { r = 1, g = 1, b = 1 }, { r = 1, g = 1, b = 1 }, { r = 0, g = 0, b = 0 }, { r = 0, g = 0, b = 0 } },
    },
    _graphics = {
      newQuad = function()
        return {}
      end,
    },
    drawLineWithPalette = function(_, tokens, x, y, _)
      if type(tokens) == "table" and #tokens > 0 then
        positions[#positions + 1] = { x = x, y = y }
      end
    end,
    lineWidth = function()
      return 0
    end,
  }
end

---@return table v2 manifest double with the roles the grid surface draws
local function manifestDouble()
  local layers = {}
  for _, role in ipairs({
    "controlsBackdrop",
    "categoryPlane",
    "controlsSentence",
    "informationPage",
    "informationSentence",
  }) do
    layers[role] = { image = "assets/generated/easy-chat/test-" .. role .. ".g4im", width = 256, height = 192 }
  end
  local patches = {}
  for _, role in ipairs({
    "mainButtons",
    "mainButtonsClear",
    "listButton",
    "listButtonClear",
    "groupSelected",
    "groupNormal",
    "abcSelected",
    "abcNormal",
  }) do
    patches[role] =
      { image = "assets/generated/easy-chat/test-" .. role .. ".g4im", width = 8, height = 8, x = 0, y = 0 }
  end
  local sequences = {}
  for _, role in ipairs({
    "wordSlotCursorActive",
    "wordSlotCursorInactive",
    "mainButtonCursorActive",
    "mainButtonCursorInactive",
    "categoryCursorActive",
    "initialCursorActive",
    "listWordCursorActive",
    "sentenceCursorActive",
    "sentenceCursorInactive",
    "backCursor",
    "sliderThumb",
    "templateArrowLeft",
    "templateArrowRight",
    "sliderBar",
    "listArrowUp",
    "listArrowDown",
  }) do
    sequences[role] = {
      playMode = "forward_loop",
      loopStartFrameIdx = 0,
      frames = {
        {
          image = "assets/generated/easy-chat/test-" .. role .. ".g4im",
          width = 8,
          height = 8,
          offsetX = 0,
          offsetY = 0,
          duration = 4,
        },
      },
    }
  end
  local function rgb()
    return { r = 255, g = 255, b = 255 }
  end
  local function triple()
    return { foreground = rgb(), shadow = rgb(), background = { r = 0, g = 0, b = 0, a = 1 } }
  end
  local colors = {
    controlsBackdrop = rgb(),
    informationBackdrop = rgb(),
    sentenceFill = rgb(),
    slotFill = rgb(),
    literal = triple(),
    word = triple(),
    instruction = triple(),
    buttons = triple(),
    categoryEnabled = triple(),
    categoryDisabled = triple(),
    listWord = triple(),
    tab = triple(),
  }
  local variants = {}
  for _ = 1, 6 do
    variants[#variants + 1] = { layers = layers, patches = patches, colors = colors }
  end
  return { schema = "hgss-easy-chat-ui-v2", variants = variants, sequences = sequences }
end

---@param manifest table staged manifest double
---@param graphics table FakeGraphics namespace owning the scratch surface
---@return table<string, table> handle per referenced image path
local function handlesFor(manifest, graphics)
  local images = {}
  local function collect(node)
    if type(node) ~= "table" then
      return
    end
    if type(node.image) == "string" then
      if images[node.image] == nil then
        images[node.image] = { image = graphics.newImage() }
      end
      return
    end
    for key, value in pairs(node) do
      if key ~= "image" then
        collect(value)
      end
    end
  end
  collect(manifest)
  return images
end

local function windowDouble()
  return {
    drawWindow = function() end,
  }
end

local function placement()
  local rect = { x = 0, y = 0, width = 256, height = 192 }
  return { frame = rect, origin = { x = 0, y = 0 }, clipRect = rect, scale = 1 }
end

function T.tests.abc_initials_draw_once_each_on_distinct_grid_rows()
  local positions = {}
  local text0 = textOwner(positions)
  local graphics = FakeGraphics.new()
  local manifest = manifestDouble()
  local renderer = EasyChatRenderer.new({
    manifest = manifest,
    images = handlesFor(manifest, graphics),
    graphics = graphics,
    text0 = text0,
    text1 = textOwner({}),
    text4 = textOwner({}),
    window = windowDouble(),
    prompt = { draw = function() end },
  })
  local initials, grid = {}, {}
  for index = 1, 27 do
    initials[index] = { labelTokens = { { kind = "glyph", code = 1 } } }
    grid[index] = { x = ((index - 1) % 9) * 8, y = math.floor((index - 1) / 9) * 24 }
  end
  local status = {
    view = {
      mode = 0,
      time = 0,
      spriteTicks = {
        wordSlotCursorActive = 0,
        mainButtonCursorActive = 0,
        categoryCursorActive = 0,
        initialCursorActive = 0,
        listWordCursorActive = 0,
        sentenceCursorActive = 0,
        backCursor = 0,
      },
      sentenceLayout = {
        window = { x = 24, y = 8, width = 216, height = 32 },
        runs = {},
        slots = {},
      },
      words = {},
      panels = {
        sentence = {
          mainOffsetY = 48,
          subOffsetY = -144,
          windowMask = "browse",
          words = { 0xFFFF, 0xFFFF },
          cursorVisible = false,
          cursorActive = true,
          sliderVisible = false,
        },
        category = {
          visible = true,
          offsetX = 252,
          offsetY = 16,
          brightness = 0,
          alpha = 16,
          cursorVisible = true,
          tab = "abc",
          selection = 0,
        },
        list = {
          visible = false,
          alpha = 16,
          topRow = 0,
          scrollOffsetY = 0,
          firstRow = 0,
          lastRow = 0,
          cursorVisible = false,
          arrowsVisible = { up = false, down = false },
          row = 0,
          col = 0,
          onCancel = false,
          tab = "abc",
          selection = 0,
        },
        chrome = { tab = "abc", mainButtons = false, listButton = true, messageWindow = "narrow" },
      },
    },
    catalog = {},
    assets = {
      menu = { groups = {}, initials = initials, grid = grid },
      interface = {
        tabs = {},
        buttons = {},
        ordinary = { { kind = "glyph", code = 3 } },
        categoryEmpty = {},
        prompts = {},
      },
    },
    brightness = 0,
  }
  local plan = {
    panes = {
      { id = "information", placement = placement() },
      { id = "controls", placement = placement() },
    },
  }
  renderer:drawPair(graphics, status, plan)
  Assert.equal(#positions, 54, "all 27 initials draw their main and wrapped copies")
  local rows, cells = {}, {}
  for _, pos in ipairs(positions) do
    rows[pos.y] = true
    -- The 512-wide wrap draws every label twice; normalize the wrapped
    -- copy so distinct grid anchors stay 27.
    local nx = ((pos.x % 512) + 512) % 512
    cells[nx .. "," .. pos.y] = true
  end
  local rowCount, pairCount = 0, 0
  for _ in pairs(rows) do
    rowCount = rowCount + 1
  end
  for _ in pairs(cells) do
    pairCount = pairCount + 1
  end
  Assert.isTrue(rowCount >= 3, "the authored grid spreads initials across rows (" .. rowCount .. ")")
  Assert.equal(pairCount, 27, "every initial owns a distinct grid anchor")
  -- The first cell anchors its label at the source map position: window
  -- tile (34,10) plus the grid (x+3,y), negated by the ABC bg scroll.
  -- Cell (0,0) prints at 272+0+3-252=23, y=64.
  Assert.equal(positions[1].x, 23, "the first initial anchors at its grid cell")
  Assert.equal(positions[1].y, 64, "the first initial anchors at its grid row")
  renderer:dispose()
end

return T
