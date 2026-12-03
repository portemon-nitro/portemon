-- The closed-field Menu badge uses the palette-aware draw lease.
local Assert = require("tests.support.Assert")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
local MonCache = require("libs.assets.src.MonCache")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")

local T = { tests = {} }

function T.tests.closed_menu_badge_draws_through_its_image_lease()
  local rawDraws = 0
  local drawnLease = nil
  local graphics = {
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function() end,
    scale = function() end,
    setColor = function() end,
    rectangle = function() end,
    newQuad = function(_, _, _, _, width, height)
      Assert.equal(width, 64, "the quad uses the atlas lease width")
      Assert.equal(height, 16, "the quad uses the atlas lease height")
      return {}
    end,
    draw = function()
      rawDraws = rawDraws + 1
    end,
  }
  local lease = {
    width = 64,
    height = 16,
    drawQuad = function(self, drawGraphics)
      Assert.equal(drawGraphics, graphics, "the lease receives the host graphics namespace")
      drawnLease = self
    end,
  }
  local resources = setmetatable({
    textRenderer = {
      fontDef = { palette = { [2] = { 1, 1, 1 }, [3] = { 0, 0, 0 }, [16] = { 0, 0, 0 } } },
      drawTextWithPalette = function() end,
      windowBackgroundColor = function()
        return { r = 0, g = 0, b = 0 }
      end,
    },
    windowRenderer = { drawWindow = function() end },
    applicationFrameIndex = 1,
    _inputGlyphLease = lease,
  }, FieldPresentationResources)
  local originalGraphics = love.graphics
  love.graphics = graphics
  local ok, failure = xpcall(function()
    resources:drawClosedHudMenu({
      visualLogical = { x = 0, y = 0, width = 100, height = 32 },
      hint = { x = 0, y = 0, width = 16, height = 16 },
    }, {
      frame = { x = 0, y = 0, width = 100, height = 32 },
      scale = 1,
      origin = { x = 0, y = 0 },
      clipRect = { x = 0, y = 0, width = 100, height = 32 },
    })
  end, debug.traceback)
  love.graphics = originalGraphics
  if not ok then
    error(failure, 0)
  end
  Assert.equal(drawnLease, lease, "the menu badge is drawn by its pooled lease")
  Assert.equal(rawDraws, 0, "the menu never draws the indexed source texture directly")
end

