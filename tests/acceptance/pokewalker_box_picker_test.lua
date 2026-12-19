-- Box picker and home paint over real input: pointer and keyboard drive
-- the storage grid across two boxes (no payload injection for selection),
-- HOME paints the committed scene and the tick-sampled companion sprite,
-- and the standalone picker keeps persistent focus while a cross-version
-- save refuses without its own version context and a malformed-bucket save degrades.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Fixture = require("tests.support.PokewalkerFixture")
local Journey = require("tests.support.PokewalkerJourney")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PcCache = require("libs.assets.src.PcCache")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PokewalkerDevice = require("game.hgss.src.pokewalker.PokewalkerDevice")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:7",
      "map:7",
      "audio-bank:730",
      "mon-catalog:global",
      "pokewalker:global",
    },
    tags = { "pokewalker", "acceptance" },
  },
  tests = {},
}

local function deposit(mons, mon, box, slot)
  local party, rows = {}, {}
  for index = 0, mons:partyCount() - 1 do
    local staged = mons:partyMon(index)
    if staged ~= nil and staged.personality ~= mon.personality then
      party[#party + 1] = staged
      rows[#rows + 1] = mons:partyAprijuice(index)
    end
  end
  local preparation = assert(
    mons:preparePcChanges(
      { partyRevision = mons:partyRevision(), boxRevision = mons:boxRevision() },
      { party = party, partyAprijuice = rows, boxUpdates = { { box = box, slot = slot, mon = mon } } }
    ),
    "the picker fixture deposit stages"
  )
  preparation.publish()
end

-- One eligible save carrying CHIKORITA in box 1 slot 1 and TOTODILE in
-- box 2 slot 1 (zero-based box 0/1, slot 0), booted and captured for real.
local function twoBoxRecord(versionId)
  local game = AcceptanceHarness.new():boot({
    versionId = versionId,
    map = "MAP_BURNED_TOWER_1F",
    save = "fresh",
  })
  local ok, recordOrError = xpcall(function()
    game:waitForFieldEntry()
    local mons = assert(game.runtime.monService, "the picker fixture owns its mon service")
    Assert.isTrue(mons:giveMon({ species = "CHIKORITA", level = 5 }), "the first fixture mon is created")
    Assert.isTrue(mons:giveMon({ species = "TOTODILE", level = 5 }), "the second fixture mon is created")
    local first = Journey.copy(assert(mons:partyMon(0), "the first party mon exists"))
    local second = Journey.copy(assert(mons:partyMon(1), "the second party mon exists"))
    deposit(mons, first, 0, 0)
    deposit(mons, second, 1, 0)
    local record = assert(game.runtime:captureGameSave(), "the picker fixture captures")
    return Journey.makeStoryEligibleRecord(Journey.copy(record))
  end, debug.traceback)
  local closeOk, closeError = pcall(function()
    game:close()
  end)
  if not closeOk then
    error(closeError, 0)
  end
  if not ok then
    error(recordOrError, 0)
  end
  return recordOrError
end

-- One tap is a completed contact: the published host plan holds its
-- pointer capture until the matching release, so the release must
-- land before the next press with the same pointer id can map.
local function press(screen, x, y)
  screen:updateFixed({ { type = "pointer_down", pointerId = "picker-pointer", x = x, y = y } })
  Journey.tickScreen(screen, 2)
  screen:updateFixed({ { type = "pointer_up", pointerId = "picker-pointer", x = x, y = y } })
  Journey.tickScreen(screen, 2)
end

local function key(screen, event)
  screen:updateFixed({ event })
  Journey.tickScreen(screen, 2)
end

local function sceneCustomOps(screen)
  local status = Journey.screenStatus(screen)
  local plan = assert(screen:presentationPlan(), "the companion publishes a host presentation plan")
  local menuPlan = assert(plan.content.menuPlan, "the host plan carries the leaf menu plan")
  Assert.isTrue(MenuSurface.isPlan(menuPlan), "the leaf plan is an admitted MenuSurface token")
  local customs = {}
  local sink = {
    fill = function() end,
    text = function() end,
    custom = function(op)
      customs[#customs + 1] = op
    end,
  }
  MenuSurface.emit(menuPlan, "scene", sink)
  return customs, status
end

function T.tests.box_picker_and_home_paint_over_real_input()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local source = Journey.countingSource(100)
  local store = Journey.isolatedStore()
  local saveId = Journey.seedSave(store, twoBoxRecord(versionId), "TWOBOX")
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
    Journey.tickScreen(screen, 6)

    -- HOME is the device face with its LCD home page.
    local customs, home = sceneCustomOps(screen)
    local painted = {}
    for _, op in ipairs(customs) do
      painted[op.name] = op
    end
    Assert.notNil(painted.walkerDevice, "HOME emits the device face paint op")
    Assert.notNil(painted.walkerLcd, "HOME emits the LCD paint op")
    Assert.equal(home.lcd.page, "home", "the LCD shows the home page")

    local drawOps = {}
    local graphics = { ops = drawOps }
    function graphics.push() end
    function graphics.pop() end
    function graphics.origin() end
    function graphics.intersectScissor() end
    function graphics.translate() end
    function graphics.scale() end
    function graphics.setColor() end
    function graphics.polygon() end
    function graphics.circle() end
    function graphics.newMesh()
      return { setVertexMap = function() end }
    end
    function graphics.getLineStyle()
      return "rough"
    end
    function graphics.setLineStyle() end
    function graphics.getLineWidth()
      return 1
    end
    function graphics.setLineWidth() end
    function graphics.rectangle(mode, x, y, w, h)
      graphics.ops[#graphics.ops + 1] = { op = "rect", mode = mode, x = x, y = y, width = w, height = h }
    end
    function graphics.draw(image, x, y)
      graphics.ops[#graphics.ops + 1] = { op = "draw", x = x, y = y, image = image }
    end
    -- Pool leases draw through the shared exact sampler, which binds
    -- one cached shader on the host graphics surface.
    function graphics.newShader()
      local shader = {}
      function shader.send() end
      function shader.hasUniform()
        return false
      end
      return shader
    end
    function graphics.setShader() end
    function graphics.getShader()
      return nil
    end
    local text = {}
    function text:drawText(value)
      graphics.ops[#graphics.ops + 1] = { op = "text", value = value }
    end
    screen:draw({ graphics = graphics, textRenderer = text }, home)
    local lcdRect = PokewalkerDevice.LCD_RECT
    local lcdPainted = false
    for _, op in ipairs(drawOps) do
      if op.op == "draw" and op.x == lcdRect.x and op.y == lcdRect.y then
        lcdPainted = true
      end
    end
    Assert.isTrue(lcdPainted, "HOME draw presents the composed LCD image through the published plan")

    -- Pointer departure through the drawn centre button: it opens the
    -- menu on CONNECT, which walks.
    local centre = PokewalkerDevice.BUTTON_RECTS.center
    press(screen, centre.x + centre.width / 2, centre.y + centre.height / 2)
    Assert.equal(Journey.screenStatus(screen).lcd.item, "connect", "the centre button opens CONNECT")
    press(screen, centre.x + centre.width / 2, centre.y + centre.height / 2)
    Assert.equal(Journey.screenStatus(screen).phase, "box", "pointer departure opens the box picker")

    -- Keyboard: up to the title plate, right cycles to the next box
    -- (retail page-panel semantics), a down/up walk returns to its
    -- first slot, confirm selects it.
    key(screen, { type = "navigate", direction = "up" })
    key(screen, { type = "navigate", direction = "right" })
    local inBoxTwo = Journey.screenStatus(screen)
    Assert.equal(inBoxTwo.selectedBox, 1, "keyboard navigation reaches the second box through the grid")
    -- The cursor walks freely over empty slots: down and back up
    -- returns to the only eligible slot, which confirm then selects.
    key(screen, { type = "navigate", direction = "down" })
    key(screen, { type = "navigate", direction = "up" })
    key(screen, { type = "confirm" })
    local inCourse = Journey.screenStatus(screen)
    Assert.equal(inCourse.phase, "course", "confirming the grid slot advances to course selection")
    Assert.equal(inCourse.selectedBox, 1, "the selected mon stays in the second box")
    Assert.equal(inCourse.selectedSlot, 0, "the selected mon stays in the first slot")

    -- Keyboard course selection, then staged backs keep the selection.
    key(screen, { type = "navigate", direction = "down" })
    key(screen, { type = "confirm" })
    local confirming = Journey.screenStatus(screen)
    Assert.equal(confirming.phase, "confirm_depart", "keyboard course selection reaches confirmation")
    Assert.equal(confirming.selectedCourseId, 1, "the navigated course is the confirmed course")
    key(screen, { type = "cancel" })
    key(screen, { type = "cancel" })
    local backInBox = Journey.screenStatus(screen)
    Assert.equal(backInBox.phase, "box", "staged backs return to the box picker")
    Assert.equal(backInBox.selectedBox, 1, "staged backs keep the same box selection")

    -- Pointer on the retail lower screen: the previous-box arrow
    -- switches back, a slot press selects, an empty slot press is
    -- ignored without leaving the picker. The native-size host places
    -- the pane at 1x, so pane and host coordinates coincide.
    local prevRect = PcStorageGeometry.BOX_ARROW_RECTS.left
    press(screen, prevRect.x + prevRect.width / 2, prevRect.y + prevRect.height / 2)
    Assert.equal(Journey.screenStatus(screen).selectedBox, 0, "the pointer box plate returns to the first box")
    local emptyRect = PcStorageGeometry.boxSlotRect(5)
    press(screen, emptyRect.x + emptyRect.width / 2, emptyRect.y + emptyRect.height / 2)
    local afterEmpty = Journey.screenStatus(screen)
    Assert.equal(afterEmpty.phase, "box", "pressing an empty slot stays in the picker")
    Assert.equal(afterEmpty.selectedSlot, 0, "pressing an empty slot selects nothing")
    local slotRect = PcStorageGeometry.boxSlotRect(0)
    press(screen, slotRect.x + slotRect.width / 2, slotRect.y + slotRect.height / 2)
    local pointerCourse = Journey.screenStatus(screen)
    Assert.equal(pointerCourse.phase, "course", "pressing the occupied slot selects it")
    Assert.equal(pointerCourse.selectedBox, 0, "pointer selection keeps the first box")

    Journey.activate(screen, "select_course", { courseId = 0 })
    Journey.activate(screen, "confirm_depart")
    local away = session:view()
    Assert.equal(store.saves, 1, "the real-input departure publishes exactly once")
    Assert.equal(away.active.mon.species, "CHIKORITA", "the pointer-selected box-zero mon departed")

    -- The departure reads as an LCD message until B dismisses it to
    -- the away companion's home page.
    Assert.equal(Journey.screenStatus(screen).lcd.page, "message", "the departure reads as an LCD message")
    key(screen, { type = "cancel" })
    local awayHome = Journey.screenStatus(screen)
    Assert.equal(awayHome.lcd.page, "home", "B dismisses the message to the home page")
    local offersRecall = false
    for _, id in ipairs(awayHome.actions) do
      offersRecall = offersRecall or id == "recall"
    end
    Assert.isTrue(offersRecall, "the away home offers the return through CONNECT")
    Journey.closeScreen(screen)
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

-- The home walk frame samples the committed clip by the fixed tick:
-- synthetic decoded icon frames (the fixture snapshot carries no mon
-- icon pages) run through the real preparation/conversion pipeline.
function T.tests.home_sprite_animates_from_committed_clip()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local source = Journey.countingSource(100)
  local store = Journey.isolatedStore()
  local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "SPRITE")
  local ok, err = xpcall(function()
    local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
    local PokewalkerScreen = require("game.hgss.src.pokewalker.PokewalkerScreen")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    local pool = ImageAssetPool.new(cacheFs, {
      queue = assetRuntime.preparationQueue,
      decoded = assetRuntime.decoded,
      graphics = love.graphics,
    })
    local framePixels = {}
    for _ = 1, 16 do
      framePixels[#framePixels + 1] = string.char(200, 40, 40, 255)
    end
    local iconProvider = {}
    function iconProvider:decodedFrames(_selector)
      return {
        frames = {
          { width = 4, height = 4, durationTicks = 8, pixels = table.concat(framePixels) },
          { width = 4, height = 4, durationTicks = 8, pixels = table.concat(framePixels) },
        },
      }
    end
    local screen = PokewalkerScreen.new({
      session = session,
      stepSource = source,
      origin = "title",
      measureDisplay = Fixture.measuring(256, 192),
      imagePool = pool,
      ownsImagePool = true,
      iconProvider = iconProvider,
      graphics = love.graphics,
      lcd = Fixture.lcdCatalog().lcd,
      pcManifest = PcCache.loadManifest(cacheFs),
    })
    Journey.activate(screen, "depart")
    Journey.activate(screen, "select_mon", { box = 0, slot = 0 })
    Journey.activate(screen, "select_course", { courseId = 0 })
    Journey.activate(screen, "confirm_depart")
    Assert.notNil(session:view().active, "the fixture companion departed")
    local seen = {}
    for _ = 1, 8 do
      Journey.tickScreen(screen, 4)
      local frameIndex = Journey.screenStatus(screen).visualFrameIndex
      if frameIndex ~= nil then
        seen[frameIndex] = true
      end
    end
    local distinct = 0
    for _ in pairs(seen) do
      distinct = distinct + 1
    end
    Assert.isTrue(distinct >= 2, "the sampled sprite frame advances across the committed clip over ticks")
    screen:dispose()
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

local function openMode(store, firstId)
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local Mode = Journey.modeModule()
  local mode = Mode.new({
    versionId = versionId,
    cacheFs = cacheFs,
    assetRuntime = assetRuntime,
    store = store,
    stepSource = Journey.countingSource(0),
    origin = "title",
    lastSelectedSaveId = firstId,
    width = 640,
    height = 480,
    displayContext = Fixture.displayContext(),
    onResult = function() end,
  })
  return mode, release
end

local function facadeStore(real, mutateId, mutate)
  local facade = {}
  function facade:listMetadata()
    return real:listMetadata()
  end
  function facade:load(id)
    local record = real:load(id)
    if record ~= nil and id == mutateId then
      record = mutate(Journey.copy(record))
    end
    return record
  end
  function facade:save(record)
    return real:save(record)
  end
  function facade:publishFirst(record)
    return real:publishFirst(record)
  end
  function facade:reserve()
    return real:reserve()
  end
  return facade
end

function T.tests.picker_focus_persists_and_pointer_selects()
  local versionId = AcceptanceHarness.defaultVersion()
  local store = Journey.isolatedStore()
  local firstId = Journey.seedSave(store, Journey.templateRecord(versionId), "FIRST")
  local secondId = Journey.seedSave(store, Journey.templateRecord(versionId), "SECOND")
  local mode, release = openMode(store, firstId)
  local ok, err = xpcall(function()
    local view = mode:view()
    Assert.notNil(view.picker, "two actionable saves show the picker")
    Assert.notNil(mode:pickerPlan(), "the picker publishes its drawn plan")
    local function focusedId()
      for _, entry in ipairs(mode:view().picker) do
        if entry.focused then
          return entry.saveId
        end
      end
      return nil
    end
    Assert.equal(focusedId(), firstId, "the picker starts on the last selected save")
    local order = {}
    for _, entry in ipairs(mode:view().picker) do
      order[#order + 1] = entry.saveId
    end
    local function expectedAfter(keyName)
      local position = 1
      for index, saveId in ipairs(order) do
        if saveId == focusedId() then
          position = index
        end
      end
      if keyName == "down" then
        position = math.min(#order, position + 1)
      else
        position = math.max(1, position - 1)
      end
      return order[position]
    end
    local wanted = expectedAfter("down")
    mode:keypressed("down")
    Assert.equal(focusedId(), wanted, "one navigation advances the stored picker focus")
    wanted = expectedAfter("down")
    mode:keypressed("down")
    Assert.equal(focusedId(), wanted, "picker focus clamps at the last entry")
    wanted = expectedAfter("up")
    mode:keypressed("up")
    Assert.equal(focusedId(), wanted, "picker focus returns toward the first entry")
    mode:draw()
    local otherId = focusedId() == firstId and secondId or firstId
    local plan, placement = mode:pickerPlan()
    local card = assert(MenuSurface.targetById(plan, "save:" .. otherId), "the other save draws its card").hitRect
    local cardX, cardY = LayoutGeometry.logicalToHost(placement, card.x + card.width / 2, card.y + card.height / 2)
    mode:mousepressed(cardX, cardY, 1)
    Assert.equal(mode:view().saveId, otherId, "pointer selection opens the pressed save")
    -- Through the opened screen, each host tap is a completed contact:
    -- the release frees the captured press so the next tap can map.
    -- Device targets map to the host through the presented placement.
    local function tapMode(rect)
      local placement = mode._screen:presentationPlan().panes[1].placement
      local origin = placement.origin or placement.frame
      local x = origin.x + (rect.x + rect.width / 2) * placement.scale
      local y = origin.y + (rect.y + rect.height / 2) * placement.scale
      mode:mousepressed(x, y, 1)
      mode:mousereleased(x, y, 1)
    end
    tapMode(PokewalkerDevice.BUTTON_RECTS.center)
    tapMode(PokewalkerDevice.BUTTON_RECTS.center)
    Assert.equal(mode:view().phase, "box", "two centre-button taps walk through CONNECT")
    tapMode(assert(mode:view().targets.back, "the box picker publishes its back target"))
    Assert.equal(mode:view().phase, "home", "the released host tap lets a second tap return home")
    -- B at home closes the walker; with two actionable saves the route
    -- returns to its picker instead of leaving.
    mode:gamepadpressed(nil, "b")
    Assert.notNil(mode:view().picker, "closing the walker returns to the save picker")
    Assert.isNil(mode:view().saveId, "no save stays open behind the picker")
    mode:close()
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

function T.tests.cross_version_save_refuses_without_context_and_malformed_save_degrades()
  local versionId = AcceptanceHarness.defaultVersion()
  local store = Journey.isolatedStore()
  local firstId = Journey.seedSave(store, Journey.templateRecord(versionId), "HOME")
  local foreignId = Journey.seedSave(store, Journey.templateRecord(versionId), "FOREIGN")
  local brokenId = Journey.seedSave(store, Journey.templateRecord(versionId), "BROKEN")
  local foreignVersion = versionId == "heartgold" and "soulsilver" or "heartgold"

  -- Foreign version: selection records a one-shot version request
  -- for the App instead of borrowing another version's cache. No
  -- session opens, nothing is written, and the picker stays usable.
  local foreign = facadeStore(store, foreignId, function(record)
    record.versionId = foreignVersion
    return record
  end)
  local mode, release = openMode(foreign, firstId)
  local ok, err = xpcall(function()
    mode:select(foreignId)
    local view = mode:view()
    local request = mode:takePendingVersionRequest()
    Assert.notNil(request, "the foreign selection records a version request")
    Assert.equal(request.versionId, foreignVersion, "the request names the foreign version")
    Assert.equal(request.saveId, foreignId, "the request names the exact save")
    Assert.isNil(mode:takePendingVersionRequest(), "the request is delivered exactly once")
    Assert.notNil(view.picker, "the cross-version save stays in the picker pending the App transition")
    Assert.isNil(view.saveId, "no session opens on a foreign cache")
    Assert.isTrue(
      type(view.error) == "string" and view.error:find(foreignVersion, 1, true) ~= nil,
      "the refusal explains the missing version context"
    )
    mode:select(firstId)
    Assert.equal(mode:view().saveId, firstId, "the ready save still opens after the foreign refusal")
    Assert.equal(mode:view().versionId, versionId, "returning to the ready save restores its version")
    mode:close()
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end

  -- Malformed walker bucket: enumeration degrades to an unavailable
  -- entry instead of faulting route construction.
  local broken = facadeStore(store, brokenId, function(record)
    record.pokewalker = { schema = "bogus", active = { junk = true } }
    return record
  end)
  local mode2, release2 = openMode(broken, firstId)
  local ok2, err2 = xpcall(function()
    local view = mode2:view()
    -- The first save auto-selects only for one actionable save; the
    -- broken entry stays visible and unavailable in the picker view on
    -- a fresh route whose focus starts at the last selected save.
    local entry = nil
    for _, candidate in ipairs(view.picker or {}) do
      if candidate.saveId == brokenId then
        entry = candidate
      end
    end
    Assert.notNil(entry, "the malformed save still enumerates as an entry")
    Assert.equal(entry.error, "Save data unavailable", "the malformed bucket maps to the unavailable entry")
    Assert.isFalse(entry.actionable, "the malformed save is not actionable")
    mode2:close()
  end, debug.traceback)
  release2()
  if not ok2 then
    error(err2, 0)
  end
end

return T
