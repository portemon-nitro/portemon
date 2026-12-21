-- Lower-level surface plan checks over synthetic detached view records:
-- declared stage kinds, logical geometry, focus reachability, disabled
-- controls and action-binding admission through the real MenuSurface.

local Assert = require("tests.support.Assert")
local BlendWorkshopMenuSurface = require("libs.hgss.src.ui.BlendWorkshopMenuSurface")
local MenuInteraction = require("libs.ui.src.MenuInteraction")
local MenuSurface = require("libs.ui.src.MenuSurface")

local T = {}

local APRICORN_KEYS = {
  "RED_APRICORN",
  "YLW_APRICORN",
  "BLU_APRICORN",
  "GRN_APRICORN",
  "PNK_APRICORN",
  "WHT_APRICORN",
  "BLK_APRICORN",
}

local STAGE_KINDS = {
  dashboard = { add = true, inspect = true, ownServe = true, openSupply = true, close = true },
  readyNotice = { acknowledge = true, close = true },
  inspect = { back = true },
  supply = { selectPreset = true, back = true },
  recipient = { selectRecipient = true, back = true },
  confirm = { commit = true, back = true },
  result = { continue = true, back = true },
}

local function flavors()
  return { power = 20, stamina = 0, skill = 0, jump = 0, speed = 10 }
end

local function handlers()
  local result = {}
  for _, kind in ipairs({
    "add",
    "inspect",
    "ownServe",
    "openSupply",
    "close",
    "acknowledge",
    "back",
    "selectPreset",
    "selectRecipient",
    "commit",
    "continue",
  }) do
    result[kind] = function() end
  end
  return result
end

local function commands()
  return BlendWorkshopMenuSurface.commandSpecs(handlers())
end

local function view(stage, options)
  options = options or {}
  local revision = options.revision or 7
  local queue = options.queue or { "RED_APRICORN" }
  local mixer = {
    queue = queue,
    queueCapacity = 5,
    queueRemaining = 5 - #queue,
    flavors = flavors(),
    mildness = 40,
    servings = options.servings == nil and 3 or options.servings,
    mixProgress = 40,
    mixState = 1,
    ageRemainder = 0,
    revision = revision,
    notice = options.notice,
    mixThreshold = 100,
  }
  local stock = {}
  for index, key in ipairs(APRICORN_KEYS) do
    local quantity = key == "RED_APRICORN" and (options.redQuantity == nil and 3 or options.redQuantity) or 0
    stock[index] = {
      key = key,
      label = key,
      quantity = quantity,
      canAdd = quantity > 0 and #queue < 5 and options.queueFull ~= true,
    }
  end
  local result = {
    stage = stage,
    stock = stock,
    mixer = mixer,
    wallet = options.wallet or 1000,
    partyRevision = 4,
    sourceOfferIndex = options.sourceOfferIndex or 8,
    queueFull = options.queueFull == true,
    message = options.message,
  }
  if stage == "inspect" then
    result.inspect = {
      flavors = flavors(),
      mildness = 40,
      rank = {
        entries = {
          { stat = "power", amount = 20, strength = 1 },
          { stat = "speed", amount = 10, strength = 1 },
          { stat = 6, amount = 0, strength = 0 },
        },
        order = { "power", "speed", "skill", "jump", "stamina" },
        ties = 3,
        count = 2,
      },
      queue = queue,
      mixProgress = 40,
      servings = mixer.servings,
      notice = mixer.notice,
    }
  elseif stage == "supply" then
    result.offers = {}
    for index = 0, 4 do
      result.offers[#result.offers + 1] = {
        index = index,
        price = 250,
        revision = revision,
        offer = { fanCount = 0, mildness = 120, flavors = flavors() },
        label = "Preset " .. (index + 1),
      }
    end
  elseif stage == "recipient" then
    result.recipients = {
      { slot = 0, name = "CHIKORITA", isEgg = false, eligible = true },
      { slot = 1, name = "PICHU", isEgg = true, eligible = false },
    }
  elseif stage == "confirm" then
    result.confirmation = {
      offerIndex = 8,
      slot = 0,
      partyRevision = 4,
      mixerRevision = revision,
      price = options.price == nil and 0 or options.price,
      servings = mixer.servings,
      recipientName = "CHIKORITA",
      confirmationId = "8:0:4:" .. revision .. ":" .. tostring(options.price or 0),
      offer = { fanCount = 0, mildness = 40, flavors = flavors() },
      reason = options.reason,
    }
  elseif stage == "result" then
    result.result = {
      offerIndex = 8,
      slot = 0,
      servings = 2,
      aprijuice = { power = 30, stamina = 0, skill = 0, jump = 0, speed = 15 },
      recipientName = "CHIKORITA",
    }
  end
  return result
