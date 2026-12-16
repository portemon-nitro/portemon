-- The album edits a dense draft in memory; saved slots change only when the
-- grid is left normally (exit or view), and viewing returns to a fresh draft
-- over the committed order.

local Assert = require("tests.support.Assert")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local PhotoCapture = require("game.hgss.src.pc.PhotoCapture")
local PcApplicationHost = require("game.hgss.src.pc.PcApplicationHost")

local T = {}

local function photo(mapSymbol, fieldX)
  return {
    schema = "g4-photo-v2",
    icon = 1,
    playerName = "SAVEDTRAINER",
    playerGender = 0,
    leadNickname = "LEAF",
    avatarState = "normal",
    mapSymbol = mapSymbol,
    fieldX = fieldX,
    fieldZ = 9,
    date = { year = 2010, month = 1, day = 2, weekday = 6 },
    hour = 11,
    minute = 24,
    party = {
      { species = "CHIKORITA", form = 0, gender = 1, shiny = false },
      false,
      false,
      false,
      false,
      false,
    },
    sourcePartyCount = 1,
    hiddenPropModels = { false, false },
  }
end

local function seededAlbum()
  local album = PhotoAlbum.new()
  local prepared = assert(album:prepareChanges(0, {
    { slot = 0, value = photo("MAP_FIRST", 4) },
    { slot = 8, value = photo("MAP_SECOND", 8) },
    { slot = 35, value = photo("MAP_LAST", 12) },
  }))
  prepared.publish()
  return album
end

