-- The native party-screen controller: named browse/pick/item_target and
-- give_target contexts over an injected immutable view, injected swap port,
-- injected action policy, and revision reconciliation. Pointer input shares
-- the keyboard/gamepad confirm path with epoch-guarded captures; results
-- are one-shot semantic records with no source sentinels.

local Assert = require("tests.support.Assert")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local PartyPresentationFixture = require("tests.support.PartyPresentationFixture")
local PartyScreenController = require("libs.hgss.src.ui.PartyScreenController")
local PartyScreenLayout = require("libs.hgss.src.ui.PartyScreenLayout")
local PartyMenuSurface = require("libs.hgss.src.ui.PartyMenuSurface")
local PartyItemEffects = require("libs.hgss.src.mons.PartyItemEffects")

local T = {}

local function slots(count, eligible)
  local out = {}
  for slot0 = 0, 5 do
    local occupied = slot0 < count
    out[slot0 + 1] = {
      slot = slot0,
      occupied = occupied,
      eligible = occupied and (eligible == nil or eligible[slot0 + 1] ~= false),
      displayName = occupied and ("MON" .. slot0) or nil,
      level = 5,
      gender = "male",
      status = "ok",
      currentHp = 20,
      maxHp = 20,
    }
  end
  return out
end

local NEIGHBORS = {
  [0] = { down = 1 },
  [1] = { up = 0, down = 2 },
  [2] = { up = 1, down = 3 },
  [3] = { up = 2, down = 4 },
  [4] = { up = 3, down = 5 },
  [5] = { up = 4, down = "cancel" },
  cancel = { up = 5 },
}

local function fakeLayout(hitTarget)
  local generated = PartyScreenLayout.resolve({ manifest = PartyPresentationFixture.manifest(), cancellable = true })
  return {
    neighbors = NEIGHBORS,
    hitTest = function(_, _)
      return hitTarget
    end,
    menuLayout = generated.menuLayout,
    promptAnchor = generated.promptAnchor,
    messagePages = generated.messagePages,
  }
end

-- The shared fixture manifest carries generated menu geometry and frames
-- but no ink treatments; the menu surface needs them, so the helper
-- manifest supplies the same synthetic roles the surface tests use.
local function menuSurfaceManifest()
  local manifest = PartyPresentationFixture.manifest()
  local contextMenu = assert(manifest.contextMenu, "the fixture manifest carries context menus") --[[@as table<string, unknown>]]
  if contextMenu["textRoles"] == nil then
    local function role(background)
      return {
        foreground = { r = 250, g = 250, b = 250 },
        shadow = { r = 80, g = 80, b = 80 },
        background = background,
      }
    end
    contextMenu["textRoles"] = {
      command = { raised = role({ r = 64, g = 64, b = 64 }), depressed = role({ r = 16, g = 16, b = 16 }) },
      field = { raised = role({ r = 80, g = 72, b = 64 }), depressed = role({ r = 24, g = 24, b = 24 }) },
      cancel = { raised = role({ r = 96, g = 88, b = 80 }), depressed = role({ r = 32, g = 32, b = 32 }) },
    }
  end
  return manifest
end

-- Mirrors host publication for the fake layouts: while a menu is open the
-- layout handed to the controller carries the surface resolved from the
-- controller status, exactly as the canonical plan content does in
-- production, and the resolved candidate is published into the same
-- explicitly injected interaction the controller was composed with. A
-- surface a test published itself is never overwritten.
local function surfaceOps(plan)
  local MenuSurface = require("libs.ui.src.MenuSurface")
  local ops = {}
  MenuSurface.draw(plan, {
    fill = function(op)
      ops[#ops + 1] = op
    end,
    image = function(op)
      ops[#ops + 1] = op
    end,
    text = function(op)
      ops[#ops + 1] = op
    end,
  })
  return ops
end

local function surfaceTarget(plan, id)
  local MenuSurface = require("libs.ui.src.MenuSurface")
  for _, target in ipairs(MenuSurface.targets(plan)) do
    if target.id == id then
      return target
    end
  end
  return nil
end

local function attachMenuSurface(holder, layout)
  local controller = holder.controller
  if controller == nil then
    return layout
  end
  local shown = controller:status()
  local record = layout --[[@as table<string, unknown>]]
  if shown.state ~= "context" and shown.state ~= "item_context" and shown.state ~= "mail_context" then
    if record["menuSurface"] == holder.attached then
      record["menuSurface"] = nil
      holder.attached = nil
      holder.interaction:publish(nil)
    end
    return layout
  end
  if record["menuSurface"] ~= nil and record["menuSurface"] ~= holder.attached then
    return layout
  end
  local surface = PartyMenuSurface.resolve(PartyMenuSurface.prepare(menuSurfaceManifest()), {
    kind = shown.state == "context" and "topLevel" or "subcontext",
    entries = shown.menu,
    focused = shown.menuIndex,
    pressed = shown.menuPress,
    slot = shown.menuSlot,
    revision = shown.view.revision,
  })
  record["menuSurface"] = surface
  holder.attached = surface
  holder.interaction:publish(surface)
  return layout
end

local function layoutGetter(holder, opts, fallback)
  return function()
    return attachMenuSurface(holder, opts.layout or fallback())
  end
end

local function nativePartyLayout()
  local panels = {}
  for slot0 = 0, 5 do
    panels[slot0 + 1] = {
      origin = { x = (slot0 % 2) * 128, y = math.floor(slot0 / 2) * 48 },
      size = { width = 128, height = 48 },
    }
  end
  local function box(up, down, leftNeighbor, rightNeighbor)
    return {
      up = up,
      down = down,
      leftNeighbor = leftNeighbor,
      rightNeighbor = rightNeighbor,
      left = 0,
      top = 0,
      width = 0,
      height = 0,
    }
  end
  local function touch(top, bottom, left, right)
    return { top = top, bottom = bottom, left = left, right = right }
  end
  return PartyScreenLayout.resolve({
    manifest = {
      panels = panels,
      windows = {
        context = { x = 152, y = 120, width = 96, height = 64 },
        prompt = { x = 200, y = 80 },
      },
      navigation = {
        dpad = {
          default = {
            box(7, 2, 7, 1),
            box(7, 3, 0, 2),
            box(0, 4, 1, 3),
            box(1, 5, 2, 4),
            box(2, 7, 3, 5),
            box(3, 7, 4, 7),
            box(0, 0, 0, 0),
            box(5, 1, 5, 0),
          },
        },
      },
      hitboxes = {
        touch = {
          default = {
            touch(0, 48, 0, 128),
            touch(8, 56, 128, 0),
            touch(48, 96, 0, 128),
            touch(56, 104, 128, 0),
            touch(96, 144, 0, 128),
            touch(104, 152, 128, 0),
            touch(152, 192, 200, 0),
          },
        },
      },
    },
    cancellable = true,
  })
end

local function silentPolicy()
  return {
    menuFor = function(_, _)
      return {
        { kind = "summary", label = "SUMMARY" },
        { kind = "switch", label = "SWITCH" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    submenuFor = function(_, _)
      return {
        { kind = "quit", label = "QUIT" },
      }
    end,
    evaluateTarget = function(_, _)
      return { compatible = true }
    end,
  }
end

---@param opts table?
---@return table controller, table calls, table model
local function newController(opts)
  opts = opts or {}
  local calls = { swaps = {} }
  local revision = opts.revision or 3
  local current = opts.slots or slots(2)
  local interaction = MenuInteraction.new()
  local holder = { interaction = interaction }
  local controller = PartyScreenController.new({
    context = opts.context or "browse",
    initialFocus = opts.initialSlot,
    allowCancel = opts.allowCancel,
    menuInteraction = interaction,
    model = {
      refresh = function()
        return { revision = revision, slots = current }
      end,
    },
    layout = layoutGetter(holder, opts, function()
      return fakeLayout(opts.hitTarget)
    end),
    swap = {
      partyRevision = function()
        return revision
      end,
      swapPartyMons = function(a, b)
        calls.swaps[#calls.swaps + 1] = { a, b }
        revision = revision + 1
      end,
    },
    actionPolicy = silentPolicy(),
    promptShape = {
      width = 48,
      height = 32,
      yes = { normal = {}, selected = {} },
      no = { normal = {}, selected = {} },
    },
    effect = opts.effect,
  })
  holder.controller = controller
  return controller,
    calls,
    {
      setSlots = function(nextSlots, nextRevision)
        current = nextSlots
        if nextRevision ~= nil then
          revision = nextRevision
        else
          revision = revision + 1
        end
      end,
    }
end

local function status(controller)
  return controller:status()
end

-- Clears recorded setup effects where a later contract intentionally
-- measures only the sounds from its own stimulus onward.
---@param sounds string[]
local function drainSounds(sounds)
  for index = 1, #sounds do
    sounds[index] = nil
  end
end

function T.browse_navigation_skips_empty_slots()
  local controller = newController({ slots = slots(2) })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(status(controller).cursorNode, 1)
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(status(controller).cursorNode, "cancel", "navigation falls past empty slots to cancel")
  controller:updateFixed({ { type = "confirm" } })
  Assert.isNil(controller:takeResult(), "touch arms the footer instead of closing at once")
  for _ = 1, 4 do
    controller:updateFixed({})
    Assert.isNil(controller:takeResult(), "the footer press withholds close until its final tick")
  end
  controller:updateFixed({})
  Assert.equal(controller:takeResult().kind, "closed")
end

function T.browse_cancel_exits_in_every_direction_with_a_sparse_party()
  local cases = {
    { direction = "up", expected = 0 },
    { direction = "down", expected = 1 },
    { direction = "left", expected = 1 },
    { direction = "right", expected = 0 },
  }
  for _, case in ipairs(cases) do
    local controller = newController({ slots = slots(2), layout = nativePartyLayout() })
    controller:updateFixed({ { type = "navigate", direction = "down" } })
    Assert.equal(status(controller).cursorNode, "cancel", "the sparse party reaches Cancel")
    controller:updateFixed({ { type = "navigate", direction = case.direction } })
    Assert.equal(
      status(controller).cursorNode,
      case.expected,
      case.direction .. " from Cancel reaches an occupied slot"
    )
  end
end

function T.browse_revision_change_reconciles_the_cursor()
  local controller, _, model = newController({ slots = slots(2) })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(status(controller).cursorNode, 1)
  model.setSlots(slots(1))
  controller:updateFixed({})
  Assert.equal(status(controller).cursorNode, 0, "a vanished cursor reconciles to the nearest valid slot")
end

function T.browse_pointer_shares_the_confirm_path()
  local controller = newController({ hitTarget = { kind = "slot", slot = 1 } })
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = 1, y = 1 } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "p", x = 1, y = 1 } })
  Assert.equal(status(controller).state, "context")
  Assert.equal(status(controller).cursorNode, 1)
end

function T.browse_pointer_cancel_closes()
  local controller = newController({ hitTarget = { kind = "cancel" } })
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = 1, y = 1 } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "p", x = 1, y = 1 } })
  Assert.isNil(controller:takeResult(), "touch arms the footer instead of closing at once")
  local armed = assert(status(controller).cancelPress, "touch publishes the footer press")
  Assert.equal(armed.phase, "pressed", "touch restarts the footer from its base state")
  for _ = 1, 4 do
    controller:updateFixed({})
    Assert.isNil(controller:takeResult(), "the footer press withholds close until its final tick")
  end
  controller:updateFixed({})
  Assert.equal(controller:takeResult().kind, "closed")
  Assert.isNil(controller:takeResult(), "the close reports exactly once")
end

function T.browse_pointer_cancel_clears_the_capture_without_changing_selection()
  local controller = newController({ hitTarget = { kind = "slot", slot = 1 } })
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = 1, y = 1 } })
  controller:updateFixed({
    { type = "pointer_cancel" },
    { type = "pointer_up", pointerId = "p", x = 1, y = 1 },
  })
  Assert.isNil(controller:takeResult(), "a cancelled press never activates")
  Assert.isTrue(status(controller).open)
  Assert.equal(status(controller).cursorNode, 0, "cancellation changes no selection")
  Assert.equal(status(controller).state, "browse", "cancellation changes no state")
end

function T.browse_dragged_pointer_commits_nothing()
  local controller = newController({ hitTarget = { kind = "cancel" } })
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = 1, y = 1 } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "p", x = 9, y = 9, dragged = true } })
  Assert.isNil(controller:takeResult(), "a drag never activates its release target")
  Assert.isTrue(status(controller).open)
end

function T.pick_confirm_returns_the_semantic_slot()
  local controller = newController({ context = "pick", slots = slots(3, { true, false, true }) })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(status(controller).cursorNode, 2, "navigation skips the ineligible slot")
  controller:updateFixed({ { type = "confirm" } })
  local result = controller:takeResult()
  Assert.deepEqual(result, { kind = "selected", slot = 2 }, "selection carries no source sentinel")
end

function T.pick_rejects_ineligible_and_empty_slots()
  local controller = newController({ context = "pick", slots = slots(3, { true, false, true }) })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(status(controller).cursorNode, 2, "directional input skips ineligible slots")
  controller:updateFixed({
    { type = "navigate", direction = "down" },
    { type = "navigate", direction = "down" },
    { type = "navigate", direction = "down" },
    { type = "navigate", direction = "down" },
  })
  Assert.equal(status(controller).cursorNode, "cancel", "empty slots never become selectable")
  controller:updateFixed({ { type = "navigate", direction = "up" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(controller:takeResult(), { kind = "selected", slot = 2 })
end

function T.pick_cancel_returns_cancelled_when_allowed()
  local controller = newController({ context = "pick", allowCancel = true })
  controller:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(controller:takeResult(), { kind = "cancelled" })
end

function T.pick_cancel_is_inert_when_forbidden()
  local controller = newController({ context = "pick", allowCancel = false })
  controller:updateFixed({ { type = "cancel" } })
  Assert.isNil(controller:takeResult(), "a forbidden cancel completes nothing")
  Assert.isTrue(status(controller).open)
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(controller:takeResult(), { kind = "selected", slot = 0 })
end

function T.completed_controller_ignores_further_input()
  local controller = newController({ context = "pick" })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" }, { type = "cancel" } })
  Assert.deepEqual(controller:takeResult(), { kind = "selected", slot = 0 })
end

function T.cancelled_pointer_capture_never_activates()
  local controller = newController({ hitTarget = { kind = "cancel" } })
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = 1, y = 1 } })
  controller:cancelPointerCapture()
  controller:updateFixed({ { type = "pointer_up", pointerId = "p", x = 1, y = 1 } })
  Assert.isNil(controller:takeResult(), "a capture lost to a layout change activates nothing")
  Assert.isTrue(status(controller).open)
end

function T.browse_dismiss_from_menu_states_closes_immediately()
  local controller = newController()
  controller:updateFixed({ { type = "dismiss" } })
  local result = controller:takeResult()
  Assert.equal(result.kind, "closed", "dismiss closes the party without unwinding")
  Assert.isNil(result.slot, "an outside close carries no slot")
  Assert.isFalse(status(controller).open, "the party is closed")
end

