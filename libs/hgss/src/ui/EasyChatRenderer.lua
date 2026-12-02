-- The native Easy Chat 2D composition: draws the committed source plane
-- stack, sentence windows, controls, and prompts over borrowed prepared
-- collaborators. The lease owns every image; the renderer resolves role
-- handles per draw, selects sprite frames from the per-role sprite ticks
-- through the decoded playback modes, and never mutates controller
-- state, the catalog, or the manifest. Steady draws allocate nothing:
-- planes and sprites draw whole through the shared sampler without
-- per-draw quads. Pure drawing: no love acquisition, no input, no saves.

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
---@field _released boolean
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
-- Category plane source offset and hardware brightness factor (master
-- brightness -10 over 16).
local CATEGORY_OFFSET = { x = -4, y = 16 }
local CATEGORY_DIM = 6 / 16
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

---@param opts EasyChatRenderer.Options
---@return EasyChatRenderer
function EasyChatRenderer.new(opts)
  assert(type(opts) == "table", "the editor renderer requires its options")
  assert(type(opts.images) == "table", "the editor renderer borrows its images")
  assert(type(opts.text0) == "table", "the editor renderer borrows its Font0 renderer")
  assert(type(opts.text1) == "table", "the editor renderer borrows its Font1 renderer")
  assert(type(opts.text4) == "table", "the editor renderer borrows its Font4 renderer")
  assert(type(opts.window) == "table", "the editor renderer borrows its window renderer")
  return setmetatable({
    _manifest = checkManifest(opts.manifest),
    _images = opts.images,
    _text0 = opts.text0,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _prompt = opts.prompt,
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
-- handles, or directly for realized RGBA images. Missing images are the
-- lease's failure, never a draw-time fallback: doubles that carry no
-- images draw no planes.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param path string?
---@param x number
---@param y number
function EasyChatRenderer:_drawImage(graphics, path, x, y)
  if type(path) ~= "string" then
    return
  end
  local resolved = self._images[path]
  if resolved == nil then
    return
  end
  if type(resolved) == "table" and resolved.image ~= nil then
    ImageSampling.draw(graphics, resolved, nil, x, y)
  elseif type(resolved.getWidth) == "function" then
    graphics.draw(resolved, x, y)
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
    self:_drawImage(graphics, layer.image, x, y)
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
  self:_drawImage(graphics, patch.image, patch.x, patch.y)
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
  local sequence = sequences[role]
  if sequence == nil then
    return
  end
  local frames = assert(sequence.frames, "sequence " .. role .. " carries frames")
  local frame = frames[selectFrame(sequence, ticks)]
  if frame == nil then
    return
  end
  self:_drawImage(graphics, frame.image, x + (frame.offsetX or 0), y + (frame.offsetY or 0))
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
-- the shared layout, null fields keep their reserved fill.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
---@param catalog table<string, unknown>?
---@param colors table<string, unknown>
---@param ox number native origin x
---@param oy number native origin y
function EasyChatRenderer:_drawSentenceStrip(graphics, view, catalog, colors, ox, oy)
  local layout = view.sentenceLayout
  if layout == nil then
    return
  end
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
      local words = view.words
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
-- inactive cursor.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param view table<string, unknown>
function EasyChatRenderer:_drawSlotCursors(graphics, view)
  local layout = view.sentenceLayout
  if layout == nil then
    return
  end
  local slots = layout.slots or {}
  if #slots == 0 then
    if view.menuFocus == "edit" then
      local cursor = layout.emptyCursor or { x = 128, y = 24 }
      self:_drawBlinkFrame(graphics, view, "sentenceCursorActive", cursor.x, cursor.y)
    end
    return
  end
  local slot = view.slot or 1
  for index, entry in ipairs(slots) do
    local cursor = assert(entry.cursor, "sentence slots carry their cursor anchor")
    if index == slot then
      self:_drawBlinkFrame(graphics, view, "wordSlotCursorActive", cursor.x, cursor.y)
    else
      self:_drawSequenceFrame(graphics, "wordSlotCursorInactive", 0, cursor.x, cursor.y)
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
---@param interface table<string, unknown>?
function EasyChatRenderer:_drawTabs(variant, interface)
  if interface == nil or interface.tabs == nil then
    return
  end
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  for index, box in ipairs(TAB_BOXES) do
    self:_drawTabLabel(interface.tabs[index], box, colors.tab)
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

---@param self EasyChatRenderer
---@param graphics love.graphics
---@param status table<string, unknown>
---@param view table<string, unknown>
---@param variant table<string, unknown>
function EasyChatRenderer:_drawComposition(graphics, status, view, variant)
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  local catalog = status.catalog
  local assets = status.assets or {}
  local interface = assets.interface
  local mode = view.mode or 0
  -- Sentence window and fields on the controls plane.
  self:_drawSentenceStrip(graphics, view, catalog, colors, 0, 0)
  local prompt = view.prompt
  if prompt ~= nil then
    -- A prompt hides the main buttons and deactivates the composition
    -- cursors; the framed prompt message replaces the instruction.
    local prompts = interface ~= nil and interface.prompts or nil
    local tokens = type(prompts) == "table" and prompts[prompt.kind] or nil
    self:_drawMessageWindow(status, variant, tokens, false)
    if prompt.status ~= nil and prompt.status.active == true and self._prompt ~= nil then
      self._prompt:draw(prompt.status)
    end
    return
  end
  -- Main button art with its centered labels.
  self:_drawPatch(graphics, variant, "mainButtons")
  if interface ~= nil and interface.buttons ~= nil then
    drawCenteredLine(self._text4, interface.buttons[1], CONFIRM_BOX, colors.buttons)
    drawCenteredLine(self._text4, interface.buttons[2], CANCEL_BOX, colors.buttons)
  end
  -- Tab plates with their labels.
  local browserTab = (view.browser ~= nil and view.browser.tab) or "groups"
  self:_drawPatch(graphics, variant, browserTab == "groups" and "groupSelected" or "groupNormal")
  self:_drawPatch(graphics, variant, browserTab == "abc" and "abcSelected" or "abcNormal")
  self:_drawTabs(variant, interface)
  -- Ordinary instruction in its framed window.
  local ordinary = interface ~= nil and interface.ordinary or nil
  self:_drawMessageWindow(status, variant, ordinary, false)
  -- Focus cursors and sentence-mode controls.
  if view.menuFocus == "confirm" then
    self:_drawBlinkFrame(graphics, view, "mainButtonCursorActive", BUTTON_CURSOR.confirm.x, BUTTON_CURSOR.confirm.y)
  elseif view.menuFocus == "cancel" then
    self:_drawBlinkFrame(graphics, view, "mainButtonCursorActive", BUTTON_CURSOR.cancel.x, BUTTON_CURSOR.cancel.y)
  else
    self:_drawSlotCursors(graphics, view)
    if mode == 2 then
      self:_drawSequenceFrame(graphics, "templateArrowLeft", 0, TEMPLATE_ARROW_LEFT.x, TEMPLATE_ARROW_LEFT.y)
      self:_drawSequenceFrame(graphics, "templateArrowRight", 0, TEMPLATE_ARROW_RIGHT.x, TEMPLATE_ARROW_RIGHT.y)
      self:_drawSequenceFrame(graphics, "sliderBar", 0, SLIDER_BAR.x, SLIDER_BAR.y)
      local template = view.template
      if type(template) == "table" and type(template.bank) == "number" and type(template.number) == "number" then
        local thumbX = (template.bank * 20 + template.number) * 2 + 28
        self:_drawSequenceFrame(graphics, "sliderThumb", 0, thumbX, 64)
      end
    end
  end
end

-- Draws the settled category/initial browser: authored labels through
-- the palette roles with the category cursor, the BACK affordance, and
-- the narrow instruction window.
---@param self EasyChatRenderer
---@param graphics love.graphics
---@param status table<string, unknown>
---@param view table<string, unknown>
---@param variant table<string, unknown>
---@param initial boolean? abc tab instead of groups
function EasyChatRenderer:_drawBrowser(graphics, status, view, variant, initial)
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  local assets = status.assets or {}
  local menu = assets.menu or {}
  local interface = assets.interface
  local browser = view.browser or {}
  local group = browser.group
  if initial then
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
      drawTriple(self._text0, label, baseX + (16 - width) / 2, baseY, colors.categoryEnabled)
    end
    if group ~= nil and group ~= EasyChatRenderer.BACK then
      local cell = grid[(group or 0) + 1]
      if type(cell) == "table" and type(cell.x) == "number" and type(cell.y) == "number" then
        self:_drawBlinkFrame(graphics, view, "initialCursorActive", cell.x + 26, cell.y + 72)
      end
    end
  else
    local groups = menu.groups or {}
    for index, entry in ipairs(groups) do
      local column = (index - 1) % 3
      local row = math.floor((index - 1) / 3)
      local label = entry.labelTokens or {}
      local triple = #(entry.wordIds or {}) == 0 and colors.categoryDisabled or colors.categoryEnabled
      local width = #label > 0 and self._text0:lineWidth(label) or 0
      drawTriple(self._text0, label, 12 + column * 80 + (72 - width) / 2, 56 + row * 24, triple)
    end
    if group ~= nil and group ~= EasyChatRenderer.BACK then
      local column = group % 3
      local row = math.floor(group / 3)
      self:_drawBlinkFrame(graphics, view, "categoryCursorActive", 48 + column * 80, 64 + row * 24)
    end
  end
  if group == EasyChatRenderer.BACK then
    self:_drawBlinkFrame(graphics, view, "backCursor", BACK_BOX.x - 8, BACK_BOX.y + 4)
  end
  if interface ~= nil and interface.buttons ~= nil then
    self:_drawPatch(graphics, variant, "listButton")
    drawCenteredLine(self._text4, interface.buttons[3], BACK_BOX, colors.buttons)
  end
  self:_drawMessageWindow(status, variant, nil, true)
end

---@param self EasyChatRenderer
---@param graphics love.graphics
---@param status table<string, unknown>
---@param view table<string, unknown>
---@param variant table<string, unknown>
function EasyChatRenderer:_drawList(graphics, status, view, variant)
  local colors = assert(variant.colors, "the editor variant carries its palette roles")
  local assets = status.assets or {}
  local menu = assets.menu or {}
  local interface = assets.interface
  local catalog = status.catalog
  local browser = view.browser or {}
  local list = view.list or { row = 0, col = 0, topRow = 0, quit = false }
  local offered = {}
  if browser.tab == "abc" then
    local entry = (menu.initials or {})[(browser.group or 0) + 1]
    offered = (entry ~= nil and entry.candidates) or {}
  else
    local entry = (menu.groups or {})[(browser.group or 0) + 1]
    offered = (entry ~= nil and entry.wordIds) or {}
  end
  local flat = {}
  for _, candidate in ipairs(offered) do
    flat[#flat + 1] = candidate
  end
  local topRow = list.topRow or 0
  for row = 0, 4 do
    for col = 0, 1 do
      local wordId = flat[topRow * 2 + row * 2 + col + 1]
      if wordId ~= nil and catalog ~= nil and catalog.wordTokens ~= nil then
        drawTriple(self._text0, catalog:wordTokens(wordId), 32 + col * 112, 48 + row * 24, colors.listWord)
      end
    end
  end
  if list.quit then
    self:_drawBlinkFrame(graphics, view, "backCursor", BACK_BOX.x - 8, BACK_BOX.y + 4)
  else
    self:_drawBlinkFrame(graphics, view, "listWordCursorActive", 72 + (list.col or 0) * 112, 56 + (list.row or 0) * 24)
  end
  self:_drawSequenceFrame(graphics, "listArrowUp", 0, 228, 48)
  self:_drawSequenceFrame(graphics, "listArrowDown", 0, 228, 104)
  if interface ~= nil and interface.buttons ~= nil then
    self:_drawPatch(graphics, variant, "listButton")
    drawCenteredLine(self._text4, interface.buttons[3], BACK_BOX, colors.buttons)
  end
  self:_drawMessageWindow(status, variant, nil, true)
end

---@param self EasyChatRenderer
---@param graphics love.graphics
---@param status table<string, unknown>
---@param view table<string, unknown>
---@param variant table<string, unknown>
function EasyChatRenderer:_drawControlsPane(graphics, status, view, variant)
  -- Persistent lower plane with the dimmed scrolling category map.
  self:_drawPlane(graphics, variant, "controlsBackdrop", 0, 0)
  graphics.setColor(CATEGORY_DIM, CATEGORY_DIM, CATEGORY_DIM, 1)
  self:_drawImage(
    graphics,
    (assert(variant.layers, "the editor variant carries its layer planes").categoryPlane or {}).image,
    -CATEGORY_OFFSET.x,
    -CATEGORY_OFFSET.y
  )
  self:_drawImage(graphics, (variant.layers.categoryPlane or {}).image, -CATEGORY_OFFSET.x - 512, -CATEGORY_OFFSET.y)
  graphics.setColor(1, 1, 1, 1)
  -- Upper sentence plane with the button patch regions masked in the
  -- base; the patch records restore the exact tiles.
  self:_drawPlane(graphics, variant, "controlsSentence", 0, 0)
  local level = view.level
  if level == "list" then
    self:_drawList(graphics, status, view, variant)
  elseif level == "categories" or level == "abc" then
    self:_drawBrowser(graphics, status, view, variant, level == "abc")
  elseif level == "transition" then
    self:_drawMessageWindow(status, variant, nil, true)
  else
    self:_drawComposition(graphics, status, view, variant)
  end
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
      self:_drawSentenceStrip(graphics, view, catalog, colors, SUB_SCROLL.x, SUB_SCROLL.y)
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

-- Idempotent release of the borrowed presentation references; borrowed
-- images, fonts, window, and prompt owners stay alive.
function EasyChatRenderer:release()
  self._manifest = { variants = {}, sequences = {} }
  self._images = {}
  self._released = true
end

function EasyChatRenderer:dispose()
  self:release()
end

return EasyChatRenderer
