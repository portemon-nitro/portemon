-- The native Easy Chat 2D composition: draws the committed source plane
-- stack, sentence windows, controls, and prompts over borrowed prepared
-- collaborators. The lease owns every image; the renderer resolves role
-- handles per draw, selects sprite frames from the per-role sprite ticks
-- through the decoded playback modes, and never mutates controller
-- state, the catalog, or the manifest. The category and list planes each
-- composite as one unit through the single owned native scratch surface
-- below, so a plane coefficient multiplies the whole plane once instead
-- of tinting overlapping primitives independently. Steady draws allocate
-- nothing: the scratch surface is constructed once and reused. Pure
-- drawing: no input, no saves.

local ImageSampling = require("libs.nds.src.love.ImageSampling")
local LogicalSurface = require("libs.ui.src.LogicalSurface")

---@class EasyChatRenderer
---@field _manifest table<string, unknown> borrowed presentation manifest
---@field _images table<string, unknown> borrowed realized images by path
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _prompt table<string, unknown>? borrowed compact prompt renderer
---@field _scratch love.Canvas owned 256x192 plane compositing surface
---@field _released boolean
-- One reusable native scratch surface, allocated at construction and
-- released exactly once: the category and list planes render into it in
-- turn, never per frame, with no second surface and no shared framework.
local EasyChatRenderer = {}
EasyChatRenderer.__index = EasyChatRenderer

EasyChatRenderer.NULL_WORD = 0xFFFF
EasyChatRenderer.BACK = 0xFE

-- Native sentence window shared by both sentence planes.
local SENTENCE_WINDOW = { x = 24, y = 8, width = 216, height = 32 }
-- SUB sentence scroll: the whole window sits off-screen until the
-- browser transfer, so the information pane never duplicates the
-- controls sentence.
local SUB_SCROLL = { x = 0, y = -192 }
-- Grouped plane compositing geometry: the scratch surface matches the
-- native display, the staged category tile repeats every 256 pixels
-- across the 512-wide source wrap window, and the source category map
-- sits a constant 16 pixels above the plane origin.
local SCRATCH_WIDTH = 256
local SCRATCH_HEIGHT = 192
local CATEGORY_TILE_PERIOD = 256
local CATEGORY_IMAGE_Y = -16
-- Compact prompt rows (source yes_no_prompt.c compact geometry) live in
-- the shared prompt renderer; the editor only forwards its status.
-- Composition control anchors.
local BUTTON_CURSOR = { confirm = { x = 220, y = 120 }, cancel = { x = 220, y = 144 } }
local TEMPLATE_ARROW_LEFT = { x = 8, y = 64 }
local TEMPLATE_ARROW_RIGHT = { x = 248, y = 64 }
local SLIDER_BAR = { x = 128, y = 64 }
local MESSAGE_BOX = { x = 16, y = 168, width = 216, height = 16 }
local MESSAGE_BOX_NARROW = { x = 16, y = 168, width = 152, height = 16 }
local CONFIRM_BOX = { x = 192, y = 112, width = 56, height = 16 }
local CANCEL_BOX = { x = 192, y = 136, width = 56, height = 16 }
local BACK_BOX = { x = 200, y = 168, width = 48, height = 16 }
local TAB_BOXES = {
  { x = 24, y = 6, width = 72, height = 32 },
  { x = 160, y = 6, width = 72, height = 32 },
}
local TAB_LINE_HEIGHT = 16

local LAYER_ROLES = {
  "controlsBackdrop",
  "categoryPlane",
  "controlsSentence",
  "informationPage",
  "informationSentence",
}

local PATCH_ROLES = {
  "mainButtons",
  "mainButtonsClear",
  "listButton",
  "listButtonClear",
  "groupSelected",
  "groupNormal",
  "abcSelected",
  "abcNormal",
}

local SEQUENCE_ROLES = {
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
}