function T.browse_dismiss_from_context_closes_without_activating()
  local controller, calls = newController()
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(status(controller).state, "context", "setup opens the context menu")
  controller:updateFixed({ { type = "dismiss" } })
  Assert.equal(controller:takeResult().kind, "closed", "dismiss closes instead of activating")
  Assert.isFalse(status(controller).open, "the party is closed")
  Assert.equal(#calls.swaps, 0, "dismiss never swaps")
end

function T.browse_dismiss_ends_the_batch_so_later_events_cannot_overwrite_the_close()
  local controller = newController()
  controller:updateFixed({ { type = "dismiss" }, { type = "confirm" } })
  Assert.equal(controller:takeResult().kind, "closed", "only the terminal close survives the batch")
  Assert.isNil(controller:takeResult(), "the close result is delivered exactly once")
end

function T.pick_dismiss_is_a_programming_error()
  local controller = newController({ context = "pick" })
  local err = Assert.throws(function()
    controller:updateFixed({ { type = "dismiss" } })
  end, "no current producer dismisses script selection")
  Assert.isTrue(
    tostring(err):find("pick", 1, true) ~= nil,
    "the failure must name pick context, not a generic unknown event: " .. tostring(err)
  )
end

-- Native source-shaped contract: named contexts, source-ordered context
-- menus, value-only intents with waiting_action/completeAction, the
-- 35-stage delayed swap commit, epoch-guarded pointer captures, and
-- deterministic animation clocks. These scenarios fail against the mock
-- controller, which knows only view/select modes, immediate swaps, and
-- two hardcoded actions.

local function nativeSlotFacts(slot0, overrides)
  local facts = {
    slot = slot0,
    occupied = true,
    eligible = true,
    displayName = "MON" .. slot0,
    level = 5,
    gender = "male",
    status = "ok",
    currentHp = 20,
    maxHp = 20,
    isEgg = false,
    heldItem = "NONE",
    capsule = nil,
    moves = {},
    shinyLeaves = 0,
  }
  for key, value in pairs(overrides or {}) do
    facts[key] = value
  end
  return facts
end

local function nativeView(specs)
  local records = {}
  for slot0 = 0, 5 do
    local record = { slot = slot0, occupied = false, eligible = false }
    local spec = specs ~= nil and specs[slot0 + 1] or nil
    if spec ~= nil then
      record = nativeSlotFacts(slot0, spec)
    elseif slot0 < 2 then
      record = nativeSlotFacts(slot0)
    end
    records[slot0 + 1] = record
  end
  return records
end

local function nativeNeighbors()
  return {
    [0] = { down = 1, right = 1 },
    [1] = { up = 0, down = 2, left = 0 },
    [2] = { up = 1, down = 3 },
    [3] = { up = 2, down = 4 },
    [4] = { up = 3, down = 5 },
    [5] = { up = 4, down = "cancel" },
    cancel = { up = 5 },
  }
end

local function nativeLayout(hitTarget, menuCount)
  local generated = PartyScreenLayout.resolve({ manifest = PartyPresentationFixture.manifest(), cancellable = true })
  return {
    neighbors = nativeNeighbors(),
    hitTest = function(_, _)
      return hitTarget
    end,
    menuLayout = generated.menuLayout,
    promptAnchor = generated.promptAnchor,
    messagePages = generated.messagePages,
    _menuCount = menuCount,
  }
end

-- A complete explicit action provider double: the full source menu order
-- (summary, switch, item-or-mail, quit, then field moves in move-slot
-- order; eggs get summary, switch, quit), take drives through the
-- yes/no confirm, incompatible targets explain instead of committing.
local function nativePolicy()
  local function menuFor(facts, _)
    if facts.isEgg then
      return {
        { kind = "summary", label = "SUMMARY" },
        { kind = "switch", label = "SWITCH" },
        { kind = "quit", label = "QUIT" },
      }
    end
    local entries = {
      { kind = "summary", label = "SUMMARY" },
      { kind = "switch", label = "SWITCH" },
    }
    if facts.mail == true then
      entries[#entries + 1] = { kind = "mail", label = "MAIL" }
    elseif not facts.isEgg then
      entries[#entries + 1] = { kind = "item", label = "ITEM" }
    end
    entries[#entries + 1] = { kind = "quit", label = "QUIT" }
    for moveSlot, move in ipairs(facts.moves or {}) do
      entries[#entries + 1] = { kind = "field_move", label = move.key, move = move.key, moveSlot = moveSlot - 1 }
    end
    return entries
  end
  local function submenuFor(facts, menuKind)
    if menuKind == "mail" then
      return {
        { kind = "read_mail", label = "READ" },
        { kind = "take_mail", label = "TAKE", confirm = true },
        { kind = "quit", label = "QUIT" },
      }
    end
    if facts.heldItem ~= nil and facts.heldItem ~= "NONE" then
      return {
        { kind = "take", label = "TAKE", confirm = true },
        { kind = "quit", label = "QUIT" },
      }
    end
    return {
      { kind = "give", label = "GIVE" },
      { kind = "quit", label = "QUIT" },
    }
  end
  local function evaluateTarget(facts, contextName)
    if contextName == "item_target" and facts.isEgg then
      return { compatible = false, note = "NO ENTRY" }
    end
    return { compatible = true }
  end
  return { menuFor = menuFor, submenuFor = submenuFor, evaluateTarget = evaluateTarget }
end

local function nativePromptShape()
  return {
    width = 48,
    height = 32,
    yes = { normal = {}, selected = {} },
    no = { normal = {}, selected = {} },
  }
end

---@param opts table?
---@return table controller, table calls, table control
local function nativeController(opts)
  opts = opts or {}
  local calls = { swaps = {} }
  local revision = opts.revision or 11
  local specs = opts.specs
  local interaction = MenuInteraction.new()
  local holder = { interaction = interaction }
  local controller = PartyScreenController.new({
    context = opts.context or "browse",
    menuInteraction = interaction,
    model = {
      refresh = function()
        return { revision = revision, slots = nativeView(specs) }
      end,
    },
    layout = layoutGetter(holder, opts, function()
      return nativeLayout(opts.hitTarget)
    end),
    swap = {
      partyRevision = function()
        return revision
      end,
      swapPartyMons = function(a, b)
        calls.swaps[#calls.swaps + 1] = { a, b }
        revision = revision + 1
      end,
    },
    actionPolicy = opts.actionPolicy or nativePolicy(),
    promptShape = nativePromptShape(),
    initialFocus = opts.initialFocus,
    initialMessage = opts.initialMessage,
    resume = opts.resume,
    allowCancel = opts.allowCancel,
    item = opts.item,
    effect = opts.effect,
  })
  holder.controller = controller
  return controller,
    calls,
    {
      setRevision = function(nextRevision)
        revision = nextRevision
      end,
      setSpecs = function(nextSpecs)
        specs = nextSpecs
        revision = revision + 1
      end,
      menuInteraction = interaction,
    }
end

function T.initial_message_enters_the_party_owned_acknowledgement_state()
  local controller = nativeController({
    initialMessage = { templateKey = "giveHeldItem", displayName = "LEAD", itemNames = { "GREAT BALL" } },
  })
  local shown = controller:status()
  Assert.equal(shown.state, "message", "the initial result enters the owned message state")
  Assert.equal(shown.message.templateKey, "giveHeldItem", "the source template remains a descriptor")
  controller:updateFixed({ { type = "confirm" } })
  local resumed = controller:status()
  Assert.equal(resumed.state, "browse", "acknowledgement returns to browse")
end

local function nativeStatus(controller)
  return controller:status()
end

-- Advances one armed menu press through its visual cadence to the single
-- semantic dispatch: an arm frame, two pressed ticks, two selected ticks,
-- then dispatch.
local function pressThrough(controller)
  for _ = 1, 5 do
    controller:updateFixed({})
  end
end

function T.browse_confirm_on_occupied_slot_opens_the_context_menu()
  local controller = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  local state = nativeStatus(controller)
  Assert.equal(state.state, "context", "confirming a mon opens its context menu")
  Assert.isTrue(state.menu ~= nil and #state.menu >= 3, "the context menu carries source entries")
  Assert.isNil(controller:takeResult(), "opening the menu completes nothing")
  Assert.isNil(controller:takeIntent(), "opening the menu emits no intent")
end

function T.context_menu_lists_summary_switch_item_quit_then_field_moves()
  local controller = nativeController({
    specs = {
      [1] = { moves = { { key = "CUT" }, { key = "FLY" }, { key = "SURF" }, { key = "STRENGTH" } } },
    },
  })
  controller:updateFixed({ { type = "confirm" } })
  local menu = nativeStatus(controller).menu
  local kinds = {}
  for _, entry in ipairs(menu) do
    kinds[#kinds + 1] = entry.kind
  end
  Assert.deepEqual(
    kinds,
    { "summary", "switch", "item", "quit", "field_move", "field_move", "field_move", "field_move" },
    "the menu follows the source order with field moves in move-slot order"
  )
  Assert.equal(menu[5].move, "CUT")
  Assert.equal(menu[5].moveSlot, 0)
  Assert.equal(menu[8].move, "STRENGTH")
  Assert.equal(menu[8].moveSlot, 3)
end

function T.egg_menu_lists_summary_switch_quit_only()
  local controller = nativeController({ specs = { [1] = { isEgg = true } } })
  controller:updateFixed({ { type = "confirm" } })
  local menu = nativeStatus(controller).menu
  local kinds = {}
  for _, entry in ipairs(menu) do
    kinds[#kinds + 1] = entry.kind
  end
  Assert.deepEqual(kinds, { "summary", "switch", "quit" }, "eggs never offer item or field actions")
end

function T.context_cancel_returns_to_browse_without_result_or_intent()
  local controller = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context")
  local quitCount = #assert(nativeStatus(controller).menu, "setup holds the context menu")
  controller:updateFixed({ { type = "cancel" } })
  Assert.equal(nativeStatus(controller).menuIndex, quitCount, "cancelling moves focus to the final row")
  Assert.notNil(nativeStatus(controller).menuPress, "cancelling arms the press gate")
  Assert.equal(nativeStatus(controller).state, "context", "cancelling waits for the press cadence")
  Assert.isNil(controller:takeResult(), "an armed cancel completes nothing yet")
  Assert.isNil(controller:takeIntent(), "an armed cancel emits nothing yet")
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "browse")
  Assert.isNil(controller:takeResult())
  Assert.isNil(controller:takeIntent())
end

function T.quit_entry_returns_to_browse_with_one_cancel_effect()
  local sounds = {}
  local controller = nativeController({
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  local menu = nativeStatus(controller).menu
  local quitIndex = #menu
  for _ = 1, quitIndex - 1 do
    controller:updateFixed({ { type = "navigate", direction = "down" } })
  end
  Assert.equal(nativeStatus(controller).menuIndex, quitIndex, "setup focuses QUIT")
  drainSounds(sounds)
  controller:updateFixed({ { type = "confirm" } })
  Assert.notNil(nativeStatus(controller).menuPress, "QUIT arms the press instead of dismissing early")
  Assert.equal(nativeStatus(controller).state, "context", "QUIT waits for the press cadence")
  Assert.isNil(controller:takeResult(), "an armed QUIT completes nothing yet")
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "browse", "QUIT dismisses back to browse")
  Assert.equal(nativeStatus(controller).cursorNode, 0, "QUIT restores the acting slot")
  Assert.isNil(nativeStatus(controller).menu, "QUIT releases the menu")
  Assert.isNil(controller:takeResult(), "QUIT emits no terminal result")
  Assert.isNil(controller:takeIntent(), "QUIT emits no domain intent")
  Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, "QUIT requests one cancel sound")
end

function T.switch_entry_enters_swap_destination_pick()
  local controller = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "choose_swap", "confirming switch arms the destination pick")
  Assert.isNil(controller:takeResult())
  Assert.isNil(controller:takeIntent())
end

function T.swap_drives_35_stages_and_commits_once_at_the_end()
  local controller, calls, model = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "choose_swap", "the gated switch entry arms the destination pick")
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "swapping")
  for tick = 1, 34 do
    controller:updateFixed({})
    Assert.equal(#calls.swaps, 0, "no publication before the final stage (tick " .. tick .. ")")
    Assert.equal(nativeStatus(controller).state, "swapping", "the animation still owns the tick " .. tick)
  end
  controller:updateFixed({})
  Assert.equal(#calls.swaps, 1, "the final stage publishes exactly once")
  Assert.deepEqual(calls.swaps[1], { 0, 1 })
  Assert.equal(nativeStatus(controller).state, "browse", "completion returns to browse")
  Assert.equal(nativeStatus(controller).view.revision, 12, "exactly one revision increment is observed")
  model.setRevision(99)
  controller:updateFixed({})
  Assert.equal(#calls.swaps, 1, "post-commit ticks never republish")
end

function T.swap_midpoint_exchanges_temporary_draw_records_only()
  local controller, calls = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  for _ = 1, 18 do
    controller:updateFixed({})
  end
  Assert.equal(#calls.swaps, 0, "the visual midpoint publishes nothing")
  local swap = nativeStatus(controller).swap
  Assert.isTrue(swap ~= nil and swap.exchanged == true, "temporary draw records exchange at the midpoint")
  Assert.equal(nativeStatus(controller).view.revision, 11, "authoritative order is unchanged at the midpoint")
end

function T.swap_revision_change_aborts_without_mutation()
  local controller, calls, model = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  for _ = 1, 10 do
    controller:updateFixed({})
  end
  model.setRevision(12)
  for _ = 1, 30 do
    controller:updateFixed({})
  end
  Assert.equal(#calls.swaps, 0, "a stale swap never publishes")
  Assert.equal(nativeStatus(controller).state, "browse", "the abort returns to browse")
end

-- A stale swap owns its abort: a pointer release and cancel arriving
-- mid-animation are swallowed by the swapping tick, the frozen-revision
-- mismatch still aborts without mutation, and later ticks replay
-- nothing with the cursor back on a selectable slot.
function T.stale_swap_swallows_pointer_release_and_cancel_without_replay()
  local controller, calls, model = nativeController({ hitTarget = { kind = "slot", slot = 1 } })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "swapping", "setup is mid-animation")
  for _ = 1, 10 do
    controller:updateFixed({})
  end
  model.setRevision(12)
  controller:updateFixed({
    { type = "pointer_up", pointerId = "p", x = 1, y = 1 },
    { type = "cancel" },
  })
  Assert.equal(nativeStatus(controller).state, "swapping", "the animation still owns the tick")
  for _ = 1, 30 do
    controller:updateFixed({})
  end
  Assert.equal(#calls.swaps, 0, "a stale swap never publishes")
  Assert.equal(nativeStatus(controller).state, "browse", "the abort returns to browse")
  Assert.equal(nativeStatus(controller).cursorNode, 0, "the abort restores the acting slot")
  Assert.isNil(controller:takeResult(), "the swallowed cancel closes nothing")
  Assert.isNil(controller:takeIntent(), "the swallowed release emits nothing")
  for _ = 1, 5 do
    controller:updateFixed({})
  end
  Assert.equal(#calls.swaps, 0, "post-abort ticks never publish")
  Assert.equal(nativeStatus(controller).state, "browse", "post-abort ticks stay in browse")
  Assert.isNil(controller:takeResult(), "post-abort ticks replay no result")
  Assert.isNil(controller:takeIntent(), "post-abort ticks replay no intent")
end

function T.summary_confirm_emits_a_value_only_intent_once()
  local controller = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  local intent = controller:takeIntent()
  Assert.deepEqual(intent, { kind = "summary", slot = 0, partyRevision = 11 })
  Assert.isNil(controller:takeIntent(), "the intent yields exactly once")
  controller:updateFixed({ { type = "confirm" } })
  Assert.isNil(controller:takeIntent(), "waiting never re-emits on extra input")
  Assert.equal(nativeStatus(controller).state, "waiting_action")
end

function T.completeAction_with_noop_returns_to_origin_silently()
  local controller = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  controller:takeIntent()
  controller:completeAction({ kind = "no_op" })
  local restored = nativeStatus(controller)
  Assert.equal(restored.state, "context", "the no-op returns to the originating menu state")
  Assert.isNil(restored.prompt, "the armed prompt is released before the intent is emitted")
  Assert.equal(restored.menuIndex, 1, "the no-op restores the menu position")
  Assert.equal(#restored.menu, 4, "the no-op rebuilds the originating menu")
  Assert.isNil(controller:takeResult())
  Assert.isNil(controller:takeIntent(), "the no-op emits no new intent")
end

function T.completeAction_with_text_shows_the_message()
  local controller = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  controller:takeIntent()
  controller:completeAction({ kind = "ok", text = "Hello" })
  local shown = nativeStatus(controller)
  Assert.equal(shown.state, "message", "a text outcome shows the message")
  Assert.equal(shown.message, "Hello", "the message carries the outcome text")
  controller:updateFixed({ { type = "confirm" } })
  local resumed = nativeStatus(controller)
  Assert.equal(resumed.state, "context", "acknowledging returns to the originating menu state")
  Assert.isTrue(resumed.menu ~= nil and #resumed.menu == 4, "acknowledging keeps a usable originating menu")
end

function T.completed_action_after_party_revision_change_returns_to_browse()
  local controller, _, control = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  controller:takeIntent()
  control.setSpecs({ [1] = { heldItem = "POTION" }, [2] = {} })
  controller:updateFixed({})
  controller:completeAction({ kind = "no_op" })
  local restored = nativeStatus(controller)
  Assert.equal(restored.state, "browse", "a changed party revision discards the originating menu")
  Assert.isNil(restored.menu, "no menu survives a stale action return")
  Assert.isTrue(restored.view.slots[1].occupied, "the origin slot remains occupied")
  Assert.equal(restored.cursorNode, 0, "the cursor reconciles to a selectable slot")
end

function T.take_entry_routes_through_the_yesno_confirm()
  local controller = nativeController({ specs = { [1] = { heldItem = "SITRUS_BERRY" } } })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "item_context", "item opens its submenu")
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "confirm", "take arms the yes/no confirm")
  Assert.isNil(controller:takeIntent(), "arming the confirm emits nothing yet")
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "confirm", "latching starts the confirmation interval")
  Assert.isNil(controller:takeIntent(), "a latched choice publishes nothing yet")
  for _ = 1, 8 do
    controller:updateFixed({})
    Assert.equal(nativeStatus(controller).state, "confirm", "the interval owns its ticks")
  end
  controller:updateFixed({})
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  Assert.deepEqual(controller:takeIntent(), { kind = "take", slot = 0, partyRevision = 11 })
end

function T.pick_context_confirms_a_slot_without_menus()
  local controller = nativeController({ context = "pick" })
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(controller:takeResult(), { kind = "selected", slot = 0 })
end

function T.pick_context_cancel_returns_cancelled()
  local controller = nativeController({ context = "pick" })
  controller:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(controller:takeResult(), { kind = "cancelled" })
end

-- Keyboard and pointer confirmation share one semantic dispatch: tapping
-- a slot in a picking context completes the same value-only result as
-- navigating to it and confirming, with no menu, intent, or extra effect.
function T.pick_pointer_tap_selects_the_same_slot_as_keyboard_confirm()
  local keyboard = nativeController({ context = "pick" })
  keyboard:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(keyboard).cursorNode, 1, "setup focuses the second slot")
  keyboard:updateFixed({ { type = "confirm" } })
  local keyboardResult = keyboard:takeResult()
  Assert.deepEqual(keyboardResult, { kind = "selected", slot = 1 })
  local tapped = nativeController({ context = "pick", hitTarget = { kind = "slot", slot = 1 } })
  tapped:updateFixed({ { type = "pointer_down", pointerId = "p", x = 1, y = 1 } })
  tapped:updateFixed({ { type = "pointer_up", pointerId = "p", x = 1, y = 1 } })
  Assert.deepEqual(
    tapped:takeResult(),
    keyboardResult,
    "a pointer tap completes the identical semantic result as keyboard confirm"
  )
  Assert.isNil(tapped:takeIntent(), "the tap emits no intent")
  Assert.isNil(tapped:takeResult(), "the tap completes exactly once")
end

function T.item_target_confirm_emits_use_item_with_bag_identity()
  local controller = nativeController({
    context = "item_target",
    item = { key = "POTION", bagRevision = 7 },
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  Assert.deepEqual(
    controller:takeIntent(),
    { kind = "use_item", slot = 0, partyRevision = 11, bagRevision = 7, item = "POTION" }
  )
end

-- A silent completion answers the pending use without leaving target
-- selection: the picker returns to its target state on the chosen slot.
function T.item_target_no_op_returns_to_target_selection()
  local controller = nativeController({
    context = "item_target",
    item = { key = "ETHER", bagRevision = 7 },
  })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(controller:takeIntent().slot, 1, "the chosen slot emits its use")
  controller:completeAction({ kind = "no_op" })
  local restored = nativeStatus(controller)
  Assert.equal(restored.state, "choosing_item_target", "the silent completion keeps target selection")
  Assert.equal(restored.cursorNode, 1, "the chosen slot keeps the cursor")
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(controller:takeIntent().slot, 1, "the restored selection emits again")
end

function T.give_target_confirm_emits_give_with_bag_identity()
  local controller = nativeController({
    context = "give_target",
    item = { key = "SITRUS_BERRY", bagRevision = 7 },
  })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(
    controller:takeIntent(),
    { kind = "give", slot = 1, partyRevision = 11, bagRevision = 7, item = "SITRUS_BERRY" }
  )
end

-- Eggs reject at the source input owner: the invalid effect plays and
-- the target pick stays open with no intent, result, or message.
function T.item_target_egg_holds_with_invalid_effect_and_no_intent()
  local sounds = {}
  local controller = nativeController({
    context = "item_target",
    item = { key = "POTION", bagRevision = 7 },
    specs = { [1] = { isEgg = true, compatStamp = "unable" } },
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(sounds, { "SEQ_SE_DP_CUSTOM06" }, "egg activation requests the invalid effect once")
  Assert.equal(nativeStatus(controller).state, "choosing_item_target", "egg activation stays in the target pick")
  Assert.isNil(controller:takeIntent(), "egg activation emits nothing")
  Assert.isNil(controller:takeResult(), "egg activation completes nothing")
  Assert.isNil(nativeStatus(controller).message, "egg activation shows no message")
  Assert.isTrue(nativeStatus(controller).open, "the pick stays open after the rejection")
end

function T.held_pointer_across_a_state_change_never_activates()
  local controller = nativeController({ hitTarget = { kind = "slot", slot = 1 } })
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = 1, y = 1 } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "keyboard input moves state while held")
  controller:updateFixed({ { type = "pointer_up", pointerId = "p", x = 1, y = 1 } })
  Assert.equal(nativeStatus(controller).state, "context", "the stale release activates nothing")
  Assert.isNil(controller:takeResult())
  Assert.isNil(controller:takeIntent())
end

function T.unknown_event_raises_inside_prompt_states()
  local controller = nativeController({ specs = { [1] = { heldItem = "SITRUS_BERRY" } } })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "item_context")
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "confirm")
  local err = Assert.throws(function()
    controller:updateFixed({ { type = "frobnicate" } })
  end, "unknown events raise inside the confirm state")
  Assert.isTrue(tostring(err):find("frobnicate", 1, true) ~= nil)
end

function T.top_panel_slide_advances_source_steps_on_show_and_reverses_on_hide()
  local controller = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).anim.panelSlide, 0, "the slide starts at zero on show")
  local seen = {}
  for _ = 1, 4 do
    controller:updateFixed({})
    seen[#seen + 1] = nativeStatus(controller).anim.panelSlide
  end
  Assert.deepEqual(seen, { 12, 24, 36, 40 }, "show advances 0,12,24,36,40")
  controller:updateFixed({ { type = "cancel" } })
  Assert.notNil(nativeStatus(controller).menuPress, "cancelling arms the press gate")
  Assert.equal(nativeStatus(controller).state, "context", "cancelling waits for the press cadence")
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "browse", "the gated cancel returns to browse")
  local hid = {}
  for _ = 1, 4 do
    controller:updateFixed({})
    hid[#hid + 1] = nativeStatus(controller).anim.panelSlide
  end
  Assert.deepEqual(hid, { 36, 24, 12, 0 }, "hide clamps in reverse")
end

function T.icon_sequence_tracks_hp_zone_with_phase_reset_on_change()
  local controller = nativeController({
    specs = { [1] = { currentHp = 20, maxHp = 20 }, [2] = { currentHp = 0, maxHp = 20 } },
  })
  controller:updateFixed({})
  local anim = nativeStatus(controller).anim
  Assert.equal(anim.sequences[1], 1, "full health selects sequence 1")
  Assert.equal(anim.sequences[2], 0, "fainted selects sequence 0")
  local first = anim.sequenceTicks[1]
  controller:updateFixed({})
  controller:updateFixed({})
  Assert.isTrue(
    nativeStatus(controller).anim.sequenceTicks[1] ~= first,
    "the sequence-local tick advances while healthy"
  )
end

function T.mail_menu_routes_read_directly_and_take_through_confirm()
  local controller = nativeController({ specs = { [1] = { mail = true, heldItem = "TEST_MAIL" } } })
  controller:updateFixed({ { type = "confirm" } })
  local kinds = {}
  for _, entry in ipairs(nativeStatus(controller).menu) do
    kinds[#kinds + 1] = entry.kind
  end
  Assert.deepEqual(kinds, { "summary", "switch", "mail", "quit" })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "mail_context")
  local sub = {}
  for _, entry in ipairs(nativeStatus(controller).menu) do
    sub[#sub + 1] = entry.kind
  end
  Assert.deepEqual(sub, { "read_mail", "take_mail", "quit" })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.deepEqual(controller:takeIntent(), { kind = "read_mail", slot = 0, partyRevision = 11 })
end

function T.give_resume_emits_once_after_first_eligible_update()
  local controller = nativeController({
    context = "give_resume",
    initialFocus = 0,
    item = { key = "SITRUS_BERRY", bagRevision = 7 },
  })
  Assert.equal(nativeStatus(controller).state, "give_resume", "construction only records the continuation")
  Assert.isNil(controller:takeIntent(), "construction does not emit the held-item operation")
  Assert.isNil(controller:takeIntent(), "status and intent reads do not arm it")
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(
    controller:takeIntent(),
    { kind = "give", slot = 0, partyRevision = 11, bagRevision = 7, item = "SITRUS_BERRY" },
    "the first eligible update emits the captured operation without replaying input"
  )
  Assert.isNil(controller:takeIntent(), "the operation emits exactly once")
  Assert.equal(nativeStatus(controller).state, "waiting_action")
end

function T.give_resume_decline_returns_to_browse_in_the_same_controller()
  local controller = nativeController({
    context = "give_resume",
    initialFocus = 1,
    item = { key = "SITRUS_BERRY", bagRevision = 7 },
  })
  controller:updateFixed({})
  Assert.notNil(controller:takeIntent(), "the continuation starts its held-item operation")
  controller:completeAction({
    kind = "needs_confirmation",
    disposition = "party",
    message = { templateKey = "switchHeldPrompt", displayName = "LEAD", itemNames = { "CHERI BERRY" } },
  })
  Assert.equal(nativeStatus(controller).state, "message", "the replacement text appears before Yes/No")
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "message", "the last page waits for its own acknowledgement")
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(
    nativeStatus(controller).state,
    "give_question",
    "message acknowledgement opens the prompt on a later tick"
  )
  controller:updateFixed({})
  Assert.equal(nativeStatus(controller).state, "confirm")
  controller:updateFixed({ { type = "cancel" } })
  Assert.equal(nativeStatus(controller).state, "confirm", "decline waits through the prompt confirmation interval")
  for _ = 1, 9 do
    controller:updateFixed({})
  end
  Assert.deepEqual(controller:takeResult(), { kind = "give_complete" }, "decline completes in the same Party child")
  Assert.equal(nativeStatus(controller).context, "browse", "the same controller becomes ordinary browse")
  Assert.equal(nativeStatus(controller).state, "browse")
end

function T.give_resume_yes_shows_ordered_result_then_browses_in_place()
  local controller = nativeController({
    context = "give_resume",
    initialFocus = 0,
    item = { key = "SITRUS_BERRY", bagRevision = 7 },
  })
  controller:updateFixed({})
  controller:takeIntent()
  controller:completeAction({
    kind = "needs_confirmation",
    disposition = "party",
    message = { templateKey = "switchHeldPrompt", displayName = "LEAD", itemNames = { "CHERI BERRY" } },
  })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({})
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "give_question", "the last page acknowledgement opens the prompt")
  controller:updateFixed({})
  controller:updateFixed({ { type = "confirm" } })
  for _ = 1, 8 do
    controller:updateFixed({})
  end
  controller:updateFixed({})
  Assert.deepEqual(
    controller:takeIntent(),
    { kind = "give", slot = 0, partyRevision = 11, bagRevision = 7, item = "SITRUS_BERRY", confirmed = true },
    "Yes emits one revision-qualified confirmed request"
  )
  controller:completeAction({
    kind = "changed",
    disposition = "party",
    message = {
      templateKey = "switchHeldResult",
      displayName = "LEAD",
      itemNames = { "CHERI BERRY", "SITRUS BERRY" },
    },
  })
  Assert.equal(nativeStatus(controller).state, "message", "the swap result stays in the active child")
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(controller:takeResult(), { kind = "give_complete" })
  Assert.equal(nativeStatus(controller).context, "browse")
  Assert.equal(nativeStatus(controller).state, "browse")
end

function T.bag_give_question_decline_returns_from_the_same_controller()
  local controller = nativeController({
    context = "give_target",
    item = { key = "SITRUS_BERRY", bagRevision = 7 },
  })
  controller:updateFixed({ { type = "confirm" } })
  local intent = assert(controller:takeIntent(), "the target selection emits its give")
  controller:completeAction({
    kind = "needs_confirmation",
    disposition = "bag",
    message = { templateKey = "switchHeldPrompt", displayName = "LEAD", itemNames = { "CHERI BERRY" } },
  })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({})
  controller:updateFixed({ { type = "cancel" } })
  for _ = 1, 9 do
    controller:updateFixed({})
  end
  Assert.deepEqual(controller:takeResult(), { kind = "cancelled" }, "Bag caller returns after the in-place decline")
  Assert.isFalse(nativeStatus(controller).open, "the original Bag-origin target child returns to its caller")
  Assert.notNil(intent)
end

function T.give_resume_requires_its_pending_item_and_slot()
  Assert.throws(function()
    nativeController({ context = "give_resume", initialFocus = 0 })
  end, "the give continuation names its pending item")
  Assert.throws(function()
    nativeController({ context = "give_resume", item = { key = "SITRUS_BERRY", bagRevision = 7 } })
  end, "the give continuation targets a party slot")
end

-- Source-faithful native behavior: exact icon sequence clocks, generated
-- menu topology and press cadence, native prompt placement, and cancel
-- safety across large menus. The status facts asserted below
-- (sequence-local ticks, the armed menu press) are the proposed
-- presentation contract the renderer will consume: the exact helper and
-- status field names are an internal detail, while the asserted
-- relationships (tick reset on sequence
-- change, still sequence while swapping, pressed/selected cadence with
-- exactly one dispatch, neighbor-exact navigation) are not.
local function v3Layout()
  return PartyScreenLayout.resolve({ manifest = PartyPresentationFixture.manifest(), cancellable = true })
end

local function generatedTopLevel(count)
  return PartyPresentationFixture.manifest().contextMenu.topLevel[count]
end

local function sequenceTicks(controller)
  local anim = nativeStatus(controller).anim ---@type any
  return assert(anim.sequenceTicks, "the status publishes sequence-local ticks")
end

function T.swapping_slots_present_the_still_sequence()
  local controller = nativeController({ layout = v3Layout() })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "choose_swap", "the gated switch entry arms the destination pick")
  controller:updateFixed({ { type = "navigate", direction = "right" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "swapping")
  local sequences = nativeStatus(controller).anim.sequences
  Assert.equal(sequences[1], 0, "the swap source presents the still sequence")
  Assert.equal(sequences[2], 0, "the swap destination presents the still sequence")
end

function T.sequence_local_ticks_advance_and_reset_with_the_sequence()
  local controller, _, control = nativeController({ layout = v3Layout() })
  controller:updateFixed({})
  Assert.equal(sequenceTicks(controller)[1], 0, "ticks start at the sequence base")
  controller:updateFixed({})
  controller:updateFixed({})
  controller:updateFixed({})
  Assert.equal(sequenceTicks(controller)[1], 3, "steady health advances its local tick")
  control.setSpecs({ [1] = { currentHp = 0, maxHp = 20 } })
  controller:updateFixed({})
  Assert.equal(nativeStatus(controller).anim.sequences[1], 0, "fainting selects the still sequence")
  Assert.equal(sequenceTicks(controller)[1], 0, "a sequence change resets its local tick exactly once")
  controller:updateFixed({})
  Assert.equal(sequenceTicks(controller)[1], 1, "the new sequence advances from its reset base")
end

function T.menu_navigation_follows_the_generated_top_level_neighbors()
  local expected = generatedTopLevel(4)
  local controller = nativeController({ layout = v3Layout() })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(#nativeStatus(controller).menu, 4, "setup opens the four-entry menu")
  controller:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(
    nativeStatus(controller).menuIndex,
    expected[1].up,
    "up from the first entry wraps through the generated neighbor"
  )
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).menuIndex, 1, "down returns through the generated neighbor")
  controller:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(nativeStatus(controller).menuIndex, expected[1].left, "left follows the generated lateral relation")
  controller:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(
    nativeStatus(controller).menuIndex,
    expected[expected[1].left].right,
    "right follows the generated lateral relation"
  )
end

function T.subcontext_navigation_wraps_and_ignores_lateral_input()
  local controller = nativeController({ layout = v3Layout() })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "item_context", "setup opens the two-entry item submenu")
  controller:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(nativeStatus(controller).menuIndex, 2, "up from the first subcontext entry wraps")
  controller:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(nativeStatus(controller).menuIndex, 2, "left leaves subcontext focus alone")
  controller:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(nativeStatus(controller).menuIndex, 2, "right leaves subcontext focus alone")
  Assert.isNil(controller:takeIntent(), "lateral input dispatches nothing")
end

function T.menu_activation_waits_for_the_press_cadence_before_dispatch()
  local controller = nativeController({ layout = v3Layout() })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.isNil(controller:takeIntent(), "activation arms the press instead of dispatching")
  local armed = nativeStatus(controller).menuPress ---@type any
  Assert.notNil(armed, "the status publishes the armed press")
  Assert.equal(armed.index, 1, "the press captures the focused entry")
  Assert.equal(armed.phase, "armed", "activation shows the pre-press arm frame")
  controller:updateFixed({})
  Assert.equal(nativeStatus(controller).menuPress.phase, "pressed", "the first post-arm tick shows pressed")
  Assert.isNil(controller:takeIntent(), "the first post-arm tick dispatches nothing")
  controller:updateFixed({})
  Assert.equal(nativeStatus(controller).menuPress.phase, "pressed", "the second post-arm tick holds pressed")
  Assert.isNil(controller:takeIntent(), "the second post-arm tick dispatches nothing")
  controller:updateFixed({})
  local held = nativeStatus(controller).menuPress ---@type any
  Assert.notNil(held, "the press stays armed through its second half")
  Assert.equal(held.phase, "selected", "the second half shows the selected presentation")
  Assert.isNil(controller:takeIntent(), "the cadence dispatches nothing early")
  controller:updateFixed({})
  Assert.isNil(controller:takeIntent(), "the fourth post-arm tick dispatches nothing")
  controller:updateFixed({})
  Assert.isNil(nativeStatus(controller).menuPress, "completion clears the armed press")
  local intent = controller:takeIntent()
  Assert.deepEqual(intent, { kind = "summary", slot = 0, partyRevision = 11 })
  Assert.isNil(controller:takeIntent(), "the gated entry dispatches exactly once")
end

function T.extra_activation_while_armed_dispatches_nothing_more()
  local controller = nativeController({ layout = v3Layout() })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "cancel" } })
  for _ = 1, 6 do
    controller:updateFixed({})
  end
  local first = controller:takeIntent()
  Assert.notNil(first, "the armed entry still dispatches once")
  Assert.isNil(controller:takeIntent(), "extra input while armed adds no second dispatch")
end

function T.pointer_activation_shares_the_press_gate()
  local controller = nativeController({ layout = v3Layout() })
  controller:updateFixed({ { type = "confirm" } })
  local touch = generatedTopLevel(4)[1].touch
  local right = touch.right == 0 and 256 or touch.right
  local tapX, tapY = touch.left + math.floor((right - touch.left) / 2), touch.top + 1
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = tapX, y = tapY } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "p", x = tapX, y = tapY } })
  Assert.isNil(controller:takeIntent(), "a pointer tap arms the press instead of dispatching")
  local armed = nativeStatus(controller).menuPress ---@type any
  Assert.notNil(armed, "the status publishes the pointer-armed press")
  Assert.equal(armed.index, 1, "the tap captures its row entry")
  for _ = 1, 5 do
    controller:updateFixed({})
  end
  Assert.deepEqual(controller:takeIntent(), { kind = "summary", slot = 0, partyRevision = 11 })