-- The retail raise-the-ball trainer sequence (sequence 6: four two-tick
-- frames, playMode forward) holds its ball-high final frame once played.
-- A wrapping playback would replay the raise on every loop.
local function drawCutInTrainerAtTick(sequence, tick)
  local images = {}
  local frames = {}
  for index, duration in ipairs({ 2, 2, 2, 2 }) do
    local path = "cutin/trainer/frame" .. index
    images[path] = { frame = index }
    frames[index] = {
      path = path,
      offsetX = 0,
      offsetY = 0,
      width = 16,
      height = 32,
      duration = duration,
    }
  end
  sequence.frames = frames
  local drawn = {}
  local graphics = {
    push = function() end,
    pop = function() end,
    setColor = function() end,
    setScissor = function() end,
    draw = function(image)
      if type(image) == "table" and image.frame ~= nil then
        drawn[#drawn + 1] = image.frame
      end
    end,
  }
  local resources = setmetatable({
    _fieldMoveCutInImage = {},
    _fieldMoveCutInPortraitReceipt = { id = 7, image = {}, quad = {}, width = 64, height = 64 },
    _fieldMoveCutInManifest = { scrollSprites = {} },
    _flyCutInAssets = { trainers = { male = { sequences = { [6] = sequence } } } },
    _flyCutInImages = images,
  }, FieldPresentationResources)
  local originalGraphics = love.graphics
  love.graphics = graphics
  local ok, failure = xpcall(function()
    resources:drawFieldMoveCutIn({
      id = 7,
      variant = "banner",
      playerGender = "male",
      trainerSequence = 6,
      trainerTick = tick,
      scrollTick = 0,
      left = 0,
      top = 56,
      bottom = 136,
      monX = 192,
      mon = {},
      phase = "wait_before_exit",
    }, { x = 0, y = 0, width = 256, height = 192 }, 1)
  end, debug.traceback)
  love.graphics = originalGraphics
  if not ok then
    error(failure, 0)
  end
  return drawn
end

function T.tests.field_move_cutin_forward_trainer_sequence_holds_its_final_frame()
  local sequence = { playMode = "forward", loopStartFrameIdx = 0 }
  local function frameAt(tick)
    local drawn = drawCutInTrainerAtTick(sequence, tick)
    Assert.equal(#drawn, 1, "the cut-in draws its trainer once at tick " .. tick)
    return drawn[1]
  end
  Assert.equal(frameAt(0), 1, "the raise starts on its opening frame")
  Assert.equal(frameAt(2), 2, "the raise advances on its second frame")
  Assert.equal(frameAt(7), 4, "the raise reaches ball-high on its final frame")
  Assert.equal(frameAt(8), 4, "the ball stays high past the sequence length")
  Assert.equal(frameAt(100), 4, "the ball stays high instead of replaying the raise")
end

function T.tests.field_move_cutin_looping_trainer_sequence_wraps()
  local sequence = { playMode = "forward_loop", loopStartFrameIdx = 0 }
  local function frameAt(tick)
    local drawn = drawCutInTrainerAtTick(sequence, tick)
    Assert.equal(#drawn, 1, "the cut-in draws its trainer once at tick " .. tick)
    return drawn[1]
  end
  Assert.equal(frameAt(7), 4, "a looping sequence reaches its final frame")
  Assert.equal(frameAt(8), 1, "a looping sequence wraps to its opening frame")
  Assert.equal(frameAt(10), 2, "a looping sequence keeps cycling")
end

function T.tests.field_move_cutin_looping_trainer_sequence_respects_its_loop_start()
  local sequence = { playMode = "forward_loop", loopStartFrameIdx = 1 }
  local function frameAt(tick)
    local drawn = drawCutInTrainerAtTick(sequence, tick)
    Assert.equal(#drawn, 1, "the cut-in draws its trainer once at tick " .. tick)
    return drawn[1]
  end
  Assert.equal(frameAt(8), 2, "the wrap re-enters at the recorded loop start")
  Assert.equal(frameAt(13), 4, "the loop start cycle reaches the final frame")
end

-- The field-move cut-in portrait page is compiled on demand: shortly after
-- boot the party prefetch may not have staged it yet, so preparation must
-- demand the page at foreground urgency and report pending instead of
-- reading unstaged bytes (previously: "missing generated portrait page
-- image assets/generated/mon/portraits/51.g4im").
local CUT_IN_SELECTOR = "SYNTHETIC/f0/male/plain"
local CUT_IN_PAGE_ID = 51

---@param hostBehavior "pending"|"ready"|"failed"|nil
local function cutInPortraitFixture(hostBehavior, staged)
  local reads = {}
  local demands = {}
  local host = nil
  if hostBehavior ~= nil then
    host = {
      requestMonPortraitPage = function(pageId, urgency)
        demands[#demands + 1] = { pageId = pageId, urgency = urgency }
        if hostBehavior == "ready" then
          return true
        elseif hostBehavior == "failed" then
          return nil, "the worker stalled"
        end
        return false
      end,
    }
  end
  local pageBytes = nil
  if staged then
    pageBytes =
      RasterImageFormat.encode(2, 2, string.rep(string.char(32, 64, 96, 255), 4))
  end
  local quads = 0
  local quadArgs = nil
  local graphics = {
    newImage = function()
      return {
        setFilter = function() end,
        release = function() end,
      }
    end,
    newQuad = function(x, y, width, height, pageWidth, pageHeight)
      quads = quads + 1
      quadArgs = { x, y, width, height, pageWidth, pageHeight }
      return {}
    end,
  }
  local resources = setmetatable({
    cacheFs = {
      read = function(_, path)
        reads[#reads + 1] = path
        if path == MonCache.portraitPagePath(CUT_IN_PAGE_ID) then
          return pageBytes
        end
        error("unexpected cut-in read: " .. tostring(path), 0)
      end,
    },
    _flyCutInAssets = { trainers = { male = { sequences = { [6] = { frames = {} } } } } },
    _flyCutInImages = {},
    _fieldMoveCutInManifest = {
      assets = { banner = { image = "cutin/banner.g4im" } },
      banner = "banner",
      scrollSprites = {},
    },
    _fieldMoveCutInImage = {},
    _fieldMovePortraitManifest = {
      entries = {
        [CUT_IN_SELECTOR] = {
          pageId = CUT_IN_PAGE_ID,
          frames = { { x = 0, y = 0, width = 80, height = 80 } },
        },
      },
      pages = { [CUT_IN_PAGE_ID] = { width = 256, height = 256 } },
    },
  }, FieldPresentationResources)
  local status = {
    id = 7,
    variant = "banner",
    playerGender = "male",
    trainerSequence = 6,
    trainerTick = 0,
    scrollTick = 0,
    left = 0,
    top = 56,
    bottom = 136,
    monX = 192,
    mon = { portraitSelector = CUT_IN_SELECTOR },
  }
  local originalGraphics = love.graphics
  love.graphics = graphics
  local function quadCount()
    return quads
  end
  local function lastQuadArgs()
    return quadArgs
  end
  return resources, status, host, reads, demands, quadCount, lastQuadArgs, originalGraphics
end

function T.tests.field_move_cutin_waits_for_its_cold_portrait_page()
  local resources, status, host, reads, demands, quads, _, originalGraphics =
    cutInPortraitFixture("pending", false)
  local ok, receipt = pcall(function()
    return resources:prepareFieldMoveCutIn(status, host)
  end)
  love.graphics = originalGraphics
  Assert.isTrue(ok, "a cold portrait page must not raise: " .. tostring(receipt))
  Assert.isNil(receipt, "a cold portrait page reports pending instead of a receipt")
  Assert.equal(#demands, 1, "the cold page is demanded once")
  Assert.equal(demands[1].pageId, CUT_IN_PAGE_ID, "the demand names the selected portrait page")
  Assert.equal(demands[1].urgency, "required", "the cut-in demand runs at foreground urgency")
  Assert.equal(#reads, 0, "no staged read is attempted before the demand is ready")
  Assert.equal(quads(), 0, "no portrait quad is admitted before the demand is ready")
end

function T.tests.field_move_cutin_without_a_demand_host_reports_pending()
  local resources, status, _, reads, _, _, _, originalGraphics = cutInPortraitFixture(nil, false)
  local ok, receipt = pcall(function()
    return resources:prepareFieldMoveCutIn(status, nil)
  end)
  love.graphics = originalGraphics
  Assert.isTrue(ok, "a hostless cut-in must not raise: " .. tostring(receipt))
  Assert.isNil(receipt, "a hostless cut-in waits instead of reading unstaged bytes")
  Assert.equal(#reads, 0, "no staged read is attempted without a demand host")
end

function T.tests.field_move_cutin_admits_its_portrait_once_the_page_is_ready()
  local resources, status, host, reads, demands, quads, lastQuadArgs, originalGraphics =
    cutInPortraitFixture("ready", true)
  local ok, receipt = pcall(function()
    return resources:prepareFieldMoveCutIn(status, host)
  end)
  love.graphics = originalGraphics
  Assert.isTrue(ok, "a ready page must admit: " .. tostring(receipt))
  Assert.equal(receipt, 7, "the admitted cut-in receipt identifies its request")
  Assert.equal(demands[1].pageId, CUT_IN_PAGE_ID, "the ready demand names the selected portrait page")
  Assert.equal(demands[1].urgency, "required", "the cut-in demand runs at foreground urgency")
  Assert.deepEqual(reads, { MonCache.portraitPagePath(CUT_IN_PAGE_ID) }, "the ready page is read exactly once")
  Assert.equal(quads(), 1, "the ready page admits its portrait quad")
  Assert.deepEqual(
    lastQuadArgs(),
    { 0, 0, 80, 80, 256, 256 },
    "the ready page admits the selected frame on its page"
  )
  Assert.notNil(resources._fieldMoveCutInPortraitReceipt, "the ready page publishes its portrait receipt")
  Assert.equal(resources._fieldMoveCutInPortraitReceipt.id, 7, "the portrait receipt is bound to its cut-in")
end

function T.tests.field_move_cutin_portrait_demand_failure_names_its_page()
  local resources, status, host, _, _, _, _, originalGraphics = cutInPortraitFixture("failed", false)
  local err = Assert.throws(function()
    resources:prepareFieldMoveCutIn(status, host)
  end, "a terminal portrait demand must raise")
  love.graphics = originalGraphics
  Assert.isTrue(
    tostring(err):find("demand failed", 1, true) ~= nil
      and tostring(err):find(tostring(CUT_IN_PAGE_ID), 1, true) ~= nil,
    "the demand failure names its page, got: " .. tostring(err)
  )
end

return T
