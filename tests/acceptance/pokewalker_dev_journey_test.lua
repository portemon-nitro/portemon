-- Desktop development companion loop over the production offline session:
-- cancel/retry departure, Insert-credited steps, Watts remainder, exact mon
-- recall, and independent credit for a second save. The Insert key route
-- itself is pinned by the app-owned dev-input suite; this journey drives
-- the same simulated source the keypress publishes through.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Journey = require("tests.support.PokewalkerJourney")
local FakeCache = require("tests.support.FakeCache")
local SaveFs = require("libs.storage.src.SaveFs")
local StepSource = require("app.src.pokewalker.StepSource")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = { "field-runtime", "map-data:7", "map:7", "audio-bank:730", "mon-catalog:global",
      "pokewalker:global" },
    tags = { "pokewalker", "dev", "acceptance" },
  },
  tests = {},
}

local function simulatedSource()
  return StepSource.new({
    storage = SaveFs.global(FakeCache.new()),
    simulated = true,
    now = function()
      return 1704110400
    end,
  })
end

local function departViaScreen(screen)
  Journey.activate(screen, "depart")
  Journey.activate(screen, "select_mon", { box = 0, slot = 0 })
  Journey.activate(screen, "select_course", { courseId = 1 })
end

function T.tests.dev_insert_loop_departs_credits_and_recalls_exact_mon_once()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local source = simulatedSource()
  local store = Journey.isolatedStore()
  local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "DEVLOOP")
  local otherId = Journey.seedSave(store, Journey.templateRecord(versionId), "OTHER")
  local ok, err = xpcall(function()
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    local screen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = session,
      source = source,
      origin = "title",
    })
    local home = Journey.screenStatus(screen)
    Assert.equal(home.mode or home.sessionMode, "offline", "the standalone screen binds the offline session")
    Assert.isNil(session:view().active, "the save starts with nobody away")
    Journey.assertOnlyRealActions(home)

    departViaScreen(screen)
    Journey.activate(screen, "back")
    local afterCancel = session:view()
    Assert.isNil(afterCancel.active, "backing out of confirmation mutates nothing")
    Assert.equal(store.saves, 0, "a cancelled departure writes nothing")

    departViaScreen(screen)
    Journey.activate(screen, "confirm_depart")
    Assert.equal(store.saves, 1, "one confirmed departure publishes exactly once")
    local away = session:view()
    Assert.notNil(away.active, "the home screen now shows the companion")
    Assert.equal(away.active.mon.species, "CHIKORITA", "the chosen mon is away")
    local boxedReload = assert(store:load(saveId))
    Assert.isFalse(boxedReload.mons.boxes.boxes[1].slots[1], "the away mon left its box slot")

    local baselineTotal = source:snapshot().total
    for _ = 1, 21 do
      Assert.isTrue(source:addDebugStep(), "each Insert publishes one simulated step")
    end
    Assert.equal(source:snapshot().total, baselineTotal + 21, "21 presses credit 21 steps")
    session:refresh()
    local credited = session:view()
    Assert.notNil(credited.active, "the companion is still away after credit")
    Assert.equal(credited.active.steps, 21, "the stroll counts every accepted press")
    Assert.equal(credited.active.watts, 1, "Watts floor at one per twenty steps with remainder kept")

    Journey.activate(screen, "recall")
    Journey.activate(screen, "confirm_recall")
    local recalled = session:view()
    Assert.isNil(recalled.active, "recall brings the companion home")
    Assert.equal(recalled.lifetimeSteps, 21, "lifetime steps keep the completed stroll")
    Assert.equal(recalled.lifetimeWatts, 1, "unspent Watts are received on recall")
    Assert.isTrue(store.saves >= 3, "refresh and recall each publish through the one store")
    local homeReload = assert(store:load(saveId))
    local returned = assert(homeReload.mons.boxes.boxes[1].slots[1], "the exact mon returns to its original box")
    Assert.equal(returned.species, "CHIKORITA", "the returned mon is the departed mon")

    local otherSession = Journey.offlineSession({ store = store, saveId = otherId, cacheFs = cacheFs, source = source })
    local otherScreen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = otherSession,
      source = source,
      origin = "title",
    })
    departViaScreen(otherScreen)
    Journey.activate(otherScreen, "confirm_depart")
    for _ = 1, 20 do
      Assert.isTrue(source:addDebugStep(), "the shared stream keeps counting for the second save")
    end
    Journey.activate(otherScreen, "recall")
    Journey.activate(otherScreen, "confirm_recall")
    local otherView = otherSession:view()
    Assert.equal(otherView.lifetimeSteps, 20, "the second save credits only its own delta")
    Assert.equal(otherView.lifetimeWatts, 1, "the second save converts its own Watts")
    local firstReload = assert(store:load(saveId))
    Assert.equal(firstReload.pokewalker.lifetimeSteps, 21, "the first save is untouched by the second stroll")

    Journey.closeScreen(screen)
    Journey.closeScreen(otherScreen)
    session:close()
    otherSession:close()
  end, debug.traceback)
  source:close()
  release()
  if not ok then
    error(err, 0)
  end
end

return T
