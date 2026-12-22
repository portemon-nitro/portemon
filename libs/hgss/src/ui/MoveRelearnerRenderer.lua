-- The move reminder / singleton tutor application's drawing: the source's own
-- two screens -- the main screen's surface with the subject's Pokémon picture,
-- species/level window and learned-moves panel, and the bottom screen's
-- framed windows, list rows with their PP,
-- detail pane, description, message window and TEACH/RETURN buttons -- plus
-- the yes/no prompt the source opens over the message window. Every value
-- drawn comes from an immutable reminder snapshot and from the generated
-- reminder family; the renderer never loads an asset, advances a timer or
-- mutates the lesson.
--
-- The host placement mirrors the other dual-screen children: a genuine
-- world/touch pair draws both screens through their own placements, a wide or
-- tall host places them side by side or stacked, and a single surface shows
-- the interactive screen alone. Pointer taps resolve through the published
-- plan, so the source's list rows, its two buttons and the prompt answers are
-- reachable by mouse and touch as well as by the pad.
--
-- Retail sources (tmp/refs/pokeheartgold):
-- src/application/move_relearner/move_relearner_app.c
-- (sMoveRelearnerWindowTemplates, sMoveRelearnerMessageIds,
-- MoveRelearner_DrawListRows, MoveRelearner_PrintMoveInfo,
-- MoveRelearner_PrintStaticTexts, MoveRelearner_GridOnTouch,
-- MoveRelearner_ShowYesNo) and src/yes_no_prompt.c (the prompt's own button
-- boxes), with the art from NARC_a_1_1_0.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")
local YesNoPromptRenderer = require("libs.hgss.src.ui.YesNoPromptRenderer")

---@class MoveRelearnerRenderer
---@field private _graphics table<string, unknown>
---@field private _manifest table<string, unknown>
---@field private _images table<string, ImageAssetPoolLease> borrowed pool leases by staged path
---@field private _picture { page: string, frame: { x: integer, y: integer, width: integer, height: integer } }
---@field private _measureDisplay fun(): table<string, unknown>
---@field private _session ApplicationPresentation
---@field private _text table<string, unknown> borrowed field text renderer
---@field private _window table<string, unknown>? borrowed window frame renderer
---@field private _frameIndex integer? the player's selected window frame
---@field private _lines table<integer, table<string, unknown>> compiled source lines by id
---@field private _moveIcons table<string, unknown>? shared move-icons manifest
---@field private _promptManifest table<string, unknown>? field-UI manifest carrying the compact prompt
---@field private _promptRenderer table<string, unknown>? owned compact prompt renderer
---@field private _quads table<string, love.Quad> source viewports built for the button sheet
local MoveRelearnerRenderer = {}
MoveRelearnerRenderer.__index = MoveRelearnerRenderer

-- The source text ink inside the framed windows (MoveRelearner_PrintString
-- MAKE_TEXT_COLOR(1, 2, 0)).
local TEXT_PALETTE = {
  foreground = { r = 248, g = 248, b = 248, a = 1 },
  shadow = { r = 88, g = 88, b = 88, a = 1 },
  background = { r = 0, g = 0, b = 0, a = 1 },
}
-- MOVE_RELEARNER_VISIBLE_ROWS and the source row height inside the list
-- window's own tiles.
local VISIBLE_ROWS = 4
local ROW_HEIGHT = 32
-- The compiled line columns (sMoveRelearnerMessageIds): the tutor lesson reads
-- its prompts from the first eleven ids and the reminder from the next eleven.
local COLUMN_BASE = {
  tutor = 0,
  relearn = 11,
}
-- The label ids the detail pane, the buttons and the titles draw (msg_0747).
local LABEL = {
  category = 22,
  power = 23,
  accuracy = 24,
  pp = 25,
  none = 33,
  returnButton = 34,
  teach = 35,
  title = 36,
  monName = 37,
  level = 38,
  knownMoves = 39,
}
-- MoveRelearner_CreatePokepic places the subject's 3D picture at (52, 128)
-- on the main screen.
local PORTRAIT_ANCHOR = { x = 52, y = 128 }

