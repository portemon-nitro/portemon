-- Disposable synchronous executor for frozen UI asset recipe declarations
-- on the current Lua producer. It renders each admitted descriptor once
-- through the checked G2D, raster, message, and G4IM helpers, writes encoded
-- bytes only into the caller's job-local bundle, and returns compact
-- metadata results. This adapter exists only until the native producer
-- replaces the legacy tree; permanent declarations never depend on it.

local Errors = require("libs.errors.src.Errors")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local FieldMessageTokenizer = require("romdump.src.digest.ui.FieldMessageTokenizer")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local Narc = require("libs.nds.src.nitro.Narc")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local UiAssetHelpers = require("romdump.src.digest.ui.UiAssetHelpers")
local UiAssets = require("romdump.src.build.recipes.UiAssets")
local charmap = require("romdump.src.catalog.hgss.charmap")

---@class LegacyUiAssets
---@field private _romFs RomFs
---@field private _dependencies table<string, unknown>[]
---@field private _sourceError fun(message: string, context: table<string, unknown>?)
---@field private _assets table<string, string>
---@field private _bound table<string, table<string, unknown>>
---@field private _decoded table<string, table<string, unknown>>
---@field private _cellMappings table<string, integer> compact decoded cell mapping by source key; raw member bytes are never retained
---@field private _archives table<string, Narc>
local LegacyUiAssets = {}
LegacyUiAssets.__index = LegacyUiAssets

local SOURCE_KINDS = {
  character = "decodeChar",
  palette = "decodePalette",
  screen = "decodeScreen",
  cells = "decodeCell",
  animation = "decodeAnimation",
  bank = false,
}

local PLAY_MODES = { forward = true, forward_loop = true, reverse = true, reverse_loop = true }

local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

local function fail(executor, message, context)
  executor._sourceError(message, context or {})
  error(message, 0)
end

