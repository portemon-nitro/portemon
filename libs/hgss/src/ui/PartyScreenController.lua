-- The native party-screen controller: one fixed-tick state machine over an
-- injected immutable view. Named contexts (browse, pick, item_target,
-- give_target, give_resume) replace the legacy view/select modes. Browse opens
-- source-ordered context menus (summary, switch, item-or-mail, quit, then
-- field moves in move-slot order; eggs get summary, switch, quit) with a
-- separate item/mail submenu mapping; switch reorders through the
-- five-stage delayed swap that commits swapPartyMons exactly once at its
-- final tick. Domain actions emit one-shot value-only intents
-- (takeIntent) and resolve through completeAction; take routes through an
-- owned yes/no confirm. Item-use outcomes may continue a flow-owned
-- dialogue: a level-up stats window (gains page, totals page), a
-- re-parked "continue" intent, or an owned question answered through an
-- "answer" intent. Every transition carries a semantic input epoch:
-- pointer captures store the press epoch and activate only for the same
-- target, pointer, epoch, and no drag. The controller owns transient
-- focus, prompts, epoch, swap/alpha clocks, and animation clocks; draw
-- never advances them. Pure module: no love, no I/O.

local FocusGraph = require("libs.ui.src.FocusGraph")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuTimeline = require("libs.ui.src.MenuTimeline")
local PartyMenuSurface = require("libs.hgss.src.ui.PartyMenuSurface")
local PartyScreenTheme = require("libs.hgss.src.ui.PartyScreenTheme")
local YesNoPromptController = require("libs.hgss.src.ui.YesNoPromptController")