local MAIN_NATIVE = { id = "main", width = 256, height = 192 }
local SUB_NATIVE = { id = "sub", width = 256, height = 192 }
local INPUT_KEY = "move-relearner"
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }

---@param manifest table<string, unknown>
---@return table<integer, table<string, unknown>>
local function lineIndex(manifest)
  local index = {}
  for _, line in ipairs(assert(manifest.messages, "the reminder manifest carries its lines")) do
    local record = assert(line, "a compiled line is a record") --[[@as table<string, unknown>]]
    local id = assert(record.id) --[[@as integer]]
    index[id] = record
  end
  return index
end

---@class MoveRelearnerRenderer.Options
---@field graphics table<string, unknown>
---@field manifest table<string, unknown>
---@field images table<string, ImageAssetPoolLease> borrowed pool leases by staged path
---@field picture { page: string, frame: table<string, integer> }
---@field measureDisplay fun(): table<string, unknown>
---@field text table<string, unknown>
---@field window table<string, unknown>?
---@field frameIndex integer?
---@field moveIcons table<string, unknown>?
---@field promptManifest table<string, unknown>?

---@param opts MoveRelearnerRenderer.Options
---@return MoveRelearnerRenderer
function MoveRelearnerRenderer.new(opts)
  assert(type(opts) == "table", "the reminder renderer requires its options")
  assert(type(opts.graphics) == "table", "the reminder renderer draws through the graphics namespace")
  local manifest = assert(opts.manifest, "the reminder renderer requires its family")
  assert(type(manifest) == "table", "the reminder family arrives as a record")
  assert(type(opts.measureDisplay) == "function", "the reminder renderer requires the display facts")
  assert(type(opts.images) == "table", "the reminder renderer requires its realized images")
  local picture = assert(opts.picture, "the reminder renderer requires its subject picture")
  assert(type(picture.frame) == "table", "the subject picture carries its frame")
  local self = setmetatable({
    _graphics = opts.graphics,
    _manifest = manifest,
    _images = opts.images,
    _picture = picture,
    _measureDisplay = opts.measureDisplay,
    _text = assert(opts.text, "the reminder renderer requires the field text renderer"),
    _window = opts.window,
    _frameIndex = opts.frameIndex,
    _moveIcons = opts.moveIcons,
    _promptManifest = opts.promptManifest,
    _promptRenderer = nil,
    _quads = {},
    _lines = lineIndex(manifest),
  }, MoveRelearnerRenderer)
  local renderer = self
  local function resolveTarget(view, x, y)
    return renderer:targetAt(view, x, y)
  end
  self._session = ApplicationPresentation.new(MoveRelearnerRenderer.interface(manifest, resolveTarget))
  return self
end

---@param path string
---@return ImageAssetPoolLease
function MoveRelearnerRenderer:_image(path)
  return assert(self._images[path], "the reminder image is not realized: " .. tostring(path))
end

-- One source rectangle of a staged sheet drawn at its destination pixel
-- position, through the shared sampler when the lease supports it.
---@param path string
---@param sx integer
---@param sy integer
---@param sw integer
---@param sh integer
---@param dx number
---@param dy number
function MoveRelearnerRenderer:_drawSubrect(path, sx, sy, sw, sh, dx, dy)
  local image = self:_image(path)
  local lg = self._graphics
  local width = image.width
  local height = image.height
  if type(lg.newQuad) == "function" then
    local key = path .. "\0" .. sx .. "," .. sy .. "," .. sw .. "," .. sh
    local quad = self._quads[key]
    if quad == nil then
      quad = lg.newQuad(sx, sy, sw, sh, width, height)
      self._quads[key] = quad
    end
    if type(image.drawQuad) == "function" then
      image:drawQuad(lg, quad, dx, dy)
      return
    end
  end
  if type(image.draw) == "function" then
    image:draw(lg, dx, dy)
  end
end

