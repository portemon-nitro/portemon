-- Presented LCD frame through the real companion composition: the
-- logical 96x64 indexed frame the screen publishes is drawn onto a
-- real canvas at its published rectangle, nearest-neighbor uniform,
-- at two host sizes. The color mapping itself is the host palette's;
-- what is pinned is the relationship: one host color per logical
-- index, distinct indices never share a host color, and the mapping
-- survives a resize. Driven over the ready cartridge cache through
-- the production composition; no gameplay oracle lives here.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Fixture = require("tests.support.PokewalkerFixture")
local Journey = require("tests.support.PokewalkerJourney")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PokewalkerDevice = require("game.hgss.src.pokewalker.PokewalkerDevice")

local T = {
  metadata = {
    capabilities = { "graphics", "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map-data:7",
      "map:7",
      "audio-bank:730",
      "pokewalker:global",
      "mon-catalog:global",
    },
    tags = { "pokewalker", "dowsing", "radar", "battle", "graphics" },
  },
  tests = {},
}

local function quantize(value)
  return math.floor(value * 255 + 0.5)
end

-- A host drawable the test can resize: the screen measures it on every
-- publication and re-places its fixed device pane.
local function resizableHost(width, height)
  local host = { width = width, height = height }
  function host.measureDisplay()
    return Fixture.measuring(host.width, host.height)()
  end
  return host
end

local function devicePlacement(screen)
  return assert(screen:presentationPlan(), "the open screen publishes its presentation").panes[1].placement
end

---@param grey number? backdrop level, black by default
local function drawScreen(screen, grey)
  local frame = devicePlacement(screen).frame
  local canvas = love.graphics.newCanvas(frame.x + frame.width, frame.y + frame.height)
  love.graphics.setCanvas(canvas)
  love.graphics.clear(grey or 0, grey or 0, grey or 0, 1)
  screen:draw({ graphics = love.graphics }, screen:status())
  love.graphics.setCanvas()
  local data = canvas:newImageData()
  canvas:release()
  return data
end

-- Writes the presented device, showing whatever LCD frame the screen
-- currently presents, as `<name>-<host>.png` at unit, 2x, 3x, and the
-- fractional fit of a host smaller than the device into
-- PORTEMON_POKEWALKER_SCREENSHOT_DIR for visual review; without the
-- variable it does nothing. The host returns to its size afterwards.
local function captureDevice(screen, host, name)
  local outputDir = os.getenv("PORTEMON_POKEWALKER_SCREENSHOT_DIR")
  if outputDir == nil then
    return
  end
  os.execute("mkdir -p " .. string.format("%q", outputDir))
  local width, height = host.width, host.height
  for _, size in ipairs({ { 256, 192 }, { 512, 384 }, { 768, 576 }, { 224, 168 } }) do
    host.width, host.height = size[1], size[2]
    screen:updateFixed({})
    local data = drawScreen(screen, 0.35)
    local encoded = assert(data:encode("png"))
    local path = string.format("%s/%s-%dx%d.png", outputDir, name, size[1], size[2])
    local file = assert(io.open(path, "wb"))
    Assert.isTrue(file:write(encoded:getString()) ~= nil)
    Assert.isTrue(file:close())
    encoded:release()
    data:release()
  end
  host.width, host.height = width, height
  screen:updateFixed({})
end

-- Host pixel of a pane point under the screen's published placement.
local function panePixel(data, placement, x, y)
  local origin = placement.origin or placement.frame
  return data:getPixel(math.floor(origin.x + x * placement.scale), math.floor(origin.y + y * placement.scale))
end