end

local function targetsByKind(token)
  local kinds = {}
  for _, target in ipairs(MenuSurface.targets(token)) do
    local kind = target.action.kind
    kinds[kind] = kinds[kind] or {}
    kinds[kind][#kinds[kind] + 1] = target
  end
  return kinds
end

local function assertReachableFocus(token)
  local graph = MenuSurface.focusGraph(token)
  local focusable = {}
  for _, target in ipairs(MenuSurface.targets(token)) do
    if target.focusable == true then
      focusable[#focusable + 1] = target
    end
  end
  Assert.isTrue(#focusable > 0, "a workshop stage exposes a focusable control")
  local seen = { [focusable[1].id] = true }
  local queue = { focusable[1].id }
  local head = 1
  while head <= #queue do
    local node = graph[queue[head]]
    head = head + 1
    assert(node ~= nil, "a reached focus node exists in the graph")
    for _, direction in ipairs({ "up", "down", "left", "right" }) do
      for _, candidate in ipairs(node[direction]) do
        if graph[candidate] ~= nil and not seen[candidate] then
          seen[candidate] = true
          queue[#queue + 1] = candidate
        end
      end
    end
  end
  for _, target in ipairs(focusable) do
    Assert.isTrue(seen[target.id] == true, "focus reaches " .. target.id)
  end
end

function T.stage_plans_admit_only_declared_kinds_and_keep_logical_geometry()
  local stages = {
    { stage = "dashboard", view = view("dashboard") },
    { stage = "readyNotice", view = view("readyNotice", { notice = "fresh" }) },
    { stage = "inspect", view = view("inspect") },
    { stage = "supply", view = view("supply") },
    { stage = "recipient", view = view("recipient") },
    { stage = "confirm", view = view("confirm") },
    { stage = "result", view = view("result") },
  }
  for _, case in ipairs(stages) do
    local token = BlendWorkshopMenuSurface.resolve(case.view, commands())
    Assert.isTrue(MenuSurface.isPlan(token), case.stage .. " resolves a genuine MenuSurface plan")
    Assert.equal(#MenuSurface.hitConflicts(token), 0, case.stage .. " has no conflicting press rectangles")
    local declared = BlendWorkshopMenuSurface.stageKinds(case.stage)
    local allowed = {}
    for _, kind in ipairs(declared) do
      allowed[kind] = true
    end
    for kind in pairs(STAGE_KINDS[case.stage]) do
      Assert.isTrue(allowed[kind] == true, case.stage .. " allowlist includes " .. kind)
    end
    for _, target in ipairs(MenuSurface.targets(token)) do
      Assert.isTrue(allowed[target.action.kind] == true, case.stage .. " admits only declared kinds")
      local rect = assert(target.hitRect, "workshop target carries its press rectangle")
      Assert.isTrue(rect.x >= 0 and rect.y >= 0, target.id .. " starts inside the logical canvas")
      Assert.isTrue(rect.x + rect.width <= 256 and rect.y + rect.height <= 192, target.id .. " stays inside 256x192")
    end
    assertReachableFocus(token)
  end
end

function T.disabled_controls_and_changing_identities_follow_the_semantic_view()
  local revisionA = BlendWorkshopMenuSurface.resolve(view("dashboard", { revision = 5 }), commands())
  local revisionB = BlendWorkshopMenuSurface.resolve(view("dashboard", { revision = 6 }), commands())
  local targetA = targetsByKind(revisionA).add[1]
  local targetB = targetsByKind(revisionB).add[1]
  Assert.equal(targetA.id, targetB.id, "the ingredient control keeps its stable id across revisions")
  Assert.isTrue(targetA.identity ~= targetB.identity, "the ingredient identity advances with the mixer revision")

  local empty = BlendWorkshopMenuSurface.resolve(
    view("dashboard", { redQuantity = 0, queue = {}, queueFull = true, servings = 0 }),
    commands()
  )
  Assert.isNil(targetsByKind(empty).add, "unavailable stock exposes no activatable add control")
  Assert.isNil(targetsByKind(empty).ownServe, "an empty mix exposes no activatable own serving control")
  local disabledAdd =
    assert(MenuSurface.targetById(empty, "add:RED_APRICORN"), "an unavailable ingredient keeps its stable add control")
  Assert.isFalse(disabledAdd.touchable == true or disabledAdd.focusable == true, "unavailable stock stays disabled")
  Assert.isNil(disabledAdd.hitRect, "a disabled ingredient accepts no press")
  local disabledServe = assert(MenuSurface.targetById(empty, "ownServe"), "an empty mix keeps its stable serve control")
  Assert.isFalse(disabledServe.touchable == true or disabledServe.focusable == true, "no servings disables serving")

  local blocked = BlendWorkshopMenuSurface.resolve(view("confirm", { reason = "Not enough money." }), commands())
  Assert.isNil(targetsByKind(blocked).commit, "an unaffordable review exposes no activatable commit control")
  Assert.notNil(targetsByKind(blocked).back, "an unaffordable review still backs out")
  local disabledCommit =
    assert(MenuSurface.targetById(blocked, "commit"), "an unaffordable review keeps its stable commit control")
  Assert.isFalse(
    disabledCommit.touchable == true or disabledCommit.focusable == true,
    "unaffordable commit stays disabled"
  )

  local recipient = BlendWorkshopMenuSurface.resolve(view("recipient", { sourceOfferIndex = 8 }), commands())
  local rows = targetsByKind(recipient).selectRecipient
  Assert.equal(#rows, 1, "only eligible party members expose activatable recipient controls")
  Assert.equal(rows[1].action.slot, 0, "the eligible recipient names its stable party slot")
  local disabledEligible =
    assert(MenuSurface.targetById(recipient, "recipient:1"), "an egg keeps its stable recipient control")
  Assert.equal(disabledEligible.action.slot, 1, "the egg control keeps its party slot identity")
  Assert.isFalse(disabledEligible.touchable == true or disabledEligible.focusable == true, "an egg stays disabled")
end

function T.stage_scope_and_payload_validators_reject_hidden_or_malformed_actions()
  local surfaceCommands = commands()
  local dashboard = BlendWorkshopMenuSurface.resolve(view("dashboard"), surfaceCommands)
  local interaction = MenuInteraction.new({ commands = surfaceCommands })
  local wrongStage = pcall(function()
    interaction:preparePublish(dashboard, { allowedKinds = BlendWorkshopMenuSurface.stageKinds("recipient") })
  end)
  Assert.isFalse(wrongStage, "a dashboard plan is refused under a recipient-only stage scope")
  local adopt = interaction:preparePublish(dashboard, {
    allowedKinds = BlendWorkshopMenuSurface.stageKinds("dashboard"),
  })
  adopt()
  Assert.isFalse(
    pcall(function()
      interaction:executeCommand({ kind = "commit", offerIndex = 0, slot = 0 }, "keyboard")
    end),
    "a hidden stage command is refused before any handler"
  )
  Assert.isFalse(
    pcall(function()
      interaction:executeCommand({ kind = "add", ingredientKey = "", revision = 0 }, "keyboard")
    end),
    "a malformed add payload is refused by the bound validator"
  )
  Assert.isFalse(
    pcall(function()
      surfaceCommands.add.validate({ kind = "add", ingredientKey = "RED_APRICORN", revision = -1 }, "add")
    end),
    "the add validator rejects an invalid revision"
  )
  Assert.isFalse(
    pcall(function()
      surfaceCommands.selectRecipient.validate(
        { kind = "selectRecipient", slot = 0, partyRevision = 1, revision = 1, offerIndex = 1, extra = 1 },
        "recipient"
      )
    end),
    "the recipient validator rejects an unknown action field"
  )
end

return { tests = T }
