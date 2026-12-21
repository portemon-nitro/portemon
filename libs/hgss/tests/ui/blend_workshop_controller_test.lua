-- Lower-level controller checks over real Mart and mon services through the
-- one bound MenuInteraction command set: detached projections, revision
-- refusals, review transitions, committed truth and completion notices.

local Arithmetic = require("libs.hgss.src.items.Aprijuice")
local Assert = require("tests.support.Assert")
local BagSave = require("libs.hgss.src.save.BagSave")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local Friendship = require("libs.mons.src.gen4.Friendship")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MartSave = require("libs.hgss.src.save.MartSave")
local MartService = require("libs.hgss.src.items.MartService")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")

local T = {}

local function fixture(options)
  options = options or {}
  local itemCatalog = ItemCatalog.new(ItemFixture.buildAssetRoot())
  local bag = HgssBagService.new({ catalog = itemCatalog, bag = BagSave.empty() })
  local apricorns = {}
  for _, key in ipairs({
    "RED_APRICORN",
    "YLW_APRICORN",
    "BLU_APRICORN",
    "GRN_APRICORN",
    "PNK_APRICORN",
    "WHT_APRICORN",
    "BLK_APRICORN",
  }) do
    apricorns[key] = true
  end
  local profile = { money = options.money or 1000, badges = {}, nationalDex = false }
  local bucket = MartSave.empty()
  for key, quantity in pairs(options.apricorns or {}) do
    bucket.apricorns[key] = quantity
  end
  bucket.aprijuice = {
    queue = options.juice.queue or {},
    flavors = options.juice.flavors or { power = 20, stamina = 0, skill = 0, jump = 0, speed = 10 },
    mildness = options.juice.mildness or 40,
    servings = options.juice.servings or 0,
    mixState = options.juice.mixState or 0,
    mixProgress = options.juice.mixProgress or 0,
    ageRemainder = options.juice.ageRemainder or 0,
  }
  local service = MartService.new({
    profile = profile,
    bag = bag,
    itemCatalog = itemCatalog,
    catalog = { cards = {}, apricorns = apricorns, seals = {}, decorations = {} },
    bucket = bucket,
  })
  local monCatalog = CatalogFixture.makeCatalog()
  local mons = HgssMonService.new({
    catalog = monCatalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0xB2E0D001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xB2E0D002, monCatalog)
  for index = 1, options.monCount or 0 do
    Assert.isTrue(
      mons:addMon(factory:createNormal(CatalogFixture.normalRequest({
        species = index == 1 and "CHIKORITA" or "EEVEE",
        level = 5,
      }))),
      "the fixture mon joins the party"
    )
  end
  return { service = service, mons = mons, profile = profile }
end

local function openController(state, opts)
  opts = opts or {}
  local MenuInteraction = require("libs.ui.src.MenuInteraction")
  local BlendWorkshopController = require("libs.hgss.src.ui.BlendWorkshopController")
  local interaction = MenuInteraction.new()
  local controller = BlendWorkshopController.new({
    service = state.service,
    monService = state.mons,
    profile = state.profile,
    menuInteraction = interaction,
    standOfferIndex = opts.standOfferIndex,
  })
  return controller, interaction
end

local function run(controller, interaction, action)
  interaction:executeCommand(action, "semantic")
  return controller:status()
end

local function recipientRow(view, slot)
  return assert(view.recipients[slot + 1], "recipient row exists for slot " .. slot)
end

function T.controller_projects_stock_mixer_identity_and_revision_refusals()
  local state = fixture({
    apricorns = { RED_APRICORN = 2 },
    juice = { servings = 3, mixState = 1 },
  })
  local controller, interaction = openController(state)
  local opened = controller:status()
  Assert.equal(opened.stage, "dashboard", "the controller opens on the dashboard")
  Assert.equal(opened.stock[1].key, "RED_APRICORN", "the first stock row is Red")
  Assert.equal(opened.stock[1].quantity, 2, "the projection reads live stock")
  Assert.equal(opened.mixer.servings, 3, "the projection reads finished servings")
  Assert.equal(opened.mixer.mixState, 1, "a notice-free view keeps the truthful persisted completion state")
  local revision = opened.mixer.revision

  local queued = run(controller, interaction, {
    kind = "add",
    ingredientKey = "RED_APRICORN",
    revision = revision,
  })
  Assert.equal(queued.stock[1].quantity, 1, "an accepted add debits exactly one stock unit")
  Assert.deepEqual(queued.mixer.queue, { "RED_APRICORN" }, "the accepted add queues one ingredient")
  Assert.isTrue(queued.mixer.revision > revision, "the accepted add advances the revision")

  local stale = run(controller, interaction, {
    kind = "add",
    ingredientKey = "RED_APRICORN",
    revision = revision,
  })
  Assert.equal(stale.stock[1].quantity, 1, "a stale add leaves stock untouched")
  Assert.equal(#stale.mixer.queue, 1, "a stale add leaves the queue untouched")
  Assert.equal(type(stale.message), "string", "a refusal carries a readable message")

  local refusedInspect = run(controller, interaction, { kind = "inspect", revision = stale.mixer.revision })
  Assert.equal(refusedInspect.stage, "dashboard", "inspection is refused while a blend is still improving")
  Assert.equal(refusedInspect.message, "Blend is still improving.", "the improving refusal is readable")
  Assert.equal(#refusedInspect.mixer.queue, 1, "a refused inspection leaves the queue untouched")
  controller:dispose()
end

function T.controller_quality_inspection_gates_on_finished_servings()
  local empty = fixture({ juice = { servings = 0 } })
  local emptyController, emptyInteraction = openController(empty)
  local emptyDashboard = emptyController:status()
  local refused = run(emptyController, emptyInteraction, {
    kind = "inspect",
    revision = emptyDashboard.mixer.revision,
  })
  Assert.equal(refused.stage, "dashboard", "inspection is refused without a finished blend")
  Assert.equal(refused.message, "No finished blend to inspect.", "the empty refusal is readable")
  emptyController:dispose()

  local state = fixture({ juice = { servings = 3, mixState = 1 } })
  local controller, interaction = openController(state)
  local dashboard = controller:status()
  local inspected = run(controller, interaction, { kind = "inspect", revision = dashboard.mixer.revision })
  Assert.equal(inspected.stage, "inspect", "a finished blend can be inspected")
  Assert.deepEqual(
    inspected.inspect.rank.entries,
    Arithmetic.rank({
      flavors = inspected.mixer.flavors,
      mildness = inspected.mixer.mildness,
    }).entries,
    "inspection reports the shared ranking"
  )
  local back = run(controller, interaction, { kind = "back", stage = "inspect" })
  Assert.equal(back.stage, "dashboard", "back returns inspection to the dashboard")
  controller:dispose()
end

function T.controller_refuses_adds_to_a_full_queue_without_debiting_stock()
  local state = fixture({
    apricorns = { RED_APRICORN = 2 },
    juice = { queue = { "RED_APRICORN", "RED_APRICORN", "RED_APRICORN", "RED_APRICORN", "RED_APRICORN" } },
  })
  local controller, interaction = openController(state)
  local dashboard = controller:status()
  Assert.equal(dashboard.stock[1].canAdd, true, "stocked ingredients stay activatable when the queue is full")
  local refused = run(controller, interaction, {
    kind = "add",
    ingredientKey = "RED_APRICORN",
    revision = dashboard.mixer.revision,
  })
  Assert.equal(refused.message, "Blend queue is full.", "a full queue refuses with a readable message")
  Assert.equal(refused.stock[1].quantity, 2, "a full-queue refusal debits no stock")
  Assert.equal(#refused.mixer.queue, 5, "a full-queue refusal leaves the queue unchanged")
  Assert.equal(refused.stage, "dashboard", "a full-queue refusal stays on the dashboard")
  controller:dispose()
end

function T.controller_serves_own_juice_atomically()
  local state = fixture({ money = 300, monCount = 2, juice = { servings = 3, mixState = 1 } })
  local controller, interaction = openController(state)
  local dashboard = controller:status()
  Assert.equal(dashboard.stage, "dashboard", "the controller starts ready to serve")

  local recipient = run(controller, interaction, {
    kind = "ownServe",
    revision = dashboard.mixer.revision,
  })
  Assert.equal(recipient.stage, "recipient", "own serving opens the recipient stage")
  Assert.equal(recipientRow(recipient, 0).eligible, true, "the first party member is eligible")
  local moodBefore = state.mons:partyMon(0).mood
  local served = run(controller, interaction, {
    kind = "selectRecipient",
    slot = 0,
    partyRevision = recipient.partyRevision,
    revision = recipient.mixer.revision,
    offerIndex = Arithmetic.OWN_INDEX,
  })
  Assert.equal(served.stage, "result", "choosing a recipient feeds immediately and publishes its result")
  Assert.deepEqual(served.result.aprijuice, Arithmetic.modifiers(state.service:aprijuiceOffer(Arithmetic.OWN_INDEX)))
  Assert.equal(served.result.servings, 2, "the own result reports the remaining servings")
  Assert.equal(served.result.charged, nil, "the own serving charges nothing")
  Assert.equal(state.mons:partyMon(0).mood, Friendship.applyMood(moodBefore, 30))
  Assert.equal(state.profile.money, 300, "the own serving never debits the wallet")

  local repeatRecipient = run(controller, interaction, { kind = "continue", stage = "result" })
  Assert.equal(repeatRecipient.stage, "recipient", "continuing an own result returns to the recipient picker")
  Assert.equal(repeatRecipient.sourceOfferIndex, Arithmetic.OWN_INDEX, "the picker keeps the own offer for a repeat serving")
  local secondServe = run(controller, interaction, {
    kind = "selectRecipient",
    slot = 1,
    partyRevision = repeatRecipient.partyRevision,
    revision = repeatRecipient.mixer.revision,
    offerIndex = Arithmetic.OWN_INDEX,
  })
  Assert.equal(secondServe.stage, "result", "a repeat serving feeds from the returned picker")
  local backToPicker = run(controller, interaction, { kind = "back", stage = "result" })
  Assert.equal(backToPicker.stage, "recipient", "backing out of an own result returns to the picker")
  local backDashboard = run(controller, interaction, { kind = "back", stage = "recipient" })
  Assert.equal(backDashboard.stage, "dashboard", "backing out of the picker returns to the dashboard")
  controller:dispose()
end

function T.controller_refuses_own_serving_while_a_blend_is_improving()
  local state = fixture({
    juice = { servings = 3, mixState = 1, queue = { "RED_APRICORN" } },
  })
  local controller, interaction = openController(state)
  local dashboard = controller:status()
  local refused = run(controller, interaction, {
    kind = "ownServe",
    revision = dashboard.mixer.revision,
  })
  Assert.equal(refused.stage, "dashboard", "a pending blend keeps the workshop on the dashboard")
  Assert.equal(type(refused.message), "string", "the improving refusal carries a readable message")
  Assert.equal(state.service:aprijuiceState().servings, 3, "no serving is consumed while improving")
  controller:dispose()
end

function T.controller_cancel_dismisses_the_ready_notice_to_the_dashboard()
  local state = fixture({
    juice = { servings = 3, mixState = 2 },
  })
  local controller = openController(state)
  Assert.equal(controller:status().stage, "readyNotice", "the pending completion opens on the ready notice")
  controller:step({ { type = "cancel" } })
  Assert.equal(controller:status().stage, "dashboard", "cancel dismisses the notice to the dashboard")
  Assert.isNil(controller:takeResult(), "cancel on the notice does not close the workshop")
  Assert.isNil(state.service:aprijuiceState().notice, "dismissing consumes the notice")
  controller:dispose()
end

function T.controller_acknowledges_only_a_current_pending_notice()
  local state = fixture({
    juice = { servings = 3, mixState = 2 },
  })
  local controller, interaction = openController(state)
  local notice = controller:status()
  Assert.equal(notice.stage, "readyNotice", "a pending completion opens on the ready notice")
  Assert.equal(notice.mixer.notice, "fresh", "the notice reports its persisted discriminator")
  Assert.isTrue(state.service:tryGiveApricorn("BLU_APRICORN", 1), "an external change advances the mixer revision")
  local stale = run(controller, interaction, {
    kind = "acknowledge",
    notice = "fresh",
    revision = notice.mixer.revision,
  })
  Assert.equal(stale.stage, "readyNotice", "a stale acknowledgment leaves the notice pending")
  Assert.equal(state.service:aprijuiceState().notice, "fresh", "the persisted notice is unchanged by refusal")
  local cleared = run(controller, interaction, {
    kind = "acknowledge",
    notice = stale.mixer.notice,
    revision = stale.mixer.revision,
  })
  Assert.equal(cleared.stage, "dashboard", "a current acknowledgment returns to the dashboard")
  Assert.equal(cleared.mixer.notice, nil, "the acknowledged view publishes no notice")
  Assert.equal(cleared.mixer.servings, 3, "acknowledging keeps the finished servings")
  Assert.equal(state.service:aprijuiceState().mixState, 1, "acknowledging persists the consumed state")
  controller:dispose()
end

function T.stand_controller_feeds_its_preset_free_and_repeats_until_quit()
  local state = fixture({ money = 1000, monCount = 2, juice = { servings = 3, mixState = 1 } })
  local controller, interaction = openController(state, { standOfferIndex = 2 })
  local opened = controller:status()
  Assert.equal(opened.stage, "recipient", "the stand opens straight on the recipient picker")
  Assert.equal(opened.sourceOfferIndex, 2, "the stand keeps its offer identity")
  local served = run(controller, interaction, {
    kind = "selectRecipient",
    slot = 0,
    partyRevision = opened.partyRevision,
    revision = opened.mixer.revision,
    offerIndex = 2,
  })
  Assert.equal(served.stage, "result", "choosing a recipient feeds the stand juice immediately")
  Assert.deepEqual(served.result.aprijuice, Arithmetic.modifiers(assert(state.service:aprijuiceOffer(2))))
  Assert.isTrue(served.result.charged == nil or served.result.charged == 0, "the stand serving itself charges nothing")
  Assert.equal(state.profile.money, 1000, "the script-side charge has not happened inside the screen")
  Assert.equal(state.service:aprijuiceState().servings, 3, "preset servings never consume the own juice")
  local again = run(controller, interaction, { kind = "continue", stage = "result" })
  Assert.equal(again.stage, "recipient", "continuing after a drink returns to the picker for another mon")
  local second = run(controller, interaction, {
    kind = "selectRecipient",
    slot = 1,
    partyRevision = again.partyRevision,
    revision = again.mixer.revision,
    offerIndex = 2,
  })
  Assert.equal(second.stage, "result", "a second mon can drink in the same stand session")
  run(controller, interaction, { kind = "continue", stage = "result" })
  run(controller, interaction, { kind = "back", stage = "recipient" })
  Assert.deepEqual(controller:takeResult(), { kind = "closed", juiceUsed = true })
  controller:dispose()
end

function T.stand_controller_cancel_without_drinking_reports_unused()
  local state = fixture({ money = 1000, monCount = 1, juice = { servings = 3, mixState = 1 } })
  local controller = openController(state, { standOfferIndex = 0 })
  Assert.equal(controller:status().stage, "recipient")
  controller:step({ { type = "cancel" } })
  Assert.deepEqual(controller:takeResult(), { kind = "closed", juiceUsed = false })
  Assert.equal(state.profile.money, 1000)
  controller:dispose()
end

return { tests = T }
