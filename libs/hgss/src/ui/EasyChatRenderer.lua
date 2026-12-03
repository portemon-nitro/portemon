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
-- Source sprite anchors (panels CreateCursor/MoveCursor, word-list arrow
-- creation): the Back cursor at (224,176) and the list arrows at
-- (240,80)/(240,128). Touch hitboxes already cover these anchors.
local BACK_CURSOR = { x = 224, y = 176 }
local LIST_ARROW_UP = { x = 240, y = 80 }
local LIST_ARROW_DOWN = { x = 240, y = 128 }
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
  "listButton",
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
  assert(type(opts.prompt) == "table", "the editor renderer borrows its required choice prompt")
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

-- The closed decoded playback enum (G2dDecoder PLAY_MODE table).
local PLAY_MODES = {
  forward = true,
  forward_loop = true,
  reverse = true,
  reverse_loop = true,
}

-- Selects one sprite frame from its role elapsed ticks through the
-- decoded playback mode: looping sequences wrap over their loop region
-- (loopStartFrameIdx to the end), one-shot sequences clamp at their
-- terminal frame, reversed modes walk from the end. The per-role
-- timeline is the single clock: authored transparent frames blank the
-- sprite, so no second blink gate exists. The manifest schema guarantees
-- every frame carries a positive integral duration and a valid loop
-- index, so the selector consumes them strictly with no defaults.
---@param sequence table<string, unknown>
---@param ticks integer
---@return integer selected frame index
local function selectFrame(sequence, ticks)
  local frames = assert(sequence.frames, "sprite sequences carry their frames")
  local count = #frames
  assert(count > 0, "sprite sequences carry frames")
  local playMode = assert(sequence.playMode, "sprite sequences carry a decoded playback mode")
  assert(PLAY_MODES[playMode], "sprite sequences carry a decoded playback mode")
  local looping = playMode == "forward_loop" or playMode == "reverse_loop"
  local reversed = playMode == "reverse" or playMode == "reverse_loop"
  local total = 0
  for index = 1, count do
    local duration = frames[index].duration
    assert(type(duration) == "number" and duration > 0, "sprite frames carry positive timing")
    total = total + duration
  end
  local loopStart = assert(sequence.loopStartFrameIdx, "sprite sequences carry their loop index")
  assert(
    type(loopStart) == "number" and loopStart >= 0 and loopStart < count,
    "sprite sequences carry a valid loop index"
  )
  local loopStartTime = 0
  for index = 1, loopStart do
    loopStartTime = loopStartTime + frames[index].duration
  end
  local loopDur = total - loopStartTime
  -- The loop region is the frame-index-defined suffix loopStart..end:
  -- forward modes enter it at loopStartTime, reversed modes enter the
  -- same suffix from its end. A forward time prefix must never offset
  -- a reversed walk.
  if looping and ticks >= total then
    local offset = (ticks - total) % loopDur
    if not reversed then
      local elapsed = loopStartTime + offset
      for index = 1, count do
        elapsed = elapsed - frames[index].duration
        if elapsed < 0 then
          return index
        end
      end
      return count
    else
      local elapsed = offset
      for index = count, loopStart + 1, -1 do
        elapsed = elapsed - frames[index].duration
        if elapsed < 0 then
          return index
        end
      end
      return loopStart + 1
    end
  end
  local elapsed = math.min(ticks, total - 1)
  if not reversed then
    for index = 1, count do
      elapsed = elapsed - frames[index].duration
      if elapsed < 0 then
        return index
      end
    end
    return count
  else
    for index = count, 1, -1 do
      elapsed = elapsed - frames[index].duration
      if elapsed < 0 then
        return index
      end
    end
    return 1
  end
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
  local spriteTicks = assert(view.spriteTicks, "editor views carry their per-role sprite clocks")
  local elapsed = assert(spriteTicks[role], "editor views clock every drawn blink role")
  assert(type(elapsed) == "number", "sprite clocks carry numeric ticks")
  return math.floor(elapsed)
end

