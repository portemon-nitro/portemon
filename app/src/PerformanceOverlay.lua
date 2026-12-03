-- Process-owned host frame overlay: one top safe-area strip that samples
-- real host frame intervals, publishes current/rolling-average/reciprocal-low
-- pacing labels over bounded windows with a peak-preserving graph, and stays
-- inert while off. The overlay owns only timing buffers, quantized histogram
-- bins, graph buckets, prepared text, and its font: no preferences storage,
-- worker state, or game references cross this boundary.

---@class PerformanceOverlay
---@field _mode string effective preset
---@field _released boolean teardown ran
---@field _anchor number? last eligible endpoint
---@field _suspended boolean discontinuity parked
---@field _active number active-time seconds
---@field _times number[]? ring endpoints
---@field _intervals number[]? ring intervals
---@field _head integer next write slot
---@field _tail integer oldest live slot
---@field _size integer live samples
---@field _sum60 number retained sixty-second interval sum
---@field _count60 integer retained sixty-second sample count
---@field _hist integer[]? quantized duration counts
---@field _graphMax number[]? per-bucket peak milliseconds
---@field _graphNo integer[]? per-bucket active-time bucket numbers
---@field _shortWindow boolean capacity overwrite inside the window
---@field _font love.Font? cached host font
---@field _haveLabels boolean prepared text is current
---@field _labelActive number active time of the last refresh
---@field _fps number? published current rate
---@field _avg number? published sixty-second rate
---@field _low number? published reciprocal low
---@field _lowOverflow boolean low sits in the overflow bin
---@field _worstMs number? published full-preset worst frame
---@field _lineWide string cached wide strip line
---@field _lineNarrow1 string cached narrow first line
---@field _lineNarrow2 string cached narrow second line
---@field _segments { slow: boolean, points: number[], flat: number[]? }[] uniform-color graph runs
---@field _flatLabel number? active time the cached batch was built for
---@field _flatLeft number cached batch graph left
---@field _flatWidth number cached batch graph width
---@field _flatTop number cached batch graph top
---@field _flatHeight number cached batch graph height
local PerformanceOverlay = {}
PerformanceOverlay.__index = PerformanceOverlay

-- Bounded frame history: more than a minute at the default sleep ceiling,
-- so a full sixty-second window survives without unbounded growth.
local RING_CAPACITY = 65536
local WINDOW_60 = 60
local WINDOW_1 = 1
-- Thirty-second graph at eight samples per second: one bucket per eighth
-- of a second, each keeping the peak frame time of intervals ending in it.
local GRAPH_BINS = 240
local GRAPH_SPAN = 30
local GRAPH_BUCKET = GRAPH_SPAN / GRAPH_BINS
local GRAPH_MAX_MS = 50
-- Label and graph refresh pace on the active-time axis; back-to-back draws
-- with no new active time reuse the prepared text.
local LABEL_CADENCE = 0.25
-- The reciprocal low needs a bounded sample before it stops showing "--".
local P99_WARMUP = 100
-- Percentile bins quantize upward with explicit resolution: 0.1 ms steps up
-- to one second, 1 ms steps up to ten seconds, then one overflow bin.
local HIST_FINE = 10000
local HIST_COARSE = 9000
local HIST_OVERFLOW = HIST_FINE + HIST_COARSE + 1
local QUANT_EPSILON = 1e-6
-- Host text metrics for one readable strip row: a fixed logical height with
-- a few units of padding, a dark translucent backdrop, and light text.
local FONT_SIZE = 12
local WIDE_BREAKPOINT = 480
local WIDE_HEIGHT = 34
local NARROW_HEIGHT = 56

local MODES = { off = true, simple = true, full = true }

---@param value number
---@return boolean
local function finite(value)
  return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

---@param milliseconds number frame time in milliseconds
---@return integer histogram bin, overflow last
local function binForMs(milliseconds)
  if milliseconds <= 1000 then
    local bin = math.ceil(milliseconds * 10 - QUANT_EPSILON)
    if bin < 1 then
      bin = 1
    elseif bin > HIST_FINE then
      bin = HIST_FINE
    end
    return bin
  end
  if milliseconds <= 10000 then
    local bin = HIST_FINE + math.ceil(milliseconds - QUANT_EPSILON) - 1000
    if bin < HIST_FINE + 1 then
      bin = HIST_FINE + 1
    elseif bin > HIST_FINE + HIST_COARSE then
      bin = HIST_FINE + HIST_COARSE
    end
    return bin
  end
  return HIST_OVERFLOW
end