end

function T.confirmation_opens_at_the_native_prompt_anchor()
  local controller = nativeController({
    layout = v3Layout(),
    specs = { [1] = { heldItem = "SITRUS_BERRY" } },
  })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "item_context", "the gated item entry opens its submenu")
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "confirm")
  local prompt = assert(nativeStatus(controller).prompt, "the confirm state carries its prompt")
  Assert.deepEqual(
    { prompt.buttons.yes.x, prompt.buttons.yes.y },
    { 200, 80 },
    "the confirmation opens at the native yes/no anchor"
  )
  Assert.equal(prompt.selected, "yes", "the confirmation opens on the source yes default")
end

function T.opening_a_menu_without_a_generated_layout_fails_before_arming()
  local entries = {}
  for index = 1, 9 do
    entries[index] = { kind = "field_move", label = "F" .. index, move = "F" .. index, moveSlot = index - 1 }
  end
  local policy = nativePolicy()
  policy.menuFor = function()
    return entries
  end
  local controller = nativeController({ layout = v3Layout(), actionPolicy = policy })
  local err = Assert.throws(function()
    controller:updateFixed({ { type = "confirm" } })
  end, "nine entries exceed the generated top-level range")
  Assert.isTrue(tostring(err):find("9", 1, true) ~= nil, "the failure names its count")
  Assert.isNil(controller:takeIntent(), "a failed menu opening dispatches nothing")
end

function T.cancel_from_an_eight_entry_menu_returns_to_browse_cleanly()
  local controller = nativeController({
    layout = v3Layout(),
    specs = {
      [1] = { moves = { { key = "CUT" }, { key = "FLY" }, { key = "SURF" }, { key = "STRENGTH" } } },
    },
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(#nativeStatus(controller).menu, 8, "setup opens the eight-entry menu")
  for _ = 1, 7 do
    controller:updateFixed({ { type = "navigate", direction = "down" } })
  end
  Assert.equal(nativeStatus(controller).menuIndex, 8, "the cancel-position entry stays reachable")
  controller:updateFixed({ { type = "cancel" } })
  local quitAt = nil
  for index, entry in ipairs(assert(nativeStatus(controller).menu, "setup keeps the menu open")) do
    if entry.kind == "quit" then
      quitAt = index
    end
  end
  Assert.equal(nativeStatus(controller).menuIndex, quitAt, "cancelling moves to the quit row")
  Assert.notNil(nativeStatus(controller).menuPress, "cancelling arms the press gate")
  Assert.equal(nativeStatus(controller).state, "context", "cancelling waits for the press cadence")
  Assert.isNil(controller:takeResult(), "an armed cancel completes nothing yet")
  Assert.isNil(controller:takeIntent(), "an armed cancel emits nothing yet")
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "browse")
  Assert.isNil(controller:takeResult())
  Assert.isNil(controller:takeIntent())
  Assert.isNil(nativeStatus(controller).menu, "cancelling releases the menu")
end

function T.browse_cancel_focus_leaves_no_menu_state()
  local controller = nativeController({ layout = v3Layout() })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).cursorNode, "cancel", "setup focuses Cancel")
  controller:updateFixed({ { type = "cancel" } })
  Assert.isNil(controller:takeResult(), "cancelling arms the footer instead of closing at once")
  Assert.isNil(nativeStatus(controller).menu, "focusing Cancel never builds menu state")
  for _ = 1, 4 do
    controller:updateFixed({})
    Assert.isNil(controller:takeResult(), "the footer press withholds close until its final tick")
  end
  controller:updateFixed({})
  Assert.deepEqual(controller:takeResult(), { kind = "closed" })