-- Draws one cursor frame from the single per-role timeline: the decoded
-- sequence (including its authored transparent frames) decides
-- visibility, so the controller sprite clock is the only blink clock.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
---@param role string blinking sprite role
---@param x number
---@param y number
function EasyChatRenderer:_drawBlinkFrame(graphics, view, role, x, y)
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

-- Draws the single selected MAIN slot cursor: retail creates precisely
-- one MAIN cursor and one SUB counterpart and moves that pair when slot
-- selection changes. The inactive sequence denotes the selected cursor
-- when deactivated, never a marker on an unselected field. The caller
-- draws the SUB counterpart separately on the information pane.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
---@param sentence table<string, unknown> projected sentence facts
---@param oy number native sentence plane offset
function EasyChatRenderer:_drawSlotCursors(graphics, view, sentence, oy)
  if sentence.cursorVisible ~= true then
    return
  end
  local layout = view.sentenceLayout
  if layout == nil then
    return
  end
  local active = sentence.cursorActive ~= false
  local slots = layout.slots or {}
  if #slots == 0 then
    local cursor = layout.emptyCursor or { x = 128, y = 24 }
    local role = active and "sentenceCursorActive" or "sentenceCursorInactive"
    if active then
      self:_drawBlinkFrame(graphics, view, role, cursor.x, cursor.y + oy)
    else
      self:_drawSequenceFrame(graphics, role, 0, cursor.x, cursor.y + oy)
    end
    return
  end
  local slot = view.slot or 1
  local entry = slots[slot]
  if entry == nil then
    return
  end
  local cursor = assert(entry.cursor, "sentence slots carry their cursor anchor")
  local role = active and "wordSlotCursorActive" or "wordSlotCursorInactive"
  if active then
    self:_drawBlinkFrame(graphics, view, role, cursor.x, cursor.y + oy)
  else
    self:_drawSequenceFrame(graphics, role, 0, cursor.x, cursor.y + oy)
  end
end

-- Draws the single SUB counterpart cursor at its transferred plane
-- offset: source keeps the SUB sprite on sequence 1 while the MAIN
-- cursor blinks through its active/inactive sequence.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
---@param sentence table<string, unknown> projected sentence facts
---@param oy number native SUB plane offset
function EasyChatRenderer:_drawSubSlotCursor(graphics, view, sentence, oy)
  if sentence.cursorVisible ~= true then
    return
  end
  local layout = view.sentenceLayout
  if layout == nil then
    return
  end
  local slots = layout.slots or {}
  if #slots == 0 then
    local cursor = layout.emptyCursor or { x = 128, y = 24 }
    self:_drawSequenceFrame(graphics, "sentenceCursorInactive", 0, cursor.x, cursor.y + oy)
    return
  end
  local entry = slots[view.slot or 1]
  if entry == nil then
    return
  end
  local cursor = assert(entry.cursor, "sentence slots carry their cursor anchor")
  self:_drawSequenceFrame(graphics, "wordSlotCursorInactive", 0, cursor.x, cursor.y + oy)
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

-- The framed instruction window with its ordinary text at the window
-- content origin (source prints at (0,0) inside the authored window),
-- through the committed user frame.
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
  drawTriple(self._text1, tokens, box.x, box.y, colors.instruction)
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

-- Draws the authored group labels at their source BG1 map positions.
-- Empty groups print the dedicated bank-282 message 12 in the disabled
-- color instead of their normal category name (DrawCategories). Source
-- fills every 72x16 window with palette bank 11 index 15 before printing.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param menu table<string, unknown>
---@param interface table<string, unknown> committed interface text
---@param colors table<string, unknown>
---@param drawX number native horizontal plane translation (negated bg scroll)
function EasyChatRenderer:_drawGroupLabels(graphics, menu, interface, colors, drawX)
  local groups = menu.groups or {}
  local emptyTokens = type(interface) == "table" and interface.categoryEmpty or nil
  for index, entry in ipairs(groups) do
    local column = (index - 1) % 3
    local row = math.floor((index - 1) / 3)
    local rect = { x = drawX + 8 + column * 80, y = 56 + row * 24, width = 72, height = 16 }
    self:_fillRect(graphics, rect, colors.categoryEnabled.background)
    local empty = #(entry.wordIds or {}) == 0
    local label = (empty and emptyTokens) or entry.labelTokens or {}
    local triple = empty and colors.categoryDisabled or colors.categoryEnabled
    local width = #label > 0 and self._text0:lineWidth(label) or 0
    drawTriple(self._text0, label, rect.x + (72 - width) / 2, rect.y, triple)
  end