---@param bin integer
---@return number bucket upper bound in milliseconds, infinite for overflow
local function binUpperMs(bin)
  if bin <= HIST_FINE then
    return bin / 10
  end
  if bin <= HIST_FINE + HIST_COARSE then
    return 1000 + (bin - HIST_FINE)
  end
  return math.huge
end

---@param value number? frames per second, nil when the window is empty
---@return string
local function formatRate(value)
  if value == nil then
    return "--"
  end
  if value < 100 then
    return string.format("%.1f", value)
  end
  return string.format("%d", math.floor(value + 0.5))
end

---@param milliseconds number? frame time in milliseconds, nil when empty
---@return string
local function formatMs(milliseconds)
  if milliseconds == nil then
    return "--"
  end
  if milliseconds < 100 then
    return string.format("%.1fms", milliseconds)
  end
  return string.format("%dms", math.floor(milliseconds + 0.5))
end

---@return PerformanceOverlay
function PerformanceOverlay.new()
  return setmetatable({
    _mode = "off",
    _released = false,
    _anchor = nil,
    _suspended = false,
    _active = 0,
    _times = nil,
    _intervals = nil,
    _head = 1,
    _tail = 1,
    _size = 0,
    _sum60 = 0,
    _count60 = 0,
    _hist = nil,
    _graphMax = nil,
    _graphNo = nil,
    _shortWindow = false,
    _font = nil,
    _haveLabels = false,
    _labelActive = 0,
    _fps = nil,
    _avg = nil,
    _low = nil,
    _lowOverflow = false,
    _worstMs = nil,
    _lineWide = "",
    _lineNarrow1 = "",
    _lineNarrow2 = "",
    _segments = {},
    _flatLabel = nil,
    _flatLeft = 0,
    _flatWidth = 0,
    _flatTop = 0,
    _flatHeight = 0,
  }, PerformanceOverlay)
end

---@return string the effective preset
function PerformanceOverlay:mode()
  return self._mode
end

local function releaseFont(self)
  local font = self._font
  self._font = nil
  if type(font) == "table" then
    local release = font.release
    if type(release) == "function" then
      release(font)
    end
  end
end

local function dropHistory(self)
  self._anchor = nil
  self._suspended = false
  self._active = 0
  self._head = 1
  self._tail = 1
  self._size = 0
  self._sum60 = 0
  self._count60 = 0
  self._shortWindow = false
  if self._times ~= nil then
    for index = 1, RING_CAPACITY do
      self._times[index] = 0
      self._intervals[index] = 0
    end
  end
  if self._hist ~= nil then
    for index = 1, HIST_OVERFLOW do
      self._hist[index] = 0
    end
  end
  if self._graphMax ~= nil then
    for index = 1, GRAPH_BINS do
      self._graphMax[index] = 0
      self._graphNo[index] = -1
    end
  end
  self._haveLabels = false
  self._labelActive = 0
  self._fps = nil
  self._avg = nil
  self._low = nil
  self._lowOverflow = false
  self._worstMs = nil
  self._lineWide = ""
  self._lineNarrow1 = ""
  self._lineNarrow2 = ""
  for index = #self._segments, 1, -1 do
    self._segments[index] = nil
  end
end

local function allocateBuffers(self)
  if self._times == nil then
    local times = {}
    local intervals = {}
    for index = 1, RING_CAPACITY do
      times[index] = 0
      intervals[index] = 0
    end
    self._times = times
    self._intervals = intervals
  end
  if self._hist == nil then
    local hist = {}
    for index = 1, HIST_OVERFLOW do
      hist[index] = 0
    end
    self._hist = hist
  end
  if self._graphMax == nil then
    local peaks = {}
    local buckets = {}
    for index = 1, GRAPH_BINS do
      peaks[index] = 0
      buckets[index] = -1
    end
    self._graphMax = peaks
    self._graphNo = buckets
  end
end

---@param mode string "off"|"simple"|"full"
function PerformanceOverlay:setMode(mode)
  assert(MODES[mode] == true, "unknown performance overlay mode " .. tostring(mode))
  if self._released then
    assert(false, "the performance overlay is released")
  end
  if mode == self._mode then
    return
  end
  if mode == "off" then
    self._mode = "off"
    releaseFont(self)
    dropHistory(self)
    self._times = nil
    self._intervals = nil
    self._hist = nil
    self._graphMax = nil
    self._graphNo = nil
    return
  end
  local wasOff = self._mode == "off"
  self._mode = mode
  allocateBuffers(self)
  if wasOff then
    dropHistory(self)
  else
    -- Enabled presets share one frame history; only the prepared labels
    -- retire so the next draw republishes for the new preset.
    self._haveLabels = false
  end
end

