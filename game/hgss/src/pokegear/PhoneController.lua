-- The phone card's list, sorting, and foreground call owner. Browses the
-- acquired contacts in session order with six-row clipping and bounded
-- scrolling, applies the source automatic sorts with stable ties as
-- view-only reorderings, arms manual move with its own arrow input, and
-- delegates every call stage to one owned conversation engine. A menu
-- call names an outgoing request whose kind follows the rematch-capable
-- contact rule; a direct request entry hides ordinary selection and
-- starts the incoming path at once. Choosing a call starts the live
-- conversation over the contact list with no transition: the source
-- only dims the touchscreen behind the call
-- (PokegearPhone_DimTouchscreenForCall), with no panel animation.
-- Views are detached; status never mutates. Pure module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

local PhoneCall = require("game.hgss.src.pokegear.PhoneCall")
local TrainerPhonePrograms = require("game.hgss.src.pokegear.phone.TrainerPhonePrograms")

---@class PhoneController
---@field _state table<string, unknown> the borrowed durable companion owner
---@field _catalog table<string, unknown> the borrowed contact catalog
---@field _messages table<string, unknown> the borrowed message references
---@field _world table<string, unknown> the borrowed world
---@field _audio table<string, unknown>? the borrowed audio boundary
---@field _random table<string, unknown>? the borrowed companion streams
---@field _assets table<string, unknown>? the borrowed compiled asset family
---@field _call PhoneCall the owned conversation engine
---@field _order string[] the session contact order
---@field _weights table<string, integer[]> source sort weights by contact
---@field _labels table<string, string> row labels by contact
---@field _classes table<string, string> row class tokens by contact
---@field _records table<string, table<string, unknown>> catalog contact records by key
---@field _selected integer zero-based absolute selection
---@field _scroll integer zero-based top offset into the order
---@field _firstBgColor integer the source alternating-row flag, flipped once per scrolled row
---@field _scrollAnim { from: integer, to: integer, elapsed: integer }? the running viewport slide
---@field _mode string list, menu, sort, manual, or call
---@field _tooltips string[]? the owned context labels for normal browse entry
---@field _menuLabels string[]? the owned action and sort option labels for normal browse entry
---@field _entryOwner string menu or host, fixed by the initial entry path
---@field _menuCursor integer zero-based menu cursor
---@field _grab integer? the grabbed absolute index while moving
---@field _callHandle table<string, unknown>? the live conversation handle
---@field _callId integer conversation counter for stable runtime ids
---@field _result table<string, unknown>? the peekable terminal result
---@field _choiceCursor integer zero-based call choice cursor
---@field _held table<string, unknown>? the captured pointer press, when present
---@field _effect fun(sequence: string)? source UI sound effect boundary
---@field _tapAdvances boolean whether call-surface touch presses advance the conversation
---@field _disposed boolean
local PhoneController = {}
PhoneController.__index = PhoneController

local ROW_HEIGHT = 24
local VISIBLE_ROWS = 6
local ROW_X0 = 8
local ROW_X1 = 224
local SCROLL_X0 = 224
local SCROLL_X1 = 248
-- The manual-move arrow strip spans the source touch column x4..36.
local MOVE_STRIP_X0 = 4
local MOVE_STRIP_X1 = 36
local LIST_TOP = 8

-- Source menu option counts: the action menu names three entries, the
-- sort menu five. The labels themselves ride the injected ROM-derived
-- menu labels, never hardcoded text.
local MAIN_OPTION_COUNT = 3
local SORT_OPTION_COUNT = 5

---@param self PhoneController
---@return string[] the three action option labels in source order
local function mainOptions(self)
  local labels = assert(self._menuLabels, "the action menu reads its composed labels")
  return { labels[1], labels[2], labels[3] }
end

---@param self PhoneController
---@return string[] the five sort option labels in source order
local function sortOptions(self)
  local labels = assert(self._menuLabels, "the sort menu reads its composed labels")
  return { labels[4], labels[5], labels[6], labels[7], labels[8] }
end

-- Source context-menu frames in tiles (sContextMenuParam): the list
-- menu sizes to its longest entry, so width 16 frames the interior
-- sixteen tiles per option row exactly like the shared list menu
-- (TouchscreenListMenu_CreateWindows), eighteen tiles across with the
-- borders. The detached frame stays in tiles end-to-end; the renderer
-- hands it to the shared list-menu frame with no pixel round-trip.
local MENU_FRAMES = {
  menu = { x = 13, y = 9, width = 16, options = 3 },
  sort = { x = 13, y = 3, width = 16, options = 5 },
}
local MENU_ROW_PITCH = 24
local MENU_TEXT_TOP = 8
local MENU_TEXT_HEIGHT = 16

-- Source UI tones on the phone card: the contact list and its manual-move
-- mode walk with the gear cursor tone, while the action, sort, and in-call
-- TouchscreenListMenus stay silent themselves and voice the source static
-- tooltip callback's gear decide tone on every move, decision, and cancel.
local CURSOR_SOUND = "SEQ_SE_GS_GEARCURSOR"
local DECIDE_SOUND = "SEQ_SE_GS_GEARDECIDE"

-- In-call choice frames in tiles: one menu identity owns its frame,
-- option count, and first display label entry together, so geometry,
-- labels, and touch bands can never drift apart. Only the savings
-- choice runs today; the other identities keep their frames without
-- enabling new conversation programs.
local SOURCE_CALL_MENUS = {
  [2] = { x = 7, y = 11, width = 22, count = 2, firstMessage = 8 },
  [3] = { x = 7, y = 11, width = 22, count = 2, firstMessage = 10 },
  [4] = { x = 7, y = 9, width = 22, count = 3, firstMessage = 12 },
  [5] = { x = 7, y = 11, width = 22, count = 2, firstMessage = 15 },
  [6] = { x = 13, y = 11, width = 16, count = 2, firstMessage = 18 },
}

-- Fast-forward hitbox in pixels: the four edges order top, bottom,
-- left, right, so the normalized rectangle is half-open x in [8,248)
-- and y in [136,184). The same rectangle feeds hit-testing and the
-- published call view.
local FAST_FORWARD_HITBOX = {
  x = 0x08,
  y = 0x88,
  width = 0xF8 - 0x08,
  height = 0xB8 - 0x88,
}

-- Shared list-menu tap bands inside an in-call choice frame: one 24px
-- row per option with a 16px text band, exactly like the context
-- menus.
local CALL_MENU_TEXT_TOP = 8
local CALL_MENU_ROW_PITCH = 24
local CALL_MENU_TEXT_HEIGHT = 16

---@param value unknown
---@return boolean
local function isNonEmptyString(value)
  return type(value) == "string" and value ~= ""
end

---@param self PhoneController
---@param contact string
---@return boolean rematch-capable through the menu call path
local function isRematchCapable(self, contact)
  -- Invitation-capable callers are the gym leaders and Kenji behind
  -- their generated families; every other contact places an ordinary
  -- menu call. The family rides the catalog record, never key
  -- substrings, so native keys resolve exactly like fixture keys.
  local record = (self._records --[[@as table<string, table<string, unknown>>]])[contact]
  if type(record) ~= "table" then
    return false
  end
  return record.family == "gym" or record.family == "kenji"
end

---@param node unknown
---@return string? path
local function firstImage(node)
  if type(node) ~= "table" then
    return nil
  end
  assert(type(node) == "table", "phone visual scans read record nodes")
  local record = node --[[@as table<string, unknown>]]
  if type(record.image) == "string" then
    return record.image --[[@as string]]
  end
  local keys = {}
  for key in pairs(record) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  for _, key in ipairs(keys) do
    local found = firstImage(record[key])
    if found ~= nil then
      return found
    end
  end
  return nil
end