end

-- Draws the ABC initial letters at their source BG1 map positions: the
-- runtime window opens at tile (34,10) and each letter prints at the grid
-- (x+3,y) in the source enabled/disabled color (DrawInitials). Disabled
-- initials keep focus but never open a list. Source fills the complete
-- 200x64 initial window with palette bank 11 index 15 before printing.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param menu table<string, unknown>
---@param colors table<string, unknown>
---@param drawX number native horizontal plane translation (negated bg scroll)
function EasyChatRenderer:_drawInitialLabels(graphics, menu, colors, drawX)
  self:_fillRect(graphics, { x = drawX + 272, y = 64, width = 200, height = 64 }, colors.categoryEnabled.background)
  local grid = menu.grid or {}
  local initials = menu.initials or {}
  for index, entry in ipairs(initials) do
    local cell = grid[index]
    if type(cell) == "table" and type(cell.x) == "number" and type(cell.y) == "number" then
      local label = entry.labelTokens or {}
      local triple = #(entry.candidates or {}) == 0 and colors.categoryDisabled or colors.categoryEnabled
      drawTriple(self._text0, label, drawX + 272 + cell.x + 3, cell.y + 64, triple)
    end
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
    self:_drawBlinkFrame(graphics, view, "backCursor", BACK_CURSOR.x, BACK_CURSOR.y)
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
      self:_drawBlinkFrame(graphics, view, "backCursor", BACK_CURSOR.x, BACK_CURSOR.y)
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
      self:_drawSequenceFrame(graphics, "listArrowUp", 0, LIST_ARROW_UP.x, LIST_ARROW_UP.y)
    end
    if arrows.down then
      self:_drawSequenceFrame(graphics, "listArrowDown", 0, LIST_ARROW_DOWN.x, LIST_ARROW_DOWN.y)
    end
  end
end

-- Draws the sampled category plane content in native space: the decoded
-- 512-wide source BG1 extent is sampled at the negated bg scroll
-- (groups +4, ABC -252, Y -16), and both authored tab label sets ride
-- the same plane transform so steady and sliding views share one
-- mapping. The second copy 512px away samples the wrapped source
-- columns (for example screen x=0..3 from source 508..511 at the -4
-- origin). The composite caller owns the scratch clip and the unit
-- coefficient; this helper draws the plane pixels only.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param variant table<string, unknown>
---@param menu table<string, unknown> committed menu slice
---@param interface table<string, unknown> committed interface text
---@param colors table<string, unknown>
---@param offsetX number projected bg scroll, fractional mid-transition
function EasyChatRenderer:_drawCategoryPlane(graphics, variant, menu, interface, colors, offsetX)
  local layers = assert(variant.layers, "the editor variant carries its layer planes")
  local plane = assert(layers.categoryPlane, "the editor variant carries its categoryPlane plane")
  local drawX = -offsetX
  local wrapX = drawX < 0 and drawX + 512 or drawX - 512
  self:_drawImage(graphics, "categoryPlane", plane.image, drawX, CATEGORY_IMAGE_Y)
  self:_drawImage(graphics, "categoryPlane", plane.image, wrapX, CATEGORY_IMAGE_Y)
  self:_drawGroupLabels(graphics, menu, interface, colors, drawX)
  self:_drawGroupLabels(graphics, menu, interface, colors, wrapX)
  self:_drawInitialLabels(graphics, menu, colors, drawX)
  self:_drawInitialLabels(graphics, menu, colors, wrapX)
end

