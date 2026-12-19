-- The single-pane egg-hatch surface: one canonical 256x192 host pane, its
-- MenuSurface controls, and the native renderer. The pane shows the main
-- hatch scene normally and switches to the source touch Yes/No menu while the
-- nickname answer owns the scene. The single pane sits on an opaque black
-- backdrop so the scene's own entry and exit palette fades run over black
-- instead of revealing the paused field around or beneath the pane. Draw and
-- pointer inverse share the identical plan.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")
local SplParticleDraw = require("libs.hgss.src.presentation.SplParticleDraw")
local SplParticleSimulation = require("libs.hgss.src.presentation.SplParticleSimulation")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class EggHatchSurface
local EggHatchSurface = {}

EggHatchSurface.NATIVE = { id = "content", width = 256, height = 192 }
EggHatchSurface.INPUT_KEY = "egg-hatch"
EggHatchSurface.INACTIVE_INPUT_KEY = "egg-hatch-inactive"

local LAYER = "controls"

-- Retail touch hitboxes (include/touchscreen.h rect union: top, bottom,
-- left, right with right exclusive): Yes spans rows 50..91 and No rows
-- 99..139, both across columns 3..250 of the touch screen. They resolve
-- through MenuSurface so pointer and keyboard stages share one plan.
EggHatchSurface.YES_HIT_RECT = { x = 3, y = 50, width = 248, height = 42 }
EggHatchSurface.NO_HIT_RECT = { x = 3, y = 99, width = 248, height = 41 }
-- Cursor sprite positions (sHatchEggYesNoCursorPositions): the cell origin is
-- centred on the selected row's frame.
EggHatchSurface.CURSOR_POSITIONS = {
  yes = { x = 128, y = 72 },
  no = { x = 128, y = 120 },
}

---@param view table<string, unknown> hatch status
---@return boolean true while the source touch Yes/No menu is presented
function EggHatchSurface.subActive(view)
  return type(view) == "table" and view.question == true
end

---@param view table<string, unknown> hatch status
---@return table<string, string[]> stage kind allowlist
function EggHatchSurface.stageKinds(view)
  if view ~= nil and view.phase == PokemonCareInterface.HATCH_PHASES.CHOOSE_NICKNAME then
    return { "yes", "no" }
  end
  return {}
end

-- Builds the touch-pane control surface for one view: the two source touch
-- rows are activate-on-down controls while the scene accepts its nickname
-- answer, and every other stage admits no controls at all.
---@param view table<string, unknown> hatch status
---@param commands table<string, unknown> the screen's one executable command binding
---@return MenuSurface.Plan
function EggHatchSurface.buildSurface(view, commands)
  local controls = {}
  local kinds = EggHatchSurface.stageKinds(view)
  if #kinds > 0 then
    for _, row in ipairs({
      { id = "yes", rect = EggHatchSurface.YES_HIT_RECT },
      { id = "no", rect = EggHatchSurface.NO_HIT_RECT },
    }) do
      controls[#controls + 1] = MenuSurface.control({
        id = row.id,
        layer = LAYER,
        gesture = "activateOnDown",
        rect = row.rect,
        hitRect = row.rect,
        action = { kind = row.id },
        children = MenuSurface.list({}),
      })
    end
  end
  local subset = {}
  for _, kind in ipairs(kinds) do
    subset[kind] = assert(commands[kind], "hatch command binding needs its " .. kind .. " definition")
  end
  return MenuSurface.build({ LAYER }, MenuSurface.group({ children = MenuSurface.list(controls) }), {
    commands = subset,
  })
end

---@param inputKey string
---@return table<string, unknown> inactive plan: no panes, dismissal still deliverable
local function inactivePlan(inputKey)
  return {
    panes = {},
    frames = {},
    content = {},
    inputKey = inputKey,
    render = EggHatchSurface.render,
    mapInput = EggHatchSurface.mapInput,
  }