---@param node unknown
---@param skin integer
---@return string? path
local function skinImage(node, skin)
  if type(node) ~= "table" then
    return nil
  end
  assert(type(node) == "table", "phone visual scans read record nodes")
  local record = node --[[@as table<string, unknown>]]
  if type(record.image) == "string" then
    return record.image --[[@as string]]
  end
  for _, key in ipairs({ skin, 0 }) do
    local entry = record[key]
    if
      type(entry) == "table" and type((entry --[[@as table<string, unknown>]]).image) == "string"
    then
      return (entry --[[@as table<string, unknown>]]).image --[[@as string]]
    end
  end
  return firstImage(record)
end

-- The published-plan render entry: draws the detached phone view over the
-- resolved plan payload. Named so the presentation table carries an alias.
---@param resources table<string, unknown> borrowed host collaborators
---@param snapshot table<string, unknown> the card status carrying the detached view
---@param plan table<string, unknown> the published plan carrying the payload
---@param shell table<string, unknown>? the shell snapshot carrying strip focus, when composed
local function renderPhonePresentation(resources, snapshot, plan, shell)
  local PokegearPhoneRenderer = require("libs.hgss.src.presentation.PokegearPhoneRenderer")
  PokegearPhoneRenderer.draw(resources, snapshot.view, plan.content, shell)
end

-- The information-pane half: the phone's upper plane with the live
-- caller windows. Receives the already-published detached child
-- snapshot and hands its view to the upper renderer.
---@param resources table<string, unknown> borrowed host collaborators
---@param snapshot table<string, unknown> the card status carrying the detached view
---@param plan table<string, unknown> the published plan carrying the payload
local function renderPhoneInformation(resources, snapshot, plan)
  local PokegearPhoneRenderer = require("libs.hgss.src.presentation.PokegearPhoneRenderer")
  local view = assert(
    (snapshot --[[@as table<string, unknown>]]).view,
    "the phone information render reads the published child view"
  )
  PokegearPhoneRenderer.drawInformation(resources, view --[[@as table<string, unknown>]], plan.content)
end

-- The field call entry: the live caller plates and message with the owed
-- choice menu, drawn over whatever the host already painted. The field
-- presents scripted and accepted calls with this instead of the card, so
-- the live field stays visible around the call.
---@param resources table<string, unknown> borrowed host collaborators
---@param snapshot table<string, unknown> the card status carrying the detached view
---@param plan table<string, unknown> the published plan carrying the payload
local function renderPhoneCallWindow(resources, snapshot, plan)
  local PokegearPhoneRenderer = require("libs.hgss.src.presentation.PokegearPhoneRenderer")
  local view = assert(
    (snapshot --[[@as table<string, unknown>]]).view,
    "the phone call window render reads the published child view"
  )
  PokegearPhoneRenderer.drawCallWindow(resources, view --[[@as table<string, unknown>]], plan.content)
end

---@class PhoneController.Options
---@field state table<string, unknown> the durable companion owner
---@field catalog table<string, unknown> the borrowed contact catalog
---@field messages table<string, unknown> the borrowed message references
---@field world table<string, unknown> the borrowed world
---@field audio table<string, unknown>? the audio boundary
---@field random table<string, unknown>? the companion streams
---@field assets table<string, unknown>? the compiled asset family
---@field request { id: string, contact: string, direction: string, kind: string, isScriptedCall: integer?, callScriptID: integer? }? direct call entry
---@field incoming { id: string, contact: string, direction: string, kind: string, isScriptedCall: integer?, callScriptID: integer? }? an answered call a browse entry starts with, returning to the list after hangup
---@field tooltips string[]? the eight context labels for normal browse entry
---@field menuLabels string[]? the eight action and sort option labels for normal browse entry, in source bank order
---@field tapAdvances boolean? whether touch presses on the call surface advance the conversation (field calls)

