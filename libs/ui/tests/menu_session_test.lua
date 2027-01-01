-- Generic host/menu publication owner: one MenuSession composes a real
-- ApplicationPresentation and a real MenuInteraction so screens stop
-- hand-rolling prepare-host, validate-token, prepare-menu, adopt-both.
-- Plans are real MenuSurface builds over one tiny bound command; the
-- presentation defaults are tiny here, including the standard inactive
-- plan for the tokenless candidate.

local Assert = require("tests.support.Assert")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSession = require("libs.ui.src.MenuSession")
local MenuSurface = require("libs.ui.src.MenuSurface")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local function measurement()
  return {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      role = "world",
      touch = true,
    }),
    pixelRatio = 1,
    signature = "menu-session-stub",
  }
end

---@return table<string, MenuSurface.CommandSpec>
local function commands()
  return {
    choose = {
      gestures = { sameTargetRelease = true },
      validate = function(action)
        assert(type(action.index) == "number", "choose needs an index")
      end,
      execute = function() end,
    },
  }
end

---@param cmds table<string, MenuSurface.CommandSpec>
---@return MenuSurface.Plan
local function tokenPlan(cmds)
  return MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "a",
        layer = "rows",
        rect = { x = 0, y = 0, width = 40, height = 20 },
        focusable = true,
        action = { kind = "choose", index = 1 },
      }),
    },
  }), { commands = cmds })
end

---@class MenuSessionTest.Gate
---@field calls integer host resolver invocations
---@field tokenCalls integer token resolver invocations
---@field failResolve boolean
---@field inactive boolean
---@field lastToken MenuSurface.Plan?
---@field lastHost ApplicationPlan?

---@return MenuSessionTest.Gate
local function makeGate()
  return { calls = 0, tokenCalls = 0, failResolve = false, inactive = false, lastToken = nil, lastHost = nil }
end

---@param gate MenuSessionTest.Gate
---@param cmds table<string, MenuSurface.CommandSpec>
---@return ApplicationPresentation
local function makePresentation(gate, cmds)
  local render = function(_, _, _) end
  local mapInput = function(event, _, _)
    return event
  end
  local function resolver(_, _)
    gate.calls = gate.calls + 1
    if gate.failResolve then
      error("menu session resolver boom", 0)
    end
    if gate.inactive then
      local plan = ApplicationPresentation.inactivePlan("idle")
      gate.lastHost = plan
      gate.lastToken = nil
      return plan
    end
    local token = tokenPlan(cmds)
    gate.lastToken = token
    local plan = {
      panes = {
        {
          id = "content",
          placement = {
            frame = { x = 0, y = 0, width = 256, height = 192 },
            origin = { x = 0, y = 0 },
            scale = 1,
            logicalWidth = 256,
            logicalHeight = 192,
            clipRect = { x = 0, y = 0, width = 256, height = 192 },
          },
          interactive = true,
        },
      },
      frames = {},
      content = { menuSurface = token },
      inputKey = "menu-session-stub",
      render = render,
      mapInput = mapInput,
    }
    gate.lastHost = plan
    return plan
  end
  return ApplicationPresentation.new({
    dualDisplay = resolver,
    nativeLike = resolver,
    wide = resolver,
    tall = resolver,
  })
end

---@param gate MenuSessionTest.Gate
---@param stageKinds (fun(view: table<string, unknown>): string[]?)?
---@param focusId (fun(view: table<string, unknown>): string?)?
---@param requireToken boolean?
---@return MenuSession, ApplicationPresentation, MenuInteraction
local function makeSession(gate, stageKinds, focusId, requireToken)
  local cmds = commands()
  local presentation = makePresentation(gate, cmds)
  local interaction = MenuInteraction.new({ commands = cmds })
  local tokenOf = function(plan)
    gate.tokenCalls = gate.tokenCalls + 1
    return plan.content.menuSurface --[[@as MenuSurface.Plan?]]
  end
  local session = MenuSession.new({
    presentation = presentation,
    interaction = interaction,
    tokenOf = tokenOf,
    stageKinds = stageKinds,
    focusId = focusId,
    requireToken = requireToken,
  })
  return session, presentation, interaction
end

---@param assets table<string, unknown>?
---@return table<string, unknown>
local function status(assets)
  return { view = { stage = "browse", focus = "a" }, assets = assets }
end

function T.publish_adopts_host_and_menu_together()
  local gate = makeGate()
  local seen = { view = nil }
  local session, presentation, interaction = makeSession(gate, function(view)
    seen.view = view
    return { "choose" }
  end, function(view)
    return view.focus --[[@as string?]]
  end)
  Assert.throws(function()
    return presentation:plan()
  end, "no plan is published before the first publish")
  local current = status()
  local plan = session:publish(measurement(), current)
  Assert.isTrue(plan == presentation:plan(), "the returned plan is the published host plan")
  Assert.isTrue(interaction:plan() == gate.lastToken, "the interaction holds the candidate token")
  Assert.isTrue(seen.view == current.view, "stage kinds resolve from status.view")
  Assert.equal(interaction:focusId(), "a", "an in-graph focus id is handed to the menu publication")