end

---@param context table<string, unknown>
---@param inputKey string
---@param view table<string, unknown>
---@param commands table<string, unknown>
---@return table<string, unknown>
local function centeredPlan(context, inputKey, view, commands)
  local geometry = ApplicationLayout.centered(context, EggHatchSurface.NATIVE, {})
  local placement = geometry ~= nil and geometry.placements[EggHatchSurface.NATIVE.id] or nil
  if placement == nil then
    geometry = ApplicationLayout.emergencyBody(context, EggHatchSurface.NATIVE)
    placement = assert(geometry).placements[EggHatchSurface.NATIVE.id]
  end
  if placement == nil or geometry == nil then
    return inactivePlan(inputKey)
  end
  return {
    panes = {
      { id = EggHatchSurface.NATIVE.id, placement = placement, interactive = true },
    },
    frames = geometry.frames or {},
    content = { menuSurface = EggHatchSurface.buildSurface(view, commands) },
    inputKey = inputKey,
    render = EggHatchSurface.render,
    mapInput = EggHatchSurface.mapInput,
  }
end

---@param view table<string, unknown>
---@return string input key
local function inputKeyFor(view)
  if type(view) == "table" and view.preparing == true then
    return EggHatchSurface.INACTIVE_INPUT_KEY
  end
  return EggHatchSurface.INPUT_KEY
end

---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>
function EggHatchSurface.defaults(commands)
  assert(type(commands) == "table", "the hatch interface binds its command set")

  local function centered(context, view)
    return centeredPlan(context, inputKeyFor(view), view, commands)
  end

  return { dualDisplay = centered, nativeLike = centered, wide = centered, tall = centered }
end

-- Draws the committed whole bundle through the identical placements the
-- pointer inverse uses.
---@param resources table<string, unknown> host graphics plus prepared images
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function EggHatchSurface.render(resources, view, plan)
  local graphics = assert(resources.graphics, "hatch rendering requires its host graphics namespace")
  local assets = view.assets
  local renderer = type(assets) == "table" and assets.renderer or nil
  assert(
    type(renderer) == "table" and type(renderer.drawPair) == "function",
    "hatch rendering requires its committed renderer port"
  )
  renderer:drawPair(graphics, view, plan)
end

-- Maps one session-inverted pointer event into the single canonical pane while
-- the source touch answer menu owns it; the session already selected the
-- interactive pane and inverted host units exactly once.
---@param event table<string, unknown> session-inverted logical input
---@param view table<string, unknown> hatch status
---@return table<string, unknown>? logical touch event, or nil when consumed
function EggHatchSurface.mapInput(event, view, _)
  if event.outside == true or not EggHatchSurface.subActive(view) then
    return nil
  end
  if event.paneId ~= EggHatchSurface.NATIVE.id then
    return nil
  end
  if type(event.x) ~= "number" or type(event.y) ~= "number" then
    return nil
  end
  local x, y = event.x, event.y
  if event.type == "pointer_down" then
    return { type = "touch", phase = "down", x = x, y = y, pane = "content", pointerId = event.pointerId }
  elseif event.type == "pointer_move" then
    return { type = "touch", phase = "move", x = x, y = y, pane = "content", pointerId = event.pointerId }
  elseif event.type == "pointer_up" then
    return { type = "touch", phase = "up", x = x, y = y, pane = "content", pointerId = event.pointerId }
  end
  return nil
end

