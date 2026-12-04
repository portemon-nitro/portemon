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
---@field _lineWide PerformanceOverlay.ColoredRow cached wide header row (colored label runs)
---@field _lineWide2 PerformanceOverlay.ColoredRow? cached wide second header row, FULL only
---@field _lineNarrow1 PerformanceOverlay.ColoredRow cached narrow first row (colored label runs)
---@field _lineNarrow2 PerformanceOverlay.ColoredRow cached narrow second row
---@field _lineNarrow3 PerformanceOverlay.ColoredRow? cached narrow third row, FULL only
---@field _segments { slow: boolean, points: number[], flat: number[]? }[] uniform-color graph runs
---@field _flatLabel number? active time the cached batch was built for
---@field _flatLeft number cached batch graph left
---@field _flatWidth number cached batch graph width
---@field _flatTop number cached batch graph top
---@field _flatHeight number cached batch graph height
---@field _workerVersion integer worker observation generation, rebuilt with the cached batch
---@field _flatWorkerVersion integer worker generation the cached batch was built for
---@field _pools table<string, PerformanceOverlay.Pool> bounded compiler/preparation observation by owner
---@field _memHeap number? sampled main Lua heap in MiB
---@field _memTextures number? sampled estimated texture memory in MiB
---@field _memActive number? active time of the latest memory sample, nil until the first strip primes it
---@field _p99ms number? nearest-rank 99th percentile frame time in milliseconds
---@field _fullWide PerformanceOverlay.ColoredRow[] cached FULL worker/resource rows for wide layouts
---@field _fullNarrow PerformanceOverlay.ColoredRow[] cached FULL worker/resource rows for narrow layouts
---@field _fullHeightWide number cached FULL strip height for wide layouts
---@field _fullHeightNarrow number cached FULL strip height for narrow layouts
---@field _barCompiler { cells: integer, filled: integer } cached compiler slot-bar shape
---@field _barPreparation { cells: integer, filled: integer } cached preparation slot-bar shape
---@field _assetSlots table<integer, PerformanceOverlay.AssetSlot>? sparse per-interval gate/work facts keyed by ring slot, FULL only
---@field _prevGateCode integer previously observed gate category code, 0 when unblocked
---@field _prevGateLabel string? previously observed gate static context
---@field _frameSlot integer? ring slot of the interval the last sampleFrame call stored
---@field _frameAdvanced boolean whether the last sampleFrame call stored an interval
---@field _gateBits integer[]? per-graph-bucket observed category bitmask, FULL only
---@field _workBits boolean[]? per-graph-bucket measured-work presence, FULL only
---@field _assetSeen boolean whether valid measured work was ever collected since the last clear
---@field _waitHeadline PerformanceOverlay.ColoredRow cached FULL observed-wait headline
---@field _waitCurrent PerformanceOverlay.ColoredRow cached FULL current/last gate line
---@field _waitPrep PerformanceOverlay.ColoredRow cached FULL measured preparation-work line
---@field _waitReal PerformanceOverlay.ColoredRow cached FULL measured realization-work line

local PerformanceOverlay = {}
PerformanceOverlay.__index = PerformanceOverlay

---@class PerformanceOverlay.AssetSlot
---@field cat integer gate category code: 0 none, 1 compilation, 2 preparation, 3 assets
---@field label string? static context of the observed gate
---@field prepSeconds number measured preparation wall time in this interval
---@field prepCount integer measured preparation scope count in this interval
---@field prepMax number slowest measured preparation scope in this interval
---@field realSeconds number measured realization wall time in this interval
---@field realCount integer measured realization scope count in this interval
---@field realMax number slowest measured realization scope in this interval

---@class PerformanceOverlay.Pool
---@field samples { now: number, busy: number, limit: number, completed: number, failed: number }[] bounded oldest-first receipt history
---@field current table<string, unknown>? latest valid snapshot copy for display
---@field lastNow number? host time of the latest valid receipt
---@field lastActive number active time of the latest valid receipt
---@field missing boolean latest receipt unavailable

---@alias PerformanceOverlay.ColoredRow (number[]|string)[] LÖVE colored-text sequence of alternating RGBA colors and text runs

-- Bounded worker observation: samples cover a full minute at the 4 Hz
-- sampling pace with headroom.
local WORKER_SIXTY_SECONDS = 244
-- A receipt gap longer than one second re-anchors the rate history: the
-- observation is absent, not held constant.
local WORKER_STALE_SECONDS = 1
-- Current occupancy needs at least one second of covered samples before it
-- reports a percentage; shorter windows stay a warmup marker.
local WORKER_WARMUP_SECONDS = 1
-- At most twelve drawn slot cells per pool: the count stays exact in text
-- while the bar aggregates boundedly however large the budget grows.
local SLOT_BAR_CELLS = 12
-- Foreground gate category codes and the locked static label vocabulary.
-- App and the overlay never print raw job keys, paths, or messages.
local GATE_NONE = 0
local GATE_COMPILATION = 1
local GATE_PREPARATION = 2
local GATE_ASSETS = 3
local GATE_CODES = { compilation = GATE_COMPILATION, preparation = GATE_PREPARATION, assets = GATE_ASSETS }
local GATE_LABELS = {
  ["Opening scenes"] = true,
  ["New Game"] = true,
  ["Field entry"] = true,
  ["Field warp"] = true,
  ["Field visuals"] = true,
  ["Starter"] = true,
  ["Battle scene"] = true,
}
local GATE_NAMES = { [GATE_COMPILATION] = "compilation", [GATE_PREPARATION] = "preparation", [GATE_ASSETS] = "assets" }
-- Timeline marker colors: amber compilation, cyan preparation, neutral gray
-- assets, violet measured main-thread work.
local MARK_COMPILATION = { 1, 0.65, 0.15, 1 }
local MARK_PREPARATION = { 0.3, 0.9, 0.9, 1 }
local MARK_ASSETS = { 0.7, 0.7, 0.7, 1 }
local MARK_WORK = { 0.75, 0.45, 1, 1 }
-- Memory labels resample at most once per active second.
local MEMORY_CADENCE = 1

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
-- Host text metrics: a larger face with a generous row rhythm so labels
-- scan at a glance and the graph box has room to breathe. Strip heights
-- grow from a top pad plus one row per printed line plus a bottom pad.
local FONT_SIZE = 14
local ROW_ADVANCE = 19
local TOP_PAD = 6
local BOTTOM_PAD = 6
local WIDE_BREAKPOINT = 480
local WIDE_HEIGHT = TOP_PAD + ROW_ADVANCE + BOTTOM_PAD
local NARROW_HEIGHT = TOP_PAD + 2 * ROW_ADVANCE + BOTTOM_PAD
-- The frametime graph floats right of the header rows instead of spanning
-- the strip below the labels: a fixed box that reads at a glance while
-- leaving the pacing groups room to breathe. FULL spans two header rows
-- on wide layouts; every other layout spans the single first row.
local GRAPH_WIDTH_WIDE = 170
local GRAPH_WIDTH_NARROW = 90
local GRAPH_HEIGHT_ONE_ROW = ROW_ADVANCE + 2
local GRAPH_HEIGHT_TWO_ROWS = 2 * ROW_ADVANCE + 2
-- Row styling: cool blue row names anchor each row, dim gray metric names
-- recede, bright values pop. A metric name and its value always travel as
-- one cell, so the eye lands on numbers first.
local C_TITLE = { 0.55, 0.85, 1, 1 }
local C_LABEL = { 0.64, 0.67, 0.72, 1 }
local C_VALUE = { 1, 1, 1, 1 }
-- Row-leading names share one value column: every name pads to the widest
-- sibling so first values stack vertically across rows.
local ROW_TITLES = {
  "Compiler",
  "Prep",
  "Memory",
  "Loading stalls",
  "Now:",
  "Last:",
  "Main-thread prep",
  "Apply",
  "Busy",
}
local TITLE_COLS = 0
for _, name in ipairs(ROW_TITLES) do
  if #name > TITLE_COLS then
    TITLE_COLS = #name
  end
