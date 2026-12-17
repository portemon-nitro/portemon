-- Recovery and layout: an unavailable source never blocks recall, a full
-- PC refuses recall without moving anything, freeing a slot lets the same
-- recall succeed, and permission/pin answers stay truthful. Optional-art
-- absence is owned by the visual preparation suites; here the screen must
-- open and recall regardless of source status.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Fixture = require("tests.support.PokewalkerFixture")
local Journey = require("tests.support.PokewalkerJourney")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:7",
      "map:7",
      "audio-bank:730",
      "pokewalker:global",
      "mon-catalog:global",
    },
    tags = { "pokewalker", "recovery", "acceptance" },
  },
  tests = {},
}

local function fillAllBoxes(store, saveId)
  local record = assert(store:load(saveId))
  local active = assert(record.pokewalker and record.pokewalker.active, "the away companion fills the fixture")
  local mon = Journey.copy(active.mon)
  for box = 1, #record.mons.boxes.boxes do
    local slots = record.mons.boxes.boxes[box].slots
    for slot = 1, #slots do
      slots[slot] = Journey.copy(mon)
    end
  end
  Assert.isTrue(store:save(record), "the full-PC record publishes through the store")
  store.saves = 0
end

function T.tests.unavailable_source_recovers_and_full_pc_refuses_without_loss()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local source = Journey.countingSource(0, "ready")
  local store = Journey.isolatedStore()
  local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "RECOVER")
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
    Journey.activate(screen, "depart")
    Journey.activate(screen, "select_mon", { box = 0, slot = 0 })
    Journey.activate(screen, "select_course", { courseId = 0 })
    Journey.activate(screen, "confirm_depart")
    Assert.notNil(session:view().active, "the fixture companion is away")
    Journey.closeScreen(screen)
    session:close()

    source.status = "unavailable"
    session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    screen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = session,
      source = source,
      origin = "title",
    })
    local recovery = Journey.screenStatus(screen)
    Assert.equal(recovery.sourceStatus or recovery.status, "unavailable", "the screen reports the dead source honestly")
    Journey.assertOnlyRealActions(recovery)
    for _, id in ipairs(recovery.actions) do
      Assert.isTrue(id ~= "depart", "recovery offers no new departure from the active home")
    end

    fillAllBoxes(store, saveId)
    local fullSession = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    local fullScreen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = fullSession,
      source = source,
      origin = "title",
    })
    Journey.activate(fullScreen, "recall")
    Journey.activate(fullScreen, "recall_last_good")
    local refused = fullSession:view()
    Assert.notNil(refused.active, "a full PC keeps the companion away and intact")
    Assert.equal(store.saves, 0, "the refused recall publishes nothing")
    Journey.closeScreen(fullScreen)
    fullSession:close()
    Journey.closeScreen(screen)
    session:close()

    local record = assert(store:load(saveId))
    record.mons.boxes.boxes[1].slots[1] = false
    Assert.isTrue(store:save(record), "freeing a slot publishes")
    store.saves = 0
    local freed = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    local freedScreen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = freed,
      source = source,
      origin = "title",
    })
    Journey.activate(freedScreen, "recall")
    Journey.activate(freedScreen, "recall_last_good")
    Assert.isNil(freed:view().active, "the same recall succeeds once a slot is free, with no permission gate")
    local returned = assert(store:load(saveId))
    Assert.notNil(returned.mons.boxes.boxes[1].slots[1], "the companion lands in the freed original box")
    Journey.closeScreen(freedScreen)
    freed:close()
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

function T.tests.permission_and_pin_answers_are_truthful_and_layout_targets_match_actions()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local source = Journey.countingSource(0, "permission_required")
  local native = Journey.fakeNative({ pinSupported = true, pinStatus = "requested" })
  local store = Journey.isolatedStore()
  local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "LAYOUT")
  local ok, err = xpcall(function()
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    local measureDisplay = Fixture.measuring(320, 240)
    local screen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = session,
      source = source,
      native = native,
      origin = "shortcut",
      measureDisplay = function()
        return measureDisplay()
      end,
    })
    Journey.tickScreen(screen, 5)
    local status = Journey.screenStatus(screen)
    Assert.equal(
      status.sourceStatus or status.status,
      "permission_required",
      "a permission state is shown before anything is asked"
    )
    Journey.activate(screen, "permission")
    Assert.equal(source.permissionRequests, 1, "the permission action asks the source exactly once")
    Journey.activate(screen, "pin_shortcut")
    Assert.equal(native.pinRequests, 1, "the pin action asks the native layer exactly once")

    local targets = assert(status.targets or status.layout, "the screen publishes hit targets beside its actions")
    Assert.isTrue(type(targets) == "table", "layout targets are a record")
    local rects = {}
    for _, id in ipairs(status.actions) do
      local rect = targets[id]
      if rect ~= nil then
        rects[id] = rect
        Assert.isTrue(rect.x >= 0 and rect.y >= 0, id .. " stays on the device")
        Assert.isTrue(rect.x + rect.width <= 256 and rect.y + rect.height <= 192, id .. " fits the logical device")
      end
    end
    Assert.notNil(rects.depart, "the primary action publishes a touch target")
    local ids = {}
    for id in pairs(rects) do
      ids[#ids + 1] = id
    end
    table.sort(ids)
    for i = 1, #ids do
      for j = i + 1, #ids do
        local a, b = rects[ids[i]], rects[ids[j]]
        local overlap = a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height and b.y < a.y + a.height
        Assert.isFalse(overlap, ids[i] .. " and " .. ids[j] .. " never share a touch target")
      end
    end

    local smallScale = screen:presentationPlan().panes[1].placement.scale
    measureDisplay = Fixture.measuring(1280, 960)
    Journey.tickScreen(screen, 5)
    local resized = Journey.screenStatus(screen)
    Assert.isTrue(type(resized.actions) == "table", "actions survive a resize")
    Assert.isTrue(
      screen:presentationPlan().panes[1].placement.scale > smallScale,
      "a larger host re-places the fixed device at a larger scale"
    )
    Journey.closeScreen(screen)
    session:close()
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

return T