local function denseAlbum(symbols)
  local album = PhotoAlbum.new()
  local updates = {}
  for index, symbol in ipairs(symbols) do
    updates[#updates + 1] = { slot = index - 1, value = photo(symbol, index) }
  end
  assert(album:prepareChanges(0, updates)).publish()
  return album
end

local function albumSymbols(album)
  local symbols = {}
  for slot = 0, PhotoAlbum.CAPACITY - 1 do
    local stored = album:get(slot)
    if stored ~= nil then
      symbols[#symbols + 1] = stored.mapSymbol
    end
  end
  return symbols
end

local function draftSymbols(state)
  local symbols = {}
  for _, record in ipairs(assert(state:status().draftPhotos, "the grid exposes its dense draft")) do
    symbols[#symbols + 1] = record.mapSymbol
  end
  return symbols
end

local function visual(path, width, height)
  return { image = path, width = width, height = height, anchorX = 0, anchorY = 0 }
end

local function manifest()
  local sprites = {}
  for index = 1, 5 do
    sprites[index] = {
      animationSpeed = 0x1000,
      initiallyAnimating = index == 5,
      initiallyVisible = index ~= 2,
    }
  end
  local animations = {}
  for animationId = 0, 9 do
    animations[animationId] = {
      frames = { visual("assets/generated/pc/test-photo-sprite.g4im", 8, 8) },
    }
    animations[animationId].frames[1].duration = 1
  end
  local locationIcons = {}
  for _, iconId in ipairs({ 0, 1, 4, 5, 6, 7, 8, 9 }) do
    locationIcons[iconId] = visual("assets/generated/pc/test-photo-icon-" .. iconId .. ".g4im", 40, 40)
  end
  return {
    photoAlbum = {
      ui = {
        backgrounds = {
          albumCanvas = visual("assets/generated/pc/test-photo-canvas.g4im", 256, 192),
          albumControls = visual("assets/generated/pc/test-photo-controls.g4im", 256, 192),
        },
        locationIcons = locationIcons,
        blankIcon = visual("assets/generated/pc/test-photo-blank.g4im", 40, 40),
        pageArt = {
          [0] = visual("assets/generated/pc/test-photo-page-0.g4im", 256, 192),
          [1] = visual("assets/generated/pc/test-photo-page-1.g4im", 256, 192),
          [2] = visual("assets/generated/pc/test-photo-page-2.g4im", 256, 192),
        },
        viewerBackground = visual("assets/generated/pc/test-photo-viewer.g4im", 256, 192),
        sprites = sprites,
        animations = animations,
      },
      geometry = {
        list = { fixtureRows = 3 },
        actions = { fixtureItems = 3 },
        confirmation = { fixtureChoices = 2 },
      },
    },
  }
end

local function promptShape()
  local row = { normal = {}, selected = {} }
  return { width = 48, height = 32, yes = row, no = { normal = {}, selected = {} } }
end

local function measurement()
  local width, height = 640, 480
  return {
    width = width,
    height = height,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      role = "world",
      touch = false,
    }),
    pixelRatio = 1,
    signature = "photo-album-test:640x480",
  }
end

local function implementation()
  local ok, state = pcall(require, "game.hgss.src.pc.PhotoAlbumScreenState")
  Assert.isTrue(ok, "the Photo Album list and view behavior is implemented")
  return assert(state)
end

local function readyScene(created)
  return function(record, slot)
    created[#created + 1] = { record = record, slot = slot }
    local scene = { phase = "ready", disposed = false }
    function scene:request(requested)
      self.record = requested
    end
    function scene:advance() end
    function scene:status()
      return { phase = self.phase, view = { mapSymbol = self.record.mapSymbol, mapSectionNativeId = 7 } }
    end
    function scene:takeReady()
      return self:status().view
    end
    function scene:cancel() end
    function scene:dispose()
      self.disposed = true
    end
    return scene
  end
end

local function makeState(album, options)
  options = options or {}
  local created = options.created or {}
  local state = implementation().new({
    album = album,
    manifest = manifest(),
    measureDisplay = measurement,
    profile = { name = "RENAMED", gender = 0 },
    promptShape = promptShape(),
    landmarkFor = function(record)
      return "Landmark:" .. record.mapSymbol
    end,
    audio = options.audio or function() end,
    createScene = options.createScene or readyScene(created),
  })
  return state, created
end

local function step(state, events)
  state:updateFixed(events or {})
end

local function navigate(state, direction)
  step(state, { { type = "navigate", direction = direction } })
end

local function untilPhase(state, phase, maxTicks)
  for _ = 1, maxTicks or 90 do
    if state:status().phase == phase then
      return true
    end
    step(state, {})
  end
  return state:status().phase == phase
end

local function untilViewerReady(state, maxTicks)
  for _ = 1, maxTicks or 90 do
    local viewer = state:status().viewer
    if viewer ~= nil and viewer.phase == "ready" and viewer.view ~= nil then
      return true
    end
    step(state, {})
  end
  local viewer = state:status().viewer
  return viewer ~= nil and viewer.phase == "ready" and viewer.view ~= nil
end

local function openActions(state)
  step(state, { { type = "confirm" } })
  Assert.equal(state:status().phase, "actions", "confirm opens the selected photo actions")
  Assert.equal(state:status().selectedAction, "view", "view is the initial photo action")
end

local function chooseAction(state, actionIndex)
  for _ = 2, actionIndex do
    navigate(state, "down")
  end
  Assert.equal(state:status().selectedAction, ({ "view", "delete", "move", "cancel" })[actionIndex])
  step(state, { { type = "confirm" } })
end

-- Confirms deletion of the selected draft photo through the No-default
-- prompt: toggle once to Yes, confirm, and wait out the confirmation blink.
local function deleteSelectedDraft(state)
  openActions(state)
  chooseAction(state, 2)
  Assert.equal(state:status().phase, "delete_confirm", "delete asks before removing the draft photo")
  Assert.equal(state:status().deleteChoice, "no", "a fresh delete prompt selects No, never destructive Yes")
  Assert.equal(state:status().sourceMessageId, 9, "the delete question message is selected")
  navigate(state, "down")
  Assert.equal(state:status().deleteChoice, "yes", "one navigation toggles the prompt to Yes")
  step(state, { { type = "confirm" } })
  Assert.isTrue(untilPhase(state, "list"), "the confirmed choice resolves after the confirmation interval")
end

function T.dense_draft_publishes_on_view_and_exit_then_capture_appends()
  local album = seededAlbum()
  local state, created = makeState(album)

  local opened = state:status()
  Assert.deepEqual(opened.draftPhotos and draftSymbols(state), { "MAP_FIRST", "MAP_SECOND", "MAP_LAST" },
    "opening copies occupied slots in ascending order into a dense draft")
  Assert.equal(opened.selectedOrdinal, 0, "the first draft photo is selected")
  Assert.equal(opened.sourceMessageId, 5, "opening the non-empty album prompts please select a photo")
  Assert.equal(opened.page, 0, "the draft opens on its first page")
  Assert.equal(opened.pageCount, 1, "three photos fit one page")
  Assert.equal(opened.currentPlayerName, "RENAMED", "details use the current profile name, not the saved name")
  Assert.equal(opened.selectedLandmark, "Landmark:MAP_FIRST", "details resolve the selected photo landmark")
  Assert.deepEqual(albumSymbols(album), { "MAP_FIRST", "MAP_SECOND", "MAP_LAST" },
    "opening compaction alone changes nothing observable in the saved order")

  -- A first delete prompt answered with an immediate confirm must not delete.
  openActions(state)
  chooseAction(state, 2)
  Assert.equal(state:status().deleteChoice, "no", "delete opens with No selected")
  step(state, { { type = "confirm" } })
  Assert.deepEqual(draftSymbols(state), { "MAP_FIRST", "MAP_SECOND", "MAP_LAST" },
    "confirming the default No removes nothing")
  Assert.isTrue(untilPhase(state, "list"), "the No answer resolves and returns to the grid")
  Assert.equal(state:status().sourceMessageId, 5, "a declined delete returns to the default grid prompt")
  Assert.notNil(album:get(8), "the saved second photo survives a declined deletion")

  -- Delete the second draft photo for real; saved slots must not move yet.
  navigate(state, "right")
  Assert.equal(state:status().selectedOrdinal, 1, "right moves to the second paired-column photo")
  deleteSelectedDraft(state)
  Assert.deepEqual(draftSymbols(state), { "MAP_FIRST", "MAP_LAST" }, "Yes shifts later draft photos left")
  Assert.equal(state:status().selectedOrdinal, 1, "the next photo shifts into the deleted selection")
  Assert.equal(album:get(8).mapSymbol, "MAP_SECOND", "draft edits never publish before a normal departure")
  Assert.equal(album:get(35).mapSymbol, "MAP_LAST", "sparse saved slots stay put during editing")

  navigate(state, "left")
  Assert.equal(state:status().selectedOrdinal, 0, "the first remaining photo is selected for viewing")
  -- Viewing is a normal departure: it publishes the dense draft first.
  openActions(state)
  chooseAction(state, 1)
  Assert.deepEqual(albumSymbols(album), { "MAP_FIRST", "MAP_LAST" },
    "viewing publishes the dense order before the viewer opens")
  Assert.isNil(album:get(8), "the published tail beyond the draft is cleared")
  Assert.isTrue(untilViewerReady(state), "the viewer presents the committed first photo")
  Assert.equal(created[#created].record.mapSymbol, "MAP_FIRST", "the viewer receives the committed record")
  step(state, { { type = "cancel" } })
  Assert.isTrue(untilPhase(state, "list"), "leaving the viewer returns to the grid")
  Assert.equal(state:status().selectedOrdinal, 0, "the viewed photo stays selected on return")

  -- A second editing round over the fresh draft, published by plain exit.
  deleteSelectedDraft(state)
  Assert.deepEqual(draftSymbols(state), { "MAP_LAST" }, "the fresh draft holds only the remaining photo")
  Assert.notNil(album:get(1), "the second round stays unpublished until exit")
  step(state, { { type = "cancel" } })
  Assert.deepEqual(state:takeResult(), { kind = "closed" }, "root cancel leaves the album")
  Assert.deepEqual(albumSymbols(album), { "MAP_LAST" }, "exit publishes the final dense order")
  Assert.equal(album:get(0).mapSymbol, "MAP_LAST", "the remaining photo occupies slot zero after exit")

  -- A later capture appends after the committed edits, never in a hole.
  local capture = PhotoCapture.new({
    photoAlbum = album,
    photoLocations = {
      [0] = { icon = 3, mapSymbol = "MAP_NEW", fieldX = 2, fieldZ = 3, hiddenPropModels = { false, false } },
    },
  })
  local token = assert(capture:prepare(0, {
    playerName = "RENAMED",
    playerGender = 0,
    avatarState = "normal",
    date = { year = 2026, month = 10, day = 4, weekday = 0 },
    hour = 12,
    minute = 30,
    party = {
      { species = "CHIKORITA", form = 0, gender = 1, shiny = false, isEgg = false, currentHp = 20, nickname = "LEAF" },
    },
  }))
  Assert.isTrue(capture:commitAtShutter(token, {
    date = { year = 2026, month = 10, day = 4, weekday = 0 },
    hour = 12,
    minute = 31,
  }), "the shutter commits the new capture")
  Assert.deepEqual(albumSymbols(album), { "MAP_LAST", "MAP_NEW" },
    "capture after album editing appends at the first empty dense slot")
  Assert.equal(album:get(1).mapSymbol, "MAP_NEW", "the new capture lands after the compacted order")

  local restored = PhotoAlbum.new(album:capture())
  Assert.deepEqual(albumSymbols(restored), { "MAP_LAST", "MAP_NEW" }, "save and reload preserve the published order")
  state:dispose()
end

function T.sparse_album_compacts_on_plain_exit_and_dense_no_edit_exit_keeps_revision()
  local sparse = seededAlbum()
  local state = makeState(sparse)
  step(state, { { type = "cancel" } })
  Assert.deepEqual(state:takeResult(), { kind = "closed" })
  Assert.deepEqual(albumSymbols(sparse), { "MAP_FIRST", "MAP_SECOND", "MAP_LAST" },
    "a no-edit exit still compacts sparse slots in order")
  local third = sparse:get(2)
  Assert.notNil(third, "the compacted order occupies slot two")
  Assert.equal(third.mapSymbol, "MAP_LAST", "the compacted tail photo lands in slot two")
  Assert.isNil(sparse:get(35), "the old sparse tail slot is cleared on publication")
  state:dispose()

  local dense = denseAlbum({ "MAP_A", "MAP_B" })
  local revision = dense:revision()
  local untouched = makeState(dense)
  step(untouched, { { type = "cancel" } })
  Assert.deepEqual(albumSymbols(dense), { "MAP_A", "MAP_B" }, "a dense no-edit album is unchanged by exit")
  Assert.equal(dense:revision(), revision, "publishing an identical dense order writes no new revision")
  untouched:dispose()
end

function T.dispose_before_departure_and_stale_revision_never_partially_publish()
  local album = seededAlbum()
  local revision = album:revision()
  local state = makeState(album)
  navigate(state, "right")
  deleteSelectedDraft(state)
  Assert.deepEqual(draftSymbols(state), { "MAP_FIRST", "MAP_LAST" })
  state:dispose()
  Assert.equal(album:revision(), revision, "disposing mid-edit publishes nothing")
  Assert.equal(album:get(8).mapSymbol, "MAP_SECOND", "the discarded draft leaves saved slots intact")

  local staleAlbum = seededAlbum()
  local staleState = makeState(staleAlbum)
  local external = assert(staleAlbum:prepareChanges(staleAlbum:revision(), {
    { slot = 0, value = photo("MAP_EXTERNAL", 99) },
  }))
  external.publish()
  navigate(staleState, "right")
  deleteSelectedDraft(staleState)
  local ok, err = pcall(step, staleState, { { type = "cancel" } })
  local statusOk, status = pcall(function()
    return staleState:status()
  end)
  local failure = statusOk and status.failure or nil
  Assert.isTrue(not ok or failure ~= nil,
    "a stale draft revision surfaces a failure instead of silently overwriting: " .. tostring(err))
  Assert.equal(staleAlbum:get(0).mapSymbol, "MAP_EXTERNAL", "the intervening save survives the failed departure")
  Assert.equal(staleAlbum:get(8).mapSymbol, "MAP_SECOND", "no partial draft deletion reaches the saved album")
  Assert.equal(staleAlbum:get(35).mapSymbol, "MAP_LAST", "the saved tail survives the failed departure")
  staleState:dispose()
end

function T.move_swaps_only_on_a_different_target_after_the_native_wait()
  local album = seededAlbum()
  local state = makeState(album)
  navigate(state, "right")
  Assert.equal(state:status().selectedOrdinal, 1, "the second draft photo is the move source")
  openActions(state)
  chooseAction(state, 3)
  Assert.equal(state:status().phase, "move_target", "Move asks for a destination photo")
  Assert.equal(state:status().sourceMessageId, 7, "the source move-target message is selected")
  step(state, { { type = "cancel" } })
  Assert.equal(state:status().phase, "list", "cancelling move selection returns without edits")
  Assert.equal(state:status().sourceMessageId, 5, "cancelling move restores the default grid prompt")
  Assert.deepEqual(draftSymbols(state), { "MAP_FIRST", "MAP_SECOND", "MAP_LAST" }, "cancelled move keeps draft order")

  openActions(state)
  chooseAction(state, 3)
  navigate(state, "left")
  navigate(state, "down")
  Assert.equal(state:status().selectedOrdinal, 2, "the third photo sits below the first paired column")
  step(state, { { type = "confirm" } })
  Assert.isTrue(state:status().phase ~= "list", "a completed swap waits through the native move-done interval")
  Assert.equal(state:status().sourceMessageId, 8, "the switched message shows during the move-done interval")
  Assert.equal(album:get(8).mapSymbol, "MAP_SECOND", "the swap is still only a draft edit")
  navigate(state, "right")
  Assert.equal(state:status().selectedOrdinal, 2, "input during the move-done interval is gated")
  Assert.isTrue(untilPhase(state, "list", 120), "the move-done interval finishes back at the grid")
  Assert.equal(state:status().sourceMessageId, 5, "finishing the move-done interval restores the default grid prompt")
  Assert.deepEqual(draftSymbols(state), { "MAP_FIRST", "MAP_LAST", "MAP_SECOND" },
    "moving swaps the two draft entries instead of inserting")
  Assert.equal(state:status().selectedOrdinal, 2, "the cursor rests on the moved photo at the target")
  step(state, { { type = "cancel" } })
  Assert.deepEqual(albumSymbols(album), { "MAP_FIRST", "MAP_LAST", "MAP_SECOND" },
    "exit publishes the swapped dense order")
  state:dispose()
end

function T.same_slot_move_finishes_without_switched_message_or_mutation()
  local album = denseAlbum({ "MAP_A", "MAP_B", "MAP_C" })
  local revision = album:revision()
  local state = makeState(album)
  navigate(state, "right")
  openActions(state)
  chooseAction(state, 3)
  Assert.equal(state:status().phase, "move_target")
  step(state, { { type = "confirm" } })
  Assert.equal(state:status().phase, "list", "choosing the source slot itself returns straight to the grid")
  Assert.equal(state:status().sourceMessageId, 5, "a same-slot move returns to the default grid prompt")
  Assert.deepEqual(draftSymbols(state), { "MAP_A", "MAP_B", "MAP_C" }, "same-slot move changes nothing")
  step(state, { { type = "cancel" } })
  Assert.equal(album:revision(), revision, "a same-slot move publishes no new revision on exit")
  state:dispose()
end

function T.native_cursor_traverses_paired_columns_pages_and_exit_row()
  local symbols = {}
  for index = 0, 12 do
    symbols[#symbols + 1] = "MAP_" .. index
  end
  local album = denseAlbum(symbols)
  local sounds = {}
  local state = makeState(album, {
    audio = function(sequence)
      sounds[#sounds + 1] = sequence
    end,
  })
  local function mekuruCount()
    local count = 0
    for _, sequence in ipairs(sounds) do
      if sequence == "SEQ_SE_GS_ALBUMMEKURU" then
        count = count + 1
      end
    end
    return count
  end
  local function untilPage(page)
    for _ = 1, 90 do
      if state:status().page == page then
        return true
      end
      step(state, {})
    end
    return state:status().page == page
  end

  local opened = state:status()
  Assert.equal(opened.selectedOrdinal, 0, "the cursor starts on the first photo")
  Assert.equal(opened.pageCount, 2, "thirteen photos span two pages")
  navigate(state, "up")
  Assert.isNil(state:status().selectedOrdinal, "up from the top row wraps to the exit row")
  navigate(state, "down")
  Assert.equal(state:status().selectedOrdinal, 0, "down from the exit row wraps back to the top")
  navigate(state, "right")
  Assert.equal(state:status().selectedOrdinal, 1, "right follows the first column pair")
  navigate(state, "right")
  Assert.equal(state:status().selectedOrdinal, 6, "right again crosses to the second column pair top")
  navigate(state, "right")
  Assert.equal(state:status().selectedOrdinal, 7, "right follows the second pair")
  navigate(state, "right")
  Assert.equal(state:status().page, 0, "the page has not flipped during its animation")
  step(state, { { type = "confirm" } })
  Assert.equal(state:status().phase, "list", "input during a page flip cannot open actions")
  Assert.isTrue(untilPage(1), "the flip lands on the second page after its native ticks")
  Assert.equal(mekuruCount(), 1, "the page-turn sound plays exactly once for the flip")
  Assert.isNil(state:status().selectedOrdinal, "the flipped cursor rests on an empty paired slot")
  step(state, { { type = "confirm" } })
  Assert.equal(state:status().phase, "list", "an empty slot cannot enter the action menu")
  navigate(state, "left")
  navigate(state, "left")
  navigate(state, "left")
  Assert.equal(state:status().selectedOrdinal, 12, "the lone second-page photo sits at its first slot")
  navigate(state, "left")
  Assert.isTrue(untilPage(0), "left at the edge flips back to the first page")
  Assert.equal(mekuruCount(), 2, "the return flip plays its sound once more")
  Assert.equal(state:status().selectedOrdinal, 0, "the return flip restores the first paired slot")
  navigate(state, "down")
  Assert.equal(state:status().selectedOrdinal, 2, "down follows the paired columns, not row-major order")
  navigate(state, "down")
  Assert.equal(state:status().selectedOrdinal, 4, "down again reaches the bottom paired slot")
  navigate(state, "down")
  Assert.isNil(state:status().selectedOrdinal, "down from the bottom row reaches the exit row")
  step(state, { { type = "confirm" } })
  Assert.deepEqual(state:takeResult(), { kind = "closed" }, "confirming the exit row leaves the album")
  state:dispose()
end

function T.deleting_the_lone_second_page_photo_collapses_to_one_page()
  local symbols = {}
  for index = 0, 12 do
    symbols[#symbols + 1] = "MAP_" .. index
  end
  local album = denseAlbum(symbols)
  local state = makeState(album)
  navigate(state, "right")
  navigate(state, "right")
  navigate(state, "right")
  navigate(state, "right")
  for _ = 1, 90 do
    if state:status().page == 1 then
      break
    end
    step(state, {})
  end
  Assert.equal(state:status().page, 1, "setup reaches the second page")
  navigate(state, "left")
  navigate(state, "left")
  navigate(state, "left")
  Assert.equal(state:status().selectedOrdinal, 12, "setup selects the lone second-page photo")
  deleteSelectedDraft(state)
  Assert.equal(state:status().pageCount, 1, "deleting the thirteenth photo collapses to one page")
  Assert.equal(state:status().page, 0, "the cursor falls back to the remaining page")
  Assert.equal(state:status().selectedOrdinal, 11, "the cursor clamps to the previous photo")
  step(state, { { type = "cancel" } })
  Assert.equal(album:usedCount(), 12, "exit publishes twelve photos")
  Assert.isNil(album:get(12), "the thirteenth slot is cleared on publication")
  Assert.equal(album:get(11).mapSymbol, "MAP_11", "the remaining tail photo keeps its dense position")
  state:dispose()
end

function T.delete_selects_the_next_photo_not_the_last()
  local album = denseAlbum({ "MAP_A", "MAP_B", "MAP_C", "MAP_D" })
  local state = makeState(album)
  navigate(state, "right")
  Assert.equal(state:status().selectedOrdinal, 1)
  deleteSelectedDraft(state)
  Assert.deepEqual(draftSymbols(state), { "MAP_A", "MAP_C", "MAP_D" }, "deletion shifts later photos left")
  Assert.equal(state:status().selectedOrdinal, 1, "the next photo shifts into the deleted index")
  Assert.deepEqual(albumSymbols(album), { "MAP_A", "MAP_B", "MAP_C", "MAP_D" },
    "the saved album is untouched until departure")
  step(state, { { type = "cancel" } })
  Assert.deepEqual(albumSymbols(album), { "MAP_A", "MAP_C", "MAP_D" }, "exit publishes the shifted dense order")
  state:dispose()
end

function T.viewer_fades_gates_input_and_failed_replacement_keeps_committed_order()
  local album = denseAlbum({ "MAP_FIRST", "MAP_SECOND" })
  local scenes = {}
  local function stagedScene(record, slot, behavior)
    local scene = { record = record, slot = slot, work = 0, takeCount = 0, disposed = false, behavior = behavior }
    function scene:request(requested)
      if requested ~= nil then
        self.record = requested
      end
    end
    function scene:advance(units)
      assert(not self.disposed, "a disposed saved-photo scene cannot progress")
      self.work = self.work + (units or 1)
    end
    function scene:status()
      if self.behavior.failWork ~= nil then
        if self.work >= self.behavior.failWork then
          return { phase = "failed", failure = "staged scene failed" }
        end
        return { phase = "pending" }
      end
      if self.work < (self.behavior.readyWork or 2) then
        return { phase = "pending" }
      end
      return { phase = "ready" }
    end
    function scene:takeReady()
      self.takeCount = self.takeCount + 1
      return { mapSymbol = self.record.mapSymbol, mapSectionNativeId = 7 }
    end
    function scene:cancel() end
    function scene:dispose()
      self.disposed = true
    end
    scenes[#scenes + 1] = scene
    return scene
  end
  local behaviors = { { readyWork = 2 }, { failWork = 3 }, { readyWork = 2 } }
  local owner = PcApplicationHost.new({
    createStorage = function()
      error("Storage is not opened")
    end,
    createMailbox = function()
      error("Mailbox is not opened")
    end,
    createPhotoAlbum = function()
      return implementation().new({
        album = album,
        manifest = manifest(),
        measureDisplay = measurement,
        profile = { name = "RENAMED", gender = 0 },
        promptShape = promptShape(),
        landmarkFor = function(record)
          return "Landmark:" .. record.mapSymbol
        end,
        audio = function() end,
        createScene = function(record, slot)
          local behavior = behaviors[#scenes + 1] or { readyWork = 2 }
          return stagedScene(record, slot, behavior)
        end,
      })
    end,
    createHallOfFame = function()
      error("Hall of Fame is not opened")
    end,
    createPokewalker = function()
      error("companion is unused", 0)
    end,
  })
  local handle = owner:open({ app = "photoAlbum" })
  owner:setPresentationReady(handle, true)
  local function hostUntil(predicate, maxTicks)
    for _ = 1, maxTicks or 60 do
      if predicate(owner:status()) then
        return true
      end
      owner:step(handle, {})
    end
    return predicate(owner:status())
  end
  local function presentedView(status)
    return status.viewer ~= nil and status.viewer.view or nil
  end

  owner:step(handle, { { type = "confirm" } })
  owner:step(handle, { { type = "confirm" } })
  for _ = 1, 5 do
    Assert.isNil(presentedView(owner:status()), "the fade-out covers the viewer before any photo presents")
    owner:step(handle, { { type = "navigate", direction = "right" } })
  end
  Assert.equal(#scenes, 1, "held navigation during the fade launches no replacement scene")
  Assert.isTrue(hostUntil(function(status)
    return presentedView(status) ~= nil
  end), "the ready photo presents after fade and preparation")
  Assert.equal(presentedView(owner:status()).mapSymbol, "MAP_FIRST", "the first committed photo presents")

  owner:step(handle, { { type = "navigate", direction = "right" } })
  Assert.isNil(presentedView(owner:status()), "next hides the current photo before its replacement")
  for _ = 1, 5 do
    Assert.isNil(presentedView(owner:status()), "the replacement stays covered through its fade")
    owner:step(handle, {})
  end
  Assert.isTrue(hostUntil(function(status)
    return status.failure ~= nil or (status.viewer ~= nil and status.viewer.failure ~= nil)
  end), "a failed replacement surfaces its failure")
  Assert.isNil(presentedView(owner:status()), "no stale photo presents after the failed replacement")
  Assert.equal(scenes[2].takeCount, 0, "a failed scene is never adopted")

  owner:step(handle, { { type = "cancel" } })
  Assert.isTrue(hostUntil(function(status)
    return status.phase == "list"
  end, 30), "the album stays usable after a viewer failure")
  Assert.deepEqual(albumSymbols(album), { "MAP_FIRST", "MAP_SECOND" },
    "committed order survives the failed viewer replacement")
  owner:cancel("test complete")
end

local function presentedViewOf(state)
  local viewer = state:status().viewer
  return viewer ~= nil and viewer.view or nil
end

function T.viewer_navigation_moves_the_presented_selection_with_the_photo()
  local state = makeState(denseAlbum({ "MAP_FIRST", "MAP_SECOND", "MAP_THIRD" }))
  openActions(state)
  step(state, { { type = "confirm" } })
  Assert.isTrue(untilViewerReady(state), "the first photo presents")
  local presented = state:status()
  Assert.equal(presented.selectedPhoto.mapSymbol, "MAP_FIRST", "the viewer presents the opened photo")
  Assert.equal(presented.selectedIndex, 1, "the viewer index starts at the first photo")

  navigate(state, "right")
  Assert.isNil(presentedViewOf(state), "navigation hides the current photo during the replacement fade")
  Assert.isTrue(untilViewerReady(state), "the replacement photo presents")
  presented = state:status()
  Assert.equal(presented.viewer.view.mapSymbol, "MAP_SECOND", "the replacement scene is the second photo")
  Assert.equal(presented.selectedPhoto.mapSymbol, "MAP_SECOND", "viewer details follow the presented photo, not the grid cursor")
  Assert.equal(presented.selectedIndex, 2, "viewer arrows follow the presented photo")
  state:dispose()
end

function T.cancel_from_the_root_list_returns_to_the_parent_exactly_once()
  local state = makeState(denseAlbum({ "MAP_A", "MAP_B" }))
  step(state, { { type = "cancel" } })
  Assert.deepEqual(state:takeResult(), { kind = "closed" }, "the root list returns to its script parent")
  Assert.isNil(state:takeResult(), "the parent consumes the close result once")
  state:dispose()
end

function T.retained_album_publishes_a_drawable_application_plan()
  local state = makeState(seededAlbum())
  local status = state:status()
  Assert.equal(status.presentation.inputKey, "photo-album", "the retained album publishes its interface plan")
  Assert.equal(#status.presentation.panes, 2, "the album plan owns an upper and a lower logical surface")
  local paneIds = {}
  for _, pane in ipairs(status.presentation.panes) do
    paneIds[pane.id] = true
  end
  Assert.isTrue(paneIds.upper and paneIds.lower, "the two panes keep their source surface roles")
  state:dispose()
end

return { tests = T }