end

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
    _lineWide = {},
    _lineWide2 = nil,
    _lineNarrow1 = {},
    _lineNarrow2 = {},
    _lineNarrow3 = nil,
    _segments = {},
    _flatLabel = nil,
    _flatLeft = 0,
    _flatWidth = 0,
    _flatTop = 0,
    _flatHeight = 0,
    _workerVersion = 0,
    _flatWorkerVersion = -1,
    _pools = {
      compiler = { samples = {}, current = nil, lastNow = nil, lastActive = 0, missing = true },
      preparation = { samples = {}, current = nil, lastNow = nil, lastActive = 0, missing = true },
    },
    _memHeap = nil,
    _memTextures = nil,
    _memActive = nil,
    _p99ms = nil,
    _fullWide = {},
    _fullNarrow = {},
    _fullHeightWide = WIDE_HEIGHT,
    _fullHeightNarrow = NARROW_HEIGHT,
    _barCompiler = { cells = 0, filled = 0 },
    _barPreparation = { cells = 0, filled = 0 },
    _assetSlots = nil,
    _prevGateCode = GATE_NONE,
    _prevGateLabel = nil,
    _frameSlot = nil,
    _frameAdvanced = false,
    _gateBits = nil,
    _workBits = nil,
    _assetSeen = false,
    _waitHeadline = {},
    _waitCurrent = {},
    _waitPrep = {},
    _waitReal = {},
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
  self._lineWide = {}
  self._lineWide2 = nil
  self._lineNarrow1 = {}
  self._lineNarrow2 = {}
  self._lineNarrow3 = nil
  for index = #self._segments, 1, -1 do
    self._segments[index] = nil
  end
end

---@param pool PerformanceOverlay.Pool
local function clearPool(pool)
  for index = #pool.samples, 1, -1 do
    pool.samples[index] = nil
  end
  pool.current = nil
  pool.lastNow = nil
  pool.lastActive = 0
  pool.missing = true
end

-- Drops worker/resource observation without touching frame history: exit
-- FULL, suspension, and identity turnover all re-anchor rate history.
---@param self PerformanceOverlay
local function clearWorkerState(self)
  clearPool(self._pools.compiler)
  clearPool(self._pools.preparation)
  self._memHeap = nil
  self._memTextures = nil
  self._memActive = nil
  self._p99ms = nil
  for index = #self._fullWide, 1, -1 do
    self._fullWide[index] = nil
  end
  for index = #self._fullNarrow, 1, -1 do
    self._fullNarrow[index] = nil
  end
  self._fullHeightWide = WIDE_HEIGHT
  self._fullHeightNarrow = NARROW_HEIGHT
  self._barCompiler = { cells = 0, filled = 0 }
  self._barPreparation = { cells = 0, filled = 0 }
  self._workerVersion = self._workerVersion + 1
  self._haveLabels = false
end

-- Allocates the FULL-only observed gate/work facts: the sparse slot map
-- plus per-graph-bucket category and work presence.
---@param self PerformanceOverlay
local function allocateAssetState(self)
  if self._assetSlots == nil then
    self._assetSlots = {}
  end
  if self._gateBits == nil then
    local bits = {}
    for index = 1, GRAPH_BINS do
      bits[index] = 0
    end
    self._gateBits = bits
  end
  if self._workBits == nil then
    local marks = {}
    for index = 1, GRAPH_BINS do
      marks[index] = false
    end
    self._workBits = marks
  end
end

-- Drops observed gate/work facts and anchors without touching frame
-- history, worker observation, or allocations: suspension, selection, and
-- queue turnover all retire the previous episode while C01 frames survive.
---@param self PerformanceOverlay
local function clearAssetContents(self)
  if self._assetSlots ~= nil then
    for slot in pairs(self._assetSlots) do
      self._assetSlots[slot] = nil
    end
  end
  if self._gateBits ~= nil then
    for index = 1, GRAPH_BINS do
      self._gateBits[index] = 0
    end
  end
  if self._workBits ~= nil then
    for index = 1, GRAPH_BINS do
      self._workBits[index] = false
    end
  end
  self._prevGateCode = GATE_NONE
  self._prevGateLabel = nil
  self._frameSlot = nil
  self._frameAdvanced = false
  self._assetSeen = false
  self._waitHeadline = {}
  self._waitCurrent = {}
  self._waitPrep = {}
  self._waitReal = {}
  self._haveLabels = false
end

-- Releases FULL-only observed gate/work facts entirely: leaving the full
-- preset carries no episode into the simpler presets.
---@param self PerformanceOverlay
local function releaseAssetState(self)
  clearAssetContents(self)
  self._assetSlots = nil
  self._gateBits = nil
  self._workBits = nil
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
    clearWorkerState(self)
    releaseAssetState(self)
    self._times = nil
    self._intervals = nil
    self._hist = nil
    self._graphMax = nil
    self._graphNo = nil
    return
  end
  local wasOff = self._mode == "off"
  local wasFull = self._mode == "full"
  self._mode = mode
  allocateBuffers(self)
  if mode == "full" then
    allocateAssetState(self)
  end
  if mode ~= "full" and wasFull then
    -- Leaving FULL drops worker/resource and observed gate/work histories
    -- while the shared frame history survives for the simpler preset.
    clearWorkerState(self)
    releaseAssetState(self)
  end
  if wasOff then
    dropHistory(self)
  else
    -- Enabled presets share one frame history; only the prepared labels
    -- retire so the next draw republishes for the new preset.
    self._haveLabels = false
  end
end

-- Marks a host discontinuity: the covered time never feeds the frame
-- statistics, the next eligible sample only reanchors, and worker rate
-- history restarts instead of blending suspended time into active rates.
function PerformanceOverlay:suspend()
  self._suspended = true
  clearPool(self._pools.compiler)
  clearPool(self._pools.preparation)
  clearAssetContents(self)
  self._workerVersion = self._workerVersion + 1
  self._haveLabels = false