-- Draws the word list plane content in native space: the frozen visible
-- rows with the signed in-flight scroll offset, clipped to the source
-- BG2 window bands (y48..160) so outgoing/incoming rows never appear in
-- the top/bottom bands that exclude BG2. The composite caller owns the
-- scratch clip and the unit coefficient; this helper draws the rows.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param catalog table<string, unknown>? borrowed word catalog
---@param menu table<string, unknown> committed menu slice
---@param colors table<string, unknown>
---@param listed table<string, unknown> projected list facts
function EasyChatRenderer:_drawListPlane(graphics, catalog, menu, colors, listed)
  LogicalSurface.clip(graphics, { x = 0, y = 48, width = 256, height = 112 }, function()
    self:_drawProjectedListRows(catalog, colors, projectedOffered(menu, listed.tab, listed.selection), listed)
  end)
end

-- Draws every ready editor surface from the controller panels in source
-- priority order (BG3 plates, BG1 categories, BG2 word list, BG0
-- sentence): transparent independent planes composite back-to-front over
-- the display backdrop fill. BG0 follows the source native window/scroll
-- projection: in-flight transfers sample the top band scrolled and the
-- lower band at Y=0, while settled browse excludes the top band.
-- Text windows carry their source
-- fills; OBJ cursors draw at their proper priority after the BG planes.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param status table<string, unknown>
---@param view table<string, unknown>
---@param variant table<string, unknown>
---@param panels table<string, unknown> projected panel facts
function EasyChatRenderer:_drawPanels(graphics, status, view, variant, panels)
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  -- Screen-owned semantic state stays on the status: the resource bundle
  -- owns only the ready port (renderer/images/fonts), never the menu,
  -- catalog, or frame choice.
  local catalog = assert(status.catalog, "editor drawing requires its word catalog")
  local menu = assert(status.menu, "editor drawing requires its menu slice")
  local interface = assert(catalog.interface, "editor drawing requires its interface text")
  local sentence = assert(panels.sentence, "editor drawing requires its sentence facts")
  local category = assert(panels.category, "editor drawing requires its category facts")
  local listed = assert(panels.list, "editor drawing requires its word list facts")
  local chrome = assert(panels.chrome, "editor drawing requires its chrome facts")
  local mainOffsetY = assert(sentence.mainOffsetY, "editor drawing requires its sentence offset")
  local mask = assert(sentence.windowMask, "editor drawing requires its sentence window mask")
  assert(mask == "none" or mask == "browse" or mask == "closing", "editor drawing names its sentence window mask")
  -- The prompt kind selects the chrome treatment: an incomplete notice
  -- changes the message only and keeps every persistent control; a live
  -- Yes/No choice clears the main buttons, hides the menu cursors and
  -- the slider, and draws the prompt over the preserved background.
  local prompt = view.prompt
  local choiceActive = prompt ~= nil and (prompt.kind == "answer" or prompt.kind == "quit")
  local noticeActive = prompt ~= nil and prompt.kind == "incomplete"
  -- BG3 mode plates first: source DrawModeButton writes MAIN3 before
  -- higher layers composite.
  local chromeTab = assert(chrome.tab, "editor drawing requires its displayed tab")
  self:_drawPatch(graphics, variant, chromeTab == "groups" and "groupSelected" or "groupNormal")
  self:_drawPatch(graphics, variant, chromeTab == "abc" and "abcSelected" or "abcNormal")
  self:_drawTabs(variant, interface)
  -- Category plane sampled at the projected offset with its brightness
  -- and alpha applied as a unit on the composited plane.
  if category.visible == true then
    local offsetX = assert(category.offsetX, "editor drawing requires its category sampling offset")
    local brightness = assert(category.brightness, "editor drawing requires its category brightness")
    assert(brightness <= 0 and brightness >= -16, "editor drawing bounds its category brightness")
    local categoryAlpha = assert(category.alpha, "editor drawing requires its category alpha")
    assert(categoryAlpha >= 0 and categoryAlpha <= 16, "editor drawing bounds its category alpha")
    self:_compositePlane(graphics, categoryAlpha, brightness, function()
      self:_drawCategoryPlane(graphics, variant, menu, interface, colors, offsetX)
    end)
    if category.cursorVisible == true and not choiceActive then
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
      self:_drawListPlane(graphics, catalog, menu, colors, listed)
    end)
    if not choiceActive then
      self:_drawProjectedListChrome(graphics, view, listed)
    end
  end
  -- BG0 sentence plane with the source native window/scroll projection.
  -- Home ("none") draws the whole plane once at its zero offset. Any
  -- in-flight transfer ("closing", covering both the opening scroll
  -- and the closing scroll) samples the top band at the animated scroll
  -- and the lower band at Y=0. Settled browse draws only the lower band
  -- at Y=0: the settled hardware mask 0x1A excludes BG0 from the top
  -- band, so no sentence pixels belong there. OBJ cursors are not BG0
  -- content: the selected MAIN cursor draws once after the planes at
  -- its own projected offset, never inside a BG0 band clip.
  local function drawSentenceAt(offsetY)
    self:_drawPlane(graphics, variant, "controlsSentence", 0, offsetY)
    self:_drawSentenceStrip(graphics, view, catalog, colors, 0, offsetY, sentence.words)
  end
  if mask == "browse" then
    LogicalSurface.clip(graphics, { x = 0, y = 48, width = 256, height = 144 }, function()
      drawSentenceAt(0)
    end)
  elseif mask == "closing" then
    LogicalSurface.clip(graphics, { x = 0, y = 0, width = 256, height = 48 }, function()
      drawSentenceAt(-mainOffsetY)
    end)
    LogicalSurface.clip(graphics, { x = 0, y = 48, width = 256, height = 144 }, function()
      drawSentenceAt(0)
    end)
  else
    drawSentenceAt(-mainOffsetY)
  end
  if sentence.cursorVisible == true and not choiceActive then
    self:_drawSlotCursors(graphics, view, sentence, -mainOffsetY)
  end
  -- Exactly one instruction draw per frame: the ordinary text, the
  -- incomplete notice tokens, or the live choice tokens. The prompt
  -- kind selects the token stream before any chrome paints; a live
  -- choice hides every button row and draws its prompt renderer last,
  -- while a notice keeps the persistent composition chrome below.
  local messageWindow = assert(chrome.messageWindow, "editor drawing requires its message window")
  assert(messageWindow == "full" or messageWindow == "narrow", "editor drawing names its message window")
  local narrow = messageWindow == "narrow"
  local messageTokens = assert(interface.ordinary, "editor drawing requires its ordinary instruction")
  if prompt ~= nil then
    local prompts = interface.prompts
    local promptTokens = type(prompts) == "table" and prompts[prompt.kind] or nil
    if choiceActive then
      messageTokens = promptTokens
      narrow = false
    else
      assert(noticeActive, "non-choice prompts are incomplete notices")
      messageTokens = promptTokens
    end
  end
  -- A live choice owns the prompt surface: no button rows paint below
  -- it. Source DrawMainButtons/DrawListButton copies the art first, then
  -- fills each actual 56x16 / 48x16 text window with palette bank 13
  -- index 14 before printing its label, so transparent patch texels
  -- outside the text windows stay transparent.
  if not choiceActive and chrome.mainButtons == true then
    -- Main button art first, then each filled content window with its
    -- centered label.
    self:_drawPatch(graphics, variant, "mainButtons")
    local buttons = interface.buttons
    if buttons ~= nil then
      self:_fillRect(graphics, CONFIRM_BOX, colors.buttons.background)
      drawCenteredLine(self._text4, buttons[1], CONFIRM_BOX, colors.buttons)
      self:_fillRect(graphics, CANCEL_BOX, colors.buttons.background)
      drawCenteredLine(self._text4, buttons[2], CANCEL_BOX, colors.buttons)
    end
    -- Focus cursor beside the sentence-mode template controls, gated by
    -- the command-owned chrome visibility so the cursor cannot reappear
    -- at the start of a close transition.
    local chromeCursorVisible = chrome.cursorVisible ~= false
    if chromeCursorVisible then
      if view.menuFocus == "confirm" then
        self:_drawBlinkFrame(graphics, view, "mainButtonCursorActive", BUTTON_CURSOR.confirm.x, BUTTON_CURSOR.confirm.y)
      elseif view.menuFocus == "cancel" then
        self:_drawBlinkFrame(graphics, view, "mainButtonCursorActive", BUTTON_CURSOR.cancel.x, BUTTON_CURSOR.cancel.y)
      end
    end
    if sentence.sliderVisible == true and chromeCursorVisible then
      self:_drawSequenceFrame(graphics, "templateArrowLeft", 0, TEMPLATE_ARROW_LEFT.x, TEMPLATE_ARROW_LEFT.y)
      self:_drawSequenceFrame(graphics, "templateArrowRight", 0, TEMPLATE_ARROW_RIGHT.x, TEMPLATE_ARROW_RIGHT.y)
      self:_drawSequenceFrame(graphics, "sliderBar", 0, SLIDER_BAR.x, SLIDER_BAR.y)
      local template = view.template
      if type(template) == "table" and type(template.bank) == "number" and type(template.number) == "number" then
        local thumbX = (template.bank * 20 + template.number) * 2 + 28
        self:_drawSequenceFrame(graphics, "sliderThumb", 0, thumbX, 64)
      end
    end
  elseif not choiceActive then
    -- Browser list affordance: source DrawListButton copies the list art,
    -- then fills the 48x16 Back window before printing its label.
    local buttons = interface.buttons
    if buttons ~= nil then
      self:_drawPatch(graphics, variant, "listButton")
      self:_fillRect(graphics, BACK_BOX, colors.buttons.background)
      drawCenteredLine(self._text4, buttons[3], BACK_BOX, colors.buttons)
    else
      self:_drawPatch(graphics, variant, "listButton")
    end
  end
  self:_drawMessageWindow(status, variant, messageTokens, narrow)
  if choiceActive then
    -- The live choice draws over the preserved tabs and dimmed
    -- background; cursors and the slider stay hidden through the
    -- choiceActive gates above.
    local promptRenderer = assert(self._prompt, "editor drawing requires its prompt renderer")
    local promptStatus = assert(prompt, "choice prompts carry their projected prompt").status
    if promptStatus ~= nil and promptStatus.active == true then
      promptRenderer:draw(promptStatus)
    end
    return
  end