end

function T.pointer_down_latches_its_row_across_keyboard_focus_changes()
  local controller = nativeController({ layout = v3Layout() })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(#nativeStatus(controller).menu, 4, "setup opens the four-entry menu")
  local first = generatedTopLevel(4)[1].touch
  local tapX = first.left + 1
  local tapY = first.top + 1
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = tapX, y = tapY } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).menuIndex, 3, "keyboard motion moves focus away from the held row")
  controller:updateFixed({ { type = "pointer_up", pointerId = "p", x = tapX, y = tapY } })
  local armed = nativeStatus(controller).menuPress ---@type any
  Assert.notNil(armed, "the matching release arms the press")
  Assert.equal(armed.index, 1, "the armed entry is the latched down-target, not the moved focus")
  pressThrough(controller)
  local intent = controller:takeIntent()
  Assert.notNil(intent, "the latched entry dispatches once")
end

-- Column-parity switch motion: each slot exits outward from its own
-- column at eight units per source tick, presentation records exchange
-- at full exit while the party order holds, and the list sound fires at
-- the start and the midpoint with the order committing once at the end.
-- Statuses publish the per-slot contract the renderer consumes: an
-- integral tile-step clock plus a signed-unit map keyed by slot.
local SWITCH_SOUND = "SEQ_SE_DP_POKELIST_001"
local SWITCH_STEP_PX = 8
local SWITCH_FULL_STEPS = 16

local function columnDirection(slot0)
  if slot0 % 2 == 0 then
    return -1
  end
  return 1
end

---@param swap table
---@param slot0 integer
---@return number signed slide in units
local function slotSlidePx(swap, slot0)
  local offsets = assert(swap.offsets, "the swap publishes its per-slot slide map")
  local slide = assert(offsets[slot0], "the swap slides every travelling slot")
  assert(type(slide) == "number", "the swap publishes numeric slide offsets")
  return slide
end

---@param swap table
---@return number integral tile-step clock
local function swapClock(swap)
  assert(swap.xOffset % 1 == 0 and swap.xOffset >= 0, "the swap clock stays a non-negative integer")
  return swap.xOffset
end

---@param opts table?
---@return table controller, table calls, table control, string[] sounds
local function soundingController(opts)
  opts = opts or {}
  local sounds = {}
  opts.effect = function(sequence)
    sounds[#sounds + 1] = sequence
  end
  local controller, calls, control = nativeController(opts)
  return controller, calls, control, sounds
end

-- Root B from a mon focuses the footer and restarts its press at the
-- base state; close publishes only on the fifth post-arm tick.
function T.root_back_restarts_the_footer_before_closing_once()
  local rootBack, _, _, rootSounds = soundingController()
  rootBack:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(rootSounds, { "SEQ_SE_GS_GEARCANCEL" }, "root B requests one cancel sound")
  Assert.equal(nativeStatus(rootBack).cursorNode, "cancel", "root B focuses the footer")
  local armed = assert(nativeStatus(rootBack).cancelPress, "root B publishes the footer press")
  Assert.equal(armed.phase, "pressed", "root B restarts the footer from its base state")
  Assert.isNil(rootBack:takeResult(), "root B arms the footer instead of closing at once")
  for step = 1, 2 do
    rootBack:updateFixed({})
    Assert.equal(
      assert(nativeStatus(rootBack).cancelPress, "the press holds through tick " .. step).phase,
      "pressed",
      "post-arm tick " .. step .. " holds the base state"
    )
    Assert.isNil(rootBack:takeResult(), "post-arm tick " .. step .. " closes nothing")
  end
  for step = 3, 4 do
    rootBack:updateFixed({})
    Assert.equal(
      assert(nativeStatus(rootBack).cancelPress, "the press holds through tick " .. step).phase,
      "selected",
      "post-arm tick " .. step .. " shows the selected state"
    )
    Assert.isNil(rootBack:takeResult(), "post-arm tick " .. step .. " closes nothing")
  end
  rootBack:updateFixed({})
  Assert.deepEqual(rootBack:takeResult(), { kind = "closed" }, "the fifth post-arm tick closes the Party")
  Assert.isNil(nativeStatus(rootBack).cancelPress, "completion clears the footer press")
  Assert.isNil(rootBack:takeResult(), "root B close is delivered once")
  rootBack:dispose()
  Assert.deepEqual(rootSounds, { "SEQ_SE_GS_GEARCANCEL" }, "draining and disposal do not replay the sound")
end

-- Confirming the already-focused Cancel keeps the selected arm frame,
-- then shows base twice, selected twice, and closes on the fifth
-- post-arm tick.
function T.focused_footer_cancel_waits_through_the_press_cadence_before_closing()
  local mainCancel, _, _, cancelSounds = soundingController({ initialFocus = "cancel" })
  mainCancel:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(cancelSounds, { "SEQ_SE_GS_GEARCANCEL" }, "main CANCEL requests one cancel sound")
  local armed = assert(nativeStatus(mainCancel).cancelPress, "main CANCEL publishes the footer press")
  Assert.equal(armed.phase, "armed", "activation keeps the selected arm frame")
  Assert.isNil(mainCancel:takeResult(), "activation arms the footer instead of closing at once")
  for step = 1, 2 do
    mainCancel:updateFixed({})
    Assert.equal(
      assert(nativeStatus(mainCancel).cancelPress, "the press holds through tick " .. step).phase,
      "pressed",
      "post-arm tick " .. step .. " holds the base state"
    )
    Assert.isNil(mainCancel:takeResult(), "post-arm tick " .. step .. " closes nothing")
  end
  for step = 3, 4 do
    mainCancel:updateFixed({})
    Assert.equal(
      assert(nativeStatus(mainCancel).cancelPress, "the press holds through tick " .. step).phase,
      "selected",
      "post-arm tick " .. step .. " shows the selected state"
    )
    Assert.isNil(mainCancel:takeResult(), "post-arm tick " .. step .. " closes nothing")
  end
  mainCancel:updateFixed({})
  Assert.deepEqual(mainCancel:takeResult(), { kind = "closed" }, "the fifth post-arm tick closes the Party")
  Assert.isNil(nativeStatus(mainCancel).cancelPress, "completion clears the footer press")
  Assert.deepEqual(cancelSounds, { "SEQ_SE_GS_GEARCANCEL" }, "the cadence replays no effect")
end

function T.pointer_quit_returns_to_browse_with_one_cancel_effect()
  local quit, _, _, quitSounds = soundingController()
  quit:updateFixed({ { type = "confirm" } })
  local count = #assert(nativeStatus(quit).menu, "setup opens the context menu")
  Assert.equal(count, 4, "setup opens the four-entry menu")
  local touch = generatedTopLevel(4)[count].touch
  local right = touch.right == 0 and 256 or touch.right
  local tapX, tapY = touch.left + math.floor((right - touch.left) / 2), touch.top + 1
  drainSounds(quitSounds)
  quit:updateFixed({ { type = "pointer_down", pointerId = "p", x = tapX, y = tapY } })
  quit:updateFixed({ { type = "pointer_up", pointerId = "p", x = tapX, y = tapY } })
  Assert.notNil(nativeStatus(quit).menuPress, "a pointer tap arms the press instead of dismissing")
  pressThrough(quit)
  Assert.equal(nativeStatus(quit).state, "browse", "pointer QUIT dismisses back to browse")
  Assert.equal(nativeStatus(quit).cursorNode, 0, "pointer QUIT restores the acting slot")
  Assert.isNil(quit:takeResult(), "pointer QUIT emits no terminal result")
  Assert.isNil(quit:takeIntent(), "pointer QUIT emits no domain intent")
  Assert.deepEqual(quitSounds, { "SEQ_SE_GS_GEARCANCEL" }, "pointer QUIT requests one cancel sound")
end

function T.subcontext_quit_returns_directly_to_browse_with_one_cancel_effect()
  local cases = {
    { name = "item", specs = { [1] = { heldItem = "SITRUS_BERRY" } } },
    { name = "mail", specs = { [1] = { mail = true, heldItem = "TEST_MAIL" } } },
  }
  for _, case in ipairs(cases) do
    local sounds = {}
    local controller = nativeController({
      specs = case.specs,
      effect = function(sequence)
        sounds[#sounds + 1] = sequence
      end,
    })
    controller:updateFixed({ { type = "confirm" } })
    controller:updateFixed({ { type = "navigate", direction = "down" } })
    controller:updateFixed({ { type = "navigate", direction = "down" } })
    controller:updateFixed({ { type = "confirm" } })
    pressThrough(controller)
    local openState = nativeStatus(controller).state
    Assert.isTrue(openState == "item_context" or openState == "mail_context", case.name .. " setup opens its submenu")
    local subCount = #assert(nativeStatus(controller).menu, case.name .. " submenu stays open")
    for _ = 1, subCount - 1 do
      controller:updateFixed({ { type = "navigate", direction = "down" } })
    end
    drainSounds(sounds)
    controller:updateFixed({ { type = "confirm" } })
    Assert.notNil(nativeStatus(controller).menuPress, case.name .. " QUIT arms the press instead of dismissing early")
    pressThrough(controller)
    Assert.equal(nativeStatus(controller).state, "browse", case.name .. " QUIT returns directly to browse")
    Assert.equal(nativeStatus(controller).cursorNode, 0, case.name .. " QUIT restores the acting slot")
    Assert.isNil(nativeStatus(controller).menu, case.name .. " QUIT releases the menu")
    Assert.isNil(controller:takeResult(), case.name .. " QUIT emits no terminal result")
    Assert.isNil(controller:takeIntent(), case.name .. " QUIT emits no domain intent")
    Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, case.name .. " QUIT requests one cancel sound")
  end
end

function T.menu_cancel_requests_one_cancel_effect_in_each_menu_state()
  local cases = {
    { name = "context", specs = nil, submenu = false },
    { name = "item", specs = { [1] = { heldItem = "SITRUS_BERRY" } }, submenu = true },
    { name = "mail", specs = { [1] = { mail = true, heldItem = "TEST_MAIL" } }, submenu = true },
  }
  for _, case in ipairs(cases) do
    local sounds = {}
    local controller = nativeController({
      specs = case.specs,
      effect = function(sequence)
        sounds[#sounds + 1] = sequence
      end,
    })
    controller:updateFixed({ { type = "confirm" } })
    if case.submenu then
      controller:updateFixed({ { type = "navigate", direction = "down" } })
      controller:updateFixed({ { type = "navigate", direction = "down" } })
      controller:updateFixed({ { type = "confirm" } })
      pressThrough(controller)
    end
    local openState = nativeStatus(controller).state
    Assert.isTrue(
      openState == "context" or openState == "item_context" or openState == "mail_context",
      case.name .. " setup holds its menu"
    )
    Assert.equal(nativeStatus(controller).menuIndex, 1, case.name .. " setup starts away from the final row")
    drainSounds(sounds)
    controller:updateFixed({ { type = "cancel" } })
    local quitCount = #assert(nativeStatus(controller).menu, case.name .. " menu stays open")
    Assert.equal(nativeStatus(controller).menuIndex, quitCount, case.name .. " moves focus to the final row")
    Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, case.name .. " sounds once when the press starts")
    Assert.notNil(nativeStatus(controller).menuPress, case.name .. " arms the press instead of tearing down")
    Assert.equal(nativeStatus(controller).state, openState, case.name .. " waits for the press cadence")
    Assert.isNil(controller:takeResult(), case.name .. " completes nothing yet")
    Assert.isNil(controller:takeIntent(), case.name .. " emits nothing yet")
    pressThrough(controller)
    Assert.equal(nativeStatus(controller).state, "browse", case.name .. " returns to browse after the gate")
    Assert.equal(nativeStatus(controller).cursorNode, 0, case.name .. " cancel restores the acting slot")
    Assert.isNil(nativeStatus(controller).menu, case.name .. " cancel releases the menu")
    Assert.isNil(controller:takeResult(), case.name .. " cancel emits no terminal result")
    Assert.isNil(controller:takeIntent(), case.name .. " cancel emits no domain intent")
    Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, case.name .. " cancel requests one cancel sound")
  end
end

local function fourLeadSpecs()
  return { [1] = {}, [2] = {}, [3] = {}, [4] = {} }
end

-- Opens the context menu on the focused slot and arms the switch
-- destination pick through the gated press cadence.
---@param controller table
local function armSwitch(controller)
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the context menu")
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "choose_swap", "the switch entry arms the destination pick")
end

-- Starts the switch animation from the focused source toward the
-- destination reached through the given moves.
---@param controller table
---@param destination integer
---@param moves string[]
local function beginSwap(controller, destination, moves)
  armSwitch(controller)
  for _, direction in ipairs(moves) do
    controller:updateFixed({ { type = "navigate", direction = direction } })
  end
  Assert.equal(nativeStatus(controller).cursorNode, destination, "setup focuses the destination slot")
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "swapping", "confirming the destination starts the animation")
end

-- Advances until the midpoint exchange, asserting each outward step
-- slides both slots exactly one tile-step outward from their columns
-- when motion checks are on. Returns the midpoint record.
---@param controller table
---@param source integer
---@param destination integer
---@param checkMotion boolean?
---@return table midpoint swap record
local function driveOutward(controller, source, destination, checkMotion)
  local stalledAtStart = false
  for _ = 1, 60 do
    local swap = assert(nativeStatus(controller).swap, "the outward leg publishes its swap record")
    if swap.exchanged == true then
      Assert.equal(swapClock(swap), SWITCH_FULL_STEPS, "the exchange happens at full exit")
      return swap
    end
    local before = swapClock(swap)
    controller:updateFixed({})
    local progressed = nativeStatus(controller).swap
    if progressed ~= nil and progressed.exchanged ~= true then
      local after = swapClock(progressed)
      if after == before then
        Assert.isTrue(before == 0 and not stalledAtStart, "only the start presentation tick holds the clock at zero")
        stalledAtStart = true
      else
        Assert.equal(after, before + 1, "each outward tick advances exactly one tile-step")
        if checkMotion ~= false then
          for _, slot0 in ipairs({ source, destination }) do
            Assert.equal(
              slotSlidePx(progressed, slot0),
              columnDirection(slot0) * after * SWITCH_STEP_PX,
              "slot " .. slot0 .. " exits outward from its own column"
            )
          end
        end
      end
    end
  end
  error("the outward leg never reaches its exchange", 0)
end

