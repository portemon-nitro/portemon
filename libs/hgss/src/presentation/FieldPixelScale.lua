-- FieldPixelScale owns the integer field reference scale and its manual offset.
-- The pitch is a physical framebuffer count per source pixel, bounded by the
-- reference capacity: the largest whole-pixel magnification that still fits
-- the central 4:3 frame can never magnify past the canonical presentation.

---@class FieldPixelScale
---@field _baseCameraZoom number
---@field _minCameraZoom number
---@field _maxCameraZoom number presentation magnification never exceeds one
---@field _referenceHeight number
---@field _resizeCompensation number
---@field _height number
---@field _ratio number
---@field _width number
---@field _automaticScale integer
---@field _minScale integer
---@field _maxScale integer
---@field _manualOffset integer
local FieldPixelScale = {}
FieldPixelScale.__index = FieldPixelScale

local SOURCE_WIDTH = 256
local SOURCE_HEIGHT = 192

local function isFinite(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function positiveFinite(value, name)
  assert(isFinite(value) and value > 0, name .. " must be finite and positive")
end

local function clamp(value, minimum, maximum)
  return math.max(minimum, math.min(maximum, value))
end

---@param self FieldPixelScale
---@param height number central reference height in host units
---@param ratio number framebuffer pixels per host unit
---@param width number central reference width in host units
---@return integer automatic physical pitch
---@return integer minimum physical pitch
---@return integer maximum physical pitch
local function scaleState(self, height, ratio, width)
  local capPhysical = math.min(width * ratio / SOURCE_WIDTH, height * ratio / SOURCE_HEIGHT)
  local maxZoom = math.min(self._maxCameraZoom, 1)
  local autoCameraZoom = clamp(
    self._baseCameraZoom * (self._referenceHeight / height) ^ self._resizeCompensation,
    self._minCameraZoom,
    math.max(self._minCameraZoom, maxZoom)
  )
  local maxScale = math.max(1, math.floor(capPhysical))
  local minScale = math.min(maxScale, math.max(1, math.ceil(self._minCameraZoom * capPhysical)))
  local automaticScale = clamp(math.floor(capPhysical * autoCameraZoom + 0.5), minScale, maxScale)
  return automaticScale, minScale, maxScale
end

---@param config table<string, unknown>?
---@return FieldPixelScale
function FieldPixelScale.new(config)
  if config == nil then
    config = {}
  else
    assert(type(config) == "table", "field pixel-scale configuration must be a table")
  end

  local baseCameraZoom = config.baseCameraZoom
  if baseCameraZoom == nil then
    baseCameraZoom = 1
  end
  local minCameraZoom = config.minCameraZoom
  if minCameraZoom == nil then
    minCameraZoom = 0.5
  end
  local maxCameraZoom = config.maxCameraZoom
  if maxCameraZoom == nil then
    maxCameraZoom = 1
  end
  local referenceHeight = config.referenceHeight
  if referenceHeight == nil then
    referenceHeight = 600
  end
  local resizeCompensation = config.resizeCompensation
  if resizeCompensation == nil then
    resizeCompensation = 0.7
  end

  positiveFinite(baseCameraZoom, "base camera zoom")
  positiveFinite(minCameraZoom, "minimum camera zoom")
  positiveFinite(maxCameraZoom, "maximum camera zoom")
  assert(maxCameraZoom >= minCameraZoom, "maximum camera zoom must not be below minimum")
  positiveFinite(referenceHeight, "reference height")
  assert(
    isFinite(resizeCompensation) and resizeCompensation >= 0 and resizeCompensation <= 1,
    "resize compensation must be between zero and one"
  )

  local self = setmetatable({
    _baseCameraZoom = baseCameraZoom,
    -- Presentation magnification never exceeds the canonical view, even when
    -- a caller overrides the tuning above it.
    _maxCameraZoom = math.min(maxCameraZoom, 1),
    _minCameraZoom = minCameraZoom,
    _referenceHeight = referenceHeight,
    _resizeCompensation = resizeCompensation,
    _height = referenceHeight,
    _ratio = 1,
    _width = referenceHeight * 4 / 3,
    _automaticScale = 1,
    _minScale = 1,
    _maxScale = 1,
    _manualOffset = 0,
  }, FieldPixelScale)
  self:resize(referenceHeight)
  return self
end

---@param height number central reference height in host units
---@param ratio number? framebuffer pixels per host unit, defaults to one
---@param width number? central reference width in host units, defaults to a 4:3 frame
function FieldPixelScale:resize(height, ratio, width)
  positiveFinite(height, "field reference height")
  if ratio == nil then
    ratio = 1
  end
  positiveFinite(ratio, "field pixel ratio")
  if width == nil then
    width = height * 4 / 3
  end
  positiveFinite(width, "field reference width")
  local automaticScale, minScale, maxScale = scaleState(self, height, ratio, width)
  local minimumOffset = minScale - automaticScale
  local maximumOffset = maxScale - automaticScale
  local offset = clamp(self._manualOffset, minimumOffset, maximumOffset)
  self._height = height
  self._ratio = ratio
  self._width = width
  self._automaticScale = math.floor(automaticScale)
  self._minScale = math.floor(minScale)
  self._maxScale = math.floor(maxScale)
  self._manualOffset = math.floor(offset)
end

---@return integer
function FieldPixelScale:resolvedScale()
  if self._maxScale < self._minScale then
    return 1
  end
  return math.floor(clamp(self._automaticScale + self._manualOffset, self._minScale, self._maxScale))
end

function FieldPixelScale:zoomIn()
  if self._maxScale < self._minScale then
    self._manualOffset = 0
    return
  end
  self._manualOffset = math.floor(
    clamp(self._manualOffset + 1, self._minScale - self._automaticScale, self._maxScale - self._automaticScale)
  )
end

function FieldPixelScale:zoomOut()
  if self._maxScale < self._minScale then
    self._manualOffset = 0
    return
  end
  self._manualOffset = math.floor(
    clamp(self._manualOffset - 1, self._minScale - self._automaticScale, self._maxScale - self._automaticScale)
  )
end

function FieldPixelScale:reset()
  self._manualOffset = 0
end

return FieldPixelScale