-- One framed source window in pixels (the templates carry 8px tiles).
---@param key string
---@return { x: integer, y: integer, width: integer, height: integer, framed: boolean }
function MoveRelearnerRenderer:_box(key)
  local windows = assert(self._manifest.windows, "the reminder manifest carries its windows")
  local record = assert(windows[key], "the reminder manifest carries the " .. key .. " window")
  return {
    x = assert(record.x) --[[@as integer]],
    y = assert(record.y) --[[@as integer]],
    width = assert(record.width) --[[@as integer]],
    height = assert(record.height) --[[@as integer]],
    framed = record.framed == true,
  }
end

-- One compiled source line with its source substitutions filled from the
-- snapshot: the subject's display name and the selected move's name.
---@param id integer
---@param status table<string, unknown>
---@return string?
function MoveRelearnerRenderer:lineText(id, status)
  local line = self._lines[id]
  if line == nil then
    return nil
  end
  local text = assert(line.text, "a compiled line carries its text") --[[@as string]]
  local selected = status.moves[status.cursor + 1 + (status.scrollOffset or 0)]
  local moveName = selected ~= nil and selected.label or nil
  local base = COLUMN_BASE[assert(status.mode, "a reminder snapshot names its mode")]
  local messageIndex = id - base
  if (messageIndex == 5 or messageIndex == 10) and type(status.known) == "table" then
    local replacedIndex = status.selected
    if type(replacedIndex) == "number" and replacedIndex >= 0 and replacedIndex < 4 then
      local replaced = status.known[replacedIndex + 1]
      if replaced ~= nil then
        moveName = assert(replaced.label, "a replaced move carries its display name")
      end
    end
  end
  ---@param value string
  ---@return string
  local function escape(value)
    return (value:gsub("%%", "%%%%"))
  end
  local monText = status.nickname
  if id == LABEL.monName and status.speciesName ~= nil then
    monText = status.speciesName
  end
  text = text:gsub("{mon}", escape(assert(monText) --[[@as string]]))
  if moveName ~= nil then
    text = text:gsub("{move}", escape(moveName --[[@as string]]))
  end
  if status.level ~= nil then
    text = text:gsub("{number}", escape(tostring(status.level)))
  end
  return text
end

-- Measures one source string through the borrowed field font renderer.
---@param text string
---@return integer
function MoveRelearnerRenderer:_textWidth(text)
  local widthOf = self._text.textWidth
  local width = type(widthOf) == "function" and widthOf(self._text, text) or 0
  return math.floor(assert(type(width) == "number", "the field text renderer measures widths") and width or 0)
end

-- Prints text at one exact window-relative source position.
---@param box { x: integer, y: integer, width: integer, height: integer, framed: boolean }
---@param text string
---@param dx integer
---@param dy integer
local function drawTextAt(self, box, text, dx, dy)
  assert(type(text) == "string" and text ~= "", "a drawn source line carries its text")
  self._text:drawTextWithPalette(text, box.x + dx, box.y + dy, TEXT_PALETTE)
end

-- Splits a compiled source line into its visible text rows, stepping one
-- 16px text row and never drawing past the window height.
---@param box { x: integer, y: integer, width: integer, height: integer, framed: boolean }
---@param text string
---@param dx integer
---@param dy integer
local function drawLinesAt(self, box, text, dx, dy)
  local row = 0
  local maxRows = math.max(1, math.floor(box.height / 16))
  for line in (text .. "\n"):gmatch("(.-)\n") do
    if row >= maxRows then
      break
    end
    if line ~= "" then
      drawTextAt(self, box, line, dx, dy + row * 16)
    end
    row = row + 1
  end
end

-- MoveRelearner_PrintString alignment 1: right-aligned inside the window.
---@param box { x: integer, y: integer, width: integer, height: integer, framed: boolean }
---@param text string
---@param dy integer
local function drawRight(self, box, text, dy)
  assert(type(text) == "string" and text ~= "", "a drawn source line carries its text")
  drawTextAt(self, box, text, box.width - self:_textWidth(text), dy)
