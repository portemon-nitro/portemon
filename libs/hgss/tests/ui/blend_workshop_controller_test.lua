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

local function openController(state)
  local MenuInteraction = require("libs.ui.src.MenuInteraction")
  local BlendWorkshopController = require("libs.hgss.src.ui.BlendWorkshopController")
  local interaction = MenuInteraction.new()
  local controller = BlendWorkshopController.new({
    service = state.service,
    monService = state.mons,
    profile = state.profile,
    menuInteraction = interaction,
  })
  return controller, interaction
end

local function drain(controller)
  for _ = 1, 8 do
    controller:step({})
  end
end

local function run(controller, interaction, action)
  interaction:executeCommand(action, "semantic")
  drain(controller)
  return controller:status()
end

local function recipientRow(view, slot)
  return assert(view.recipients[slot + 1], "recipient row exists for slot " .. slot)
end

local function commitAction(view)
  local confirmation = assert(view.confirmation, "review stage carries its confirmation")
  return {
    kind = "commit",
    offerIndex = confirmation.offerIndex,
    slot = confirmation.slot,
    partyRevision = confirmation.partyRevision,
    mixerRevision = confirmation.mixerRevision,
    price = confirmation.price,
    confirmationId = confirmation.confirmationId,
  }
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
  Assert.equal(opened.mixer.mixState, 0, "a notice-free view reports the idle completion state")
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

  local inspected = run(controller, interaction, { kind = "inspect", revision = stale.mixer.revision })
  Assert.equal(inspected.stage, "inspect", "inspect enters the read-only inspection stage")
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

function T.controller_serves_and_purchases_atomically_and_refreshes_a_stale_review()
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
  local confirm = run(controller, interaction, {
    kind = "selectRecipient",
    slot = 0,
    partyRevision = recipient.partyRevision,
    revision = recipient.mixer.revision,
    offerIndex = Arithmetic.OWN_INDEX,
  })
  Assert.equal(confirm.stage, "confirm", "choosing a recipient opens the review")
  Assert.equal(confirm.confirmation.offerIndex, Arithmetic.OWN_INDEX, "the review keeps the own offer identity")
  local moodBefore = state.mons:partyMon(0).mood
  local served = run(controller, interaction, commitAction(confirm))
  Assert.equal(served.stage, "result", "confirming the own serving publishes its result")
  Assert.deepEqual(served.result.aprijuice, Arithmetic.modifiers(state.service:aprijuiceOffer(Arithmetic.OWN_INDEX)))
  Assert.equal(served.result.servings, 2, "the own result reports the remaining servings")
  Assert.equal(served.result.charged, nil, "the own serving charges nothing")
  Assert.equal(state.mons:partyMon(0).mood, Friendship.applyMood(moodBefore, 20))
  Assert.equal(state.profile.money, 300, "the own serving never debits the wallet")

  local backDashboard = run(controller, interaction, { kind = "continue", stage = "result" })
  Assert.equal(backDashboard.stage, "dashboard", "continuing an own result returns to the dashboard")
  local supply = run(controller, interaction, { kind = "openSupply", revision = backDashboard.mixer.revision })
  Assert.equal(supply.stage, "supply", "the supplier opens as its own tab")
  Assert.equal(#supply.offers, Arithmetic.PRESET_COUNT, "the supplier lists every solo preset")
  local offer = supply.offers[1]
  Assert.equal(offer.price, 250, "the first preset carries its flat price")
  local presetRecipient = run(controller, interaction, {
    kind = "selectPreset",
    offerIndex = 0,
    revision = offer.revision,
    price = offer.price,
  })
  Assert.equal(presetRecipient.stage, "recipient", "selecting a preset opens the recipient stage")
  local presetConfirm = run(controller, interaction, {
    kind = "selectRecipient",
    slot = 0,
    partyRevision = presetRecipient.partyRevision,
    revision = presetRecipient.mixer.revision,
    offerIndex = 0,
  })
  Assert.equal(presetConfirm.stage, "confirm", "choosing a preset recipient opens its review")
  local staleCommit = commitAction(presetConfirm)
  local partyBeforeStale = state.mons:partyAprijuice(0)
  Assert.isTrue(state.service:tryGiveApricorn("YLW_APRICORN", 1), "an external stock change advances the revision")
  local refused = run(controller, interaction, staleCommit)
  Assert.equal(refused.stage, "recipient", "a stale review refreshes back to the recipient picker")
  Assert.equal(state.profile.money, 300, "a stale review never charges the wallet")
  Assert.deepEqual(state.mons:partyAprijuice(0), partyBeforeStale, "a stale review never rewrites the party row")
  local freshRecipient = run(controller, interaction, {
    kind = "selectRecipient",
    slot = 0,
    partyRevision = refused.partyRevision,
    revision = refused.mixer.revision,
    offerIndex = 0,
  })
  Assert.equal(freshRecipient.stage, "confirm", "a fresh recipient choice returns to review")
  local bought = run(controller, interaction, commitAction(freshRecipient))
  Assert.equal(bought.stage, "result", "a current preset review commits its result")
  Assert.equal(bought.result.charged, 250, "the result reports the exact committed charge")
  Assert.equal(bought.result.servings, 2, "the preset purchase leaves own servings intact")
  Assert.equal(state.profile.money, 50, "the wallet is debited exactly once")
  Assert.deepEqual(bought.result.aprijuice, Arithmetic.modifiers(state.service:aprijuiceOffer(0)))
  Assert.equal(state.service:aprijuiceState().servings, 2, "the own serving count is unchanged by the purchase")
  local returnedSupply = run(controller, interaction, { kind = "continue", stage = "result" })
  Assert.equal(returnedSupply.stage, "supply", "continuing a preset result returns to the supplier")
  Assert.equal(returnedSupply.wallet, 50, "the supplier shows the refreshed wallet")
  local dashboardAgain = run(controller, interaction, { kind = "back", stage = "supply" })
  Assert.equal(dashboardAgain.stage, "dashboard", "backing out of the supplier returns to the dashboard")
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

return { tests = T }
