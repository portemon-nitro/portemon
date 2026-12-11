-- The concrete party-screen application owns its icon-preparation wait: it
-- reports pending/error preparation instead of normal selection input,
-- stays cancellable while waiting, discards held activation received
-- before readiness, and releases its preparation interest exactly once on
-- close or disposal. Swaps and close results keep their existing meaning
-- once preparation is ready.

local Assert = require("tests.support.Assert")
local PartyPresentationFixture = require("tests.support.PartyPresentationFixture")
local PartyScreenState = require("game.hgss.src.field.PartyScreenState")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local function fakeCatalog()
  return {
    species = function(_)
      return { name = "Chikorita", genderRatio = 127 }
    end,
    item = function(_, item)
      assert(item == "NONE")
      return { name = "None" }
    end,
    iconSelection = function(_, mon)
      return mon.species .. "/f" .. mon.form
    end,
  }
end

local function fakeService(calls)
  local catalog = fakeCatalog()
  return {
    partyCount = function(_)
      return 2
    end,
    partyRevision = function(_)
      return 1
    end,
    partyMon = function(_)
      return {
        species = "CHIKORITA",
        form = 0,
        isEgg = false,
        personality = 0,
        nickname = "CHIKO",
        heldItem = "NONE",
        moves = { { move = "TACKLE", pp = 35, ppUps = 0 } },
        condition = { currentHp = 20, effects = {} },
      }
    end,
    partyMonDerived = function(_)
      return { maxHp = 20, level = 5 }
    end,
    catalog = function(_)
      return catalog
    end,
    swapPartyMons = function(_, a, b)
      calls.swaps[#calls.swaps + 1] = { a, b }
    end,
  }
end

---@param ready boolean
---@param failure string?
---@param calls table<string, unknown>
---@return PartyScreenState state
---@return table<string, fun(): integer> probes
local function sourceManifest()
  local panels = {}
  local origins = { { 0, 0 }, { 128, 8 }, { 0, 48 }, { 128, 56 }, { 0, 96 }, { 128, 104 } }
  for slot, origin in ipairs(origins) do
    panels[slot] = {
      origin = { x = origin[1], y = origin[2] },
      size = { width = 128, height = 48 },
    }
  end
  local function dpadBox(up, down, leftNeighbor, rightNeighbor)
    return {
      left = 0,
      top = 0,
      width = 0,
      height = 0,
      up = up,
      down = down,
      leftNeighbor = leftNeighbor,
      rightNeighbor = rightNeighbor,
    }
  end
  local function touch(top, bottom, left, right)
    return { top = top, bottom = bottom, left = left, right = right }
  end
  return {
    panels = panels,
    windows = {
      message = { x = 16, y = 168, width = 160, height = 16 },
      context = { x = 152, y = 120, width = 96, height = 64 },
      prompt = { x = 200, y = 80 },
    },
    navigation = {
      dpad = {
        default = {
          dpadBox(7, 2, 7, 1),
          dpadBox(7, 3, 0, 2),
          dpadBox(0, 4, 1, 3),
          dpadBox(1, 5, 2, 4),
          dpadBox(2, 7, 3, 5),
          dpadBox(3, 7, 4, 7),
          dpadBox(0, 0, 0, 0),
          dpadBox(5, 1, 5, 0),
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
    contextMenu = {
      topLevel = PartyPresentationFixture.manifest().contextMenu.topLevel,
      subcontext = PartyPresentationFixture.manifest().contextMenu.subcontext,
      frames = PartyPresentationFixture.manifest().contextMenu.frames,
      textRoles = {
        command = {
          raised = {
            foreground = { r = 248, g = 248, b = 248 },
            shadow = { r = 136, g = 136, b = 136 },
            background = { r = 64, g = 64, b = 64 },
          },
          depressed = {
            foreground = { r = 255, g = 255, b = 255 },
            shadow = { r = 80, g = 80, b = 80 },
            background = { r = 16, g = 16, b = 16 },
          },
        },
        field = {
          raised = {
            foreground = { r = 144, g = 192, b = 248 },
            shadow = { r = 40, g = 80, b = 160 },
            background = { r = 64, g = 64, b = 64 },
          },
          depressed = {
            foreground = { r = 160, g = 208, b = 255 },
            shadow = { r = 32, g = 64, b = 144 },
            background = { r = 16, g = 16, b = 16 },
          },
        },
        cancel = {
          raised = {
            foreground = { r = 248, g = 248, b = 248 },
            shadow = { r = 136, g = 136, b = 136 },
            background = { r = 64, g = 64, b = 64 },
          },
          depressed = {
            foreground = { r = 255, g = 255, b = 255 },
            shadow = { r = 80, g = 80, b = 80 },
            background = { r = 16, g = 16, b = 16 },
          },
        },
      },
    },
  }
end

---@param species string
---@param form integer?
local function monRecord(species, form)
  return {
    species = species,
    form = form or 0,
    isEgg = false,
    personality = 0,
    nickname = species,
    heldItem = "NONE",
    moves = { { move = "TACKLE", pp = 35, ppUps = 0 } },
    condition = { currentHp = 20, effects = {} },
  }
end

-- A live party service with observable reads: settable members and
-- revision plus a partyMon read counter, so tests can tell one shared
-- projection from two independent rebuilds.
---@param calls table<string, unknown>
---@param members table[]?
local function mutableService(calls, members)
  local catalog = fakeCatalog()
  local revision = 1
  local slots = members or { monRecord("CHIKORITA"), monRecord("CYNDAQUIL") }
  local reads = 0
  local service = {}
  function service:partyCount()
    return #slots
  end
  function service:partyRevision()
    return revision
  end
  function service:partyMon(slot0)
    reads = reads + 1
    return assert(slots[slot0 + 1], "reads address a live member")
  end
  function service:partyMonDerived(_)
    return { maxHp = 20, level = 5 }
  end
  function service:catalog()
    return catalog
  end
  function service:swapPartyMons(a, b)
    calls.swaps[#calls.swaps + 1] = { a, b }
    slots[a + 1], slots[b + 1] = slots[b + 1], slots[a + 1]
    revision = revision + 1
  end
  return {
    service = service,
    reads = function()
      return reads
    end,
    setMon = function(slot0, mon)
      slots[slot0 + 1] = mon
      revision = revision + 1
    end,
    removeSlot = function(slot0)
      table.remove(slots, slot0 + 1)
      revision = revision + 1
    end,
    clear = function()
      for index = #slots, 1, -1 do
        slots[index] = nil
      end
      revision = revision + 1
    end,
  }
end

local function surfaceIdentity(surface)
  local MenuSurface = require("libs.ui.src.MenuSurface")
  for _, target in ipairs(MenuSurface.targets(surface)) do
    if target.id == "entry:1" then
      return target.identity
    end
  end
  return nil
end

local function openParty(ready, failure, calls, screenOptions)
  local preparations = 0
  local cancels = 0
  local service = fakeService(calls)
  local prepareOverride = nil
  local effect = nil
  if screenOptions ~= nil then
    if screenOptions.service ~= nil then
      service = screenOptions.service
    end
    prepareOverride = screenOptions.prepare
    effect = screenOptions.effect
  end
  local measurement = {
    width = 800,
    height = 600,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 800, height = 600 },
      role = "world",
      touch = false,
    }),
    pixelRatio = 1,
    signature = "party-screen-state-test:800x600",
  }
  local state = PartyScreenState.new({
    service = service,
    manifest = sourceManifest(),
    context = screenOptions and screenOptions.context,
    item = screenOptions and screenOptions.item,
    targetPromptKey = screenOptions and screenOptions.targetPromptKey,
    initialFocus = screenOptions and screenOptions.initialFocus,
    selectionOnly = screenOptions and screenOptions.selectionOnly,
    isEligible = screenOptions and screenOptions.isEligible,
    canCancel = screenOptions and screenOptions.canCancel,
    actionPolicy = screenOptions and screenOptions.actionPolicy,
    measureDisplay = function()
      return measurement
    end,
    prepareIcons = function(keys)
      preparations = preparations + 1
      if prepareOverride ~= nil then
        return prepareOverride(keys)
      end
      return ready, failure
    end,
    cancelIconPreparation = function()
      cancels = cancels + 1
    end,
    effect = effect,
  })
  return state,
    {
      preparations = function()
        return preparations
      end,
      cancels = function()
        return cancels
      end,
    }
end

function T.give_resume_intent_waits_for_party_opening_handoff()
  local calls = { swaps = {} }
  local state = openParty(true, nil, calls, {
    context = "give_resume",
    item = { key = "SITRUS_BERRY", bagRevision = 3 },
    initialFocus = 0,
  })
  Assert.isNil(state:takeIntent(), "construction emits no continuation intent")
  for _ = 1, 15 do
    state:updateFixed({})
    state:status()
    Assert.isNil(state:takeIntent(), "opening and settling never emit the continuation")
  end
  state:updateFixed({})
  Assert.deepEqual(
    state:takeIntent(),
    { kind = "give", slot = 0, partyRevision = 1, bagRevision = 3, item = "SITRUS_BERRY" },
    "the first interactive controller update emits the pending operation"
  )
  Assert.isNil(state:takeIntent(), "the wrapper forwards the intent once")
  state:dispose()
end

function T.target_context_exposes_its_required_prompt_key()
  local item = { key = "POTION", bagRevision = 1 }
  for _, case in ipairs({
    { context = "give_target", targetPromptKey = "giveTarget", item = item },
    { context = "item_target", targetPromptKey = "useTarget", item = item },
    { context = "item_target", targetPromptKey = "teachTarget", item = item },
  }) do
    local calls = { swaps = {} }
    local state = openParty(true, nil, calls, case)
    state:updateFixed({})
    Assert.equal(
      state:status().targetPromptKey,
      case.targetPromptKey,
      "target status carries its source prompt identity"
    )
    state:dispose()
  end
end

function T.target_context_rejects_missing_or_mismatched_prompt_keys()
  local item = { key = "POTION", bagRevision = 1 }
  for _, case in ipairs({
    { context = "give_target", item = item },
    { context = "give_target", targetPromptKey = "useTarget", item = item },
    { context = "item_target", item = item },
    { context = "item_target", targetPromptKey = "giveTarget", item = item },
    { context = "item_target", targetPromptKey = "unknown", item = item },
  }) do
    local ok = pcall(function()
      openParty(true, nil, { swaps = {} }, case)
    end)
    Assert.isFalse(ok, "target contexts reject missing or invalid prompt identities")
  end
end

-- Activation held while icons prepare must not select anything: the screen
-- reports pending preparation and stays there until readiness arrives.
function T.opening_waits_for_icon_preparation_before_accepting_selection()
  local calls = { swaps = {} }
  local state, _ = openParty(false, nil, calls)
  state:updateFixed({ { type = "confirm" } })
  local status = state:status()
  Assert.equal(status.preparationState, "pending", "the screen waits for icon preparation before normal input")
  Assert.isNil(status.action, "held activation never selects while preparation is pending")
  Assert.equal(#calls.swaps, 0, "no swap fires before readiness")
  state:dispose()
end

-- A waiting screen publishes its resolved application plan alongside the
-- wait metadata: pending and failed preparation both carry the session
-- plan with its party input role and pane placement, emit no controller
-- action or result, and repeated status reads advance nothing.
function T.waiting_screens_publish_their_resolved_application_plan()
  for _, case in ipairs({
    { ready = false, failure = nil, state = "pending" },
    { ready = false, failure = "icons unavailable", state = "failed" },
  }) do
    local calls = { swaps = {} }
    local screen, probes = openParty(case.ready, case.failure, calls)
    screen:updateFixed({})
    local preparationsBefore = probes.preparations()
    local status = screen:status()
    Assert.equal(status.preparationState, case.state, "a waiting screen reports its " .. case.state .. " preparation")
    Assert.isTrue(status.open, "a waiting screen stays open while " .. case.state)
    Assert.notNil(status.layout, "a waiting screen keeps its wait layout while " .. case.state)
    Assert.notNil(status.presentation, "a waiting screen carries its resolved plan while " .. case.state)
    local plan = assert(status.presentation, "a waiting screen carries its resolved plan")
    Assert.isTrue(
      plan.inputKey == "party" or plan.inputKey == "party-inactive",
      "the wait plan keeps its party input role while " .. case.state
    )
    local panes = assert(plan.panes, "the wait plan carries its resolved panes")
    Assert.isTrue(#panes >= 1, "the wait plan carries its resolved panes while " .. case.state)
    for _, pane in ipairs(panes) do
      local placement = assert(pane.placement, "every wait pane carries its placement")
      Assert.notNil(placement.frame, "every wait pane carries its host frame while " .. case.state)
    end
    if case.state == "failed" then
      Assert.equal(status.preparationError, case.failure, "a failed screen keeps its preparation cause")
    end
    Assert.isNil(status.action, "a waiting screen starts no controller action while " .. case.state)
    Assert.isNil(screen:takeResult(), "a waiting screen completes nothing while " .. case.state)
    screen:status()
    Assert.equal(
      probes.preparations(),
      preparationsBefore,
      "repeated status reads advance no preparation while " .. case.state
    )
    screen:dispose()
  end
end

-- Placement refresh during the wait re-resolves from the canonical
-- controller snapshot instead of the lightweight wait record: the
-- returned plan keeps its party input role and pane placement for both
-- pending and failed preparation, and neither preparation nor controller
-- state advances.
function T.wait_refresh_keeps_canonical_placement_without_advancing_preparation()
  for _, case in ipairs({
    { ready = false, failure = nil, state = "pending" },
    { ready = false, failure = "icons unavailable", state = "failed" },
  }) do
    local calls = { swaps = {} }
    local screen, probes = openParty(case.ready, case.failure, calls)
    screen:updateFixed({})
    local waiting = screen:status()
    local preparationsBefore = probes.preparations()
    local plan = screen:refreshPresentation(waiting)
    Assert.notNil(plan, "wait refresh returns the current plan while " .. case.state)
    Assert.isTrue(
      plan.inputKey == "party" or plan.inputKey == "party-inactive",
      "wait refresh keeps the party input role while " .. case.state
    )
    local panes = assert(plan.panes, "the refreshed plan carries its panes")
    Assert.isTrue(#panes >= 1, "the refreshed plan carries its panes while " .. case.state)
    for _, pane in ipairs(panes) do
      local placement = assert(pane.placement, "every refreshed pane carries its placement")
      Assert.notNil(placement.frame, "every refreshed pane carries its host frame while " .. case.state)
    end
    Assert.equal(probes.preparations(), preparationsBefore, "wait refresh advances no preparation while " .. case.state)
    local reread = screen:status()
    Assert.equal(reread.preparationState, case.state, "wait refresh keeps the " .. case.state .. " preparation")
    Assert.isNil(reread.action, "wait refresh starts no controller action while " .. case.state)
    Assert.isNil(screen:takeResult(), "wait refresh completes nothing while " .. case.state)
    Assert.equal(#calls.swaps, 0, "wait refresh swaps nothing while " .. case.state)
    screen:dispose()
  end
end

-- Closing or disposing a waiting screen drops its preparation interest
-- exactly once; a late readiness arrival cannot reopen or draw it. The
-- same exactly-once release holds for a screen disposed after readiness.
function T.closing_releases_icon_preparation_exactly_once()
  local calls = { swaps = {} }
  local state, probes = openParty(false, nil, calls)
  state:updateFixed({})
  state:dispose()
  Assert.equal(probes.cancels(), 1, "disposal cancels the outstanding preparation exactly once")
  Assert.isNil(state:takeResult(), "disposal reports no close after cancelling")
  local readyCalls = { swaps = {} }
  local readyState, readyProbes = openParty(true, nil, readyCalls)
  readyState:updateFixed({})
  readyState:dispose()
  Assert.equal(readyProbes.cancels(), 1, "disposal releases a finished preparation exactly once")
end

-- A flexible opener for composition tests: readiness may be a fixed
-- value or a flip function, the measurement comes from a live closure,
-- and per-case interface overrides replace whole resolvers.
---@param spec { ready: boolean|fun(): boolean, failure: string?, measure: fun(): table, overrides: table? }
---@param calls table<string, unknown>
local function openManual(spec, calls)
  local preparations = 0
  local cancels = 0
  local readiness = spec.ready
  local state = PartyScreenState.new({
    service = fakeService(calls),
    manifest = sourceManifest(),
    measureDisplay = spec.measure,
    prepareIcons = function(_)
      preparations = preparations + 1
      if type(readiness) == "function" then
        return readiness()
      end
      return readiness, spec.failure
    end,
    cancelIconPreparation = function()
      cancels = cancels + 1
    end,
    overrides = spec.overrides,
  })
  return state,
    {
      preparations = function()
        return preparations
      end,
      cancels = function()
        return cancels
      end,
      setReady = function(ready)
        readiness = ready
      end,
    }
end

local function oneDisplayTopo(width, height)
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    role = "world",
    touch = false,
  })
end

local function dualTopo()
  return ScreenTopology.dualDisplay({
    id = "world",
    rect = { x = 400, y = 100, width = 256, height = 192 },
    role = "world",
    touch = false,
  }, {
    id = "aux",
    rect = { x = 100, y = 300, width = 256, height = 192 },
    role = "auxiliary",
    touch = true,
  })
end

local function displayMeasurement(width, height, topology, signature)
  return {
    width = width,
    height = height,
    topology = topology,
    pixelRatio = 1,
    signature = signature,
  }
end

---@param calls table<string, unknown>
---@param measure fun(): table
---@param overrides table<string, unknown>?
local function openOnDisplay(calls, measure, overrides)
  return openManual({ ready = true, measure = measure, overrides = overrides }, calls)
end

-- The published pane identities with their interaction flags, in plan
-- order: the single-display content plan, the shown overlay plan, and
-- the paired detail/content plan each have one exact shape.
---@param status table<string, unknown>
---@return string
local function paneSignature(status)
  local plan = assert(status.presentation, "a ready status carries its presentation plan")
  local parts = {}
  for _, pane in ipairs(assert(plan.panes, "the plan carries its panes")) do
    parts[#parts + 1] = pane.id .. (pane.interactive and "+" or "-")
  end
  return table.concat(parts, ",")
end

-- The native content geometry that must survive host composition
-- changes: panel rectangles plus the cancel target, as plain data.
---@param status table<string, unknown>
---@return table<string, unknown>
local function nativeGeometry(status)
  local plan = assert(status.presentation, "a ready status carries its presentation plan")
  local content = assert(plan.content, "the plan carries its canonical content")
  return { slotRects = content.slotRects, cancelRect = content.cancelRect }
end

---@param status table<string, unknown>
---@return table<string, unknown> the host frame of the interaction pane
local function contentPaneFrame(status)
  local plan = assert(status.presentation, "a ready status carries its presentation plan")
  for _, pane in ipairs(assert(plan.panes, "the plan carries its panes")) do
    if pane.id == "content" then
      return assert(pane.placement.frame, "the content pane carries its host frame")
    end
  end
  error("the plan carries no content pane", 0)
end

---@param x number
---@param y number
---@param pointerId string
local function tapGesture(x, y, pointerId)
  return {
    { type = "pointer_down", pointerId = pointerId, x = x, y = y },
    { type = "pointer_up", pointerId = pointerId, x = x, y = y },
  }
end

---@param state PartyScreenState
local function drainReveal(state)
  for _ = 1, 20 do
    if state:status().phase == "interactive" then
      -- The handover and its settling tick still drop input; drive only
      -- once the screen forwards.
      state:updateFixed({})
      state:updateFixed({})
      Assert.equal(state:status().phase, "interactive", "the reveal hands over on its fixed recurrence")
      return
    end
    state:updateFixed({})
  end
  Assert.equal(state:status().phase, "interactive", "the reveal hands over on its fixed recurrence")
end

-- Once preparation is ready the existing selection, swap, and close
-- behavior is unchanged. This guards current behavior through the new
-- required collaborators: it passes before and after the wait lands.
function T.ready_preparation_preserves_selection_and_close()
  local calls = { swaps = {} }
  local state, probes = openParty(true, nil, calls)
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  local status = state:status()
  Assert.equal(status.action, "context", "selection input works after readiness")
  Assert.equal(#calls.swaps, 0, "opening the context menu swaps nothing")
  Assert.isNil(state:takeResult(), "opening the context menu completes nothing")
  Assert.equal(probes.cancels(), 0, "nothing cancels while the screen stays open")
  state:dispose()
end

-- A single-display host menu press toggles the detail overlay without
-- touching native content: content-only, then content plus overlay, then
-- content-only again, with identical native geometry and cursor.
function T.single_display_host_menu_toggles_the_detail_overlay_without_touching_native_content()
  local calls = { swaps = {} }
  local measure = function()
    return displayMeasurement(800, 600, oneDisplayTopo(800, 600), "toggle-content:800x600")
  end
  local state, _ = openOnDisplay(calls, measure)
  state:updateFixed({})
  drainReveal(state)
  local before = state:status()
  Assert.equal(paneSignature(before), "content+", "a single-display party starts content-only")
  state:updateFixed({ { type = "menu" } })
  local shown = state:status()
  Assert.equal(paneSignature(shown), "content+,overlay-", "the first host menu press shows the detail overlay")
  state:updateFixed({ { type = "menu" } })
  local hidden = state:status()
  Assert.equal(paneSignature(hidden), "content+", "the second host menu press hides it again")
  Assert.deepEqual(nativeGeometry(shown), nativeGeometry(before), "showing the overlay changes no native geometry")
  Assert.deepEqual(
    nativeGeometry(hidden),
    nativeGeometry(before),
    "hiding the overlay restores the exact native geometry"
  )
  Assert.equal(hidden.cursorNode, before.cursorNode, "the toggle never drives native selection")
  Assert.equal(hidden.action, "browse", "the toggle never starts a native action")
  Assert.isNil(state:takeResult(), "toggling completes nothing")
  state:dispose()
end

-- The toggle consumes only its own menu event: navigation around it
-- lands exactly as it would without the toggle, in either order.
function T.toggle_consumes_only_the_menu_event_and_keeps_batch_order()
  local function openNative()
    local calls = { swaps = {} }
    local measure = function()
      return displayMeasurement(800, 600, oneDisplayTopo(800, 600), "toggle-order:800x600")
    end
    return openOnDisplay(calls, measure)
  end
  local first, _ = openNative()
  first:updateFixed({})
  drainReveal(first)
  first:updateFixed({ { type = "navigate", direction = "down" }, { type = "menu" } })
  local reference, _ = openNative()
  reference:updateFixed({})
  drainReveal(reference)
  reference:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(
    first:status().cursorNode,
    reference:status().cursorNode,
    "navigation before the toggle lands identically"
  )
  Assert.equal(paneSignature(first:status()), "content+,overlay-", "a trailing toggle still shows the overlay")
  local leading, _ = openNative()
  leading:updateFixed({})
  drainReveal(leading)
  leading:updateFixed({ { type = "menu" }, { type = "navigate", direction = "down" } })
  Assert.equal(
    leading:status().cursorNode,
    reference:status().cursorNode,
    "navigation after the toggle lands identically"
  )
  Assert.equal(paneSignature(leading:status()), "content+,overlay-", "a leading toggle still shows the overlay")
  first:dispose()
  reference:dispose()
  leading:dispose()
end

-- A host menu press while a context menu is open changes only overlay
-- visibility: the open menu keeps its entries, focus, and pending state.
function T.host_menu_during_an_open_context_menu_changes_only_visibility()
  local calls = { swaps = {} }
  local measure = function()
    return displayMeasurement(800, 600, oneDisplayTopo(800, 600), "toggle-context:800x600")
  end
  local state, _ = openOnDisplay(calls, measure)
  state:updateFixed({})
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  local opened = state:status()
  Assert.equal(opened.action, "context", "confirming a slot opens the context menu")
  local menuIndex = opened.menuIndex
  local menuCount = opened.menu ~= nil and #opened.menu or 0
  Assert.isTrue(menuCount >= 2, "the open menu carries its entries")
  state:updateFixed({ { type = "menu" } })
  local shown = state:status()
  Assert.equal(paneSignature(shown), "content+,overlay-", "the host menu press shows the overlay above the open menu")
  Assert.equal(shown.action, "context", "the toggle never advances the native menu")
  Assert.equal(shown.menuIndex, menuIndex, "the toggle keeps native menu focus")
  Assert.isTrue(shown.menu ~= nil and #shown.menu == menuCount, "the toggle keeps every menu entry")
  state:updateFixed({ { type = "menu" } })
  local hidden = state:status()
  Assert.equal(paneSignature(hidden), "content+", "toggling off returns to content-only")
  Assert.equal(hidden.action, "context", "hiding the overlay leaves the native menu open")
  Assert.equal(hidden.menuIndex, menuIndex, "hiding the overlay keeps native menu focus")
  state:dispose()
end

-- A visible overlay never steals pointer input: the same tap on the
-- native pane drives the identical controller target whether the overlay
-- is shown or not, and native content carries no host target.
function T.visible_overlay_keeps_pointer_input_on_native_content()
  local function openNative()
    local calls = { swaps = {} }
    local measure = function()
      return displayMeasurement(800, 600, oneDisplayTopo(800, 600), "toggle-pointer:800x600")
    end
    return openOnDisplay(calls, measure)
  end
  local shown, _ = openNative()
  shown:updateFixed({})
  drainReveal(shown)
  shown:updateFixed({ { type = "menu" } })
  Assert.equal(paneSignature(shown:status()), "content+,overlay-", "the overlay under test is actually visible")
  for _, pane in ipairs(assert(shown:status().presentation.panes, "the shown plan carries its panes")) do
    if pane.id == "overlay" then
      Assert.isFalse(pane.interactive, "the visible overlay takes no pointer input")
    end
  end
  local plain, _ = openNative()
  plain:updateFixed({})
  drainReveal(plain)
  local frame = contentPaneFrame(plain:status())
  local x = frame.x + frame.width / 2
  local y = frame.y + frame.height / 2
  shown:updateFixed(tapGesture(x, y, "touch:overlay-tap"))
  plain:updateFixed(tapGesture(x, y, "touch:overlay-tap"))
  local shownStatus = shown:status()
  local plainStatus = plain:status()
  Assert.equal(
    shownStatus.cursorNode,
    plainStatus.cursorNode,
    "the same tap selects the same native target under the overlay"
  )
  Assert.equal(shownStatus.action, plainStatus.action, "the same tap starts the same native action under the overlay")
  Assert.isNil(shownStatus.presentation.content.infoRect, "native content carries no host target")
  shown:dispose()
  plain:dispose()
end

-- Wide, tall, and dual-display compositions always keep both panes: the
-- host menu press changes neither the paired layout nor native state.
function T.paired_layouts_keep_both_panes_when_the_host_menu_arrives()
  local cases = {
    {
      name = "wide",
      width = 1280,
      height = 720,
      topology = function()
        return oneDisplayTopo(1280, 720)
      end,
    },
    {
      name = "tall",
      width = 600,
      height = 1000,
      topology = function()
        return oneDisplayTopo(600, 1000)
      end,
    },
    {
      name = "dual",
      width = 800,
      height = 600,
      topology = dualTopo,
    },
  }
  for _, case in ipairs(cases) do
    local calls = { swaps = {} }
    local measure = function()
      return displayMeasurement(case.width, case.height, case.topology(), "paired:" .. case.name)
    end
    local state, _ = openOnDisplay(calls, measure)
    state:updateFixed({})
    local before = state:status()
    Assert.equal(paneSignature(before), "detail-,content+", "the " .. case.name .. " party pairs detail with content")
    state:updateFixed({ { type = "menu" } })
    local after = state:status()
    Assert.equal(
      paneSignature(after),
      "detail-,content+",
      "the host menu press never hides paired detail on " .. case.name
    )
    Assert.equal(after.cursorNode, before.cursorNode, "the ignored press moves no paired cursor on " .. case.name)
    Assert.equal(after.action, before.action, "the ignored press starts nothing on " .. case.name)
    Assert.isTrue(after.open, "the ignored press closes nothing on " .. case.name)
    Assert.isNil(state:takeResult(), "the ignored press completes nothing on " .. case.name)
    state:dispose()
  end
end

-- A per-case composition without party panes never arms the toggle: the
-- host menu press flows through without changing the custom plan.
function T.custom_compositions_without_party_panes_ignore_the_host_menu()
  local PartyScreenInterface = require("game.hgss.src.field.PartyScreenInterface")
  local interfaces = PartyScreenInterface.defaults(sourceManifest())
  local selection = require("libs.ui.src.ApplicationLayout").selectSurfaces(
    displayMeasurement(800, 600, oneDisplayTopo(800, 600), "custom-placement:800x600")
  )
  local stolen = interfaces.nativeLike({
    measurement = displayMeasurement(800, 600, oneDisplayTopo(800, 600), "custom-placement:800x600"),
    configuration = "nativeLike",
    primary = selection.primary,
    secondary = selection.secondary,
    nativeLikeInterface = interfaces.nativeLike,
  }, { cancellable = true, cursorNode = 0 }).panes[1].placement
  local calls = { swaps = {} }
  local measure = function()
    return displayMeasurement(800, 600, oneDisplayTopo(800, 600), "custom-toggle:800x600")
  end
  local state, _ = openOnDisplay(calls, measure, {
    nativeLike = function(_, _)
      return {
        panes = { { id = "custom", placement = stolen, interactive = true } },
        frames = {},
        content = {},
        inputKey = "party-custom",
        render = function(_, _, _) end,
        mapInput = function(event, _, _)
          return event
        end,
      }
    end,
  })
  state:updateFixed({})
  Assert.equal(paneSignature(state:status()), "custom+", "the override supplies the whole plan")
  local cursorBefore = state:status().cursorNode
  state:updateFixed({ { type = "menu" } })
  local after = state:status()
  Assert.equal(paneSignature(after), "custom+", "the host menu press keeps the custom plan")
  Assert.equal(after.cursorNode, cursorBefore, "the host menu press moves no custom cursor")
  Assert.isTrue(after.open, "the host menu press closes no custom composition")
  state:dispose()
end

-- The toggle waits for icon readiness: menu presses while preparation is
-- pending or failed never arm an overlay, and readiness starts clean.
function T.detail_toggle_waits_for_icon_readiness()
  local ready = false
  local pendingCalls = { swaps = {} }
  local pendingMeasure = function()
    return displayMeasurement(800, 600, oneDisplayTopo(800, 600), "toggle-readiness:800x600")
  end
  local pending, _ = openManual({
    ready = function()
      return ready
    end,
    measure = pendingMeasure,
  }, pendingCalls)
  pending:updateFixed({ { type = "menu" } })
  local waiting = pending:status()
  Assert.equal(waiting.preparationState, "pending", "a pending screen reports its wait")
  Assert.notNil(waiting.presentation, "a pending screen keeps its resolved plan while waiting")
  Assert.equal(paneSignature(waiting), "content+", "a menu press during the wait arms no overlay")
  ready = true
  pending:updateFixed({})
  local clean = pending:status()
  Assert.equal(clean.preparationState, "ready", "readiness arrives normally after the wait")
  Assert.equal(paneSignature(clean), "content+", "a menu press during the wait arms no overlay")
  drainReveal(pending)
  pending:updateFixed({ { type = "menu" } })
  Assert.equal(paneSignature(pending:status()), "content+,overlay-", "the toggle works once preparation is ready")
  pending:dispose()
  local failedCalls = { swaps = {} }
  local failedMeasure = function()
    return displayMeasurement(800, 600, oneDisplayTopo(800, 600), "toggle-failed:800x600")
  end
  local failed, _ = openManual({ ready = false, failure = "icons unavailable", measure = failedMeasure }, failedCalls)
  failed:updateFixed({ { type = "menu" } })
  local failedStatus = failed:status()
  Assert.equal(failedStatus.preparationState, "failed", "a failed screen reports its failure")
  Assert.notNil(failedStatus.presentation, "a failed screen keeps its resolved plan")
  Assert.equal(paneSignature(failedStatus), "content+", "a menu press during failure arms no overlay")
  failed:dispose()
end

-- Reflow and disposal drop only host state: a held press is cancelled
-- across measurement changes, the controller survives, returning to a
-- single-display plan stays valid, and disposal releases exactly once.
function T.reflow_and_disposal_drop_only_host_state()
  local calls = { swaps = {} }
  local current = displayMeasurement(800, 600, oneDisplayTopo(800, 600), "toggle-reflow:native")
  local state, probes = openOnDisplay(calls, function()
    return current
  end)
  state:updateFixed({})
  drainReveal(state)
  state:updateFixed({ { type = "menu" } })
  Assert.equal(paneSignature(state:status()), "content+,overlay-", "the overlay under test is actually visible")
  local frame = contentPaneFrame(state:status())
  local x = frame.x + frame.width / 2
  local y = frame.y + frame.height / 2
  state:updateFixed({ { type = "pointer_down", pointerId = "touch:held", x = x, y = y } })
  local held = state:status()
  current = displayMeasurement(1280, 720, oneDisplayTopo(1280, 720), "toggle-reflow:wide")
  state:updateFixed({})
  local reflowed = state:status()
  Assert.equal(paneSignature(reflowed), "detail-,content+", "reflow presents the paired layout normally")
  Assert.isTrue(reflowed.open, "reflow closes nothing")
  state:updateFixed({ { type = "pointer_up", pointerId = "touch:held", x = x, y = y } })
  local settled = state:status()
  Assert.isTrue(settled.open, "a stale release after reflow closes nothing")
  Assert.isNil(state:takeResult(), "a stale release after reflow completes nothing")
  Assert.equal(settled.action, held.action, "a stale release after reflow starts nothing")
  Assert.equal(settled.cursorNode, held.cursorNode, "a stale release after reflow moves nothing")
  current = displayMeasurement(800, 600, oneDisplayTopo(800, 600), "toggle-reflow:back")
  state:updateFixed({})
  local signature = paneSignature(state:status())
  Assert.isTrue(
    signature == "content+" or signature == "content+,overlay-",
    "returning to single-display stays a valid native-like plan"
  )
  Assert.equal(state:status().cursorNode, held.cursorNode, "reflow moves no native cursor")
  state:dispose()
  state:dispose()
  Assert.equal(probes.cancels(), 1, "double disposal releases preparation exactly once")
  Assert.isNil(state:takeResult(), "disposal reports no close after cancelling")
end

-- After icon readiness the screen reveals through a fixed wipe before
-- accepting input: the first pane advances six steps while the second
-- stays covered, then the second advances six steps while the first stays
-- clear. Status publishes the integer progress both panes render from,
-- and the recurrence is identical on single and paired topologies.
function T.opening_reveals_first_pane_before_second_over_six_steps_each()
  local cases = {
    { name = "single", width = 800, height = 600, topology = oneDisplayTopo(800, 600) },
    { name = "dual", width = 800, height = 600, topology = dualTopo() },
  }
  for _, case in ipairs(cases) do
    local calls = { swaps = {} }
    local measure = function()
      return displayMeasurement(case.width, case.height, case.topology, "opening-order:" .. case.name)
    end
    local state, _ = openOnDisplay(calls, measure)
    state:updateFixed({})
    local ready = state:status()
    Assert.equal(ready.phase, "opening", "the " .. case.name .. " party reveals before accepting input")
    Assert.notNil(ready.opening, "the " .. case.name .. " party publishes its reveal progress")
    local opening = assert(ready.opening, "the " .. case.name .. " party publishes its reveal progress")
    Assert.equal(opening.subStep, 0, "the " .. case.name .. " reveal starts fully covered")
    Assert.equal(opening.mainStep, 0, "the " .. case.name .. " reveal starts fully covered")
    local trajectory = {}
    for _ = 1, 12 do
      state:updateFixed({})
      local now = state:status()
      Assert.equal(now.phase, "opening", "the " .. case.name .. " reveal holds until both panes clear")
      local progress = assert(now.opening, "the " .. case.name .. " reveal keeps publishing progress")
      trajectory[#trajectory + 1] = { sub = progress.subStep, main = progress.mainStep }
    end
    local expected = {}
    for step = 1, 6 do
      expected[#expected + 1] = { sub = step, main = 0 }
    end
    for step = 1, 6 do
      expected[#expected + 1] = { sub = 6, main = step }
    end
    Assert.deepEqual(trajectory, expected, "the " .. case.name .. " reveal covers the first pane before the second")
    state:updateFixed({})
    local interactive = state:status()
    Assert.equal(interactive.phase, "interactive", "the " .. case.name .. " reveal hands over after twelve steps")
    Assert.isNil(interactive.opening, "the handover carries no residual cover")
    state:dispose()
  end
end

-- Navigation, activation, and dismissal sent while the panes are still
-- covered have no effect and are never replayed: the cursor, menu state,
-- and result stay untouched until the reveal completes, and only input
-- sent after the handover acts.
function T.opening_discards_navigation_and_activation_until_reveal_completes()
  local calls = { swaps = {} }
  local state, _ = openParty(true, nil, calls)
  state:updateFixed({})
  Assert.equal(state:status().phase, "opening", "the party reveals before accepting input")
  local cursorBefore = state:status().cursorNode
  local batches = {
    { { type = "navigate", direction = "down" } },
    { { type = "confirm" } },
    { { type = "navigate", direction = "right" } },
    { { type = "cancel" } },
    { { type = "navigate", direction = "up" } },
    { { type = "confirm" } },
    { { type = "navigate", direction = "left" } },
    { { type = "cancel" } },
    { { type = "navigate", direction = "down" } },
    { { type = "confirm" } },
    { { type = "navigate", direction = "down" } },
    { { type = "cancel" } },
    {},
  }
  for _, batch in ipairs(batches) do
    state:updateFixed(batch)
  end
  local settled = state:status()
  Assert.equal(settled.phase, "interactive", "the reveal completes on its fixed recurrence")
  Assert.equal(settled.cursorNode, cursorBefore, "reveal navigation never moves the cursor")
  Assert.equal(settled.action, "browse", "reveal activation never leaves browse")
  Assert.isNil(state:takeResult(), "reveal dismissal completes nothing")
  Assert.equal(#calls.swaps, 0, "reveal input swaps nothing")
  state:updateFixed({})
  Assert.equal(state:status().action, "browse", "discarded input is never replayed on the first interactive tick")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "only post-reveal input acts")
  Assert.isNil(state:takeResult(), "opening the context menu completes nothing")
  state:dispose()
end

-- Closing keeps its existing meaning once the screen is interactive:
-- confirming Cancel reports the host close after the footer press with no
-- additional reveal behavior on the way out.
function T.closing_after_interactive_uses_the_existing_close_path()
  local calls = { swaps = {} }
  local state, probes = openParty(true, nil, calls)
  for _ = 1, 20 do
    local status = state:status()
    if status.phase == "interactive" then
      break
    end
    if status.phase == nil and status.preparationState == "ready" then
      break
    end
    state:updateFixed({})
  end
  for _ = 1, 8 do
    if state:status().cursorNode == "cancel" then
      break
    end
    state:updateFixed({ { type = "navigate", direction = "up" } })
  end
  Assert.equal(state:status().cursorNode, "cancel", "navigation reaches cancel before closing")
  state:updateFixed({ { type = "confirm" } })
  Assert.isNil(state:takeResult(), "the footer press withholds close until its ticks complete")
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local result = state:takeResult()
  Assert.notNil(result, "confirming cancel closes the screen")
  Assert.equal(result.kind, "close", "close keeps its existing host translation")
  local closed = state:status()
  Assert.isTrue(closed.phase == nil or closed.phase ~= "closing", "closing adds no reveal behavior on the way out")
  Assert.isNil(state:takeResult(), "a second take reports nothing further")
  Assert.equal(probes.cancels(), 1, "closing releases the preparation interest exactly once")
  state:dispose()
end

-- Idle ticks share one retained party projection: opening builds it
-- once, and later ticks plus status reads reuse it while the reveal
-- still advances through its fixed cadence to interactive.
function T.idle_ticks_reuse_one_shared_projection_without_rebuilding()
  local calls = { swaps = {} }
  local backing = mutableService(calls)
  local state = openParty(true, nil, calls, { service = backing.service })
  Assert.equal(backing.reads(), 2, "opening projects each member once")
  for _ = 1, 6 do
    state:updateFixed({})
    state:status()
  end
  Assert.equal(backing.reads(), 2, "idle ticks and status reads project nothing new at unchanged revision")
  local waited = state:status()
  Assert.equal(waited.phase, "opening", "the reveal still owns the screen while idle")
  local progress = assert(waited.opening, "the reveal publishes its progress")
  Assert.equal(progress.subStep, 5, "the first pane clears one step per tick")
  Assert.equal(progress.mainStep, 0, "the second pane waits for the first")
  for _ = 1, 20 do
    if state:status().phase == "interactive" then
      break
    end
    state:updateFixed({})
  end
  Assert.equal(state:status().phase, "interactive", "the reveal hands over on its fixed recurrence")
  Assert.equal(backing.reads(), 2, "the whole reveal projects nothing new at unchanged revision")
  state:dispose()
end

-- Icon preparation follows the live party through one shared
-- projection: a form change rebuilds once for the current keys, a stale
-- readiness cannot survive the next change, selection reconciles after a
-- removal, and emptying the party never errors.
function T.preparation_follows_the_live_party_through_one_projection()
  local calls = { swaps = {} }
  local backing = mutableService(calls)
  local seen = {}
  local gate = { ready = false }
  local state = openParty(false, nil, calls, {
    service = backing.service,
    prepare = function(keys)
      seen[#seen + 1] = table.concat(keys, ",")
      return gate.ready
    end,
  })
  state:updateFixed({})
  Assert.equal(state:status().preparationState, "pending", "the screen waits while icons prepare")
  Assert.deepEqual(seen, { "CHIKORITA/f0,CYNDAQUIL/f0" }, "preparation starts from the current keys")
  local readsAfterOpen = backing.reads()
  backing.setMon(0, monRecord("CHIKORITA", 1))
  gate.ready = true
  state:updateFixed({})
  Assert.equal(backing.reads() - readsAfterOpen, 2, "the change projects once through the shared facts")
  Assert.deepEqual(seen[#seen], "CHIKORITA/f1,CYNDAQUIL/f0", "readiness uses the changed keys")
  local ready = state:status()
  Assert.equal(ready.preparationState, "ready", "current keys satisfy readiness")
  Assert.equal(ready.view.slots[1].iconKey, "CHIKORITA/f1", "the shared facts carry the changed member")
  backing.setMon(1, monRecord("TOTODILE"))
  gate.ready = false
  state:updateFixed({})
  Assert.equal(state:status().preparationState, "pending", "a newer change discards the stale readiness")
  gate.ready = true
  state:updateFixed({})
  Assert.deepEqual(seen[#seen], "CHIKORITA/f1,TOTODILE/f0", "re-preparation uses the newest keys")
  Assert.equal(state:status().preparationState, "ready", "the newest keys satisfy readiness")
  drainReveal(state)
  state:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(state:status().cursorNode, 1, "setup focuses the second slot")
  backing.removeSlot(1)
  state:updateFixed({})
  state:updateFixed({})
  local reconciled = state:status()
  Assert.equal(reconciled.cursorNode, 0, "a removed focus reconciles to the live slot")
  Assert.isFalse(reconciled.view.slots[2].occupied, "the shared facts drop the removed member")
  backing.clear()
  state:updateFixed({})
  local emptied = state:status()
  Assert.isTrue(emptied.open, "emptying the party closes nothing by itself")
  state:dispose()
end

-- A facts refresh between ticks advances nothing: repeated reads return
-- the same facts with the tick, cursor, action, and sounds untouched,
-- the reveal then runs its fixed wipe, and a waiting screen still
-- cancels to the existing close.
function T.facts_refresh_between_ticks_advances_nothing()
  local calls = { swaps = {} }
  local backing = mutableService(calls)
  local sounds = {}
  local state = openParty(true, nil, calls, {
    service = backing.service,
    effect = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  state:updateFixed({})
  local controller = state._controller
  local before = controller:status()
  local facts = controller:refreshFacts()
  Assert.isTrue(controller:refreshFacts() == facts, "repeated refreshes share the retained facts")
  local untouched = controller:status()
  Assert.equal(untouched.anim.tick, before.anim.tick, "refreshing advances no animation tick")
  Assert.equal(untouched.cursorNode, before.cursorNode, "refreshing moves no cursor")
  Assert.equal(untouched.action, before.action, "refreshing starts no action")
  Assert.deepEqual(sounds, {}, "refreshing requests no sound")
  local trajectory = {}
  for _ = 1, 12 do
    state:updateFixed({})
    local now = state:status()
    local progress = assert(now.opening, "the reveal keeps publishing progress")
    trajectory[#trajectory + 1] = { sub = progress.subStep, main = progress.mainStep }
  end
  local expected = {}
  for step = 1, 6 do
    expected[#expected + 1] = { sub = step, main = 0 }
  end
  for step = 1, 6 do
    expected[#expected + 1] = { sub = 6, main = step }
  end
  Assert.deepEqual(trajectory, expected, "the reveal still clears the first pane before the second")
  state:updateFixed({})
  Assert.equal(state:status().phase, "interactive", "the reveal hands over after twelve steps")
  state:dispose()
  local waitingCalls = { swaps = {} }
  local waitingBacking = mutableService(waitingCalls)
  local waiting = openParty(false, nil, waitingCalls, { service = waitingBacking.service })
  waiting:updateFixed({})
  waiting._controller:refreshFacts()
  waiting._controller:refreshFacts()
  for _ = 1, 7 do
    waiting:updateFixed({ { type = "cancel" } })
  end
  local result = waiting:takeResult()
  Assert.notNil(result, "a waiting screen still closes on cancel")
  Assert.equal(result.kind, "close", "close keeps its existing host translation")
  waiting:dispose()
end

-- A host menu press combined with pointer input publishes the changed
-- hit geometry once: the same tap selects the same native target as the
-- same tap without the toggle, the overlay shows, native geometry and
-- cursor survive, and the tick resolves once instead of repeating
-- pre-toggle and post-tick plans. An unknown event still fails loudly.
function T.menu_toggle_with_pointer_input_publishes_once_with_matching_target()
  local function openNative(signature)
    local calls = { swaps = {} }
    local measure = function()
      return displayMeasurement(800, 600, oneDisplayTopo(800, 600), signature)
    end
    local state, _ = openOnDisplay(calls, measure)
    state:updateFixed({})
    drainReveal(state)
    return state
  end
  local state = openNative("publish-once:800x600")
  local resolves = 0
  local session = state._session
  local basePrepare = session.prepare
  session.prepare = function(self, measurement, view)
    resolves = resolves + 1
    return basePrepare(self, measurement, view)
  end
  local before = state:status()
  local frame = contentPaneFrame(before)
  local x = frame.x + frame.width / 2
  local y = frame.y + frame.height / 2
  local tap = tapGesture(x, y, "touch:publish-once")
  local reference = openNative("publish-once:800x600")
  Assert.deepEqual(contentPaneFrame(reference:status()), frame, "both screens share the same content frame")
  reference:updateFixed(tap)
  state:updateFixed({ { type = "menu" }, tap[1], tap[2] })
  local shown = state:status()
  local expected = reference:status()
  Assert.equal(resolves, 1, "a toggle tick publishes the changed geometry once")
  Assert.equal(paneSignature(shown), "content+,overlay-", "the toggle shows the overlay")
  Assert.equal(shown.cursorNode, expected.cursorNode, "the same tap selects the same target under the toggle")
  Assert.equal(shown.action, expected.action, "the same tap starts the same action under the toggle")
  Assert.deepEqual(nativeGeometry(shown), nativeGeometry(before), "the toggle changes no native geometry")
  local bad = pcall(function()
    state:updateFixed({ { type = "menu" }, { type = "bogus" } })
  end)
  Assert.isFalse(bad, "an unknown event still fails instead of mapping quietly")
  Assert.isTrue(state:status().open, "the failed batch closes nothing")
  state:dispose()
  reference:dispose()
end

-- Stable interactive ticks reuse the published plan while clocks and
-- controller state keep advancing: idle ticks resolve nothing, icon
-- animation ticks advance, navigation and taps act without new plans, a
-- live external revision reads fresh without rebuilding geometry, a swap
-- reconciles without a new plan, and a measurement change publishes once
-- with the paired layout. Unknown events still fail.
function T.stable_ticks_reuse_the_published_plan_and_refresh_on_demand()
  local function openReuse(backing, getMeasure)
    local cancels = 0
    local state = PartyScreenState.new({
      service = backing.service,
      manifest = sourceManifest(),
      measureDisplay = getMeasure,
      prepareIcons = function(_)
        return true
      end,
      cancelIconPreparation = function()
        cancels = cancels + 1
      end,
    })
    state:updateFixed({})
    drainReveal(state)
    return state, function()
      return cancels
    end
  end
  local callsA = { swaps = {} }
  local backingA = mutableService(callsA)
  local current = displayMeasurement(800, 600, oneDisplayTopo(800, 600), "reuse:native")
  local state, cancelsOf = openReuse(backingA, function()
    return current
  end)
  local callsB = { swaps = {} }
  local backingB = mutableService(callsB)
  local reference = openReuse(backingB, function()
    return displayMeasurement(800, 600, oneDisplayTopo(800, 600), "reuse:native")
  end)
  local resolves = 0
  local session = state._session
  local basePrepare = session.prepare
  session.prepare = function(self, measurement, view)
    resolves = resolves + 1
    return basePrepare(self, measurement, view)
  end
  local tickBefore = state:status().anim.tick
  local cursorBefore = state:status().cursorNode
  for _ = 1, 3 do
    state:updateFixed({})
  end
  Assert.equal(resolves, 0, "stable idle ticks publish nothing new")
  Assert.equal(state:status().anim.tick, tickBefore + 3, "icon clocks advance without new plans")
  Assert.equal(state:status().cursorNode, cursorBefore, "idle ticks move no cursor")
  Assert.equal(cursorBefore, reference:status().cursorNode, "idling keeps the reference cursor")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  reference:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(resolves, 0, "navigation acts without a new plan")
  Assert.equal(
    state:status().cursorNode,
    reference:status().cursorNode,
    "navigation lands identically without a new plan"
  )
  local frame = contentPaneFrame(state:status())
  local tap = tapGesture(frame.x + frame.width / 2, frame.y + frame.height / 2, "touch:reuse-tap")
  state:updateFixed(tap)
  reference:updateFixed(tap)
  Assert.equal(resolves, 0, "pointer input maps through the published plan")
  Assert.equal(
    state:status().cursorNode,
    reference:status().cursorNode,
    "the same tap selects the same target without a new plan"
  )
  Assert.equal(state:status().action, reference:status().action, "the same tap starts the same action")
  backingA.setMon(0, monRecord("TOTODILE"))
  state:updateFixed({})
  Assert.equal(resolves, 0, "a live revision reads fresh without rebuilding geometry")
  Assert.equal(state:status().view.slots[1].iconKey, "TOTODILE/f0", "the shared facts carry the changed member")
  backingA.service:swapPartyMons(0, 1)
  state:updateFixed({})
  state:updateFixed({})
  Assert.equal(resolves, 0, "a swap reconciles without a new plan")
  Assert.equal(state:status().view.slots[1].iconKey, "CYNDAQUIL/f0", "the shared facts carry the swapped member")
  current = displayMeasurement(1280, 720, oneDisplayTopo(1280, 720), "reuse:wide")
  state:updateFixed({})
  Assert.equal(resolves, 1, "a measurement change publishes once")
  Assert.equal(paneSignature(state:status()), "detail-,content+", "reflow presents the paired layout")
  Assert.isTrue(state:status().open, "reflow closes nothing")
  current = displayMeasurement(800, 600, oneDisplayTopo(800, 600), "reuse:back")
  state:updateFixed({})
  Assert.equal(resolves, 2, "returning publishes once more")
  local signature = paneSignature(state:status())
  Assert.isTrue(
    signature == "content+" or signature == "content+,overlay-",
    "returning to single-display stays a valid native-like plan"
  )
  local bad = pcall(function()
    state:updateFixed({ { type = "bogus" } })
  end)
  Assert.isFalse(bad, "an unknown event still fails instead of mapping quietly")
  Assert.isTrue(state:status().open, "the failed batch closes nothing")
  state:dispose()
  reference:dispose()
  Assert.equal(cancelsOf(), 1, "disposal releases preparation exactly once")
end

-- the new options, while an explicit selection-only pick carries its
-- eligibility predicate, blocks cancel at the input boundary, and never
-- wires a live reorder callback.
---@param state table<string, unknown> party wrapper under test driving
local function pumpToInteractive(state)
  for _ = 1, 40 do
    local status = state:status()
    if status.phase == "interactive" then
      break
    end
    if status.phase == nil and status.preparationState == "ready" then
      break
    end
    state:updateFixed({})
  end
  for _ = 1, 3 do
    state:updateFixed({})
  end
end

function T.pick_defaults_preserve_selection_and_cancel()
  local calls = { swaps = {} }
  local state = openParty(true, nil, calls, { context = "pick" })
  pumpToInteractive(state)
  state:updateFixed({ { type = "cancel" } })
  local result = state:takeResult()
  Assert.notNil(result, "the default pick stays cancellable")
  Assert.equal(result.kind, "cancelled", "cancel reports its navigation outcome")
  state:dispose()
end

function T.selection_only_pick_threads_eligibility_and_blocks_cancel()
  local calls = { swaps = {} }
  local seen = {}
  local state = openParty(true, nil, calls, {
    context = "pick",
    selectionOnly = true,
    isEligible = function(slot)
      seen[#seen + 1] = slot
      return slot == 1
    end,
    canCancel = false,
  })
  pumpToInteractive(state)
  Assert.isTrue(#seen >= 6, "eligibility observes every party slot")
  Assert.equal(state:status().cursorNode, 1, "focus starts on the eligible reserve")
  state:updateFixed({ { type = "cancel" } })
  Assert.isNil(state:takeResult(), "blocked cancel seals no result")
  Assert.isTrue(state:status().open, "blocked cancel keeps the picker")
  state:updateFixed({ { type = "confirm" } })
  local result = state:takeResult()
  Assert.notNil(result, "confirming the reserve completes")
  Assert.equal(result.kind, "selected", "the picker reports its selection")
  Assert.equal(result.slot, 1, "the selection names the eligible slot")
  Assert.equal(#calls.swaps, 0, "selection never reorders the persistent party")
  state:dispose()
end

-- The canonical published plan carries the open menu surface exactly
-- while a context, item, or mail menu is open: browse publishes none,
-- pointer taps land through the same plan the controller draws from,
-- and returning to browse clears it again.
local MenuSurface = require("libs.ui.src.MenuSurface")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local FocusGraph = require("libs.ui.src.FocusGraph")

local function publishedSurface(state)
  -- Observe the already-published plan only: resolving here would mask
  -- a missed publication on the tick that should have published it.
  local plan = assert(state:status().presentation, "the ready screen publishes its plan")
  local content = assert(plan.content, "the published plan carries canonical content")
  return content.menuSurface, plan
end

function T.open_menus_publish_a_surface_through_the_canonical_plan()
  local calls = { swaps = {} }
  -- The default production policy offers no summary/item rows; inject the
  -- full source-ordered menu so the tap and submenu halves address the
  -- rows they name.
  local policy = {
    menuFor = function()
      return {
        { kind = "summary", label = "SUMMARY" },
        { kind = "switch", label = "SWITCH" },
        { kind = "item", label = "ITEM" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    submenuFor = function()
      return {
        { kind = "give", label = "GIVE" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    evaluateTarget = function()
      return { compatible = true }
    end,
  }
  local state = openParty(true, nil, calls, { actionPolicy = policy })
  drainReveal(state)
  local browseSurface = publishedSurface(state)
  Assert.isNil(browseSurface, "browse publishes no menu surface")

  state:updateFixed({ { type = "confirm" } })
  local opened = state:status()
  Assert.equal(opened.action, "context", "setup opens the context menu")
  local menuCount = assert(opened.menu, "the open menu carries its entries")
  local surface = publishedSurface(state)
  Assert.notNil(surface, "the open context menu publishes its surface in the canonical plan")
  local targets = MenuSurface.targets(surface)
  Assert.equal(#targets, #menuCount, "the surface hits one target per open entry")
  for index, target in ipairs(targets) do
    Assert.equal(target.id, "entry:" .. index, "surface targets keep row order")
  end
  local touch = PartyPresentationFixture.manifest().contextMenu.topLevel[#menuCount][1].touch
  local right = touch.right == 0 and 256 or touch.right
  local centerX = touch.left + math.floor((right - touch.left) / 2)
  local centerY = touch.top + 1
  local hitTarget = MenuSurface.hitTest(surface, centerX, centerY)
  Assert.notNil(hitTarget)
  Assert.equal(hitTarget.id, "entry:1", "the first touch target hits its row")
  Assert.equal(FocusGraph.move(MenuSurface.focusGraph(surface), "entry:1", "down"), "entry:2", "the surface graph moves down a row")

  local placement = nil
  for _, pane in ipairs(assert(state:status().presentation.panes, "the published plan carries its panes")) do
    if pane.id == "content" then
      placement = assert(pane.placement, "the content pane carries its placement")
    end
  end
  local hostX, hostY = LayoutGeometry.logicalToHost(placement, centerX, centerY)
  state:updateFixed(tapGesture(hostX, hostY, "touch:menu-surface"))
  local armed = state:status().menuPress ---@type any
  Assert.notNil(armed, "a tap through the published plan arms the press")
  Assert.equal(armed.index, 1, "the tap captures the first row")
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local intent = assert(state:takeIntent(), "the tapped row dispatches after its press cadence")
  Assert.equal(intent.kind, "summary", "the first row keeps its semantic action")
  state:completeAction({ kind = "no_op" })

  state:updateFixed({ { type = "cancel" } })
  for _ = 1, 5 do
    state:updateFixed({})
  end
  Assert.equal(state:status().action, "browse", "cancelling the menu returns to browse")
  Assert.isNil(publishedSurface(state), "browse publishes no menu surface after the menu closes")

  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "setup reopens the context menu")
  -- Publication follows the session resolve: the browse refresh above
  -- replaced the published content, so the reopened menu republishes
  -- its surface before keyboard navigation reads the graph from it.
  Assert.notNil(publishedSurface(state), "the reopened context menu republishes its surface")
  local itemIndex = nil
  for index, entry in ipairs(assert(state:status().menu, "the menu carries its entries")) do
    if entry.kind == "item" then
      itemIndex = index
    end
  end
  Assert.notNil(itemIndex, "setup menu carries the item entry")
  for _ = 2, itemIndex do
    state:updateFixed({ { type = "navigate", direction = "down" } })
  end
  state:updateFixed({ { type = "confirm" } })
  for _ = 1, 5 do
    state:updateFixed({})
  end
  Assert.equal(state:status().action, "item_context", "setup opens the item submenu")
  local submenuSurface = publishedSurface(state)
  Assert.notNil(submenuSurface, "the open item submenu publishes its surface")
  Assert.equal(
    #MenuSurface.targets(submenuSurface),
    #assert(state:status().menu, "the submenu carries its entries"),
    "the submenu surface hits one target per submenu entry"
  )
  Assert.equal(
    FocusGraph.move(MenuSurface.focusGraph(submenuSurface), "entry:1", "down"),
    "entry:2",
    "the submenu surface graph moves down a row"
  )
  state:updateFixed({ { type = "cancel" } })
  for _ = 1, 5 do
    state:updateFixed({})
  end
  Assert.equal(state:status().action, "browse", "cancelling the submenu returns to browse")
  Assert.isNil(publishedSurface(state), "browse publishes no menu surface after the submenu closes")
  state:dispose()
end

-- A held touch belongs to the row it started on: keyboard focus
-- motion republishes the surface (new focus paint) through the field
-- composition, but the press identity is focus-independent, so the
-- release on the original row still arms it. This is the production
-- field path, not the controller-only arrangement.
function T.held_touch_survives_keyboard_focus_changes_through_the_field_composition()
  local calls = { swaps = {} }
  local policy = {
    menuFor = function()
      return {
        { kind = "summary", label = "SUMMARY" },
        { kind = "switch", label = "SWITCH" },
        { kind = "item", label = "ITEM" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    submenuFor = function()
      return {
        { kind = "give", label = "GIVE" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    evaluateTarget = function()
      return { compatible = true }
    end,
  }
  local state = openParty(true, nil, calls, { actionPolicy = policy })
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "setup opens the context menu")
  local touch = PartyPresentationFixture.manifest().contextMenu.topLevel[4][1].touch
  local right = touch.right == 0 and 256 or touch.right
  local centerX = touch.left + math.floor((right - touch.left) / 2)
  local centerY = touch.top + 1
  local placement = nil
  for _, pane in ipairs(assert(state:status().presentation.panes, "the published plan carries its panes")) do
    if pane.id == "content" then
      placement = assert(pane.placement, "the content pane carries its placement")
    end
  end
  local hostX, hostY = LayoutGeometry.logicalToHost(placement, centerX, centerY)
  state:updateFixed({ { type = "pointer_down", pointerId = "held", x = hostX, y = hostY } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(state:status().menuIndex, 3, "keyboard motion moves focus away from the held row")
  state:updateFixed({ { type = "pointer_up", pointerId = "held", x = hostX, y = hostY } })
  local armed = state:status().menuPress ---@type any
  Assert.notNil(armed, "the held touch still arms its original row")
  Assert.equal(armed.index, 1, "the armed entry is the latched down-target, not the moved focus")
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local intent = assert(state:takeIntent(), "the latched entry dispatches once")
  Assert.equal(intent.kind, "summary")
  state:dispose()
end

-- Closing the menu retires the accepted menu scope: browse ticks
-- publish no menu surface, and reopening publishes a fresh one through
-- the same stable screen. Published content carries data only.
function T.closing_a_menu_retires_the_scope_and_reopening_publishes_fresh()
  local calls = { swaps = {} }
  local policy = {
    menuFor = function()
      return {
        { kind = "summary", label = "SUMMARY" },
        { kind = "switch", label = "SWITCH" },
        { kind = "item", label = "ITEM" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    submenuFor = function()
      return {
        { kind = "give", label = "GIVE" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    evaluateTarget = function()
      return { compatible = true }
    end,
  }
  local state = openParty(true, nil, calls, { actionPolicy = policy })
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "setup opens the context menu")
  Assert.notNil(publishedSurface(state), "setup publishes the menu surface")
  state:updateFixed({ { type = "cancel" } })
  for _ = 1, 5 do
    state:updateFixed({})
  end
  Assert.equal(state:status().action, "browse", "cancelling closes the menu")
  Assert.isNil(publishedSurface(state), "browse publishes no menu surface after close")
  local content = assert(state:status().presentation.content, "the published plan carries canonical content")
  Assert.isNil(content.menuPublisher, "published content carries no mutable menu owner")
  Assert.isNil(content.menuInteraction, "published content carries no live interaction owner")
  for _ = 1, 3 do
    state:updateFixed({})
    Assert.isNil(publishedSurface(state), "unchanged browse ticks publish no stale surface")
  end
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "the menu reopens")
  Assert.notNil(publishedSurface(state), "reopening publishes a fresh surface")
  state:dispose()
end

-- A silent outcome restores the origin menu between ticks, so completion
-- itself must republish: the restored surface is current immediately,
-- before any further tick can refresh it, and keyboard navigation reads
-- it straight away. The published plan is read through status here
-- because a resolving refresh would mask a stale publication.
function T.restored_menu_after_silent_completion_republishes_without_a_tick()
  local calls = { swaps = {} }
  local policy = {
    menuFor = function()
      return {
        { kind = "summary", label = "SUMMARY" },
        { kind = "switch", label = "SWITCH" },
        { kind = "item", label = "ITEM" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    submenuFor = function()
      return {
        { kind = "give", label = "GIVE" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    evaluateTarget = function()
      return { compatible = true }
    end,
  }
  local state = openParty(true, nil, calls, { actionPolicy = policy })
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "setup opens the context menu")
  state:updateFixed({ { type = "confirm" } })
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local intent = assert(state:takeIntent(), "setup dispatches the armed menu action")
  Assert.equal(intent.kind, "summary", "setup arms the first menu entry")
  state:completeAction({ kind = "no_op" })
  Assert.equal(state:status().action, "context", "the silent outcome restores the origin menu")
  local published = assert(state:status().presentation, "the ready screen publishes its plan")
  local content = assert(published.content, "the published plan carries canonical content")
  Assert.notNil(
    content.menuSurface,
    "the restored menu republishes its surface at completion, before any intervening tick"
  )
  Assert.notNil(publishedSurface(state), "the restored menu surface is the published one")
  local restoredIndex = assert(state:status().menuIndex, "the restored menu keeps its focus")
  state:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(
    state:status().menuIndex,
    restoredIndex + 1,
    "keyboard navigation moves through the restored surface without an intervening tick"
  )
  state:dispose()
end

-- An external party revision advance while a menu is open rebuilds the
-- same menu in place: the published surface identities must carry the
-- new revision after the next tick, read straight from the published
-- plan without any refreshing helper in between.
function T.external_revision_change_republishes_open_menu_surface_identity()
  local calls = { swaps = {} }
  local backing = mutableService(calls)
  local state = openParty(true, nil, calls, { service = backing.service })
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "setup opens the context menu")
  local before = state:status()
  local beforeRevision = assert(before.view, "the open menu carries its projection").revision
  local beforeSurface = assert(
    assert(before.presentation, "a ready status carries its presentation plan").content,
    "the published plan carries canonical content"
  ).menuSurface
  local beforeIdentity = surfaceIdentity(assert(beforeSurface, "the open menu publishes its surface"))
  -- Same species and form keep the prepared icon keys (and readiness)
  -- unchanged; only the party revision advances.
  backing.setMon(0, monRecord("CHIKORITA"))
  state:updateFixed({})
  local after = state:status()
  Assert.equal(after.action, "context", "the external change rebuilds the same menu in place")
  Assert.equal(
    assert(after.view, "the rebuilt menu carries its projection").revision,
    beforeRevision + 1,
    "the external change advances the party revision"
  )
  local surface = assert(
    assert(after.presentation, "a ready status carries its presentation plan").content,
    "the published plan carries canonical content"
  ).menuSurface
  local identity = surfaceIdentity(assert(surface, "the rebuilt menu keeps its published surface"))
  Assert.isTrue(
    identity:find(":" .. tostring(beforeRevision + 1) .. ":", 1, true) ~= nil,
    "the published surface identity carries the new revision"
  )
  Assert.isTrue(identity ~= beforeIdentity, "the published surface identity changes with the revision")
  state:dispose()
end

function T.delayed_icon_readiness_republishes_surface_with_the_new_revision()
  local calls = { swaps = {} }
  local backing = mutableService(calls)
  local holdPreparation = false
  local state = openParty(true, nil, calls, {
    service = backing.service,
    prepare = function()
      if holdPreparation then
        return false
      end
      return true
    end,
  })
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "setup opens the context menu")
  local beforeRevision = assert(state:status().view, "the open menu carries its projection").revision
  holdPreparation = true
  backing.setMon(0, monRecord("CYNDAQUIL", 1))
  state:updateFixed({})
  Assert.equal(state:status().preparationState, "pending", "the changed icon key waits for preparation")
  holdPreparation = false
  state:updateFixed({})
  local after = state:status()
  Assert.equal(after.action, "context", "the external change rebuilds the same menu in place")
  Assert.equal(
    assert(after.view, "the rebuilt menu carries its projection").revision,
    beforeRevision + 1,
    "the external change advances the party revision"
  )
  local surface = assert(
    assert(after.presentation, "a ready status carries its presentation plan").content,
    "the published plan carries canonical content"
  ).menuSurface
  local identity = surfaceIdentity(assert(surface, "the rebuilt menu keeps its published surface"))
  Assert.isTrue(
    identity:find(":" .. tostring(beforeRevision + 1) .. ":", 1, true) ~= nil,
    "the published surface identity carries the new revision after delayed readiness"
  )
  state:dispose()
end

-- Gated composition fixtures: a default-delegating override whose gate
-- can drop the menu token, substitute a table-shaped fake, or corrupt
-- the content pane after the default resolver ran. The held row point
-- derives from the published plan and the generated touch record.
local function gatedPartyPolicy()
  return {
    menuFor = function()
      return {
        { kind = "summary", label = "SUMMARY" },
        { kind = "switch", label = "SWITCH" },
        { kind = "item", label = "ITEM" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    submenuFor = function()
      return {
        { kind = "give", label = "GIVE" },
        { kind = "quit", label = "QUIT" },
      }
    end,
    evaluateTarget = function()
      return { compatible = true }
    end,
  }
end

---@param gate table { mode: string?, measurement: table }
---@param calls table<string, unknown>
---@param service table?
local function openGatedParty(gate, calls, service)
  local PartyScreenInterface = require("game.hgss.src.field.PartyScreenInterface")
  local captured = PartyScreenInterface.defaults(sourceManifest())
  local function gated(key)
    return function(context, view)
      local plan = captured[key](context, view)
      if gate.mode == "missing" then
        plan.content.menuSurface = nil
      elseif gate.mode == "fake" then
        plan.content.menuSurface = {}
      elseif gate.mode == "incompatible" then
        plan.content.menuSurface = MenuSurface.build({ "rows" }, MenuSurface.group({
          children = {
            MenuSurface.control({
              id = "bogus",
              layer = "rows",
              rect = { x = 0, y = 0, width = 40, height = 20 },
              action = { kind = "bogusKind" },
            }),
          },
        }), { commands = { bogusKind = { execute = function() end } } })
      elseif gate.mode == "corrupt" then
        for _, pane in ipairs(plan.panes) do
          if pane.id == "content" then
            pane.placement.logicalWidth = 0
          end
        end
      end
      return plan
    end
  end
  return PartyScreenState.new({
    service = service or fakeService(calls),
    manifest = sourceManifest(),
    actionPolicy = gatedPartyPolicy(),
    measureDisplay = function()
      return gate.measurement
    end,
    prepareIcons = function()
      return true
    end,
    cancelIconPreparation = function() end,
    overrides = {
      dualDisplay = gated("dualDisplay"),
      nativeLike = gated("nativeLike"),
      wide = gated("wide"),
      tall = gated("tall"),
    },
  })
end

---@param state table<string, unknown>
---@param rowIndex integer
---@return number hostX
---@return number hostY
local function menuRowHostPoint(state, rowIndex)
  local plan = assert(state:status().presentation, "the ready screen publishes its plan")
  local touch = PartyPresentationFixture.manifest().contextMenu.topLevel[4][rowIndex].touch
  local right = touch.right == 0 and 256 or touch.right
  local centerX = touch.left + math.floor((right - touch.left) / 2)
  local centerY = touch.top + 1
  for _, pane in ipairs(assert(plan.panes, "the published plan carries its panes")) do
    if pane.id == "content" then
      return LayoutGeometry.logicalToHost(assert(pane.placement, "the content pane carries placement"), centerX, centerY)
    end
  end
  error("the published plan carries no content pane", 0)
end

-- An active-context candidate whose menu token is missing or merely
-- table-shaped is rejected before adoption: the accepted plan, its
-- token, and a press held on the first row all survive, a valid retry
-- at the same measurement lets the held release arm that row, and
-- close/reopen with a fresh tap still dispatches through the same
-- screen. Published content carries data only, never a live owner.
function T.a_rejected_menu_candidate_keeps_the_accepted_plan_token_and_held_row()
  local calls = { swaps = {} }
  local gate = { mode = nil, measurement = displayMeasurement(800, 600, oneDisplayTopo(800, 600), "gated-token:800x600") }
  local state = openGatedParty(gate, calls)
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "setup opens the context menu")
  local accepted = assert(state:status().presentation, "the open menu publishes its plan")
  local acceptedToken = assert(accepted.content.menuSurface, "the open menu publishes its surface")
  Assert.isTrue(MenuSurface.isPlan(acceptedToken), "the accepted surface is a genuine plan")
  Assert.isNil(accepted.content.menuPublisher, "published content carries no mutable menu owner")
  Assert.isNil(accepted.content.menuInteraction, "published content carries no live interaction owner")
  local hostX, hostY = menuRowHostPoint(state, 1)
  state:updateFixed({ { type = "pointer_down", pointerId = "held-token", x = hostX, y = hostY } })
  for _, mode in ipairs({ "missing", "fake", "incompatible" }) do
    gate.mode = mode
    Assert.throws(function()
      state:refreshPresentation()
    end, "a live menu candidate without a compatible genuine surface is rejected before adoption")
    Assert.isTrue(state:status().presentation == accepted, "rejection keeps the accepted plan identity")
    Assert.isTrue(
      state:status().presentation.content.menuSurface == acceptedToken,
      "rejection keeps the accepted menu token"
    )
  end
  gate.mode = nil
  state:refreshPresentation()
  state:updateFixed({ { type = "pointer_up", pointerId = "held-token", x = hostX, y = hostY } })
  local armed = state:status().menuPress ---@type any
  Assert.notNil(armed, "the held row survives rejected candidates and the same-layout retry")
  Assert.equal(armed.index, 1, "the held release still arms the row it started on")
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local intent = assert(state:takeIntent(), "the held row dispatches after its press cadence")
  Assert.equal(intent.kind, "summary")
  state:completeAction({ kind = "no_op" })
  state:updateFixed({ { type = "cancel" } })
  for _ = 1, 5 do
    state:updateFixed({})
  end
  Assert.equal(state:status().action, "browse", "setup closes the menu")
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "the menu reopens after rejection and dispatch")
  Assert.isTrue(MenuSurface.isPlan(publishedSurface(state)), "the reopened menu publishes a genuine surface")
  local freshX, freshY = menuRowHostPoint(state, 1)
  state:updateFixed(tapGesture(freshX, freshY, "fresh-row"))
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local freshIntent = assert(state:takeIntent(), "a fresh tap dispatches after close/reopen")
  Assert.equal(freshIntent.kind, "summary", "the fresh tap keeps its semantic action")
  state:dispose()
end

-- A corrupted reflow candidate fails without cancelling the press held
-- under the accepted layout; only a valid reflow adoption cancels it.
-- Reverting to the accepted measurement lets the held release arm its
-- row, while the valid reflow's stale release arms nothing and a fresh
-- press in the new layout works.
function T.a_rejected_reflow_candidate_cancels_the_held_press_only_when_a_valid_reflow_adopts()
  local calls = { swaps = {} }
  local native = displayMeasurement(800, 600, oneDisplayTopo(800, 600), "gated-reflow:native")
  local gate = { mode = nil, measurement = native }
  local state = openGatedParty(gate, calls)
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "setup opens the context menu")
  local accepted = assert(state:status().presentation, "the open menu publishes its plan")
  local hostX, hostY = menuRowHostPoint(state, 1)
  state:updateFixed({ { type = "pointer_down", pointerId = "held-reflow", x = hostX, y = hostY } })
  gate.mode = "corrupt"
  gate.measurement = displayMeasurement(1280, 720, oneDisplayTopo(1280, 720), "gated-reflow:wide")
  Assert.throws(function()
    state:updateFixed({})
  end, "a corrupted reflow candidate is rejected")
  Assert.isTrue(state:status().presentation == accepted, "the rejected reflow keeps the accepted plan")
  gate.mode = nil
  gate.measurement = native
  state:updateFixed({ { type = "pointer_up", pointerId = "held-reflow", x = hostX, y = hostY } })
  local armed = state:status().menuPress ---@type any
  Assert.notNil(armed, "the rejected reflow never cancelled the held press")
  Assert.equal(armed.index, 1, "the held release still arms its original row")
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local intent = assert(state:takeIntent(), "the held row dispatches once")
  Assert.equal(intent.kind, "summary")
  state:completeAction({ kind = "no_op" })
  local heldX, heldY = menuRowHostPoint(state, 1)
  state:updateFixed({ { type = "pointer_down", pointerId = "held-valid-reflow", x = heldX, y = heldY } })
  gate.measurement = displayMeasurement(1280, 720, oneDisplayTopo(1280, 720), "gated-reflow:wide-valid")
  state:updateFixed({})
  state:updateFixed({ { type = "pointer_up", pointerId = "held-valid-reflow", x = heldX, y = heldY } })
  for _ = 1, 5 do
    state:updateFixed({})
  end
  Assert.isNil(state:status().menuPress, "the valid reflow adoption cancels the held press")
  Assert.isNil(state:takeIntent(), "the stale release after the valid reflow dispatches nothing")
  local freshX, freshY = menuRowHostPoint(state, 1)
  state:updateFixed(tapGesture(freshX, freshY, "fresh-wide"))
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local freshIntent = assert(state:takeIntent(), "a fresh press in the reflowed layout dispatches")
  Assert.equal(freshIntent.kind, "summary")
  state:dispose()
end

-- A menu-fact change whose end-of-tick candidate is rejected leaves
-- the accepted pair intact, retries on the next input, and preserves
-- the held row; a later party revision cancels an armed press without
-- dispatching it, and close/reopen plus a fresh tap still work.
function T.a_menu_fact_change_rejected_at_the_tick_boundary_retries_on_the_next_input()
  local calls = { swaps = {} }
  local backing = mutableService(calls)
  local gate = { mode = nil, measurement = displayMeasurement(800, 600, oneDisplayTopo(800, 600), "gated-facts:800x600") }
  local state = openGatedParty(gate, calls, backing.service)
  drainReveal(state)
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "setup opens the context menu")
  local accepted = assert(state:status().presentation, "the open menu publishes its plan")
  local hostX, hostY = menuRowHostPoint(state, 1)
  state:updateFixed({ { type = "pointer_down", pointerId = "held-facts", x = hostX, y = hostY } })
  gate.mode = "missing"
  Assert.throws(function()
    state:updateFixed({ { type = "navigate", direction = "down" } })
  end, "the end-of-tick candidate after a focus change is rejected before adoption")
  Assert.equal(state:status().menuIndex, 2, "the domain tick already moved focus before rejection")
  Assert.isTrue(state:status().presentation == accepted, "rejection keeps the accepted plan from before the tick")
  gate.mode = nil
  state:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(state:status().menuIndex, 1, "the retry publishes current facts before the next input maps")
  state:updateFixed({ { type = "pointer_up", pointerId = "held-facts", x = hostX, y = hostY } })
  local armed = state:status().menuPress ---@type any
  Assert.notNil(armed, "the held row survives the rejected tick and its retry")
  Assert.equal(armed.index, 1, "the held release arms the row it started on, not the moved focus")
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local intent = assert(state:takeIntent(), "the held row dispatches once after retry")
  Assert.equal(intent.kind, "summary")
  state:completeAction({ kind = "no_op" })
  local armX, armY = menuRowHostPoint(state, 1)
  state:updateFixed(tapGesture(armX, armY, "arming-tap"))
  Assert.notNil(state:status().menuPress, "setup arms a press for the revision change")
  backing.setMon(0, monRecord("CHIKORITA"))
  state:updateFixed({})
  for _ = 1, 5 do
    state:updateFixed({})
  end
  Assert.isNil(state:status().menuPress, "a party revision change cancels the armed press")
  Assert.isNil(state:takeIntent(), "the revision-cancelled press never dispatches")
  if state:status().action ~= "context" then
    state:updateFixed({ { type = "confirm" } })
    for _ = 1, 3 do
      state:updateFixed({})
    end
  end
  Assert.equal(state:status().action, "context", "the menu is open again for a fresh gesture")
  local freshX, freshY = menuRowHostPoint(state, 1)
  state:updateFixed(tapGesture(freshX, freshY, "fresh-after-revision"))
  for _ = 1, 5 do
    state:updateFixed({})
  end
  local freshIntent = assert(state:takeIntent(), "a fresh tap after the revision cancellation dispatches")
  Assert.equal(freshIntent.kind, "summary")
  state:completeAction({ kind = "no_op" })
  state:updateFixed({ { type = "cancel" } })
  for _ = 1, 5 do
    state:updateFixed({})
  end
  state:updateFixed({ { type = "confirm" } })
  Assert.equal(state:status().action, "context", "close/reopen keeps a stable menu lifecycle")
  Assert.isTrue(MenuSurface.isPlan(publishedSurface(state)), "the reopened menu publishes a genuine surface")
  state:dispose()
end

return { tests = T }