end

-- MoveRelearner_PrintString alignment 2: centred inside the window.
---@param box { x: integer, y: integer, width: integer, height: integer, framed: boolean }
---@param text string
---@param dy integer
local function drawCentre(self, box, text, dy)
  assert(type(text) == "string" and text ~= "", "a drawn source line carries its text")
  drawTextAt(self, box, text, math.floor((box.width - self:_textWidth(text)) / 2), dy)
end

-- The source list: four row backgrounds copied from the button sheet at
-- their source destination tiles (selected/normal/empty), with the four
-- list rows printed over them and the focused row highlighted.
---@param status table<string, unknown>
function MoveRelearnerRenderer:_drawList(status)
  local box = self:_box("list")
  local buttons = assert(self._manifest.buttons, "the reminder manifest carries its button tiles") --[[@as table]]
  local sheet = assert(buttons.image) --[[@as string]]
  local offset = status.scrollOffset or 0
  for row = 0, VISIBLE_ROWS - 1 do
    local record = status.moves[offset + row + 1]
    local sourceY = 0
    if record == nil then
      sourceY = 32
    elseif row == status.cursor then
      sourceY = 64
    end
    self:_drawSubrect(sheet, 0, sourceY, 128, 32, 0, 32 + row * ROW_HEIGHT)
  end
  local ppLine = self._lines[LABEL.pp]
  local ppLabel = ppLine ~= nil and assert(ppLine.text) --[[@as string]] or nil
  for row = 0, VISIBLE_ROWS - 1 do
    local record = status.moves[offset + row + 1]
    if record ~= nil then
      if row == status.cursor then
        self._text:drawFocusIndicator(nil, box.x + 4, box.y + row * ROW_HEIGHT + 2)
      end
      drawTextAt(self, box, assert(record.label) --[[@as string]], 0, row * ROW_HEIGHT)
      if ppLabel ~= nil then
        drawTextAt(self, box, ppLabel, 16, row * ROW_HEIGHT + 16)
      end
      local ppText = string.format("%2d/%-2d", assert(record.pp), assert(record.maxPp))
      drawTextAt(self, box, ppText, 45, row * ROW_HEIGHT + 16)
    end
  end
end

-- The detail pane (MoveRelearner_PrintMoveInfo): the selected move's category,
-- its power or "---", its accuracy or "---" and its PP.
---@param status table<string, unknown>
function MoveRelearnerRenderer:_drawDetail(status)
  local selected = status.moves[status.cursor + 1 + (status.scrollOffset or 0)]
  if selected == nil then
    return
  end
  local none = self._lines[LABEL.none]
  local noneText = none ~= nil and assert(none.text) --[[@as string]] or "---"
  local function label(id, key)
    local line = self._lines[id]
    if line ~= nil then
      drawTextAt(self, self:_box(key), assert(line.text) --[[@as string]], 0, 0)
    end
  end
  label(LABEL.category, "categoryLabel")
  label(LABEL.power, "powerLabel")
  label(LABEL.accuracy, "accuracyLabel")
  local value = assert(selected) --[[@as table<string, unknown>]]
  local categories = type(self._moveIcons) == "table" and self._moveIcons.categories or nil
  local visual = type(categories) == "table" and value.category ~= nil and categories[value.category] or nil
  if type(visual) == "table" then
    local offset = visual.offset or { x = 0, y = 0 }
    local lg = self._graphics
    lg.setColor(1, 1, 1, 1)
    self:_image(assert(visual.image) --[[@as string]]):draw(lg, 236 + (offset.x or 0), 40 + (offset.y or 0))
  end
  drawRight(self, self:_box("power"), value.power > 1 and tostring(value.power) or noneText, 0)
  drawRight(self, self:_box("accuracy"), value.accuracy ~= 0 and tostring(value.accuracy) or noneText, 0)
  local description = assert(value.description, "a catalog move carries its description") --[[@as string]]
  if description ~= "" then
    drawTextAt(self, self:_box("description"), description, 0, 0)
  end