-- The home device face: the LCD interior paints only the four LCD
-- shades, and those shades are a tinted green-grey ramp rather than
-- neutral grey; the centre button is light low-saturation plastic; the
-- upper shell is red.
local function assertDeviceFace(screen)
  local placement = devicePlacement(screen)
  local data = drawScreen(screen)
  local shades = {}
  for index, shade in ipairs(PokewalkerDevice.LCD_SHADES) do
    local r, g, b = quantize(shade[1]), quantize(shade[2]), quantize(shade[3])
    Assert.isTrue(
      g > r and g > b and g - math.min(r, b) >= 10,
      "LCD shade " .. index .. " is a green-tinted LCD tone, not neutral grey"
    )
    shades[r * 65536 + g * 256 + b] = true
  end
  local lcd = PokewalkerDevice.LCD_RECT
  local cell = lcd.width / 96
  -- The bezel's rounded corners and inner shadow overlay the LCD's
  -- outermost pixels; the palette contract holds inside them.
  local border = 3
  local used, distinct = {}, 0
  for y = border, 63 - border do
    for x = border, 95 - border do
      local r, g, b = panePixel(data, placement, lcd.x + (x + 0.5) * cell, lcd.y + (y + 0.5) * cell)
      local key = quantize(r) * 65536 + quantize(g) * 256 + quantize(b)
      Assert.isTrue(shades[key] == true, "the home LCD paints only the LCD shades")
      if not used[key] then
        used[key] = true
        distinct = distinct + 1
      end
    end
  end
  Assert.isTrue(distinct >= 2, "the home LCD draws content over its background shade")
  local button = PokewalkerDevice.BUTTON_RECTS.center
  local r, g, b = panePixel(data, placement, button.x + button.width / 2, button.y + button.height / 2)
  Assert.isTrue(
    math.min(r, g, b) >= 0.7 and math.max(r, g, b) - math.min(r, g, b) <= 0.12,
    "the centre button is light, low-saturation plastic"
  )
  r, g, b = panePixel(data, placement, 20, 40)
  Assert.isTrue(r >= 0.4 and r > 2 * g and r > 2 * b, "the upper shell is red")
  data:release()
end

-- One device button press ("left"/"center"/"right") or B ("back").
local function press(screen, input)
  if input == "center" then
    screen:applyEvents({ { type = "confirm" } })
  elseif input == "back" then
    screen:applyEvents({ { type = "cancel" } })
  else
    screen:applyEvents({ { type = "navigate", direction = input } })
  end
  screen:updateFixed({})
end