---@param manifest unknown
---@return table<string, unknown> validated manifest
local function checkManifest(manifest)
  assert(type(manifest) == "table", "the editor renderer borrows its manifest")
  local variants = assert(manifest.variants, "the editor manifest carries its six variants")
  assert(#variants == 6, "the editor manifest carries six palette variants")
  for index, variant in ipairs(variants) do
    assert(type(variant) == "table", "variant " .. index .. " is a record")
    local layers = assert(variant.layers, "variant " .. index .. " carries its layer planes")
    for _, role in ipairs(LAYER_ROLES) do
      local layer = assert(layers[role], "variant " .. index .. " carries its " .. role .. " plane")
      assert(type(layer.image) == "string", "variant " .. index .. " plane " .. role .. " names its image")
    end
    local patches = assert(variant.patches, "variant " .. index .. " carries its source patches")
    for _, role in ipairs(PATCH_ROLES) do
      assert(patches[role] ~= nil, "variant " .. index .. " carries its " .. role .. " patch")
    end
    assert(type(variant.colors) == "table", "variant " .. index .. " carries its palette roles")
  end
  local sequences = assert(manifest.sequences, "the editor manifest carries its sequences")
  for _, role in ipairs(SEQUENCE_ROLES) do
    local sequence = assert(sequences[role], "the editor manifest carries its " .. role .. " sequence")
    assert(type(sequence.frames) == "table" and #sequence.frames > 0, "sequence " .. role .. " carries frames")
  end
  return manifest --[[@as table<string, unknown>]]
end

---@class EasyChatRenderer.Options
---@field manifest table<string, unknown> borrowed presentation manifest
---@field images table<string, unknown> borrowed realized images by path
---@field text0 table<string, unknown> borrowed Font0 renderer
---@field text1 table<string, unknown> borrowed Font1 renderer
---@field text4 table<string, unknown> borrowed Font4 renderer
---@field window table<string, unknown> borrowed window renderer
---@field prompt table<string, unknown>? borrowed compact prompt renderer
---@field graphics table<string, unknown>? host graphics namespace owning the scratch surface

---@param opts EasyChatRenderer.Options
---@return EasyChatRenderer
function EasyChatRenderer.new(opts)
  assert(type(opts) == "table", "the editor renderer requires its options")
  assert(type(opts.images) == "table", "the editor renderer borrows its images")
  assert(type(opts.text0) == "table", "the editor renderer borrows its Font0 renderer")
  assert(type(opts.text1) == "table", "the editor renderer borrows its Font1 renderer")
  assert(type(opts.text4) == "table", "the editor renderer borrows its Font4 renderer")
  assert(type(opts.window) == "table", "the editor renderer borrows its window renderer")
  local manifest = checkManifest(opts.manifest)
  -- The scratch surface is ready before the lease publishes the renderer,
  -- so a construction failure rolls the whole preparation back: nothing
  -- is allocated after the surface except the plain record below.
  local graphics = opts.graphics or (love and love.graphics)
  assert(
    type(graphics) == "table" and type(graphics.newCanvas) == "function",
    "the editor renderer borrows its graphics owner"
  )
  local scratch = graphics.newCanvas(SCRATCH_WIDTH, SCRATCH_HEIGHT, { format = "rgba8", dpiscale = 1, msaa = 0 })
  local ok, failure = pcall(function()
    scratch:setFilter("nearest", "nearest")
  end)
  if not ok then
    scratch:release()
    error(failure, 0)
  end
  return setmetatable({
    _manifest = manifest,
    _images = opts.images,
    _text0 = opts.text0,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _prompt = opts.prompt,
    _scratch = scratch,
    _released = false,
  }, EasyChatRenderer)
end

---@param self EasyChatRenderer
function EasyChatRenderer:_assertLive()
  assert(not self._released, "editor drawing after release is forbidden")
end

---@param self EasyChatRenderer
---@param view table<string, unknown>
---@return table<string, unknown> palette variant for the viewed mode
function EasyChatRenderer:_variant(view)
  local variants = assert(self._manifest.variants, "the editor manifest carries its variants")
  if view.mode == 2 and type(view.template) == "table" then
    local bank = view.template.bank
    if type(bank) == "number" and bank % 1 == 0 and bank >= 0 and bank <= 4 then
      return variants[bank + 2]
    end
  end
  return variants[1]
end

-- Draws one committed image through the shared exact sampler for pool
-- handles, or directly for realized RGBA images. A missing path or
-- handle is a preparation failure, never a draw-time fallback: every
-- role drawn here was validated at ready publication.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param role string semantic role naming the missing image
---@param path string manifest image path
---@param x number
---@param y number
function EasyChatRenderer:_drawImage(graphics, role, path, x, y)
  assert(type(path) == "string" and path ~= "", "editor drawing requires its " .. role .. " image")
  local resolved = self._images[path]
  assert(resolved ~= nil, "editor drawing requires its " .. role .. " handle")
  if type(resolved) == "table" and resolved.image ~= nil then
    ImageSampling.draw(graphics, resolved, nil, x, y)
  elseif type(resolved.getWidth) == "function" then
    graphics.draw(resolved, x, y)
  else
    error("editor drawing requires a drawable " .. role .. " handle", 0)
  end
end

-- Draws one manifest plane at its native origin, clipped to the native
-- display below.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param variant table<string, unknown>
---@param role string
---@param x number
---@param y number
function EasyChatRenderer:_drawPlane(graphics, variant, role, x, y)
  local layers = assert(variant.layers, "the editor variant carries its layer planes")
  local layer = assert(layers[role], "the editor variant carries its " .. role .. " plane")
  LogicalSurface.clip(graphics, { x = 0, y = 0, width = 256, height = 192 }, function()
    self:_drawImage(graphics, role, layer.image, x, y)
  end)
end

-- Draws one tilemap patch at its semantic destination.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param variant table<string, unknown>
---@param role string
function EasyChatRenderer:_drawPatch(graphics, variant, role)
  local patches = assert(variant.patches, "the editor variant carries its source patches")
  local patch = assert(patches[role], "the editor variant carries its " .. role .. " patch")
  self:_drawImage(graphics, role, patch.image, patch.x, patch.y)
end

-- Selects one sprite frame from its role elapsed ticks through the
-- decoded playback mode: looping sequences wrap over their total period,
-- one-shot sequences clamp at their terminal frame, reversed modes walk
-- from the end.
---@param sequence table<string, unknown>
---@param ticks integer
---@return integer selected frame index
local function selectFrame(sequence, ticks)
  local frames = assert(sequence.frames, "sprite sequences carry their frames")
  local count = #frames
  assert(count > 0, "sprite sequences carry frames")
  local playMode = sequence.playMode or "forward_loop"
  local looping = playMode:find("loop", 1, true) ~= nil
  local reversed = playMode:sub(1, 7) == "reverse"
  local total = 0
  for _, frame in ipairs(frames) do
    total = total + (frame.duration or 1)
  end
  if total <= 0 then
    return reversed and count or 1
  end
  local elapsed = looping and (ticks % total) or math.min(ticks, total - 1)
  local order = {}
  if reversed then
    for index = count, 1, -1 do
      order[#order + 1] = index
    end
  else
    for index = 1, count do
      order[#order + 1] = index
    end
  end
  for _, index in ipairs(order) do
    elapsed = elapsed - (frames[index].duration or 1)
    if elapsed < 0 then
      return index
    end
  end
  return order[#order]
end

---@param self EasyChatRenderer
---@param graphics love.graphics
---@param role string
---@param ticks integer
---@param x number
---@param y number
function EasyChatRenderer:_drawSequenceFrame(graphics, role, ticks, x, y)
  local sequences = assert(self._manifest.sequences, "the editor manifest carries its sequences")
  local sequence = assert(sequences[role], "the editor manifest carries its " .. role .. " sequence")
  local frames = assert(sequence.frames, "sequence " .. role .. " carries frames")
  local frame = assert(frames[selectFrame(sequence, ticks)], "sequence " .. role .. " resolves its frame")
  self:_drawImage(graphics, role, frame.image, x + (frame.offsetX or 0), y + (frame.offsetY or 0))
end

---@param color table<string, number> byte RGB
---@return number, number, number normalized components
local function normalize(color)
  return (color.r or 0) / 255, (color.g or 0) / 255, (color.b or 0) / 255
end

---@param self EasyChatRenderer
---@param graphics love.graphics
---@param rect table<string, number>
---@param fill table<string, number> byte RGB
function EasyChatRenderer:_fillRect(graphics, rect, fill)
  local r, g, b = normalize(fill)
  graphics.setColor(r, g, b, 1)
  graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height)
  graphics.setColor(1, 1, 1, 1)
end

---@param text table<string, unknown> borrowed text owner
---@param tokens table<integer, table<string, unknown>>? literal tokens, absent draws nothing
---@param x number
---@param y number
---@param triple table<string, unknown> foreground/shadow/background byte triple
local function drawTriple(text, tokens, x, y, triple)
  if tokens == nil or #tokens == 0 then
    return
  end
  text:drawLineWithPalette(tokens, x, y, {
    foreground = triple.foreground,
    shadow = triple.shadow,
    background = triple.background,
  })
end

---@param self EasyChatRenderer
---@param view table<string, unknown>
---@param role string blinking sprite role
---@return integer role elapsed ticks
function EasyChatRenderer:_roleTicks(view, role)
  local spriteTicks = view.spriteTicks
  if type(spriteTicks) == "table" then
    local elapsed = spriteTicks[role]
    if type(elapsed) == "number" then
      return math.floor(elapsed)
    end
  end
  return math.floor(view.time or 0)
end

-- Per-role blink phase from the controller sprite clock: 16 ticks on
-- then 16 off (a/0/7/6 m8). Views without a sprite clock fall back to
-- the lifetime clock so legacy doubles keep their shape.
---@param self EasyChatRenderer
---@param view table<string, unknown>
---@param role string blinking sprite role
---@return boolean cursorVisible
function EasyChatRenderer:_blinkVisible(view, role)
  return (self:_roleTicks(view, role) % 32) < 16
end

-- Draws one blinking cursor frame for its on-phase only: the off-phase
-- skips the draw, identical pixels to the retail empty cell. The
-- on-phase resolves through the decoded playback modes.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
---@param role string blinking sprite role
---@param x number
---@param y number
function EasyChatRenderer:_drawBlinkFrame(graphics, view, role, x, y)
  if not self:_blinkVisible(view, role) then
    return
  end
  self:_drawSequenceFrame(graphics, role, self:_roleTicks(view, role), x, y)
end

-- Draws the sentence strip (window, literal runs, reserved fields, and
-- occupied words) at one native origin: word identities never reshape
-- the shared layout, null fields keep their reserved fill. An explicit
-- word pair overrides the live draft while a close command keeps the
-- outgoing displayed words on screen until its redraw phase.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
---@param catalog table<string, unknown>?
---@param colors table<string, unknown>
---@param ox number native origin x
---@param oy number native origin y
---@param wordsOverride table<string, unknown>? detached displayed word pair
function EasyChatRenderer:_drawSentenceStrip(graphics, view, catalog, colors, ox, oy, wordsOverride)
  local layout = assert(view.sentenceLayout, "editor drawing requires its sentence layout")
  local text = self._text1
  local window = layout.window or SENTENCE_WINDOW
  LogicalSurface.clip(
    graphics,
    { x = ox + window.x, y = oy + window.y, width = window.width, height = window.height },
    function()
      self:_fillRect(
        graphics,
        { x = ox + window.x, y = oy + window.y, width = window.width, height = window.height },
        colors.sentenceFill
      )
      for _, run in ipairs(layout.runs or {}) do
        drawTriple(text, run.tokens, ox + window.x + (run.x or 0), oy + window.y + (run.y or 0), colors.literal)
      end
      local words = wordsOverride or view.words
      for index, slot in ipairs(layout.slots or {}) do
        local rect = assert(slot.rect, "sentence slots carry their rect")
        self:_fillRect(
          graphics,
          { x = ox + rect.x, y = oy + rect.y, width = rect.width, height = rect.height },
          colors.slotFill
        )
        local wordId = type(words) == "table" and words[index] or nil
        if wordId ~= nil and wordId ~= EasyChatRenderer.NULL_WORD and catalog ~= nil and catalog.wordTokens ~= nil then
          drawTriple(text, catalog:wordTokens(wordId), ox + rect.x, oy + rect.y, colors.word)
        end
      end
    end
  )
end

-- Draws the slot cursors for the focused field: the active sequence
-- blinks through its source frames, sibling fields keep the steady
-- inactive cursor. Cursors ride their sentence plane offset while the
-- browser transfer is in flight.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
---@param oy number native sentence plane offset
---@param visible boolean source cursor visibility
function EasyChatRenderer:_drawSlotCursors(graphics, view, oy, visible)
  if not visible then
    return
  end
  local layout = view.sentenceLayout
  if layout == nil then
    return
  end
  local slots = layout.slots or {}
  if #slots == 0 then
    if view.menuFocus == "edit" then
      local cursor = layout.emptyCursor or { x = 128, y = 24 }
      self:_drawBlinkFrame(graphics, view, "sentenceCursorActive", cursor.x, cursor.y + oy)
    end
    return
  end
  local slot = view.slot or 1
  for index, entry in ipairs(slots) do
    local cursor = assert(entry.cursor, "sentence slots carry their cursor anchor")
    if index == slot then
      self:_drawBlinkFrame(graphics, view, "wordSlotCursorActive", cursor.x, cursor.y + oy)
    else
      self:_drawSequenceFrame(graphics, "wordSlotCursorInactive", 0, cursor.x, cursor.y + oy)
    end
  end
end

---@param text table<string, unknown>
---@param tokens table<integer, table<string, unknown>>?
---@param box table<string, number>
---@param triple table<string, unknown>
local function drawCenteredLine(text, tokens, box, triple)
  if tokens == nil or #tokens == 0 then
    return
  end
  local width = text:lineWidth(tokens)
  drawTriple(text, tokens, box.x + (box.width - width) / 2, box.y, triple)
end

-- Draws one tab label inside its 72x32 sprite text box: every line
-- centers independently, lines stack every 16px around the box center.
---@param self EasyChatRenderer
---@param tokens table<integer, table<string, unknown>>?
---@param box table<string, number>
---@param triple table<string, unknown>
function EasyChatRenderer:_drawTabLabel(tokens, box, triple)
  if tokens == nil or #tokens == 0 then
    return
  end
  local text = self._text4
  local lines = { {} }
  for _, token in ipairs(tokens) do
    if token.kind == "newline" or token.kind == "line_break" then
      lines[#lines + 1] = {}
    else
      lines[#lines][#lines[#lines] + 1] = token
    end
  end
  local top = box.y + (box.height - #lines * TAB_LINE_HEIGHT) / 2
  for index, line in ipairs(lines) do
    if #line > 0 then
      local width = text:lineWidth(line)
      drawTriple(text, line, box.x + (box.width - width) / 2, top + (index - 1) * TAB_LINE_HEIGHT, triple)
    end
  end
end

---@param self EasyChatRenderer
---@param variant table<string, unknown>
---@param interface table<string, unknown> committed interface text
function EasyChatRenderer:_drawTabs(variant, interface)
  local tabs = assert(interface.tabs, "editor drawing requires its tab labels")
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  for index, box in ipairs(TAB_BOXES) do
    self:_drawTabLabel(tabs[index], box, colors.tab)
  end
end

-- The framed instruction window with its ordinary text at the content
-- origin, through the committed user frame.
---@param self EasyChatRenderer
---@param status table<string, unknown>
---@param variant table<string, unknown>
---@param tokens table<integer, table<string, unknown>>?
---@param narrow boolean?
function EasyChatRenderer:_drawMessageWindow(status, variant, tokens, narrow)
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  local box = narrow and MESSAGE_BOX_NARROW or MESSAGE_BOX
  local background = colors.instruction.background
  self._window:drawWindow(
    box,
    status.frameIndex or 0,
    { background.r / 255, background.g / 255, background.b / 255, 1 }
  )
  drawTriple(self._text1, tokens, box.x + 8, box.y + 4, colors.instruction)
end

-- Renders one native plane into the cleared transparent scratch target,
-- then composites the whole plane to the logical pane with the projected
-- unit coefficient: the source brightness dims every plane pixel and the
-- source alpha fades the plane as one, never per primitive. The plane
-- content draws in native space under the scratch clip owned here, so a
-- content failure leaves exactly two scopes behind: the scratch clip and
-- the owned transform scope. Plane content must balance any scopes it
-- pushes itself. The protected cleanup unwinds both, then
-- the caller canvas, transform, scissor, color, blend, and shader return
-- exactly, even when the plane content fails to draw.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param alpha integer source plane coefficient 0..16
---@param brightness number source signed dim -16..0
---@param drawPlane fun() native-space plane content
function EasyChatRenderer:_compositePlane(graphics, alpha, brightness, drawPlane)
  local scratch = assert(self._scratch, "the editor renderer owns its scratch surface")
  local callerCanvas = graphics.getCanvas()
  local callerR, callerG, callerB, callerA = graphics.getColor()
  local callerBlend, callerBlendAlpha = graphics.getBlendMode()
  local callerShader = graphics.getShader()
  local scissorX, scissorY, scissorW, scissorH = graphics.getScissor()
  local pushed = false
  local ok, failure = pcall(function()
    graphics.push()
    pushed = true
    graphics.origin()
    graphics.setScissor()
    graphics.setShader()
    graphics.setBlendMode("alpha", "alphamultiply")
    graphics.setCanvas(scratch)
    graphics.clear(0, 0, 0, 0)
    graphics.setColor(1, 1, 1, 1)
    LogicalSurface.clip(graphics, { x = 0, y = 0, width = SCRATCH_WIDTH, height = SCRATCH_HEIGHT }, function()
      drawPlane()
    end)
    graphics.setCanvas(callerCanvas)
    graphics.pop()
    pushed = false
    graphics.setBlendMode(callerBlend, callerBlendAlpha)
    local dim = 1 + brightness / 16
    graphics.setColor(dim, dim, dim, alpha / 16)
    graphics.draw(scratch, 0, 0)
  end)
  if pushed then
    -- The plane content failed inside the scratch clip above: unwind the
    -- leaked clip scope and the owned scope. The clip push itself cannot
    -- fail in practice, so exactly these two scopes are outstanding.
    pcall(graphics.pop)
    pcall(graphics.pop)
  end
  graphics.setCanvas(callerCanvas)
  graphics.setColor(callerR, callerG, callerB, callerA)
  graphics.setBlendMode(callerBlend, callerBlendAlpha)
  graphics.setShader(callerShader)
  if scissorX == nil then
    graphics.setScissor()
  else
    graphics.setScissor(scissorX, scissorY, scissorW, scissorH)
  end
  if not ok then
    error(failure, 0)
  end
end

-- Words offered behind one projected browser identity: the frozen
-- tab and selection name the catalog snapshot, never live state.
---@param menu table<string, unknown>
---@param tab string?
---@param selection integer?
---@return table<string, unknown> offered word identities
local function projectedOffered(menu, tab, selection)
  local index = (selection or 0) + 1
  if tab == "abc" then
    local entry = (menu.initials or {})[index]
    return (entry ~= nil and entry.candidates) or {}
  end
  local entry = (menu.groups or {})[index]
  return (entry ~= nil and entry.wordIds) or {}
end

-- Draws the authored group labels shifted by the projected category
-- plane offset: the wide source BG1 holds both tab panels, so the
-- inactive tab rests one screen away while a mode scroll crosses.
---@param self EasyChatRenderer
---@param menu table<string, unknown>
---@param colors table<string, unknown>
---@param shiftX number native horizontal plane shift
function EasyChatRenderer:_drawGroupLabels(menu, colors, shiftX)
  local groups = menu.groups or {}
  for index, entry in ipairs(groups) do
    local column = (index - 1) % 3
    local row = math.floor((index - 1) / 3)
    local label = entry.labelTokens or {}
    local triple = #(entry.wordIds or {}) == 0 and colors.categoryDisabled or colors.categoryEnabled
    local width = #label > 0 and self._text0:lineWidth(label) or 0
    drawTriple(self._text0, label, shiftX + 12 + column * 80 + (72 - width) / 2, 56 + row * 24, triple)
  end
end

---@param self EasyChatRenderer
---@param menu table<string, unknown>
---@param colors table<string, unknown>
---@param shiftX number native horizontal plane shift
function EasyChatRenderer:_drawInitialLabels(menu, colors, shiftX)
  local grid = menu.grid or {}
  local initials = menu.initials or {}
  for index, entry in ipairs(initials) do
    local cell = grid[index]
    local baseX, baseY = 20 + ((index - 1) % 10) * TAB_LINE_HEIGHT, 64
    if type(cell) == "table" and type(cell.x) == "number" and type(cell.y) == "number" then
      baseX, baseY = cell.x + 20, cell.y + 64
    end
    local label = entry.labelTokens or {}
    local width = #label > 0 and self._text0:lineWidth(label) or 0
    drawTriple(self._text0, label, shiftX + baseX + (16 - width) / 2, baseY, colors.categoryEnabled)
  end
end

-- Draws the projected category cursor: the group anchor, the authored
-- ABC cell anchor, or the Back affordance for the 0xFE selection.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
---@param menu table<string, unknown>
---@param tab string?
---@param group integer?
function EasyChatRenderer:_drawProjectedCategoryCursor(graphics, view, menu, tab, group)
  if group == nil then
    return
  end
  if group == EasyChatRenderer.BACK then
    self:_drawBlinkFrame(graphics, view, "backCursor", BACK_BOX.x - 8, BACK_BOX.y + 4)
    return
  end
  if tab == "abc" then
    local cell = (menu.grid or {})[(group or 0) + 1]
    if type(cell) == "table" and type(cell.x) == "number" and type(cell.y) == "number" then
      self:_drawBlinkFrame(graphics, view, "initialCursorActive", cell.x + 26, cell.y + 72)
    end
    return
  end
  local column = (group or 0) % 3
  local row = math.floor((group or 0) / 3)
  self:_drawBlinkFrame(graphics, view, "categoryCursorActive", 48 + column * 80, 64 + row * 24)
end

-- Draws the projected word list rows for the frozen visible range:
-- during row scroll the outgoing and entering rows share the viewport
-- with the signed in-flight offset, never popped behind the cursor.
---@param self EasyChatRenderer
---@param catalog table<string, unknown>?
---@param colors table<string, unknown>
---@param offered table<string, unknown> offered word identities
---@param listFacts table<string, unknown> projected list facts
function EasyChatRenderer:_drawProjectedListRows(catalog, colors, offered, listFacts)
  local topRow = listFacts.topRow or 0
  local offsetY = listFacts.scrollOffsetY or 0
  local firstRow = listFacts.firstRow or topRow
  local lastRow = listFacts.lastRow or (topRow + 4)
  local row = firstRow
  while row <= lastRow do
    if row >= 0 then
      for col = 0, 1 do
        local wordId = offered[row * 2 + col + 1]
        if wordId ~= nil and catalog ~= nil and catalog.wordTokens ~= nil then
          drawTriple(
            self._text0,
            catalog:wordTokens(wordId),
            32 + col * 112,
            48 + (row - topRow) * 24 + offsetY,
            colors.listWord
          )
        end
      end
    end
    row = row + 1
  end
end

-- Draws the projected list chrome: cursor or Back affordance with
-- source anchors, scroll arrows gated by page availability, and the
-- persistent list button patch.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
---@param listFacts table<string, unknown> projected list facts
function EasyChatRenderer:_drawProjectedListChrome(graphics, view, listFacts)
  if listFacts.cursorVisible == true then
    if listFacts.onCancel then
      self:_drawBlinkFrame(graphics, view, "backCursor", BACK_BOX.x - 8, BACK_BOX.y + 4)
    else
      self:_drawBlinkFrame(
        graphics,
        view,
        "listWordCursorActive",
        72 + (listFacts.col or 0) * 112,
        56 + (listFacts.row or 0) * 24
      )
    end
  end
  local arrows = listFacts.arrowsVisible
  if type(arrows) == "table" then
    if arrows.up then
      self:_drawSequenceFrame(graphics, "listArrowUp", 0, 228, 48)
    end
    if arrows.down then
      self:_drawSequenceFrame(graphics, "listArrowDown", 0, 228, 104)
    end
  end
end

-- Draws the sampled category plane content in native space: the staged
-- tile repeats across the 512-wide source wrap window at the projected
-- sampling offset, and both authored tab label sets ride the same plane
-- with it. The composite caller owns the scratch clip and the unit
-- coefficient; this helper draws the plane pixels only.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param variant table<string, unknown>
---@param menu table<string, unknown> committed menu slice
---@param colors table<string, unknown>
---@param offsetX number native sampling offset, fractional mid-transition
function EasyChatRenderer:_drawCategoryPlane(graphics, variant, menu, colors, offsetX)
  local layers = assert(variant.layers, "the editor variant carries its layer planes")
  local plane = assert(layers.categoryPlane, "the editor variant carries its categoryPlane plane")
  self:_drawImage(graphics, "categoryPlane", plane.image, offsetX + 4, CATEGORY_IMAGE_Y)
  self:_drawImage(graphics, "categoryPlane", plane.image, offsetX + 4 - CATEGORY_TILE_PERIOD, CATEGORY_IMAGE_Y)
  self:_drawGroupLabels(menu, colors, offsetX + 4)
  self:_drawInitialLabels(menu, colors, offsetX - 252)
end

-- Draws the word list plane content in native space: the frozen visible
-- rows with the signed in-flight scroll offset. The composite caller owns
-- the scratch clip and the unit coefficient; this helper draws the rows.
---@param self EasyChatRenderer
---@param catalog table<string, unknown>? borrowed word catalog
---@param menu table<string, unknown> committed menu slice
---@param colors table<string, unknown>
---@param listed table<string, unknown> projected list facts
function EasyChatRenderer:_drawListPlane(catalog, menu, colors, listed)
  self:_drawProjectedListRows(catalog, colors, projectedOffered(menu, listed.tab, listed.selection), listed)
end

-- Draws every ready editor surface from the controller panels: the sentence
-- strip honors its source window mask, the category and list planes composite
-- as units with their projected coefficients, and the prompt, chrome, and
-- sentence-mode controls follow the same projection. No level-only branch
-- selects a flat surface or hides dynamic content.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param status table<string, unknown>
---@param view table<string, unknown>
---@param variant table<string, unknown>
---@param panels table<string, unknown> projected panel facts
function EasyChatRenderer:_drawPanels(graphics, status, view, variant, panels)
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  local catalog = status.catalog
  local assets = assert(status.assets, "editor drawing requires its committed bundle")
  local menu = assert(assets.menu, "editor drawing requires its menu slice")
  local interface = assert(assets.interface, "editor drawing requires its interface text")
  local sentence = assert(panels.sentence, "editor drawing requires its sentence facts")
  local category = assert(panels.category, "editor drawing requires its category facts")
  local listed = assert(panels.list, "editor drawing requires its word list facts")
  local chrome = assert(panels.chrome, "editor drawing requires its chrome facts")
  local mainOffsetY = assert(sentence.mainOffsetY, "editor drawing requires its sentence offset")
  local mask = assert(sentence.windowMask, "editor drawing requires its sentence window mask")
  assert(mask == "none" or mask == "browse" or mask == "closing", "editor drawing names its sentence window mask")
  -- Sentence strip rides its plane offset with the displayed (possibly
  -- outgoing) words and source cursor visibility. Under the browse mask
  -- the top strip shows the category plane only, so the strip clips to
  -- the middle and bottom strips there.
  if mask == "browse" then
    LogicalSurface.clip(graphics, { x = 0, y = 48, width = 256, height = 144 }, function()
      self:_drawSentenceStrip(graphics, view, catalog, colors, 0, -mainOffsetY, sentence.words)
    end)
  else
    self:_drawSentenceStrip(graphics, view, catalog, colors, 0, -mainOffsetY, sentence.words)
  end
  self:_drawSlotCursors(graphics, view, -mainOffsetY, sentence.cursorVisible == true)
  -- Category plane sampled at the projected offset with its brightness
  -- and alpha applied as a unit on the composited plane.
  if category.visible == true then
    local offsetX = assert(category.offsetX, "editor drawing requires its category sampling offset")
    local brightness = assert(category.brightness, "editor drawing requires its category brightness")
    assert(brightness <= 0 and brightness >= -16, "editor drawing bounds its category brightness")
    local categoryAlpha = assert(category.alpha, "editor drawing requires its category alpha")
    assert(categoryAlpha >= 0 and categoryAlpha <= 16, "editor drawing bounds its category alpha")
    self:_compositePlane(graphics, categoryAlpha, brightness, function()
      self:_drawCategoryPlane(graphics, variant, menu, colors, offsetX)
    end)
    if category.cursorVisible == true then
      self:_drawProjectedCategoryCursor(graphics, view, menu, category.tab, category.selection)
    end
  end
  -- Word list plane with the frozen visible range and gated chrome,
  -- composited as a unit with the projected list alpha.
  if listed.visible == true then
    local listAlpha = assert(listed.alpha, "editor drawing requires its list alpha")
    assert(listAlpha >= 0 and listAlpha <= 16, "editor drawing bounds its list alpha")
    assert(type(listed.scrollOffsetY) == "number", "editor drawing requires its list scroll offset")
    assert(type(listed.topRow) == "number", "editor drawing requires its list top row")
    assert(type(listed.firstRow) == "number", "editor drawing requires its list first row")
    assert(type(listed.lastRow) == "number", "editor drawing requires its list last row")
    assert(type(listed.row) == "number", "editor drawing requires its list row")
    assert(type(listed.col) == "number", "editor drawing requires its list column")
    assert(type(listed.arrowsVisible) == "table", "editor drawing requires its arrow availability")
    self:_compositePlane(graphics, listAlpha, 0, function()
      self:_drawListPlane(catalog, menu, colors, listed)
    end)
    self:_drawProjectedListChrome(graphics, view, listed)
  end
  -- A prompt hides the chrome and deactivates the cursors; the framed
  -- prompt message replaces the instruction.
  local prompt = view.prompt
  if prompt ~= nil then
    local prompts = interface.prompts
    local promptTokens = type(prompts) == "table" and prompts[prompt.kind] or nil
    self:_drawMessageWindow(status, variant, promptTokens, false)
    if prompt.status ~= nil and prompt.status.active == true and self._prompt ~= nil then
      self._prompt:draw(prompt.status)
    end
    return
  end
  -- Persistent tab patches with their source labels.
  local chromeTab = assert(chrome.tab, "editor drawing requires its displayed tab")
  self:_drawPatch(graphics, variant, chromeTab == "groups" and "groupSelected" or "groupNormal")
  self:_drawPatch(graphics, variant, chromeTab == "abc" and "abcSelected" or "abcNormal")
  self:_drawTabs(variant, interface)
  if chrome.mainButtons == true then
    -- Main button art with its centered labels.
    self:_drawPatch(graphics, variant, "mainButtons")
    local buttons = interface.buttons
    if buttons ~= nil then
      drawCenteredLine(self._text4, buttons[1], CONFIRM_BOX, colors.buttons)
      drawCenteredLine(self._text4, buttons[2], CANCEL_BOX, colors.buttons)
    end
    -- Focus cursors and sentence-mode controls.
    if view.menuFocus == "confirm" then
      self:_drawBlinkFrame(graphics, view, "mainButtonCursorActive", BUTTON_CURSOR.confirm.x, BUTTON_CURSOR.confirm.y)
    elseif view.menuFocus == "cancel" then
      self:_drawBlinkFrame(graphics, view, "mainButtonCursorActive", BUTTON_CURSOR.cancel.x, BUTTON_CURSOR.cancel.y)
    elseif view.mode == 2 then
      self:_drawSequenceFrame(graphics, "templateArrowLeft", 0, TEMPLATE_ARROW_LEFT.x, TEMPLATE_ARROW_LEFT.y)
      self:_drawSequenceFrame(graphics, "templateArrowRight", 0, TEMPLATE_ARROW_RIGHT.x, TEMPLATE_ARROW_RIGHT.y)
      self:_drawSequenceFrame(graphics, "sliderBar", 0, SLIDER_BAR.x, SLIDER_BAR.y)
      local template = view.template
      if type(template) == "table" and type(template.bank) == "number" and type(template.number) == "number" then
        local thumbX = (template.bank * 20 + template.number) * 2 + 28
        self:_drawSequenceFrame(graphics, "sliderThumb", 0, thumbX, 64)
      end
    end
  else
    local buttons = interface.buttons
    if buttons ~= nil then
      self:_drawPatch(graphics, variant, "listButton")
      drawCenteredLine(self._text4, buttons[3], BACK_BOX, colors.buttons)
    end
  end
  -- Framed instruction: full in composition, narrow across the browser.
  local messageWindow = assert(chrome.messageWindow, "editor drawing requires its message window")
  assert(messageWindow == "full" or messageWindow == "narrow", "editor drawing names its message window")
  local tokens = nil
  if messageWindow == "full" then
    tokens = assert(interface.ordinary, "editor drawing requires its ordinary instruction")
  end
  self:_drawMessageWindow(status, variant, tokens, messageWindow == "narrow")
end

---@param self EasyChatRenderer
---@param graphics love.graphics
---@param status table<string, unknown>
---@param view table<string, unknown>
---@param variant table<string, unknown>
function EasyChatRenderer:_drawControlsPane(graphics, status, view, variant)
  -- Persistent base planes below the projected content.
  self:_drawPlane(graphics, variant, "controlsBackdrop", 0, 0)
  self:_drawPlane(graphics, variant, "controlsSentence", 0, 0)
  -- Every ready draw consumes the controller projection: no level-only
  -- branch selects a flat surface or hides dynamic content.
  local panels = assert(view.panels, "editor drawing requires its projected panels")
  self:_drawPanels(graphics, status, view, variant, panels)
end

-- Draws one committed editor status across the plan's native panes. The
-- information pane carries the source page panel with the scrolled
-- sentence plane; the controls pane carries the layered composition,
-- browser, or list surface. Brightness covers both panes after content,
-- matching the source fade order.
---@param graphics love.graphics host graphics namespace
---@param status table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function EasyChatRenderer:drawPair(graphics, status, plan)
  self:_assertLive()
  local view = assert(status.view, "editor drawing requires its view")
  local variant = self:_variant(view)
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  local catalog = status.catalog
  local panes = assert(plan.panes, "editor drawing requires its panes")
  local information, controls = nil, nil
  for _, pane in ipairs(panes) do
    if pane.id == "information" then
      information = pane
    elseif pane.id == "controls" then
      controls = pane
    end
  end
  if information ~= nil then
    LogicalSurface.draw(graphics, information.placement, function()
      self:_drawPlane(graphics, variant, "informationPage", 0, 0)
      -- The SUB sentence rides the transferred plane offset with the
      -- displayed (possibly outgoing) words; home is off-screen below.
      local panels = view.panels
      local sentence = type(panels) == "table" and panels.sentence or nil
      if type(sentence) == "table" then
        self:_drawSentenceStrip(
          graphics,
          view,
          catalog,
          colors,
          SUB_SCROLL.x,
          -(sentence.subOffsetY or -192),
          sentence.words
        )
      else
        self:_drawSentenceStrip(graphics, view, catalog, colors, SUB_SCROLL.x, SUB_SCROLL.y)
      end
    end)
  end
  if controls ~= nil then
    LogicalSurface.draw(graphics, controls.placement, function()
      self:_drawControlsPane(graphics, status, view, variant)
    end)
  end
  local brightness = status.brightness
  if type(brightness) == "number" and brightness > 0 then
    for _, pane in ipairs(panes) do
      local placement = pane.placement
      if placement ~= nil and placement.frame ~= nil then
        LogicalSurface.draw(graphics, placement, function()
          graphics.setColor(0, 0, 0, math.min(1, brightness / 16))
          graphics.rectangle("fill", 0, 0, 256, 192)
          graphics.setColor(1, 1, 1, 1)
        end)
      end
    end
  end
end

-- Idempotent release of the owned scratch surface and the borrowed
-- presentation references; borrowed images, fonts, window, and prompt
-- owners stay alive.
function EasyChatRenderer:release()
  if self._scratch ~= nil then
    self._scratch:release()
    self._scratch = nil
  end
  self._manifest = { variants = {}, sequences = {} }
  self._images = {}
  self._released = true
end

function EasyChatRenderer:dispose()
  self:release()
end

return EasyChatRenderer