end

---@param self EasyChatRenderer
---@param graphics love.graphics
---@param status table<string, unknown>
---@param view table<string, unknown>
---@param variant table<string, unknown>
function EasyChatRenderer:_drawControlsPane(graphics, status, view, variant)
  -- The display backdrop fill comes first; the transparent staged base
  -- plane composites over it, then the projected planes follow in
  -- source priority order inside _drawPanels.
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  self:_fillRect(graphics, { x = 0, y = 0, width = 256, height = 192 }, colors.controlsBackdrop)
  self:_drawPlane(graphics, variant, "controlsBackdrop", 0, 0)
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
      self:_fillRect(graphics, { x = 0, y = 0, width = 256, height = 192 }, colors.informationBackdrop)
      self:_drawPlane(graphics, variant, "informationPage", 0, 0)
      -- The SUB sentence plane and strip ride the transferred plane
      -- offset with the displayed (possibly outgoing) words; home is
      -- off-screen below. The single SUB cursor rides the same plane.
      local panels = view.panels
      local sentence = type(panels) == "table" and panels.sentence or nil
      local subOy = SUB_SCROLL.y
      local subWords = nil
      if type(sentence) == "table" then
        subOy = -(sentence.subOffsetY or -192)
        subWords = sentence.words
      end
      self:_drawPlane(graphics, variant, "informationSentence", SUB_SCROLL.x, subOy)
      self:_drawSentenceStrip(graphics, view, catalog, colors, SUB_SCROLL.x, subOy, subWords)
      local prompt = view.prompt
      local choiceActive = prompt ~= nil and (prompt.kind == "answer" or prompt.kind == "quit")
      if type(sentence) == "table" and not choiceActive then
        self:_drawSubSlotCursor(graphics, view, sentence, subOy)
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