local function assertPresentedFrame(screen, label)
  local status = screen:status()
  local activity = assert(status.activity, label .. ": the open attempt publishes its activity")
  local frame = assert(activity.frame, label .. ": the open attempt publishes its logical frame")
  local rect = assert(activity.rect, label .. ": the open attempt publishes its presented rectangle")
  Assert.equal(#frame, 6144, label .. ": the logical frame is 96x64 indices")
  Assert.isTrue(rect.width >= 96 and rect.height >= 64, label .. ": the rectangle holds the whole frame")
  Assert.equal(rect.width * 64, rect.height * 96, label .. ": the rectangle scales uniformly")

  local data = drawScreen(screen)
  local placement = devicePlacement(screen)
  local origin = placement.origin or placement.frame
  local colorByIndex = {}
  local indexByColor = {}
  -- The bezel's rounded corners and inner shadow overlay the LCD's
  -- outermost pixels; the palette contract holds inside them.
  local border = 3
  for y = border, 63 - border do
    for x = border, 95 - border do
      local hostX = math.floor(origin.x + (rect.x + (x + 0.5) * rect.width / 96) * placement.scale)
      local hostY = math.floor(origin.y + (rect.y + (y + 0.5) * rect.height / 64) * placement.scale)
      local r, g, b, a = data:getPixel(hostX, hostY)
      local key = quantize(r) .. "," .. quantize(g) .. "," .. quantize(b) .. "," .. quantize(a)
      local index = string.byte(frame, y * 96 + x + 1)
      Assert.isTrue(index <= 3, label .. ": logical indices stay in the LCD range")
      if colorByIndex[index] == nil then
        colorByIndex[index] = key
      end
      Assert.equal(key, colorByIndex[index], label .. ": one host color per logical index")
      if indexByColor[key] == nil then
        indexByColor[key] = index
      end
      Assert.equal(index, indexByColor[key], label .. ": distinct indices never share a host color")
    end
  end
  local distinct = 0
  for _ in pairs(colorByIndex) do
    distinct = distinct + 1
  end
  Assert.isTrue(distinct >= 4, label .. ": the presented frame uses the full four-index palette")
  data:release()
  return rect
end

function T.tests.the_lcd_frame_presents_uniformly_at_two_sizes()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "LCDPIX")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
      "setup departs over the real cache"
    )
    source.total = source.total + 400
    source.daySteps = source.daySteps + 400
    Assert.isTrue(session:refresh().ok, "setup banks Watts")
    session:close()
    local carrying = Journey.copy(assert(store:load(saveId)))
    carrying.pokewalker.active.items = { "POTION", "ETHER" }
    store:save(carrying)
    session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })

    local host = resizableHost(256, 192)
    local screen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = session,
      source = source,
      origin = "title",
      measureDisplay = host.measureDisplay,
    })
    Journey.tickScreen(screen, 30)
    assertDeviceFace(screen)
    captureDevice(screen, host, "home")
    -- The LCD pages a visual review compares against the firmware.
    press(screen, "right")
    captureDevice(screen, host, "menu-radar")
    press(screen, "right")
    press(screen, "right")
    captureDevice(screen, host, "menu-connect")
    press(screen, "center")
    Assert.equal(screen:status().lcd.page, "connect", "CONNECT asks between the return and the gifts")
    captureDevice(screen, host, "connect")
    press(screen, "back")
    press(screen, "right")
    captureDevice(screen, host, "menu-card")
    press(screen, "center")
    captureDevice(screen, host, "card")
    press(screen, "back")
    press(screen, "right")
    press(screen, "center")
    captureDevice(screen, host, "items")
    press(screen, "back")
    press(screen, "back")
    press(screen, "right")
    press(screen, "right")
    press(screen, "center")

    local opened = false
    for _ = 1, 600 do
      screen:updateFixed({})
      local status = screen:status()
      if status.activity ~= nil and status.activity.frame ~= nil then
        opened = true
        break
      end
    end
    Assert.isTrue(opened, "the paid attempt publishes a logical frame through the composed screen")

    assertPresentedFrame(screen, "initial size")
    local firstScale = devicePlacement(screen).scale
    host.width, host.height = 640, 480
    screen:updateFixed({})
    Assert.isTrue(devicePlacement(screen).scale > firstScale, "the presented device follows the host size")
    assertPresentedFrame(screen, "resized")

    Journey.closeScreen(screen)
    session:close()
    Assert.isTrue(
      Fixture.copy(assert(store:load(saveId))).pokewalker.active.watts == 17,
      "the presented attempt debited its fee once through the session"
    )
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

local RADAR_PATCH_X = { 8, 16, 56, 64 }