end

-- Clears observed gate/work histories and the pending gate anchor without
-- touching frame history or worker observation: selection or queue turnover
-- retires the previous episode without manufacturing a frame discontinuity.
function PerformanceOverlay:clearAssetObservations()
  if self._released then
    return
  end
  clearAssetContents(self)
end

---@param slot integer ring slot being retired
local function retireSlot(self, slot)
  local interval = self._intervals[slot]
  self._sum60 = self._sum60 - interval
  self._count60 = self._count60 - 1
  local bin = binForMs(interval * 1000)
  self._hist[bin] = self._hist[bin] - 1
  if self._assetSlots ~= nil then
    self._assetSlots[slot] = nil
  end
end

-- Adds one gate category bit to a graph-bucket mask without native
-- bitwise operators: categories use distinct powers of two.
---@param bits integer current mask
---@param bit integer category bit
---@return integer updated mask
local function markGateBit(bits, bit)
  if bits % (bit * 2) < bit then
    return bits + bit
  end
  return bits
end

---@param nowSeconds number monotonic host time in seconds
function PerformanceOverlay:sampleFrame(nowSeconds)
  if self._mode == "off" or self._released then
    return
  end
  if not finite(nowSeconds) or nowSeconds <= 0 then
    self._anchor = nil
    self._frameSlot = nil
    self._frameAdvanced = false
    return
  end
  local anchor = self._anchor
  if self._suspended or anchor == nil then
    self._anchor = nowSeconds
    self._suspended = false
    self._frameSlot = nil
    self._frameAdvanced = false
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
  if self._assetSlots ~= nil then
    self._assetSlots[slot] = nil
  end
  self._frameSlot = slot
  self._frameAdvanced = true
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
    if self._gateBits ~= nil then
      self._gateBits[graphSlot] = 0
      self._workBits[graphSlot] = false
    end
  elseif interval * 1000 > self._graphMax[graphSlot] then
    self._graphMax[graphSlot] = interval * 1000
  end
  -- The just-ended interval belongs to the previously observed gate
  -- (left-endpoint hold); its bucket carries the category mark.
  if self._gateBits ~= nil and self._prevGateCode ~= GATE_NONE then
    local bit = self._prevGateCode == GATE_ASSETS and 4 or self._prevGateCode
    self._gateBits[graphSlot] = markGateBit(self._gateBits[graphSlot], bit)
  end
end

-- Copies one owner snapshot into immutable display state: later caller
-- mutation never rewrites received telemetry.
---@param snapshot table<string, unknown>
---@return table<string, unknown>
local function copyWorkerSnapshot(snapshot)
  local copy = {}
  for _, field in ipairs({
    "busy",
    "limit",
    "workers",
    "requiredQueued",
    "backgroundQueued",
    "completed",
    "failed",
    "oldestRequiredSeconds",
    "pendingPublications",
    "readyPayloadBytes",
  }) do
    local value = snapshot[field]
    if type(value) == "number" then
      copy[field] = value
    end
  end
  copy.activeKinds = {}
  if type(snapshot.activeKinds) == "table" then
    for kind, count in pairs(snapshot.activeKinds) do
      if type(kind) == "string" and type(count) == "number" then
        copy.activeKinds[kind] = count
      end
    end
  end
  return copy
end

-- Formats one observed gate/work span: milliseconds below one second,
-- seconds at or above it. Nil stays an explicit unavailable marker.
---@param seconds number? span in seconds or nil
---@return string
local function formatWaitDuration(seconds)
  if seconds == nil then
    return "--"
  end
  local milliseconds = seconds * 1000
  if milliseconds >= 1000 then
    return string.format("%.1fs", milliseconds / 1000)
  end
  return string.format("%.1fms", milliseconds)
end

---@param snapshot unknown
---@return boolean well-formed owner snapshot
local function validWorkerSnapshot(snapshot)
  if type(snapshot) ~= "table" then
    return false
  end
  for _, field in ipairs({
    "busy",
    "limit",
    "workers",
    "requiredQueued",
    "backgroundQueued",
    "completed",
    "failed",
  }) do
    if type(snapshot[field]) ~= "number" then
      return false
    end
  end
  return type(snapshot.activeKinds) == "table"
end