-- Marks a host discontinuity: the covered time never feeds the frame
-- statistics, and the next eligible sample only reanchors.
function PerformanceOverlay:suspend()
  self._suspended = true
end

---@param slot integer ring slot being retired
local function retireSlot(self, slot)
  local interval = self._intervals[slot]
  self._sum60 = self._sum60 - interval
  self._count60 = self._count60 - 1
  local bin = binForMs(interval * 1000)
  self._hist[bin] = self._hist[bin] - 1
end

---@param nowSeconds number monotonic host time in seconds
function PerformanceOverlay:sampleFrame(nowSeconds)
  if self._mode == "off" or self._released then
    return
  end
  if not finite(nowSeconds) or nowSeconds <= 0 then
    self._anchor = nil
    return
  end
  local anchor = self._anchor
  if self._suspended or anchor == nil then
    self._anchor = nowSeconds
    self._suspended = false
    return
  end
  local interval = nowSeconds - anchor
  if not finite(interval) or interval <= 0 then
    self._anchor = nil
    return
  end
  self._anchor = nowSeconds
  local endActive = self._active + interval
  self._active = endActive
  -- Expire samples whose endpoints fell out of the sixty-second window,
  -- then insert, overwriting the oldest live sample only when the bounded
  -- ring itself is full.
  local cutoff = nowSeconds - WINDOW_60
  while self._size > 0 do
    if self._times[self._tail] > cutoff then
      break
    end
    retireSlot(self, self._tail)
    self._tail = self._tail + 1
    if self._tail > RING_CAPACITY then
      self._tail = 1
    end
    self._size = self._size - 1
  end
  if self._size == RING_CAPACITY then
    retireSlot(self, self._tail)
    self._tail = self._tail + 1
    if self._tail > RING_CAPACITY then
      self._tail = 1
    end
    self._size = self._size - 1
    self._shortWindow = true
  end
  local slot = self._head
  self._times[slot] = nowSeconds
  self._intervals[slot] = interval
  self._head = slot + 1
  if self._head > RING_CAPACITY then
    self._head = 1
  end
  self._size = self._size + 1
  self._sum60 = self._sum60 + interval
  self._count60 = self._count60 + 1
  self._hist[binForMs(interval * 1000)] = self._hist[binForMs(interval * 1000)] + 1
  local bucketNo = math.floor(endActive / GRAPH_BUCKET)
  local graphSlot = (bucketNo % GRAPH_BINS) + 1
  if self._graphNo[graphSlot] ~= bucketNo then
    self._graphNo[graphSlot] = bucketNo
    self._graphMax[graphSlot] = interval * 1000
  elseif interval * 1000 > self._graphMax[graphSlot] then
    self._graphMax[graphSlot] = interval * 1000
  end
end