local function refParts(ref, role)
  assert(type(ref) == "table", "source reference for " .. role .. " must be a table")
  assert(ref.kind == "narc_member", "source reference for " .. role .. " must be a NARC member reference")
  local archive = ref.archive
  assert(
    type(archive) == "table" and archive.kind == "rom_file",
    "source archive for " .. role .. " must be a ROM file"
  )
  local path = archive.path
  assert(type(path) == "string" and #path > 0, "source archive path for " .. role .. " is missing")
  local memberId = ref.memberId
  assert(isInteger(memberId) and memberId >= 0, "source member id for " .. role .. " must be zero-based")
  return path, --[[@as string]]
    memberId --[[@as integer]]
end

local function sourceKey(ref, kind)
  local path, memberId = refParts(ref, kind)
  return path .. "\n" .. memberId .. "\n" .. kind, path, memberId
end

local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copied = {}
  for key, entry in pairs(value) do
    copied[key] = deepCopy(entry)
  end
  return copied
end

-- Reads and decodes one source through the default reader, reusing archives
-- and decoded records for the rest of this invocation. Pre-bound records
-- borrowed from the enclosing compiler skip both the read and its
-- provenance entry, preserving the compiler's existing dependency order.
local function getDecoded(executor, descriptor, ref, kind)
  local key, path, memberId = sourceKey(ref, kind)
  local decoded = executor._decoded[key] or executor._bound[key]
  if decoded ~= nil then
    return decoded
  end

  local archive = executor._archives[path]
  if archive == nil then
    local bytes, readErr = executor._romFs:readSourcePath(path)
    if bytes == nil then
      fail(executor, "source archive is unreadable: " .. kind, {
        role = kind,
        source = descriptor.name,
        path = path,
        memberId = memberId,
        cause = readErr and readErr.code or nil,
      })
    end
    local openErr = nil
    archive, openErr = Narc.open(assert(bytes), path)
    if archive == nil then
      fail(executor, "source archive does not open: " .. kind, {
        role = kind,
        source = descriptor.name,
        path = path,
        memberId = memberId,
        cause = openErr and openErr.code or nil,
      })
    end
    executor._archives[path] = assert(archive)
  end

  local archiveLabel = path:gsub("/", "-")
  local memberBytes = UiAssetHelpers.readMember(
    assert(archive),
    memberId,
    kind,
    executor._dependencies,
    archiveLabel,
    executor._sourceError
  )
  if kind == "bank" then
    local bank, decodeErr = FieldMessageBank.decode(memberBytes, { label = "ui-recipe:bank" })
    if bank == nil then
      fail(executor, "message bank does not decode", {
        role = kind,
        source = descriptor.name,
        path = path,
        memberId = memberId,
        cause = decodeErr and decodeErr.code or nil,
      })
    end
    decoded = assert(bank)
  else
    local decoderName = SOURCE_KINDS[kind]
    assert(type(decoderName) == "string", "source kind " .. kind .. " has no decoder")
    decoded = UiAssetHelpers.decode(decoderName, memberBytes, kind, "ui-recipe", executor._sourceError)
  end
  executor._decoded[key] = decoded
  if kind == "cells" then
    -- Keep only the compact mapping integer, decoded once at read
    -- time; unrelated raw member bytes are never retained.
    local mapping = G2dDecoder.decodeCellMapping(memberBytes, { label = "ui-recipe:cells" })
    if mapping ~= nil then
      executor._cellMappings[key] = mapping
    end
  end
  return decoded
end

local function resolveMapping(executor, descriptor, cellsRef, parameters)
  if parameters.mapping ~= nil then
    return parameters.mapping
  end
  local key, path, memberId = sourceKey(cellsRef, "cells")
  local mapping = executor._cellMappings[key]
  if mapping == nil then
    fail(executor, "cell mapping must be declared when the cell source is predecoded", {
      role = "cells",
      source = descriptor.name,
      path = path,
      memberId = memberId,
    })
  end
  return assert(mapping)
end

local function rasterize(executor, descriptor, render)
  local ok, rendered = pcall(render)
  if not ok then
    if Errors.is(rendered) then
      ---@cast rendered Errors.Error
      fail(executor, descriptor.name .. " does not rasterize: " .. rendered.message, {
        role = descriptor.name,
        operation = descriptor.operation,
        cause = rendered.code,
      })
    end
    error(rendered, 0)
  end
  return rendered
end

local function writeImage(executor, descriptor, path, width, height, pixels)
  assert(
    isInteger(width) and width > 0 and isInteger(height) and height > 0,
    descriptor.name .. " renders a positive image"
  )
  assert(type(pixels) == "string", descriptor.name .. " renders pixel bytes")
  if executor._assets[path] ~= nil then
    fail(executor, "output path is already present in the job bundle", { role = descriptor.name, path = path })
  end
  executor._assets[path] = RasterEncoder.encode(width, height, pixels)
end

local function paletteColors(palette, descriptor)
  local colors = palette.colors
  assert(type(colors) == "table", descriptor.name .. " palette source carries no colors")
  return colors
end

local function runScreen(executor, descriptor)
  local parameters = descriptor.parameters
  local charData = getDecoded(executor, descriptor, descriptor.sources.character, "character")
  local palette = getDecoded(executor, descriptor, descriptor.sources.palette, "palette")
  local screen = getDecoded(executor, descriptor, descriptor.sources.screen, "screen")
  local path = descriptor.outputs.image.path
  local rendered = rasterize(executor, descriptor, function()
    return G2dRasterizer.renderScreen(
      charData --[[@as G2dRasterizer.CharData]],
      { colors = paletteColors(palette, descriptor) },
      screen --[[@as G2dRasterizer.ScreenData]],
      { role = descriptor.name },
      { transparentZero = parameters.transparentZero, backdrop = parameters.backdrop }
    )
  end)
  writeImage(executor, descriptor, path, rendered.width, rendered.height, rendered.pixels)
  return { image = { path = path, width = rendered.width, height = rendered.height, origin = { x = 0, y = 0 } } }
end

local function runCell(executor, descriptor)
  local parameters = descriptor.parameters
  local charData = getDecoded(executor, descriptor, descriptor.sources.character, "character")
  local palette = getDecoded(executor, descriptor, descriptor.sources.palette, "palette")
  local cellData = getDecoded(executor, descriptor, descriptor.sources.cells, "cells")
  local cells = cellData.cells
  assert(type(cells) == "table", descriptor.name .. " cell source carries no cells")
  if parameters.cellId >= #cells then
    fail(executor, "cell selection is outside the source bank", {
      role = descriptor.name,
      cellId = parameters.cellId,
      available = #cells,
    })
  end
  local cell = cells[parameters.cellId + 1]
  local path = descriptor.outputs.image.path
  local rendered
  if type(cell.objs) ~= "table" or #cell.objs == 0 then
    if parameters.emptyCell ~= "transparent_pixel" then
      fail(executor, "empty cell carries no objects", { role = descriptor.name, cellId = parameters.cellId })
    end
    rendered = { width = 1, height = 1, pixels = string.char(0, 0, 0, 0), origin = { x = 0, y = 0 } }
  else
    local mapping = resolveMapping(executor, descriptor, descriptor.sources.cells, parameters)
    rendered = rasterize(executor, descriptor, function()
      return G2dRasterizer.renderCell(
        charData --[[@as G2dRasterizer.CharData]],
        { colors = paletteColors(palette, descriptor) },
        cell,
        { role = descriptor.name, cell = parameters.cellId },
        { paletteOverride = parameters.paletteOverride, mapping = mapping }
      )
    end)
  end
  writeImage(executor, descriptor, path, rendered.width, rendered.height, rendered.pixels)
  return {
    image = {
      path = path,
      width = rendered.width,
      height = rendered.height,
      origin = { x = rendered.origin.x, y = rendered.origin.y },
    },
  }
end

local function framePath(binding, frameId)
  local digits
  if binding.minDigits ~= nil and binding.minDigits > 0 then
    digits = string.format("%0" .. binding.minDigits .. "d", frameId)
  else
    digits = tostring(frameId)
  end
  local directory = binding.directory
  if directory:sub(-1) == "/" then
    return directory .. binding.prefix .. digits .. binding.suffix
  end
  return directory .. "/" .. binding.prefix .. digits .. binding.suffix
end

local function runAnimation(executor, descriptor)
  local parameters = descriptor.parameters
  local charData = getDecoded(executor, descriptor, descriptor.sources.character, "character")
  local palette = getDecoded(executor, descriptor, descriptor.sources.palette, "palette")
  local cellData = getDecoded(executor, descriptor, descriptor.sources.cells, "cells")
  local animation = getDecoded(executor, descriptor, descriptor.sources.animation, "animation")
  local cells = cellData.cells
  local anims = animation.anims
  assert(type(cells) == "table", descriptor.name .. " cell source carries no cells")
  assert(type(anims) == "table", descriptor.name .. " animation source carries no sequences")
  local sequence = anims[parameters.sequenceId + 1]
  if sequence == nil then
    fail(executor, "sequence selection is outside the source bank", {
      role = descriptor.name,
      sequenceId = parameters.sequenceId,
      available = #anims,
    })
  end
  sequence = assert(sequence)
  if PLAY_MODES[sequence.playMode] ~= true then
    fail(executor, "sequence carries an unsupported play mode", {
      role = descriptor.name,
      sequenceId = parameters.sequenceId,
      playMode = sequence.playMode,
    })
  end
  if
    not isInteger(sequence.loopStartFrameIdx)
    or sequence.loopStartFrameIdx < 0
    or sequence.loopStartFrameIdx >= #sequence.frames
  then
    fail(executor, "sequence loop origin is outside the sequence", {
      role = descriptor.name,
      sequenceId = parameters.sequenceId,
      loopStartFrameIdx = sequence.loopStartFrameIdx,
    })
  end

  local frameIds = parameters.frameIds
  if frameIds == nil then
    frameIds = {}
    for frameId = 0, #sequence.frames - 1 do
      frameIds[#frameIds + 1] = frameId
    end
  end

  local mapping = resolveMapping(executor, descriptor, descriptor.sources.cells, parameters)
  local binding = descriptor.outputs.frames
  local colors = paletteColors(palette, descriptor)
  local frames = {}
  local seenFrames = {}
  for _, frameId in ipairs(frameIds) do
    if frameId >= #sequence.frames then
      fail(executor, "selected frame is outside the source sequence", {
        role = descriptor.name,
        sequenceId = parameters.sequenceId,
        frameId = frameId,
        available = #sequence.frames,
      })
    end
    assert(seenFrames[frameId] == nil, descriptor.name .. " selects a frame twice")
    seenFrames[frameId] = true
    local sourceFrame = sequence.frames[frameId + 1]
    assert(type(sourceFrame) == "table", descriptor.name .. " sequence frame is malformed")
    if not isInteger(sourceFrame.duration) or sourceFrame.duration <= 0 then
      fail(executor, "sequence frame duration is invalid", {
        role = descriptor.name,
        sequenceId = parameters.sequenceId,
        frameId = frameId,
      })
    end
    local cell = cells[sourceFrame.cell + 1]
    if cell == nil then
      fail(executor, "sequence frame references a missing cell", {
        role = descriptor.name,
        sequenceId = parameters.sequenceId,
        frameId = frameId,
        cell = sourceFrame.cell,
      })
    end
    cell = assert(cell)
    local rendered
    if type(cell.objs) ~= "table" or #cell.objs == 0 then
      if parameters.emptyCell ~= "transparent_pixel" then
        fail(executor, "empty animation frame carries no objects", {
          role = descriptor.name,
          sequenceId = parameters.sequenceId,
          frameId = frameId,
        })
      end
      if sourceFrame.element ~= "none" and sourceFrame.element ~= "translate" and sourceFrame.element ~= "affine" then
        fail(executor, "empty animation frame carries an unsupported element", {
          role = descriptor.name,
          sequenceId = parameters.sequenceId,
          frameId = frameId,
          element = sourceFrame.element,
        })
      end
      if type(sourceFrame.translateX) ~= "number" or type(sourceFrame.translateY) ~= "number" then
        fail(executor, "empty animation frame carries no translation", {
          role = descriptor.name,
          sequenceId = parameters.sequenceId,
          frameId = frameId,
        })
      end
      rendered = {
        width = 1,
        height = 1,
        pixels = string.char(0, 0, 0, 0),
        offset = { x = sourceFrame.translateX, y = sourceFrame.translateY },
      }
    else
      rendered = rasterize(executor, descriptor, function()
        return G2dRasterizer.renderAnimationFrame(
          charData --[[@as G2dRasterizer.CharData]],
          { colors = colors },
          cellData --[[@as { cells: table[] }]],
          sequence --[[@as { frames: table[] } ]],
          frameId + 1,
          { role = descriptor.name, animation = parameters.sequenceId, frame = frameId },
          parameters.paletteOverride,
          mapping
        )
      end)
    end
    local path = framePath(binding, frameId)
    writeImage(executor, descriptor, path, rendered.width, rendered.height, rendered.pixels)
    frames[#frames + 1] = {
      frameId = frameId,
      path = path,
      width = rendered.width,
      height = rendered.height,
      origin = { x = rendered.offset.x, y = rendered.offset.y },
      duration = sourceFrame.duration,
    }
  end
  return { playMode = sequence.playMode, loopStartFrameIdx = sequence.loopStartFrameIdx, frames = frames }
end

local function runTiles(executor, descriptor)
  local charData = getDecoded(executor, descriptor, descriptor.sources.character, "character")
  local palette = getDecoded(executor, descriptor, descriptor.sources.palette, "palette")
  local tiles = charData.tiles
  assert(type(tiles) == "string", descriptor.name .. " tile source carries no tiles")
  local tileBytes = charData.depth == 3 and 32 or 64
  local tileIndices = {}
  for index = 0, math.floor(#tiles / tileBytes) - 1 do
    tileIndices[#tileIndices + 1] = index
  end
  assert(#tileIndices > 0, descriptor.name .. " tile source carries no complete tiles")
  local path = descriptor.outputs.image.path
  local rendered = rasterize(executor, descriptor, function()
    return G2dRasterizer.renderTiles(
      charData --[[@as G2dRasterizer.CharData]],
      { colors = paletteColors(palette, descriptor) },
      tileIndices,
      { role = descriptor.name }
    )
  end)
  writeImage(executor, descriptor, path, rendered.width, rendered.height, rendered.pixels)
  return { image = { path = path, width = rendered.width, height = rendered.height, origin = { x = 0, y = 0 } } }
end

local function runPalette(executor, descriptor)
  local palette = getDecoded(executor, descriptor, descriptor.sources.palette, "palette")
  local colors = palette.colors
  assert(type(colors) == "table", descriptor.name .. " palette source carries no colors")
  local entries = {}
  for position, entry in ipairs(descriptor.parameters.entries) do
    local color = colors[entry.bank * 16 + entry.index + 1]
    if color == nil then
      fail(executor, "palette selection is outside the decoded palette", {
        role = descriptor.name,
        bank = entry.bank,
        index = entry.index,
        available = #colors,
      })
    end
    color = assert(color)
    entries[position] = { bank = entry.bank, index = entry.index, r = color.r, g = color.g, b = color.b, a = 255 }
  end
  return { entries = entries }
end

local function runMessages(executor, descriptor)
  local bank = getDecoded(executor, descriptor, descriptor.sources.bank, "bank")
  local messages = bank.messages
  assert(type(messages) == "table", descriptor.name .. " message bank carries no messages")
  local entries = {}
  for _, messageId in ipairs(descriptor.parameters.messageIds) do
    local message = messages[messageId + 1]
    if message == nil then
      fail(executor, "selected message is absent from the bank", {
        role = descriptor.name,
        messageId = messageId,
        available = #messages,
      })
    end
    message = assert(message)
    local tokens, tokenErr = FieldMessageTokenizer.tokenize(message.raw, charmap, {})
    if tokens == nil then
      fail(executor, "selected message does not tokenize", {
        role = descriptor.name,
        messageId = messageId,
        cause = tokenErr and tokenErr.code or nil,
      })
    end
    entries[#entries + 1] = { messageId = messageId, tokens = deepCopy(assert(tokens)) }
  end
  return { entries = entries }
end

local RUNNERS = {
  ["nitro.g2d.screen"] = runScreen,
  ["nitro.g2d.cell"] = runCell,
  ["nitro.g2d.animation"] = runAnimation,
  ["nitro.g2d.tiles"] = runTiles,
  ["nitro.g2d.palette"] = runPalette,
  ["hgss.message_entries"] = runMessages,
}

-- Admission for one descriptor list. The permanent UiAssets validator
-- owns the closed shape, so raw or mutated descriptors are held to
-- exactly the contract every constructor enforces instead of being
-- silently narrowed by a second validator here. This adapter adds
-- only the execution-time checks a declaration cannot know:
-- duplicate family names and output collisions against the list and
-- the caller's job bundle. Literal paths and known-frame id bindings
-- collide here, before any source is read; bindings whose frame
-- count only the source determines keep the signature check here and
-- the final concrete collision at write time.
---@param executor LegacyUiAssets
---@param descriptors table<string, unknown>[]
---@return table<string, unknown>[] normalized admitted descriptors
local function admitDescriptors(executor, descriptors)
  assert(type(descriptors) == "table", "legacy execution requires a descriptor list")
  local count = 0
  for key in pairs(descriptors) do
    count = count + 1
    assert(isInteger(key) and key >= 1 and key <= #descriptors, "descriptor list must be dense")
  end
  assert(count == #descriptors, "descriptor list must be dense")

  local admitted, seenNames, seenPaths, seenBindings = {}, {}, {}, {}
  local function claimPath(descriptor, path)
    if seenPaths[path] ~= nil then
      fail(executor, "declared output paths collide", { role = descriptor.name, path = path })
    end
    seenPaths[path] = descriptor.name
    if executor:hasAsset(path) then
      fail(executor, "output path is already present in the job bundle", { role = descriptor.name, path = path })
    end
  end
  for index, descriptor in ipairs(descriptors) do
    local valid = UiAssets.validateDescriptor(descriptor --[[@as table<string, unknown>]])
    admitted[index] = valid
    local name = valid.name --[[@as string]]
    if seenNames[name] ~= nil then
      fail(executor, "duplicate family name in one declaration list", { role = name })
    end
    seenNames[name] = true
    local outputs = valid.outputs --[[@as table<string, unknown>]]
    local image = outputs.image --[[@as table<string, unknown>?]]
    if image ~= nil then
      claimPath(valid, image.path --[[@as string]])
    end
    local frames = outputs.frames --[[@as table<string, unknown>?]]
    if frames ~= nil then
      local directory = frames.directory --[[@as string]]
      local prefix = frames.prefix --[[@as string]]
      local suffix = frames.suffix --[[@as string]]
      local minDigits = frames.minDigits --[[@as integer]]
      local bindingKey = directory .. "\n" .. prefix .. "\n" .. suffix .. "\n" .. minDigits
      if seenBindings[bindingKey] ~= nil then
        fail(executor, "declared frame bindings collide", { role = name })
      end
      seenBindings[bindingKey] = name
      local parameters = valid.parameters --[[@as table<string, unknown>]]
      local frameIds = parameters.frameIds --[[@as integer[]?]]
      if frameIds ~= nil then
        for _, frameId in ipairs(frameIds) do
          claimPath(valid, framePath(frames, frameId))
        end
      end
    end
  end
  return admitted
end

---@param romFs RomFs borrowed source reader for this invocation only
---@param dependencies table<string, unknown>[] caller-owned ordered provenance records
---@param sourceError fun(message: string, context: table<string, unknown>?) caller source-failure raiser
---@param assets table<string, string> caller-owned job bundle receiving encoded bytes
---@return LegacyUiAssets
function LegacyUiAssets.new(romFs, dependencies, sourceError, assets)
  assert(romFs ~= nil, "legacy execution requires a source reader")
  assert(type(dependencies) == "table", "legacy execution requires the dependency list")
  assert(type(sourceError) == "function", "legacy execution requires the caller source error")
  assert(type(assets) == "table", "legacy execution requires the job bundle")
  return setmetatable({
    _romFs = romFs,
    _dependencies = dependencies,
    _sourceError = sourceError,
    _assets = assets,
    _bound = {},
    _decoded = {},
    _cellMappings = {},
    _archives = {},
  }, LegacyUiAssets)
end

-- Reports whether the caller's job bundle already carries an output
-- at the path, so admission can reject declared collisions before any
-- source is read.
---@param path string output path in the job bundle
---@return boolean present
function LegacyUiAssets:hasAsset(path)
  return self._assets[path] ~= nil
end

-- Borrows one already-decoded source record from the enclosing compiler so
-- the witness path keeps its current read and provenance order exactly.
-- Transitional only: permanent recipes and new screens use the default
-- reader above and never bind records by hand.
---@param ref table<string, unknown> frozen source reference from a declaration
---@param kind string closed source kind: character, palette, screen, cells, animation, or bank
---@param decoded table<string, unknown> decoded record owned by the caller
function LegacyUiAssets:bind(ref, kind, decoded)
  assert(SOURCE_KINDS[kind] ~= nil, "bound source kind is unsupported: " .. tostring(kind))
  assert(type(decoded) == "table", "bound source records must be tables")
  local key = sourceKey(ref, kind)
  local existing = self._bound[key] or self._decoded[key]
  assert(existing == nil or existing == decoded, "conflicting bound source for " .. kind)
  self._bound[key] = decoded
end

---@param descriptors table<string, unknown>[] dense frozen declaration list
---@return table<string, unknown> compact results keyed by family name
function LegacyUiAssets:run(descriptors)
  local admitted = admitDescriptors(self, descriptors)
  local results = {}
  for _, descriptor in ipairs(admitted) do
    local runner = RUNNERS[descriptor.operation]
    assert(runner ~= nil, "operation is outside the closed vocabulary")
    results[descriptor.name] = runner(self, descriptor)
  end
  return results
end

return LegacyUiAssets
