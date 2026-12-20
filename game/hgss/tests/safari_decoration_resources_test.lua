-- Safari decoration screen lifecycle at the preparation seam: a
-- ready candidate publishes one coherent generation, a failed or
-- pending candidate never replaces it, cancellation while preparing
-- releases without publishing, and every per-open lease releases
-- exactly once. The injected lease stands in for the GPU bundle
-- only; input, view publication, and result ownership stay
-- production composition. No ROM and no drawing at this boundary.

local Assert = require("tests.support.Assert")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = {
    tags = { "safari" },
  },
  tests = {},
}

---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@return table composition module
local function composition()
  return requireFeature(
    "game.hgss.src.safari.SafariDecorationComposition",
    "the safari decoration screen factory does not exist yet: the arrangement screen cannot open"
  )
end

---@param objectId integer
---@return table entry
local function entry(objectId)
  return {
    objectId = objectId,
    width = 1,
    height = 1,
    placementRequiresSurf = false,
    sizeClass = 0,
    modelKey = "model-" .. objectId,
    femaleModelKey = objectId == 18 and "model-18f" or nil,
  }
end

---@param facts table?
---@return table open facts
local function openFacts(facts)
  facts = facts or {}
  return {
    objects = facts.objects or { entry(0), entry(12), entry(18) },
    slotsLeft = facts.slotsLeft or 30,
    surfing = facts.surfing == true,
    spots = facts.spots
      or {
        [0] = { valid = true },
        [1] = { valid = true },
        [2] = { valid = true },
        [3] = { valid = true },
      },
    cursorPos = facts.cursorPos or 0,
    gender = facts.gender or "male",
    inputMode = "buttons",
  }
end

---@param inner table lease with prepare()
---@return table lease, fun(): integer releases
local function countingLease(inner)
  local releases = 0
  local lease = {}
  function lease:prepare()
    return inner:prepare()
  end
  function lease:release()
    releases = releases + 1
  end
  return lease, function()
    return releases
  end
end

---@return table ready lease
local function readyLease()
  local lease = {}
  function lease:prepare()
    local port = { headlessTrap = true }
    function port.draw()
      error("the headless decoration screen never draws through its renderer port", 0)
    end
    return { kind = "ready", assets = { renderer = port } }
  end
  return lease
end

