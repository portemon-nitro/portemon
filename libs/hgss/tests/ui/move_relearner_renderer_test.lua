-- Move reminder renderer contracts over recording image collaborators: the
-- bottom screen copies only the used button-sheet rectangles to their source
-- destination tiles, draws the selected move's category icon at its source
-- anchor, and shows the scroll arrows only while the list can scroll.

local Assert = require("tests.support.Assert")
local MoveRelearnerRenderer = require("libs.hgss.src.ui.MoveRelearnerRenderer")

local T = {}

local function manifest()
  local function box(x, y, width, height)
    return { x = x, y = y, width = width, height = height }
  end
  return {
    main = { image = "main", width = 256, height = 256 },
    sub = { image = "sub", width = 256, height = 256 },
    buttons = { image = "buttons", width = 128, height = 128 },
    scrollArrows = {
      up = { image = "arrow-up", width = 40, height = 24 },
      down = { image = "arrow-down", width = 40, height = 24 },
    },
    windows = {
      categoryLabel = box(136, 32, 48, 16),
      powerLabel = box(136, 48, 48, 16),
      accuracyLabel = box(136, 64, 64, 16),
      power = box(224, 48, 24, 16),
      accuracy = box(224, 64, 24, 16),
      description = box(136, 80, 120, 80),
      message = box(16, 152, 216, 32),
      title = box(8, 0, 240, 24),
      teach = box(120, 168, 64, 24),
      returnButton = box(192, 168, 64, 24),
      list = box(40, 32, 80, 128),
      knownTitle = box(8, 0, 160, 24),
      knownMoves = box(152, 40, 80, 128),
      monName = box(16, 40, 72, 64),
      promptYes = box(208, 80, 48, 32),
      promptNo = box(208, 112, 48, 32),
    },
    messages = {
      { id = 22, text = "CATEGORY" },
      { id = 23, text = "POWER" },
      { id = 24, text = "ACCURACY" },
      { id = 25, text = "PP" },
      { id = 34, text = "RETURN" },
      { id = 35, text = "TEACH" },
    },
  }
end

local function row(move, label)
  return {
    move = move,
    label = label,
    type = "normal",
    category = "physical",
    power = 35,
    accuracy = 95,
    description = "A physical attack.",
    pp = 35,
    maxPp = 35,
  }
end

local function snapshot(fields)
  local base = {
    kind = "move_relearner",
    mode = "tutor",
    phase = "input",
    frame = 0,
    nickname = "PIDGEY",
    speciesName = "PIDGEY",
    level = 8,
    cursor = 0,
    scrollOffset = 0,
    moves = { row("TACKLE", "Tackle"), row("GUST", "Gust") },
    visible = { 1, 2 },
    known = {},
    question = nil,
    selected = nil,
    learnButton = true,
    flash = nil,
    message = nil,
    done = false,
  }
  for key, value in pairs(fields or {}) do
    base[key] = value
  end
  return base
end

