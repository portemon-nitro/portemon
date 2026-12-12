-- The card game's one admitted menu surface: source-sized controls
-- for the main/info lists, the board cards and side buttons, the
-- memo flag plates and exit, and the text-advance plate, compiled
-- with the retail focus graph (card grid wrapping rows, side edges
-- to the memo/quit controls, selector jumps of two flags with the
-- exit remembering its predecessor). Every control carries its
-- visible paint as a custom operation inside the same control, so
-- the painter emits admitted geometry and hit admission reads the
-- identical rectangles: an override that relocates or hides a
-- control moves both. Execution lives in the controller's bound
-- command handlers (see commandSpecs, built once per open and shared
-- with the screen's MenuInteraction); admission lives in the
-- screen's publication. In selector play the board cards stay
-- painted but admit no press, matching the retail memo handler,
-- which only reads the memo hitboxes.

local MenuSurface = require("libs.ui.src.MenuSurface")

---@class VoltorbFlipMenuSurfacePrepared
---@field preparedVoltorbFlipMenuSurface true
---@field commands table<string, MenuSurface.CommandSpec>? the one bound executable set for this open

---@class VoltorbFlipMenuSurface
local VoltorbFlipMenuSurface = {}

local COMMAND_KINDS = {
  "menuChoose",
  "infoChoose",
  "cardPress",
  "memoSide",
  "quitSide",
  "memoFlag",
  "memoExit",
  "advanceText",
}

--- The command kinds this leaf's plans can admit.
---@return string[]
function VoltorbFlipMenuSurface.kinds()
  return COMMAND_KINDS
end

-- Payload validators for the bound command set: a malformed frozen
-- action fails admission instead of no-oping, and list rows are
-- bounded per stage so an out-of-range row can never fall through
-- to a default branch in execution.
---@param action table<string, unknown>
---@param id string
local function validateMenuRow(action, id)
  assert(
    type(action.index) == "number" and action.index % 1 == 0 and action.index >= 0 and action.index <= 2,
    id .. " needs its row index"
  )
end

---@param action table<string, unknown>
---@param id string
local function validateInfoRow(action, id)
  assert(
    type(action.index) == "number" and action.index % 1 == 0 and action.index >= 0 and action.index <= 3,
    id .. " needs its row index"
  )
end

---@param action table<string, unknown>
---@param id string
local function validateFlagIndex(action, id)
  assert(
    type(action.index) == "number" and action.index % 1 == 0 and action.index >= 0 and action.index <= 3,
    id .. " needs its flag index"
  )
end

local function cardValidator(action, id)
  assert(
    type(action.cardId) == "number" and action.cardId % 1 == 0 and action.cardId >= 0 and action.cardId <= 24,
    id .. " needs its card"
  )
end

-- The one bound executable command set for an open: every pointer,
-- focused, and semantic route dispatches into the controller's
-- single handler with its origin. The same table is bound into the
-- screen's MenuInteraction and passed (via prepare) into plan
-- construction, so admission and execution share one specification.
---@param execute fun(action: table<string, unknown>, origin: string)
---@return table<string, MenuSurface.CommandSpec>
function VoltorbFlipMenuSurface.commandSpecs(execute)
  assert(type(execute) == "function", "the card game menu surface binds its command executor")
  local function spec(validate)
    return { gestures = { activateOnDown = true }, validate = validate, execute = execute }
  end
  return {
    menuChoose = spec(validateMenuRow),
    infoChoose = spec(validateInfoRow),
    cardPress = spec(cardValidator),
    memoSide = spec(nil),
    quitSide = spec(nil),
    memoFlag = spec(validateFlagIndex),
    memoExit = spec(nil),
    advanceText = spec(nil),
  }
end

---@param commands table<string, MenuSurface.CommandSpec>?
---@return VoltorbFlipMenuSurfacePrepared
function VoltorbFlipMenuSurface.prepare(commands)
  if commands ~= nil then
    assert(type(commands) == "table", "the card game menu surface preparation takes its command binding")
  end
  return { preparedVoltorbFlipMenuSurface = true, commands = commands }
end

-- One list row rectangle in native board coordinates: tile column
-- 18, thirteen tiles wide, one sixteen-pixel row per option at the
-- three-tile template pitch.
---@param optionCount integer
---@param index integer zero-based row
---@return table<string, unknown>
function VoltorbFlipMenuSurface.listRowRect(optionCount, index)
  local topTile = 17 - 3 * optionCount
  return { x = 18 * 8, y = (topTile + 1 + 3 * index) * 8, width = 13 * 8, height = 16 }
end

---@param x number
---@param y number
---@param width number
---@param height number
---@return table<string, unknown>
local function rectOf(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

---@class VoltorbFlipMenuSurface.ControlFlags
---@field touchable boolean?
---@field focusable boolean?

-- One control with its admitted paint operation inside it: the
-- custom op carries the control's own rectangle, so paint and hit
-- admission resolve from the same compiled geometry. Board card
-- and list-row paint ride separate layers because the painter emits
-- them at different stages of the board's dim order.
---@param id string
---@param rect table<string, unknown>
---@param action table<string, unknown>
---@param neighbors table<string, string[]>?
---@param paintName string?
---@param paintLayer string?
---@param paintValue table<string, unknown>?
---@param flags VoltorbFlipMenuSurface.ControlFlags?
---@return table<unknown>
local function controlNode(id, rect, action, neighbors, paintName, paintLayer, paintValue, flags)
  flags = flags or {}
  local children = {}
  if paintName ~= nil then
    children[#children + 1] =
      MenuSurface.custom({ layer = paintLayer, name = paintName, rect = rect, value = paintValue })
  end
  return MenuSurface.control({
    id = id,
    layer = paintLayer or "board",
    rect = rect,
    hitRect = rect,
    gesture = "activateOnDown",
    touchable = flags.touchable,
    focusable = flags.focusable,
    neighbors = neighbors,
    action = action,
    children = children,
  })
end

---@param cardId integer
---@return table<string, string[]>
local function cardNeighbors(cardId)
  local row = math.floor(cardId / 5)
  local col = cardId % 5
  local sideId = row <= 2 and "memoSide" or "quitSide"
  return {
    up = { "card:" .. (((row + 4) % 5) * 5 + col) },
    down = { "card:" .. (((row + 1) % 5) * 5 + col) },
    left = col > 0 and { "card:" .. (cardId - 1) } or { sideId },
    right = col < 4 and { "card:" .. (cardId + 1) } or { sideId },
  }
end

---@param lastRow integer
---@param sideId string
---@return table<string, string[]>
local function sideNeighbors(lastRow, sideId)
  local links = {
    left = { "card:" .. (lastRow * 5 + 4) },
    right = { "card:" .. (lastRow * 5) },
  }
  if sideId == "memoSide" then
    links.down = { "quitSide" }
  else
    links.up = { "memoSide" }
  end
  return links
end

-- The selector focus graph: down/right advance (down jumps two
-- flags), left steps back, up jumps two back, and the exit sits
-- after the last flag. Up from the exit restores the flag the
-- selector came from (retail keeps the previous memo button when
-- the cursor moves to the exit), so those links resolve per view.
---@param index integer
---@return table<string, string[]>
local function flagNeighbors(index)
  local neighbors = {
    { right = { "flag:1" }, down = { "flag:2" } },
    { left = { "flag:0" }, right = { "flag:2" }, down = { "flag:3" }, up = { "flag:0" } },
    { left = { "flag:1" }, right = { "flag:3" }, down = { "memoExit" }, up = { "flag:0" } },
    { left = { "flag:2" }, right = { "memoExit" }, down = { "memoExit" }, up = { "flag:1" } },
  }
  return neighbors[index + 1]
end

---@param view table<string, unknown> controller view projection
---@param inert boolean inputs gated (panel animation): paint stands, admission does not
---@return MenuSurface.Node[]
local function boardControls(view, inert)
  local controls = {}
  local selector = view.memoFocused == true
  -- In selector play the retail memo handler reads only the memo
  -- hitboxes: cards paint but admit neither press nor focus.
  local cardFlags = { touchable = not inert and not selector, focusable = not inert and not selector }
  for cardId = 0, 24 do
    local col = cardId % 5
    local row = math.floor(cardId / 5)
    controls[#controls + 1] = controlNode(
      "card:" .. cardId,
      rectOf(8 + 32 * col, 8 + 32 * row, 24, 24),
      { kind = "cardPress", cardId = cardId },
      cardNeighbors(cardId),
      "card",
      "board",
      { cardId = cardId },
      cardFlags
    )
  end
  if view.memoOpen == true then
    local flagRects = {
      rectOf(200, 80, 24, 24),
      rectOf(224, 80, 24, 24),
      rectOf(200, 104, 24, 24),
      rectOf(224, 104, 24, 24),
    }
    -- Touch flag plates read only while the grid cursor is on a
    -- card (touch memo play) or in selector play; a side-focused
    -- cursor ignores them, matching the source touch handler.
    local gridFocused = type(view.focus) == "number"
    local flagFlags = { touchable = not inert and (selector or gridFocused), focusable = selector and not inert }
    for index, rect in ipairs(flagRects) do
      controls[#controls + 1] = controlNode(
        "flag:" .. (index - 1),
        rect,
        { kind = "memoFlag", index = index - 1 },
        flagNeighbors(index - 1),
        "sprite",
        "board",
        { role = "flag", index = index - 1 },
        flagFlags
      )
    end
    local memoLast = type(view.memoLast) == "number" and view.memoLast or 2
    local exitUp = memoLast == 3 and 3 or 2
    -- The exit plate is touchable only in selector play; in touch
    -- memo play the source touch handler falls through it unread.
    local exitFlags = { touchable = not inert and selector, focusable = selector and not inert }
    controls[#controls + 1] = controlNode(
      "memoExit",
      rectOf(224, 128, 24, 24),
      { kind = "memoExit" },
      { left = { "flag:3" }, up = { "flag:" .. exitUp } },
      "sprite",
      "board",
      { role = "memoExit" },
      exitFlags
    )
  end
  return controls
end

---@param count integer
---@param prefix string
---@param kind string
---@param inert boolean
---@return MenuSurface.Node[]
local function listControls(count, prefix, kind, inert)
  local controls = {}
  local flags = inert and { touchable = false, focusable = false } or { touchable = true, focusable = true }
  for index = 0, count - 1 do
    controls[#controls + 1] = controlNode(
      prefix .. ":" .. index,
      VoltorbFlipMenuSurface.listRowRect(count, index),
      { kind = kind, index = index },
      { down = { prefix .. ":" .. ((index + 1) % count) }, up = { prefix .. ":" .. ((index - 1) % count) } },
      "listRow",
      "list",
      { index = index },
      flags
    )
  end
  return controls
end

-- The stage scope for one view: the command kinds its plan may
-- execute under the screen's bound interaction. Selector play
-- admits only the memo plates (cards are inert there), and a list
-- in its press-feedback blink admits nothing.
---@param view table<string, unknown>
---@return string[]
function VoltorbFlipMenuSurface.stageKinds(view)
  if view.listFeedback ~= nil then
    return {}
  end
  if view.boardActive == true then
    if view.memoFocused == true then
      return { "memoFlag", "memoExit", "memoSide", "quitSide" }
    end
    return { "cardPress", "memoSide", "quitSide", "memoFlag", "memoExit" }
  end
  if view.advanceActive == true or view.promptPending == true then
    return { "advanceText" }
  end
  local options = type(view.options) == "table" and view.options or nil
  if options ~= nil and #options == 3 then
    return { "menuChoose" }
  end
  if options ~= nil and #options == 4 then
    return { "infoChoose" }
  end
  return {}
end

-- The board command kinds one view's board controls carry, for
-- build-time command validation (inert controls still carry frozen
-- actions).
---@param view table<string, unknown>
---@return string[]
local function boardKinds(view)
  if view.memoOpen == true then
    return { "cardPress", "memoSide", "quitSide", "memoFlag", "memoExit" }
  end
  return { "cardPress", "memoSide", "quitSide" }
end

-- The persistent memo/quit side plates, composed independently of
-- the dynamic card layer: their icons and labels stand in every
-- non-exiting stage (retail creates both icons with draw flags set
-- regardless of board focus), while admission follows board play
-- exactly like the cards. The sprite paint ops are the anchors the
-- painter resolves icon and label placement from, so an omitted
-- plate hides both and a relocated plate moves both.
---@param view table<string, unknown> controller view projection
---@param inert boolean inputs gated (not board play, or panel busy)
---@return MenuSurface.Node[]
local function sideControls(view, inert)
  local selector = view.memoFocused == true
  local sideFlags = { touchable = not inert, focusable = not inert and not selector }
  local lastRow = type(view.lastRow) == "number" and view.lastRow or 0
  return {
    controlNode(
      "memoSide",
      rectOf(192, 8, 64, 64),
      { kind = "memoSide" },
      sideNeighbors(lastRow, "memoSide"),
      "sprite",
      "board",
      { role = "memoSide" },
      sideFlags
    ),
    controlNode(
      "quitSide",
      rectOf(192, 160, 64, 32),
      { kind = "quitSide" },
      sideNeighbors(lastRow, "quitSide"),
      "sprite",
      "board",
      { role = "quitSide" },
      sideFlags
    ),
  }
end

-- Whether the view's board pane carries the visible card layer.
-- boardActive alone implies it (handcrafted views predate the
-- explicit flag); the controller sets both independently.
---@param view table<string, unknown>
---@return boolean
local function boardVisible(view)
  return view.boardVisible == true or view.boardActive == true
end

---@param commands table<string, MenuSurface.CommandSpec>?
---@param kinds string[]
---@return table<string, MenuSurface.CommandSpec>|nil
local function stageSpecs(commands, kinds)
  if commands == nil or #kinds == 0 then
    return nil
  end
  local subset = {}
  for _, kind in ipairs(kinds) do
    subset[kind] = assert(commands[kind], "the card game command binding needs its " .. kind .. " definition")
  end
  return subset
end

-- Builds the admitted resting plan for one controller view, or an
-- empty plan when no control is live in this stage.

---@class VoltorbFlipMenuSurface.BuildOptions
---@field inert boolean? paint stands but no input is admitted

---@param view table<string, unknown> controller view projection
---@param prepared VoltorbFlipMenuSurfacePrepared? bound command preparation from prepare()
---@param opts VoltorbFlipMenuSurface.BuildOptions?
---@return MenuSurface.Plan
function VoltorbFlipMenuSurface.build(view, prepared, opts)
  assert(type(view) == "table", "the card game menu surface composes from a controller view")
  if prepared ~= nil then
    assert(
      prepared.preparedVoltorbFlipMenuSurface == true,
      "the card game menu surface builds under its prepared binding"
    )
  end
  local inert = opts ~= nil and opts.inert == true
  local options = type(view.options) == "table" and view.options or nil
  local visible = boardVisible(view)
  local boardActive = view.boardActive == true
  local advance = view.promptPending == true or view.advanceActive == true
  -- Visible board and interactive board are independent facts: the
  -- card layer composes whenever the board is present (flip,
  -- counting, award, quit prompt, terminal reveal/clear included)
  -- and admits input only in board play; the advance and list
  -- overlays compose independently over or instead of it.
  local controls = {}
  local boardInert = inert or not boardActive
  if visible then
    for _, control in ipairs(boardControls(view, boardInert)) do
      controls[#controls + 1] = control
    end
  end
  -- The side plates stand through the exit fade (their sprites
  -- are freed only with the overlay); admission follows board play.
  for _, control in ipairs(sideControls(view, boardInert)) do
    controls[#controls + 1] = control
  end
  if advance then
    controls[#controls + 1] = controlNode(
      "advance",
      rectOf(0, 0, 256, 192),
      { kind = "advanceText" },
      {},
      nil,
      nil,
      nil,
      inert and { touchable = false, focusable = false } or { touchable = true, focusable = true }
    )
  end
  if not visible and options ~= nil and #options == 3 then
    for _, control in ipairs(listControls(3, "menu", "menuChoose", inert or view.listFeedback ~= nil)) do
      controls[#controls + 1] = control
    end
  elseif not visible and options ~= nil and #options == 4 then
    for _, control in ipairs(listControls(4, "info", "infoChoose", inert or view.listFeedback ~= nil)) do
      controls[#controls + 1] = control
    end
  end
  local commands = prepared ~= nil and prepared.commands or nil
  -- Inert, selector, feedback, and visible-but-inactive-board stages
  -- carry controls the stage scope does not admit as activatable
  -- commands, so they build geometry-only: the interaction validates
  -- their (non-)activatable targets against the bound set at
  -- publication instead. Fully active board play, a bare advance
  -- overlay, and list stages bind exactly their own kinds.
  local specKinds = {}
  if not inert and view.listFeedback == nil then
    if boardActive and view.memoFocused ~= true then
      specKinds = boardKinds(view)
    elseif not visible and advance then
      specKinds = { "advanceText" }
    elseif not visible and options ~= nil and #options == 3 then
      specKinds = { "menuChoose" }
    elseif not visible and options ~= nil and #options == 4 then
      specKinds = { "infoChoose" }
    end
  end
  if view.exiting ~= true and not boardActive then
    -- The persistent side plates compose here as paint-only
    -- geometry, but their kinds sit outside every non-board stage
    -- scope, so binding them would fail publication and leaving
    -- them unbound would fail this build. The token therefore
    -- builds geometry-only; publication validates the activatable
    -- targets (list rows, the advance plate) against the bound
    -- command set and stage scope directly.
    specKinds = {}
  end
  local token = MenuSurface.build({ "board", "list" }, MenuSurface.group({ children = controls }), {
    commands = stageSpecs(commands, specKinds),
    customOps = { card = true, listRow = true, sprite = true },
  })
  return token
end

return VoltorbFlipMenuSurface