-- Recomputes the published labels and graph segments at the label cadence.
-- Ring scans stay bounded (worst frame only in FULL); the histogram scan is
-- a fixed small bin count. Prepared strings and segments are reused until
-- the next refresh so eligible draws never format or allocate per frame.
local function refreshLabels(self)
  local newest = self._anchor
  local fps, avg, low, worstMs, lowOverflow = nil, nil, nil, nil, false
  if newest ~= nil and self._size > 0 then
    -- The current rate walks back over the last valid second only.
    local edge = newest - WINDOW_1
    local walked, sum = 0, 0
    local slot = self._head - 1
    if slot < 1 then
      slot = RING_CAPACITY
    end
    for _ = 1, self._size do
      if self._times[slot] <= edge then
        break
      end
      sum = sum + self._intervals[slot]
      walked = walked + 1
      slot = slot - 1
      if slot < 1 then
        slot = RING_CAPACITY
      end
    end
    if walked > 0 and sum > 0 then
      fps = walked / sum
    end
    if self._count60 > 0 and self._sum60 > 0 then
      avg = self._count60 / self._sum60
    end
    -- A retained window shorter than a full minute after a capacity
    -- overwrite carries its marker until full coverage returns.
    local oldest = self._times[self._tail]
    if newest - oldest >= WINDOW_60 then
      self._shortWindow = false
    end
    if self._count60 >= P99_WARMUP then
      local rank = math.ceil(0.99 * self._count60)
      local seen = 0
      local upper = nil
      for bin = 1, HIST_OVERFLOW do
        seen = seen + self._hist[bin]
        if seen >= rank then
          upper = binUpperMs(bin)
          lowOverflow = bin == HIST_OVERFLOW
          break
        end
      end
      if upper ~= nil and upper ~= math.huge and upper > 0 then
        low = 1000 / upper
      end
    end
    if self._mode == "full" then
      local peak = 0
      local scan = self._tail
      for _ = 1, self._size do
        if self._intervals[scan] > peak then
          peak = self._intervals[scan]
        end
        scan = scan + 1
        if scan > RING_CAPACITY then
          scan = 1
        end
      end
      if peak > 0 then
        worstMs = peak * 1000
      end
    end
  end
  self._fps = fps
  self._avg = avg
  self._low = low
  self._lowOverflow = lowOverflow
  self._worstMs = worstMs
  local star = self._shortWindow and "*" or ""
  local lowText
  if lowOverflow then
    lowText = "<0.1"
  else
    lowText = formatRate(low)
  end
  local wide = "FPS " .. formatRate(fps) .. "  AVG 60s" .. star .. " " .. formatRate(avg) .. "  1% LOW 60s " .. lowText
  local narrow1 = "FPS " .. formatRate(fps) .. "  AVG 60s" .. star .. " " .. formatRate(avg)
  local narrow2 = "1% LOW 60s " .. lowText .. "  30s"
  if self._mode == "full" then
    wide = wide .. "  worst " .. formatMs(worstMs)
    narrow2 = narrow2 .. "  worst " .. formatMs(worstMs)
  else
    wide = wide .. "  30s"
  end
  self._lineWide = wide
  self._lineNarrow1 = narrow1
  self._lineNarrow2 = narrow2
  for index = #self._segments, 1, -1 do
    self._segments[index] = nil
  end
  if newest ~= nil and self._size > 0 then
    local currentBucket = math.floor(self._active / GRAPH_BUCKET)
    local run = nil
    for offset = GRAPH_BINS - 1, 0, -1 do
      local bucketNo = currentBucket - offset
      local graphSlot = (bucketNo % GRAPH_BINS) + 1
      local peak = nil
      if self._graphNo[graphSlot] == bucketNo then
        peak = self._graphMax[graphSlot]
      end
      if peak == nil then
        run = nil
      else
        local slow = peak > 33.3
        if run == nil or run.slow ~= slow then
          run = { slow = slow, points = {} }
          self._segments[#self._segments + 1] = run
        end
        local points = run.points
        points[#points + 1] = offset
        points[#points + 1] = peak
      end
    end
  end
  self._haveLabels = true
  self._labelActive = self._active
  -- Fresh segments carry no pixel batch yet; force the geometry rebuild.
  self._flatLabel = nil
end

---@param rect { x: number, y: number, width: number, height: number } host safe rectangle in host units
---@return boolean
local function validRect(rect)
  return type(rect) == "table"
    and finite(rect.x)
    and finite(rect.y)
    and finite(rect.width)
    and rect.width > 0
    and finite(rect.height)
    and rect.height > 0
end

local GUIDE_BUDGETS_MS = { 16.7, 33.3 }

---@param offset integer buckets from the newest edge
---@param peakMs number bucket peak frame time in milliseconds
---@param graphLeft number
---@param graphWidth number
---@param graphTop number
---@param graphHeight number
---@return number x
---@return number y
local function plotPoint(offset, peakMs, graphLeft, graphWidth, graphTop, graphHeight)
  local fraction = (GRAPH_BINS - 1 - offset) / (GRAPH_BINS - 1)
  local x = graphLeft + fraction * graphWidth
  local clamped = peakMs
  if clamped > GRAPH_MAX_MS then
    clamped = GRAPH_MAX_MS
  end
  return x, graphTop + graphHeight - (clamped / GRAPH_MAX_MS) * graphHeight
end

-- Rebuilds the cached pixel polylines only when the labels refreshed or
-- the published geometry moved: eligible draws render the cached batch
-- without formatting strings or allocating coordinate tables per frame.
---@param graphLeft number
---@param graphWidth number
---@param graphTop number
---@param graphHeight number
local function rebuildFlats(self, graphLeft, graphWidth, graphTop, graphHeight)
  for index = #self._segments, 1, -1 do
    local run = self._segments[index]
    local flat = run.flat
    if flat == nil then
      flat = {}
      run.flat = flat
    else
      for point = #flat, 1, -1 do
        flat[point] = nil
      end
    end
    for point = 1, #run.points, 2 do
      local x, y = plotPoint(run.points[point], run.points[point + 1], graphLeft, graphWidth, graphTop, graphHeight)
      flat[#flat + 1] = x
      flat[#flat + 1] = y
    end
  end
end

-- Draws the strip last on the host composition: one readable row at wide
-- sizes, a compact two-line wrap on narrow screens, always confined to the
-- published safe rectangle with the host graphics state restored even on
-- error. Never clears or presents the framebuffer and never claims input.
---@param graphics love.graphics host graphics namespace
---@param safeRect { x: number, y: number, width: number, height: number } published host safe rectangle in host units
---@param pixelRatio number host pixel ratio, presently informational
function PerformanceOverlay:draw(graphics, safeRect, pixelRatio)
  if self._mode == "off" or self._released then
    return
  end
  if not validRect(safeRect) then
    return
  end
  if not self._haveLabels or (self._active - self._labelActive) >= LABEL_CADENCE - 1e-9 then
    refreshLabels(self)
  end
  local _ = pixelRatio
  local savedR, savedG, savedB, savedA = graphics.getColor()
  local savedBlend, savedBlendAlpha = graphics.getBlendMode()
  local savedShader = graphics.getShader()
  local savedFont = graphics.getFont()
  local savedSx, savedSy, savedSw, savedSh = graphics.getScissor()
  graphics.push("all")
  local ok, err = pcall(function()
    graphics.origin()
    graphics.setScissor(safeRect.x, safeRect.y, safeRect.width, safeRect.height)
    graphics.setBlendMode("alpha")
    local wide = safeRect.width >= WIDE_BREAKPOINT
    local height = wide and WIDE_HEIGHT or NARROW_HEIGHT
    graphics.setColor(0, 0, 0, 0.72)
    graphics.rectangle("fill", safeRect.x, safeRect.y, safeRect.width, height)
    if self._font == nil then
      self._font = graphics.newFont(FONT_SIZE)
    end
    graphics.setFont(self._font)
    graphics.setColor(1, 1, 1, 1)
    if wide then
      graphics.print(self._lineWide, safeRect.x + 6, safeRect.y + 4)
    else
      graphics.print(self._lineNarrow1, safeRect.x + 6, safeRect.y + 3)
      graphics.print(self._lineNarrow2, safeRect.x + 6, safeRect.y + 17)
    end
    -- Peak-preserving graph under the labels: filled buckets draw their
    -- maximum frame time on a fixed 0..50 ms scale with guide lines at the
    -- common frame budgets; slow buckets mark in amber, the rest neutral.
    local graphTop = safeRect.y + (wide and 19 or 38)
    local graphHeight = wide and 12 or 14
    local graphLeft = safeRect.x + 4
    local graphWidth = safeRect.width - 8
    if graphWidth > 0 and graphHeight > 0 then
      graphics.setColor(0.6, 0.6, 0.6, 0.8)
      for guide = 1, #GUIDE_BUDGETS_MS do
        local _, gy = plotPoint(0, GUIDE_BUDGETS_MS[guide], graphLeft, graphWidth, graphTop, graphHeight)
        graphics.line(graphLeft, gy, graphLeft + graphWidth, gy)
      end
      if
        self._flatLabel ~= self._labelActive
        or self._flatLeft ~= graphLeft
        or self._flatWidth ~= graphWidth
        or self._flatTop ~= graphTop
        or self._flatHeight ~= graphHeight
      then
        rebuildFlats(self, graphLeft, graphWidth, graphTop, graphHeight)
        self._flatLabel = self._labelActive
        self._flatLeft = graphLeft
        self._flatWidth = graphWidth
        self._flatTop = graphTop
        self._flatHeight = graphHeight
      end
      for _, run in ipairs(self._segments) do
        if run.slow then
          graphics.setColor(1, 0.65, 0.15, 1)
        else
          graphics.setColor(0.35, 1, 0.45, 1)
        end
        local flat = run.flat
        if flat ~= nil then
          if #flat == 2 then
            graphics.line(flat[1], flat[2], flat[1] + 1, flat[2])
          elseif #flat > 2 then
            graphics.line(flat)
          end
        end
      end
    end
  end)
  graphics.pop()
  graphics.setColor(savedR, savedG, savedB, savedA)
  graphics.setBlendMode(savedBlend, savedBlendAlpha)
  if savedShader ~= nil then
    graphics.setShader(savedShader)
  else
    graphics.setShader()
  end
  graphics.setFont(savedFont)
  if savedSx == nil then
    graphics.setScissor()
  else
    graphics.setScissor(savedSx, savedSy, savedSw, savedSh)
  end
  if not ok then
    error(err, 0)
  end
end

-- Releases the owned font and drops the histories. Idempotent: safe to call
-- on teardown paths that may run after an earlier release.
function PerformanceOverlay:release()
  if self._released then
    return
  end
  self._released = true
  releaseFont(self)
  dropHistory(self)
  self._times = nil
  self._intervals = nil
  self._hist = nil
  self._graphMax = nil
  self._graphNo = nil
end

return PerformanceOverlay