-- Advances until the animation clears, asserting each inward step
-- returns both slots exactly one tile-step with the direction inverted
-- when motion checks are on. Returns every observed inward clock.
---@param controller table
---@param source integer
---@param destination integer
---@param checkMotion boolean?
---@return number[]
local function driveInward(controller, source, destination, checkMotion)
  local clocks = {}
  for _ = 1, 60 do
    local swap = nativeStatus(controller).swap
    if swap == nil then
      return clocks
    end
    local before = swapClock(swap)
    controller:updateFixed({})
    local progressed = nativeStatus(controller).swap
    if progressed ~= nil then
      local after = swapClock(progressed)
      Assert.equal(after, before - 1, "each inward tick returns exactly one tile-step")
      clocks[#clocks + 1] = after
      if checkMotion ~= false then
        for _, slot0 in ipairs({ source, destination }) do
          Assert.equal(
            slotSlidePx(progressed, slot0),
            columnDirection(slot0) * after * SWITCH_STEP_PX,
            "slot " .. slot0 .. " returns inward along its own column"
          )
        end
      end
    end
  end
  error("the inward leg never clears", 0)
end

function T.switch_mixed_columns_exit_opposite_sides()
  local controller = soundingController()
  beginSwap(controller, 1, { "down" })
  driveOutward(controller, 0, 1)
end

function T.switch_even_pair_exits_left_together()
  local controller = soundingController({ specs = fourLeadSpecs(), initialFocus = 0 })
  beginSwap(controller, 2, { "down", "down" })
  driveOutward(controller, 0, 2)
end

function T.switch_odd_pair_exits_right_together()
  local controller = soundingController({ specs = fourLeadSpecs(), initialFocus = 1 })
  beginSwap(controller, 3, { "down", "down" })
  driveOutward(controller, 1, 3)
end

function T.switch_tile_clock_covers_zero_to_sixteen_with_no_over_tick()
  local controller, calls, _, sounds = soundingController()
  local revision = nativeStatus(controller).view.revision
  beginSwap(controller, 1, { "down" })
  drainSounds(sounds)
  local clocks = {}
  local first = swapClock(assert(nativeStatus(controller).swap, "the animation publishes its clock"))
  Assert.equal(first, 0, "arming holds tile-step zero until the first swap tick")
  driveOutward(controller, 0, 1, false)
  for _ = 1, 60 do
    local swap = nativeStatus(controller).swap
    if swap == nil then
      break
    end
    local clock = swapClock(swap)
    clocks[#clocks + 1] = clock
    Assert.isTrue(clock % 1 == 0 and clock >= 0 and clock <= 16, "every swap clock stays within 0..16")
    controller:updateFixed({})
  end
  Assert.isNil(nativeStatus(controller).swap, "the animation clears its swap record")
  local seen16, seen0 = false, false
  for _, clock in ipairs(clocks) do
    seen16 = seen16 or clock == 16
    seen0 = seen0 or clock == 0
  end
  Assert.isTrue(seen16, "the animation reaches full exit")
  Assert.isTrue(seen0, "the animation returns to zero before committing")
  Assert.equal(#calls.swaps, 1, "the return commits exactly once")
  Assert.equal(nativeStatus(controller).view.revision, revision + 1, "exactly one revision publishes")
  Assert.deepEqual(sounds, { SWITCH_SOUND, SWITCH_SOUND }, "start and midpoint sound exactly once each")
end

function T.switch_start_sounds_once_the_first_step_moves()
  local controller, _, _, sounds = soundingController()
  beginSwap(controller, 1, { "down" })
  drainSounds(sounds)
  Assert.equal(#sounds, 0, "arming stays silent before motion")
  controller:updateFixed({})
  Assert.deepEqual(sounds, { SWITCH_SOUND }, "the first visible step carries the start sound")
end

function T.switch_midpoint_exchanges_presentation_not_domain_with_second_sound()
  local controller, calls, _, sounds = soundingController()
  local revision = nativeStatus(controller).view.revision
  beginSwap(controller, 1, { "down" })
  drainSounds(sounds)
  local midpoint = driveOutward(controller, 0, 1, false)
  Assert.isTrue(midpoint.exchanged == true, "temporary draw records exchange at the midpoint")
  Assert.equal(#calls.swaps, 0, "the visual midpoint publishes nothing")
  Assert.equal(nativeStatus(controller).view.revision, revision, "authoritative order holds at the midpoint")
  Assert.deepEqual(sounds, { SWITCH_SOUND, SWITCH_SOUND }, "the midpoint replays the list sound")
end

function T.switch_final_return_commits_once_and_restores_browse()
  local controller, calls, _, sounds = soundingController()
  beginSwap(controller, 1, { "down" })
  drainSounds(sounds)
  driveOutward(controller, 0, 1, false)
  driveInward(controller, 0, 1, false)
  Assert.equal(#calls.swaps, 1, "the final state publishes exactly once")
  Assert.deepEqual(calls.swaps[1], { 0, 1 }, "the commit carries its source and destination")
  Assert.deepEqual(sounds, { SWITCH_SOUND, SWITCH_SOUND }, "exactly two sounds fire across the animation")
  local status = nativeStatus(controller)
  Assert.equal(status.state, "browse", "completion returns to browse")
  Assert.equal(status.cursorNode, 1, "focus follows the destination")
  Assert.isNil(status.swap, "completion clears the swap record")
  Assert.isNil(controller:takeResult(), "completion reports no terminal result")
  for _ = 1, 5 do
    controller:updateFixed({})
  end
  Assert.equal(#calls.swaps, 1, "post-commit ticks never republish")
  Assert.deepEqual(sounds, { SWITCH_SOUND, SWITCH_SOUND }, "post-commit ticks sound nothing more")
end

function T.switch_animation_holds_zero_offset_then_sounds_on_first_tick()
  local controller, calls, _, sounds = soundingController()
  local revision = nativeStatus(controller).view.revision
  beginSwap(controller, 1, { "down" })
  drainSounds(sounds)
  local armed = assert(nativeStatus(controller).swap, "arming publishes its swap record")
  Assert.equal(swapClock(armed), 0, "arming holds tile-step zero")
  Assert.isFalse(armed.exchanged == true, "arming exchanges nothing yet")
  Assert.equal(#sounds, 0, "the drained animation holds silent until its first swap tick")
  Assert.equal(#calls.swaps, 0, "arming publishes nothing")
  controller:updateFixed({})
  local started = assert(nativeStatus(controller).swap, "the first swap tick keeps its swap record")
  Assert.equal(swapClock(started), 0, "the first swap tick holds offset zero")
  Assert.isFalse(started.exchanged == true, "the first swap tick exchanges nothing")
  Assert.deepEqual(sounds, { SWITCH_SOUND }, "the first swap tick sounds once")
  Assert.equal(#calls.swaps, 0, "the first swap tick publishes nothing")
  for expected = 1, 16 do
    controller:updateFixed({})
    local leg = assert(nativeStatus(controller).swap, "the outward leg keeps its swap record at " .. expected)
    Assert.equal(swapClock(leg), expected, "each outward tick advances exactly one tile-step")
    Assert.isFalse(leg.exchanged == true, "the outward leg exchanges nothing")
    for _, slot0 in ipairs({ 0, 1 }) do
      Assert.equal(
        slotSlidePx(leg, slot0),
        columnDirection(slot0) * expected * SWITCH_STEP_PX,
        "slot " .. slot0 .. " exits outward from its own column"
      )
    end
    Assert.equal(#calls.swaps, 0, "the outward leg publishes nothing")
  end
  Assert.deepEqual(sounds, { SWITCH_SOUND }, "outward motion sounds nothing more")
  controller:updateFixed({})
  local midpoint = assert(nativeStatus(controller).swap, "the exchange keeps its swap record")
  Assert.equal(swapClock(midpoint), SWITCH_FULL_STEPS, "the exchange holds full exit")
  Assert.isTrue(midpoint.exchanged == true, "the exchange flips the temporary records")
  Assert.deepEqual(sounds, { SWITCH_SOUND, SWITCH_SOUND }, "the exchange replays the list sound")
  Assert.equal(#calls.swaps, 0, "the visual exchange publishes nothing")
  Assert.equal(nativeStatus(controller).view.revision, revision, "authoritative order holds at the exchange")
end

function T.switch_inward_returns_step_by_step_then_commits_on_its_own_tick()
  local controller, calls, _, sounds = soundingController()
  local revision = nativeStatus(controller).view.revision
  beginSwap(controller, 1, { "down" })
  drainSounds(sounds)
  controller:updateFixed({})
  for _ = 1, 16 do
    controller:updateFixed({})
  end
  controller:updateFixed({})
  local midpoint = assert(nativeStatus(controller).swap, "the inward leg starts from the exchange")
  Assert.equal(swapClock(midpoint), SWITCH_FULL_STEPS, "the inward leg starts at full exit")
  Assert.isTrue(midpoint.exchanged == true, "the inward leg keeps exchanged records")
  for expected = 15, 0, -1 do
    controller:updateFixed({})
    local leg = assert(nativeStatus(controller).swap, "the swap record survives the inward step to " .. expected)
    Assert.equal(swapClock(leg), expected, "each inward tick returns exactly one tile-step")
    Assert.isTrue(leg.exchanged == true, "the inward leg keeps exchanged records")
    for _, slot0 in ipairs({ 0, 1 }) do
      Assert.equal(
        slotSlidePx(leg, slot0),
        columnDirection(slot0) * expected * SWITCH_STEP_PX,
        "slot " .. slot0 .. " returns inward along its own column"
      )
    end
    Assert.equal(#calls.swaps, 0, "the inward leg publishes nothing")
  end
  local held = assert(nativeStatus(controller).swap, "the zero-offset hold keeps its swap record")
  Assert.equal(swapClock(held), 0, "the hold rests at tile-step zero")
  Assert.equal(#calls.swaps, 0, "the zero-offset hold publishes nothing")
  Assert.equal(nativeStatus(controller).state, "swapping", "the hold still owns the controller")
  controller:updateFixed({})
  Assert.equal(#calls.swaps, 1, "the final tick publishes exactly once")
  Assert.deepEqual(calls.swaps[1], { 0, 1 }, "the commit carries its source and destination")
  Assert.deepEqual(sounds, { SWITCH_SOUND, SWITCH_SOUND }, "exactly two sounds fire across the animation")
  local status = nativeStatus(controller)
  Assert.equal(status.state, "browse", "completion returns to browse")
  Assert.equal(status.cursorNode, 1, "focus follows the destination")
  Assert.isNil(status.swap, "completion clears the swap record")
  Assert.equal(status.view.revision, revision + 1, "exactly one revision publishes")
end

function T.switch_pick_cancellation_requests_one_cancel_effect_and_abandons_without_swap()
  do
    local controller, calls, _, sounds = soundingController()
    armSwitch(controller)
    drainSounds(sounds)
    controller:updateFixed({ { type = "cancel" } })
    Assert.equal(nativeStatus(controller).state, "browse", "cancelling the pick returns to browse")
    Assert.isNil(nativeStatus(controller).swap, "cancelling arms no swap")
    Assert.equal(#calls.swaps, 0, "cancelling publishes nothing")
    Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, "cancelling requests one cancel effect")
    Assert.isNil(controller:takeResult(), "cancelling completes nothing")
    Assert.isNil(controller:takeIntent(), "cancelling emits nothing")
  end
  do
    local controller, calls, _, sounds = soundingController()
    armSwitch(controller)
    controller:updateFixed({ { type = "navigate", direction = "down" } })
    controller:updateFixed({ { type = "navigate", direction = "down" } })
    Assert.equal(nativeStatus(controller).cursorNode, "cancel", "setup focuses the Cancel footer")
    drainSounds(sounds)
    controller:updateFixed({ { type = "confirm" } })
    Assert.equal(nativeStatus(controller).state, "browse", "confirming Cancel abandons the pick")
    Assert.isNil(nativeStatus(controller).swap, "confirming Cancel arms no swap")
    Assert.equal(#calls.swaps, 0, "confirming Cancel publishes nothing")
    Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, "confirming Cancel requests one cancel effect")
    Assert.isNil(controller:takeResult(), "confirming Cancel completes nothing")
  end
end

function T.switch_ignores_input_while_animating()
  local controller, calls = soundingController()
  beginSwap(controller, 1, { "down" })
  for _ = 1, 3 do
    controller:updateFixed({})
  end
  Assert.equal(nativeStatus(controller).state, "swapping", "setup is mid-animation")
  controller:updateFixed({
    { type = "navigate", direction = "down" },
    { type = "confirm" },
    { type = "cancel" },
  })
  Assert.equal(nativeStatus(controller).state, "swapping", "input never interrupts the animation")
  driveOutward(controller, 0, 1, false)
  driveInward(controller, 0, 1, false)
  Assert.equal(#calls.swaps, 1, "the locked animation still commits exactly once")
  Assert.equal(nativeStatus(controller).state, "browse", "the locked animation still returns to browse")
end

function T.menu_restore_after_complete_action_carries_no_armed_press()
  local layout = v3Layout()
  local controller = nativeController({ layout = layout })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  controller:takeIntent()
  controller:completeAction({ kind = "no_op" })
  local restored = nativeStatus(controller)
  Assert.equal(restored.state, "context", "the no-op restores the originating menu")
  Assert.isNil(restored.menuPress, "restoring never retains an armed press")
  Assert.notNil(restored.menu, "the originating menu rebuilds")
  local entries = layout.menuLayout("topLevel", #restored.menu)
  Assert.equal(#entries, #restored.menu, "the restored menu resolves its generated layout")
  Assert.isTrue(
    restored.menuIndex >= 1 and restored.menuIndex <= #restored.menu,
    "the restored focus stays inside the generated count"
  )
end

function T.quit_request_sounds_when_the_press_starts_and_finishes_silently()
  local cases = {
    { name = "top", specs = nil, submenu = false },
    { name = "item", specs = { [1] = { heldItem = "SITRUS_BERRY" } }, submenu = true },
    { name = "mail", specs = { [1] = { mail = true, heldItem = "TEST_MAIL" } }, submenu = true },
  }
  for _, case in ipairs(cases) do
    local sounds = {}
    local controller = nativeController({
      specs = case.specs,
      effect = function(sequence)
        sounds[#sounds + 1] = sequence
      end,
    })
    controller:updateFixed({ { type = "confirm" } })
    if case.submenu then
      controller:updateFixed({ { type = "navigate", direction = "down" } })
      controller:updateFixed({ { type = "navigate", direction = "down" } })
      controller:updateFixed({ { type = "confirm" } })
      pressThrough(controller)
    end
    local openState = nativeStatus(controller).state
    Assert.isTrue(
      openState == "context" or openState == "item_context" or openState == "mail_context",
      case.name .. " setup holds its menu"
    )
    local quitCount = #assert(nativeStatus(controller).menu, case.name .. " menu stays open")
    for _ = 1, quitCount - 1 do
      controller:updateFixed({ { type = "navigate", direction = "down" } })
    end
    Assert.equal(nativeStatus(controller).menuIndex, quitCount, case.name .. " setup focuses the final row")
    drainSounds(sounds)
    controller:updateFixed({ { type = "confirm" } })
    Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, case.name .. " sounds once when the press starts")
    Assert.notNil(nativeStatus(controller).menuPress, case.name .. " arms the press instead of dismissing early")
    Assert.equal(nativeStatus(controller).state, openState, case.name .. " waits for the press cadence")
    Assert.isNil(controller:takeResult(), case.name .. " completes nothing yet")
    Assert.isNil(controller:takeIntent(), case.name .. " emits nothing yet")
    pressThrough(controller)
    Assert.equal(nativeStatus(controller).state, "browse", case.name .. " returns to browse after the gate")
    Assert.equal(nativeStatus(controller).cursorNode, 0, case.name .. " restores the acting slot")
    Assert.isNil(nativeStatus(controller).menu, case.name .. " releases the menu")
    Assert.isNil(controller:takeResult(), case.name .. " emits no terminal result")
    Assert.isNil(controller:takeIntent(), case.name .. " emits no domain intent")
    Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, case.name .. " sounds exactly once in total")
  end
  do
    local touchSounds = {}
    local touched = nativeController({
      layout = v3Layout(),
      effect = function(sequence)
        touchSounds[#touchSounds + 1] = sequence
      end,
    })
    touched:updateFixed({ { type = "confirm" } })
    local count = #assert(nativeStatus(touched).menu, "touch setup opens the context menu")
    local touch = generatedTopLevel(count)[count].touch
    local right = touch.right == 0 and 256 or touch.right
    local tapX, tapY = touch.left + math.floor((right - touch.left) / 2), touch.top + 1
    drainSounds(touchSounds)
    touched:updateFixed({ { type = "pointer_down", pointerId = "p", x = tapX, y = tapY } })
    touched:updateFixed({ { type = "pointer_up", pointerId = "p", x = tapX, y = tapY } })
    Assert.deepEqual(touchSounds, { "SEQ_SE_GS_GEARCANCEL" }, "touch sounds once when the press starts")
    Assert.notNil(nativeStatus(touched).menuPress, "a pointer tap arms the press instead of dismissing")
    Assert.equal(nativeStatus(touched).state, "context", "touch waits for the press cadence")
    Assert.isNil(touched:takeResult(), "an armed touch completes nothing yet")
    Assert.isNil(touched:takeIntent(), "an armed touch emits nothing yet")
    pressThrough(touched)
    Assert.equal(nativeStatus(touched).state, "browse", "touch returns to browse after the gate")
    Assert.equal(nativeStatus(touched).cursorNode, 0, "touch restores the acting slot")
    Assert.isNil(touched:takeResult(), "touch emits no terminal result")
    Assert.isNil(touched:takeIntent(), "touch emits no domain intent")
    Assert.deepEqual(touchSounds, { "SEQ_SE_GS_GEARCANCEL" }, "touch sounds exactly once in total")
  end
end

function T.outside_pointer_down_closes_before_nested_work_runs()
  local sounds = {}
  local armed, _, _ = soundingController()
  armed:updateFixed({ { type = "confirm" } })
  armed:updateFixed({ { type = "confirm" } })
  Assert.notNil(nativeStatus(armed).menuPress, "setup arms a menu press")
  armed:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(armed:takeResult(), { kind = "closed" }, "armed press closes terminally")
  Assert.isFalse(nativeStatus(armed).open, "armed press leaves nothing open")
  Assert.isNil(armed:takeIntent(), "armed press dispatches nothing later")
  for _ = 1, 5 do
    armed:updateFixed({})
  end
  Assert.isNil(armed:takeIntent(), "the preempted press never dispatches")
  Assert.isNil(armed:takeResult(), "the close reports exactly once")

  local swapping, swapCalls, _, swapSounds = soundingController()
  beginSwap(swapping, 1, { "down" })
  drainSounds(swapSounds)
  for _ = 1, 3 do
    swapping:updateFixed({})
  end
  Assert.equal(nativeStatus(swapping).state, "swapping", "setup is mid-animation")
  swapping:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(swapping:takeResult(), { kind = "closed" }, "mid-swap closes terminally")
  Assert.isFalse(nativeStatus(swapping).open, "mid-swap leaves nothing open")
  Assert.equal(#swapCalls.swaps, 0, "mid-swap publishes no order")
  Assert.deepEqual(swapSounds, { SWITCH_SOUND }, "mid-swap sounds nothing on dismiss")
  for _ = 1, 40 do
    swapping:updateFixed({})
  end
  Assert.equal(#swapCalls.swaps, 0, "the preempted swap never publishes")
  Assert.isNil(swapping:takeResult(), "the close reports exactly once")

  local confirming
  do
    local innerSounds = sounds
    confirming = nativeController({
      specs = { [1] = { heldItem = "SITRUS_BERRY" } },
      effect = function(sequence)
        innerSounds[#innerSounds + 1] = sequence
      end,
    })
  end
  confirming:updateFixed({ { type = "confirm" } })
  confirming:updateFixed({ { type = "navigate", direction = "down" } })
  confirming:updateFixed({ { type = "navigate", direction = "down" } })
  confirming:updateFixed({ { type = "confirm" } })
  pressThrough(confirming)
  Assert.equal(nativeStatus(confirming).state, "item_context", "setup opens the submenu")
  confirming:updateFixed({ { type = "confirm" } })
  pressThrough(confirming)
  Assert.equal(nativeStatus(confirming).state, "confirm", "setup opens the yes/no prompt")
  drainSounds(sounds)
  confirming:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(confirming:takeResult(), { kind = "closed" }, "prompt closes terminally, not as decline")
  Assert.isFalse(nativeStatus(confirming).open, "prompt leaves nothing open")
  Assert.isNil(confirming:takeIntent(), "prompt publishes nothing on dismiss")
  Assert.deepEqual(sounds, {}, "prompt dismiss stays silent")

  local refused = nativePolicy()
  refused.evaluateTarget = function()
    return { compatible = false, note = "NO ENTRY" }
  end
  local messaged = nativeController({
    context = "item_target",
    item = { key = "POTION", bagRevision = 7 },
    actionPolicy = refused,
  })
  messaged:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(messaged).state, "message", "setup shows the explanation")
  messaged:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(messaged:takeResult(), { kind = "closed" }, "message closes terminally, not as acknowledgement")
  Assert.isFalse(nativeStatus(messaged).open, "message leaves nothing open")
  Assert.isNil(messaged:takeIntent(), "message emits nothing on dismiss")
  messaged:updateFixed({ { type = "confirm" } })
  Assert.isNil(messaged:takeIntent(), "the preempted message never continues")
  Assert.isNil(messaged:takeResult(), "the close reports exactly once")

  local heldSounds = {}
  local held = nativeController({
    context = "give_resume",
    initialFocus = 0,
    item = { key = "SITRUS_BERRY", bagRevision = 7 },
    effect = function(sequence)
      heldSounds[#heldSounds + 1] = sequence
    end,
  })
  Assert.equal(nativeStatus(held).state, "give_resume", "setup holds the continuation")
  held:updateFixed({ { type = "dismiss" } })
  Assert.deepEqual(held:takeResult(), { kind = "closed" }, "continuation closes terminally")
  Assert.isFalse(nativeStatus(held).open, "continuation leaves nothing open")
  Assert.isNil(held:takeIntent(), "continuation emits nothing on dismiss")
  Assert.deepEqual(heldSounds, {}, "continuation dismiss stays silent")
end

-- Source movement and activation sounds through the shared semantic
-- effect boundary: successful focus changes and ordinary activations
-- request one select at initiation, while blocked movement stays
-- silent. The press gate exposes its arm frame before the hold
-- cadence, and staged menu/prompt state never publishes against a
-- refreshed party revision.
local SELECT_SOUND = "SEQ_SE_DP_SELECT"
local CANCEL_SOUND = "SEQ_SE_GS_GEARCANCEL"

function T.browse_movement_sounds_only_when_focus_actually_changes()
  local sounds = {}
  local controller = nativeController({
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).cursorNode, 1, "the successful move changes focus")
  Assert.deepEqual(sounds, { SELECT_SOUND }, "a real focus change sounds once")

  local blockedSounds = {}
  local blocked = nativeController({
    effect = function(sequence)
      blockedSounds[#blockedSounds + 1] = sequence
    end,
  })
  blocked:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(nativeStatus(blocked).cursorNode, 0, "the blocked move keeps focus")
  Assert.deepEqual(blockedSounds, {}, "a blocked move stays silent")
end

function T.generated_menu_navigation_sounds_only_for_a_real_neighbor()
  local sounds = {}
  local controller = nativeController({
    layout = v3Layout(),
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the context menu")
  drainSounds(sounds)
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).menuIndex, 2, "the real neighbor moves focus")
  Assert.deepEqual(sounds, { SELECT_SOUND }, "a real menu neighbor sounds once")

  local lateralSounds = {}
  local lateral = nativeController({
    specs = { [1] = { heldItem = "SITRUS_BERRY" } },
    effect = function(sequence)
      lateralSounds[#lateralSounds + 1] = sequence
    end,
  })
  lateral:updateFixed({ { type = "confirm" } })
  lateral:updateFixed({ { type = "navigate", direction = "down" } })
  lateral:updateFixed({ { type = "navigate", direction = "down" } })
  lateral:updateFixed({ { type = "confirm" } })
  pressThrough(lateral)
  Assert.equal(nativeStatus(lateral).state, "item_context", "setup opens the two-entry submenu")
  drainSounds(lateralSounds)
  lateral:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(nativeStatus(lateral).menuIndex, 1, "the absent lateral link keeps focus")
  lateral:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(nativeStatus(lateral).menuIndex, 1, "the absent lateral link keeps focus")
  Assert.deepEqual(lateralSounds, {}, "absent lateral links stay silent")
end

function T.ordinary_activation_requests_select_once_at_initiation()
  local sounds = {}
  local controller = nativeController({
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "confirming an occupied mon opens its menu")
  Assert.deepEqual(sounds, { SELECT_SOUND }, "browse activation sounds once at initiation")
  drainSounds(sounds)
  controller:updateFixed({ { type = "confirm" } })
  Assert.notNil(nativeStatus(controller).menuPress, "the row activation arms the press gate")
  Assert.deepEqual(sounds, { SELECT_SOUND }, "row activation sounds once at initiation")
  for _ = 1, 5 do
    controller:updateFixed({})
  end
  Assert.deepEqual(
    controller:takeIntent(),
    { kind = "summary", slot = 0, partyRevision = 11 },
    "the armed row still dispatches once"
  )
  Assert.deepEqual(sounds, { SELECT_SOUND }, "follow-up sounds nothing more")

  local touchSounds = {}
  local touched = nativeController({
    layout = v3Layout(),
    effect = function(sequence)
      touchSounds[#touchSounds + 1] = sequence
    end,
  })
  touched:updateFixed({ { type = "confirm" } })
  drainSounds(touchSounds)
  local touch = generatedTopLevel(4)[1].touch
  local right = touch.right == 0 and 256 or touch.right
  local tapX, tapY = touch.left + math.floor((right - touch.left) / 2), touch.top + 1
  touched:updateFixed({ { type = "pointer_down", pointerId = "p", x = tapX, y = tapY } })
  touched:updateFixed({ { type = "pointer_up", pointerId = "p", x = tapX, y = tapY } })
  Assert.notNil(nativeStatus(touched).menuPress, "a pointer tap arms the press gate")
  Assert.deepEqual(touchSounds, { SELECT_SOUND }, "pointer activation sounds once at initiation")
end

function T.cancel_rows_keep_cancel_semantics_through_the_press_gate()
  local cases = {
    { name = "context", specs = nil, submenu = false },
    { name = "item", specs = { [1] = { heldItem = "SITRUS_BERRY" } }, submenu = true },
    { name = "mail", specs = { [1] = { mail = true, heldItem = "TEST_MAIL" } }, submenu = true },
  }
  for _, case in ipairs(cases) do
    do
      local sounds = {}
      local controller = nativeController({
        specs = case.specs,
        effect = function(sequence)
          sounds[#sounds + 1] = sequence
        end,
      })
      controller:updateFixed({ { type = "confirm" } })
      if case.submenu then
        controller:updateFixed({ { type = "navigate", direction = "down" } })
        controller:updateFixed({ { type = "navigate", direction = "down" } })
        controller:updateFixed({ { type = "confirm" } })
        pressThrough(controller)
      end
      local openState = nativeStatus(controller).state
      drainSounds(sounds)
      local quitCount = #assert(nativeStatus(controller).menu, case.name .. " menu stays open")
      for _ = 1, quitCount - 1 do
        controller:updateFixed({ { type = "navigate", direction = "down" } })
      end
      Assert.equal(nativeStatus(controller).menuIndex, quitCount, case.name .. " setup focuses the final row")
      drainSounds(sounds)
      controller:updateFixed({ { type = "confirm" } })
      Assert.deepEqual(sounds, { CANCEL_SOUND }, case.name .. " QUIT sounds cancel once at initiation")
      Assert.notNil(nativeStatus(controller).menuPress, case.name .. " QUIT arms the press instead of dismissing early")
      for _ = 1, 4 do
        controller:updateFixed({})
      end
      Assert.notNil(
        nativeStatus(controller).menuPress,
        case.name .. " QUIT still holds the gate after four post-arm ticks"
      )
      Assert.equal(nativeStatus(controller).state, openState, case.name .. " QUIT waits for the full cadence")
      controller:updateFixed({})
      Assert.equal(
        nativeStatus(controller).state,
        "browse",
        case.name .. " QUIT returns to browse after the fifth post-arm tick"
      )
      Assert.isNil(nativeStatus(controller).menu, case.name .. " QUIT releases the menu")
      Assert.isNil(controller:takeResult(), case.name .. " QUIT emits no terminal result")
      Assert.isNil(controller:takeIntent(), case.name .. " QUIT emits no domain intent")
      Assert.deepEqual(sounds, { CANCEL_SOUND }, case.name .. " QUIT sounds exactly once in total")
    end
    do
      local sounds = {}
      local controller = nativeController({
        specs = case.specs,
        effect = function(sequence)
          sounds[#sounds + 1] = sequence
        end,
      })
      controller:updateFixed({ { type = "confirm" } })
      if case.submenu then
        controller:updateFixed({ { type = "navigate", direction = "down" } })
        controller:updateFixed({ { type = "navigate", direction = "down" } })
        controller:updateFixed({ { type = "confirm" } })
        pressThrough(controller)
      end
      local openState = nativeStatus(controller).state
      drainSounds(sounds)
      controller:updateFixed({ { type = "cancel" } })
      Assert.deepEqual(sounds, { CANCEL_SOUND }, case.name .. " B sounds cancel once at initiation")
      Assert.notNil(nativeStatus(controller).menuPress, case.name .. " B arms the press instead of tearing down")
      for _ = 1, 4 do
        controller:updateFixed({})
      end
      Assert.notNil(
        nativeStatus(controller).menuPress,
        case.name .. " B still holds the gate after four post-arm ticks"
      )
      Assert.equal(nativeStatus(controller).state, openState, case.name .. " B waits for the full cadence")
      controller:updateFixed({})
      Assert.equal(
        nativeStatus(controller).state,
        "browse",
        case.name .. " B returns to browse after the fifth post-arm tick"
      )
      Assert.isNil(controller:takeResult(), case.name .. " B emits no terminal result")
      Assert.isNil(controller:takeIntent(), case.name .. " B emits no domain intent")
      Assert.deepEqual(sounds, { CANCEL_SOUND }, case.name .. " B sounds exactly once in total")
    end
  end
end

function T.menu_press_holds_the_arm_frame_before_dispatch()
  local controller = nativeController({ layout = v3Layout() })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the context menu")
  controller:updateFixed({ { type = "confirm" } })
  local armed = nativeStatus(controller).menuPress ---@type any
  Assert.notNil(armed, "activation arms the press instead of dispatching")
  Assert.equal(armed.index, 1, "the press captures the focused entry")
  Assert.equal(armed.phase, "armed", "activation renders the pre-press arm frame")
  Assert.isNil(controller:takeIntent(), "the arm frame dispatches nothing")
  local expected = { "pressed", "pressed", "selected", "selected" }
  for step, phase in ipairs(expected) do
    controller:updateFixed({})
    local held = nativeStatus(controller).menuPress ---@type any
    Assert.notNil(held, "the press stays armed through post-arm tick " .. step)
    Assert.equal(held.phase, phase, "post-arm tick " .. step .. " shows " .. phase)
    Assert.isNil(controller:takeIntent(), "post-arm tick " .. step .. " dispatches nothing")
  end
  controller:updateFixed({})
  Assert.isNil(nativeStatus(controller).menuPress, "the fifth post-arm tick clears the press")
  Assert.deepEqual(
    controller:takeIntent(),
    { kind = "summary", slot = 0, partyRevision = 11 },
    "the fifth post-arm tick dispatches exactly once"
  )
  Assert.isNil(controller:takeIntent(), "the gated entry dispatches exactly once")
end

function T.stale_menu_press_cannot_publish_after_a_party_revision_change()
  local controller, _, control = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the context menu")
  controller:updateFixed({ { type = "confirm" } })
  Assert.notNil(nativeStatus(controller).menuPress, "setup arms the summary press")
  for _ = 1, 3 do
    controller:updateFixed({})
  end
  Assert.notNil(nativeStatus(controller).menuPress, "setup reaches the final selected hold")
  Assert.isNil(controller:takeIntent(), "the hold dispatches nothing yet")
  control.setSpecs({ [1] = { heldItem = "POTION" } })
  controller:updateFixed({})
  Assert.isNil(nativeStatus(controller).menuPress, "the revision change discards the staged press")
  Assert.isNil(controller:takeIntent(), "the discarded press never publishes against the refreshed revision")
  for _ = 1, 6 do
    controller:updateFixed({})
  end
  Assert.isNil(controller:takeIntent(), "the discarded press never dispatches late")
  -- Cancellation retired the press feedback with its gate: a fresh
  -- touch arms and dispatches normally instead of being suppressed
  -- behind the dead sequence.
  local spec = assert(PartyMenuSurface.specFromStatus(nativeStatus(controller)), "setup menu stays open")
  local surface = PartyMenuSurface.resolve(PartyMenuSurface.prepare(menuSurfaceManifest()), spec)
  local row = assert(surfaceTarget(surface, "entry:1"), "setup row is published")
  local rect = assert(row.hitRect, "setup row is touch-admitted")
  local x, y = rect.x + 1, rect.y + 1
  controller:updateFixed({ { type = "pointer_down", pointerId = "fresh", x = x, y = y } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "fresh", x = x, y = y } })
  local armed = nativeStatus(controller).menuPress ---@type any
  Assert.notNil(armed, "a fresh touch arms after the cancelled press")
  Assert.equal(armed.index, 1)
  pressThrough(controller)
  local intent = assert(controller:takeIntent(), "the fresh press dispatches exactly once")
  Assert.equal(intent.kind, "summary")
  Assert.isNil(controller:takeIntent(), "the fresh press dispatches only once")
end

function T.affirmative_prompt_cannot_publish_after_a_party_revision_change()
  local controller, _, control = nativeController({ specs = { [1] = { heldItem = "SITRUS_BERRY" } } })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "item_context", "setup opens the item submenu")
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "confirm", "setup opens the yes/no prompt")
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).state, "confirm", "the affirmative selection latches nothing yet")
  Assert.isNil(controller:takeIntent(), "the unlatched prompt emits nothing")
  control.setSpecs({ [1] = { heldItem = "SITRUS_BERRY" } })
  controller:updateFixed({ { type = "confirm" } })
  for _ = 1, 10 do
    controller:updateFixed({})
  end
  Assert.isNil(controller:takeIntent(), "the invalidated prompt never publishes against the refreshed revision")
end

-- Confirming a switch destination requests the source selection effect
-- at activation; the swap animation keeps its own list sounds on later
-- ticks and still commits exactly once.
function T.switch_destination_confirmation_requests_select_before_swap_animation()
  local controller, calls, _, sounds = soundingController()
  armSwitch(controller)
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).cursorNode, 1, "setup focuses the destination slot")
  drainSounds(sounds)
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "swapping", "confirming the destination starts the animation")
  Assert.deepEqual(sounds, { "SEQ_SE_DP_SELECT" }, "destination confirmation requests select at activation")
  Assert.equal(#calls.swaps, 0, "confirmation publishes nothing yet")
  controller:updateFixed({})
  Assert.deepEqual(
    sounds,
    { "SEQ_SE_DP_SELECT", SWITCH_SOUND },
    "the first animation tick adds the list sound after the confirmation"
  )
  Assert.equal(#calls.swaps, 0, "the first animation tick publishes nothing")
end

-- Confirming the switch source requests select and abandons back to
-- browse without arming a swap.
function T.switch_source_confirmation_aborts_with_select_and_no_swap()
  local controller, calls, _, sounds = soundingController()
  armSwitch(controller)
  drainSounds(sounds)
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "browse", "confirming the source returns to browse")
  Assert.isNil(nativeStatus(controller).swap, "confirming the source arms no swap")
  Assert.equal(#calls.swaps, 0, "confirming the source publishes nothing")
  Assert.deepEqual(sounds, { "SEQ_SE_DP_SELECT" }, "source confirmation requests select")
  Assert.isNil(controller:takeResult(), "confirming the source completes nothing")
  Assert.isNil(controller:takeIntent(), "confirming the source emits nothing")
end

-- Non-egg item/give targets request select and follow the existing
-- intent path with the pending bag identity.
function T.item_and_give_target_success_request_select_and_emit()
  local cases = {
    { context = "item_target", kind = "use_item" },
    { context = "give_target", kind = "give" },
  }
  for _, case in ipairs(cases) do
    local sounds = {}
    local controller = nativeController({
      context = case.context,
      item = { key = "SITRUS_BERRY", bagRevision = 7 },
      effect = function(sequence)
        sounds[#sounds + 1] = sequence
      end,
    })
    controller:updateFixed({ { type = "confirm" } })
    Assert.equal(nativeStatus(controller).state, "waiting_action", case.context .. " dispatches its intent")
    Assert.deepEqual(sounds, { "SEQ_SE_DP_SELECT" }, case.context .. " requests select at activation")
    Assert.deepEqual(controller:takeIntent(), {
      kind = case.kind,
      slot = 0,
      partyRevision = 11,
      bagRevision = 7,
      item = "SITRUS_BERRY",
    }, case.context .. " keeps its pending bag identity")
  end
end

-- Give-target eggs reject like item-target eggs: the invalid effect
-- plays and the pick stays open with no intent.
function T.give_target_egg_holds_with_invalid_effect_and_no_intent()
  local sounds = {}
  local controller = nativeController({
    context = "give_target",
    item = { key = "SITRUS_BERRY", bagRevision = 7 },
    specs = { [2] = { isEgg = true } },
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).cursorNode, 1, "setup focuses the egg")
  drainSounds(sounds)
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(sounds, { "SEQ_SE_DP_CUSTOM06" }, "egg activation requests the invalid effect once")
  Assert.equal(nativeStatus(controller).state, "choosing_item_target", "egg activation stays in the target pick")
  Assert.isNil(controller:takeIntent(), "egg activation emits nothing")
  Assert.isNil(controller:takeResult(), "egg activation completes nothing")
  Assert.isNil(nativeStatus(controller).message, "egg activation shows no message")
end

-- Target cancellation requests the cancel effect before the existing
-- unwind back to the caller.
function T.item_and_give_target_cancel_requests_cancel_before_unwind()
  for _, context in ipairs({ "item_target", "give_target" }) do
    local sounds = {}
    local controller = nativeController({
      context = context,
      item = { key = "SITRUS_BERRY", bagRevision = 7 },
      effect = function(sequence)
        sounds[#sounds + 1] = sequence
      end,
    })
    controller:updateFixed({ { type = "cancel" } })
    Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, context .. " cancellation requests cancel")
    Assert.deepEqual(
      controller:takeResult(),
      { kind = "cancelled" },
      context .. " cancellation keeps its unwind result"
    )
    Assert.isNil(controller:takeIntent(), context .. " cancellation emits nothing")
  end
end

-- Confirming the Cancel footer in a target pick cancels like B: one
-- cancel effect before the same unwind, so keyboard and pointer
-- surfaces converge on the same footer control.
function T.item_and_give_target_footer_confirm_requests_cancel_before_unwind()
  for _, context in ipairs({ "item_target", "give_target" }) do
    local sounds = {}
    local controller = nativeController({
      context = context,
      item = { key = "SITRUS_BERRY", bagRevision = 7 },
      effect = function(sequence)
        sounds[#sounds + 1] = sequence
      end,
    })
    controller:updateFixed({ { type = "navigate", direction = "down" } })
    controller:updateFixed({ { type = "navigate", direction = "down" } })
    Assert.equal(nativeStatus(controller).cursorNode, "cancel", context .. " setup focuses the footer")
    drainSounds(sounds)
    controller:updateFixed({ { type = "confirm" } })
    Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, context .. " footer confirm requests cancel")
    Assert.deepEqual(
      controller:takeResult(),
      { kind = "cancelled" },
      context .. " footer confirm keeps its unwind result"
    )
    Assert.isNil(controller:takeIntent(), context .. " footer confirm emits nothing")
  end
end

-- A minimal action policy that offers the HP-transfer entry: the donor
-- opens its menu, picks the transfer row, and lands in the transfer
-- target pick with the donor remembered.
local function hpTransferPolicy()
  return {
    menuFor = function(facts, _)
      local eligible = PartyItemEffects.transferDonorEligible(facts.currentHp, facts.maxHp, facts.isEgg == true)
      return {
        { kind = "summary", label = "SUMMARY" },
        { kind = "transfer_hp", label = "SOFTBOILED", moveSlot = 0, donorEligible = eligible },
      }
    end,
    submenuFor = function(_, _)
      return {
        { kind = "quit", label = "QUIT" },
      }
    end,
    evaluateTarget = function(_, _)
      return { compatible = true }
    end,
  }
end

function T.hp_transfer_refuses_low_donor_before_opening_target_pick()
  local controller = nativeController({
    specs = { [1] = { currentHp = 4, maxHp = 20 } },
    actionPolicy = hpTransferPolicy(),
  })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  local status = nativeStatus(controller)
  Assert.equal(status.state, "message", "an ineligible donor gets the source refusal before target mode")
  Assert.deepEqual(status.message, { templateKey = "transferDonorLow" })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "acknowledgement returns to the donor menu")
end

function T.hp_transfer_menu_entries_require_explicit_donor_eligibility()
  local policy = hpTransferPolicy()
  policy.menuFor = function()
    return {
      { kind = "summary", label = "SUMMARY" },
      { kind = "transfer_hp", label = "SOFTBOILED", moveSlot = 0 },
    }
  end
  local controller = nativeController({
    specs = { [1] = { currentHp = 10, maxHp = 20 } },
    actionPolicy = policy,
  })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.throws(function()
    pressThrough(controller)
  end, "HP-transfer entries carry donor eligibility")
end

---@param specs table?
---@return table controller, string[] sounds
local function hpTargetController(specs)
  local sounds = {}
  local controller = nativeController({
    specs = specs,
    actionPolicy = hpTransferPolicy(),
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the donor menu")
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  pressThrough(controller)
  Assert.equal(nativeStatus(controller).state, "choose_hp_target", "setup enters the transfer target pick")
  drainSounds(sounds)
  return controller, sounds
end

-- A valid transfer recipient requests the recovery effect and still
-- emits the transfer intent for the domain owner to commit.
function T.hp_target_valid_recipient_requests_recovery_and_emits_transfer()
  local controller, sounds = hpTargetController({ [2] = { currentHp = 10, maxHp = 20 } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).cursorNode, 1, "setup focuses the recipient")
  drainSounds(sounds)
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(sounds, { "SEQ_SE_DP_KAIFUKU" }, "a valid recipient requests recovery")
  local intent = assert(controller:takeIntent(), "confirmation still emits the transfer intent")
  Assert.equal(intent.kind, "transfer_hp", "the intent keeps its transfer kind")
  Assert.equal(intent.slot, 0, "the intent keeps the donor slot")
  Assert.equal(intent.targetSlot, 1, "the intent keeps the picked recipient")
end

-- Donor-self, fainted, and full-HP recipients show the source refusal and
-- remain in target selection without publishing a transfer intent.
function T.hp_target_self_fainted_and_full_recipients_request_select()
  local cases = {
    { name = "donor-self", specs = nil, moves = {} },
    { name = "fainted", specs = { [2] = { currentHp = 0, maxHp = 20 } }, moves = { "down" } },
    { name = "full", specs = nil, moves = { "down" } },
  }
  for _, case in ipairs(cases) do
    local controller, sounds = hpTargetController(case.specs)
    for _, direction in ipairs(case.moves) do
      controller:updateFixed({ { type = "navigate", direction = direction } })
    end
    drainSounds(sounds)
    controller:updateFixed({ { type = "confirm" } })
    Assert.deepEqual(sounds, { "SEQ_SE_DP_SELECT" }, case.name .. " requests select")
    Assert.equal(nativeStatus(controller).state, "message", case.name .. " shows the target refusal")
    Assert.deepEqual(nativeStatus(controller).message, { templateKey = "transferTargetInvalid" })
    Assert.isNil(controller:takeIntent(), case.name .. " never emits an invalid transfer")
    controller:updateFixed({ { type = "confirm" } })
    Assert.equal(nativeStatus(controller).state, "choose_hp_target", case.name .. " retries with the same donor")
  end
end

-- Egg transfer targets reject at input with the invalid effect and no
-- intent, leaving the target pick open.
function T.hp_target_egg_holds_with_invalid_effect_and_no_intent()
  local controller, sounds = hpTargetController({ [2] = { isEgg = true } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).cursorNode, 1, "setup focuses the egg")
  drainSounds(sounds)
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(sounds, { "SEQ_SE_DP_CUSTOM06" }, "egg activation requests the invalid effect once")
  Assert.equal(nativeStatus(controller).state, "choose_hp_target", "egg activation stays in the target pick")
  Assert.isNil(controller:takeIntent(), "egg activation emits nothing")
  Assert.isNil(controller:takeResult(), "egg activation completes nothing")
end

-- Transfer-target cancellation requests the cancel effect before the
-- existing unwind back to browse.
function T.hp_target_cancel_requests_cancel_before_unwind()
  local controller, sounds = hpTargetController(nil)
  controller:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, "transfer cancellation requests cancel")
  Assert.equal(nativeStatus(controller).state, "browse", "cancellation unwinds to browse")
  Assert.equal(nativeStatus(controller).cursorNode, 0, "cancellation restores the donor slot")
  Assert.isNil(controller:takeResult(), "cancellation completes nothing")
  Assert.isNil(controller:takeIntent(), "cancellation emits nothing")
end

-- Confirming the Cancel footer in the transfer pick cancels like B:
-- one cancel effect before the same unwind to browse.
function T.hp_target_footer_confirm_requests_cancel_before_unwind()
  local controller, sounds = hpTargetController(nil)
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(nativeStatus(controller).cursorNode, "cancel", "setup focuses the footer")
  drainSounds(sounds)
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(sounds, { "SEQ_SE_GS_GEARCANCEL" }, "footer confirm requests cancel")
  Assert.equal(nativeStatus(controller).state, "browse", "footer confirm unwinds to browse")
  Assert.isNil(controller:takeResult(), "footer confirm completes nothing")
  Assert.isNil(controller:takeIntent(), "footer confirm emits nothing")
end

-- Single validation vocabulary: the fixed update rejects an unknown
-- event, lets an outside dismiss win over same-batch valid input, and
-- keeps a pointer cancellation from hurrying or duplicating an armed
-- menu press while valid-but-ignored menu/scroll input stays ignored.
function T.single_pass_rejects_unknown_and_keeps_dismiss_and_armed_capture_order()
  local controller = nativeController()
  local err = Assert.throws(function()
    controller:updateFixed({ { type = "frobnicate" } })
  end, "unknown events are rejected")
  Assert.isTrue(tostring(err):find("frobnicate", 1, true) ~= nil, "the rejection names the event")
  Assert.isTrue(nativeStatus(controller).open, "a rejected event closes nothing")
  Assert.isNil(controller:takeIntent(), "a rejected event emits nothing")

  local dismissed = nativeController()
  dismissed:updateFixed({ { type = "dismiss" }, { type = "confirm" } })
  Assert.deepEqual(dismissed:takeResult(), { kind = "closed" }, "dismiss wins over a same-batch confirm")
  Assert.isNil(dismissed:takeResult(), "the close reports exactly once")

  local pointed = nativeController({ hitTarget = { kind = "slot", slot = 1 } })
  pointed:updateFixed({ { type = "dismiss" }, { type = "pointer_down", pointerId = "p", x = 1, y = 1 } })
  Assert.deepEqual(pointed:takeResult(), { kind = "closed" }, "dismiss wins over same-batch pointer input")
  Assert.isNil(pointed:takeIntent(), "dismiss emits no intent")

  local armed = nativeController({ layout = v3Layout() })
  armed:updateFixed({ { type = "confirm" } })
  armed:updateFixed({ { type = "confirm" } })
  Assert.notNil(nativeStatus(armed).menuPress, "setup arms the menu press")
  armed:updateFixed({ { type = "pointer_cancel" }, { type = "menu" }, { type = "pointer_scroll" } })
  Assert.notNil(nativeStatus(armed).menuPress, "ignored input never hurries the armed entry")
  Assert.isNil(armed:takeIntent(), "ignored input dispatches nothing early")
  for _ = 1, 6 do
    armed:updateFixed({})
  end
  Assert.deepEqual(
    armed:takeIntent(),
    { kind = "summary", slot = 0, partyRevision = 11 },
    "the armed entry still dispatches exactly once on its own cadence"
  )
  Assert.isNil(armed:takeIntent(), "the armed entry never dispatches twice")
end

-- Source tick order: a party revision change reconciles staged menus
-- before anything else runs, a held press consumes its own tick, and a
-- prompt cancellation returns to the arming menu without publishing.
function T.fixed_tick_preserves_source_order_across_revision_press_and_prompt()
  local controller, _, control = nativeController()
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the context menu")
  control.setSpecs({ [1] = { heldItem = "POTION" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.isNil(controller:takeIntent(), "the reconciling tick never acts on the rebuilt menu")
  Assert.equal(nativeStatus(controller).state, "context", "the menu rebuilds from the live record")
  Assert.isTrue(nativeStatus(controller).menu ~= nil, "the rebuilt menu stays usable")

  local footer = nativeController()
  footer:updateFixed({ { type = "cancel" } })
  Assert.notNil(nativeStatus(footer).cancelPress, "setup arms the footer press")
  footer:updateFixed({ { type = "confirm" } })
  Assert.isNil(footer:takeResult(), "a held press consumes its own tick")
  Assert.isTrue(nativeStatus(footer).open, "a held press closes nothing early")
  for _ = 1, 5 do
    footer:updateFixed({})
  end
  Assert.deepEqual(footer:takeResult(), { kind = "closed" }, "the held press still closes on its own tick")

  local confirming = nativeController({ specs = { [1] = { heldItem = "SITRUS_BERRY" } } })
  confirming:updateFixed({ { type = "confirm" } })
  confirming:updateFixed({ { type = "navigate", direction = "down" } })
  confirming:updateFixed({ { type = "navigate", direction = "down" } })
  confirming:updateFixed({ { type = "confirm" } })
  pressThrough(confirming)
  Assert.equal(nativeStatus(confirming).state, "item_context", "setup opens the item submenu")
  confirming:updateFixed({ { type = "confirm" } })
  pressThrough(confirming)
  Assert.equal(nativeStatus(confirming).state, "confirm", "setup opens the yes/no prompt")
  confirming:updateFixed({ { type = "cancel" } })
  Assert.equal(nativeStatus(confirming).state, "confirm", "prompt cancel waits through its confirmation interval")
  Assert.isNil(confirming:takeIntent(), "prompt cancellation publishes nothing yet")
  for _ = 1, 9 do
    confirming:updateFixed({})
  end
  Assert.equal(nativeStatus(confirming).state, "item_context", "the confirmed no returns to the arming menu")
  Assert.isNil(confirming:takeIntent(), "prompt cancellation publishes nothing")
  Assert.isNil(confirming:takeResult(), "prompt cancellation completes nothing")
end

-- Retail item-use effects (party_menu_items.c HPRestore): the recovery
-- sound plays once at completion start, the bar climbs 1 HP per tick,
-- then the restoration copy shows over the preserved target pick.
function T.item_use_animates_the_bar_with_sound_before_its_message()
  local sounds = {}
  local controller, _, control = nativeController({
    context = "item_target",
    item = { key = "POTION", bagRevision = 7 },
    specs = { [1] = { currentHp = 10, maxHp = 20 } },
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  local intent = assert(controller:takeIntent(), "the target selection emits its use")
  Assert.equal(intent.slot, 0)
  drainSounds(sounds)
  -- Advance the model like a committed publication would: the live view
  -- already carries the final total while the animating copy climbs from
  -- its entry HP.
  control.setSpecs({ [1] = { currentHp = 20, maxHp = 20 } })
  controller:completeAction({
    kind = "changed",
    sound = "SEQ_SE_DP_KAIFUKU",
    feedback = {
      slots = { { slot = 0, hpBefore = 10, hpAfter = 20 } },
      textKey = "hp_restored",
      bindings = { amount = 10 },
    },
    message = { templateKey = "hpRestored", displayName = "MON0", quantities = { 10 } },
  })
  Assert.equal(nativeStatus(controller).state, "item_use_anim", "the HP delta arms the bar animation")
  Assert.deepEqual(sounds, { "SEQ_SE_DP_KAIFUKU" }, "the completion sounds once at its start")
  Assert.equal(nativeStatus(controller).view.slots[1].currentHp, 10, "the bar starts from its entry HP")
  for _ = 1, 5 do
    controller:updateFixed({})
    Assert.equal(nativeStatus(controller).state, "item_use_anim", "the bar still climbs")
  end
  Assert.equal(nativeStatus(controller).view.slots[1].currentHp, 15, "the bar climbs 1 HP per tick")
  for _ = 1, 5 do
    controller:updateFixed({})
  end
  Assert.equal(nativeStatus(controller).state, "message", "the reached target shows its copy")
  Assert.equal(nativeStatus(controller).view.slots[1].currentHp, 20, "the bar rests at its committed total")
  Assert.equal(nativeStatus(controller).message.templateKey, "hpRestored")
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "browse", "acknowledgement restores past the retired revision")
  Assert.deepEqual(sounds, { "SEQ_SE_DP_KAIFUKU" }, "the animation sounds exactly once")
end

local function levelUpStats()
  return {
    before = { maxHp = 20, attack = 10, defense = 11, specialAttack = 12, specialDefense = 13, speed = 14 },
    after = { maxHp = 22, attack = 11, defense = 11, specialAttack = 13, specialDefense = 14, speed = 16 },
  }
end

-- Parks an item-target controller in waiting_action over slot 0.
local function parkedItemTarget(sounds)
  local controller, _, control = nativeController({
    context = "item_target",
    item = { key = "RARE_CANDY", bagRevision = 7 },
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(controller:takeIntent().slot, 0, "the target selection emits its use")
  drainSounds(sounds)
  control.setSpecs({})
  return controller
end

function T.level_up_stats_pages_advance_on_a_b_and_touch_then_continue()
  for _, advance in ipairs({
    { type = "confirm" },
    { type = "cancel" },
    { type = "pointer_down", pointerId = "p", x = 3, y = 3 },
  }) do
    local sounds = {}
    local controller = parkedItemTarget(sounds)
    controller:completeAction({
      kind = "changed",
      message = { templateKey = "levelUp", displayName = "MON0", quantities = { 6 } },
      levelUpStats = levelUpStats(),
      continues = true,
    })
    Assert.equal(nativeStatus(controller).state, "message", "the level-up message shows first")
    controller:updateFixed({ { type = "confirm" } })
    local gains = nativeStatus(controller)
    Assert.equal(gains.state, "level_up_stats", "the acknowledged message opens the stats window")
    Assert.equal(gains.levelUpStats.page, "gains")
    Assert.equal(gains.levelUpStats.after.speed, 16)
    Assert.equal(gains.message.templateKey, "levelUp", "the level-up message stays under the window")
    Assert.deepEqual(sounds, {}, "opening the window is silent")
    controller:updateFixed({ advance })
    Assert.equal(nativeStatus(controller).levelUpStats.page, "totals", "the next input shows the new totals")
    Assert.deepEqual(sounds, { "SEQ_SE_DP_SELECT" }, "the page change plays select")
    Assert.isNil(controller:takeIntent(), "nothing continues while the window is open")
    controller:updateFixed({ advance })
    Assert.deepEqual(sounds, { "SEQ_SE_DP_SELECT", "SEQ_SE_DP_SELECT" }, "closing plays select")
    local closed = nativeStatus(controller)
    Assert.equal(closed.state, "waiting_action", "the continued outcome re-parks")
    Assert.isNil(closed.levelUpStats, "the window closes")
    Assert.isNil(closed.message, "the message clears with the window")
    Assert.deepEqual(controller:takeIntent(), { kind = "continue", slot = 0 })
    Assert.isNil(controller:takeIntent(), "the continue intent yields once")
  end
end

function T.continued_outcome_reparks_and_the_next_outcome_restores_browse()
  local sounds = {}
  local controller = parkedItemTarget(sounds)
  controller:completeAction({ kind = "changed", continues = true })
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  Assert.deepEqual(controller:takeIntent(), { kind = "continue", slot = 0 })
  controller:completeAction({
    kind = "changed",
    message = { templateKey = "learned", displayName = "MON0", moveNames = { "TACKLE" } },
    continues = true,
  })
  Assert.equal(nativeStatus(controller).state, "message")
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(controller:takeIntent(), { kind = "continue", slot = 0 }, "the message precedes the next continue")
  controller:completeAction({ kind = "changed" })
  Assert.equal(nativeStatus(controller).state, "browse", "a final outcome restores past the retired revision")
end

function T.question_outcome_answers_yes_no_and_cancel()
  for _, case in ipairs({
    { events = { { type = "confirm" } }, choice = "yes" },
    { events = { { type = "navigate", direction = "down" }, { type = "confirm" } }, choice = "no" },
    { events = { { type = "cancel" } }, choice = "no" },
  }) do
    local sounds = {}
    local controller = parkedItemTarget(sounds)
    controller:completeAction({
      kind = "changed",
      question = { templateKey = "learnMove", displayName = "MON0", moveNames = { "TACKLE" } },
    })
    -- The three-page question prints every page with no prompt;
    -- each acknowledgement turns one page with the continue sound,
    -- and acknowledging the last page opens the prompt over it.
    for page = 1, 3 do
      local paging = nativeStatus(controller)
      Assert.equal(paging.state, "message", "page " .. page .. " waits for acknowledgement")
      Assert.equal(paging.messagePage, page)
      Assert.isNil(paging.prompt, "the prompt waits for the last page acknowledgement")
      local before = #sounds
      controller:updateFixed({ { type = "confirm" } })
      if page < 3 then
        Assert.deepEqual({ sounds[before + 1] }, { "SEQ_SE_DP_SELECT" }, "turning a page plays the continue sound")
      end
    end
    local asking = nativeStatus(controller)
    Assert.equal(asking.state, "confirm", "acknowledging the last page opens the owned prompt")
    Assert.equal(asking.messagePage, 3, "the prompt opens over the last page")
    Assert.equal(asking.message.templateKey, "learnMove", "the question stays visible with its prompt")
    for _, event in ipairs(case.events) do
      controller:updateFixed({ event })
    end
    for _ = 1, 12 do
      controller:updateFixed({})
    end
    local answered = nativeStatus(controller)
    Assert.equal(answered.state, "waiting_action", "the answer re-parks")
    Assert.isNil(answered.prompt, "the prompt closes")
    Assert.isNil(answered.message)
    Assert.deepEqual(controller:takeIntent(), { kind = "answer", slot = 0, choice = case.choice })
  end
end

function T.resume_option_emits_a_continue_intent_over_the_slot()
  local controller = nativeController({ resume = { slot = 1 } })
  Assert.isNil(controller:takeIntent(), "the intent waits for the first interactive tick")
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "waiting_action")
  Assert.deepEqual(controller:takeIntent(), { kind = "continue", slot = 1 })
  controller:completeAction({ kind = "no_op" })
  Assert.equal(nativeStatus(controller).state, "browse", "the resumed dialogue restores browse")
  Assert.equal(nativeStatus(controller).cursorNode, 1)
end

-- Battle child hosting steps the party controller at the accelerated
-- source rate while decorative icons must hold their 1x cadence: the
-- cosmetic step scales icon advancement (1/speed) while the logic tick
-- still advances once per call, so presses, swaps, slides, and HP
-- animation keep their full pace.
function T.cosmetic_step_decouples_icon_cadence_from_logic_ticks()
  local single, _, _ = newController()
  for _ = 1, 8 do
    single:updateFixed({})
  end
  local singleStatus = status(single)
  local quadruple, _, _ = newController()
  for _ = 1, 32 do
    quadruple:updateFixed({}, 0.25)
  end
  local quadStatus = status(quadruple)
  Assert.equal(quadStatus.anim.tick, singleStatus.anim.tick, "icons share their cadence over equal real time")
  Assert.deepEqual(
    quadStatus.anim.sequenceTicks,
    singleStatus.anim.sequenceTicks,
    "per-slot icon phases share their cadence"
  )
  Assert.equal(quadruple._tick, 32, "logic still advances once per source tick")
  Assert.equal(single._tick, 8, "single-rate logic advances once per tick")
  Assert.isTrue(quadStatus.anim.tick % 1 == 0, "exposed icon ticks stay integral for the renderer")
  for _, sequenceTick in ipairs(quadStatus.anim.sequenceTicks) do
    Assert.isTrue(sequenceTick % 1 == 0, "exposed sequence ticks stay integral")
  end
end

function T.default_cosmetic_step_preserves_single_rate_cadence()
  local defaulted, _, _ = newController()
  for _ = 1, 8 do
    defaulted:updateFixed({})
  end
  local explicit, _, _ = newController()
  for _ = 1, 8 do
    explicit:updateFixed({}, 1)
  end
  Assert.deepEqual(status(explicit).anim, status(defaulted).anim, "an omitted step matches single rate")
end

function T.icon_sequence_restarts_align_with_hp_changes_in_cosmetic_time()
  local controller, _, model = newController()
  for _ = 1, 4 do
    controller:updateFixed({}, 0.5)
  end
  Assert.equal(status(controller).anim.tick, 2, "fractional steps accumulate")
  -- Drop the first slot into the yellow zone: its sequence restarts at
  -- zero in cosmetic time while steady slots keep their rhythm.
  local changed = slots(2)
  changed[1].currentHp = 5
  model.setSlots(changed)
  controller:updateFixed({}, 0.5)
  local anim = status(controller).anim
  Assert.equal(anim.sequenceTicks[1], 0, "the changed slot restarts its icon phase")
  Assert.equal(anim.sequenceTicks[2], 2, "steady slots keep their cosmetic phase")
end

-- Published-surface menu flow: the layout handed to the controller carries
-- the resolved menu snapshot for the open menu and no separate menu hit
-- walk, so navigation, pointer targets, and press phases can only come
-- from that snapshot. The surface is rebuilt from the controller status
-- exactly as the host plan rebuilds it before publication.
local MenuSurface = require("libs.ui.src.MenuSurface")

local function surfaceManifest()
  local manifest = PartyPresentationFixture.manifest()
  local contextMenu = assert(manifest.contextMenu, "the fixture manifest carries context menus") --[[@as table<string, unknown>]]
  local function role(background)
    return {
      foreground = { r = 250, g = 250, b = 250 },
      shadow = { r = 80, g = 80, b = 80 },
      background = background,
    }
  end
  contextMenu["textRoles"] = {
    command = {
      raised = role({ r = 64, g = 64, b = 64 }),
      depressed = role({ r = 16, g = 16, b = 16 }),
    },
    field = {
      raised = role({ r = 80, g = 72, b = 64 }),
      depressed = role({ r = 24, g = 24, b = 24 }),
    },
    cancel = {
      raised = role({ r = 96, g = 88, b = 80 }),
      depressed = role({ r = 32, g = 32, b = 32 }),
    },
  }
  return manifest
end

local function partyMenuSurfaceModule()
  local ok, surface = pcall(require, "libs.hgss.src.ui.PartyMenuSurface")
  Assert.isTrue(ok, "the party menu projection is missing: " .. tostring(surface))
  return surface
end

---@param manifest table<string, unknown>
---@return table<integer, table<string, unknown>> rows for one generated count section
local function menuRows(manifest, count)
  local contextMenu = assert(manifest.contextMenu, "the manifest carries context menus") --[[@as table<string, unknown>]]
  local topLevel = assert(contextMenu["topLevel"], "the manifest carries top-level menus") --[[@as table<integer, unknown>]]
  return assert(topLevel[count], "the manifest carries the requested menu count") --[[@as table<integer, table<string, unknown>>]]
end

local function publishedSurfaceController(opts)
  opts = opts or {}
  local layoutManifest = surfaceManifest()
  local resolvedManifest = opts.surfaceManifest or layoutManifest
  local generated = PartyScreenLayout.resolve({ manifest = layoutManifest, cancellable = true })
  local layout = {
    neighbors = nativeNeighbors(),
    hitTest = function()
      return nil
    end,
    menuLayout = generated.menuLayout,
    promptAnchor = generated.promptAnchor,
    messagePages = generated.messagePages,
  }
  local layoutRecord = layout --[[@as table<string, unknown>]]
  layoutRecord["menuSurface"] = nil
  local controller, calls, control = nativeController({
    layout = layout,
    specs = opts.specs,
    effect = opts.effect,
    actionPolicy = opts.actionPolicy,
  })
  local function syncSurface()
    local shown = controller:status()
    if shown.state == "context" or shown.state == "item_context" or shown.state == "mail_context" then
      layoutRecord["menuSurface"] = partyMenuSurfaceModule().resolve(partyMenuSurfaceModule().prepare(resolvedManifest), {
        kind = shown.state == "context" and "topLevel" or "subcontext",
        entries = shown.menu,
        focused = shown.menuIndex,
        pressed = shown.menuPress,
        slot = shown.menuSlot,
        revision = shown.view.revision,
      })
      control.menuInteraction:publish(layoutRecord["menuSurface"])
    else
      layoutRecord["menuSurface"] = nil
      control.menuInteraction:publish(nil)
    end
    return layoutRecord["menuSurface"]
  end
  return controller, calls, control, syncSurface, resolvedManifest
end

function T.menu_navigation_follows_the_published_graph_not_the_layout_records()
  local sounds = {}
  local variant = surfaceManifest()
  menuRows(variant, 4)[1]["left"] = 4
  local controller, _, _, syncSurface = publishedSurfaceController({
    surfaceManifest = variant,
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the context menu")
  Assert.equal(#nativeStatus(controller).menu, 4, "setup opens the four-entry menu")
  Assert.notNil(syncSurface(), "the published layout carries the open menu surface")
  drainSounds(sounds)
  controller:updateFixed({ { type = "navigate", direction = "left" } })
  Assert.equal(
    nativeStatus(controller).menuIndex,
    4,
    "left follows the published graph link, not the layout record link"
  )
  Assert.deepEqual(sounds, { SELECT_SOUND }, "a real graph move sounds once")
  controller:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(nativeStatus(controller).menuIndex, 2, "right follows the published graph link")
end

function T.pointer_targets_come_from_the_published_surface_touch_rects()
  local variant = surfaceManifest()
  local first = menuRows(variant, 4)[1]
  local touch = assert(first["touch"], "the variant row carries its touch target") --[[@as table<string, unknown>]]
  touch["bottom"] = touch["bottom"] --[[@as number]] + 12
  local controller, _, _, syncSurface = publishedSurfaceController({ surfaceManifest = variant })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the context menu")
  local surface = syncSurface()
  local hitTarget = MenuSurface.hitTest(surface, 10, 60)
  Assert.notNil(hitTarget)
  Assert.equal(
    hitTarget.id,
    "entry:1",
    "the widened published touch target owns the strip below the first frame"
  )
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = 10, y = 60 } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "p", x = 10, y = 60 } })
  local armed = nativeStatus(controller).menuPress ---@type any
  Assert.notNil(armed, "a tap inside the published touch target arms the press")
  Assert.equal(armed.index, 1, "the tap captures the row its published target owns")
  pressThrough(controller)
  Assert.deepEqual(controller:takeIntent(), { kind = "summary", slot = 0, partyRevision = 11 })

  local dragged, _, _, syncDragged = publishedSurfaceController({ surfaceManifest = variant })
  dragged:updateFixed({ { type = "confirm" } })
  syncDragged()
  dragged:updateFixed({ { type = "pointer_down", pointerId = "p", x = 10, y = 30 } })
  dragged:updateFixed({ { type = "pointer_up", pointerId = "p", x = 10, y = 80 } })
  Assert.isNil(nativeStatus(dragged).menuPress, "releasing over a different row arms nothing")
  for _ = 1, 6 do
    dragged:updateFixed({})
  end
  Assert.isNil(dragged:takeIntent(), "a press released over a different row dispatches nothing")
end

function T.held_pointer_never_activates_after_the_surface_identity_changes()
  local controller, _, control, syncSurface = publishedSurfaceController()
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the context menu")
  local before = syncSurface()
  controller:updateFixed({ { type = "pointer_down", pointerId = "p", x = 10, y = 30 } })
  control.setSpecs({ [1] = { heldItem = "POTION" } })
  -- The retained view revision only advances when facts refresh, as the
  -- host tick does before mapping input; refresh before republishing.
  controller:refreshFacts()
  local after = syncSurface()
  Assert.isTrue(
    assert(surfaceTarget(after, "entry:1").identity) ~= assert(surfaceTarget(before, "entry:1").identity),
    "the rebuilt surface carries a new row identity after the party change"
  )
  controller:updateFixed({ { type = "pointer_up", pointerId = "p", x = 10, y = 30 } })
  Assert.isNil(nativeStatus(controller).menuPress, "the held press never arms against the rebuilt surface")
  for _ = 1, 6 do
    controller:updateFixed({})
  end
  Assert.isNil(controller:takeIntent(), "the stale held press dispatches nothing")
  Assert.equal(nativeStatus(controller).state, "context", "the rebuilt menu stays open")
end

function T.menu_press_cadence_publishes_phases_matching_the_surface_frames()
  local sounds = {}
  local controller, _, _, syncSurface, manifest = publishedSurfaceController({
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  syncSurface()
  drainSounds(sounds)
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(sounds, { SELECT_SOUND }, "arming sounds once at initiation")
  local frames = assert(manifest.contextMenu, "the manifest carries context menus").frames --[[@as table<string, unknown>]]
  local standard = assert(frames["standard"], "the manifest carries standard frames") --[[@as table<string, unknown>]]
  local function rowOneSurface()
    local ops = surfaceOps(syncSurface())
    return ops[2].visual, ops[3].role
  end
  local visual, role = rowOneSurface()
  Assert.equal(visual, standard["selected"], "the arm frame shows the selected frame")
  Assert.equal(role, "command:depressed", "the arm frame keeps depressed ink")
  for _ = 1, 3 do
    Assert.equal(nativeStatus(controller).menuPress.phase, "armed", "status reads never advance the press")
  end
  local expected = {
    { phase = "pressed", frame = "pressed", treatment = "raised" },
    { phase = "pressed", frame = "pressed", treatment = "raised" },
    { phase = "selected", frame = "selected", treatment = "depressed" },
    { phase = "selected", frame = "selected", treatment = "depressed" },
  }
  for step, case in ipairs(expected) do
    controller:updateFixed({})
    Assert.equal(nativeStatus(controller).menuPress.phase, case.phase, "post-arm tick " .. step .. " phase")
    local stepVisual, stepRole = rowOneSurface()
    Assert.equal(stepVisual, standard[case.frame], "post-arm tick " .. step .. " frame")
    Assert.equal(stepRole, "command:" .. case.treatment, "post-arm tick " .. step .. " ink")
    Assert.isNil(controller:takeIntent(), "post-arm tick " .. step .. " dispatches nothing")
  end
  controller:updateFixed({})
  Assert.isNil(nativeStatus(controller).menuPress, "the fifth post-arm tick clears the press")
  Assert.deepEqual(
    controller:takeIntent(),
    { kind = "summary", slot = 0, partyRevision = 11 },
    "the fifth post-arm tick dispatches exactly once"
  )
  Assert.isNil(controller:takeIntent(), "the gated entry dispatches exactly once")
  Assert.deepEqual(sounds, { SELECT_SOUND }, "the whole press sounds exactly once")
end

function T.quit_press_uses_the_same_surface_cadence_with_one_cancel_cue()
  local sounds = {}
  local controller, _, _, syncSurface = publishedSurfaceController({
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "context", "setup opens the context menu")
  syncSurface()
  for _ = 1, 3 do
    controller:updateFixed({ { type = "navigate", direction = "down" } })
  end
  Assert.equal(nativeStatus(controller).menuIndex, 4, "setup focuses the quit row")
  drainSounds(sounds)
  syncSurface()
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(sounds, { CANCEL_SOUND }, "the quit row sounds its single cancel cue at initiation")
  local surface = syncSurface()
  Assert.equal(surfaceOps(surface)[12].role, "cancel:depressed", "the armed quit row keeps depressed cancel ink")
  for _ = 1, 4 do
    controller:updateFixed({})
    Assert.equal(nativeStatus(controller).state, "context", "the quit press waits for its final tick")
    Assert.isNil(controller:takeIntent(), "the quit press dispatches nothing early")
  end
  controller:updateFixed({})
  Assert.equal(nativeStatus(controller).state, "browse", "the fifth tick returns to browse")
  Assert.isNil(controller:takeIntent(), "quitting dispatches no intent")
  Assert.isNil(controller:takeResult(), "quitting completes nothing")
  Assert.deepEqual(sounds, { CANCEL_SOUND }, "the quit press sounds exactly once in total")
end

-- The per-open menu interaction is composed explicitly by the screen
-- that owns the controller: constructing a controller without one
-- fails instead of creating or adopting a competing owner.
function T.a_controller_without_an_injected_menu_interaction_fails_to_construct()
  Assert.throws(function()
    return PartyScreenController.new({
      context = "browse",
      model = {
        refresh = function()
          return { revision = 3, slots = slots(2) }
        end,
      },
      layout = function()
        return fakeLayout(nil)
      end,
      swap = {
        partyRevision = function()
          return 1
        end,
        swapPartyMons = function() end,
      },
      actionPolicy = silentPolicy(),
      promptShape = {
        width = 48,
        height = 32,
        yes = { normal = {}, selected = {} },
        no = { normal = {}, selected = {} },
      },
    })
  end, "the per-open menu interaction is injected explicitly, never created or adopted as a fallback")
end


-- Sacred Ash visits every fainted slot in order: each slot climbs one HP per
-- tick, then its own revived message waits for acknowledgement before the
-- next slot arms. One committed outcome carries every slot and its bag spend.
function T.revive_all_animates_each_slot_with_its_own_message()
  local sounds = {}
  local controller = nativeController({
    context = "revive_all",
    item = { key = "SACRED_ASH", bagRevision = 7 },
    specs = {
      [1] = { currentHp = 20, maxHp = 20 },
      [2] = { currentHp = 20, maxHp = 20 },
      [3] = { currentHp = 20, maxHp = 20 },
    },
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  Assert.equal(nativeStatus(controller).state, "waiting_action", "the revive-all context waits for its commit")
  controller:completeAction({
    kind = "changed",
    sound = "SEQ_SE_DP_KAIFUKU",
    feedback = {
      slots = {
        { slot = 0, hpBefore = 0, hpAfter = 3 },
        { slot = 2, hpBefore = 0, hpAfter = 2 },
      },
      textKey = "sacred_ash",
      bindings = { item = "SACRED_ASH" },
    },
    slotMessages = {
      { slot = 0, message = { templateKey = "revived", displayName = "MON0" } },
      { slot = 2, message = { templateKey = "revived", displayName = "MON2" } },
    },
    continues = true,
  })
  Assert.equal(nativeStatus(controller).state, "item_use_anim", "the revived slots arm their HP animation")
  Assert.equal(nativeStatus(controller).cursorNode, 0, "the cursor visits the first revived slot")
  Assert.deepEqual(sounds, { "SEQ_SE_DP_KAIFUKU" }, "the first slot starts with the recovery sound")
  for _ = 1, 3 do
    controller:updateFixed({})
  end
  local firstMessage = nativeStatus(controller)
  Assert.equal(firstMessage.state, "message", "the first revived slot prints its message")
  Assert.equal(firstMessage.message.templateKey, "revived")
  Assert.equal(firstMessage.message.displayName, "MON0")
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(nativeStatus(controller).state, "item_use_anim", "acknowledgement advances to the next slot")
  controller:updateFixed({})
  Assert.equal(nativeStatus(controller).cursorNode, 2, "the cursor moves to the next fainted slot")
  Assert.equal(#sounds, 2, "the next slot starts with its own recovery sound")
  for _ = 1, 2 do
    controller:updateFixed({})
  end
  local secondMessage = nativeStatus(controller)
  Assert.equal(secondMessage.state, "message", "the second revived slot prints its own message")
  Assert.equal(secondMessage.message.displayName, "MON2")
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({})
  local intent = controller:takeIntent()
  Assert.notNil(intent, "the finished sequence continues the flow")
  Assert.equal(intent.kind, "continue", "the finished sequence parks one continue intent")
end

return { tests = T }
