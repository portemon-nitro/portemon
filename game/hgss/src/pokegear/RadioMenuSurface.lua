-- Leaf radio control and information surface: composes the discrete
-- tuner pad, preset focus target, reception/title/body/progress paint
-- plan, and typed screen commands over detached program status. Geometry
-- and hit testing come from the one admitted MenuSurface plan; no state
-- is mutated and no image is acquired here. The shell owns dispatch and
-- the shared renderer executes the admitted operations with prepared
-- visuals.

local MenuSurface = require("libs.ui.src.MenuSurface")

---@class RadioMenuSurface
local RadioMenuSurface = {}

---@class RadioMenuSurface.Visuals
---@field main MenuVisualRecord radio main plane visual
---@field second MenuVisualRecord radio second plane visual
---@field upper MenuVisualRecord radio upper information plane visual
---@field sprites table<string, unknown>? compiled radio sprite sets by set name

---@class RadioMenuSurface.BuildOptions
---@field visuals RadioMenuSurface.Visuals? the admitted radio visual records
---@field commands table<string, MenuSurface.CommandSpec>? bound executable subset
---@field extraNodes MenuSurface.Node[]? shell-owned admitted nodes sharing this plan

local DOMAIN_CENTER_X, DOMAIN_CENTER_Y = 128, 92
local PAD_RECT = { x = 76, y = 40, width = 104, height = 104 }
local PAD_CENTER_X = PAD_RECT.x + PAD_RECT.width / 2
local PAD_CENTER_Y = PAD_RECT.y + PAD_RECT.height / 2
-- The three source text windows (pokegear_radio_gfx.c window templates,
-- tile coordinates times eight): the title prints on the lower MAIN_1
-- screen, the host and the two-line scrolling script window on the
-- upper SUB_2 screen. Text is admitted only inside these boxes with
-- matching clips, so no line can spill into the clock or the margins.
local TITLE_RECT = { x = 40, y = 8, width = 176, height = 16 }
local HOST_RECT = { x = 32, y = 128, width = 112, height = 16 }
local SCRIPT_RECT = { x = 16, y = 152, width = 224, height = 32 }
-- The channel-button on/off tile art rides the main plane below the
-- visible 192 rows: the producer's main screen is 38 tiles tall
-- (256x304), tile row 24 (pixel y192) carries the on/off button faces
-- the on-state one button-width (32px) to the right of the off-state,
-- and the buttons draw that art through the admitted clip instead of
-- invented marker fills. The main plane is never cropped to 192 rows.
local BUTTON_STRIP_Y = 192
local BUTTON_ON_SHIFT = 32
local BUTTON_FACE_SIZE = 32
-- The four channel-selection button hit rects in source order
-- (sTuningButtonHitboxes: top, bottom, left, right on the touch grid).
local PRESET_RECTS = {
  { x = 16, y = 48, width = 32, height = 28 },
  { x = 208, y = 48, width = 32, height = 28 },
  { x = 16, y = 112, width = 32, height = 28 },
  { x = 208, y = 112, width = 32, height = 28 },
}

RadioMenuSurface.LAYERS = { "radioControls", "radioInformation" }
RadioMenuSurface.PAD_RECT = PAD_RECT

local COMMAND_KINDS = { "radioPad", "radioPreset", "radioNudge" }

---@param value unknown
---@return boolean
local function isFiniteInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