---@param self PerformanceOverlay
---@param pool PerformanceOverlay.Pool
---@param snapshot table<string, unknown>?
---@param nowSeconds number host time of the receipt
local function absorbWorkerSnapshot(self, pool, snapshot, nowSeconds)
  if snapshot == nil or not validWorkerSnapshot(snapshot) then
    -- A missed receipt holds the last display: the service re-queries on a
    -- quarter-second pace while a fresh snapshot only spans one second, so
    -- a single gap is a query round-trip, not vanished work. Only a
    -- genuinely long gap re-anchors; pools that never reported stay
    -- unavailable instead of fabricating idle zero.
    if pool.current == nil then
      if pool.missing then
        return
      end
      pool.missing = true
      self._workerVersion = self._workerVersion + 1
      if pool.lastNow ~= nil and (nowSeconds - pool.lastNow) > WORKER_STALE_SECONDS then
        clearPool(pool)
      end
      return
    end
    if pool.lastNow ~= nil and (nowSeconds - pool.lastNow) > WORKER_STALE_SECONDS then
      clearPool(pool)
      self._workerVersion = self._workerVersion + 1
    end
    return
  end
  if pool.lastNow ~= nil and nowSeconds <= pool.lastNow then
    -- A repeated receipt at the same time keeps the paced rate instead of
    -- weighting a zero-length interval; out-of-order receipts never rewind.
    return
  end
  local copy = copyWorkerSnapshot(snapshot)
  if #pool.samples > 0 then
    local previous = pool.samples[#pool.samples]
    -- A counter reset re-anchors: a replacement identity never blends its
    -- rates into the retired history.
    if (copy.completed or 0) < previous.completed or (copy.failed or 0) < previous.failed then
      for index = #pool.samples, 1, -1 do
        pool.samples[index] = nil
      end
    end
  end
  pool.samples[#pool.samples + 1] = {
    now = nowSeconds,
    busy = copy.busy or 0,
    limit = copy.limit or 0,
    completed = copy.completed or 0,
    failed = copy.failed or 0,
  }
  while #pool.samples > WORKER_SIXTY_SECONDS do
    table.remove(pool.samples, 1)
  end
  pool.current = copy
  pool.lastNow = nowSeconds
  pool.lastActive = self._active
  pool.missing = false
  self._workerVersion = self._workerVersion + 1
end

-- Receives one bounded owner snapshot per pool at the host sampling pace.
-- Snapshots are immutable display input: the overlay copies bounded scalars,
-- keeps independent bounded histories per pool, and computes sampled
-- occupancy, throughput, and failure deltas on its own active-time axis.
-- A missed receipt holds the last display across the query round-trip;
-- only a long gap retires a pool to unavailable, never to idle zero.
-- Attaches one FULL frame's observed foreground gate and measured
-- main-thread work to the frame history, immediately after the same draw
-- entry's sampleFrame call. The just-ended interval is attributed to the
-- previously observed gate (left-endpoint hold) together with the
-- just-drained work; the new observation anchors the next interval. No
-- interval exists on first or resumed draws, and none is fabricated.
-- FULL only; ignored otherwise. Unknown work is nil, distinct from a
-- known zero.
---@param categoryOrNil string? "compilation"|"preparation"|"assets" or nil
---@param labelOrNil string? static context vocabulary or nil
---@param workOrNil table<string, number>? borrowed scalar work record or nil
function PerformanceOverlay:observeAssetFrame(categoryOrNil, labelOrNil, workOrNil)
  if self._released or self._mode ~= "full" then
    return
  end
  local code = GATE_NONE
  if categoryOrNil ~= nil then
    assert(GATE_CODES[categoryOrNil] ~= nil, "unknown asset gate category " .. tostring(categoryOrNil))
    assert(GATE_LABELS[labelOrNil] == true, "unknown asset gate context " .. tostring(labelOrNil))
    code = GATE_CODES[categoryOrNil]
  else
    assert(labelOrNil == nil, "an unblocked foreground gate carries no context")
  end
  if workOrNil ~= nil then
    assert(type(workOrNil) == "table", "measured asset work travels as a scalar record")
    for _, field in ipairs({
      "preparationSeconds",
      "preparationCount",
      "preparationMaxSeconds",
      "realizationSeconds",
      "realizationCount",
      "realizationMaxSeconds",
    }) do
      local value = workOrNil[field]
      assert(
        type(value) == "number" and value == value and value >= 0 and value < math.huge,
        "measured asset work carries finite non-negative " .. field
      )
    end
    assert(
      workOrNil.preparationCount % 1 == 0 and workOrNil.realizationCount % 1 == 0,
      "measured asset work counts whole scopes"
    )
    assert(
      workOrNil.preparationMaxSeconds <= workOrNil.preparationSeconds,
      "measured preparation maximum never exceeds its total"
    )
    assert(
      workOrNil.realizationMaxSeconds <= workOrNil.realizationSeconds,
      "measured realization maximum never exceeds its total"
    )
  end
  if self._frameAdvanced and self._assetSlots ~= nil and self._frameSlot ~= nil then
    local slot = self._frameSlot
    local previousCode = self._prevGateCode
    local hasWork = workOrNil ~= nil and (workOrNil.preparationCount > 0 or workOrNil.realizationCount > 0)
    if previousCode ~= GATE_NONE or hasWork then
      local entry = self._assetSlots[slot]
      if entry == nil then
        entry = {
          cat = GATE_NONE,
          label = nil,
          prepSeconds = 0,
          prepCount = 0,
          prepMax = 0,
          realSeconds = 0,
          realCount = 0,
          realMax = 0,
        }
        self._assetSlots[slot] = entry
      end
      entry.cat = previousCode
      entry.label = self._prevGateLabel
      if workOrNil ~= nil then
        entry.prepSeconds = workOrNil.preparationSeconds
        entry.prepCount = workOrNil.preparationCount
        entry.prepMax = workOrNil.preparationMaxSeconds
        entry.realSeconds = workOrNil.realizationSeconds
        entry.realCount = workOrNil.realizationCount
        entry.realMax = workOrNil.realizationMaxSeconds
        self._assetSeen = true
      end
    end
  end
  self._prevGateCode = code
  self._prevGateLabel = labelOrNil
  self._frameAdvanced = false
  if
    workOrNil ~= nil
    and (workOrNil.preparationCount > 0 or workOrNil.realizationCount > 0)
    and self._workBits ~= nil
    and self._graphNo ~= nil
  then
    local bucketNo = math.floor(self._active / GRAPH_BUCKET)
    local graphSlot = (bucketNo % GRAPH_BINS) + 1
    if self._graphNo[graphSlot] == bucketNo then
      self._workBits[graphSlot] = true
    end
  end
end

---@param compilerSnapshot table<string, unknown>? bounded compiler projection or nil
---@param preparationSnapshot table<string, unknown>? bounded preparation projection or nil
---@param nowSeconds number monotonic host time in seconds
function PerformanceOverlay:setWorkerSnapshots(compilerSnapshot, preparationSnapshot, nowSeconds)
  if self._released or self._mode ~= "full" then
    return
  end
  if not finite(nowSeconds) then
    return
  end
  absorbWorkerSnapshot(self, self._pools.compiler, compilerSnapshot, nowSeconds)
  absorbWorkerSnapshot(self, self._pools.preparation, preparationSnapshot, nowSeconds)
  self._haveLabels = false
end

---@param self PerformanceOverlay
---@param pool PerformanceOverlay.Pool
---@return boolean unavailable
local function poolUnavailable(self, pool)
  if pool.current == nil then
    return true
  end
  return (self._active - pool.lastActive) > WORKER_STALE_SECONDS
end

-- Sampled window math over one pool's bounded receipt history: covered
-- seconds weight piecewise-constant occupancy by sampled capacity
-- max(limit, busy), throughput paces successful deltas over covered time,
-- and failures delta over the sixty-second window. A budget that fell below
-- running occupancy can never report above 100%; a zero denominator reports
-- no percentage at all.
---@param samples { now: number, busy: number, limit: number, completed: number, failed: number }[]
---@param windowSeconds number
---@return number covered, number? busyPercent, number? jobsPerSecond
local function workerWindow(samples, windowSeconds)
  local count = #samples
  if count < 2 then
    return 0, nil, nil
  end
  local latest = samples[count].now
  local first = count
  while first > 1 and samples[first - 1].now > latest - windowSeconds do
    first = first - 1
  end
  if first >= count then
    return 0, nil, nil
  end
  local covered, busyNum, busyDen = 0, 0, 0
  for index = first + 1, count do
    local previous, current = samples[index - 1], samples[index]
    local dt = current.now - previous.now
    if dt > 0 then
      covered = covered + dt
      local capacity = previous.limit
      if previous.busy > capacity then
        capacity = previous.busy
      end
      if capacity > 0 then
        busyNum = busyNum + previous.busy * dt
        busyDen = busyDen + capacity * dt
      end
    end
  end
  if covered < WORKER_WARMUP_SECONDS then
    return covered, nil, nil
  end
  local percent = nil
  if busyDen > 0 then
    percent = (busyNum / busyDen) * 100
  end
  local rate = (samples[count].completed - samples[first].completed) / covered
  return covered, percent, rate
end

-- Recomputes the published labels and graph segments at the label cadence.
-- Ring scans stay bounded (worst frame only in FULL); the histogram scan is
-- a fixed small bin count. Prepared strings and segments are reused until
-- the next refresh so eligible draws never format or allocate per frame.
---@param mib number? mebibytes, nil when the measurement is unavailable
---@return string
local function formatMiB(mib)
  if mib == nil then
    return "--"
  end
  if mib < 100 then
    return string.format("%.1f", mib)
  end
  return string.format("%d", math.floor(mib + 0.5))
end

-- Appends one row-leading name padded to the shared value column, so
-- every row's first value starts at the same horizontal offset.
---@param row PerformanceOverlay.ColoredRow colored-text sequence under construction
---@param title string row-leading name from the shared title set
local function pushTitle(row, title)
  row[#row + 1] = C_TITLE
  row[#row + 1] = title .. string.rep(" ", TITLE_COLS - #title) .. "  "
end

-- Appends one dim metric name with breathing room before its bright value.
---@param row PerformanceOverlay.ColoredRow colored-text sequence under construction
---@param label string metric name
---@param value string metric value
local function pushCell(row, label, value)
  row[#row + 1] = C_LABEL
  row[#row + 1] = label .. "  "
  row[#row + 1] = C_VALUE
  row[#row + 1] = value
end

-- Appends the dim group separator between cells of one row.
---@param row PerformanceOverlay.ColoredRow colored-text sequence under construction
local function pushGap(row)
  row[#row + 1] = C_LABEL
  row[#row + 1] = "  |  "
end

-- Appends one bright value segment for values without a metric name.
---@param row PerformanceOverlay.ColoredRow colored-text sequence under construction
---@param value string
local function pushValue(row, value)
  row[#row + 1] = C_VALUE
  row[#row + 1] = value
end

-- Appends one dim label continuation segment.
---@param row PerformanceOverlay.ColoredRow colored-text sequence under construction
---@param text string
local function pushLabel(row, text)
  row[#row + 1] = C_LABEL
  row[#row + 1] = text
end

-- Top active kinds by sampled occupancy count, then name: at most three
-- display with a remainder count. Raw canonical kinds only, never paths or
-- installed identities.
---@param activeKinds table<string, number>
---@param extra string? trailing publication payload note, appended only when present
---@return PerformanceOverlay.ColoredRow? kinds row, nil when there is nothing to list
local function kindsLine(activeKinds, extra)
  local ordered = {}
  for kind, count in pairs(activeKinds) do
    if type(kind) == "string" and type(count) == "number" and count > 0 then
      ordered[#ordered + 1] = { kind = kind, count = count }
    end
  end
  if #ordered == 0 and (extra == nil or extra == "") then
    return nil
  end
  table.sort(ordered, function(first, second)
    if first.count ~= second.count then
      return first.count > second.count
    end
    return first.kind < second.kind
  end)
  local line = {}
  pushLabel(line, "  ")
  for index = 1, math.min(3, #ordered) do
    if index > 1 then
      pushLabel(line, ", ")
    end
    pushLabel(line, ordered[index].kind .. " ")
    pushValue(line, tostring(ordered[index].count))
  end
  if #ordered > 3 then
    pushLabel(line, " +" .. tostring(#ordered - 3) .. " more")
  end
  if extra ~= nil and extra ~= "" then
    pushGap(line)
    pushLabel(line, extra)
  end
  return line
end

---@param value number? measured seconds or milliseconds component
---@param unit string
---@return string
local function formatAged(value, unit)
  if value == nil or value ~= value then
    return "--"
  end
  return string.format("%.1f", value) .. unit
end

---@param title string row-leading name from the shared title set
---@param current { busy: number?, limit: number?, requiredQueued: number?, backgroundQueued: number?, oldestRequiredSeconds: number? } latest worker snapshot copy for display
---@param percent number? sampled busy percent over the ten-second window, nil without a covered window
---@param rate number? sampled completions per second over the ten-second window, nil without a covered window
---@param failDelta number? failed-outcome delta over the sixty-second window, nil without a covered window
---@param readyMib string? preformatted ready-payload mebibytes label, nil when the pool reports none
---@return PerformanceOverlay.ColoredRow head, PerformanceOverlay.ColoredRow detail colored-text sequences
local function poolLines(title, current, percent, rate, failDelta, readyMib)
  local head = {}
  pushTitle(head, title)
  pushValue(head, tostring(current.busy) .. "/" .. tostring(current.limit))
  pushLabel(head, " workers")
  pushGap(head)
  pushCell(head, "Q", tostring(current.requiredQueued) .. " now / " .. tostring(current.backgroundQueued) .. " later")
  local detail = {}
  pushTitle(detail, "Busy")
  if percent == nil then
    pushValue(detail, "--")
  else
    pushValue(detail, formatRate(percent) .. "% (10s)")
  end
  pushGap(detail)
  if rate == nil then
    pushCell(detail, "Done", "--/s")
  else
    pushCell(detail, "Done", formatRate(rate) .. "/s")
  end
  pushGap(detail)
  pushCell(detail, "Oldest wait", formatAged(current.oldestRequiredSeconds, "s"))
  pushGap(detail)
  if failDelta == nil then
    pushCell(detail, "Failed", "--")
  else
    pushCell(detail, "Failed", tostring(math.floor(failDelta + 0.5)))
  end
  if readyMib ~= nil then
    pushGap(detail)
    pushCell(detail, "Ready", readyMib)
  end
  return head, detail
end

-- Failed outcomes over the sixty-second window: the delta between the
-- newest and oldest in-window receipts, or nil without a covered window.
---@param samples { now: number, busy: number, limit: number, completed: number, failed: number }[]
---@return number? failDelta
local function failDeltaSixty(samples)
  local count = #samples
  if count < 2 then
    return nil
  end
  local latest = samples[count].now
  local first = count
  while first > 1 and samples[first - 1].now > latest - 60 do
    first = first - 1
  end
  if first >= count or (samples[count].now - samples[first].now) < WORKER_WARMUP_SECONDS then
    return nil
  end
  return samples[count].failed - samples[first].failed
end

-- Rebuilds the cached FULL worker/resource rows, slot-bar shapes, and
-- memory labels. Runs at the label cadence only; draws reuse the cache.
-- Samples portable host memory for the FULL strip at most once per active
-- second, driven by presentation rather than the label cache: the first
-- presented strip only primes the clock as already due, so the overlay never
-- attributes its own first-present setup to the game while the next strip
-- still takes the first sample promptly. A fresh sample retires the
-- prepared labels so the next refresh republishes them.
---@param self PerformanceOverlay
local function sampleWorkerMemory(self)
  if self._memActive == nil then
    self._memActive = self._active - MEMORY_CADENCE
    return
  end
  if (self._active - self._memActive) < MEMORY_CADENCE then
    return
  end
  self._memActive = self._active
  local heapOk, heapKb = pcall(collectgarbage, "count")
  if heapOk and type(heapKb) == "number" then
    self._memHeap = heapKb / 1024
  end
  local statOk, textureBytes = pcall(function()
    local host = rawget(_G, "love")
    local gfx = host ~= nil and host.graphics or nil
    if type(gfx) ~= "table" or type(gfx.getStats) ~= "function" then
      return nil
    end
    local stats = gfx.getStats()
    if type(stats) ~= "table" then
      return nil
    end
    return stats.texturememory
  end)
  if statOk and type(textureBytes) == "number" then
    self._memTextures = textureBytes / 1048576
  else
    self._memTextures = nil
  end
  self._haveLabels = false
end

-- Recomputes the FULL observed gate/work summary over the trailing sixty
-- seconds: contiguous blocked intervals form one episode regardless of
-- reason changes, gate spans clip to the window, per-category totals stay
-- separate, and measured work is independent of gate time. The bounded
-- scan covers only live ring samples at the label cadence.
---@param self PerformanceOverlay
local function refreshAssetLabels(self)
  local unavailable = {}
  pushTitle(unavailable, "Loading stalls")
  pushLabel(unavailable, "(60s) ")
  pushValue(unavailable, "--")
  if self._assetSlots == nil or self._anchor == nil or self._size <= 0 then
    self._waitHeadline = unavailable
    local idle = {}
    pushTitle(idle, "Now:")
    pushValue(idle, "--")
    self._waitCurrent = idle
    local prepIdle = {}
    pushTitle(prepIdle, "Main-thread prep")
    pushValue(prepIdle, "--")
    self._waitPrep = prepIdle
    local applyIdle = {}
    pushTitle(applyIdle, "Apply")
    pushValue(applyIdle, "--")
    self._waitReal = applyIdle
    return
  end
  local newest = self._anchor
  local cutoff = newest - WINDOW_60
  local runs = {}
  local open = nil
  local categories = { 0, 0, 0 }
  local prepSum, prepCalls, prepWorst = 0, 0, 0
  local realSum, realCalls, realWorst = 0, 0, 0
  local windowCats = {}
  local windowLabels = {}
  local slot = self._tail
  for _ = 1, self._size do
    local endTime = self._times[slot]
    local interval = self._intervals[slot]
    local span = endTime - math.max(endTime - interval, cutoff)
    local entry = self._assetSlots[slot]
    local gate = entry ~= nil and entry.cat or GATE_NONE
    if gate ~= GATE_NONE and span > 0 then
      if open == nil then
        open = { duration = 0, finish = endTime, cats = {}, labels = {} }
      end
      open.duration = open.duration + span
      open.finish = endTime
      open.cats[gate] = true
      windowCats[gate] = true
      if entry.label ~= nil then
        open.labels[entry.label] = true
        windowLabels[entry.label] = true
      end
      categories[gate] = categories[gate] + span
    elseif open ~= nil then
      runs[#runs + 1] = open
      open = nil
    end
    if entry ~= nil then
      prepSum = prepSum + entry.prepSeconds
      prepCalls = prepCalls + entry.prepCount
      if entry.prepMax > prepWorst then
        prepWorst = entry.prepMax
      end
      realSum = realSum + entry.realSeconds
      realCalls = realCalls + entry.realCount
      if entry.realMax > realWorst then
        realWorst = entry.realMax
      end
    end
    slot = slot + 1
    if slot > RING_CAPACITY then
      slot = 1
    end
  end
  if open ~= nil then
    runs[#runs + 1] = open
  end
  local count, union, longest = 0, 0, 0
  for _, run in ipairs(runs) do
    if run.duration > 0 then
      count = count + 1
      union = union + run.duration
      if run.duration > longest then
        longest = run.duration
      end
    end
  end
  if count == 0 then
    self._waitHeadline = unavailable
    local idle = {}
    pushTitle(idle, "Now:")
    pushValue(idle, "--")
    self._waitCurrent = idle
  else
    local parts = {}
    for code = GATE_COMPILATION, GATE_ASSETS do
      if categories[code] > 0 then
        parts[#parts + 1] = GATE_NAMES[code] .. " " .. formatWaitDuration(categories[code])
      end
    end
    local catCount, labelCount = 0, 0
    for _ in pairs(windowCats) do
      catCount = catCount + 1
    end
    for _ in pairs(windowLabels) do
      labelCount = labelCount + 1
    end
    local stalls = count == 1 and "1 stall" or tostring(count) .. " stalls"
    local headline = {}
    pushTitle(headline, "Loading stalls")
    pushLabel(headline, "(60s) ")
    pushValue(headline, formatWaitDuration(union))
    pushLabel(headline, " in " .. stalls .. ", longest ")
    pushValue(headline, formatWaitDuration(longest))
    pushLabel(
      headline,
      " (" .. ((catCount > 1 or labelCount > 1) and "mixed " or "") .. table.concat(parts, ", ") .. ")"
    )
    if self._active < WINDOW_60 then
      pushLabel(headline, "*")
    end
    self._waitHeadline = headline
    local last = runs[#runs]
    local runCats, onlyCat = 0, nil
    for cat in pairs(last.cats) do
      runCats = runCats + 1
      onlyCat = cat
    end
    local runLabels, onlyLabel = 0, nil
    for label in pairs(last.labels) do
      runLabels = runLabels + 1
      onlyLabel = label
    end
    local reason
    if runCats > 1 or runLabels > 1 then
      reason = "mixed"
    else
      reason = (onlyCat ~= nil and GATE_NAMES[onlyCat] or "assets") .. (onlyLabel ~= nil and " " .. onlyLabel or "")
    end
    local newestSlot = self._head - 1
    if newestSlot < 1 then
      newestSlot = RING_CAPACITY
    end
    local newestEntry = self._assetSlots[newestSlot]
    if newestEntry ~= nil and newestEntry.cat ~= GATE_NONE then
      local current = {}
      pushTitle(current, "Now:")
      pushValue(current, reason)
      pushGap(current)
      pushValue(current, formatWaitDuration(last.duration))
      self._waitCurrent = current
    else
      local lastLine = {}
      pushTitle(lastLine, "Last:")
      pushValue(lastLine, reason)
      pushGap(lastLine)
      pushValue(lastLine, formatWaitDuration(last.duration))
      pushGap(lastLine)
      pushValue(lastLine, formatWaitDuration(newest - last.finish) .. " ago")
      self._waitCurrent = lastLine
    end
  end
  if not self._assetSeen then
    local prepIdle = {}
    pushTitle(prepIdle, "Main-thread prep")
    pushValue(prepIdle, "--")
    self._waitPrep = prepIdle
    local applyIdle = {}
    pushTitle(applyIdle, "Apply")
    pushValue(applyIdle, "--")
    self._waitReal = applyIdle
  else
    local newestSlot = self._head - 1
    if newestSlot < 1 then
      newestSlot = RING_CAPACITY
    end
    local newestEntry = self._assetSlots[newestSlot]
    local latestPrep = "--"
    local latestReal = "--"
    if newestEntry ~= nil then
      if newestEntry.prepCount > 0 then
        latestPrep = formatWaitDuration(newestEntry.prepSeconds)
      end
      if newestEntry.realCount > 0 then
        latestReal = formatWaitDuration(newestEntry.realSeconds)
      end
    end
    local prep = {}
    pushTitle(prep, "Main-thread prep")
    pushCell(prep, "total", formatWaitDuration(prepSum))
    pushGap(prep)
    pushValue(prep, tostring(prepCalls))
    pushLabel(prep, prepCalls == 1 and " call" or " calls")
    pushGap(prep)
    pushCell(prep, "max", prepCalls > 0 and formatWaitDuration(prepWorst) or "--")
    pushGap(prep)
    pushCell(prep, "latest", latestPrep)
    self._waitPrep = prep
    local apply = {}
    pushTitle(apply, "Apply")
    pushCell(apply, "total", formatWaitDuration(realSum))
    pushGap(apply)
    pushValue(apply, tostring(realCalls))
    pushLabel(apply, realCalls == 1 and " call" or " calls")
    pushGap(apply)
    pushCell(apply, "max", realCalls > 0 and formatWaitDuration(realWorst) or "--")
    pushGap(apply)
    pushCell(apply, "latest", latestReal)
    self._waitReal = apply
  end
end

local function refreshWorkerLabels(self)
  local wide, narrow = {}, {}
  -- Observed waits follow the worker/resource facts: headline,
  -- current/last, then the two measured-work rows. They stay behind the
  -- pool rows so the long-lived pool labels keep their line priority.
  local waitWide = { self._waitHeadline, self._waitCurrent, self._waitPrep, self._waitReal }
  local waitNarrow = { self._waitHeadline, self._waitCurrent, self._waitPrep, self._waitReal }
  local function buildPool(title, pool, readyMib, kindsExtra)
    local stale = poolUnavailable(self, pool)
    local current = pool.current
    if stale or current == nil then
      local idle = {}
      pushTitle(idle, title)
      pushValue(idle, "--")
      wide[#wide + 1] = idle
      narrow[#narrow + 1] = idle
      return { cells = 0, filled = 0 }
    end
    local _, percent, rate = workerWindow(pool.samples, 10)
    local fail = failDeltaSixty(pool.samples)
    local head, detail = poolLines(title, current, percent, rate, fail, readyMib)
    local row = {}
    for _, part in ipairs(head) do
      row[#row + 1] = part
    end
    pushGap(row)
    for _, part in ipairs(detail) do
      row[#row + 1] = part
    end
    wide[#wide + 1] = row
    narrow[#narrow + 1] = head
    narrow[#narrow + 1] = detail
    local kinds = kindsLine(current.activeKinds or {}, kindsExtra)
    if kinds ~= nil then
      wide[#wide + 1] = kinds
      narrow[#narrow + 1] = kinds
    end
    local limit = current.limit or 0
    local cells = math.min(limit, SLOT_BAR_CELLS)
    local filled = 0
    if limit > 0 then
      filled = math.floor((current.busy or 0) / limit * cells + 0.5)
      if filled < 0 then
        filled = 0
      elseif filled > cells then
        filled = cells
      end
    end
    return { cells = cells, filled = filled }
  end
  local compiler = self._pools.compiler
  local preparation = self._pools.preparation
  local compilerCurrent = compiler.current
  local compilerExtra = ""
  if compilerCurrent ~= nil and type(compilerCurrent.pendingPublications) == "number" then
    if compilerCurrent.pendingPublications > 0 then
      compilerExtra = "pub " .. tostring(compilerCurrent.pendingPublications)
    end
  end
  self._barCompiler = buildPool("Compiler", compiler, nil, compilerExtra)
  local preparationCurrent = preparation.current
  local readyMib = nil
  if preparationCurrent ~= nil and type(preparationCurrent.readyPayloadBytes) == "number" then
    readyMib = formatMiB(preparationCurrent.readyPayloadBytes / 1048576) .. " MiB"
  end
  self._barPreparation = buildPool("Prep", preparation, readyMib, "")
  local memory = {}
  pushTitle(memory, "Memory")
  pushCell(memory, "Lua heap", formatMiB(self._memHeap) .. " MiB")
  pushGap(memory)
  pushCell(memory, "Textures", formatMiB(self._memTextures) .. " MiB")
  wide[#wide + 1] = memory
  narrow[#narrow + 1] = memory
  for _, row in ipairs(waitWide) do
    wide[#wide + 1] = row
  end
  for _, row in ipairs(waitNarrow) do
    narrow[#narrow + 1] = row
  end
  self._fullWide = wide
  self._fullNarrow = narrow
  local barRows = 0
  if self._barCompiler.cells > 0 then
    barRows = barRows + 1
  end
  if self._barPreparation.cells > 0 then
    barRows = barRows + 1
  end
  -- Strip heights grow from the fixed presets by one row per cached FULL
  -- body row plus one extra header row, plus one compact slot-bar row per
  -- pool with sampled bars.
  self._fullHeightWide = WIDE_HEIGHT + ROW_ADVANCE + #wide * ROW_ADVANCE + barRows * 8
  self._fullHeightNarrow = NARROW_HEIGHT + ROW_ADVANCE + #narrow * ROW_ADVANCE + barRows * 8
end

local function refreshLabels(self)
  local newest = self._anchor
  self._p99ms = nil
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
      if upper ~= nil and upper ~= math.huge then
        self._p99ms = upper
        if upper > 0 then
          low = 1000 / upper
        end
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
  local wide1 = {}
  pushCell(wide1, "FPS", formatRate(fps))
  pushGap(wide1)
  pushCell(wide1, "AVG 60s" .. star, formatRate(avg))
  pushGap(wide1)
  pushCell(wide1, "1% LOW 60s", lowText)
  self._lineWide = wide1
  local narrow1 = {}
  pushCell(narrow1, "FPS", formatRate(fps))
  pushGap(narrow1)
  pushCell(narrow1, "AVG 60s" .. star, formatRate(avg))
  self._lineNarrow1 = narrow1
  local narrow2 = {}
  pushCell(narrow2, "1% LOW 60s", lowText)
  self._lineNarrow2 = narrow2
  if self._mode == "full" then
    local wide2 = {}
    pushCell(wide2, "P99", formatMs(self._p99ms))
    pushGap(wide2)
    pushCell(wide2, "worst", formatMs(worstMs))
    self._lineWide2 = wide2
    local narrow3 = {}
    pushCell(narrow3, "P99", formatMs(self._p99ms))
    pushGap(narrow3)
    pushCell(narrow3, "worst", formatMs(worstMs))
    self._lineNarrow3 = narrow3
  else
    self._lineWide2 = nil
    self._lineNarrow3 = nil
  end
  if self._mode == "full" then
    refreshAssetLabels(self)
    refreshWorkerLabels(self)
  end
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

-- Draws the strip last on the host composition: a roomy header row at wide
-- sizes, a compact two-line wrap on narrow screens, a second header row in
-- the full preset, the frametime graph floating right of the headers, and
-- the full worker/resource rows beneath, always confined to the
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
  if self._mode == "full" then
    sampleWorkerMemory(self)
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
    local full = self._mode == "full"
    if full then
      height = wide and self._fullHeightWide or self._fullHeightNarrow
    end
    graphics.setColor(0, 0, 0, 0.72)
    graphics.rectangle("fill", safeRect.x, safeRect.y, safeRect.width, height)
    if self._font == nil then
      self._font = graphics.newFont(FONT_SIZE)
    end
    graphics.setFont(self._font)
    graphics.setColor(1, 1, 1, 1)
    local textBottom
    if wide then
      graphics.print(self._lineWide, safeRect.x + 6, safeRect.y + TOP_PAD)
      if full then
        graphics.print(self._lineWide2, safeRect.x + 6, safeRect.y + TOP_PAD + ROW_ADVANCE)
        textBottom = safeRect.y + TOP_PAD + 2 * ROW_ADVANCE
      else
        textBottom = safeRect.y + TOP_PAD + ROW_ADVANCE
      end
    else
      graphics.print(self._lineNarrow1, safeRect.x + 6, safeRect.y + TOP_PAD)
      graphics.print(self._lineNarrow2, safeRect.x + 6, safeRect.y + TOP_PAD + ROW_ADVANCE)
      if full then
        graphics.print(self._lineNarrow3, safeRect.x + 6, safeRect.y + TOP_PAD + 2 * ROW_ADVANCE)
        textBottom = safeRect.y + TOP_PAD + 3 * ROW_ADVANCE
      else
        textBottom = safeRect.y + TOP_PAD + 2 * ROW_ADVANCE
      end
    end
    if full then
      -- FULL appends bounded worker/resource rows under the shared frame
      -- strip: occupancy, queue urgency, sampled utilization, throughput,
      -- oldest wait, failures, held payload, and labeled memory. Missing or
      -- stale pools render as unavailable, never as idle zero.
      local rows = wide and self._fullWide or self._fullNarrow
      local cursor = textBottom
      for _, row in ipairs(rows) do
        graphics.print(row, safeRect.x + 6, cursor)
        cursor = cursor + ROW_ADVANCE
      end
      local barCursor = cursor
      local function drawSlotBar(bar)
        if bar.cells <= 0 then
          return
        end
        local span = safeRect.width - 12
        local cellWidth = span / SLOT_BAR_CELLS
        for cell = 1, bar.cells do
          if cell <= bar.filled then
            graphics.setColor(0.35, 1, 0.45, 1)
          else
            graphics.setColor(0.25, 0.25, 0.25, 1)
          end
          graphics.rectangle("fill", safeRect.x + 6 + (cell - 1) * cellWidth, barCursor, math.max(1, cellWidth - 1), 6)
        end
        graphics.setColor(1, 1, 1, 1)
        barCursor = barCursor + 8
      end
      drawSlotBar(self._barCompiler)
      drawSlotBar(self._barPreparation)
      textBottom = barCursor
    end
    -- Peak-preserving graph floating right of the header rows: filled
    -- buckets draw their maximum frame time on a fixed 0..50 ms scale with
    -- guide lines at the common frame budgets; slow buckets mark in amber,
    -- the rest neutral. FULL spans two header rows on wide layouts.
    local graphWidth = wide and GRAPH_WIDTH_WIDE or GRAPH_WIDTH_NARROW
    local graphLeft = safeRect.x + safeRect.width - graphWidth - 6
    local graphTop = safeRect.y + TOP_PAD
    local graphHeight = GRAPH_HEIGHT_ONE_ROW
    if wide and full then
      graphHeight = GRAPH_HEIGHT_TWO_ROWS
    end
    if graphWidth > 0 and graphHeight > 0 then
      graphics.setColor(0.6, 0.6, 0.6, 0.8)
      for guide = 1, #GUIDE_BUDGETS_MS do
        local _, gy = plotPoint(0, GUIDE_BUDGETS_MS[guide], graphLeft, graphWidth, graphTop, graphHeight)
        graphics.line(graphLeft, gy, graphLeft + graphWidth, gy)
      end
      if
        self._flatLabel ~= self._labelActive
        or self._flatWorkerVersion ~= self._workerVersion
        or self._flatLeft ~= graphLeft
        or self._flatWidth ~= graphWidth
        or self._flatTop ~= graphTop
        or self._flatHeight ~= graphHeight
      then
        rebuildFlats(self, graphLeft, graphWidth, graphTop, graphHeight)
        self._flatLabel = self._labelActive
        self._flatWorkerVersion = self._workerVersion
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
      -- FULL observation marks ride the same time axis above the frame
      -- trace: one short category tick per observed gate bucket and a
      -- distinct violet tick where main-thread work was measured. Marks
      -- record what was observed, never a cause; SIMPLE never draws them.
      if full and self._gateBits ~= nil and self._workBits ~= nil and self._graphNo ~= nil then
        local currentBucket = math.floor(self._active / GRAPH_BUCKET)
        for offset = GRAPH_BINS - 1, 0, -1 do
          local bucketNo = currentBucket - offset
          local bucketSlot = (bucketNo % GRAPH_BINS) + 1
          if self._graphNo[bucketSlot] == bucketNo then
            local bits = self._gateBits[bucketSlot]
            if bits ~= nil and bits ~= 0 then
              local tickX = plotPoint(offset, 0, graphLeft, graphWidth, graphTop, graphHeight)
              local lane = 0
              if bits % 2 == 1 then
                graphics.setColor(MARK_COMPILATION[1], MARK_COMPILATION[2], MARK_COMPILATION[3], MARK_COMPILATION[4])
                graphics.line(tickX + lane, graphTop, tickX + lane, graphTop + 4)
                lane = lane + 2
              end
              if bits % 4 >= 2 then
                graphics.setColor(MARK_PREPARATION[1], MARK_PREPARATION[2], MARK_PREPARATION[3], MARK_PREPARATION[4])
                graphics.line(tickX + lane, graphTop, tickX + lane, graphTop + 4)
                lane = lane + 2
              end
              if bits % 8 >= 4 then
                graphics.setColor(MARK_ASSETS[1], MARK_ASSETS[2], MARK_ASSETS[3], MARK_ASSETS[4])
                graphics.line(tickX + lane, graphTop, tickX + lane, graphTop + 4)
              end
            end
            if self._workBits[bucketSlot] then
              local workX = plotPoint(offset, 0, graphLeft, graphWidth, graphTop, graphHeight)
              graphics.setColor(MARK_WORK[1], MARK_WORK[2], MARK_WORK[3], MARK_WORK[4])
              graphics.line(workX - 2, graphTop + 5, workX + 1, graphTop + 5)
            end
          end
        end
        graphics.setColor(1, 1, 1, 1)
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
  clearWorkerState(self)
  releaseAssetState(self)
  self._times = nil
  self._intervals = nil
  self._hist = nil
  self._graphMax = nil
  self._graphNo = nil
end

return PerformanceOverlay