---@param lease table
---@return table runtime fake carrying the preparation binding
local function runtimeWithLease(lease)
  local runtime = {
    input = FieldInput.new(),
    audio = {
      play = function() end,
    },
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
    presentationDisplay = {
      width = 512,
      height = 384,
      pixelRatio = 1,
      signature = "dual",
      topology = ScreenTopology.dualDisplay(
        { id = "world", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
        { id = "aux", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
      ),
    },
    presentationOverrides = {},
    uiManifest = {
      yesNoPrompt = {
        shapes = {
          compact = {
            width = 48,
            height = 32,
            yes = { normal = {}, selected = {} },
            no = { normal = {}, selected = {} },
          },
        },
      },
    },
    bindSafariDecorationPreparation = function(_, acquire)
      assert(type(acquire) == "function", "the preparation binding carries its acquisition")
      return 1
    end,
    unbindSafariDecorationPreparation = function() end,
    _safariDecorationPreparation = {
      id = 1,
      acquire = function()
        return lease
      end,
    },
  }
  return runtime
end

---@param screen table
---@return table status
local function waitPrepared(screen)
  for _ = 1, 240 do
    local status = screen:status()
    if status.preparing == false then
      return status
    end
    screen:updateFixed({})
  end
  error("the decoration screen never becomes ready for input", 0)
end

---@param screen table
---@return table status
local function waitReady(screen)
  local status = waitPrepared(screen)
  for _ = 1, 16 do
    if status.brightness == nil then
      return status
    end
    screen:updateFixed({})
    status = screen:status()
  end
  error("the decoration entry fade never settles", 0)
end

---@param screen table
---@param event table
---@return table view
local function send(screen, event)
  screen:updateFixed({ event })
  for _ = 1, 240 do
    local view = screen:status().view
    if view ~= nil and view.animating == false then
      if view.exiting ~= true then
        return view
      end
      -- A terminal edge dwells through the six-step exit fade
      -- before the screen publishes its result.
      for _ = 1, 6 do
        screen:updateFixed({})
      end
      return screen:status().view
    end
    screen:updateFixed({})
  end
  error("the decoration screen never settles", 0)
end

function T.tests.ready_candidate_publishes_and_releases_exactly_once()
  local lease, releases = countingLease(readyLease())
  local screen = composition().open(runtimeWithLease(lease), openFacts())
  local status = waitReady(screen)
  Assert.equal(status.uiInput, "safari-decoration", "the ready screen owns the decoration input lane")
  Assert.notNil(status.view, "the ready screen publishes its view")
  local view = send(screen, { type = "navigate", direction = "right" })
  Assert.equal(view.cursorPos, 1, "semantic input drives the published screen")
  Assert.isTrue(view.previewModelKey ~= nil, "the published view names its preview model")
  send(screen, { type = "confirm" })
  send(screen, { type = "confirm" })
  local result = screen:takeResult()
  Assert.isTrue(result ~= nil, "the screen publishes its placement result")
  Assert.equal(result.objectId, 12, "the confirmed object is the result")
  screen:dispose()
  screen:dispose()
  Assert.equal(releases(), 1, "the per-open lease releases exactly once")
  Assert.isNil(screen:takeResult(), "the result publishes exactly once")
end

function T.tests.failed_candidate_publishes_nothing()
  local inner = {}
  function inner:prepare()
    return { kind = "failed", error = "injected decoration preparation failure" }
  end
  local lease, releases = countingLease(inner)
  local screen = composition().open(runtimeWithLease(lease), openFacts())
  local failed = false
  for _ = 1, 240 do
    local status = screen:status()
    if status.preparationError ~= nil then
      failed = true
      break
    end
    screen:updateFixed({})
  end
  Assert.isTrue(failed, "the failed candidate surfaces as a preparation error")
  Assert.isNil(screen:status().view, "the failed candidate publishes no view")
  Assert.isNil(screen:takeResult(), "the failed candidate publishes no result")
  screen:dispose()
  Assert.equal(releases(), 1, "the failed screen releases its lease exactly once")
end

function T.tests.cancellation_while_preparing_releases_without_publishing()
  local polls = 0
  local inner = {}
  function inner:prepare()
    polls = polls + 1
    return { kind = "pending" }
  end
  local lease, releases = countingLease(inner)
  local screen = composition().open(runtimeWithLease(lease), openFacts())
  screen:updateFixed({})
  screen:updateFixed({})
  Assert.isTrue(screen:status().preparing, "a pending candidate keeps the screen preparing")
  Assert.isNil(screen:status().view, "a pending candidate publishes no view")
  screen:dispose()
  Assert.isTrue(polls >= 1, "preparation was actually polled before cancellation")
  Assert.equal(releases(), 1, "cancellation releases the preparing lease exactly once")
  screen:dispose()
  Assert.equal(releases(), 1, "a second dispose releases nothing more")
end

function T.tests.preview_model_follows_the_latest_selection()
  local lease = countingLease(readyLease())
  local screen = composition().open(runtimeWithLease(lease), openFacts({ gender = "female" }))
  waitReady(screen)
  local view = screen:status().view
  Assert.equal(view.previewModelKey, "model-0", "the opening selection previews its model")
  send(screen, { type = "navigate", direction = "down" })
  view = screen:status().view
  Assert.equal(view.previewModelKey, "model-18f", "the female statue previews her gendered model")
  send(screen, { type = "navigate", direction = "right" })
  send(screen, { type = "navigate", direction = "left" })
  view = screen:status().view
  Assert.equal(view.previewModelKey, "model-18f", "the preview follows the settled selection only")
  screen:dispose()
end

-- Retail touch activates on touch-new: the press itself chooses the
-- pressed cell's object, and no later release (after keyboard input
-- in the new stage) can retarget the activation onto another page's
-- object under the same rectangle.
function T.tests.held_touch_activates_on_press_and_release_never_retargets()
  local objects = {}
  for objectId = 0, 6 do
    objects[#objects + 1] = entry(objectId)
  end
  local lease = countingLease(readyLease())
  local screen = composition().open(runtimeWithLease(lease), openFacts({ objects = objects }))
  waitReady(screen)
  -- Pointer down on the first sub-pane cell (host coords: aux pane
  -- at y192, cell rect y40..72): touch-new activates object 0 now.
  screen:updateFixed({ { type = "pointer_down", x = 64, y = 248, pointerId = "mouse" } })
  local view = screen:status().view
  Assert.equal(view.stage, "confirmPlace", "the press itself opens the confirmation")
  Assert.equal(view.selectedObjectId, 0, "the pressed cell's object is the subject")
  send(screen, { type = "navigate", direction = "right" })
  screen:updateFixed({ { type = "pointer_up", x = 64, y = 248, pointerId = "mouse" } })
  for _ = 1, 10 do
    screen:updateFixed({})
  end
  view = screen:status().view
  Assert.equal(view.stage, "confirmPlace", "the stale release retargets nothing")
  Assert.equal(view.selectedObjectId, 0, "the subject is still the pressed object")
  Assert.isNil(screen:takeResult(), "the stale release publishes no result")
  screen:dispose()
end

-- A prepared candidate's resources adopt only through the
-- commitment the screen invokes after plan validation: a commit
-- failure fails the screen (and releases the lease), while a clean
-- commit happens exactly once at publication.
function T.tests.commitment_adopts_after_validation_and_failure_fails_closed()
  local commits = 0
  local failing = {}
  function failing:prepare()
    local port = { headlessTrap = true }
    function port.draw()
      error("the headless decoration screen never draws through its renderer port", 0)
    end
    local commitment = {}
    function commitment:commit()
      commits = commits + 1
      return "injected retirement failure"
    end
    return { kind = "ready", assets = { renderer = port }, commitment = commitment }
  end
  function failing:release()
    commits = commits + 100
  end
  local screen = composition().open(runtimeWithLease(failing), openFacts())
  local failed = false
  for _ = 1, 240 do
    if screen:status().preparationError ~= nil then
      failed = true
      break
    end
    screen:updateFixed({})
  end
  Assert.isTrue(failed, "a retirement failure at commit surfaces as a preparation error")
  Assert.equal(commits, 101, "the commitment ran once and the lease released exactly once")
  screen:dispose()
end


-- The native entry fade withholds every input edge for six steps and
-- paints a black ramp, and the exit fade dwells six steps before the
-- terminal result publishes.
function T.tests.entry_and_exit_fades_gate_input_and_result_publication()
  local lease, releases = countingLease(readyLease())
  local screen = composition().open(runtimeWithLease(lease), openFacts())
  local prepared = waitPrepared(screen)
  Assert.equal(prepared.brightness, 16, "the entry fade begins fully black")
  screen:updateFixed({ { type = "pointer_down", x = 64, y = 248, pointerId = "fade" } })
  local status = screen:status()
  Assert.equal(status.view.stage, "selectObject", "a touch during the entry fade activates nothing")
  Assert.equal(status.view.inputMode, "buttons", "a touch during the entry fade switches no modality")
  Assert.isTrue(
    status.brightness > 0 and status.brightness < 16,
    "the entry fade advances one brightness step per fixed tick"
  )
  screen:updateFixed({ { type = "cancel" } })
  Assert.isFalse(screen:status().view.exiting == true, "a button during the entry fade exits nothing")
  for _ = 1, 4 do
    screen:updateFixed({})
  end
  Assert.equal(screen:status().brightness, 0, "the entry fade lands at zero on its sixth step")
  screen:updateFixed({})
  Assert.isNil(screen:status().brightness, "the entry fade is done after six steps")
  screen:updateFixed({ { type = "cancel" } })
  Assert.isTrue(screen:status().view.exiting == true, "the first settled edge exits the list")
  Assert.isNil(screen:takeResult(), "the terminal result waits for the exit fade")
  local exitBrightness = screen:status().brightness
  Assert.isTrue(
    type(exitBrightness) == "number" and exitBrightness > 0 and exitBrightness < 16,
    "the exit fade ramps toward black"
  )
  for _ = 1, 4 do
    screen:updateFixed({})
  end
  Assert.isNil(screen:takeResult(), "the result still waits mid exit fade")
  for _ = 1, 3 do
    screen:updateFixed({})
  end
  local result = screen:takeResult()
  Assert.isTrue(result ~= nil and result.objectId == 255, "the result publishes after the six-step exit fade")
  screen:dispose()
  Assert.equal(releases(), 1, "the fade screen releases its lease exactly once")
end

return T
