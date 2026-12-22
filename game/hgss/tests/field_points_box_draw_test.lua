-- The transient points window draw path: the shared symmetric
-- application/menu border around the 10x2-tile content box, with every
-- currency row anchored at the native top-left corner.

local Assert = require("tests.support.Assert")
local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local FieldPointsBox = require("game.hgss.src.field.FieldPointsBox")
local FieldState = require("game.hgss.src.field.FieldState")

local T = {}

local function drawPointsBox(snapshot)
  local calls = { order = {} }
  local graphics = {
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function() end,
    scale = function() end,
    setColor = function(r, g, b, a)
      calls.color = { r = r, g = g, b = b, a = a }
    end,
    rectangle = function(mode, x, y, width, height)
      calls[#calls + 1] = { kind = "fill", mode = mode, x = x, y = y, width = width, height = height, color = calls.color }
      calls.order[#calls.order + 1] = "fill"
    end,
  }
  local windowRenderer = {
    drawWindow = function(_, box, frameIndex, backgroundColor)
      calls[#calls + 1] = {
        kind = "window",
        box = box,
        frameIndex = frameIndex,
        backgroundColor = backgroundColor,
      }
      calls.order[#calls.order + 1] = "window"
    end,
    drawApplicationFrame = function(_, box, frameIndex)
      calls[#calls + 1] = { kind = "frame", box = box, frameIndex = frameIndex }
      calls.order[#calls.order + 1] = "frame"
    end,
  }
  local textRenderer = {
    textWidth = function(_, text)
      return #text * 8
    end,
    windowBackgroundColor = function()
      return { 0.9, 0.8, 0.7, 1 }
    end,
    drawText = function(_, text, x, y)
      calls[#calls + 1] = { kind = "text", text = text, x = x, y = y }
      calls.order[#calls.order + 1] = "text"
    end,
  }
  local runtime = {
    pointsBox = {
      snapshot = function()
        return snapshot
      end,
    },
    viewport = {
      referenceFrame = { x = 0, y = 0, width = 256, height = 192 },
    },
    fieldUiPlacement = function(_, _, _, _)
      return {
        frame = { x = 0, y = 0, width = 256, height = 192 },
        scale = 1,
      }
    end,
  }
  local state = setmetatable({ runtime = runtime }, { __index = FieldState })
  local priorLove = love
  love = { graphics = graphics }
  local ok, err = pcall(function()
    FieldState._drawPointsBox(state, {
      windowRenderer = windowRenderer,
      textRenderer = textRenderer,
      applicationFrameIndex = 4,
    })
  end)
  love = priorLove
  if not ok then
    error(err, 0)
  end
  return calls
end

local function find(calls, kind)
  for _, call in ipairs(calls) do
    if call.kind == kind then
      return call
    end
  end
  return nil
end

function T.coin_counter_uses_the_mirrored_menu_frame_at_the_top_left_corner()
  local insets = ApplicationLayout.applicationFrameInsets()
  local calls = drawPointsBox({
    visible = true,
    tileX = 20,
    tileY = 2,
    displayedValue = 1500,
    valueText = " 1500",
    text = " 1500 Coins",
  })
  local frame = assert(find(calls, "frame"), "the coin counter draws the shared application frame")
  Assert.isNil(find(calls, "window"), "the old asymmetric dialogue frame is not used")
  local contentBox = { x = insets.left, y = insets.top, width = FieldPointsBox.WIDTH, height = FieldPointsBox.HEIGHT }
  Assert.deepEqual(frame.box, contentBox, "the coin counter anchors its content at the native top-left inset")
  Assert.equal(frame.frameIndex, 4, "the player's selected menu frame dresses the points window")
  -- The application frame is a border around caller-owned content: the
  -- points box fills its content area before painting the border.
  local fill = assert(find(calls, "fill"), "the content box is filled before the border")
  Assert.equal(fill.mode, "fill")
  Assert.deepEqual(
    { x = fill.x, y = fill.y, width = fill.width, height = fill.height },
    contentBox,
    "the fill covers the content box inside the border"
  )
  Assert.deepEqual(fill.color, { r = 0.9, g = 0.8, b = 0.7, a = 1 }, "the fill uses the field window background")
  Assert.deepEqual({ calls.order[1], calls.order[2], calls.order[3] }, { "fill", "frame", "text" })
  local text = assert(find(calls, "text"), "the balance row is drawn")
  Assert.equal(text.text, " 1500 Coins")
  Assert.equal(text.x, contentBox.x + FieldPointsBox.WIDTH - #text.text * 8, "the row stays right-aligned inside the content")
  Assert.equal(text.y, contentBox.y)
end

function T.other_currency_rows_also_anchor_at_the_top_left_corner()
  local insets = ApplicationLayout.applicationFrameInsets()
  local contentBox = { x = insets.left, y = insets.top, width = FieldPointsBox.WIDTH, height = FieldPointsBox.HEIGHT }
  local cases = {
    { tileX = 21, tileY = 1, text = "  200 BP" },
    { tileX = 20, tileY = 2, text = "42000P" },
  }
  for _, spec in ipairs(cases) do
    local calls = drawPointsBox({
      visible = true,
      tileX = spec.tileX,
      tileY = spec.tileY,
      displayedValue = 1,
      valueText = "    1",
      text = spec.text,
    })
    local frame = assert(find(calls, "frame"))
    Assert.deepEqual(frame.box, contentBox, "every points row anchors its content at the native top-left inset")
    local text = assert(find(calls, "text"))
    Assert.equal(text.x, contentBox.x + FieldPointsBox.WIDTH - #text.text * 8, "the row stays right-aligned inside the content")
    Assert.equal(text.y, contentBox.y)
  end
end

return { tests = T }