end

-- The source buttons: only the two used 8x4-tile source rectangles are
-- copied to their destination tiles (TEACH at 120,160 and RETURN at
-- 192,160), with the framed captions and flash highlight kept.
---@param status table<string, unknown>
function MoveRelearnerRenderer:_drawButtons(status)
  local buttons = assert(self._manifest.buttons, "the reminder manifest carries its button tiles") --[[@as table]]
  local lg = self._graphics
  local sheet = assert(buttons.image) --[[@as string]]
  local teach = self:_box("teach")
  local returnButton = self:_box("returnButton")
  lg.setColor(1, 1, 1, 1)
  local teachSourceX = status.learnButton ~= false and 64 or 0
  self:_drawSubrect(sheet, teachSourceX, 96, 64, 32, teach.x, 160)
  self:_drawSubrect(sheet, 64, 96, 64, 32, returnButton.x, 160)
  local teachLine = self._lines[LABEL.teach]
  if teachLine ~= nil then
    drawCentre(self, teach, assert(teachLine.text) --[[@as string]], 4)
  end
  local returnLine = self._lines[LABEL.returnButton]
  if returnLine ~= nil then
    drawCentre(self, returnButton, assert(returnLine.text) --[[@as string]], 4)
  end
  if status.flash == "teach" then
    self._text:drawFocusIndicator(nil, teach.x, teach.y)
  elseif status.flash == "return" then
    self._text:drawFocusIndicator(nil, returnButton.x, returnButton.y)
  end
end

-- The message window prints the current source line; an open question draws the
-- source's two prompt boxes with the held answer highlighted.
---@param status table<string, unknown>
function MoveRelearnerRenderer:_drawMessage(status)
  local window = self._window
  if window == nil then
    return
  end
  local box = self:_box("message")
  window:drawWindow(box, self._frameIndex, self._text:windowBackgroundColor())
  local message = status.message
  if message ~= nil then
    local mode = assert(status.mode, "a reminder snapshot names its mode")
    local base = assert(COLUMN_BASE[mode], "a reminder snapshot names the source line column")
    local line = self:lineText(base + message, status)
    if line ~= nil then
      drawLinesAt(self, box, line, 0, 0)
    end
  end
  local question = status.question
  if question == nil then
    return
  end
  local prompt = self:_prompt()
  if prompt ~= nil then
    local yes = self:_box("promptYes")
    local no = self:_box("promptNo")
    prompt:draw({
      active = true,
      selected = assert(question.selection, "a reminder question names its answer"),
      selectionHighlighted = true,
      buttons = {
        yes = { x = yes.x, y = yes.y, width = yes.width, height = yes.height },
        no = { x = no.x, y = no.y, width = no.width, height = no.height },
      },
    })
    return
  end
  for _, entry in ipairs({ { key = "promptYes", answer = "yes" }, { key = "promptNo", answer = "no" } }) do
    local target = self:_box(entry.key)
    window:drawWindow(target, self._frameIndex, self._text:windowBackgroundColor())
    if question.selection == entry.answer then
      self._text:drawFocusIndicator(nil, target.x + 4, target.y + 4)
    end
  end
end

-- Lazily binds the shared compact prompt art over the realized prompt atlas
-- borrows; absent prompt chrome keeps the source window fallback.
---@return table<string, unknown>?
function MoveRelearnerRenderer:_prompt()
  if self._promptRenderer ~= nil then
    return self._promptRenderer
  end
  local manifest = self._promptManifest
  if type(manifest) ~= "table" or type(self._graphics.newQuad) ~= "function" then
    return nil
  end
  self._promptRenderer = YesNoPromptRenderer.newPrepared({
    manifest = manifest,
    graphics = self._graphics,
    images = self._images,
  })
  return self._promptRenderer
end