---@class PartyScreenController
---@field _context "browse"|"pick"|"battle_pick"|"item_target"|"give_target"|"give_resume"|"daycare_store"|"npc_trade"
---@field _model PartyScreenController.Model
---@field _facts PartyScreenController.View? the retained projection owned by refreshFacts
---@field _factsModel PartyScreenController.Model? the model that produced the retained projection
---@field _layout fun(): table<string, unknown>
---@field _swap PartyScreenController.SwapPort?
---@field _effect fun(sequence: string)? the borrowed Party semantic sound boundary; screens without it stay silent and still transition
---@field _policy table<string, unknown>
---@field _promptShape table<string, unknown>?
---@field _pendingItem { key: string, bagRevision: integer }?
---@field _cancellable boolean
---@field _view PartyScreenController.View
---@field _observedRevision integer
---@field _reconciledRevision integer the revision staged menus, prompts, and cursor were reconciled against
---@field _state string
---@field _cursorNode integer|"cancel"
---@field _menu PartyScreenController.MenuEntry[]?
---@field _menuIndex integer?
---@field _menuSlot integer?
---@field _originSlot integer?
---@field _footerColumn integer
---@field _epoch integer
---@field _transitionCount integer
---@field _pressId string?
---@field _pressCapture PartyScreenController.Capture?
---@field _pressEpoch integer?
---@field _menuInteraction MenuInteraction the per-open menu input owner: capture, focus, bound chooseEntry dispatch, and the press feedback slot (epoch checks stay Party-owned domain policy; dragged release is the binding's declared policy)
---@field _menuCommands table<string, MenuSurface.CommandSpec> the one prepared executable binding bound into the interaction and shared with plan admission
---@field _swapOp { source: integer, destination: integer, revision: integer, phase: string, xOffset: integer, exchanged: boolean }?
---@field _intent table<string, unknown>?
---@field _origin PartyScreenController.Origin?
---@field _message string|{ templateKey: string, displayName: string?, itemNames: string[]?, quantities: integer[]?, moveNames: string[]? }?
---@field _messageReturn string
---@field _messagePage integer the printer page the message shows, from 1
---@field _messageQuestion { kind: "give" }|{ kind: "answer", returnState: string }? the question a paged message opens over its last page
---@field _prompt YesNoPromptController?
---@field _promptReturn string
---@field _promptEntry PartyScreenController.MenuEntry?
---@field _capsuleSlot integer? the party slot whose capsule confirmation is open
---@field _result PartyScreenController.Result?
---@field _closed boolean
---@field _tick integer logic tick behind progression clocks (press gates, swaps, slides, HP animation)
---@field _cosmeticTick number real-time tick behind decorative icon animation (fractional at accelerated battle speeds)
---@field _donorSlot integer?
---@field _donorMoveSlot integer?
---@field _cancelPress { timer: integer, restart: boolean }? the armed root footer press: an arm frame, two base ticks, two selected ticks, then the close publishes
---@field _swapSource integer?
---@field _seq integer[]
---@field _seqBase number[] icon sequence bases in cosmetic ticks (fractional at accelerated battle speeds)
---@field _panelSlide integer
---@field _targetOrigin "menu"|"context"?
---@field _giveDisposition "party"|"bag"?
---@field _tail { levelUpStats: { before: table<string, integer>, after: table<string, integer> }?, question: unknown, continues: boolean }? the outcome presentation that follows the HP animation and result message
---@field _flowSlot integer? the party slot a continued or questioned outcome addresses
---@field _levelUpStats { page: "gains"|"totals", before: table<string, integer>, after: table<string, integer> }? the open level-up stats window
---@field _itemUseAnim { slots: table<integer, { slot: integer, from: integer, to: integer, current: integer }>, index: integer, message: string|table<string, unknown>|nil, slotMessages: table<integer, table<string, unknown>>?, shown: table<integer, boolean>, origin: PartyScreenController.Origin }? the retail item-use HP animation: sequential 1-HP-per-tick slots with sound, then message
local PartyScreenController = {}
PartyScreenController.__index = PartyScreenController

---@class PartyScreenController.View
---@field revision integer
---@field slots table[]

---@class PartyScreenController.Model
---@field refresh fun(): PartyScreenController.View

---@class PartyScreenController.SwapPort
---@field partyRevision fun(): integer
---@field swapPartyMons fun(a: integer, b: integer)

---@class PartyScreenController.MenuEntry
---@field kind string
---@field label string
---@field move string?
---@field moveSlot integer?
---@field confirm boolean?
---@field confirmed boolean?
---@field donorEligible boolean

---@class PartyScreenController.Capture
---@field kind "slot"|"menu"|"cancel"|"prompt"
---@field slot integer?
---@field index integer?
---@field choice string?
---@field identity string?

---@class PartyScreenController.Origin
---@field state string
---@field cursorNode integer|"cancel"
---@field menuIndex integer?
---@field menuSlot integer?
---@field partyRevision integer

---@class PartyScreenController.Result
---@field kind "closed"|"selected"|"cancelled"|"give_complete"
---@field slot integer?

---@class PartyScreenController.Options
---@field context "browse"|"pick"|"battle_pick"|"item_target"|"give_target"|"give_resume"|"daycare_store"|"npc_trade"
---@field initialFocus integer|"cancel"?
---@field allowCancel boolean?
---@field model PartyScreenController.Model
---@field layout fun(): table<string, unknown>
---@field swap PartyScreenController.SwapPort?
---@field actionPolicy table<string, unknown>?
---@field promptShape table<string, unknown>?
---@field item { key: string, bagRevision: integer }?
---@field effect fun(sequence: string)? the borrowed Party semantic sound boundary; screens without it stay silent and still transition
---@field initialMessage { templateKey: "giveHeldItem"|"switchHeldResult", displayName: string, itemNames: string[] }? initial Party-owned held-item result
---@field resume { slot: integer }? flow-owned dialogue resumption: the controller parks over the slot and emits one continue intent once interactive, returning to browse or the teach-target pick on acknowledgement
---@field menuInteraction MenuInteraction the per-open interaction the owning screen composes explicitly and publishes admitted menu plans into; the controller never creates, adopts, or publishes into a competing owner

-- The native switch task slides each travelling slot out from its own
-- column and back: sixteen tile-steps to full exit, eight pixels per
-- step. Even slots exit left, odd slots exit right. The list sound fires
-- on the opening task and again when the visible records exchange; only
-- the final task publishes the authoritative order.
local SWAP_MAX_OFFSET = 16
local SWAP_PIXEL_STEP = 8
local SWAP_SOUND = "SEQ_SE_DP_POKELIST_001"
local CANCEL_SOUND = "SEQ_SE_GS_GEARCANCEL"
local SELECT_SOUND = "SEQ_SE_DP_SELECT"
local INVALID_SOUND = "SEQ_SE_DP_CUSTOM06"
local RECOVERY_SOUND = "SEQ_SE_DP_KAIFUKU"

-- The top-panel show/hide slide in source pixels.
local PANEL_SLIDE_STEPS = { 0, 12, 24, 36, 40 }

-- States that keep the context menu open (slide target 40); every other
-- open state targets 0.
local MENU_OPEN_STATES = { context = true, item_context = true, mail_context = true, confirm = true }

-- The one closed party input vocabulary: every fixed tick validates its
-- batch against this set exactly once up front, so the armed-press,
-- prompt, and ordinary dispatch paths below never recheck membership.
-- Dismiss still wins over same-batch valid input after that single
-- validation, while the tick clock advances first as always.
local ALLOWED_PARTY_EVENTS = {
  navigate = true,
  confirm = true,
  cancel = true,
  dismiss = true,
  pointer_down = true,
  pointer_move = true,
  pointer_up = true,
  pointer_cancel = true,
  activate_menu_entry = true,
  menu = true,
  pointer_scroll = true,
}

---@param event table<string, unknown>
local function checkEvent(event)
  assert(type(event) == "table" and type(event.type) == "string", "party events need a type")
  if not ALLOWED_PARTY_EVENTS[event.type] then
    error("unknown party event type " .. tostring(event.type), 2)
  end
end

---@param node integer|string
---@return boolean
local function isSlotNode(node)
  return type(node) == "number"
end

-- States that keep a context menu open: confirm arms the menu press,
-- navigation walks menu rows, pointer capture hit-tests menu entries.
---@param state string
---@return boolean
local function isMenuState(state)
  return state == "context" or state == "item_context" or state == "mail_context"
end

-- States that confirm a cursor slot as an action target through the
-- shared slot-target dispatch; navigation walks party slots.
---@param state string
---@return boolean
local function isTargetingState(state)
  return state == "choosing_item_target" or state == "choose_hp_target"
end

-- Compiles layout single-target links into FocusGraph candidate lists.
-- Every direction key resolves to a (possibly empty) ordered list so the
-- shared graph mechanics apply without touching layout topology.
---@param neighbors table<integer|string, table<string, integer|string>>
---@return table<integer|string, table<string, (integer|string)[]>>
local function compileGraph(neighbors)
  local graph = {}
  for node, links in pairs(neighbors) do
    assert(type(links) == "table", "neighbor links arrive as records")
    local compiled = {}
    for _, direction in ipairs({ "up", "down", "left", "right" }) do
      local target = links[direction]
      if target == nil then
        compiled[direction] = {}
      else
        compiled[direction] = { target }
      end
    end
    graph[node] = compiled
  end
  return graph
end

---@param opts PartyScreenController.Options
---@return PartyScreenController
function PartyScreenController.new(opts)
  assert(type(opts) == "table", "the party controller requires options")
  assert(
    opts.context == "browse"
      or opts.context == "pick"
      or opts.context == "battle_pick"
      or opts.context == "item_target"
      or opts.context == "give_target"
      or opts.context == "give_resume"
      or opts.context == "daycare_store"
      or opts.context == "npc_trade"
      or opts.context == "revive_all",
    "the party controller requires a named party context"
  )
  assert(
    type(opts.model) == "table" and type(opts.model.refresh) == "function",
    "the party controller needs a view model"
  )
  assert(type(opts.layout) == "function", "the party controller needs its layout resolver")
  if opts.context == "browse" then
    assert(
      type(opts.swap) == "table"
        and type(opts.swap.partyRevision) == "function"
        and type(opts.swap.swapPartyMons) == "function",
      "browse mode swaps through the injected domain port"
    )
  elseif opts.swap ~= nil then
    assert(
      type(opts.swap.partyRevision) == "function" and type(opts.swap.swapPartyMons) == "function",
      "the swap port carries revision and publication"
    )
  end
  if opts.initialFocus ~= nil then
    assert(
      (
        type(opts.initialFocus) == "number"
        and opts.initialFocus % 1 == 0
        and opts.initialFocus >= 0
        and opts.initialFocus < 6
      ) or opts.initialFocus == "cancel",
      "the initial focus must be a party position in 0..5 or cancel"
    )
  end
  if opts.initialMessage ~= nil then
    local message = opts.initialMessage
    assert(opts.context == "browse", "initial result messages enter only the browse context")
    assert(
      type(message) == "table" and (message.templateKey == "giveHeldItem" or message.templateKey == "switchHeldResult"),
      "initial result uses the Party held-item templates"
    )
    assert(type(message.displayName) == "string", "held-item result names its mon")
    assert(type(message.itemNames) == "table", "held-item result names its items")
    assert(
      #message.itemNames == 1 or #message.itemNames == 2,
      "held-item result names one item for gives and two for switches"
    )
  end
  if opts.resume ~= nil then
    assert(
      opts.context == "browse" or opts.context == "item_target",
      "dialogue resumption enters the browse or teach-target context"
    )
    assert(opts.initialMessage == nil and opts.initialFocus == nil, "resumption owns the opening focus and message")
    assert(
      type(opts.resume.slot) == "number"
        and opts.resume.slot % 1 == 0
        and opts.resume.slot >= 0
        and opts.resume.slot < 6,
      "resumption targets a party slot"
    )
  end
  local cancellable = opts.allowCancel
  if cancellable == nil then
    cancellable = true
  end
  assert(type(cancellable) == "boolean", "cancel permission must be a boolean")
  if opts.item ~= nil then
    assert(type(opts.item.key) == "string", "the pending item names its semantic key")
    assert(
      type(opts.item.bagRevision) == "number" and opts.item.bagRevision % 1 == 0,
      "the pending item carries its bag revision"
    )
  end
  if opts.effect ~= nil then
    assert(type(opts.effect) == "function", "the Party semantic sound boundary is a function")
  end
  assert(opts.menuInteraction ~= nil, "the Party controller requires its explicitly composed menu interaction")
  assert(
    type(opts.menuInteraction) == "table"
      and type(opts.menuInteraction.publish) == "function"
      and type(opts.menuInteraction.bindCommands) == "function",
    "the Party menu interaction is a per-open owner"
  )
  local self = setmetatable({
    _context = opts.context,
    _model = opts.model,
    _layout = opts.layout,
    _swap = opts.swap,
    _policy = opts.actionPolicy,
    _promptShape = opts.promptShape,
    _pendingItem = opts.item,
    _cancellable = cancellable,
    _state = opts.initialMessage ~= nil and "message" or "browse",
    _cursorNode = 0,
    _menu = nil,
    _menuIndex = nil,
    _menuSlot = nil,
    _originSlot = nil,
    _footerColumn = 1,
    _epoch = 0,
    _transitionCount = 0,
    _pressId = nil,
    _pressCapture = nil,
    _pressEpoch = nil,
    _menuInteraction = opts.menuInteraction,
    _swapOp = nil,
    _intent = nil,
    _origin = nil,
    _message = opts.initialMessage,
    _messageReturn = "browse",
    _messagePage = 1,
    _messageQuestion = nil,
    _prompt = nil,
    _promptReturn = "browse",
    _promptEntry = nil,
    _capsuleSlot = nil,
    _result = nil,
    _closed = false,
    _tick = 0,
    _cosmeticTick = 0,
    _donorSlot = nil,
    _donorMoveSlot = nil,
    _menuCommands = nil,
    _cancelPress = nil,
    _swapSource = nil,
    _effect = opts.effect,
    _seq = {},
    _seqBase = {},
    _panelSlide = 0,
    _targetOrigin = nil,
    _giveDisposition = opts.context == "give_resume" and "party" or (opts.context == "give_target" and "bag" or nil),
    _itemUseAnim = nil,
    _tail = nil,
    _flowSlot = nil,
    _levelUpStats = nil,
  }, PartyScreenController)
  if opts.context == "item_target" or opts.context == "give_target" then
    assert(opts.item ~= nil, "target contexts require the pending item identity")
    self._state = "choosing_item_target"
    self._targetOrigin = "context"
    if opts.context == "item_target" and opts.resume ~= nil then
      self._state = "resume"
    end
  elseif opts.context == "give_resume" then
    assert(opts.item ~= nil, "the give continuation names its pending item")
    assert(
      type(opts.initialFocus) == "number"
        and opts.initialFocus % 1 == 0
        and opts.initialFocus >= 0
        and opts.initialFocus < 6,
      "the give continuation targets a party slot"
    )
    self._state = "give_resume"
  elseif opts.resume ~= nil then
    self._state = "resume"
  end
  local view = self:_refresh()
  self._reconciledRevision = view.revision
  ---@type integer|string?
  local start = opts.initialFocus
  if start == "cancel" and not self:_selectable(view, start) then
    start = nil
  end
  if start == nil or not self:_selectable(view, start) then
    start = self:_nearestSelectable(view, start)
  end
  if start == nil then
    error("the party screen has no selectable slot", 2)
  end
  self._cursorNode = start
  if opts.context == "give_resume" then
    assert(self:_selectable(view, opts.initialFocus), "the give continuation targets an occupied slot")
    self._cursorNode = opts.initialFocus
  end
  if opts.resume ~= nil then
    assert(self:_selectable(view, opts.resume.slot), "resumption targets an occupied slot")
    self._cursorNode = opts.resume.slot
    self._flowSlot = opts.resume.slot
  end
  if opts.context == "revive_all" then
    self._state = "waiting_action"
    self._origin = {
      state = "revive_all",
      cursorNode = self._cursorNode,
      partyRevision = view.revision,
    }
  end
  -- The one executable chooseEntry command every menu route
  -- (pointer, keyboard, quit, semantic) dispatches through.
  local function chooseEntry(action)
    self:_chooseMenuEntry(action)
  end
  local commands = PartyMenuSurface.commandSpecs({ chooseEntry = chooseEntry })
  self._menuCommands = commands
  opts.menuInteraction:bindCommands(commands)
  return self
end

-- The one prepared executable binding the party screen passes into
-- surface preparation, so production plans admit under the same
-- definitions the interaction dispatches.
---@return table<string, MenuSurface.CommandSpec>
function PartyScreenController:menuCommands()
  return assert(self._menuCommands, "party commands bind at construction")
end

---@param view PartyScreenController.View
local function checkView(view)
  assert(type(view) == "table" and type(view.slots) == "table", "the party view needs six slot records")
  assert(#view.slots == 6, "the party view needs six slot records")
end

---@return PartyScreenController.View
function PartyScreenController:_refresh()
  return self:refreshFacts()
end

-- The one retained party projection: the last completed view is reused
-- while its model still owns the facts and the live revision through
-- the swap port matches. Every refresh path shares this change check,
-- so wrapper icon queries and controller ticks never build twice for
-- one revision. Refreshing advances no animation, press, reveal, or
-- swap clock and consumes no input; the fixed update still runs its
-- native clocks exactly once around this read.
---@return PartyScreenController.View
function PartyScreenController:refreshFacts()
  local cached = self._facts
  local port = self._swap
  if cached ~= nil and self._factsModel == self._model and port ~= nil then
    if port.partyRevision() == cached.revision then
      self._view = cached
      self._observedRevision = cached.revision
      return cached
    end
  end
  local view = self._model.refresh()
  checkView(view)
  self._facts = view
  self._factsModel = self._model
  self._view = view
  self._observedRevision = view.revision
  return view
end

-- Tracks icon animation sequences per slot: the sequence clock starts on
-- first observation and restarts only when the sequence changes, so
-- steady health holds its rhythm while a new sequence starts at zero.
-- Bases ride the cosmetic clock so HP-dependent cadence holds its 1x
-- rhythm at accelerated battle speeds.
---@param view PartyScreenController.View
function PartyScreenController:_trackSequences(view)
  for slot0 = 0, 5 do
    local record = view.slots[slot0 + 1]
    local sequence = 1
    if type(record) == "table" and record.occupied then
      local zone = PartyScreenTheme.hpZone(
        assert(record.currentHp, "occupied slots carry current HP"),
        assert(record.maxHp, "occupied slots carry max HP")
      )
      sequence = PartyScreenTheme.iconSequence(zone, assert(record.status, "occupied slots carry a status"))
    end
    if sequence ~= self._seq[slot0 + 1] then
      self._seq[slot0 + 1] = sequence
      self._seqBase[slot0 + 1] = self._cosmeticTick
    end
  end
end

---@param view PartyScreenController.View
---@param node integer|string
---@return boolean
function PartyScreenController:_selectable(view, node)
  if node == "cancel" then
    return self._cancellable
  end
  if not isSlotNode(node) then
    return false
  end
  local record = view.slots[node + 1]
  if record == nil or not record.occupied then
    return false
  end
  if self._context == "pick" and not record.eligible then
    return false
  end
  return true
end

---@param view PartyScreenController.View
---@param from integer|string?
---@return integer|string?
function PartyScreenController:_nearestSelectable(view, from)
  local start = 0
  if type(from) == "number" then
    start = from
  end
  for offset = 0, 5 do
    local candidate = (start + offset) % 6
    if self:_selectable(view, candidate) then
      return candidate
    end
  end
  if self._cancellable then
    return "cancel"
  end
  return nil
end

-- Keeps a valid selection or moves to the nearest live slot.
---@param view PartyScreenController.View
---@param node integer|string
---@return integer|string
function PartyScreenController:_reconciledCursor(view, node)
  if self:_selectable(view, node) then
    return node
  end
  local reconciled = self:_nearestSelectable(view, node)
  return reconciled or self._cursorNode
end

---@return boolean
function PartyScreenController:cancellable()
  return self._cancellable
end

-- State changes dispose prompts, disarm the menu and root press gates,
-- and invalidate any held pointer press, even when the public state
-- name stays the same.
---@param state string
function PartyScreenController:_transition(state)
  if self._state == "confirm" and state ~= "confirm" then
    self:_closePrompt()
  end
  self._state = state
  if state == "closed" then
    self._closed = true
  end
  self._epoch = self._epoch + 1
  self._transitionCount = self._transitionCount + 1
  self._pressId = nil
  self._pressCapture = nil
  self._pressEpoch = nil
  self._menuInteraction:invalidate()
  self._menuInteraction:cancelFeedback()
  self._cancelPress = nil
end

-- Walks one direction through the compiled FocusGraph, skipping
-- unselectable nodes with Party's footer-column memory: dropping into
-- cancel remembers the column, and rising from cancel restores it instead
-- of the layout's fixed return.
---@param direction string
function PartyScreenController:_move(direction)
  assert(
    direction == "up" or direction == "down" or direction == "left" or direction == "right",
    "unknown UI direction"
  )
  local layout = assert(self._layout(), "the party layout is required for navigation")
  local graph = compileGraph(assert(layout.neighbors, "the party layout must carry directional neighbors"))
  local start = self._cursorNode
  local node = start
  if node == "cancel" and direction == "up" then
    local remembered = 4 + self._footerColumn
    if self:_selectable(self._view, remembered) then
      self._cursorNode = remembered
      self:_requestSelectSound()
      return
    end
    node = remembered
  end
  local seen = { [self._cursorNode] = true }
  for _ = 1, 8 do
    local next = FocusGraph.move(graph, node, direction)
    if next == nil or next == node or seen[next] then
      return
    end
    seen[next] = true
    if next == "cancel" and isSlotNode(node) then
      self._footerColumn = node % 2
    end
    if self:_selectable(self._view, next) then
      self._cursorNode = next
      if next ~= start then
        self:_requestSelectSound()
      end
      return
    end
    node = next
  end
end

-- The open context button's visual cadence: one armed tick, two pressed
-- ticks, and two selected ticks before the single semantic dispatch.
---@type MenuTimeline.Prepared
local PARTY_MENU_STAGES = MenuTimeline.prepare({
  { name = "armed", ticks = 1 },
  { name = "pressed", ticks = 2 },
  { name = "selected", ticks = 2 },
})

-- The injected per-open interaction for one active menu operation:
-- the owning screen already published the accepted layout's menu token
-- into it before the tick, so the layout token and the interaction plan
-- must be the identical admitted plan; publishing is the screen's job,
-- never the controller's. The domain's retained menu index is the sole
-- focus authority -- navigation walks the published graph from it and
-- activation names its row by target id -- so the interaction's focus
-- state is never seeded or mirrored here. A focus-only repaint keeps
-- identity stamps, so a held press survives keyboard motion and only
-- identity/scope loss cancels it at release.
---@param layout table<string, unknown>
---@return MenuInteraction
function PartyScreenController:_activeMenuInteraction(layout)
  assert(type(layout) == "table", "the party layout carries the published menu surface")
  local interaction = self._menuInteraction
  local surface = layout.menuSurface
  if surface ~= nil then
    assert(MenuSurface.isPlan(surface), "the party layout carries an admitted menu surface")
    assert(interaction:plan() == surface, "the injected interaction already holds the layout's admitted menu surface")
  end
  return interaction
end

-- Moves within the open menu from the domain's retained index: the
-- published graph walk starts at the focused row's target id, and only
-- an actual move rewrites the index and requests the select sound
-- (dead edges stay silent). The index is the one focus authority every
-- other path (paint spec, keyboard confirm, restoration) reads.
---@param direction string
function PartyScreenController:_moveMenu(direction)
  assert(
    direction == "up" or direction == "down" or direction == "left" or direction == "right",
    "unknown menu direction"
  )
  assert(self._menuIndex ~= nil, "menu motion needs an open menu")
  local menu = assert(self._menu, "menu motion needs an open menu")
  local layout = assert(self._layout(), "the party layout is required for menu motion")
  self:_activeMenuInteraction(layout)
  local surface = assert(layout.menuSurface, "the party layout carries the published menu surface") --[[@as MenuSurface.Plan]]
  local currentId = "entry:" .. self._menuIndex
  local nextId = FocusGraph.move(MenuSurface.focusGraph(surface), currentId, direction) --[[@as string]]
  if nextId == currentId then
    return
  end
  local nextTarget = assert(MenuSurface.targetById(surface, nextId), "menu graph addresses real entries")
  local action = assert(nextTarget.action, "menu graph addresses real entries")
  local nextIndex = action.index
  assert(type(nextIndex) == "number" and nextIndex >= 1 and nextIndex <= #menu, "menu graph addresses real entries")
  assert(menu[nextIndex].kind == action.entryKind, "menu graph addresses real entries")
  self._menuIndex = nextIndex --[[@as integer]]
  self:_requestSelectSound()
end

-- Canonical semantic activation of one menu entry (battle taps, scripted
-- menu intent): routes through the same interaction dispatch as pointer
-- activation, with no synthesized touch coordinates. When a plan is
-- published the bound chooseEntry command executes from the admitted
-- action itself; without one the same choose operation runs directly
-- on the entry's action.
---@param index integer
function PartyScreenController:activateMenuEntry(index)
  assert(type(index) == "number" and index % 1 == 0, "menu semantic activation names an entry index")
  if not isMenuState(self._state) then
    return
  end
  local menu = assert(self._menu, "menu activation needs an open menu")
  assert(index >= 1 and index <= #menu, "menu semantic activation names a real entry")
  local entry = assert(menu[index], "menu semantic activation names a real entry")
  local layout = assert(self._layout(), "the party layout is required for menu activation")
  local interaction = self:_activeMenuInteraction(layout)
  if interaction:plan() ~= nil then
    interaction:activateId("entry:" .. index)
  else
    interaction:executeCommand({ kind = "chooseEntry", index = index, entryKind = entry.kind }, "semantic")
  end
end

-- Names the generated menu section for the open menu state.
---@return "topLevel"|"subcontext"
function PartyScreenController:_menuKind()
  if self._state == "item_context" or self._state == "mail_context" then
    return "subcontext"
  end
  assert(self._state == "context", "menu geometry needs an open menu state")
  return "topLevel"
end

-- Resolves the generated source records for the open menu, failing loudly
-- when the entry count leaves the audited source range.
---@return table[]
function PartyScreenController:_menuLayoutFor()
  local menu = assert(self._menu, "menu geometry needs an open menu")
  local layout = assert(self._layout(), "the party layout is required for menu geometry")
  local lookup = assert(layout.menuLayout, "the party layout carries generated menu records")
  return lookup(self:_menuKind(), #menu)
end

-- Arms the source press gate over the focused menu entry: the semantic
-- entry, index, and state freeze now while pointer capture invalidates
-- through the normal epoch rules. The activation update sounds once here
-- at initiation: a focused quit row requests the single cancel effect,
-- every other row requests the single select effect. Dispatch waits for
-- the visual cadence (an arm frame, two pressed ticks, two selected
-- ticks) owned by the fixed update.
function PartyScreenController:_chooseMenuEntry(action)
  assert(not self._menuInteraction:feedbackActive(), "menu presses arm exactly once")
  local menu = assert(self._menu, "menu activation needs an open menu")
  local index = action.index
  assert(type(index) == "number" and index % 1 == 0, "menu activation names its entry")
  local entryKind = action.entryKind
  assert(type(entryKind) == "string" and entryKind ~= "", "menu activation names its entry kind")
  local entry = assert(menu[index], "menu activation focuses a real entry")
  assert(entry.kind == entryKind, "menu activation kind must match the admitted entry")
  self:_menuLayoutFor()
  if entryKind == "quit" then
    self:_requestCancelSound()
  else
    self:_requestSelectSound()
  end
  self._menuIndex = index --[[@as integer]]
  self._pressId = nil
  self._pressCapture = nil
  self._pressEpoch = nil
  self._menuInteraction:invalidate()
  self._epoch = self._epoch + 1
  -- The interaction's feedback slot owns the latched payload, its
  -- stage schedule, and exactly-once completion: completion confirms
  -- the frozen admitted entry, never a re-read of mutable focus.
  local function onPressComplete(payload)
    local armed = payload --[[@as { index: integer, entryKind: string }]]
    self:_confirmMenuEntry(armed.index, armed.entryKind)
  end
  self._menuInteraction:beginFeedback(self._tick, MenuTimeline.total(PARTY_MENU_STAGES), {
    gateInput = true,
    schedule = PARTY_MENU_STAGES,
    payload = { index = index, entryKind = entryKind },
    onComplete = onPressComplete,
  })
end

-- Advances the armed press one fixed tick: the interaction's feedback
-- sequence owns the schedule and dispatches the captured entry exactly
-- once on completion. Cancellation of the press always cancels the
-- sequence with it (see _reconcileRevision), never a fallback timer.
function PartyScreenController:_advanceMenuPress()
  assert(self._menuInteraction:feedbackActive(), "press ticks require an armed press")
  self._menuInteraction:advanceFeedback(self._tick)
end

---@param slotFacts table<string, unknown>
---@return PartyScreenController.MenuEntry[]
function PartyScreenController:_menuFor(slotFacts)
  local policy = assert(self._policy, "browse menus require the injected action policy")
  local menuFor = assert(policy.menuFor, "the action policy builds source-ordered menus")
  local menu = menuFor(slotFacts, self._context)
  assert(type(menu) == "table" and #menu >= 2, "context menus carry at least two entries")
  return menu
end

---@param menuKind "item"|"mail"
---@param slotFacts table<string, unknown>
---@return PartyScreenController.MenuEntry[]
function PartyScreenController:_submenuFor(menuKind, slotFacts)
  local policy = assert(self._policy, "submenus require the injected action policy")
  local submenuFor = assert(policy.submenuFor, "the action policy builds item and mail submenus")
  local menu = submenuFor(slotFacts, menuKind)
  assert(type(menu) == "table" and #menu >= 2, "submenus carry at least two entries")
  return menu
end

-- Opens the context menu over one occupied slot, remembering the origin
-- for the special return order. Counts outside the generated source
-- range fail before anything arms.
---@param slot integer
function PartyScreenController:_openMenu(slot)
  local record = assert(self._view.slots[slot + 1], "context menus open over visible slots")
  local menu = self:_menuFor(record)
  local layout = assert(self._layout(), "the party layout is required for menu geometry")
  local lookup = assert(layout.menuLayout, "the party layout carries generated menu records")
  lookup("topLevel", #menu)
  self._menu = menu
  self._menuIndex = 1
  self._menuSlot = slot
  self._originSlot = slot
  self:_transition("context")
end

-- Opens an item or mail submenu over the menu's slot.
---@param menuKind "item"|"mail"
function PartyScreenController:_openSubmenu(menuKind)
  local slot = assert(self._menuSlot, "submenus open from a context menu slot")
  local record = assert(self._view.slots[slot + 1], "submenus open over visible slots")
  local menu = self:_submenuFor(menuKind, record)
  local layout = assert(self._layout(), "the party layout is required for menu geometry")
  local lookup = assert(layout.menuLayout, "the party layout carries generated menu records")
  lookup("subcontext", #menu)
  self._menu = menu
  self._menuIndex = 1
  if menuKind == "mail" then
    self:_transition("mail_context")
  else
    self:_transition("item_context")
  end
end

-- Emits one value-only intent and parks in waiting_action; the flow
-- resolves it through completeAction. The origin restores cursor and menu
-- position once the outcome lands.
---@param intent table<string, unknown>
function PartyScreenController:_emitIntent(intent)
  self:_parkIntent(intent, {
    state = self._state,
    cursorNode = self._cursorNode,
    partyRevision = self._observedRevision,
    menuSlot = self._menuSlot,
    menuIndex = self._menuIndex,
  })
end

-- Publishes one intent over an explicit origin and waits for the flow's
-- completion. Presentation owned by the previous outcome is gone.
---@param intent table<string, unknown>
---@param origin PartyScreenController.Origin
function PartyScreenController:_parkIntent(intent, origin)
  assert(self._intent == nil, "an intent is already pending")
  self._intent = intent
  self._origin = origin
  self._message = nil
  self._levelUpStats = nil
  self:_transition("waiting_action")
end

-- Arms the owned yes/no confirm over one menu entry. The prompt opens at
-- the generated native anchor with the source yes default; keyboard and pointer
-- rows share the prompt controller, which latches a choice and publishes
-- it after its confirmation interval. The tick-owned resolution step
-- below consumes the published result.
---@param entry PartyScreenController.MenuEntry
---@param returnState string
function PartyScreenController:_openConfirm(entry, returnState)
  local shape = assert(self._promptShape, "confirmation requires the injected prompt shape")
  local prompt = YesNoPromptController.new(shape)
  local layout = assert(self._layout(), "the party layout is required for prompt placement")
  local anchor = assert(layout.promptAnchor, "the party layout carries the native prompt anchor")
  prompt:open({
    x = assert(anchor.x, "the prompt anchor carries x"),
    y = assert(anchor.y, "the prompt anchor carries y"),
    shape = "compact",
    initialSelection = "yes",
  })
  self._prompt = prompt
  self._promptEntry = entry
  self._promptReturn = returnState
  self:_transition("confirm")
end

-- Closes the owned prompt exactly once, whatever opened it.
function PartyScreenController:_closePrompt()
  if self._prompt ~= nil then
    self._prompt:dispose()
    self._prompt = nil
  end
  self._promptEntry = nil
end

---@param text string|{ templateKey: string, displayName: string?, itemNames: string[]?, quantities: integer[]?, moveNames: string[]? }
local function checkMessage(text)
  if type(text) == "table" then
    assert(type(text.templateKey) == "string" and text.templateKey ~= "", "descriptors name their template")
    assert(text.displayName == nil or type(text.displayName) == "string", "descriptors carry an optional display name")
    if text.itemNames ~= nil then
      assert(type(text.itemNames) == "table", "descriptors carry ordered item names")
      for _, itemName in ipairs(text.itemNames) do
        assert(type(itemName) == "string", "descriptors carry ordered item names")
      end
    end
    if text.quantities ~= nil then
      assert(type(text.quantities) == "table", "descriptors carry ordered quantities")
      for _, amount in ipairs(text.quantities) do
        assert(type(amount) == "number", "descriptors carry ordered quantities")
      end
    end
    if text.moveNames ~= nil then
      assert(type(text.moveNames) == "table", "descriptors carry ordered move names")
      for _, moveName in ipairs(text.moveNames) do
        assert(type(moveName) == "string", "descriptors carry ordered move names")
      end
    end
  else
    assert(type(text) == "string" and text ~= "", "messages carry display text")
  end
end

-- Shows a message over the originating flow state; acknowledgement
-- returns there without replaying anything. Either existing literal text
-- or a generated-template descriptor the renderer expands.
---@param text string|{ templateKey: string, displayName: string?, itemNames: string[]?, quantities: integer[]?, moveNames: string[]? }
---@param returnState string
function PartyScreenController:_showMessage(text, returnState)
  checkMessage(text)
  self._message = text
  self._messagePage = 1
  self._messageReturn = returnState
  self:_transition("message")
end

---@return integer printer pages of the current message
function PartyScreenController:_messagePageCount()
  local layout = assert(self._layout(), "the party layout is required for message paging")
  local pages = assert(layout.messagePages, "the party layout pages messages")
  return pages(assert(self._message, "paging needs a message"))
end

-- Shows a question's message without opening its yes/no prompt:
-- every page, the last included, waits for acknowledgement, and
-- acknowledging the last page opens the prompt over it.
---@param text { templateKey: string, displayName: string?, itemNames: string[]?, quantities: integer[]?, moveNames: string[]? }
---@param question { kind: "give" }|{ kind: "answer", returnState: string }
function PartyScreenController:_askMessage(text, question)
  self:_showMessage(text, "browse")
  self._messageQuestion = question
end

function PartyScreenController:_openMessageQuestion()
  local question = assert(self._messageQuestion, "the message ends with a question")
  self._messageQuestion = nil
  if question.kind == "give" then
    self:_transition("give_question")
  else
    self:_openConfirm({ kind = "answer", label = "answer", donorEligible = false }, question.returnState)
  end
end

-- Private operation semantics, not a public schema.
-- start: sound/no motion; outward: xOffset 1..16; exchange: swap visible
-- records + sound; inward: xOffset 15..0; commit: validate and publish
-- authoritative party order.
-- Starts the column-parity swap: the source, destination, and live revision
-- freeze now; arming stays silent and the opening tick carries the sound.
-- The exchange tick swaps only temporary draw records and the final tick
-- revalidates before publishing once.
---@param source integer
---@param destination integer
function PartyScreenController:_beginSwap(source, destination)
  local port = assert(self._swap, "swapping requires the injected domain port")
  self._swapOp = {
    source = source,
    destination = destination,
    revision = port.partyRevision(),
    phase = "start",
    xOffset = 0,
    exchanged = false,
  }
  self:_transition("swapping")
end

-- Requests the source select sound through the borrowed effect boundary.
function PartyScreenController:_requestSelectSound()
  local effect = self._effect
  if effect ~= nil then
    effect(SELECT_SOUND)
  end
end

-- Requests one list sound through the borrowed effect boundary when the
-- owning flow supplied one; screens without the boundary stay silent and
-- still reorder exactly once.
function PartyScreenController:_requestSwapSound()
  local effect = self._effect
  if effect ~= nil then
    effect(SWAP_SOUND)
  end
end

-- Requests the source cancel sound through the borrowed effect boundary.
function PartyScreenController:_requestCancelSound()
  local effect = self._effect
  if effect ~= nil then
    effect(CANCEL_SOUND)
  end
end

-- Requests the source invalid-target effect through the borrowed effect
-- boundary for rejected target activations.
function PartyScreenController:_requestInvalidSound()
  local effect = self._effect
  if effect ~= nil then
    effect(INVALID_SOUND)
  end
end

-- Requests the source recovery effect through the borrowed effect
-- boundary for valid HP-transfer target activations.
function PartyScreenController:_requestRecoverySound()
  local effect = self._effect
  if effect ~= nil then
    effect(RECOVERY_SOUND)
  end
end

-- Arms the root footer press instead of closing: the activation update
-- sounds once here at initiation, then the visual cadence (an arm frame,
-- two base ticks, two selected ticks) owns the next five fixed ticks
-- before the close publishes. Restarting from a mon focuses the footer
-- first and shows the base state at once; confirming the already-focused
-- footer keeps the selected arm frame.
---@param restart boolean
function PartyScreenController:_armCancelPress(restart)
  assert(not self._menuInteraction:feedbackActive(), "root and menu presses never overlap")
  assert(self._cancelPress == nil, "root presses arm exactly once")
  assert(self._state == "browse", "root presses arm from browse")
  self:_requestCancelSound()
  if restart then
    self._cursorNode = "cancel"
  end
  self:cancelPointerCapture()
  self._cancelPress = { timer = 0, restart = restart }
end

-- Advances the armed root press one fixed tick; the step past the second
-- selected tick publishes the existing close result exactly once.
function PartyScreenController:_advanceCancelPress()
  local armed = assert(self._cancelPress, "press ticks require an armed press")
  armed.timer = armed.timer + 1
  if armed.timer < 5 then
    return
  end
  self._cancelPress = nil
  self._result = { kind = "closed" }
  self:_transition("closing")
end

-- Abandons an uncommitted swap with no domain mutation.
function PartyScreenController:_abortSwap()
  self._swapOp = nil
  local view = self:_refresh()
  self._reconciledRevision = view.revision
  local source = self._originSlot
  if source ~= nil and self:_selectable(view, source) then
    self._cursorNode = source
  end
  self._menu = nil
  self._menuIndex = nil
  self._menuSlot = nil
  self._originSlot = nil
  self:_transition("browse")
end

-- Advances exactly one swap phase per tick. The opening tick sounds with
-- no motion, outward ticks climb 1..16, the exchange tick swaps only
-- temporary draw records with the second sound, inward ticks descend
-- 15..0, and only the final tick touches the domain: it revalidates the
-- frozen revision, publishes exactly once through the injected port, then
-- re-reads the live party and restores the cursor.
function PartyScreenController:_advanceSwap()
  local op = assert(self._swapOp, "swap ticks require an armed operation")
  local port = assert(self._swap, "swapping requires the injected domain port")
  if op.phase == "start" then
    self:_requestSwapSound()
    op.phase = "outward"
    return
  end
  if op.phase == "outward" then
    op.xOffset = op.xOffset + 1
    assert(op.xOffset >= 0 and op.xOffset <= SWAP_MAX_OFFSET, "swap offsets stay within full exit")
    if op.xOffset >= SWAP_MAX_OFFSET then
      op.phase = "exchange"
    end
    return
  end
  if op.phase == "exchange" then
    op.exchanged = true
    self:_requestSwapSound()
    op.phase = "inward"
    return
  end
  if op.phase == "inward" then
    op.xOffset = op.xOffset - 1
    assert(op.xOffset >= 0 and op.xOffset <= SWAP_MAX_OFFSET, "swap offsets stay within full exit")
    if op.xOffset <= 0 then
      op.phase = "commit"
    end
    return
  end
  assert(op.phase == "commit", "swap ticks run start, outward, exchange, inward, then commit")
  if port.partyRevision() ~= op.revision then
    self:_abortSwap()
    return
  end
  assert(op.source >= 0 and op.source < 6 and op.destination >= 0 and op.destination < 6, "swap slots stay in 0..5")
  port.swapPartyMons(op.source, op.destination)
  self._swapOp = nil
  local view = self:_refresh()
  assert(view.revision == op.revision + 1, "a committed swap observes exactly one party revision increment")
  self._reconciledRevision = view.revision
  if self:_selectable(view, op.destination) then
    self._cursorNode = op.destination
  end
  self._menu = nil
  self._menuIndex = nil
  self._menuSlot = nil
  self._originSlot = nil
  self:_transition("browse")
end

-- Advances one retail HP-restoration step: the current slot moves 1 HP
-- toward its committed total per tick (party_menu_items.c HPRestore
-- anim loop and party_menu.c Softboiled transfer steps), then the next
-- slot arms with the recovery sound. When every slot reaches its target
-- the stored message shows over the preserved origin, or the origin
-- restores silently when no message rides the outcome.
function PartyScreenController:_advanceItemUseAnim()
  local anim = assert(self._itemUseAnim, "item-use ticks require an armed animation")
  local current = assert(anim.slots[anim.index], "the animation tracks its current slot")
  if current.current < current.to then
    current.current = current.current + 1
  elseif current.current > current.to then
    current.current = current.current - 1
  end
  if current.current ~= current.to then
    return
  end
  local slotMessage = anim.slotMessages ~= nil and anim.slotMessages[current.slot] or nil
  if slotMessage ~= nil and anim.shown[current.slot] ~= true then
    anim.shown[current.slot] = true
    self._cursorNode = current.slot
    self:_showMessage(slotMessage, "item_use_anim")
    return
  end
  anim.index = anim.index + 1
  local nxt = anim.slots[anim.index]
  if nxt ~= nil then
    self._cursorNode = nxt.slot
    self:_requestRecoverySound()
    return
  end
  local message = anim.message
  local origin = anim.origin
  self._itemUseAnim = nil
  if type(message) == "table" or (type(message) == "string" and message ~= "") then
    self._origin = origin
    self._cursorNode = self:_reconciledCursor(self._view, origin.cursorNode)
    self:_showMessage(message, origin.state)
    return
  end
  self:_endOutcome(origin)
end

-- Advances the top-panel slide one step toward its state's target.
function PartyScreenController:_advanceSlide()
  local target = 0
  if MENU_OPEN_STATES[self._state] then
    target = PANEL_SLIDE_STEPS[#PANEL_SLIDE_STEPS]
  end
  local current = self._panelSlide
  if current == target then
    return
  end
  if current < target then
    for _, step in ipairs(PANEL_SLIDE_STEPS) do
      if step > current then
        self._panelSlide = math.min(step, target)
        return
      end
    end
  else
    for index = #PANEL_SLIDE_STEPS, 1, -1 do
      local step = PANEL_SLIDE_STEPS[index]
      if step < current then
        self._panelSlide = math.max(step, target)
        return
      end
    end
  end
end

-- Completes a picking flow as cancelled when permitted; browse cancel
-- keeps its own armed root press and never shares this path.
function PartyScreenController:_cancelPick()
  if self._cancellable then
    self._result = { kind = "cancelled" }
    self:_transition("closing")
  end
end

-- Confirms the focused slot in a picking state: pick completes the
-- semantic result, target states evaluate compatibility before emitting.
function PartyScreenController:_confirmSlotTarget()
  local node = self._cursorNode
  if node == "cancel" then
    if self._context == "pick" or self._context == "battle_pick" or self._context == "npc_trade" then
      self:_cancelPick()
      return
    end
    -- Footer confirmation cancels like the B/pointer surfaces: one
    -- cancel effect before the existing unwind.
    self:_requestCancelSound()
    if self._targetOrigin == "context" then
      self._result = { kind = "cancelled" }
      self:_transition("closing")
      return
    end
    self:_transition("browse")
    return
  end
  if self._state == "choose_hp_target" then
    if not self:_selectable(self._view, node) then
      return
    end
    assert(isSlotNode(node), "transfer targets resolve to party slots")
    ---@cast node integer
    local target = assert(self._view.slots[node + 1], "transfer targets read visible slots")
    local donor = assert(self._donorSlot, "transfer targeting remembers its donor")
    local currentHp = assert(target.currentHp, "transfer targets carry current HP")
    local maxHp = assert(target.maxHp, "transfer targets carry max HP")
    if target.isEgg == true then
      self:_requestInvalidSound()
      return
    end
    if node == donor or currentHp == 0 or currentHp == maxHp then
      self:_requestSelectSound()
      self:_showMessage({ templateKey = "transferTargetInvalid" }, "choose_hp_target")
      return
    end
    self:_requestRecoverySound()
    self:_emitIntent({
      kind = "transfer_hp",
      slot = donor,
      partyRevision = self._observedRevision,
      moveSlot = self._donorMoveSlot,
      targetSlot = node,
    })
    return
  end
  if not self:_selectable(self._view, node) then
    return
  end
  assert(isSlotNode(node), "targets resolve to party slots")
  if self._context == "pick" or self._context == "battle_pick" then
    ---@cast node integer
    self._result = { kind = "selected", slot = node }
    self:_transition("closing")
    return
  end
  if self._context == "npc_trade" then
    ---@cast node integer
    -- PartyMenu_ConfirmRemoveCapsule: a record carrying a ball capsule asks the
    -- source removal question and a decline returns to the picker; every other
    -- record is accepted directly.
    local record = assert(self._view.slots[node + 1], "the trade picker reads visible slots")
    if record.capsule ~= nil then
      self._capsuleSlot = node
      self._menuSlot = node
      self:_openConfirm({ kind = "npc_trade", label = "", donorEligible = false }, "browse")
      return
    end
    self._result = { kind = "selected", slot = node }
    self:_transition("closing")
    return
  end
  local record = assert(self._view.slots[node + 1], "targeting reads visible slots")
  -- The shared source input handler refuses egg confirmation in every
  -- target context (party_menu.c PartyMenu_GiveOrUseItemOnMon_HandleInput),
  -- including the stamped machine and stone targets.
  if record.isEgg == true then
    self:_requestInvalidSound()
    return
  end
  self:_requestSelectSound()
  local policy = assert(self._policy, "targeting requires the injected action policy")
  local evaluateTarget = assert(policy.evaluateTarget, "the action policy evaluates targets")
  local verdict = evaluateTarget(record, self._context)
  assert(type(verdict) == "table", "target evaluation returns a verdict")
  if verdict.compatible ~= true then
    self:_showMessage(
      assert(verdict.note, "incompatible targets explain instead of committing"),
      "choosing_item_target"
    )
    return
  end
  local item = assert(self._pendingItem, "target contexts carry the pending item")
  local revision = self._observedRevision
  if self._context == "item_target" then
    ---@cast node integer
    self:_emitIntent({
      kind = "use_item",
      slot = node,
      partyRevision = revision,
      bagRevision = item.bagRevision,
      item = item.key,
    })
  else
    ---@cast node integer
    self:_emitIntent({
      kind = "give",
      slot = node,
      partyRevision = revision,
      bagRevision = item.bagRevision,
      item = item.key,
    })
  end
end

-- Dismisses an open context menu back to browse with no result or
-- intent: menu state cleared, the origin slot restored when still
-- selectable. This is the silent semantic completion after the press
-- gate; the cancel effect was already requested when the quit press
-- was armed.
function PartyScreenController:_dismissMenu()
  assert(
    self._state == "context" or self._state == "item_context" or self._state == "mail_context",
    "menu dismissal needs an open context menu"
  )
  local slot = self._originSlot
  self._menu = nil
  self._menuIndex = nil
  self._menuSlot = nil
  self._originSlot = nil
  if slot ~= nil and self:_selectable(self._view, slot) then
    self._cursorNode = slot
  end
  self:_transition("browse")
end

-- Activates the admitted context-menu entry frozen at press time.
---@param index integer
---@param entryKind string
function PartyScreenController:_confirmMenuEntry(index, entryKind)
  local menu = assert(self._menu, "menu activation needs an open menu")
  local entry = assert(menu[index], "menu activation focuses a real entry")
  assert(entry.kind == entryKind, "menu activation kind must match the admitted entry")
  local slot = assert(self._menuSlot, "menu activation remembers its slot")
  local revision = self._observedRevision
  if entry.kind == "quit" then
    self:_dismissMenu()
    return
  end
  if entry.kind == "switch" then
    if self._context == "battle_pick" then
      local record = assert(self._view.slots[slot + 1], "battle Switch reads its selected slot")
      if record.eligible ~= true then
        -- Retail CanSwitchToSelectedMon shows its msg 0006 reason over
        -- the mon menu and stays there (SHOW_PENDING_MESSAGE then
        -- CLOSE_MESSAGE back to MON_MENU), never dropping to the list.
        local policy = type(self._policy) == "table" and self._policy or nil
        local lookup = type(policy) == "table" and policy.switchRefusalText or nil
        if type(lookup) == "function" then
          local ok, text = pcall(lookup, slot)
          if ok and type(text) == "string" and text ~= "" then
            self:_showMessage(text, "context")
            return
          end
        end
        self:_requestInvalidSound()
        self:_dismissMenu()
        return
      end
      self._result = { kind = "selected", slot = slot }
      self:_transition("closing")
      return
    end
    self._swapSource = slot
    self._menu = nil
    self._menuIndex = nil
    self:_transition("choose_swap")
    return
  end
  if entry.kind == "item" or entry.kind == "mail" then
    self:_openSubmenu(entry.kind)
    return
  end
  if self._context == "daycare_store" and (entry.kind == "store" or entry.kind == "summary") then
    self:_activateCareEntry(entry, slot)
    return
  end
  if entry.kind == "summary" then
    ---@cast slot integer
    self:_emitIntent({ kind = "summary", slot = slot, partyRevision = revision })
    return
  end
  if entry.kind == "check_moves" then
    -- Retail battle mon menu (battle_party_menu.c HandleMonMenuInput
    -- case 2): CHECK MOVES opens the move-list page without sealing.
    ---@cast slot integer
    self:_emitIntent({ kind = "check_moves", slot = slot, partyRevision = revision })
    return
  end
  if entry.kind == "field_move" then
    ---@cast slot integer
    self:_emitIntent({
      kind = "field_move",
      slot = slot,
      partyRevision = revision,
      move = assert(entry.move, "field entries carry their move"),
      moveSlot = assert(entry.moveSlot, "field entries carry their move slot"),
    })
    return
  end
  if entry.kind == "transfer_hp" then
    assert(type(entry.donorEligible) == "boolean", "HP-transfer entries carry donor eligibility")
    if entry.donorEligible == false then
      self:_showMessage({ templateKey = "transferDonorLow" }, "context")
      return
    end
    self._donorSlot = slot
    self._donorMoveSlot = entry.moveSlot
    self._targetOrigin = "menu"
    self._menu = nil
    self._menuIndex = nil
    self:_transition("choose_hp_target")
    return
  end
  if entry.confirm == true then
    self:_openConfirm(entry, self._state)
    return
  end
  self:_emitEntryIntent(entry, slot, revision)
end

-- Clears the open context menu without changing state; the care rows accept
-- the slot and leave the screen through their own result.
function PartyScreenController:_clearCareMenu()
  self._menu = nil
  self._menuIndex = nil
  self._menuSlot = nil
  self._originSlot = nil
end

-- Activates one source Day Care row (party_menu.c
-- PartyMenu_SetContextMenuItems_Store). Summary leaves the screen with the
-- source action 1; Store accepts the slot with action 0, asking the source
-- capsule confirmation first when the parent carries a ball capsule.
---@param entry PartyScreenController.MenuEntry
---@param slot integer
function PartyScreenController:_activateCareEntry(entry, slot)
  if entry.kind == "summary" then
    self:_clearCareMenu()
    self._result = { kind = "selected", slot = slot, action = 1 }
    self:_transition("closing")
    return
  end
  local record = assert(self._view.slots[slot + 1], "care rows open over visible slots")
  if record.capsule ~= nil then
    self._capsuleSlot = slot
    self:_openConfirm({ kind = "store", label = entry.label, donorEligible = false }, "context")
    return
  end
  self:_clearCareMenu()
  self._result = { kind = "selected", slot = slot, action = 0 }
  self:_transition("closing")
end

-- Emits the intent for a directly activated menu entry.
---@param entry PartyScreenController.MenuEntry
---@param slot integer
---@param revision integer
function PartyScreenController:_emitEntryIntent(entry, slot, revision)
  local item = self._pendingItem
  if entry.kind == "give" or entry.kind == "take" then
    if entry.kind == "give" and item == nil then
      -- Picker-bound give: the owning flow opens the held-item picker
      -- for the captured slot, and the picked identity arrives with the
      -- later pick intent. Screens with a pending item keep their
      -- richer identity below.
      self:_emitIntent({ kind = entry.kind, slot = slot, partyRevision = revision })
      return
    end
    if entry.kind == "give" then
      assert(item ~= nil, "giving names its pending item")
    end
    local intent = { kind = entry.kind, slot = slot, partyRevision = revision }
    if item ~= nil then
      intent.bagRevision = item.bagRevision
      intent.item = item.key
    end
    -- Only the affirmative replacement entry carries this flag: every
    -- other menu entry omits it, so ordinary intents never claim it.
    if entry.confirmed == true then
      intent.confirmed = true
    end
    self:_emitIntent(intent)
    return
  end
  if entry.kind == "read_mail" or entry.kind == "take_mail" then
    self:_emitIntent({ kind = entry.kind, slot = slot, partyRevision = revision })
    return
  end
  if entry.kind == "use_item" or entry.kind == "teach_move" then
    assert(item ~= nil, "item operations name their pending item")
    local _ = item
    self:_emitIntent({
      kind = entry.kind,
      slot = slot,
      partyRevision = revision,
      bagRevision = item.bagRevision,
      item = item.key,
    })
    return
  end
  error("unknown menu entry kind " .. tostring(entry.kind), 2)
end

-- Confirms the focused browse slot: occupied slots open their context
-- menu, cancel closes.
function PartyScreenController:_confirmBrowse()
  local node = self._cursorNode
  if node == "cancel" then
    self:_armCancelPress(false)
    return
  end
  if self:_selectable(self._view, node) then
    assert(isSlotNode(node), "menus open over party slots")
    ---@cast node integer
    self:_requestSelectSound()
    self:_openMenu(node)
  end
end

-- Keyboard confirm: activates the focused entry by target id through
-- the same admitted-plan route as pointer and semantic activation
-- (or the same operation directly when no plan is published in this
-- composition). The domain index is the sole focus authority; the
-- admitted action is never reconstructed here.
function PartyScreenController:_confirmFocusedMenuEntry()
  local index = assert(self._menuIndex, "menu activation needs a focused entry")
  self:activateMenuEntry(index)
end

function PartyScreenController:_confirm()
  -- The Day Care store context is a picker whose confirm opens the source care
  -- menu over the focused parent instead of accepting the slot directly.
  if self._context == "daycare_store" then
    if self._state == "browse" then
      self:_confirmBrowse()
    elseif isMenuState(self._state) then
      self:_confirmFocusedMenuEntry()
    end
    return
  end
  if self._context == "pick" or self._context == "npc_trade" then
    self:_confirmSlotTarget()
    return
  end
  if self._context == "battle_pick" then
    if self._state == "browse" then
      self:_confirmBrowse()
    elseif isMenuState(self._state) then
      self:_confirmFocusedMenuEntry()
    else
      self:_confirmSlotTarget()
    end
    return
  end
  if self._state == "browse" then
    self:_confirmBrowse()
    return
  end
  if isMenuState(self._state) then
    self:_confirmFocusedMenuEntry()
    return
  end
  if self._state == "choose_swap" then
    self:_confirmSwapDestination()
    return
  end
  if isTargetingState(self._state) then
    self:_confirmSlotTarget()
    return
  end
  if self._state == "message" then
    self:_acknowledgeMessage()
    return
  end
  if self._state == "level_up_stats" then
    self:_advanceLevelUpStats()
    return
  end
end

function PartyScreenController:_cancel()
  if self._state == "browse" then
    if
      self._context == "pick"
      or self._context == "battle_pick"
      or self._context == "daycare_store"
      or self._context == "npc_trade"
    then
      self:_cancelPick()
      return
    end
    if self._cancellable then
      self:_armCancelPress(true)
    end
    return
  end
  if isMenuState(self._state) then
    local menu = assert(self._menu, "menu cancellation needs its open menu")
    local quitIndex = nil
    for index, entry in ipairs(menu) do
      assert(type(entry.kind) == "string", "menu entries carry a kind")
      if entry.kind == "quit" then
        quitIndex = index
      end
    end
    assert(quitIndex ~= nil, "context menus cancel through their quit row")
    -- Cancellation reaches the quit row through the same
    -- target-id activation as every other row, with its admitted
    -- action frozen at dispatch.
    self:activateMenuEntry(quitIndex)
    return
  end
  if self._state == "choose_swap" then
    self:_requestCancelSound()
    self:_abortSwap()
    return
  end
  if self._state == "swapping" then
    self:_abortSwap()
    return
  end
  if isTargetingState(self._state) then
    self:_requestCancelSound()
    if self._targetOrigin == "context" then
      self._result = { kind = "cancelled" }
      self:_transition("closing")
      return
    end
    local slot = self._menuSlot
    self._menu = nil
    self._menuIndex = nil
    self._menuSlot = nil
    self._originSlot = nil
    self._donorSlot = nil
    self._donorMoveSlot = nil
    if slot ~= nil and self:_selectable(self._view, slot) then
      self._cursorNode = slot
    end
    self:_transition("browse")
    return
  end
  if self._state == "message" then
    self:_acknowledgeMessage()
    return
  end
  if self._state == "level_up_stats" then
    self:_advanceLevelUpStats()
    return
  end
end

-- Confirms the swap destination: the source itself confirms with the
-- selection effect and abandons, cancel abandons with the cancel effect,
-- and another occupied slot confirms with the selection effect before
-- arming the delayed commit.
function PartyScreenController:_confirmSwapDestination()
  local node = self._cursorNode
  local source = self._swapSource
  if source == nil then
    local menu = self._menu
    if menu ~= nil then
      self._menu = nil
      self._menuIndex = nil
      self._menuSlot = nil
      self._originSlot = nil
    end
    self:_transition("browse")
    return
  end
  if node == "cancel" then
    self:_requestCancelSound()
    self:_abortSwap()
    return
  end
  if node == source then
    self:_requestSelectSound()
    self:_abortSwap()
    return
  end
  if self:_selectable(self._view, node) then
    assert(isSlotNode(node), "swap destinations are party slots")
    ---@cast node integer
    self:_requestSelectSound()
    self:_beginSwap(source, node)
  end
end

-- Opens the replacement question on its captured target: the synthetic
-- entry authorizes the exchange, and the slot rides the controller so
-- the affirmative intent resolves without an open menu.
function PartyScreenController:_openGiveConfirm()
  local node = self._cursorNode
  assert(isSlotNode(node), "the replacement question answers for a party slot")
  ---@cast node integer
  local item = assert(self._pendingItem, "the replacement question names its pending item")
  self._menuSlot = node
  self:_openConfirm({ kind = "give", label = item.key, confirmed = true, donorEligible = false }, "browse")
end

-- Consumes one published prompt result after the tick-owned prompt step:
-- YES publishes the armed entry intent, NO returns to the arming menu.
-- The replacement question has no arming menu: NO declines the exchange
-- with a single cancellation result instead. Either way the prompt
-- closes exactly once.
function PartyScreenController:_resolvePrompt()
  local prompt = assert(self._prompt, "prompt resolution needs its owned prompt")
  local result = prompt:takeResult()
  if result == nil then
    return
  end
  local entry = assert(self._promptEntry, "prompt resolution remembers its entry")
  local returnState = self._promptReturn
  self:_closePrompt()
  if entry.kind == "answer" then
    assert(result == "yes" or result == "no", "prompts resolve yes or no")
    self:_answerQuestion(result)
    return
  end
  if result == "yes" then
    local slot = assert(self._menuSlot, "prompt intents remember their slot")
    ---@cast slot integer
    -- The source capsule confirmation removes the capsule and accepts the
    -- slot: the capsule removal is a canonical mon change the host commits
    -- through the mon owner, and this screen accepts the slot once it landed.
    if self._capsuleSlot ~= nil and (entry.kind == "store" or entry.kind == "npc_trade") then
      self:_emitIntent({ kind = "remove_capsule", slot = slot, partyRevision = self._observedRevision })
      local intentOrigin = assert(self._origin, "emitted intents park their origin")
      intentOrigin.state = returnState
      return
    end
    self:_emitEntryIntent(entry, slot, self._observedRevision)
    -- The emitted intent parks in waiting_action, but its origin must be
    -- the arming menu: completion restores the menu, never the closed
    -- prompt state, or the next tick would step a prompt that no longer
    -- exists.
    local origin = assert(self._origin, "emitted intents park their origin")
    origin.state = returnState
    return
  end
  assert(result == "no", "prompts resolve yes or no")
  if self._giveDisposition ~= nil then
    self._message = nil
    self:_finishGive()
    return
  end
  self:_transition(returnState)
end

-- Declines the owned confirm without publishing: the prompt closes
-- exactly once and control returns to the arming menu. The replacement
-- question declines with a single cancellation result instead.
-- Declining mutates nothing, so it never waits for the confirmation
-- interval.
function PartyScreenController:_declinePrompt()
  local returnState = self._promptReturn
  local entry = self._promptEntry
  self:_closePrompt()
  if entry ~= nil and entry.kind == "answer" then
    self:_answerQuestion("no")
    return
  end
  -- Declining the capsule confirmation closes the context menu and returns to
  -- the slot list, exactly like the source's own no branch.
  if self._capsuleSlot ~= nil then
    self._capsuleSlot = nil
    self:_clearCareMenu()
    self:_transition("browse")
    return
  end
  if self._giveDisposition ~= nil then
    self._message = nil
    self:_finishGive()
    return
  end
  self:_transition(returnState)
end

-- Finishes the caller-specific held-item transaction after its question
-- or result message has been acknowledged.
function PartyScreenController:_finishGive()
  local disposition = assert(self._giveDisposition, "held-item feedback records its caller")
  self._giveDisposition = nil
  self._pendingItem = nil
  self._menu = nil
  self._menuIndex = nil
  self._menuSlot = nil
  self._originSlot = nil
  self._origin = nil
  if disposition == "party" then
    self._context = "browse"
    self._result = { kind = "give_complete" }
    self:_transition("browse")
  else
    self._result = { kind = "cancelled" }
    self:_transition("closing")
  end
end

-- Owns one fixed tick inside the yes/no confirm: every event batch drives
-- the owned prompt exactly once before the tick-owned resolution consumes
-- a published result. Cancel is an ordinary prompt no choice, so it waits
-- through the same confirmation interval and button sound as the source.
-- Prompt rows latch on press through the owned prompt; the release never
-- activates by itself.
---@param uiInput table[]
function PartyScreenController:_stepPrompt(uiInput)
  local prompt = assert(self._prompt, "prompt ticks need the owned prompt")
  prompt:updateFixed(uiInput)
  self:_resolvePrompt()
end

-- Acknowledges the message and returns to its caller state without
-- replaying anything.
function PartyScreenController:_acknowledgeMessage()
  if self._messagePage < self:_messagePageCount() then
    -- The printer wait clears the window for the next page with the
    -- continue sound (render_text.c TextPrinter_Continue).
    self._messagePage = self._messagePage + 1
    self:_requestSelectSound()
    self:_transition("message")
    return
  end
  if self._messageQuestion ~= nil then
    -- Acknowledging the last page opens the question over it; the
    -- message never advances to the prompt on its own.
    self:_openMessageQuestion()
    return
  end
  local origin = self._origin
  if origin ~= nil then
    local tail = self._tail
    if tail == nil or tail.levelUpStats == nil then
      self._message = nil
    end
    self._origin = nil
    self:_endOutcome(origin)
  else
    self._message = nil
    if self._messageReturn == "give_result" then
      self:_finishGive()
    else
      self:_transition(self._messageReturn)
    end
  end
end

---@param a table<string, unknown>?
---@param b table<string, unknown>?
---@return boolean
local function sameTarget(a, b)
  if a == nil or b == nil then
    return a == b
  end
  return a.kind == b.kind
    and a.slot == b.slot
    and a.action == b.action
    and a.index == b.index
    and (a.kind ~= "menu" or a.identity == b.identity)
end

-- Activates one hit-test target through the shared confirm path: taps
-- position the cursor or menu focus, then run the keyboard dispatch.
-- Only the active state's targets consult: slots in picking states,
-- menu entries in menu states, prompt rows in confirm, cancel in browse.
---@param target table<string, unknown>?
function PartyScreenController:_activate(target)
  if target == nil then
    return
  end
  if self._state == "browse" then
    if target.kind == "cancel" then
      self:_cancel()
      return
    end
    if target.kind == "slot" and isSlotNode(target.slot) then
      if self:_selectable(self._view, target.slot) then
        self._cursorNode = target.slot
        self:_confirm()
      end
    end
    return
  end
  if isMenuState(self._state) then
    if target.kind == "menu" and type(target.index) == "number" then
      local menu = assert(self._menu, "menu activation needs its open menu")
      if target.index >= 1 and target.index <= #menu then
        self:activateMenuEntry(target.index)
      end
    end
    return
  end
  if self._state == "choose_swap" or isTargetingState(self._state) then
    if target.kind == "slot" and isSlotNode(target.slot) then
      if self:_selectable(self._view, target.slot) then
        self._cursorNode = target.slot
        self:_confirm()
      end
    elseif target.kind == "cancel" then
      self:_cancel()
    end
    return
  end
  if self._state == "message" then
    self:_acknowledgeMessage()
    return
  end
end

---@param layout table<string, unknown>
---@param x number
---@param y number
---@return table<string, unknown>?
local function hitSlots(layout, x, y)
  local hitTest = assert(layout.hitTest, "the party layout must carry its hit test")
  return hitTest(x, y)
end

---@param event table<string, unknown>
function PartyScreenController:_pointerDown(event)
  if self._pressId ~= nil or self._menuInteraction:feedbackActive() then
    return
  end
  if self._state == "level_up_stats" then
    -- Any new touch advances the stats window, anywhere on screen.
    self:_advanceLevelUpStats()
    return
  end
  assert(type(event.pointerId) == "string", "pointer down needs a pointer id")
  local layout = assert(self._layout(), "the party layout is required for pointer input")
  if isMenuState(self._state) then
    -- Migrated rows: the interaction's capture is the sole authority
    -- (the legacy _pressId/_pressEpoch mirror below belongs only to
    -- root-slot presses). Menu targets are release-only: another
    -- policy fails here instead of having its begin/activate edge
    -- silently discarded.
    local interaction = self:_activeMenuInteraction(layout)
    local outcome = interaction:pointer({
      type = "down",
      pointerId = event.pointerId,
      x = event.x,
      y = event.y,
    })
    assert(outcome == nil, "party menu targets use release activation only")
    return
  end
  self._pressId = event.pointerId
  self._pressEpoch = self._epoch
  local hit = hitSlots(layout, event.x, event.y)
  if hit == nil then
    self._pressCapture = nil
  else
    self._pressCapture = { kind = hit.kind, slot = hit.slot, index = hit.index }
  end
end

---@param event table<string, unknown>
function PartyScreenController:_pointerMove(event)
  if isMenuState(self._state) then
    -- Hover suppression follows the interaction capture on migrated
    -- rows; the legacy mirror below owns root-slot presses only.
    if self._menuInteraction:captureActive() then
      return
    end
  elseif self._pressId ~= nil then
    return
  end
  local layout = assert(self._layout(), "the party layout is required for pointer input")
  local target = hitSlots(layout, event.x, event.y)
  if target ~= nil and target.kind == "slot" and isSlotNode(target.slot) then
    if self:_selectable(self._view, target.slot) then
      self._cursorNode = target.slot
    end
  end
end

---@param event table<string, unknown>
function PartyScreenController:_pointerUp(event)
  if self._menuInteraction:feedbackActive() then
    return
  end
  if isMenuState(self._state) then
    -- Migrated rows validate pointer, identity, and epoch-equivalent
    -- staleness inside the interaction capture itself; transitions
    -- and revision retirement invalidate it there. The bound
    -- chooseEntry executes inside the dispatch (its binding declares
    -- dragged-release cancellation); a cancel/none outcome activates
    -- nothing.
    local layout = assert(self._layout(), "the party layout is required for pointer input")
    local interaction = self:_activeMenuInteraction(layout)
    local outcome = interaction:pointer({
      type = "up",
      pointerId = event.pointerId,
      x = event.x,
      y = event.y,
      dragged = event.dragged == true,
    })
    if outcome ~= nil and outcome.type == "activate" then
      assert(interaction:hasCommands(), "party menu activation executes through the bound command")
    end
    return
  end
  if event.pointerId ~= self._pressId then
    return
  end
  local epoch = self._pressEpoch
  local down = self._pressCapture
  self._pressId = nil
  self._pressCapture = nil
  self._pressEpoch = nil
  if event.dragged == true then
    return
  end
  if epoch ~= self._epoch then
    return
  end
  local layout = assert(self._layout(), "the party layout is required for pointer input")
  local up = hitSlots(layout, event.x, event.y)
  if sameTarget(down, up) then
    self:_activate(up)
  end
end

-- Reconciles staged menu/prompt state after an outside party revision
-- change. An open menu rebuilds from the live record at its slot with
-- only a clamped focus index preserved; a lost slot falls back to
-- browse. A menu-owned prompt disposes before its confirm batch can
-- resolve, and its return menu rebuilds the same way. A held-item
-- continuation prompt aborts through the existing held-item completion
-- path without emitting the old intent. Returns true when staged state
-- was invalidated or rebuilt, in which case the caller consumes the tick
-- so the same event batch never acts on the new state. Browse cursor
-- reconciliation alone never consumes the tick.
---@param view PartyScreenController.View
---@return boolean consumed
function PartyScreenController:_reconcileRevision(view)
  local consumed = false
  if self._state == "confirm" then
    if self._giveDisposition ~= nil then
      self:_finishGive()
      return true
    end
    if self._promptEntry.kind == "answer" then
      return false
    end
    local returnState = self._promptReturn
    self:_closePrompt()
    local slot = self._menuSlot
    local record = slot ~= nil and view.slots[slot + 1] or nil
    if
      record ~= nil
      and record.occupied
      and (returnState == "context" or returnState == "item_context" or returnState == "mail_context")
    then
      if returnState == "context" then
        self._menu = self:_menuFor(record)
      else
        self._menu = self:_submenuFor(returnState == "mail_context" and "mail" or "item", record)
      end
      self._menuIndex = math.min(self._menuIndex or 1, #self._menu)
      local layout = assert(self._layout(), "the party layout is required for menu geometry")
      local lookup = assert(layout.menuLayout, "the party layout carries generated menu records")
      lookup(returnState == "context" and "topLevel" or "subcontext", #self._menu)
      self:_transition(returnState)
    else
      self._menu = nil
      self._menuIndex = nil
      self._menuSlot = nil
      self._originSlot = nil
      self:_transition("browse")
    end
    consumed = true
  elseif self._state == "context" or self._state == "item_context" or self._state == "mail_context" then
    -- A staged press never survives a party change: the captured entry
    -- is stale, so the gate disarms and the menu rebuilds (or closes
    -- when its slot no longer qualifies).
    self._pressId = nil
    self._pressCapture = nil
    self._pressEpoch = nil
    self._menuInteraction:invalidate()
    -- The staged press and its gating feedback retire together: a
    -- cancelled press must never leave input gated behind it.
    self._menuInteraction:cancelFeedback()
    self._epoch = self._epoch + 1
    local slot = self._menuSlot
    local record = slot ~= nil and view.slots[slot + 1] or nil
    if record ~= nil and record.occupied then
      if self._state == "context" then
        self._menu = self:_menuFor(record)
      else
        self._menu = self:_submenuFor(self._state == "mail_context" and "mail" or "item", record)
      end
      self._menuIndex = math.min(self._menuIndex or 1, #self._menu)
      self:_menuLayoutFor()
    else
      self._menu = nil
      self._menuIndex = nil
      self._menuSlot = nil
      self._originSlot = nil
      self:_transition("browse")
    end
    consumed = true
  end
  if not self:_selectable(view, self._cursorNode) then
    local reconciled = self:_nearestSelectable(view, self._cursorNode)
    if reconciled ~= nil then
      self._cursorNode = reconciled
    end
  end
  return consumed
end

-- One fixed tick over the tick's UI events. Clocks advance first: icon
-- sequence ticks and the panel slide step once per tick while open. A
-- valid outside dismiss for a normal context then closes terminally
-- before anything else runs for this tick. A party revision change next
-- reconciles staged menu/prompt state before the armed menu press, an
-- armed swap, the owned prompt, the held-item continuation, or ordinary
-- state handling can run for this tick, and consumes the tick when it
-- invalidates staged state. At most one state consumes an event batch: the batch ends when a
-- transition fires, an intent emits, a message acknowledges, or a
-- terminal result records. A completed controller ignores further input.
-- The logic tick advances once per call while the decorative icon clock
-- advances by the cosmetic step (1 at single rate, fractional at
-- accelerated battle speeds), so icons hold their 1x cadence while
-- presses, swaps, slides, and HP animation keep their full pace.
---@param uiInput table[]
---@param cosmeticStep number? real-time cosmetic pacing, defaulting to single rate
function PartyScreenController:updateFixed(uiInput, cosmeticStep)
  assert(type(uiInput) == "table", "the party input must be an event list")
  if self._closed then
    return
  end
  local step = cosmeticStep
  if step == nil then
    step = 1
  end
  assert(type(step) == "number" and step > 0, "the cosmetic step must be a positive number")
  self._tick = self._tick + 1
  self._cosmeticTick = self._cosmeticTick + step
  local previousRevision = self._reconciledRevision
  local view = self:refreshFacts()
  self:_trackSequences(view)
  self:_advanceSlide()
  do
    local foundDismiss = false
    for _, event in ipairs(uiInput) do
      checkEvent(event)
      if event.type == "dismiss" then
        foundDismiss = true
      end
    end
    if foundDismiss then
      self:_dismiss()
      return
    end
  end
  if view.revision ~= previousRevision and self._swapOp == nil then
    -- Staged menu/prompt state derived from the old revision never
    -- advances against the new one; the reconciled tick ends here so the
    -- same event batch cannot act on the rebuilt state. The active swap
    -- keeps its own frozen-revision commit ownership. The marker trails
    -- the shared facts by design: a wrapper icon query may publish new
    -- facts between ticks without reconciling staged state itself.
    self._reconciledRevision = view.revision
    if self:_reconcileRevision(view) then
      return
    end
  end
  if self._cancelPress ~= nil then
    self:_advanceCancelPress()
    return
  end
  if self._menuInteraction:feedbackActive() then
    local transitionsBefore = self._transitionCount
    self:_advanceMenuPress()
    if self._transitionCount ~= transitionsBefore then
      return
    end
  end
  if self._state == "swapping" then
    self:_advanceSwap()
    return
  end
  if self._state == "item_use_anim" then
    self:_advanceItemUseAnim()
    return
  end
  if self._state == "confirm" then
    self:_stepPrompt(uiInput)
    return
  end
  if self._state == "give_resume" then
    local item = assert(self._pendingItem, "give continuations retain their item")
    local slot = assert(self._cursorNode, "give continuations retain their original slot")
    assert(isSlotNode(slot), "give continuations target a party slot")
    self:_emitIntent({
      kind = "give",
      slot = slot,
      partyRevision = self._observedRevision,
      bagRevision = item.bagRevision,
      item = item.key,
    })
    return
  end
  if self._state == "give_question" then
    self:_openGiveConfirm()
    return
  end
  if self._state == "resume" then
    local originState = "browse"
    if self._context == "item_target" then
      originState = "choosing_item_target"
    end
    self:_parkIntent({ kind = "continue", slot = assert(self._flowSlot) }, {
      state = originState,
      cursorNode = self._cursorNode,
      partyRevision = self._observedRevision,
    })
    return
  end
  for _, event in ipairs(uiInput) do
    if self._closed then
      break
    end
    assert(type(event) == "table" and type(event.type) == "string", "party events need a type")
    local transitionsBefore = self._transitionCount
    if self._menuInteraction:feedbackActive() or self._cancelPress ~= nil then
      -- The armed press owns the tick: further navigation, activation,
      -- cancellation, and pointer presses wait for its single dispatch.
      -- Pointer cancellation still clears a held capture without
      -- duplicating or hurrying the armed entry; membership was already
      -- validated once up front, so every other event simply waits.
      if event.type == "pointer_cancel" then
        self:cancelPointerCapture()
      end
    elseif event.type == "navigate" then
      self:_navigate(event)
    elseif event.type == "confirm" then
      self:_confirm()
    elseif event.type == "cancel" then
      self:_cancel()
    elseif event.type == "dismiss" then
      self:_dismiss()
    elseif event.type == "activate_menu_entry" then
      self:activateMenuEntry(assert(event.index, "menu semantic activation names an entry"))
    elseif event.type == "pointer_down" then
      self:_pointerDown(event)
    elseif event.type == "pointer_move" then
      self:_pointerMove(event)
    elseif event.type == "pointer_up" then
      self:_pointerUp(event)
    elseif event.type == "pointer_cancel" then
      self:cancelPointerCapture()
    elseif event.type == "menu" or event.type == "pointer_scroll" then
      -- A child application's own input policy applies: the synthesized
      -- menu edge and scroll events never drive the party screen.
      -- Membership was already validated once up front, so no trailing
      -- unknown-type branch remains here.
    end
    if self._closed then
      break
    end
    if self._transitionCount ~= transitionsBefore then
      break
    end
  end
end

-- Routes directional input: menu lists follow their generated source
-- neighbors, slot states walk the compiled graph.
---@param event table<string, unknown>
function PartyScreenController:_navigate(event)
  if isMenuState(self._state) then
    assert(self._menu ~= nil, "menu motion needs the open menu")
    self:_moveMenu(assert(event.direction, "navigation needs a direction"))
    return
  end
  if self._state == "browse" or self._state == "choose_swap" or isTargetingState(self._state) then
    self:_move(assert(event.direction, "navigation needs a direction"))
    return
  end
end

-- Interprets an outside pointer-down as a silent terminal close for a
-- normal context, independent of nested menu, target, swap, prompt,
-- message, waiting, or continuation state. Script selection never emits
-- this edge.
function PartyScreenController:_dismiss()
  if self._context == "pick" or self._context == "battle_pick" then
    error("party dismiss is a browse-flow edge; pick context never emits it", 2)
  end
  self._itemUseAnim = nil
  self._tail = nil
  self._levelUpStats = nil
  self._result = { kind = "closed" }
  self:_transition("closing")
end

-- The presentation snapshot: context, state, cursor, open menu, pending
-- swap visuals, animation clocks, and the current immutable view. The
-- view is the retained facts record; callers must not mutate it.
-- Animation numbers are read-only presentation facts: draw never
-- advances them.
---@class PartyScreenController.Status
---@field open boolean
---@field context "browse"|"pick"|"battle_pick"|"item_target"|"give_target"|"give_resume"?
---@field state string?
---@field mode "browse"|"pick"|"item_target"|"give_target"|"give_resume"?
---@field action string?
---@field cursorNode integer|"cancel"?
---@field menuIndex integer?
---@field menu PartyScreenController.MenuEntry[]?
---@field menuSlot integer?
---@field menuPress { index: integer, phase: "armed"|"pressed"|"selected" }? the armed press gate presentation
---@field cancelPress { phase: "armed"|"pressed"|"selected" }? the armed root footer press presentation
---@field message string|{ templateKey: string, displayName: string?, itemNames: string[]?, quantities: integer[]?, moveNames: string[]? }?
---@field messagePage integer the printer page of `message` on screen, from 1
---@field levelUpStats { page: "gains"|"totals", before: table<string, integer>, after: table<string, integer> }? the open level-up stats window
---@field switchSelect { source: integer, candidate: integer|"cancel" }? the locked switch source and current candidate
---@field prompt table<string, unknown>?
---@field swap table<string, unknown>?
---@field anim table<string, unknown>? tick, per-slot icon sequences and sequence-local ticks, panel slide
---@field view PartyScreenController.View?
---@field cancellable boolean?
---@field layout PartyScreenLayoutResolved? resolved layout injected by the application state for hit testing and rendering
---@field preparationState "pending"|"ready"|"failed"? icon preparation attached by the party application state, never the controller
---@field preparationError string? visible preparation failure attached by the party application state
---@return PartyScreenController.Status
function PartyScreenController:status()
  if self._closed then
    return { open = false }
  end
  local swapStatus
  if self._swapOp ~= nil then
    local op = assert(self._swapOp, "swap status reads an armed operation")
    assert(op.source >= 0 and op.source < 6 and op.destination >= 0 and op.destination < 6, "swap slots stay in 0..5")
    local xOffset = op.xOffset
    assert(xOffset % 1 == 0 and xOffset >= 0 and xOffset <= SWAP_MAX_OFFSET, "swap offsets stay within full exit")
    local exchanged = op.exchanged
    local offsets = {}
    local directions = {}
    for _, slot0 in ipairs({ op.source, op.destination }) do
      local direction = (slot0 % 2 == 0) and -1 or 1
      local pixelOffset = direction * xOffset * SWAP_PIXEL_STEP
      directions[slot0] = direction
      offsets[slot0] = pixelOffset
    end
    swapStatus = {
      source = op.source,
      destination = op.destination,
      xOffset = xOffset,
      offsets = offsets,
      directions = directions,
      exchanged = exchanged,
    }
  end
  local sequences = {}
  local sequenceTicks = {}
  -- Decorative icon clocks ride the cosmetic tick: the exposed values
  -- stay integral for the renderer while the fractional remainder is
  -- preserved internally, so accelerated battles hold the 1x cadence
  -- without inconsistent rounding. Sequence restarts still align with
  -- the observed HP/status change.
  local cosmeticTick = math.floor(self._cosmeticTick)
  for slot0 = 0, 5 do
    local sequence = self._seq[slot0 + 1] or 1
    if swapStatus ~= nil and (slot0 == swapStatus.source or slot0 == swapStatus.destination) then
      sequence = 0
    end
    sequences[slot0 + 1] = sequence
    local base = self._seqBase[slot0 + 1]
    if base == nil then
      base = self._cosmeticTick
    end
    sequenceTicks[slot0 + 1] = math.floor(self._cosmeticTick - base)
  end
  local menuPress
  if self._menuInteraction:feedbackActive() then
    local sample = assert(self._menuInteraction:sampleFeedback(self._tick), "an armed press owns its feedback sequence")
    local payload = assert(sample.payload, "an armed press owns its payload") --[[@as { index: integer }]]
    menuPress = {
      index = payload.index,
      phase = assert(sample.phase, "an armed press stays inside its schedule") --[[@as "armed"|"pressed"|"selected"]],
    }
  end
  local cancelPress
  if self._cancelPress ~= nil then
    local timer = self._cancelPress.timer
    local phase = "selected"
    if timer == 0 then
      if self._cancelPress.restart then
        phase = "pressed"
      else
        phase = "armed"
      end
    elseif timer <= 2 then
      phase = "pressed"
    end
    cancelPress = {
      phase = phase,
    }
  end
  local switchSelect
  if self._state == "choose_swap" and self._swapSource ~= nil then
    switchSelect = { source = self._swapSource, candidate = self._cursorNode }
  end
  local view = self._view
  local anim = self._itemUseAnim
  if anim ~= nil then
    -- Retail HP restoration draws the in-flight bar from the animating
    -- copy: completed slots show their target, the active slot shows its
    -- current step, and later slots still show their entry HP.
    local overridden = { revision = view.revision, slots = {} }
    for index, record in ipairs(view.slots) do
      overridden.slots[index] = record
    end
    for position, step in ipairs(anim.slots) do
      local record = view.slots[step.slot + 1]
      if type(record) == "table" then
        local shown = step.from
        if position < anim.index then
          shown = step.to
        elseif position == anim.index then
          shown = step.current
        end
        local copy = {}
        for key, value in pairs(record) do
          copy[key] = value
        end
        copy.currentHp = shown
        overridden.slots[step.slot + 1] = copy
      end
    end
    view = overridden
  end
  return {
    open = true,
    context = self._context,
    state = self._state,
    mode = self._context,
    action = self._state,
    cursorNode = self._cursorNode,
    menuIndex = self._menuIndex,
    menu = self._menu,
    menuSlot = self._menuSlot,
    menuPress = menuPress,
    cancelPress = cancelPress,
    message = self._message,
    messagePage = self._messagePage,
    levelUpStats = self._levelUpStats,
    switchSelect = switchSelect,
    prompt = self._prompt and self._prompt:status() or nil,
    swap = swapStatus,
    anim = {
      tick = cosmeticTick,
      sequences = sequences,
      sequenceTicks = sequenceTicks,
      panelSlide = self._panelSlide,
    },
    view = view,
    cancellable = self._cancellable,
  }
end

-- The one-shot intent contract: nil until an entry emits, then exactly
-- one value-only record for the flow to complete.
---@return table<string, unknown>?
function PartyScreenController:takeIntent()
  local intent = self._intent
  self._intent = nil
  return intent
end

-- Resolves the pending intent from the flow. The presentation-only no-op
-- returns to the originating state with no message, mutation, or new
-- intent; a feedback outcome with HP deltas animates the health bar 1 HP
-- per tick with the recovery sound (retail party_menu_items.c HPRestore
-- and Softboiled HP-transfer steps) before showing its message; a
-- sounded outcome without HP motion plays the recovery effect before its
-- message; a text outcome shows its text over the originating state, a
-- template-descriptor outcome shows the generated template over browse
-- for menu actions and over the preserved target pick for bag item_use,
-- and any other outcome returns silently. Outcomes for another state are
-- a programming error.
---@param outcome table<string, unknown>
function PartyScreenController:completeAction(outcome)
  assert(type(outcome) == "table", "action completion carries an outcome")
  assert(self._state == "waiting_action", "action completion resolves a pending intent")
  assert(self._intent == nil, "the flow takes the intent before completing it")
  local origin = assert(self._origin, "waiting remembers its origin")
  local refreshed = self:_refresh()
  self._reconciledRevision = refreshed.revision
  self._origin = nil
  if self._capsuleSlot ~= nil then
    local careSlot = self._capsuleSlot
    self._capsuleSlot = nil
    assert(outcome.kind == "changed", "the capsule confirmation reports its canonical change")
    self:_clearCareMenu()
    self._result = { kind = "selected", slot = careSlot, action = 0 }
    self:_transition("closing")
    return
  end
  self:_armTail(outcome, origin)
  if self._giveDisposition ~= nil then
    self._cursorNode = self:_reconciledCursor(self._view, origin.cursorNode)
    if type(outcome.disposition) == "string" then
      assert(outcome.disposition == self._giveDisposition, "held-item completion preserves its caller")
    end
    if outcome.kind == "needs_confirmation" then
      assert(type(outcome.message) == "table", "replacement questions carry generated message data")
      self:_askMessage(outcome.message, { kind = "give" })
      return
    end
    if type(outcome.message) == "table" then
      self:_showMessage(outcome.message, "give_result")
      return
    end
    self:_finishGive()
    return
  end
  if outcome.kind == "no_op" then
    self:_restoreOrigin(origin)
    return
  end
  -- Retail item-use effects (party_menu_items.c StatusHealEtc, HPRestore,
  -- SacredAsh, SelectMove success, and party_menu.c Softboiled transfer):
  -- HP deltas animate 1 HP per frame with the recovery sound, other
  -- sounded uses play the effect before their message, silent uses show
  -- their message directly. The flow owns the retail sound policy via
  -- outcome.sound; the controller owns playback and bar motion.
  local feedback = outcome.feedback
  if type(feedback) == "table" then
    local slots = feedback.slots
    if type(slots) == "table" then
      local animSlots = {}
      for _, entry in ipairs(slots) do
        if type(entry) == "table" then
          local hpBefore = entry.hpBefore
          local hpAfter = entry.hpAfter
          local slot = entry.slot
          if type(hpBefore) == "number" and type(hpAfter) == "number" and hpBefore ~= hpAfter then
            local target = slot
            if target == nil then
              target = origin.cursorNode
            end
            if type(target) == "number" then
              animSlots[#animSlots + 1] = { slot = target, from = hpBefore, to = hpAfter, current = hpBefore }
            end
          end
        end
      end
      if #animSlots > 0 then
        self._cursorNode = self:_reconciledCursor(self._view, origin.cursorNode)
        if type(outcome.sound) == "string" and outcome.sound ~= "" then
          -- The transfer donor was already sounded at target selection
          -- (choose_hp_target plays RECOVERY_SOUND); its completion anim
          -- starts silent and sounds before the recipient leg. Every other
          -- HP anim sounds at its start like retail HPRestore/SacredAsh.
          local silentStart = #animSlots == 2 and animSlots[1].from > animSlots[1].to
          if not silentStart then
            self:_requestRecoverySound()
          end
        end
        local message = outcome.message
        if message == nil then
          message = outcome.text
        end
        local slotMessages = nil
        if type(outcome.slotMessages) == "table" then
          slotMessages = {}
          for _, entry in ipairs(outcome.slotMessages) do
            if type(entry) == "table" and type(entry.slot) == "number" then
              slotMessages[entry.slot] = assert(entry.message, "a per-slot message carries its text")
            end
          end
        end
        self._cursorNode = animSlots[1].slot
        self._itemUseAnim = {
          slots = animSlots,
          index = 1,
          message = message,
          slotMessages = slotMessages,
          shown = {},
          origin = origin,
        }
        self:_transition("item_use_anim")
        return
      end
    end
  end
  if type(outcome.sound) == "string" and outcome.sound ~= "" then
    self:_requestRecoverySound()
  end
  if type(outcome.message) == "table" then
    -- Menu actions (take/give confirmations from context submenus) show
    -- their result over browse like retail Take (list_items.c returns to
    -- state 1); target selections (bag item_use from choosing_item_target)
    -- preserve the pick so another mon can follow without re-entering.
    if origin.state == "choosing_item_target" or self._tail ~= nil then
      self._origin = origin
      self._cursorNode = self:_reconciledCursor(self._view, origin.cursorNode)
      self:_showMessage(outcome.message, origin.state)
      return
    end
    self._cursorNode = origin.cursorNode
    self:_showMessage(outcome.message, "browse")
    return
  end
  if type(outcome.text) == "string" and outcome.text ~= "" then
    self._origin = origin
    self._cursorNode = origin.cursorNode
    self:_showMessage(outcome.text, origin.state)
    return
  end
  self:_endOutcome(origin)
end

-- Records the dialogue the outcome continues after its HP animation and
-- message: levelUpStats (before/after stat records), question (a message
-- descriptor answered yes/no), or continues (re-park for the flow).
---@param outcome table<string, unknown>
---@param origin PartyScreenController.Origin
function PartyScreenController:_armTail(outcome, origin)
  self._tail = nil
  self._flowSlot = nil
  local stats = outcome.levelUpStats
  if stats == nil and outcome.question == nil and outcome.continues ~= true then
    return
  end
  if stats ~= nil then
    assert(type(stats) == "table", "level-up stats carry before and after records")
    for _, record in ipairs({ stats.before, stats.after }) do
      assert(type(record) == "table", "level-up stats carry before and after records")
      for _, row in ipairs(PartyScreenTheme.LEVEL_UP_STAT_ROWS) do
        assert(type(record[row.key]) == "number", "level-up stat records carry every stat")
      end
    end
  end
  if outcome.question ~= nil then
    assert(type(outcome.question) == "table", "questions carry generated message data")
    checkMessage(outcome.question)
  end
  local slot = outcome.slot
  if slot == nil then
    slot = origin.menuSlot or origin.cursorNode
  end
  assert(type(slot) == "number", "a continued outcome addresses a party slot")
  self._flowSlot = slot
  self._tail = {
    levelUpStats = stats,
    question = outcome.question,
    continues = outcome.continues == true,
  }
end

-- Ends an outcome's presentation: the level-up stats window opens first,
-- then a question opens the owned prompt over its message, then a
-- continuation re-parks for the flow; with nothing left the origin
-- restores.
---@param origin PartyScreenController.Origin
function PartyScreenController:_endOutcome(origin)
  local tail = self._tail
  if tail == nil then
    self:_restoreOrigin(origin)
    return
  end
  self._origin = origin
  if tail.levelUpStats ~= nil then
    self._levelUpStats = { page = "gains", before = tail.levelUpStats.before, after = tail.levelUpStats.after }
    tail.levelUpStats = nil
    self:_transition("level_up_stats")
    return
  end
  self._tail = nil
  self._cursorNode = self:_reconciledCursor(self._view, origin.cursorNode)
  if tail.question ~= nil then
    self:_askMessage(tail.question, { kind = "answer", returnState = origin.state })
    return
  end
  if tail.continues then
    self:_parkIntent({ kind = "continue", slot = assert(self._flowSlot) }, origin)
    return
  end
  self._origin = nil
  self:_restoreOrigin(origin)
end

-- Advances the level-up stats window: the gains page shows the per-stat
-- increases, A/B or any new touch swaps in the new totals, and the next
-- one closes the window; both advances play the select sound
-- (party_menu_items.c LevelUpLearnMovesLoop states 1 and 2).
function PartyScreenController:_advanceLevelUpStats()
  local stats = assert(self._levelUpStats, "the stats window is open")
  self:_requestSelectSound()
  if stats.page == "gains" then
    stats.page = "totals"
    self:_transition("level_up_stats")
    return
  end
  self._levelUpStats = nil
  self._message = nil
  self:_endOutcome(assert(self._origin, "the stats window remembers its origin"))
end

-- Publishes the owned question's answer for the flow to resolve.
---@param choice "yes"|"no"
function PartyScreenController:_answerQuestion(choice)
  self:_parkIntent(
    { kind = "answer", slot = assert(self._flowSlot), choice = choice },
    assert(self._origin, "the question remembers its origin")
  )
end

-- Restores the pre-intent cursor and menu position after an outcome;
-- target selection resumes in place.
---@param origin PartyScreenController.Origin
function PartyScreenController:_restoreOrigin(origin)
  local view = self._view
  self._cursorNode = self:_reconciledCursor(view, origin.cursorNode)
  if view.revision ~= origin.partyRevision then
    self._menu = nil
    self._menuIndex = nil
    self._menuSlot = nil
    self._originSlot = nil
    self._donorSlot = nil
    self._donorMoveSlot = nil
    self:_transition("browse")
    return
  end
  if origin.state == "choosing_item_target" then
    self:_transition(origin.state)
    return
  end
  if origin.state == "context" or origin.state == "item_context" or origin.state == "mail_context" then
    local slot = origin.menuSlot
    local record = slot ~= nil and view.slots[slot + 1] or nil
    if record ~= nil and record.occupied then
      local menu
      if origin.state == "context" then
        menu = self:_menuFor(record)
      else
        menu = self:_submenuFor(origin.state == "mail_context" and "mail" or "item", record)
      end
      if #menu > 0 then
        local kind = origin.state == "context" and "topLevel" or "subcontext"
        local layout = assert(self._layout(), "the party layout is required for menu geometry")
        local lookup = assert(layout.menuLayout, "the party layout carries generated menu records")
        lookup(kind, #menu)
        self._menu = menu
        self._menuSlot = slot
        self._originSlot = slot
        self._menuIndex = math.min(origin.menuIndex or 1, #menu)
        self:_transition(origin.state)
        return
      end
    end
  end
  self._menu = nil
  self._menuIndex = nil
  self._menuSlot = nil
  self._originSlot = nil
  self._donorSlot = nil
  self._donorMoveSlot = nil
  self:_transition("browse")
end

-- The one-shot result contract: nil until a terminal event, then exactly
-- one semantic record.
---@return { kind: "closed"|"selected"|"cancelled"|"give_complete", slot?: integer }?
function PartyScreenController:takeResult()
  local result = self._result
  self._result = nil
  if result ~= nil and result.kind ~= "give_complete" then
    self:_transition("closed")
  end
  return result
end

-- Idempotent release of the logical lifetime: a pending result is
-- discarded and no completion is reported after disposal.
function PartyScreenController:dispose()
  self._result = nil
  self:_transition("closed")
end

-- A press held across a layout change must not activate a different
-- post-layout target, so placement changes cancel the pointer capture and
-- advance the epoch past any in-flight press.
function PartyScreenController:cancelPointerCapture()
  self._pressId = nil
  self._pressCapture = nil
  self._pressEpoch = nil
  -- Capture only: an armed menu press (and its feedback) is a separate
  -- fact a mere pointer cancellation never hurries or cancels.
  self._menuInteraction:invalidate()
  self._epoch = self._epoch + 1
end

return PartyScreenController