end

function T.nil_token_candidate_retires_the_interaction_scope()
  local gate = makeGate()
  local session, _, interaction = makeSession(gate)
  session:publish(measurement(), status())
  Assert.notNil(interaction:plan(), "the tokened candidate publishes a menu scope")
  gate.inactive = true
  local plan = session:publish(measurement(), status())
  Assert.equal(#plan.panes, 0, "the inactive candidate publishes no panes")
  Assert.isNil(interaction:plan(), "a nil token retires the interaction scope")
end

function T.failing_resolver_on_second_publish_leaves_the_previous_pair_published()
  local gate = makeGate()
  local session, presentation, interaction = makeSession(gate)
  local hostPlan = session:publish(measurement(), status())
  local menuPlan = interaction:plan()
  gate.failResolve = true
  Assert.throws(function()
    session:publish(measurement(), status())
  end, "a failing resolver propagates")
  Assert.isTrue(presentation:plan() == hostPlan, "the previous host plan stays published")
  Assert.isTrue(interaction:plan() == menuPlan, "the previous menu plan stays published")
end

function T.absent_focus_id_does_not_fail_publication()
  local gate = makeGate()
  local session, _, interaction = makeSession(gate, nil, function()
    return "missing"
  end)
  local plan = session:publish(measurement(), status())
  Assert.notNil(plan, "an absent focus id still publishes")
  Assert.isTrue(interaction:plan() == gate.lastToken, "the menu adopts despite the absent focus")
  Assert.isNil(interaction:focusId(), "the absent focus is skipped, never asserted")
end

function T.memo_key_reuses_without_reresolving_and_clear_memo_reenables()
  local gate = makeGate()
  local session = makeSession(gate)
  local first = session:publish(measurement(), status(), { memoKey = "browse" })
  local callsAfterFirst = gate.calls
  local tokenCallsAfterFirst = gate.tokenCalls
  local second = session:publish(measurement(), status(), { memoKey = "browse" })
  Assert.isTrue(second == first, "a memo hit returns the remembered plan untouched")
  Assert.equal(gate.calls, callsAfterFirst, "a memo hit never re-resolves the host")
  Assert.equal(
    gate.tokenCalls,
    tokenCallsAfterFirst + 1,
    "a memo hit extracts the token from the remembered plan to resync the menu"
  )
  session:clearMemo()
  local third = session:publish(measurement(), status(), { memoKey = "browse" })
  Assert.isTrue(gate.calls > callsAfterFirst, "clearMemo forces a fresh resolution")
  Assert.isTrue(third ~= first, "the fresh resolution publishes a fresh plan")
end

function T.memo_publish_after_an_interaction_excursion_restores_token_and_focus_without_reresolving()
  local gate = makeGate()
  local session, _, interaction = makeSession(gate, nil, function(view)
    return view.focus --[[@as string?]]
  end)
  local plan = session:publish(measurement(), status(), { memoKey = "browse" })
  local token = gate.lastToken
  Assert.equal(interaction:focusId(), "a", "the first publish lands the desired focus")
  local callsAfterFirst = gate.calls
  interaction:publish(nil)
  Assert.isNil(interaction:plan(), "the excursion clears the interaction scope")
  local again = session:publish(measurement(), status(), { memoKey = "browse" })
  Assert.isTrue(again == plan, "a memo hit returns the remembered host plan")
  Assert.equal(gate.calls, callsAfterFirst, "the memo resync never re-resolves the host")
  Assert.isTrue(interaction:plan() == token, "the resync restores the memo token")
  Assert.equal(interaction:focusId(), "a", "the resync restores the desired focus")
end

function T.publish_with_assets_memo_hit_adopts_assets_and_resyncs_the_menu()
  local gate = makeGate()
  local session, _, interaction = makeSession(gate, nil, function(view)
    return view.focus --[[@as string?]]
  end)
  local first = session:publish(measurement(), status(), { memoKey = "browse" })
  local token = gate.lastToken
  local callsAfterFirst = gate.calls
  interaction:publish(nil)
  local adopted, retired = 0, 0
  local menuRestoredAtRetire = false
  ---@type MenuSession.ReadyOutcome
  local outcomeAssets = { stub = true }
  local outcome = {
    kind = "ready",
    assets = outcomeAssets,
    adopt = function()
      adopted = adopted + 1
      return function()
        retired = retired + 1
        menuRestoredAtRetire = interaction:plan() == token
        return nil
      end
    end,
  }
  local plan = session:publishWithAssets(measurement(), status(outcomeAssets), outcome, { memoKey = "browse" })
  Assert.isTrue(plan == first, "a memo hit returns the remembered host plan")
  Assert.equal(gate.calls, callsAfterFirst, "the memo hit never re-resolves the host")
  Assert.equal(adopted, 1, "a memo hit still adopts the ready bundle")
  Assert.equal(retired, 1, "the previous bundle retires on a memo hit")
  Assert.isTrue(menuRestoredAtRetire, "the menu resyncs before the previous bundle retires")
  Assert.isTrue(interaction:plan() == token, "the resync restores the memo token")
  Assert.equal(interaction:focusId(), "a", "the resync restores the desired focus")
end

function T.require_token_rejects_a_tokenless_candidate_and_keeps_the_previous_pair()
  local gate = makeGate()
  local session, presentation, interaction = makeSession(gate, nil, nil, true)
  local hostPlan = session:publish(measurement(), status())
  local menuPlan = interaction:plan()
  gate.inactive = true
  Assert.throws(function()
    session:publish(measurement(), status())
  end, "requireToken refuses a tokenless candidate")
  Assert.isTrue(presentation:plan() == hostPlan, "the previous host plan stays published")
  Assert.isTrue(interaction:plan() == menuPlan, "the previous menu plan stays published")
end

function T.publish_with_assets_adopts_in_order_assets_host_menu_retire()
  local gate = makeGate()
  local session, presentation, interaction = makeSession(gate)
  local order = {}
  local realPrepare = presentation.prepare
  ---@param selfPres ApplicationPresentation
  ---@param freshMeasurement DisplayMeasurement
  ---@param view table<string, unknown>
  ---@return ApplicationPlan, fun(): ApplicationPlan
  local function wrappedPrepare(selfPres, freshMeasurement, view)
    local candidate, adopt = realPrepare(selfPres, freshMeasurement, view)
    return candidate, function()
      order[#order + 1] = "host"
      return adopt()
    end
  end
  rawset(presentation, "prepare", wrappedPrepare)
  local realPreparePublish = interaction.preparePublish
  ---@param selfInteraction MenuInteraction
  ---@param token MenuSurface.Plan?
  ---@param opts { allowedKinds: string[]?, focusId: string? }?
  ---@return fun(): MenuSurface.Plan?
  local function wrappedPreparePublish(selfInteraction, token, opts)
    local adoptMenu = realPreparePublish(selfInteraction, token, opts)
    return function()
      order[#order + 1] = "menu"
      return adoptMenu()
    end
  end
  rawset(interaction, "preparePublish", wrappedPreparePublish)
  ---@type MenuSession.ReadyOutcome
  local outcomeAssets = { stub = true }
  local outcome = {
    kind = "ready",
    assets = outcomeAssets,
    adopt = function()
      order[#order + 1] = "assets"
      return function()
        order[#order + 1] = "retire"
        return nil
      end
    end,
  }
  local ok, result = pcall(function()
    return session:publishWithAssets(measurement(), status(outcomeAssets), outcome)
  end)
  rawset(presentation, "prepare", nil)
  rawset(interaction, "preparePublish", nil)
  Assert.isTrue(ok, "the asset publication succeeds: " .. tostring(result))
  Assert.deepEqual(order, { "assets", "host", "menu", "retire" }, "assets adopt, then host, then menu, then retire")
  Assert.isTrue(result == presentation:plan(), "the returned plan is the published host plan")
  Assert.isTrue(interaction:plan() == gate.lastToken, "the interaction holds the candidate token")
end

function T.publish_with_assets_retire_failure_surfaces_after_adoption()
  local gate = makeGate()
  local session, presentation, interaction = makeSession(gate)
  ---@type MenuSession.ReadyOutcome
  local outcomeAssets = { stub = true }
  local published = false
  local outcome = {
    kind = "ready",
    assets = outcomeAssets,
    adopt = function()
      return function()
        return "retire boom"
      end
    end,
  }
  Assert.throws(function()
    session:publishWithAssets(measurement(), status(outcomeAssets), outcome, {
      onPublish = function()
        published = true
      end,
    })
  end, "a retirement failure errors after adoption")
  Assert.isTrue(published, "the new snapshot is exposed before retirement runs")
  Assert.isTrue(presentation:plan() == gate.lastHost, "the host adopted before the retirement failure")
  Assert.isTrue(interaction:plan() == gate.lastToken, "the menu adopted before the retirement failure")
end

function T.publish_with_assets_validates_shape_before_preparing()
  local gate = makeGate()
  local session, _, interaction = makeSession(gate)
  local adopted = 0
  ---@type table<string, unknown>
  local bad = {
    kind = "pending",
    assets = { stub = true },
    adopt = function()
      adopted = adopted + 1
      return nil
    end,
  }
  Assert.throws(function()
    session:publishWithAssets(measurement(), status(), bad --[[@as MenuSession.ReadyOutcome]])
  end, "a non-ready outcome is refused loudly")
  Assert.equal(gate.calls, 0, "shape validation runs before any host preparation")
  Assert.equal(adopted, 0, "a refused outcome is never adopted")
  Assert.isNil(interaction:plan(), "no menu scope publishes for a refused outcome")
end

function T.publish_with_assets_prepare_failure_neither_adopts_nor_discards_the_outcome()
  local gate = makeGate()
  local session, presentation, interaction = makeSession(gate)
  local hostPlan = session:publish(measurement(), status())
  local menuPlan = interaction:plan()
  local adopted = 0
  ---@type MenuSession.ReadyOutcome
  local outcomeAssets = { stub = true }
  local outcome = {
    kind = "ready",
    assets = outcomeAssets,
    adopt = function()
      adopted = adopted + 1
      return nil
    end,
  }
  gate.failResolve = true
  Assert.throws(function()
    session:publishWithAssets(measurement(), status(outcomeAssets), outcome)
  end, "a preparation failure propagates")
  Assert.equal(adopted, 0, "the session does not adopt the outcome when preparation fails")
  Assert.isTrue(presentation:plan() == hostPlan, "the previous host plan stays published")
  Assert.isTrue(interaction:plan() == menuPlan, "the previous menu plan stays published")
end

function T.memo_hit_resync_failure_adopts_no_assets_and_keeps_the_excursion()
  local gate = makeGate()
  local stage = { kinds = { "choose" } }
  local stageKinds = function(_view)
    return stage.kinds
  end
  local session, _, interaction = makeSession(gate, stageKinds, function(view)
    return view.focus --[[@as string?]]
  end)
  session:publish(measurement(), status(), { memoKey = "browse" })
  interaction:publish(nil)
  local adopted = 0
  local outcomeAssets = { stub = true }
  local outcome = {
    kind = "ready",
    assets = outcomeAssets,
    adopt = function()
      adopted = adopted + 1
      return function()
        return nil
      end
    end,
  }
  -- The stage scope narrows to nothing: the memo resync must
  -- revalidate against it (never skip admission because the token
  -- matches) and fail before the bundle adopts.
  stage.kinds = {}
  Assert.throws(function()
    session:publishWithAssets(measurement(), status(outcomeAssets), outcome, { memoKey = "browse" })
  end, "a memo resync that fails admission propagates")
  Assert.equal(adopted, 0, "a failed memo resync adopts no assets")
  Assert.isNil(interaction:plan(), "the failed resync leaves the excursion untouched")
end

function T.publish_with_assets_refuses_assets_that_are_not_the_status_assets()
  local gate = makeGate()
  local session, _, interaction = makeSession(gate)
  local adopted = 0
  local outcome = {
    kind = "ready",
    assets = { stub = true },
    adopt = function()
      adopted = adopted + 1
      return nil
    end,
  }
  Assert.throws(function()
    session:publishWithAssets(measurement(), status(), outcome)
  end, "outcome assets must be the exact assets the status carries")
  Assert.equal(adopted, 0, "a mismatched outcome is never adopted")
  Assert.isNil(interaction:plan(), "no menu scope publishes for a mismatched outcome")
end

function T.dispose_is_idempotent_and_retires_both_owners()
  local gate = makeGate()
  local session, presentation, interaction = makeSession(gate)
  session:publish(measurement(), status())
  session:dispose()
  Assert.isNil(interaction:plan(), "disposal retires the menu scope")
  Assert.throws(function()
    presentation:plan()
  end, "the disposed presentation publishes nothing")
  session:dispose()
end

function T.constructor_validates_its_collaborators()
  local gate = makeGate()
  local cmds = commands()
  local presentation = makePresentation(gate, cmds)
  local interaction = MenuInteraction.new({ commands = cmds })
  Assert.throws(function()
    MenuSession.new({ presentation = presentation, interaction = interaction })
  end, "tokenOf is required")
  Assert.throws(function()
    MenuSession.new({ interaction = interaction, tokenOf = function() end })
  end, "presentation is required")
  ---@type table<string, unknown>
  local unknownOpts = {
    presentation = presentation,
    interaction = interaction,
    tokenOf = function() end,
    bogus = true,
  }
  Assert.throws(function()
    MenuSession.new(unknownOpts --[[@as MenuSession.Options]])
  end, "unknown options are refused")
  ---@type table<string, unknown>
  local badStage = {
    presentation = presentation,
    interaction = interaction,
    tokenOf = function() end,
    stageKinds = 42,
  }
  Assert.throws(function()
    MenuSession.new(badStage --[[@as MenuSession.Options]])
  end, "stageKinds must be a callback")
end

return { tests = T }