-- Draws the source scroll arrows only while the list can scroll in that
-- direction: down at (0,168) and up at (40,168).
---@param status table<string, unknown>
function MoveRelearnerRenderer:_drawScrollArrows(status)
  local arrows = self._manifest.scrollArrows
  if type(arrows) ~= "table" then
    return
  end
  local lg = self._graphics
  lg.setColor(1, 1, 1, 1)
  local offset = status.scrollOffset or 0
  if offset + VISIBLE_ROWS < #assert(status.moves) then
    self:_image(assert(arrows.down.image) --[[@as string]]):draw(lg, 0, 168)
  end
  if offset > 0 then
    self:_image(assert(arrows.up.image) --[[@as string]]):draw(lg, 40, 168)
  end
end

-- The main screen: the source's own surface, the subject's Pokémon picture at
-- its source centre, the species/level window, and the learned-moves panel.
---@param status table<string, unknown>
function MoveRelearnerRenderer:_drawMain(status)
  local lg = self._graphics
  local main = assert(self._manifest.main, "the reminder manifest carries its top screen") --[[@as table]]
  lg.setColor(1, 1, 1, 1)
  self:_image(assert(main.image) --[[@as string]]):draw(lg, 0, 0)
  local picture = self._picture
  local frame = picture.frame
  local image = self:_image(picture.page)
  local width = assert(frame.width) --[[@as number]]
  local height = assert(frame.height) --[[@as number]]
  local x = PORTRAIT_ANCHOR.x - width / 2
  local y = PORTRAIT_ANCHOR.y - height / 2
  image:draw(lg, x - frame.x, y - frame.y)
  local monNameBox = self:_box("monName")
  local monName = self:lineText(LABEL.monName, status)
  if monName ~= nil then
    drawTextAt(self, monNameBox, monName, 0, 0)
  end
  local levelLine = self:lineText(LABEL.level, status)
  if levelLine ~= nil then
    drawRight(self, monNameBox, levelLine, 16)
  end
  local knownTitle = self._lines[LABEL.knownMoves]
  if knownTitle ~= nil then
    drawTextAt(self, self:_box("knownTitle"), assert(knownTitle.text) --[[@as string]], 0, 4)
  end
  local knownBox = self:_box("knownMoves")
  local ppLine = self._lines[LABEL.pp]
  local ppLabel = ppLine ~= nil and assert(ppLine.text) --[[@as string]] or nil
  for index = 0, 3 do
    local known = status.known and status.known[index + 1] or nil
    if known ~= nil then
      local y0 = index * 32
      drawTextAt(self, knownBox, assert(known.label) --[[@as string]], 0, y0)
      if ppLabel ~= nil then
        drawTextAt(self, knownBox, ppLabel, 16, y0 + 16)
      end
      local ppText = string.format("%2d/%-2d", assert(known.pp), assert(known.maxPp))
      drawTextAt(self, knownBox, ppText, 45, y0 + 16)
    end
  end
end

-- Draws one screen of the pair through its placement. Only the sub screen is
-- interactive: the source's touch targets live on the touch screen.
---@param status table<string, unknown>
---@param paneId string
function MoveRelearnerRenderer:drawPane(status, paneId)
  if paneId == "main" then
    self:_drawMain(status)
    return
  end
  assert(paneId == "sub", "the reminder draws its main and sub screens")
  local lg = self._graphics
  local sub = assert(self._manifest.sub, "the reminder manifest carries its bottom screen") --[[@as table]]
  lg.setColor(1, 1, 1, 1)
  self:_image(assert(sub.image) --[[@as string]]):draw(lg, 0, 0)
  local title = self._lines[LABEL.title]
  if title ~= nil then
    drawTextAt(self, self:_box("title"), assert(title.text) --[[@as string]], 0, 4)
  end
  self:_drawList(status)
  self:_drawDetail(status)
  self:_drawButtons(status)
  self:_drawMessage(status)
  self:_drawScrollArrows(status)
  lg.setColor(1, 1, 1, 1)
end