---@param value unknown
---@return boolean
local function isFiniteNumber(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function validateRadioPad(action, id)
  assert(
    type(action) == "table" and action.kind == "radioPad" and action.control == "dial",
    id .. " needs the admitted tuner pad action"
  )
end

local function validateRadioPreset(action, id)
  assert(type(action) == "table" and action.kind == "radioPreset", id .. " needs the preset action")
  if action.index ~= nil then
    assert(
      type(action.index) == "number" and action.index % 1 == 0 and action.index >= 0 and action.index < 4,
      id .. " names one of the four preset buttons"
    )
  end
end

local DIRECTIONS = { up = true, down = true, left = true, right = true }

local function validateRadioNudge(action, id)
  assert(
    type(action) == "table"
      and action.kind == "radioNudge"
      and type(action.direction) == "string"
      and DIRECTIONS[action.direction] == true,
    id .. " needs a radio fine-tune direction"
  )
end

-- The executable command set for radio controls: the screen binds this
-- created set into its one MenuInteraction and the same set is passed
-- into admitted plan construction.
---@param execute fun(action: table<string, unknown>, origin: string, event: table<string, unknown>?): unknown?
---@return table<string, MenuSurface.CommandSpec>
function RadioMenuSurface.commandSpecs(execute)
  assert(type(execute) == "function", "the radio menu surface binds its command executor")
  return {
    radioPad = {
      gestures = { drag = true },
      validate = validateRadioPad,
      execute = execute,
    },
    radioPreset = {
      gestures = { activateOnDown = true, sameTargetRelease = true },
      validate = validateRadioPreset,
      execute = execute,
    },
    radioNudge = {
      gestures = { sameTargetRelease = true },
      validate = validateRadioNudge,
      execute = execute,
    },
  }
end

-- The command kinds this leaf can admit into a plan.
---@return string[]
function RadioMenuSurface.kinds()
  return COMMAND_KINDS
end

-- Maps one points inside the admitted tuner pad to the tuner domain's
-- discrete dial space once: the admitted square spans the dial circle's
-- bounding box, so the caller's logical aim is not inverted anywhere else.
---@param logicalX number controls-pane logical x
---@param logicalY number controls-pane logical y
---@return number domainX
---@return number domainY
function RadioMenuSurface.toSemanticPad(logicalX, logicalY)
  assert(isFiniteNumber(logicalX) and isFiniteNumber(logicalY), "radio pad aim needs finite logical coordinates")
  return DOMAIN_CENTER_X + (logicalX - PAD_CENTER_X), DOMAIN_CENTER_Y + (logicalY - PAD_CENTER_Y)
end

---@param visual unknown
---@return boolean
local function isVisualRecord(visual)
  assert(type(visual) == "table", "radio surface visuals are canonical records")
  assert(type(visual.image) == "string" and visual.image ~= "", "radio surface visuals name their image")
  assert(isFiniteInteger(visual.width) and visual.width > 0, "radio surface visuals carry a positive width")
  assert(isFiniteInteger(visual.height) and visual.height > 0, "radio surface visuals carry a positive height")
  return true
end

---@param visuals RadioMenuSurface.Visuals
local function checkVisuals(visuals)
  assert(type(visuals) == "table", "the radio surface requires its supplied visuals")
  isVisualRecord(assert(visuals.main, "the radio surface requires its main visual"))
  isVisualRecord(assert(visuals.second, "the radio surface requires its second visual"))
  isVisualRecord(assert(visuals.upper, "the radio surface requires its upper visual"))
end

---@param value unknown
---@param what string
---@return integer
local function requireInteger(value, what)
  assert(isFiniteInteger(value), "the radio surface requires integer " .. what)
  return value --[[@as integer]]
end

-- Splits one formatted broadcast line into its display rows at the
-- field printer's line, prompt and page breaks; the text renderer draws
-- glyphs only and never interprets control characters itself.
---@param text string
---@return string[]
local function textRows(text)
  local rows = {}
  local start = 1
  local index = 1
  while index <= #text do
    local byte = text:byte(index)
    if byte == 10 or byte == 13 or byte == 12 then
      rows[#rows + 1] = text:sub(start, index - 1)
      if byte == 13 and text:byte(index + 1) == 10 then
        index = index + 1
      end
      start = index + 1
    end
    index = index + 1
  end
  rows[#rows + 1] = text:sub(start)
  return rows
end

---@param program unknown
---@return { title: string?, host: string?, body: string[], scroll: { emitted: number, total: number, complete: boolean, offset: number }? }?
local function readProgram(program)
  if program == nil then
    return nil
  end
  assert(type(program) == "table", "the radio program status must be a record")
  local record = program --[[@as table<string, unknown>]]
  if record.title ~= nil then
    assert(type(record.title) == "string", "the radio program title must be text")
  end
  if record.host ~= nil then
    assert(type(record.host) == "string", "the radio program host must be text")
  end
  local body = record.body
  assert(type(body) == "table", "the radio program status carries its detached body")
  local lines = {}
  for index, line in
    ipairs(body --[[@as table<integer, unknown>]])
  do
    assert(type(line) == "string", "radio program body line " .. index .. " must be text")
    lines[index] = line
  end
  local scroll = record.scroll
  if scroll ~= nil then
    assert(type(scroll) == "table", "the radio program status carries its progress record")
    assert(isFiniteNumber(scroll.emitted) and isFiniteNumber(scroll.total), "radio progress carries its counts")
    assert(scroll.offset == nil or isFiniteNumber(scroll.offset), "radio progress carries its scroll offset")
  end
  return {
    title = record.title --[[@as string?]],
    host = record.host --[[@as string?]],
    body = lines,
    scroll = scroll --[[@as { emitted: number, total: number, complete: boolean, offset: number }?]],
  }
end

---@param value table<string, unknown>
---@return { x: number, y: number }
local function readCursor(value)
  local cursor = assert(value.cursor, "the radio status publishes its tuner cursor")
  assert(type(cursor) == "table", "the radio tuner cursor must be a record")
  local record = cursor --[[@as table<string, unknown>]]
  assert(isFiniteNumber(record.x) and isFiniteNumber(record.y), "the radio tuner cursor carries finite coordinates")
  return {
    x = record.x --[[@as number]],
    y = record.y --[[@as number]],
  }
end

-- Composes the admitted radio plan for one detached shell view and the
-- supplied visuals. Radio controls are admitted whenever the card is
-- unregistered-free, unlocked, and not busy; while the strip owns focus
-- the shell's input router keeps non-strip presses from acting on the
-- parked card. The same plan carries the shell-owned strip controls from
-- opts.extraNodes so one interaction owns the whole controls pane.
---@param view table<string, unknown>
---@param opts RadioMenuSurface.BuildOptions?
---@return MenuSurface.Plan
function RadioMenuSurface.build(view, opts)
  assert(type(view) == "table", "the radio surface builds from a shell view")
  opts = opts or {}
  local nodes = {}
  local extra = opts.extraNodes
  if extra ~= nil then
    assert(type(extra) == "table", "extra shell nodes must be a dense list")
    for _, node in ipairs(extra) do
      nodes[#nodes + 1] = node
    end
  end
  if view.tab == "radio" then
    assert(type(view.child) == "table", "the active radio card publishes its status")
    local child = view.child --[[@as table<string, unknown>]]
    local visuals = assert(opts.visuals, "the radio surface requires its supplied visuals")
    checkVisuals(visuals)
    local cursor = readCursor(child)
    local station = requireInteger(child.station, "station")
    assert(station >= 0 and station <= 255, "the radio station stays inside its discrete domain")
    local signal = requireInteger(child.signal, "signal")
    assert(signal >= 0 and signal <= 2, "the radio signal stays inside its reception domain")
    local program = readProgram(child.program)
    local busy = child.busy == true or view.busy == true
    local locked = child.locked == true
      or view.locked == true
      or (
        type(view.cards) == "table" and (view.cards --[[@as table<string, unknown>]]).radio == false
      )
    local interactive = not busy and not locked

    -- Retail layering over shared character tiles with transparent
    -- index-0 pixels: the second screen (MAIN_3, priority 3) draws
    -- first, the tuner cursor OBJ (priority 3) composites over it but
    -- behind the main screen (MAIN_2, priority 2), and the main plane
    -- composites over both; only main-transparent pixels show what is
    -- behind. The preset faces are tile copies inside the main plane,
    -- so they paint after it.
    nodes[#nodes + 1] = MenuSurface.image({
      layer = "radioControls",
      visual = visuals.second,
      at = { x = 0, y = 0 },
    })
    if cursor.x >= 0 and cursor.x <= 256 and cursor.y >= 0 and cursor.y <= 192 then
      local spriteVisual = nil
      local spriteGroups = visuals.sprites
      local radioSet = type(spriteGroups) == "table" and spriteGroups.radio or nil
      -- Compiled sequence 1 is NANR animation 0, the cursor template;
      -- sequences 2-5 are the never-drawn speaker templates.
      local cursorSequence = type(radioSet) == "table" and radioSet[1] or nil
      if type(cursorSequence) == "table" and type(cursorSequence.frames) == "table" then
        local frames = cursorSequence.frames --[[@as table<integer, table<string, unknown>>]]
        local total = 0
        for _, frame in ipairs(frames) do
          local duration = type(frame.duration) == "number" and frame.duration or 1
          total = total + math.max(1, duration)
        end
        if total > 0 then
          local tick = type(view.ticks) == "number" and view.ticks or 0
          local at = cursorSequence.playMode == "forward" and math.min(tick, total - 1) or tick % total
          local elapsed = 0
          for _, frame in ipairs(frames) do
            local duration = math.max(1, type(frame.duration) == "number" and frame.duration or 1)
            if at < elapsed + duration and type(frame.image) == "string" then
              spriteVisual = {
                image = frame.image,
                width = frame.width or 16,
                height = frame.height or 16,
                offsetX = frame.anchorX or 0,
                offsetY = frame.anchorY or 0,
              }
              break
            end
            elapsed = elapsed + duration
          end
        end
      end
      assert(spriteVisual ~= nil, "the radio tuner cursor sprite frame must resolve")
      nodes[#nodes + 1] = MenuSurface.image({
        layer = "radioControls",
        visual = spriteVisual,
        at = { x = cursor.x, y = cursor.y },
      })
    end
    nodes[#nodes + 1] = MenuSurface.image({
      layer = "radioControls",
      visual = visuals.main,
      at = { x = 0, y = 0 },
    })
    -- Channel-button faces: the off-state button art for every button,
    -- replaced by the on-state art for the one button the preset
    -- selection currently lights. The published presetSelected is the
    -- shown selection only; a walk or a cursor grab turns the markers
    -- off without forgetting the remembered button.
    local presetSelected = child.presetSelected
    if presetSelected ~= nil then
      assert(
        type(presetSelected) == "number" and presetSelected % 1 == 0 and presetSelected >= 0 and presetSelected < 4,
        "the radio preset selection names one of the four buttons"
      )
    end
    for index, rect in ipairs(PRESET_RECTS) do
      local selected = presetSelected == index - 1
      nodes[#nodes + 1] = MenuSurface.image({
        layer = "radioControls",
        visual = {
          image = visuals.main.image,
          width = visuals.main.width,
          height = visuals.main.height,
          -- Retail copies one fixed 4x4-tile block to every button:
          -- source tile (0,24) off, (4,24) on, regardless of the
          -- destination rect, so the source column never follows rect.x.
          offsetX = selected and -BUTTON_ON_SHIFT or 0,
          offsetY = -BUTTON_STRIP_Y,
        },
        at = { x = rect.x, y = rect.y },
        -- The copied face is a full 4x4 tiles (32px); the 28px rect
        -- height is only the touch hitbox.
        clip = { x = rect.x, y = rect.y, width = BUTTON_FACE_SIZE, height = BUTTON_FACE_SIZE },
      })
    end
    -- The title window sits on the controls screen above the dial
    -- (its source MAIN_1 layer is the front plane), boxed and clipped
    -- to the window so a long title clips at the window edge.
    if program ~= nil and type(program.title) == "string" and program.title ~= "" then
      nodes[#nodes + 1] = MenuSurface.text({
        layer = "radioControls",
        value = program.title,
        role = "radioTitle",
        placement = { mode = "box", box = TITLE_RECT },
        clip = TITLE_RECT,
      })
    end

    nodes[#nodes + 1] = MenuSurface.image({
      layer = "radioInformation",
      visual = visuals.upper,
      at = { x = 0, y = 0 },
    })
    if program ~= nil then
      if type(program.host) == "string" and program.host ~= "" then
        nodes[#nodes + 1] = MenuSurface.text({
          layer = "radioInformation",
          value = program.host,
          role = "radioHost",
          placement = { mode = "box", box = HOST_RECT },
          clip = HOST_RECT,
        })
      end
      -- The script window shows the latest two display lines at the
      -- source 16px pitch inside its 224x32 box: earlier lines have
      -- scrolled off, and overlong lines clip at the window edge
      -- instead of running into the pane margins. During a window
      -- scroll (or the dispatcher's segment scroll-off) both rows
      -- ride the printer's 2px-per-tick offset upward.
      local rows = {}
      for _, line in ipairs(program.body) do
        for _, rowText in ipairs(textRows(line)) do
          if rowText ~= "" then
            rows[#rows + 1] = rowText
          end
        end
      end
      local scrollOffset = program.scroll ~= nil and (program.scroll.offset or 0) or 0
      local firstRow = math.max(1, #rows - 1)
      for rowIndex = firstRow, #rows do
        local bodyRow = rowIndex - firstRow
        nodes[#nodes + 1] = MenuSurface.text({
          layer = "radioInformation",
          value = rows[rowIndex],
          role = "radioBody",
          placement = {
            mode = "box",
            box = {
              x = SCRIPT_RECT.x,
              y = SCRIPT_RECT.y + bodyRow * 16 - scrollOffset,
              width = SCRIPT_RECT.width,
              height = 16,
              alignment = "left",
              textX = 0,
              textY = 0,
            },
          },
          clip = SCRIPT_RECT,
        })
      end
    end

    if interactive then
      nodes[#nodes + 1] = MenuSurface.control({
        id = "radio:pad",
        identity = "radio:pad",
        layer = "radioControls",
        rect = PAD_RECT,
        hitRect = PAD_RECT,
        gesture = "drag",
        touchable = true,
        focusable = false,
        action = { kind = "radioPad", control = "dial" },
      })
      nodes[#nodes + 1] = MenuSurface.control({
        id = "radio:preset",
        identity = "radio:preset",
        layer = "radioControls",
        rect = PAD_RECT,
        touchable = false,
        focusable = true,
        action = { kind = "radioPreset" },
      })
      for index, rect in ipairs(PRESET_RECTS) do
        nodes[#nodes + 1] = MenuSurface.control({
          id = "radio:preset-" .. (index - 1),
          identity = "radio:preset-" .. (index - 1),
          layer = "radioControls",
          -- Retail snaps on touch-down (FindRectAtTouchNew), never on
          -- release; the focusable preset control keeps the default
          -- gesture for keyboard activation.
          gesture = "activateOnDown",
          rect = rect,
          hitRect = rect,
          touchable = true,
          focusable = false,
          action = { kind = "radioPreset", index = index - 1 },
        })
      end
    end
  end
  return MenuSurface.build(RadioMenuSurface.LAYERS, MenuSurface.group({ children = MenuSurface.list(nodes) }), {
    commands = opts.commands,
    textRoles = {
      radioTitle = true,
      radioHost = true,
      radioBody = true,
    },
  })
end

return RadioMenuSurface