local function bubblePatch(baseline, frame)
  if baseline == nil or frame == nil or #baseline ~= #frame then
    return nil
  end
  -- All four grass tiles are the same raster, so the active patch's
  -- right half (under its bubble) is the one region that differs
  -- from the other three identical grass right halves.
  local regions = {}
  for patch = 0, 3 do
    local x0 = RADAR_PATCH_X[patch + 1] + 16
    local y0 = 24 * (patch % 2)
    local bytes = {}
    for y = y0, y0 + 23 do
      bytes[#bytes + 1] = frame:sub(y * 96 + x0 + 1, y * 96 + x0 + 16)
    end
    regions[patch] = table.concat(bytes)
  end
  for patch = 0, 3 do
    if
      regions[patch] ~= regions[(patch + 1) % 4]
      and regions[patch] ~= regions[(patch + 2) % 4]
      and regions[patch] ~= regions[(patch + 3) % 4]
    then
      return patch
    end
  end
  return nil
end

-- The box picker draws the retail PC box lower screen through the real
-- composition and Storage renderer: once its visuals install, a box
-- page and the party page each paint a many-colored workspace rather
-- than an empty pane.
function T.tests.the_box_picker_draws_the_retail_lower_screen()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    -- The boxed template companion also joins the party, so both pages
    -- show an icon.
    local record = Journey.templateRecord(versionId)
    local boxed = Journey.copy(assert(record.mons.boxes.boxes[1].slots[1], "the template boxes its companion"))
    record.mons.party.mons[#record.mons.party.mons + 1] = boxed
    record.mons.party.aprijuiceBySlot[#record.mons.party.aprijuiceBySlot + 1] =
      { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 }
    local saveId = Journey.seedSave(store, record, "BOXPIX")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    local host = resizableHost(256, 192)
    local screen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = session,
      source = source,
      origin = "title",
      measureDisplay = host.measureDisplay,
    })
    Journey.tickScreen(screen, 6)
    Journey.activate(screen, "depart")
    Assert.equal(screen:status().phase, "box", "WALK opens the box picker")
    local function distinctColors(label)
      Journey.tickScreen(screen, 30)
      -- The renderer steps its box scroll and panel slides once per
      -- drawn frame: settle them before sampling.
      for _ = 1, 40 do
        drawScreen(screen):release()
      end
      local data = drawScreen(screen)
      local colors, count = {}, 0
      for y = 0, data:getHeight() - 1, 2 do
        for x = 0, data:getWidth() - 1, 2 do
          local r, g, b = data:getPixel(x, y)
          local key = quantize(r) * 65536 + quantize(g) * 256 + quantize(b)
          if colors[key] == nil then
            colors[key] = true
            count = count + 1
          end
        end
      end
      data:release()
      Assert.isTrue(count >= 16, label .. ": the retail workspace paints (" .. count .. " colors)")
    end
    distinctColors("box page")
    captureDevice(screen, host, "box-picker")
    -- The previous arrow from the first box wraps to the party page.
    local arrow = PcStorageGeometry.BOX_ARROW_RECTS.left
    local x, y = arrow.x + arrow.width / 2, arrow.y + arrow.height / 2
    screen:updateFixed({ { type = "pointer_down", pointerId = "mouse:1", x = x, y = y } })
    screen:updateFixed({ { type = "pointer_up", pointerId = "mouse:1", x = x, y = y } })
    Assert.equal(screen:status().selectedBox, 18, "the previous arrow wraps to the party page")
    distinctColors("party page")
    captureDevice(screen, host, "box-picker-party")
    Journey.closeScreen(screen)
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

function T.tests.the_radar_and_battle_frames_present_uniformly()
  local versionId = AcceptanceHarness.defaultVersion()
  local cacheFs, assetRuntime, release = Journey.assetRuntime(versionId)
  local ok, err = xpcall(function()
    local source = Journey.countingSource(0, "ready")
    local store = Journey.isolatedStore()
    local saveId = Journey.seedSave(store, Journey.templateRecord(versionId), "RADARLCD")
    local session = Journey.offlineSession({ store = store, saveId = saveId, cacheFs = cacheFs, source = source })
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
      "setup departs over the real cache"
    )
    source.total = source.total + 400
    source.daySteps = source.daySteps + 400
    Assert.isTrue(session:refresh().ok, "setup banks Watts")

    local host = resizableHost(256, 192)
    local screen = Journey.openScreen({
      versionId = versionId,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
      session = session,
      source = source,
      origin = "title",
      measureDisplay = host.measureDisplay,
    })
    Journey.tickScreen(screen, 30)
    -- Effective icon pages prepare asynchronously: retry the start
    -- until the attempt actually opens instead of assuming instant art.
    for _ = 1, 60 do
      Journey.activate(screen, "radar")
      Journey.tickScreen(screen, 30)
      if screen:status().activity ~= nil then
        break
      end
    end

    local function tickUntil(label, predicate, maxTicks)
      for _ = 1, maxTicks or 6000 do
        screen:updateFixed({})
        local status = screen:status()
        if predicate(status) then
          return status
        end
      end
      error("timed out waiting for " .. label, 2)
    end
    local function edge(event)
      screen:applyEvents({ event })
    end

    local status = tickUntil("radar selection to open", function(s)
      return s.activity ~= nil and s.activity.phase == "radar_select"
    end)
    assertPresentedFrame(screen, "radar select")
    -- Play the rounds by the visible bubble until the battle opens.
    local opened = false
    for _ = 1, 12 do
      status = screen:status()
      local activity = assert(status.activity, "the radar attempt stays open")
      if activity.phase == "battle_opening" then
        opened = true
        break
      end
      Assert.equal(activity.phase, "radar_select", "each round opens in radar selection")
      local roundBefore = activity.round or 0
      local baseline = assert(activity.frame, "selection publishes its frame")
      local target = nil
      for _ = 1, 3000 do
        screen:updateFixed({})
        local current = screen:status().activity
        if current == nil or current.phase ~= "radar_select" then
          break
        end
        target = bubblePatch(baseline, current.frame)
        if target ~= nil then
          break
        end
      end
      Assert.notNil(target, "the active patch bubble becomes visible")
      local guard = 0
      while screen:status().activity.selectedPatch ~= target do
        guard = guard + 1
        Assert.isTrue(guard <= 8, "navigation reaches the bubbled patch")
        local before = screen:status().activity.selectedPatch
        for _ = 1, 600 do
          if screen._activityScore == nil or not screen._activityScore:active() then
            break
          end
          screen:updateFixed({})
        end
        edge({ type = "navigate", direction = "right" })
        tickUntil("the selection to move", function(s)
          return s.activity == nil or s.activity.selectedPatch ~= before
        end, 600)
      end
      -- Re-issue the confirm edge periodically: a poll spent while
      -- the move score still sounds consumes (and loses) one edge,
      -- exactly as the source gates input during a score.
      local resolvedStatus = nil
      for iteration = 1, 6000 do
        screen:updateFixed({})
        local current = screen:status()
        local a = current.activity
        if
          a == nil
          or a.phase == "radar_transition"
          or a.phase == "battle_opening"
          or (a.phase == "radar_select" and (a.round or 0) > roundBefore)
        then
          resolvedStatus = current
          break
        end
        if iteration % 40 == 1 then
          edge({ type = "confirm" })
        end
      end
      Assert.notNil(resolvedStatus, "the round resolves after confirmation")
      status = resolvedStatus
      local resolved = status.activity
      if resolved ~= nil and resolved.phase == "radar_transition" then
        tickUntil("the closing bands to finish", function(s)
          local a = s.activity
          return a == nil or a.phase == "battle_opening"
        end, 600)
        opened = true
        break
      end
      if resolved ~= nil and resolved.phase == "battle_opening" then
        opened = true
        break
      end
    end
    Assert.isTrue(opened, "correct rounds close into the battle opening")
    -- Let the opening bands recede so the presented frame carries
    -- the full sprite palette.
    for _ = 1, 45 do
      screen:updateFixed({})
    end
    assertPresentedFrame(screen, "battle opening")
    host.width, host.height = 640, 480
    tickUntil("the resized frame to publish", function(s)
      return s.activity ~= nil and s.activity.frame ~= nil
    end, 600)
    assertPresentedFrame(screen, "battle opening resized")

    Journey.closeScreen(screen)
    session:close()
    Assert.isTrue(
      Fixture.copy(assert(store:load(saveId))).pokewalker.active.watts == 10,
      "the presented radar attempt debited its ten-Watt fee once"
    )
  end, debug.traceback)
  release()
  if not ok then
    error(err, 0)
  end
end

-- Radar admission proves the effective icon pages (companion plus
-- encounter trio) before the fee, so the prepared snapshot must
-- carry the mon icon atlas pages the composition reads.
for pageId = 0, 33 do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "mon-icon-page:" .. pageId
end

return T