-- Draws one immutable snapshot through the published plan.
---@param status table<string, unknown> the live reminder snapshot
---@param _ string? the subject name the application carries
function MoveRelearnerRenderer:draw(status, _)
  assert(type(status) == "table", "the reminder renderer draws a snapshot")
  assert(
    status.kind == PokemonCareInterface.KINDS.move_relearner,
    "the reminder renderer draws the reminder application"
  )
  local measurement = self._measureDisplay()
  self._session:resolve(measurement, status)
  local plan = self._session:plan() --[[@as table<string, unknown>]]
  local panes = plan.panes or {}
  for _, pane in ipairs(panes) do
    local renderer = self
    LogicalSurface.draw(self._graphics, pane.placement, function()
      renderer:drawPane(status, assert(pane.id, "reminder panes carry identities"))
    end)
  end
  self._graphics.setColor(1, 1, 1, 1)
end

---@param box { x: integer, y: integer, width: integer, height: integer, framed: boolean }
---@param x number logical x on the bottom screen
---@param y number logical y on the bottom screen
---@return boolean whether the point lands inside the box
local function inside(box, x, y)
  return x >= box.x and x < box.x + box.width and y >= box.y and y < box.y + box.height
end

-- The source touch targets on the bottom screen: the four list rows, the two
-- buttons, and the prompt's own answer boxes while a question is open.
---@param status table<string, unknown>
---@param x number logical x on the bottom screen
---@param y number logical y on the bottom screen
---@return table<string, unknown>? target
function MoveRelearnerRenderer:targetAt(status, x, y)
  local question = status.question
  if question ~= nil then
    if inside(self:_box("promptYes"), x, y) then
      return { kind = "answer", answer = "yes" }
    end
    if inside(self:_box("promptNo"), x, y) then
      return { kind = "answer", answer = "no" }
    end
    return nil
  end
  if inside(self:_box("teach"), x, y) then
    return { kind = "teach" }
  end
  if inside(self:_box("returnButton"), x, y) then
    return { kind = "return" }
  end
  if y >= 168 and y <= 191 then
    if x >= 0 and x <= 39 and (status.scrollOffset or 0) + VISIBLE_ROWS < #assert(status.moves) then
      return { kind = "scroll", direction = 1 }
    end
    if x >= 40 and x <= 79 and (status.scrollOffset or 0) > 0 then
      return { kind = "scroll", direction = -1 }
    end
  end
  local list = self:_box("list")
  if not inside(list, x, y) then
    return nil
  end
  local row = math.floor((y - list.y) / ROW_HEIGHT)
  if row < 0 or row >= VISIBLE_ROWS then
    return nil
  end
  local index = (status.scrollOffset or 0) + row
  if status.moves[index + 1] == nil then
    return nil
  end
  return { kind = "row", index = index }
end

-- Maps the scheduler's pointer edges into the source touch targets. The
-- published plan inverts the host point into the interactive screen's own
-- logical coordinates, so the same rectangles drive mouse and touch.
---@param uiEvents table[] the scheduler UI event list
---@param view table<string, unknown> the live reminder snapshot
---@return table<string, unknown>? the first resolved target
function MoveRelearnerRenderer:mapPointer(uiEvents, view)
  local measurement = self._measureDisplay()
  self._session:resolve(measurement, view)
  local mapped = self._session:mapInput(uiEvents or {}, view)
  for _, event in ipairs(mapped) do
    if event.type == "pointer_target" then
      return event.target --[[@as table<string, unknown>]]
    end
  end
  return nil
end

local function noopRender(_, _, _) end

---@return nil
local function noopMap(_, _, _)
  return nil
end