---@param opts PhoneController.Options
---@return PhoneController
function PhoneController.new(opts)
  assert(type(opts) == "table", "the phone card requires its options")
  assert(
    type(opts.state) == "table"
      and type(opts.state.readPhone) == "function"
      and type(opts.state.setContactOrder) == "function",
    "the phone card requires the durable companion owner"
  )
  assert(
    type(opts.catalog) == "table"
      and type(opts.catalog.contacts) == "table"
      and type(opts.catalog.contactOrder) == "table",
    "the phone card borrows the contact catalog"
  )
  assert(type(opts.messages) == "table", "the phone card borrows its message references")
  assert(type(opts.world) == "table", "the phone card borrows its world")
  assert(opts.audio == nil or type(opts.audio) == "table", "the phone card uses the audio boundary as a record")
  assert(opts.random == nil or type(opts.random) == "table", "the phone card draws through the companion streams")
  assert(opts.assets == nil or type(opts.assets) == "table", "the phone card borrows its asset family as a record")
  assert(opts.tapAdvances == nil or type(opts.tapAdvances) == "boolean", "the phone call tap advance mode is a boolean")
  -- Normal browse entry carries its eight context labels and its eight
  -- action/sort option labels from the composition; direct call entry
  -- never reaches the menus and omits them. The stored arrays are
  -- detached copies, never the caller's.
  local tooltips = nil
  local menuLabels = nil
  if opts.request == nil then
    local given = opts.tooltips
    assert(type(given) == "table", "the phone card reads its context labels through the composition")
    assert(#given == 8, "the phone card reads its eight context labels")
    local copy = {}
    for index = 1, 8 do
      local text = given[index]
      assert(type(text) == "string" and text ~= "", "the phone card reads its eight context labels")
      copy[index] = text
    end
    tooltips = copy
    local givenOptions = opts.menuLabels
    assert(type(givenOptions) == "table", "the phone card reads its menu labels through the composition")
    assert(#givenOptions == 8, "the phone card reads its eight menu labels")
    local optionsCopy = {}
    for index = 1, 8 do
      local text = givenOptions[index]
      assert(type(text) == "string" and text ~= "", "the phone card reads its eight menu labels")
      optionsCopy[index] = text
    end
    menuLabels = optionsCopy
  end
  -- UI tones ride the shared one-shot effect boundary when the audio
  -- owner plays named sequences; toneless fakes simply stay silent.
  local effect = nil
  if type(opts.audio) == "table" and type(opts.audio.play) == "function" then
    local owner = opts.audio --[[@as table<string, unknown>]]
    local playAudio = opts.audio.play --[[@as fun(self: table<string, unknown>, sequence: unknown)]]
    local function playPhoneEffect(sequence)
      playAudio(owner, sequence)
    end
    effect = playPhoneEffect
  end
  local self = setmetatable({
    _state = opts.state,
    _catalog = opts.catalog,
    _messages = opts.messages,
    _world = opts.world,
    _audio = opts.audio,
    _random = opts.random,
    _assets = opts.assets,
    _call = PhoneCall.new({
      state = opts.state,
      catalog = opts.catalog,
      messages = opts.messages,
      world = opts.world,
      audio = opts.audio,
      random = opts.random,
    }),
    _order = {},
    _weights = {},
    _labels = {},
    _classes = {},
    _records = {},
    _selected = 0,
    _scroll = 0,
    _firstBgColor = 0,
    _scrollAnim = nil,
    _mode = "list",
    _selectedContact = nil,
    _entryOwner = opts.request == nil and "menu" or "host",
    _tooltips = tooltips,
    _menuLabels = menuLabels,
    _menuCursor = 0,
    _grab = nil,
    _callHandle = nil,
    _callId = 0,
    _result = nil,
    _choiceCursor = 0,
    _held = nil,
    _effect = effect,
    _tapAdvances = opts.tapAdvances == true,
    _animTick = 0,
    _disposed = false,
  }, PhoneController)
  self:_readCatalog()
  -- A browse entry may open on an answered incoming call (the source
  -- isScriptedLaunch phone app): it owns the call like a menu call, so
  -- hanging up lands on the contact list.
  assert(opts.request == nil or opts.incoming == nil, "a phone entry starts at most one call")
  local request = opts.request or opts.incoming
  if request ~= nil then
    assert(type(request) == "table", "direct phone entry carries its request record")
    for _, name in ipairs({ "id", "contact", "direction", "kind" }) do
      if not isNonEmptyString(request[name]) then
        Errors.raise(ScriptErrors.SCRIPT_INVALID_REFERENCE, "direct phone entry names its " .. name, { field = name })
      end
    end
    self:_beginCall(
      request.contact,
      request.direction,
      request.kind,
      request.id,
      request.isScriptedCall,
      request.callScriptID
    )
  end
  return self
end

-- Reads the canonical saved order for registered contacts. Weights,
-- labels, and class tokens ride along from the same catalog records,
-- resolved only for the registered contacts the session order can
-- display: catalogued-but-unregistered contacts never paint a row, so
-- formatting their message-provider names and classes at open is wasted
-- work on the open path.
function PhoneController:_readCatalog()
  local phone = (self._state --[[@as table<string, unknown>]]).readPhone(self._state)
  assert(type(phone) == "table", "the phone card reads its registered contacts")
  local registered = (phone --[[@as table<string, unknown>]]).contacts
  assert(type(registered) == "table", "the phone card reads its registered contacts")
  local saved = (phone --[[@as table<string, unknown>]]).contactOrder --[[@as string[] ]]
  assert(type(saved) == "table", "the phone card reads its saved contact order")
  local contacts = (self._catalog --[[@as table<string, unknown>]]).contacts --[[@as table[] ]]
  local byKey = {}
  for _, entry in ipairs(contacts) do
    assert(type(entry) == "table", "catalog contacts stay records")
    local record = entry --[[@as table<string, unknown>]]
    assert(isNonEmptyString(record.key), "catalog contacts carry semantic keys")
    local key = record.key --[[@as string]]
    byKey[key] = record
  end
  local order, seen = {}, {}
  for _, key in ipairs(saved) do
    assert(isNonEmptyString(key), "saved phone order entries carry contact keys")
    assert(registered[key] ~= nil, "saved phone order entries are registered")
    assert(byKey[key] ~= nil, "saved phone order entries resolve through the catalog")
    assert(not seen[key], "saved phone order contains each contact once")
    seen[key] = true
    order[#order + 1] = key
  end
  local registeredCount = 0
  for _ in pairs(registered) do
    registeredCount = registeredCount + 1
  end
  assert(#order == registeredCount, "saved phone order contains every registered contact")
  for _, key in ipairs(order) do
    local record = assert(byKey[key], "session order entries resolve through the catalog")
    local weights = (record --[[@as table<string, unknown>]]).sortWeights
    if type(weights) == "table" then
      local list = {}
      for _, weight in
        ipairs(weights --[[@as table[] ]])
      do
        list[#list + 1] = weight
      end
      self._weights[key] = list
    elseif
      (record --[[@as table<string, unknown>]]).sortWeight ~= nil
    then
      assert(
        type((record --[[@as table<string, unknown>]]).sortWeight) == "number",
        "catalog sort weights stay numeric"
      )
      self._weights[key] = {
        (record --[[@as table<string, unknown>]]).sortWeight --[[@as integer]],
      }
    else
      self._weights[key] = {}
    end
    self._records[key] = record
    local label = (record --[[@as table<string, unknown>]]).name
      or (record --[[@as table<string, unknown>]]).label
      or key
    if type(label) == "table" then
      local resolveName = self._messages.resolveName
      assert(type(resolveName) == "function", "native phone names resolve through the field message provider")
      label = resolveName(self._messages, key)
    end
    assert(type(label) == "string", "contact rows carry their label")
    self._labels[key] = label --[[@as string]]
    local class = (record --[[@as table<string, unknown>]]).className
      or (record --[[@as table<string, unknown>]]).class
      or (record --[[@as table<string, unknown>]]).classNameRef
      or ""
    if type(class) == "table" then
      local resolveClass = self._messages.resolveClass
      assert(type(resolveClass) == "function", "native phone classes resolve through the field message provider")
      class = resolveClass(self._messages, key)
    end
    assert(type(class) == "string", "contact rows carry their class token")
    self._classes[key] = class --[[@as string]]
  end
  self._order = order
  self._selected = 0
  self._scroll = 0
  self._firstBgColor = 0
end

---@param contact string
---@param way integer 1-based automatic sort way
---@return integer source weight, defaulting to zero
function PhoneController:_weight(contact, way)
  local weights = self._weights[contact]
  if
    type(weights) == "table" and type((weights --[[@as integer[] ]])[way]) == "number"
  then
    return (weights --[[@as integer[] ]])[way]
  end
  return 0
end

---@return integer the bounded bottom scroll offset
function PhoneController:_maxScroll()
  return math.max(0, #self._order - 6)
end

-- Keeps the absolute selection inside the list and the viewport behind
-- it: scrolling follows the cursor but never exceeds its bound. A
-- viewport shift starts its source slide right away: three eight-pixel
-- ticks per row, so a page chains six singles while the end state lands
-- at once and input gates until the slide settles. The alternating-row
-- flag flips once per scrolled row when the slide settles, exactly like
-- the source single-step chain: a six-row page preserves it while a
-- single row inverts it. Flipping at settle time keeps the moving
-- bitmap on its old colors through every transient tick, the way the
-- source ScrollWindow shift does.
---@param selected integer
function PhoneController:_moveSelection(selected)
  local count = #self._order
  if count == 0 then
    self._selected = 0
    self._scroll = 0
    self._scrollAnim = nil
    return
  end
  self._selected = math.min(math.max(selected, 0), count - 1)
  local from = self._scroll
  if self._selected < self._scroll then
    self._scroll = self._selected
  elseif self._selected > self._scroll + 5 then
    self._scroll = self._selected - 5
  end
  self._scroll = math.min(math.max(self._scroll, 0), self:_maxScroll())
  if self._scroll ~= from then
    self._scrollAnim = { from = from, to = self._scroll, elapsed = 0 }
  end
end

-- Drops held pointer capture: mode changes, menu travel, and call stages
-- never fire a stale release, so a drag across a transition selects
-- nothing.
function PhoneController:cancelPointerCapture()
  self._held = nil
end

-- Starts one foreground conversation on the owned engine. Failures keep
-- their attribution and take no lease; the caller keeps its mode.
---@param contact string
---@param direction string
---@param kind string
---@param id string stable runtime id
---@param isScriptedCall integer? source scripted-call marker
---@param callScriptID integer? source script identity behind scripted calls
function PhoneController:_beginCall(contact, direction, kind, id, isScriptedCall, callScriptID)
  assert(self._callHandle == nil, "one foreground call owns the phone line")
  local ok, handle = pcall(function()
    return self._call:begin({
      id = id,
      contact = contact,
      direction = direction,
      kind = kind,
      isScriptedCall = isScriptedCall,
      callScriptID = callScriptID,
    })
  end)
  if not ok then
    if Errors.is(handle) then
      error(handle, 0)
    end
    Errors.raise(
      ScriptErrors.FEATURE_UNAVAILABLE,
      "phone call construction failed: " .. tostring(handle),
      { contact = contact }
    )
  end
  assert(type(handle) == "table", "conversation construction returns its handle")
  self._callHandle = handle
  self._mode = "call"
  self._choiceCursor = 0
  self._result = nil
  self._held = nil
  if self._call:result(handle) ~= nil then
    self:_finishCall()
  end
end

-- Publishes one terminal call according to the entry owner. Menu calls
-- release their handle and restore the contact list; host calls retain
-- the handle and result until PokegearScriptHost closes them.
---@return boolean whether a terminal handoff occurred
function PhoneController:_finishCall()
  local handle = self._callHandle
  assert(handle ~= nil, "terminal phone calls retain their owner until handoff")
  local result = self._call:result(handle)
  if result == nil then
    return false
  end
  if self._entryOwner == "host" then
    self._result = result
  else
    self._call:release(handle)
    self._callHandle = nil
    self._mode = "list"
    self._held = nil
    self._choiceCursor = 0
    self._selectedContact = nil
  end
  return true
end

-- Names the menu call kind for one contact: rematch-capable contacts
-- inside their source window place invitation calls, every other contact
-- places an ordinary call. Owned here because the menu path is this
-- controller's entry; the engine resolves the program from the kind.
---@param contact string
---@return string kind
function PhoneController:_menuKind(contact)
  if
    isRematchCapable(self, contact)
    and TrainerPhonePrograms.eligible(contact, self._world, self._catalog --[[@as table<string, unknown>]])
  then
    return "rematch"
  end
  return "ordinary"
end

-- The detached menu frame in tiles for touch and presentation: the
-- frame spans 3*options+1 rows (one top row, three rows per option,
-- one bottom row) like the shared list menu.
---@param kind string "menu" or "sort"
---@return table<string, integer>
local function menuFrame(kind)
  local spec = assert(MENU_FRAMES[kind], "phone context menus stay known")
  return { x = spec.x, y = spec.y, width = spec.width, height = 3 * spec.options + 1 }
end

---@param self PhoneController
---@param sequence string
local function playEffect(self, sequence)
  if self._effect ~= nil then
    self._effect(sequence)
  end
end

-- Opens the context menu over the selected row: the source hides the
-- list cursors and prints the menu tooltip behind it. The source
-- selects the contact text with it (selectedIndex), while the cursor
-- focus alone never selects text; browsing keeps every row deselected.
---@param self PhoneController
local function openMenu(self)
  self._mode = "menu"
  self._menuCursor = 0
  self._held = nil
  self._selectedContact = self._selected
  playEffect(self, DECIDE_SOUND)
end

-- Applies one automatic sort way as a view-only reordering: the source
-- weights order the session with stable ties, and the viewport returns
-- to the top. Saved order is untouched; manual move owns persistence.
---@param way integer 1-based automatic sort way
function PhoneController:_applySort(way)
  local decorated = {}
  for position, key in ipairs(self._order) do
    decorated[#decorated + 1] = { key = key, weight = self:_weight(key, way), position = position }
  end
  table.sort(decorated, function(first, second)
    if first.weight ~= second.weight then
      return first.weight < second.weight
    end
    return first.position < second.position
  end)
  local order = {}
  for _, entry in ipairs(decorated) do
    order[#order + 1] = entry.key
  end
  self._order = order
  self._selected = 0
  self._scroll = 0
  self._scrollAnim = nil
  self._selectedContact = nil
  self._mode = "list"
  self._held = nil
end

-- Places the grabbed contact at the cursor and persists the manual order
-- through the durable owner without touching contact identities.
function PhoneController:_dropManual()
  local grab = assert(self._grab, "manual placement grabs a contact first")
  local at = self._selected
  local key = self._order[grab + 1]
  assert(key ~= nil, "manual placement grabs a listed contact")
  table.remove(self._order, grab + 1)
  if at > #self._order then
    at = #self._order
  end
  table.insert(self._order, at + 1, key)
  local copy = {}
  for index, entry in ipairs(self._order) do
    copy[index] = entry
  end
  local setOrder = (self._state --[[@as table<string, unknown>]]).setContactOrder
  assert(type(setOrder) == "function", "manual moves persist through the companion state")
  setOrder(self._state, copy)
  self._grab = nil
  self._mode = "list"
  self._held = nil
  self._selectedContact = nil
  self:_moveSelection(at)
end

---@param x number
---@param y number
---@return integer? absolute row index under the row body, when the point overlaps a row
function PhoneController:_rowAt(x, y)
  if x < ROW_X0 or x >= ROW_X1 then
    return nil
  end
  local slot = math.floor((y - LIST_TOP) / ROW_HEIGHT)
  if slot < 0 or slot >= VISIBLE_ROWS then
    return nil
  end
  local absolute = self._scroll + slot
  if absolute < 0 or absolute >= #self._order then
    return nil
  end
  return absolute
end

-- Handles one tap release: ordinary row taps select and open the row's
-- context menu at once, scroll-strip taps walk, and manual arrows move
-- the move cursor. Row bodies never open menus in manual mode and
-- manual row bodies never select.
---@param x number
---@param y number
function PhoneController:_tap(x, y)
  if self._mode == "manual" then
    -- Retail manual hitboxes are 16px tall (sContactListTouchHitboxes2:
    -- top 8+24i, bottom +16, x4..36); the lower 8px of each 24px band
    -- is dead space, not a superset.
    if x >= MOVE_STRIP_X0 and x < MOVE_STRIP_X1 then
      local slot = math.floor((y - LIST_TOP) / ROW_HEIGHT)
      local within = (y - LIST_TOP) % ROW_HEIGHT
      if slot >= 0 and slot < VISIBLE_ROWS and within < 16 and self._scroll + slot < #self._order then
        local before = self._selected
        self:_moveSelection(self._scroll + slot)
        if self._selected ~= before then
          playEffect(self, DECIDE_SOUND)
        end
      end
    end
    return
  end
  if self._mode ~= "list" then
    return
  end
  local row = self:_rowAt(x, y)
  if row ~= nil then
    self:_moveSelection(row)
    openMenu(self)
    return
  end
  if x >= SCROLL_X0 and x < SCROLL_X1 then
    -- The scroll strip pages exactly like the edge keys.
    if y < LIST_TOP + (VISIBLE_ROWS * ROW_HEIGHT) / 2 then
      if self._scroll > 0 then
        self:_moveSelection(self._selected - VISIBLE_ROWS)
        playEffect(self, CURSOR_SOUND)
      end
    elseif self._scroll < self:_maxScroll() then
      self:_moveSelection(self._selected + VISIBLE_ROWS)
      playEffect(self, CURSOR_SOUND)
    end
  end
end

---@param event table<string, unknown>
function PhoneController:_handleList(event)
  if event.type == "navigate" and type(event.direction) == "string" then
    if event.direction == "up" or event.direction == "down" then
      -- Pushing past the edge of the plain list moves nothing and wraps
      -- nothing, exactly like the source list input: the shell owns
      -- leaving the card, never the list cursor.
      local before = self._selected
      self:_moveSelection(self._selected + (event.direction == "down" and 1 or -1))
      if self._selected ~= before then
        playEffect(self, CURSOR_SOUND)
      end
    elseif event.direction == "left" then
      if self._scroll > 0 then
        self:_moveSelection(self._selected - VISIBLE_ROWS)
        playEffect(self, CURSOR_SOUND)
      end
    elseif event.direction == "right" then
      if self._scroll < self:_maxScroll() then
        self:_moveSelection(self._selected + VISIBLE_ROWS)
        playEffect(self, CURSOR_SOUND)
      end
    end
  elseif event.type == "confirm" then
    if #self._order > 0 then
      openMenu(self)
    end
  elseif event.type == "pointer_down" then
    if type(event.x) == "number" and type(event.y) == "number" then
      self._held = { id = event.pointerId, x = event.x, y = event.y }
    end
  elseif event.type == "pointer_up" then
    local held = self._held
    self._held = nil
    if
      held ~= nil
      and held.id == event.pointerId
      and type(event.x) == "number"
      and type(event.y) == "number"
      and math.abs(event.x - held.x --[[@as number]]) <= 8
      and math.abs(event.y - held.y --[[@as number]]) <= 8
    then
      self:_tap(event.x, event.y)
    end
  elseif event.type == "pointer_move" then
    local held = self._held
    if
      held ~= nil
      and held.id == event.pointerId
      and type(event.x) == "number"
      and type(event.y) == "number"
      and (
        math.abs(event.x - held.x --[[@as number]]) > 8 or math.abs(event.y - held.y --[[@as number]]) > 8
      )
    then
      self._held = nil
    end
  elseif event.type == "pointer_cancel" then
    self._held = nil
  elseif event.type == "pointer_scroll" then
    if event.direction == "up" then
      self:_moveSelection(self._selected - 1)
    elseif event.direction == "down" then
      self:_moveSelection(self._selected + 1)
    end
  end
end

---@param option integer zero-based main-menu option
function PhoneController:_chooseMain(option)
  if option == 0 then
    local contact = self._order[self._selected + 1]
    assert(contact ~= nil, "menu calls name the selected contact")
    self._callId = self._callId + 1
    self:_beginCall(contact, "outgoing", self:_menuKind(contact), "phone-menu-" .. self._callId)
    playEffect(self, DECIDE_SOUND)
  elseif option == 1 then
    self._mode = "sort"
    self._menuCursor = 0
    self._held = nil
    playEffect(self, DECIDE_SOUND)
  else
    self._mode = "list"
    self._held = nil
    self._selectedContact = nil
    playEffect(self, DECIDE_SOUND)
  end
end

-- The zero-based menu row under a tap release, if the tap lands on one.
---@param frame table<string, integer> the menu window frame in tiles
---@param x number touch x in pixels
---@param y number touch y in pixels
---@return integer? zero-based option row
local function menuRowAt(frame, x, y)
  local left, top = frame.x * 8, frame.y * 8
  if x < left or x >= left + frame.width * 8 then
    return nil
  end
  local slot = math.floor((y - top - MENU_TEXT_TOP) / MENU_ROW_PITCH)
  local rowTop = top + MENU_TEXT_TOP + MENU_ROW_PITCH * slot
  if slot < 0 or y < rowTop or y >= rowTop + MENU_TEXT_HEIGHT then
    return nil
  end
  return slot
end

-- The shared menu press window: captures the press, drops it when
-- either axis travels past 8px, and resolves a release to its menu row.
-- Clearing happens before the caller runs its choice, so a choice that
-- changes mode never fires a stale release. Never chooses actions.
---@param self PhoneController
---@param event table<string, unknown>
---@param kind string "menu" or "sort"
---@param count integer option count
---@return integer? zero-based option row
local function menuPointerRow(self, event, kind, count)
  if event.type == "pointer_down" then
    if type(event.x) == "number" and type(event.y) == "number" then
      self._held = { id = event.pointerId, x = event.x, y = event.y }
    end
    return nil
  end
  if event.type == "pointer_move" then
    local held = self._held
    if
      held ~= nil
      and held.id == event.pointerId
      and type(event.x) == "number"
      and type(event.y) == "number"
      and (
        math.abs(event.x - held.x --[[@as number]]) > 8 or math.abs(event.y - held.y --[[@as number]]) > 8
      )
    then
      self._held = nil
    end
    return nil
  end
  if event.type == "pointer_up" then
    local held = self._held
    self._held = nil
    if held == nil or held.id ~= event.pointerId then
      return nil
    end
    if type(event.x) ~= "number" or type(event.y) ~= "number" then
      return nil
    end
    if
      math.abs(event.x - held.x --[[@as number]]) > 8 or math.abs(event.y - held.y --[[@as number]]) > 8
    then
      return nil
    end
    local row = menuRowAt(menuFrame(kind), event.x, event.y)
    if row == nil or row < 0 or row >= count then
      return nil
    end
    return row
  end
  return nil
end

---@param event table<string, unknown>
function PhoneController:_handleMenu(event)
  if event.type == "navigate" and type(event.direction) == "string" then
    if event.direction == "up" then
      self._menuCursor = (self._menuCursor - 1) % MAIN_OPTION_COUNT
      playEffect(self, DECIDE_SOUND)
    elseif event.direction == "down" then
      self._menuCursor = (self._menuCursor + 1) % MAIN_OPTION_COUNT
      playEffect(self, DECIDE_SOUND)
    end
  elseif event.type == "confirm" then
    self:_chooseMain(self._menuCursor)
  elseif event.type == "cancel" then
    self._mode = "list"
    self._held = nil
    self._selectedContact = nil
    playEffect(self, DECIDE_SOUND)
  elseif event.type == "pointer_cancel" then
    self._mode = "list"
    self._held = nil
    self._selectedContact = nil
  elseif event.type == "pointer_down" or event.type == "pointer_move" then
    menuPointerRow(self, event, "menu", MAIN_OPTION_COUNT)
  elseif event.type == "pointer_up" then
    local row = menuPointerRow(self, event, "menu", MAIN_OPTION_COUNT)
    if row ~= nil then
      self:_chooseMain(row)
    end
  end
end

---@param option integer zero-based sort-menu option
function PhoneController:_chooseSort(option)
  if option <= 2 then
    self:_applySort(option + 1)
    playEffect(self, DECIDE_SOUND)
  elseif option == 3 then
    self._mode = "manual"
    self._grab = nil
    self._held = nil
    playEffect(self, DECIDE_SOUND)
  else
    self._mode = "menu"
    self._menuCursor = 1
    self._held = nil
    playEffect(self, DECIDE_SOUND)
  end
end

---@param event table<string, unknown>
function PhoneController:_handleSort(event)
  if event.type == "navigate" and type(event.direction) == "string" then
    if event.direction == "up" then
      self._menuCursor = (self._menuCursor - 1) % SORT_OPTION_COUNT
      playEffect(self, DECIDE_SOUND)
    elseif event.direction == "down" then
      self._menuCursor = (self._menuCursor + 1) % SORT_OPTION_COUNT
      playEffect(self, DECIDE_SOUND)
    end
  elseif event.type == "confirm" then
    self:_chooseSort(self._menuCursor)
  elseif event.type == "cancel" then
    self._mode = "menu"
    self._menuCursor = 1
    self._held = nil
    playEffect(self, DECIDE_SOUND)
  elseif event.type == "pointer_cancel" then
    self._mode = "menu"
    self._menuCursor = 1
    self._held = nil
  elseif event.type == "pointer_down" or event.type == "pointer_move" then
    menuPointerRow(self, event, "sort", SORT_OPTION_COUNT)
  elseif event.type == "pointer_up" then
    local row = menuPointerRow(self, event, "sort", SORT_OPTION_COUNT)
    if row ~= nil then
      self:_chooseSort(row)
    end
  end
end

---@param event table<string, unknown>
function PhoneController:_handleManual(event)
  if event.type == "navigate" and type(event.direction) == "string" then
    if event.direction == "up" or event.direction == "down" then
      local before = self._selected
      self:_moveSelection(self._selected + (event.direction == "down" and 1 or -1))
      if self._selected ~= before then
        playEffect(self, CURSOR_SOUND)
      end
    elseif event.direction == "left" then
      if self._scroll > 0 then
        self:_moveSelection(self._selected - VISIBLE_ROWS)
        playEffect(self, CURSOR_SOUND)
      end
    elseif event.direction == "right" then
      if self._scroll < self:_maxScroll() then
        self:_moveSelection(self._selected + VISIBLE_ROWS)
        playEffect(self, CURSOR_SOUND)
      end
    end
  elseif event.type == "confirm" then
    if self._grab == nil then
      self._grab = self._selected
      self._held = nil
    else
      self:_dropManual()
    end
  elseif event.type == "cancel" or event.type == "pointer_cancel" then
    self._grab = nil
    self._mode = "list"
    self._held = nil
    self._selectedContact = nil
  elseif event.type == "pointer_down" then
    if type(event.x) == "number" and type(event.y) == "number" then
      self._held = { id = event.pointerId, x = event.x, y = event.y }
    end
  elseif event.type == "pointer_up" then
    local held = self._held
    self._held = nil
    if
      held ~= nil
      and held.id == event.pointerId
      and type(event.x) == "number"
      and type(event.y) == "number"
      and math.abs(event.x - held.x --[[@as number]]) <= 8
      and math.abs(event.y - held.y --[[@as number]]) <= 8
    then
      self:_tap(event.x, event.y)
    end
  elseif event.type == "pointer_move" then
    local held = self._held
    if
      held ~= nil
      and held.id == event.pointerId
      and type(event.x) == "number"
      and type(event.y) == "number"
      and (
        math.abs(event.x - held.x --[[@as number]]) > 8 or math.abs(event.y - held.y --[[@as number]]) > 8
      )
    then
      self._held = nil
    end
  end
end

-- The zero-based in-call choice row under a tap release, if the tap
-- lands on an owed option row.
---@param frame table<string, integer> the choice window frame in tiles
---@param x number touch x in pixels
---@param y number touch y in pixels
---@return integer? zero-based option row
local function callMenuRowAt(frame, x, y)
  local left, top = frame.x * 8, frame.y * 8
  if x < left or x >= left + frame.width * 8 then
    return nil
  end
  local slot = math.floor((y - top - CALL_MENU_TEXT_TOP) / CALL_MENU_ROW_PITCH)
  local rowTop = top + CALL_MENU_TEXT_TOP + CALL_MENU_ROW_PITCH * slot
  if slot < 0 or y < rowTop or y >= rowTop + CALL_MENU_TEXT_HEIGHT then
    return nil
  end
  return slot
end

-- Resolves the shared choice projection for one owed choice: the menu
-- identity owns the tile frame, the semantic answers ride the choices,
-- and the display labels ride alongside in the same order. Rendered
-- frames and touch rows consume this one projection, never parallel
-- geometry. A count mismatch is a programming error, not a default menu.
---@param shown table<string, unknown> the detached live call view
---@return table<string, integer> frame, table<integer, string> choices, table<integer, string> labels
local function choiceProjection(shown)
  local menuId = shown.menuId
  local spec = type(menuId) == "number" and SOURCE_CALL_MENUS[
    menuId --[[@as integer]]
  ] or nil
  assert(spec ~= nil, "in-call choices carry a known menu identity")
  local choices = shown.choices
  assert(type(choices) == "table" and #choices == spec.count, "in-call choices match their menu identity")
  local labels = shown.choiceLabels
  assert(type(labels) == "table" and #labels == spec.count, "in-call choices carry their display labels")
  local frame = { x = spec.x, y = spec.y, width = spec.width, height = 3 * spec.count + 1 }
  return frame,
    choices, --[[@as table<integer, string>]]
    labels --[[@as table<integer, string>]]
end

---@param x number touch x in pixels
---@param y number touch y in pixels
---@return boolean inside the fast-forward hitbox
local function fastForwardHit(x, y)
  return x >= FAST_FORWARD_HITBOX.x
    and x < FAST_FORWARD_HITBOX.x + FAST_FORWARD_HITBOX.width
    and y >= FAST_FORWARD_HITBOX.y
    and y < FAST_FORWARD_HITBOX.y + FAST_FORWARD_HITBOX.height
end

-- Translates one tick of call input into at most one engine edge:
-- advancing edges fast-forward the conversation and choice input answers
-- the owed choice. Touch taps route like the choice plumbing: tapping
-- an owed option answers it, while a new touch inside the fast-forward
-- hitbox (or anywhere on a field call's surface) advances at once on
-- press, never again on release. Choice taps keep the drag-cancel release
-- convention. Cancellation and pointer capture drain in updateFixed,
-- never here. Navigation and unrelated pointer input never reach the
-- list, the tabs, or the field behind the call.
---@param event table<string, unknown>
---@return table<string, unknown>? the engine edge, if the event carries one
function PhoneController:_callEdge(event)
  local handle = self._callHandle
  assert(handle ~= nil, "call input steps a live conversation")
  local shown = self._call:view(handle --[[@as table<string, unknown>]])
  local waiting = shown.stage == "choice" and type(shown.choices) == "table"
  if event.type == "advance" then
    return { advance = true }
  end
  if event.type == "confirm" then
    if waiting then
      local choices = shown.choices --[[@as string[] ]]
      local cursor = math.min(math.max(self._choiceCursor, 0), #choices - 1)
      playEffect(self, DECIDE_SOUND)
      return { choice = choices[cursor + 1] }
    end
    return { confirm = true }
  end
  if event.type == "navigate" and waiting and type(event.direction) == "string" then
    local choices = shown.choices --[[@as string[] ]]
    if event.direction == "up" then
      self._choiceCursor = (self._choiceCursor - 1) % #choices
      playEffect(self, DECIDE_SOUND)
    elseif event.direction == "down" then
      self._choiceCursor = (self._choiceCursor + 1) % #choices
      playEffect(self, DECIDE_SOUND)
    end
  end
  if event.type == "pointer_down" then
    if type(event.x) == "number" and type(event.y) == "number" then
      if not waiting and (self._tapAdvances or fastForwardHit(event.x, event.y)) then
        return { advance = true }
      end
      self._held = { id = event.pointerId, x = event.x, y = event.y }
    end
    return nil
  end
  if event.type == "pointer_move" then
    local held = self._held
    if
      held ~= nil
      and held.id == event.pointerId
      and type(event.x) == "number"
      and type(event.y) == "number"
      and (
        math.abs(event.x - held.x --[[@as number]]) > 8 or math.abs(event.y - held.y --[[@as number]]) > 8
      )
    then
      self._held = nil
    end
    return nil
  end
  if event.type == "pointer_up" then
    local held = self._held
    self._held = nil
    if held == nil or held.id ~= event.pointerId then
      return nil
    end
    if type(event.x) ~= "number" or type(event.y) ~= "number" then
      return nil
    end
    if
      math.abs(event.x - held.x --[[@as number]]) > 8 or math.abs(event.y - held.y --[[@as number]]) > 8
    then
      return nil
    end
    if waiting then
      local choices = shown.choices --[[@as string[] ]]
      local frame = choiceProjection(shown)
      local row = callMenuRowAt(frame, event.x, event.y)
      if row ~= nil and row >= 0 and row < #choices then
        playEffect(self, DECIDE_SOUND)
        return { choice = choices[row + 1] }
      end
    end
  end
  return nil
end

-- Steps the live conversation once with its translated edge and hands a
-- terminal call off exactly once. Failures keep their attribution.
---@param edge table<string, unknown>
function PhoneController:_stepCall(edge)
  local handle = self._callHandle
  assert(handle ~= nil, "call ticks step a live conversation")
  local ok, fault = pcall(function()
    self._call:step(handle --[[@as table<string, unknown>]], edge)
  end)
  if not ok then
    if Errors.is(fault) then
      error(fault, 0)
    end
    Errors.raise(ScriptErrors.FEATURE_UNAVAILABLE, "phone conversation failed: " .. tostring(fault), { stage = "call" })
  end
  local shown = self._call:view(handle --[[@as table<string, unknown>]])
  if shown.result ~= nil or shown.stage == "completed" then
    self:_finishCall()
  end
end

-- One tick behind a live call: the batch normalizes into at most one
-- engine edge. Empty ticks and real edges step the conversation exactly
-- once, so timers advance; an action-less batch (a consumed release, a
-- drag, an idle navigation) takes no step, so a matching release never
-- issues a second advance. Pointer capture still tracks every raw event
-- but never causes a second step. A player hangup stages the timed
-- hangup through the engine; forced host teardown finishes at once so
-- its terminal result stays available. A call begun from the contact
-- menu this batch waits for the next tick.
---@param uiInput table[]
function PhoneController:_updateCallTick(uiInput)
  local handle = self._callHandle
  assert(handle ~= nil, "call ticks step a live conversation")
  if self._scrollAnim ~= nil then
    return
  end
  local edge = nil
  local sawCancel = false
  for _, event in ipairs(uiInput) do
    if type(event) == "table" and type(event.type) == "string" then
      local record = event --[[@as table<string, unknown>]]
      if record.type == "pointer_cancel" then
        self._held = nil
      elseif record.type == "cancel" then
        sawCancel = true
      else
        local translated = self:_callEdge(record)
        if edge == nil then
          edge = translated
        end
      end
    end
  end
  if sawCancel then
    local shown = self._call:view(handle --[[@as table<string, unknown>]])
    if self._entryOwner == "host" and shown.stage ~= "hangingUp" then
      local ok, fault = pcall(function()
        self._call:cancel(handle --[[@as table<string, unknown>]], "hangup")
      end)
      if not ok then
        if Errors.is(fault) then
          error(fault, 0)
        end
        Errors.raise(
          ScriptErrors.FEATURE_UNAVAILABLE,
          "phone conversation failed: " .. tostring(fault),
          { stage = "call" }
        )
      end
      local done = self._call:view(handle --[[@as table<string, unknown>]])
      if done.result ~= nil or done.stage == "completed" then
        self:_finishCall()
      end
      return
    end
    edge = { cancel = true }
  end
  if edge ~= nil then
    self:_stepCall(edge)
  elseif #uiInput == 0 then
    self:_stepCall({})
  end
end

-- One fixed tick: exactly one owner consumes the batch. List, menu, sort,
-- and manual modes own their navigation; the live call owns everything
-- behind it.
---@param uiInput table[]
function PhoneController:updateFixed(uiInput)
  assert(not self._disposed, "a disposed phone card steps nothing")
  assert(type(uiInput) == "table", "the phone card input must be an event list")
  if self._mode == "call" and self._callHandle ~= nil and self._result == nil then
    self:_updateCallTick(uiInput)
  else
    for _, event in ipairs(uiInput) do
      -- A running viewport slide gates all key and touch input, mirroring
      -- the fly cursor-tween gate: the slide still settles below.
      if self._scrollAnim ~= nil then
        break
      end
      if type(event) == "table" and type(event.type) == "string" then
        local previousMode = self._mode
        local previousCallId = self._callId
        local record = event --[[@as table<string, unknown>]]
        if self._mode == "call" then
          -- No live tick here: an active call steps through its own tick
          -- above, a retained host result waits for its owner, and a call
          -- begun from the menu this batch waits for the next tick.
          break
        elseif self._mode == "menu" then
          self:_handleMenu(record)
        elseif self._mode == "sort" then
          self:_handleSort(record)
        elseif self._mode == "manual" then
          self:_handleManual(record)
        else
          self:_handleList(record)
        end
        if previousMode ~= "call" and self._mode == "call" then
          break
        end
        if self._callId ~= previousCallId then
          break
        end
      end
    end
  end
  local anim = self._scrollAnim
  if anim ~= nil then
    anim.elapsed = anim.elapsed + 1
    if anim.elapsed >= 3 * math.abs(anim.to - anim.from) then
      -- The scroll-flip lands with the settled viewport: the source
      -- paints its incoming row before flipping, so every transient tick
      -- keeps the old colors while the shift runs.
      if math.abs(anim.to - anim.from) % 2 == 1 then
        self._firstBgColor = 1 - self._firstBgColor --[[@as integer]]
      end
      self._scrollAnim = nil
    end
  end
  -- The fixed tick behind the focus indicators: corners and scroll
  -- arrows blink on source durations instead of sticking on frame one.
  self._animTick = (self._animTick or 0) + 1
end

---@return table<string, unknown> the detached contact list projection
function PhoneController:_listView()
  local count = #self._order
  local anim = self._scrollAnim
  if anim == nil then
    -- Retail shows 3px of window slot 0 (screen y5..8) and 5px of slot 7
    -- (y152..157) inside the plane frame interior; the settled view
    -- carries those slivers as slots -1/6 so the clip reveals them
    -- instead of plane-through.
    local rows = {}
    for slot = -1, VISIBLE_ROWS do
      local absolute = self._scroll + slot
      local key = self._order[absolute + 1]
      if key ~= nil then
        rows[#rows + 1] = {
          absolute = absolute,
          slot = slot,
          contact = key,
          label = self._labels[key],
          class = self._classes[key],
          y = ROW_HEIGHT * slot + 2,
        }
      end
    end
    return {
      rows = rows,
      selected = self._selected,
      scrollOffset = self._scroll,
      firstBgColor = self._firstBgColor,
      manual = self._mode == "manual",
      total = count,
      -- The source selects contact text only after pressing A (the
      -- selectedIndex), never for mere cursor focus: browsing keeps
      -- every row in its deselected colors while the corners frame focus.
      selectedContact = self._selectedContact,
      animationTick = self._animTick or 0,
      -- The source frames the selected row with four corner sprites and
      -- shows the scroll arrows only while the plain list owns the card:
      -- menus hide the corners, manual mode swaps them for move arrows.
      cursorVisible = self._mode == "list",
    }
  end
  -- One row at a time: each 24-pixel row takes three eight-pixel ticks.
  -- At a row boundary six settled rows start at the intermediate first
  -- offset; inside a row seven rows overlap while the outgoing row
  -- scrolls out and the incoming row scrolls in.
  local from, to, elapsed = anim.from, anim.to, anim.elapsed
  local direction = to > from and 1 or -1
  local completed = math.floor(elapsed / 3)
  local partial = elapsed % 3
  local first = from + direction * completed
  local rows = {}
  -- The signed screen displacement applied to every transient row:
  -- upward for a downward scroll, downward for an upward scroll, and
  -- zero exactly on a row boundary.
  local pixels = -direction * partial * 8
  -- Inside a row the strip carries one extra overlapping record: the
  -- incoming row below for a downward scroll, above for an upward one.
  local firstSlot, lastSlot = 0, VISIBLE_ROWS - 1
  if partial > 0 then
    if direction == 1 then
      lastSlot = VISIBLE_ROWS
    else
      firstSlot = -1
    end
  end
  for slot = firstSlot, lastSlot do
    local absolute = first + slot
    if absolute >= 0 and absolute < count then
      local key = self._order[absolute + 1]
      if key ~= nil then
        rows[#rows + 1] = {
          absolute = absolute,
          slot = slot,
          contact = key,
          label = self._labels[key],
          class = self._classes[key],
          y = ROW_HEIGHT * slot + 2,
        }
      end
    end
  end
  local slide = nil
  if elapsed < 3 * math.abs(to - from) then
    -- `from` anchors transient colors: the source shifts its window
    -- bitmap, so a moving row keeps the colors it had when the scroll
    -- started instead of repainting under the live slot.
    slide = { first = first, from = from, direction = direction, pixels = pixels }
  end
  return {
    rows = rows,
    selected = self._selected,
    scrollOffset = self._scroll,
    firstBgColor = self._firstBgColor,
    slide = slide,
    manual = self._mode == "manual",
    total = count,
    selectedContact = self._selectedContact,
    animationTick = self._animTick or 0,
    cursorVisible = self._mode == "list",
  }
end

---@return table<string, unknown>? the detached menu projection, if open
function PhoneController:_menuView()
  if self._mode == "menu" then
    return { options = mainOptions(self), cursor = self._menuCursor, frame = menuFrame("menu") }
  end
  if self._mode == "sort" then
    return {
      options = sortOptions(self),
      cursor = self._menuCursor,
      frame = menuFrame("sort"),
    }
  end
  return nil
end

---@return table<string, unknown>? the detached conversation projection, if live
function PhoneController:_callView()
  local handle = self._callHandle
  if handle == nil then
    return nil
  end
  local shown = self._call:view(handle --[[@as table<string, unknown>]])
  local detached = {}
  for key, value in pairs(shown) do
    detached[key] = value
  end
  detached.name = self._labels[
    shown.contact --[[@as string]]
  ]
  detached.className = self._classes[
    shown.contact --[[@as string]]
  ]
  -- The live call publishes the source dim state with the caller name the
  -- renderer paints into windows[1]: the host boundary owns the palette
  -- blend, the view owns the state and content. Exiting the call clears
  -- the whole projection, dim and name with it.
  -- The fast-forward hitbox stays registered for the whole call in
  -- the source and unsets on exit; the view carries its geometry.
  -- No choiceCursor publication: the internal cursor still drives
  -- view.callMenu.cursor, and the choice rows answer through the
  -- shared menu projection.
  detached.dim = true
  detached.fastForward = {
    x = FAST_FORWARD_HITBOX.x,
    y = FAST_FORWARD_HITBOX.y,
    width = FAST_FORWARD_HITBOX.width,
    height = FAST_FORWARD_HITBOX.height,
  }
  return detached
end

-- The detached owed-choice menu projection, if the live conversation
-- waits on a choice: the owed option labels with one 24px row per
-- option and the shared list-menu window frame in tiles, so the
-- renderer frames in-call choices exactly like the context menus.
-- Fresh tables per call; never exposes live engine state.
---@return table<string, unknown>?
function PhoneController:_callMenuView()
  local handle = self._callHandle
  if handle == nil then
    return nil
  end
  local shown = self._call:view(handle --[[@as table<string, unknown>]])
  local choices = shown.choices
  if type(choices) ~= "table" or #choices == 0 then
    return nil
  end
  local frame, _, labels = choiceProjection(shown)
  local options = {}
  for index, label in
    ipairs(labels --[[@as string[] ]])
  do
    options[index] = tostring(label)
  end
  return {
    options = options,
    cursor = math.min(math.max(self._choiceCursor, 0), #options - 1),
    frame = frame,
  }
end

-- The detached source view: list, context menu, call, and owed-choice
-- menu projections. Fresh tables per call; status performs no
-- mutation and never exposes live contact records.
---@return table<string, unknown>
function PhoneController:view()
  -- The bottom bar names the open menu's prompt: the first label
  -- behind the Call menu, the cursor-tracking sort label behind the
  -- sort menu, and the localized choice prompt while a call owes a
  -- choice. The bar stays empty everywhere else.
  local tooltip = nil
  if self._mode == "menu" then
    local labels = assert(self._tooltips, "the menu prompt reads the composed context labels")
    tooltip = labels[1]
  elseif self._mode == "sort" then
    local labels = assert(self._tooltips, "the sort prompt reads the composed context labels")
    tooltip = labels[4 + self._menuCursor]
  end
  local call = self:_callView()
  local callMenu = self:_callMenuView()
  if callMenu ~= nil then
    local prompt = call ~= nil and (call --[[@as table<string, unknown>]]).choiceTooltip or nil
    assert(type(prompt) == "string", "the owed choice prompt rides the detached call view")
    tooltip = prompt
  end
  return {
    list = self:_listView(),
    contextMenu = self:_menuView(),
    call = call,
    callMenu = callMenu,
    tooltip = tooltip,
  }
end

---@param skin integer
---@return table<string, unknown> the plan payload with resolved image paths
function PhoneController:_planContent(skin)
  local content = { skin = skin }
  local assets = self._assets
  if type(assets) ~= "table" then
    return content
  end
  local phone = (assets --[[@as table<string, unknown>]]).phone
  if type(phone) ~= "table" then
    return content
  end
  local section = phone --[[@as table<string, unknown>]]
  content.foreground = skinImage(section.foreground, skin)
  content.foregroundDim = skinImage(section.foregroundDim, skin)
  content.foregroundDimChoice = skinImage(section.foregroundDimChoice, skin)
  content.dimShellForeground = skinImage(section.dimShellForeground, skin)
  content.upper = skinImage(section.upper, skin)
  content.sprites = section.sprites
  content.spritesDim = section.spritesDim
  local palettes = section.listPalette
  if type(palettes) == "table" then
    content.listPalette = (palettes --[[@as table<integer, table>]])[skin]
  end
  local dimPalettes = section.listPaletteDim
  if type(dimPalettes) == "table" then
    content.listPaletteDim = (dimPalettes --[[@as table<integer, table>]])[skin]
  end
  local tooltipPalettes = section.tooltipPalette
  if type(tooltipPalettes) == "table" then
    content.tooltipPalette = (tooltipPalettes --[[@as table<integer, table>]])[skin]
  end
  local windowPalettes = section.windowPalette
  if type(windowPalettes) == "table" then
    content.windowPalette = (windowPalettes --[[@as table<integer, table>]])[skin]
  end
  -- The context menus frame through the shared touchscreen list-menu
  -- tiles staged beside the Fly card: the same sbox source art every
  -- framed app menu draws.
  local fly = (assets --[[@as table<string, unknown>]]).fly
  if type(fly) == "table" then
    local menuTiles = (fly --[[@as table<string, unknown>]]).menuTiles
    if type(menuTiles) == "table" and type(menuTiles.image) == "string" then
      content.menuTiles = menuTiles.image
    end
    content.menuPalette = (fly --[[@as table<string, unknown>]]).menuPalette
  end
  return content
end

-- The presentation snapshot: card identity and lifetime flags the shell
-- routes on, the detached view, and the published 256x192 plan. Fresh
-- tables per call; status performs no mutation.
---@return table<string, unknown>
function PhoneController:status()
  local preferences = (self._state --[[@as table<string, unknown>]]).readPreferences(self._state)
  assert(type(preferences) == "table", "the phone card reads its saved preferences")
  local skin = (preferences --[[@as table<string, unknown>]]).skin
  if type(skin) ~= "number" then
    skin = 0
  end
  local inCall = self._callHandle ~= nil and self._result == nil
  local inMenu = self._mode == "menu" or self._mode == "sort" or self._mode == "manual"
  local view = self:view()
  local content = self:_planContent(skin --[[@as integer]])
  local presentation = {
    width = 256,
    height = 192,
    content = content,
    render = renderPhonePresentation,
    renderInformation = renderPhoneInformation,
    renderCallWindow = renderPhoneCallWindow,
  }
  return {
    open = true,
    tab = "phone",
    focus = "phone",
    busy = inCall,
    dismissible = not inCall,
    nestedCancel = inMenu or inCall,
    skin = skin,
    view = view,
    presentation = presentation,
  }
end

-- Reports the terminal call result to the owning shell or host. The read
-- is a peek: the result stays available until disposal, so both entry
-- paths observe the same result without consuming each other's outcome.
---@return table<string, unknown>?
function PhoneController:takeResult()
  local result = self._result
  if result == nil then
    return nil
  end
  local detached = {}
  for key, value in pairs(result) do
    detached[key] = value
  end
  return detached
end

-- Idempotent release of the logical lifetime: drops pointer capture,
-- releases the owned conversation exactly once, and discards any pending
-- result so disposal reports nothing further.
function PhoneController:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  self._held = nil
  self._scrollAnim = nil
  local handle = self._callHandle
  self._callHandle = nil
  if handle ~= nil then
    pcall(function()
      self._call:release(handle)
    end)
  end
  self._result = nil
end

return PhoneController