-- Splices one compiled hatch message template's species-name substitution
-- with the glyph codes of the hatched record's display name: the same
-- expansion the retail message-format species-name pass performs.
---@param tokens table<string, unknown> compiled message tokens
---@param value string display name for the hatch message substitution
---@param fontDef table<string, unknown> the printing font's definition
---@return table<string, unknown> expanded token line
function EggHatchSurface.formatTemplate(tokens, value, fontDef)
  assert(type(tokens) == "table", "hatch templates carry their tokens")
  assert(type(value) == "string", "hatch templates need their display value")
  local charmap = assert(fontDef.charmap, "hatch templates resolve glyphs through the printing font")
  local expanded = {}
  for _, token in ipairs(tokens) do
    if token.kind == "substitution" then
      for char in Utf8Glyphs.iter(value) do
        expanded[#expanded + 1] = { kind = "glyph", code = charmap[char] or 0 }
      end
    elseif token.kind ~= "eos" then
      expanded[#expanded + 1] = token
    end
  end
  return expanded
end

-- Counts the glyphs one compiled hatch template reveals after substituting
-- its species-name display value, without needing a font definition.
---@param tokens table<string, unknown> compiled message tokens
---@param value string display name for the hatch message substitution
---@return integer glyphs
function EggHatchSurface.glyphCount(tokens, value)
  assert(type(tokens) == "table", "hatch templates carry their tokens")
  assert(type(value) == "string", "hatch templates need their display value")
  local glyphs = 0
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      glyphs = glyphs + 1
    elseif token.kind == "substitution" then
      for _ in Utf8Glyphs.iter(value) do
        glyphs = glyphs + 1
      end
    end
  end
  return glyphs
end

-- Reveals the glyph prefix of one positioned line under a remaining glyph
-- budget. Non-glyph tokens before the cut stay for their control semantics.
---@param tokens table<string, unknown>[]
---@param budget integer? glyphs to reveal; nil draws the whole line
---@return table<string, unknown>[] tokens
---@return integer used glyphs revealed by this line
function EggHatchSurface.revealTokens(tokens, budget)
  if budget == nil then
    local used = 0
    for _, token in ipairs(tokens) do
      if token.kind == "glyph" then
        used = used + 1
      end
    end
    return tokens, used
  end
  if budget <= 0 then
    return {}, 0
  end
  local out = {}
  local used = 0
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      if used >= budget then
        break
      end
      used = used + 1
    end
    out[#out + 1] = token
  end
  return out, used
end

---@class EggHatchSurface.Renderer
---@field _graphics table<string, unknown>
---@field _manifest table<string, unknown>
---@field _prepared table<string, unknown> prepared records by image path
---@field _images table<string, table<string, unknown>> borrowed pool leases by image path
---@field _texts table<string, unknown> prepared script lines by message id and answer role
---@field _clips table<string, table<string, unknown>> prepared cursor clips (idle, press)
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown>? borrowed framed window renderer
---@field _frameIndex integer? selected player window frame
---@field _picture table<string, unknown>? the hatched species portrait record
---@field _measureDisplay fun(): table<string, unknown> live display facts
---@field _particleMeta table<string, { usage: table<integer, table<string, unknown>> }>
---@field _ordinals table<string, table<integer, integer>>
---@field _particlePass table<string, unknown>? owned exact particle rasterizer
---@field _sims table<string, table<string, unknown>> live particle simulations per variant
---@field _variant string? variant whose simulation is live
---@field _windowPalette table<string, unknown>
---@field _answerPalette table<string, unknown>
---@field _session table<string, unknown> presentation placement session
---@field _interaction table<string, unknown> menu interaction owner
---@field _commands table<string, unknown> bound command set
---@field _measurement table<string, unknown>? latest display facts behind the published plan
---@field _pendingAnswer string? answer chosen by the current pointer batch
---@field _released boolean
local Renderer = {}
Renderer.__index = Renderer

---@param colors table<string, unknown>
---@param transparentBackground boolean
---@return table<string, unknown>
local function paletteTriple(colors, transparentBackground)
  local function copy(color, what)
    assert(type(color) == "table", what .. " carries its components")
    return {
      r = assert(color.r, what .. " carries red"),
      g = assert(color.g, what .. " carries green"),
      b = assert(color.b, what .. " carries blue"),
      a = transparentBackground and 0 or 1,
    }
  end
  return {
    foreground = copy(assert(colors.foreground, "hatch text colors carry foreground"), "foreground"),
    shadow = copy(assert(colors.shadow, "hatch text colors carry shadow"), "shadow"),
    background = copy(assert(colors.background, "hatch text colors carry background"), "background"),
  }
end

---@param opts table<string, unknown> { manifest, prepared, images, texts, clips, text1, text4, window, frameIndex, picture, measureDisplay }
---@return EggHatchSurface.Renderer
local function newRenderer(opts)
  assert(type(opts) == "table", "hatch renderer requires its options")
  local graphics = assert(opts.graphics, "hatch renderer requires its graphics namespace")
  assert(type(graphics.draw) == "function", "hatch renderer draws through the graphics namespace")
  local manifest = assert(opts.manifest, "hatch renderer requires its generated manifest")
  assert(type(opts.prepared) == "table", "hatch renderer borrows its prepared records")
  assert(type(opts.images) == "table", "hatch renderer borrows its realized images")
  assert(type(opts.texts) == "table", "hatch renderer borrows its prepared text lines")
  assert(type(opts.clips) == "table", "hatch renderer borrows its prepared cursor clips")
  local text1 = assert(opts.text1, "hatch renderer borrows the Font1 renderer")
  local text4 = assert(opts.text4, "hatch renderer borrows the Font4 renderer")
  assert(
    type(text1.drawLineWithPalette) == "function" and type(text1.windowBackgroundColor) == "function",
    "hatch renderer requires the shared Font1 text renderer"
  )
  assert(type(text4.drawLineWithPalette) == "function", "hatch renderer requires the Font4 text renderer")
  local textColors = assert(manifest.textColors, "hatch manifest carries text colors") --[[@as table]]
  local ordinals, particleMeta = {}, {}
  for _, variant in ipairs({ "egg", "manaphy" }) do
    local records = assert(assert(manifest.particles, "hatch manifest carries particles")[variant])
    local byId = {}
    for ordinal, emitter in ipairs(records.emitters) do
      assert(type(emitter.id) == "number", "compiled particle emitters carry their source identity")
      byId[emitter.id] = ordinal - 1
    end
    ordinals[variant] = byId
    local usage = {}
    for _, texture in ipairs(records.textures) do
      if type(texture.id) == "number" and type(texture.alphaUsage) == "table" then
        usage[texture.id] = texture.alphaUsage
      end
    end
    particleMeta[variant] = { usage = usage }
  end
  local self = setmetatable({
    _graphics = graphics,
    _manifest = manifest,
    _prepared = opts.prepared,
    _images = opts.images,
    _texts = opts.texts,
    _clips = opts.clips,
    _text1 = text1,
    _text4 = text4,
    _window = opts.window,
    _frameIndex = opts.frameIndex,
    _picture = opts.picture,
    _measureDisplay = assert(opts.measureDisplay, "hatch renderer requires the display facts"),
    _ordinals = ordinals,
    _particleMeta = particleMeta,
    _particlePass = nil,
    _sims = {},
    _variant = nil,
    _windowPalette = paletteTriple(assert(textColors.window), false),
    _answerPalette = paletteTriple(assert(textColors.answer), true),
    _session = nil,
    _interaction = nil,
    _commands = nil,
    _measurement = nil,
    _pendingAnswer = nil,
    _released = false,
  }, Renderer)
  local function executeYes()
    self._pendingAnswer = "yes"
  end
  local function executeNo()
    self._pendingAnswer = "no"
  end
  local function validateAnswer() end
  local commands = {
    yes = { gestures = { activateOnDown = true }, validate = validateAnswer, execute = executeYes },
    no = { gestures = { activateOnDown = true }, validate = validateAnswer, execute = executeNo },
  }
  self._commands = commands
  self._interaction = assert(opts.interaction or MenuInteraction.new({ commands = commands }))
  self._session = assert(opts.session or ApplicationPresentation.new(EggHatchSurface.defaults(commands)))
  return self
end

---@param path string
---@return PreparedMenuVisualRecord
function Renderer:_preparedRecord(path)
  local record = self._prepared[path]
  assert(record ~= nil, "hatch scene prepared visual is missing: " .. tostring(path))
  return record
end

---@param path string
---@param x number
---@param y number
function Renderer:_drawPrepared(path, x, y)
  assert(not self._released, "a released hatch renderer draws nothing")
  PreparedMenuVisual.drawPrepared(self._graphics, self:_preparedRecord(path), { x = x, y = y })
end

-- Opaque black backdrop for the whole host drawable behind the canonical
-- pane: the field never shows around or beside the scene while it plays, and
-- the scene's own palette fade enters from and exits to this black.
---@param graphics table<string, unknown>
function Renderer:_paintBackdrop(graphics)
  local measurement = self._measurement
  if measurement == nil then
    measurement = self._measureDisplay()
    self._measurement = measurement
  end
  assert(
    type(measurement) == "table" and type(measurement.width) == "number" and type(measurement.height) == "number",
    "hatch backdrop requires the measured display bounds"
  )
  graphics.push("all")
  graphics.origin()
  graphics.setColor(0, 0, 0, 1)
  graphics.rectangle("fill", 0, 0, measurement.width, measurement.height)
  graphics.pop()
  graphics.setColor(1, 1, 1, 1)
end

-- Draws one pooled image frame scaled about its source anchor (the egg
-- shake affine data), using the borrowed lease's palette-exact draw.
---@param frameRecord table<string, unknown>
---@param anchorX number
---@param anchorY number
---@param scaleX number
---@param scaleY number
function Renderer:_drawAffineFrame(frameRecord, anchorX, anchorY, scaleX, scaleY)
  local record = self:_preparedRecord(assert(frameRecord.image --[[@as string]]))
  local lease = record.lease
  assert(type(lease) == "table" and type(lease.draw) == "function", "hatch frame borrows a drawable lease")
  local width = assert(record.visual.width --[[@as number]])
  local height = assert(record.visual.height --[[@as number]])
  self._graphics.setColor(1, 1, 1, 1)
  lease:draw(self._graphics, anchorX, anchorY, 0, scaleX, scaleY, width / 2, height / 2)
end

-- Draws one prepared positioned line list under a glyph budget. Lines are
-- ordered top to bottom and the budget is shared across them in print order.
---@param textEntry table<string, unknown>
---@param font table<string, unknown>
---@param palette table<string, unknown>
---@param originX number
---@param originY number
---@param budget integer?
function Renderer:_drawLines(textEntry, font, palette, originX, originY, budget)
  local remaining = budget
  for _, line in ipairs(assert(textEntry.lines, "prepared hatch text carries its lines")) do
    local tokens, used = EggHatchSurface.revealTokens(line.tokens, remaining)
    if remaining ~= nil then
      remaining = remaining - used
    end
    if #tokens > 0 then
      font:drawLineWithPalette(tokens, originX + line.x, originY + line.y, palette)
    end
  end
end

---@param status table<string, unknown>
function Renderer:_drawWindow(status)
  local window = self._window
  if window == nil or status.windowVisible ~= true then
    return
  end
  local spec = assert(self._manifest.window, "hatch manifest carries its message window") --[[@as table]]
  local box = {
    x = assert(spec.x) --[[@as number]],
    y = assert(spec.y) --[[@as number]],
    width = assert(spec.width) --[[@as number]],
    height = assert(spec.height) --[[@as number]],
  }
  window:drawWindow(box, self._frameIndex, self._text1:windowBackgroundColor())
  local textEntry = status.messageId ~= nil and self._texts.script[status.messageId] or nil
  if textEntry ~= nil then
    self:_drawLines(textEntry, self._text1, self._windowPalette, box.x, box.y, status.messageRevealed or 0)
  end
end

---@param status table<string, unknown>
function Renderer:_drawMain(status)
  local lg = assert(self._graphics)
  local manifest = self._manifest
  local background = assert(manifest.background, "hatch manifest carries its background") --[[@as table]]
  lg.setColor(1, 1, 1, 1)
  self:_drawPrepared(assert(background.image --[[@as string]]), 0, 0)

  if status.eggFrame >= 0 then
    local group = assert(manifest.egg, "hatch manifest carries its egg clip") --[[@as table]]
    local frame = assert(group.frames[status.eggFrame + 1], "the egg animation carries this frame") --[[@as table]]
    self:_drawAffineFrame(frame, 128 + status.eggOffsetX, 120 + status.eggOffsetY, status.scaleX, status.scaleY)
  end

  if status.pictureVisible and self._picture ~= nil then
    local frameIndex = status.pictureFrame == 1 and 2 or 1
    local prepared = assert(self._picture.frames[frameIndex], "the hatched picture carries both portrait frames")
    local centerX = 128 + (status.pictureXOffset or 0) + (status.pictureOffsetX or 0)
    local centerY = assert(self._picture.centerY, "the hatched picture carries its centre y")
      + (status.pictureOffsetY or 0)
    local scaleX = status.pictureScaleX or 1
    local scaleY = status.pictureScaleY or 1
    local rotation = (status.pictureRotationTurns or 0) * math.pi * 2
    local red, green, blue = 1, 1, 1
    local blend = status.picturePaletteBlend
    if type(blend) == "table" and type(blend.target) == "table" then
      local k = (blend.coefficient or 0) / 16
      red = 1 - k + k * (blend.target.r or 31) / 31
      green = 1 - k + k * (blend.target.g or 31) / 31
      blue = 1 - k + k * (blend.target.b or 31) / 31
    end
    lg.setColor(red, green, blue, 1)
    if
      type(lg.push) == "function"
      and type(lg.pop) == "function"
      and type(lg.translate) == "function"
      and type(lg.rotate) == "function"
      and type(lg.scale) == "function"
      and (scaleX ~= 1 or scaleY ~= 1 or rotation ~= 0)
    then
      lg.push()
      lg.translate(centerX, centerY)
      lg.rotate(rotation)
      lg.scale(scaleX, scaleY)
      PreparedMenuVisual.drawPrepared(lg, prepared, { x = 0, y = 0 })
      lg.pop()
    else
      PreparedMenuVisual.drawPrepared(lg, prepared, { x = centerX, y = centerY })
    end
    lg.setColor(1, 1, 1, 1)
  end

  local variant = self._variant
  if variant ~= nil then
    local slotImages = self._images
    local function resolveParticleTexture(runtime, _, child)
      local path = (child or runtime.record).textureImage
      local image = slotImages[path]
      assert(image ~= nil, "the hatch particle texture is not realized: " .. tostring(path))
      return image
    end
    if self._particlePass == nil then
      local BattlePicturePass = require("libs.hgss.src.presentation.BattlePicturePass")
      self._particlePass = BattlePicturePass.new(lg)
    end
    local meta = assert(self._particleMeta[variant], "the hatch variant stages its particle metadata")
    SplParticleDraw.draw(lg, self._particlePass, self._sims[variant], {
      centerX = 128,
      centerY = 120,
      resolveTexture = resolveParticleTexture,
      textureAlphaUsage = meta.usage,
    })
  end

  self:_drawWindow(status)

  if (status.whiteLevel or 0) > 0 then
    lg.setColor(1, 1, 1, status.whiteLevel / 16)
    lg.rectangle("fill", 0, 0, 256, 192)
    lg.setColor(1, 1, 1, 1)
  end

  if status.bars then
    local group = assert(manifest.bars, "hatch manifest carries its reveal bars") --[[@as table]]
    local frame = assert(group.frames[1], "the reveal bars carry their frame") --[[@as table]]
    local offset = status.barsOffset or 0
    self:_drawPrepared(assert(frame.image --[[@as string]]), 0, -16 - math.min(offset, 32))
    self:_drawPrepared(assert(frame.image --[[@as string]]), 0, 144 + math.min(offset, 48))
  end

  lg.setColor(1, 1, 1, 1)
end

---@param status table<string, unknown>
function Renderer:_drawSub(status)
  local lg = assert(self._graphics)
  local manifest = self._manifest
  local sub = assert(manifest.sub, "hatch manifest carries its touch screen") --[[@as table]]
  lg.setColor(1, 1, 1, 1)
  self:_drawPrepared(assert(sub.background.image --[[@as string]]), 0, 0)
  if status.question == true then
    self:_drawPrepared(assert(sub.overlay.image --[[@as string]]), 0, 0)
    local windows = assert(sub.windows, "hatch manifest carries its touch windows")
    local yes = assert(self._texts.yes, "hatch prepared text carries Yes")
    local no = assert(self._texts.no, "hatch prepared text carries No")
    self:_drawLines(yes, self._text4, self._answerPalette, windows.yes.x, windows.yes.y, nil)
    self:_drawLines(no, self._text4, self._answerPalette, windows.no.x, windows.no.y, nil)
    local clip = self._clips.idle
    local elapsed = 0
    if status.phase == PokemonCareInterface.HATCH_PHASES.ANSWER_PRESS then
      clip = self._clips.press
      elapsed = status.cursorElapsed or 0
    end
    local visual = assert(MenuVisual.sample(clip, elapsed), "cursor clip samples a frame")
    local position = assert(EggHatchSurface.CURSOR_POSITIONS[status.selection], "selection names a cursor position")
    local prepared = self:_preparedRecord(assert(visual.image, "cursor frame names its image"))
    PreparedMenuVisual.drawPrepared(lg, prepared, { x = position.x, y = position.y })
  end
  -- The single-pane adaptation keeps the printed nickname question visible
  -- beneath the source touch menu, where its 216x32 window fits the 32px
  -- strip below the button rows.
  self:_drawWindow(status)
  lg.setColor(1, 1, 1, 1)
end

---@param status table<string, unknown>
---@return table<string, unknown> plan
function Renderer:_resolvePlan(status)
  local measurement = self._measureDisplay()
  self._measurement = measurement
  self._session:resolve(measurement, status)
  local plan = self._session:plan()
  local token = plan.content.menuSurface
  local allowedKinds = EggHatchSurface.stageKinds(status)
  local adopt = self._interaction:preparePublish(token, { allowedKinds = allowedKinds })
  adopt()
  return plan
end

---@param status table<string, unknown>
function Renderer:_drawPane(status)
  if EggHatchSurface.subActive(status) then
    self:_drawSub(status)
  else
    self:_drawMain(status)
  end
end

---@param status table<string, unknown>
function Renderer:draw(status, _)
  assert(not self._released, "a released hatch renderer draws nothing")
  assert(type(status) == "table", "hatch renderer draws a snapshot")
  local plan = self:_resolvePlan(status)
  local lg = assert(self._graphics)
  self:_paintBackdrop(lg)
  for _, pane in ipairs(plan.panes) do
    LogicalSurface.draw(lg --[[@as love.graphics]], pane.placement, function()
      self:_drawPane(status)
      if (status.brightness or 0) > 0 then
        lg.setColor(0, 0, 0, status.brightness / 16)
        lg.rectangle("fill", 0, 0, 256, 192)
        lg.setColor(1, 1, 1, 1)
      end
    end)
  end
  lg.setColor(1, 1, 1, 1)
end

-- Draws the committed bundle through an already-published plan (renderer port
-- used by ApplicationPresentation host adapters).
---@param graphics table<string, unknown>
---@param status table<string, unknown>
---@param plan table<string, unknown>
function Renderer:drawPair(graphics, status, plan)
  assert(not self._released, "a released hatch renderer draws nothing")
  local previous = self._graphics
  self._graphics = graphics
  local ok, err = pcall(function()
    local lg = assert(graphics)
    self:_paintBackdrop(lg)
    for _, pane in ipairs(assert(plan.panes, "hatch plan carries its panes")) do
      LogicalSurface.draw(lg --[[@as love.graphics]], pane.placement, function()
        self:_drawPane(status)
        if (status.brightness or 0) > 0 then
          lg.setColor(0, 0, 0, status.brightness / 16)
          lg.rectangle("fill", 0, 0, 256, 192)
          lg.setColor(1, 1, 1, 1)
        end
      end)
    end
    lg.setColor(1, 1, 1, 1)
  end)
  self._graphics = previous
  if not ok then
    error(err, 0)
  end
end

---@param variant string
---@param emitterIds integer[]
function Renderer:emitParticles(variant, emitterIds)
  local sim = self._sims[variant]
  if sim == nil then
    local records = assert(assert(self._manifest.particles)[variant], "hatch manifest carries the variant particles")
    sim = SplParticleSimulation.new({ state = 1 }, 0, records.emitters)
    self._sims[variant] = sim
    self._variant = variant
  end
  for _, emitterId in ipairs(emitterIds) do
    local ordinal = self._ordinals[variant][emitterId]
    assert(ordinal ~= nil, "the hatch scene requests an emitter its resource does not carry: " .. tostring(emitterId))
    SplParticleSimulation.addEmitter(sim, ordinal, nil)
  end
end

function Renderer:updateFixed()
  local variant = self._variant
  if variant == nil then
    return
  end
  SplParticleSimulation.advance(self._sims[variant], nil)
end

---@return boolean whether a particle emitter is still running
function Renderer:particlesRunning()
  local variant = self._variant
  if variant == nil then
    return false
  end
  return #self._sims[variant].emitters > 0
end

---@param variant string
function Renderer:releaseParticles(variant)
  self._sims[variant] = nil
  if self._variant == variant then
    self._variant = nil
  end
end

-- Maps the scheduler's pointer edges through the published MenuSurface plan
-- into the source answer rows. Activation happens on the press edge, exactly
-- as the retail touch-new handler answers.
---@param uiEvents table[]
---@param status table<string, unknown>
---@return string? semantic answer
function Renderer:mapPointer(uiEvents, status)
  if self._released then
    return nil
  end
  self._pendingAnswer = nil
  self:_resolvePlan(status)
  local mapped = self._session:mapInput(uiEvents or {}, status)
  for _, event in ipairs(mapped) do
    if event.type == "touch" then
      self._interaction:pointer({
        type = event.phase,
        pointerId = event.pointerId,
        x = event.x,
        y = event.y,
      })
    elseif event.type == "pointer_cancel" then
      self._interaction:pointerCancel(event.pointerId)
    end
    if self._pendingAnswer ~= nil then
      local answer = self._pendingAnswer
      self._pendingAnswer = nil
      return answer
    end
  end
  return nil
end

function Renderer:cancelPointerCapture()
  if self._session ~= nil then
    self._session:cancelPointers()
  end
  if self._interaction ~= nil then
    self._interaction:invalidate()
  end
  self._pendingAnswer = nil
end

function Renderer:release()
  if self._released then
    return
  end
  self._released = true
  if self._session ~= nil then
    self._session:dispose()
  end
  if self._interaction ~= nil then
    self._interaction:publish(nil)
  end
  self._sims = {}
  self._variant = nil
  if self._particlePass ~= nil then
    self._particlePass:release()
    self._particlePass = nil
  end
end

EggHatchSurface.Renderer = Renderer
EggHatchSurface.newRenderer = newRenderer

return EggHatchSurface