-- The reminder's host placements. The pair resolver draws both source screens;
-- a single-surface host shows the interactive screen alone, exactly like the
-- other dual-screen children.
---@param manifest table<string, unknown>
---@param resolveTarget fun(view: table<string, unknown>, x: number, y: number): table<string, unknown>?
---@return table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): table<string, unknown>>
function MoveRelearnerRenderer.interface(manifest, resolveTarget)
  assert(type(manifest) == "table", "the reminder interface requires its family")
  assert(type(resolveTarget) == "function", "the reminder interface resolves its source touch targets")

  ---@param panes table[]
  ---@param frames table[]
  ---@param mapInput fun(event: table<string, unknown>, view: table<string, unknown>, plan: table<string, unknown>): table<string, unknown>?
  ---@return table<string, unknown>
  local function plan(panes, frames, mapInput)
    return {
      panes = panes,
      frames = frames,
      content = { family = manifest },
      inputKey = INPUT_KEY,
      render = noopRender,
      mapInput = mapInput,
    }
  end

  ---@param event table<string, unknown> session-inverted logical input on its own pane
  ---@param view table<string, unknown>
  ---@return table<string, unknown>?
  local function mapPairedInput(event, view)
    if event.type ~= "pointer_down" or event.paneId ~= SUB_NATIVE.id then
      return nil
    end
    local target = resolveTarget(view, event.x, event.y)
    if target == nil then
      return nil
    end
    return { type = "pointer_target", target = target }
  end

  ---@return table<string, unknown>
  local function inactivePlan()
    return {
      panes = {},
      frames = {},
      content = {},
      inputKey = INPUT_KEY .. "-inactive",
      render = noopRender,
      mapInput = noopMap,
    }
  end

  ---@param context ApplicationLayout.Context
  ---@return table<string, unknown>
  local function nativeLike(context)
    local geometry = ApplicationLayout.coverOrFrame(context, SUB_NATIVE, { maxOverdraw = ZERO_CROP })
    local placement = geometry.placements[SUB_NATIVE.id]
    if placement == nil then
      return inactivePlan()
    end
    return plan({
      { id = MAIN_NATIVE.id, placement = placement, interactive = false },
      { id = SUB_NATIVE.id, placement = placement, interactive = true },
    }, geometry.frames or {}, mapPairedInput)
  end

  ---@param context ApplicationLayout.Context
  ---@return table<string, unknown>
  local function dualDisplay(context)
    local geometry = ApplicationLayout.nativeDual(context, MAIN_NATIVE, SUB_NATIVE, {
      lower = { maxOverdraw = ZERO_CROP },
    })
    local main = geometry.placements[MAIN_NATIVE.id]
    local sub = geometry.placements[SUB_NATIVE.id]
    if main == nil or sub == nil then
      return inactivePlan()
    end
    return plan({
      { id = MAIN_NATIVE.id, placement = main, interactive = false },
      { id = SUB_NATIVE.id, placement = sub, interactive = true },
    }, geometry.frames or {}, mapPairedInput)
  end

  ---@param context ApplicationLayout.Context
  ---@param horizontal boolean
  ---@return table<string, unknown>
  local function paired(context, horizontal)
    local geometry
    if horizontal then
      geometry = ApplicationLayout.sideBySide(context, MAIN_NATIVE, SUB_NATIVE)
    else
      geometry = ApplicationLayout.stacked(context, MAIN_NATIVE, SUB_NATIVE)
    end
    if geometry == nil then
      return nativeLike(context)
    end
    local main = geometry.placements[MAIN_NATIVE.id]
    local sub = geometry.placements[SUB_NATIVE.id]
    if main == nil or sub == nil then
      return inactivePlan()
    end
    return plan({
      { id = MAIN_NATIVE.id, placement = main, interactive = false },
      { id = SUB_NATIVE.id, placement = sub, interactive = true },
    }, geometry.frames or {}, mapPairedInput)
  end

  local function wide(context)
    return paired(context, true)
  end
  local function tall(context)
    return paired(context, false)
  end
  return {
    dualDisplay = dualDisplay,
    nativeLike = nativeLike,
    wide = wide,
    tall = tall,
  }
end

-- Releases the owned presentation session. Realized images and the borrowed
-- text/window renderers belong to the field presentation that created them.
function MoveRelearnerRenderer:release()
  local prompt = self._promptRenderer
  self._promptRenderer = nil
  if prompt ~= nil then
    prompt:release()
  end
  self._quads = {}
  if self._session ~= nil then
    self._session:dispose()
    self._session = nil
  end
end

return MoveRelearnerRenderer