local function scene()
  local recorded = { quads = {}, images = {} }
  local function fakeImage(path, width, height)
    return {
      width = width,
      height = height,
      draw = function(_, _, x, y)
        recorded.images[#recorded.images + 1] = { path = path, x = x, y = y }
      end,
      drawQuad = function(_, _, quad, x, y)
        recorded.quads[#recorded.quads + 1] = {
          path = path,
          sx = quad.x,
          sy = quad.y,
          sw = quad.w,
          sh = quad.h,
          dx = x,
          dy = y,
        }
      end,
    }
  end
  local images = {
    main = fakeImage("main", 256, 256),
    sub = fakeImage("sub", 256, 256),
    buttons = fakeImage("buttons", 128, 128),
    ["arrow-up"] = fakeImage("arrow-up", 40, 24),
    ["arrow-down"] = fakeImage("arrow-down", 40, 24),
    ["cat-physical"] = fakeImage("cat-physical", 32, 16),
  }
  local graphics = {
    setColor = function() end,
    newQuad = function(x, y, w, h)
      return { x = x, y = y, w = w, h = h }
    end,
  }
  local text = {
    windowBackgroundColor = function()
      return { 0, 0, 0 }
    end,
    drawTextWithPalette = function() end,
    drawFocusIndicator = function() end,
  }
  local renderer = MoveRelearnerRenderer.new({
    graphics = graphics,
    manifest = manifest(),
    images = images,
    picture = { page = "main", frame = { x = 0, y = 0, width = 8, height = 8 } },
    measureDisplay = function()
      return {}
    end,
    text = text,
    moveIcons = {
      categories = {
        physical = { image = "cat-physical", width = 32, height = 16, offset = { x = -16, y = -8 } },
      },
    },
  })
  return renderer, recorded
end

local function findQuad(recorded, path, dx, dy)
  for _, entry in ipairs(recorded.quads) do
    if entry.path == path and entry.dx == dx and entry.dy == dy then
      return entry
    end
  end
  return nil
end

local function findImage(recorded, path)
  for _, entry in ipairs(recorded.images) do
    if entry.path == path then
      return entry
    end
  end
  return nil
end

function T.row_backgrounds_copy_the_used_source_strips_to_their_destination_tiles()
  local renderer, recorded = scene()
  renderer:drawPane(snapshot(), "sub")
  local selected = assert(findQuad(recorded, "buttons", 0, 32), "the first row background draws at y 32")
  Assert.deepEqual(
    { selected.sx, selected.sy, selected.sw, selected.sh },
    { 0, 64, 128, 32 },
    "the focused row uses the selected strip"
  )
  local normal = assert(findQuad(recorded, "buttons", 0, 64), "the second row background draws at y 64")
  Assert.deepEqual(
    { normal.sx, normal.sy, normal.sw, normal.sh },
    { 0, 0, 128, 32 },
    "a populated unfocused row uses the normal strip"
  )
  local empty = assert(findQuad(recorded, "buttons", 0, 96), "the third row background draws at y 96")
  Assert.deepEqual(
    { empty.sx, empty.sy, empty.sw, empty.sh },
    { 0, 32, 128, 32 },
    "rows past the list use the empty strip"
  )
  Assert.notNil(findQuad(recorded, "buttons", 0, 128), "the fourth row background draws at y 128")
  Assert.isNil(findQuad(recorded, "buttons", 0, 0), "the full sheet never draws at the origin")
end

function T.buttons_draw_only_their_destination_rectangles_with_the_active_teach_strip()
  local renderer, recorded = scene()
  renderer:drawPane(snapshot({ learnButton = true }), "sub")
  local teach = assert(findQuad(recorded, "buttons", 120, 160), "TEACH draws at its destination tile")
  Assert.deepEqual(
    { teach.sx, teach.sy, teach.sw, teach.sh },
    { 64, 96, 64, 32 },
    "an active TEACH button uses the active source strip"
  )
  local returnButton = assert(findQuad(recorded, "buttons", 192, 160), "RETURN draws at its destination tile")
  Assert.deepEqual(
    { returnButton.sx, returnButton.sy, returnButton.sw, returnButton.sh },
    { 64, 96, 64, 32 },
    "RETURN uses the active source strip"
  )
  recorded.quads = {}
  renderer:drawPane(snapshot({ learnButton = false }), "sub")
  local inactive = assert(findQuad(recorded, "buttons", 120, 160), "inactive TEACH draws at its destination tile")
  Assert.deepEqual(
    { inactive.sx, inactive.sy, inactive.sw, inactive.sh },
    { 0, 96, 64, 32 },
    "an inactive TEACH button uses the inactive source strip"
  )
end

function T.category_icon_draws_in_the_category_row()
  local renderer, recorded = scene()
  renderer:drawPane(snapshot(), "sub")
  local icon = assert(findImage(recorded, "cat-physical"), "the selected move's category icon draws")
  Assert.equal(icon.x, 220, "the category icon keeps its source anchor plus offset")
  Assert.equal(icon.y, 32, "the category icon sits in the category row")
end

function T.scroll_arrows_draw_only_for_scrollable_directions()
  local renderer, recorded = scene()
  local moves = {
    row("A", "A"),
    row("B", "B"),
    row("C", "C"),
    row("D", "D"),
    row("E", "E"),
    row("F", "F"),
  }
  renderer:drawPane(snapshot({ moves = moves, scrollOffset = 0 }), "sub")
  local down = assert(findImage(recorded, "arrow-down"), "the down arrow draws while more rows follow")
  Assert.deepEqual({ down.x, down.y }, { 0, 168 }, "the down arrow keeps its source placement")
  Assert.isNil(findImage(recorded, "arrow-up"), "the up arrow hides at the top of the list")
  recorded.images = {}
  renderer:drawPane(snapshot({ moves = moves, scrollOffset = 1 }), "sub")
  local up = assert(findImage(recorded, "arrow-up"), "the up arrow draws after scrolling down")
  Assert.deepEqual({ up.x, up.y }, { 40, 168 }, "the up arrow keeps its source placement")
  Assert.notNil(findImage(recorded, "arrow-down"), "the down arrow stays while rows remain below")
  recorded.images = {}
  renderer:drawPane(snapshot({ moves = moves, scrollOffset = 2 }), "sub")
  Assert.notNil(findImage(recorded, "arrow-up"), "the up arrow remains after further scrolling")
  Assert.isNil(findImage(recorded, "arrow-down"), "the down arrow hides at the end of the list")
end

return { tests = T }
