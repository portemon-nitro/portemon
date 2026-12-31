-- Shared painter backend for resolved menu plans at the HGSS owner:
-- fill dispatch (color + rect) is identical for every migrated screen,
-- while text/custom drawing stays with the screen's skin callbacks
-- (font metrics, palettes, icon providers, generated frame lookup).
-- Without an explicit image callback the painter draws authentic
-- committed prepared visuals through the bundle bridge; explicit image
-- adapters keep their exact legacy payload contract.
-- Screens build the painter once per draw from their adapters instead of
-- re-deriving the same op dispatch; the skin variation that is real
-- (item icons vs generated visuals, palette roles) stays in the callbacks.

local MenuVisualBundle = require("libs.hgss.src.ui.MenuVisualBundle")

---@class MenuPainter.Adapters
---@field image (fun(visual: unknown, anchor: MenuSurface.Anchor))?
---@field text (fun(value: unknown, role: string, placement: MenuSurface.Placement))?
---@field custom (fun(op: MenuSurface.Op))?
---@field clip (fun(rect: MenuSurface.Rect, draw: fun()))?

---@class MenuPainter
local MenuPainter = {}

---@param graphics table<string, unknown> the injected host graphics
---@param adapters MenuPainter.Adapters skin-specific image/text/custom callbacks
---@return table<string, unknown> a MenuSurface painter
function MenuPainter.new(graphics, adapters)
  assert(type(graphics) == "table", "menu painter requires its graphics")
  assert(type(adapters) == "table", "menu painter requires its skin adapters")
  local setColor = assert(graphics.setColor, "menu painter requires host setColor")
  local rectangle = assert(graphics.rectangle, "menu painter requires host rectangle")
  ---@param op MenuSurface.Op
  local function fillOp(op)
    local rect = op.rect --[[@as MenuSurface.Rect]]
    local color = op.color --[[@as MenuSurface.Color]]
    setColor(color.r, color.g, color.b, color.a)
    rectangle("fill", rect.x, rect.y, rect.width, rect.height)
  end
  ---@type table<string, unknown>
  local painter = { fill = fillOp }
  if adapters.image ~= nil then
    local drawImage = assert(adapters.image, "menu painter requires its image adapter")
    ---@param op MenuSurface.Op
    local function imageOp(op)
      drawImage(
        assert(op.visual, "menu image ops carry their visual"),
        assert(op.anchor, "menu image ops carry their anchor")
      )
    end
    painter.image = imageOp
  else
    ---@param op MenuSurface.Op
    local function defaultImageOp(op)
      local anchor = assert(op.anchor, "menu image ops carry their anchor")
      MenuVisualBundle.drawPrepared(
        graphics,
        assert(op.visual, "menu image ops carry their visual"),
        anchor.x,
        anchor.y
      )
    end
    painter.image = defaultImageOp
  end
  if adapters.text ~= nil then
    local drawText = assert(adapters.text, "menu painter requires its text adapter")
    ---@param op MenuSurface.Op
    local function textOp(op)
      drawText(
        assert(op.value, "menu text ops carry their value"),
        assert(op.role, "menu text ops carry their role"),
        assert(op.placement, "menu text ops carry placement")
      )
    end
    painter.text = textOp
  end
  if adapters.custom ~= nil then
    painter.custom = adapters.custom
  end
  if adapters.clip ~= nil then
    painter.clip = adapters.clip
  end
  return painter
end

return MenuPainter
