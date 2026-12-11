-- Pure typed declarations for ordinary 2D UI assets: closed operation
-- descriptors carrying frozen source references, parameters, and output
-- bindings. Constructors detach their inputs and validate every field, so a
-- declaration is plain data that can be enumerated before any source is read
-- and lowered mechanically later. This module never reads a ROM, decodes a
-- source, or writes a file.

local HgssArchives = require("romdump.src.config.HgssArchives")

---@class UiAssets
local UiAssets = {}

local MAX_U32 = 4294967295

local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

local function isU32(value)
  return isInteger(value) and value >= 0 and value <= MAX_U32
end

local function assertName(name)
  assert(type(name) == "string" and #name > 0, "asset family name must be a nonempty string")
  return name
end

-- A normalized cache-relative path: relative, slash-separated, and free of
-- empty, current-directory, and parent-directory segments.
local function assertNormalizedPath(path, what)
  assert(type(path) == "string" and #path > 0, what .. " must be a nonempty string path")
  assert(not path:find("\\", 1, true), what .. " must use forward slashes")
  local segments = {}
  for segment in path:gmatch("[^/]+") do
    assert(segment ~= "." and segment ~= "..", what .. " must not traverse or reference dot segments")
    segments[#segments + 1] = segment
  end
  assert(#segments > 0 and table.concat(segments, "/") == path, what .. " must be a normalized relative path")
  return path
end

local function assertExactKeys(record, allowed, required, what)
  assert(type(record) == "table", what .. " must be a table")
  local present = {}
  for key in pairs(record) do
    assert(allowed[key] == true, what .. " carries unknown field " .. tostring(key))
    present[key] = true
  end
  for key in pairs(required) do
    assert(present[key] == true, what .. " is missing required field " .. key)
  end
end

local function keySet(keys)
  local set = {}
  for _, key in ipairs(keys) do
    set[key] = true
  end
  return set
end

-- Deep-copies one validated source reference into a fresh record.
local function copySourceRef(ref, role)
  assertExactKeys(
    ref,
    keySet({ "kind", "archive", "memberId" }),
    keySet({ "kind", "archive", "memberId" }),
    "source reference for " .. role
  )
  assert(ref.kind == "narc_member", "source reference for " .. role .. " must be a NARC member reference")
  assertExactKeys(ref.archive, keySet({ "kind", "path" }), keySet({ "kind", "path" }), "source archive for " .. role)
  assert(ref.archive.kind == "rom_file", "source archive for " .. role .. " must be a ROM file reference")
  assertNormalizedPath(ref.archive.path, "source archive path for " .. role)
  assert(isU32(ref.memberId), "source member id for " .. role .. " must be a zero-based u32")
  return {
    kind = "narc_member",
    archive = { kind = "rom_file", path = ref.archive.path },
    memberId = ref.memberId,
  }
end

local function copySources(sources, requiredRoles)
  assertExactKeys(sources, keySet(requiredRoles), keySet(requiredRoles), "operation sources")
  local copied = {}
  for _, role in ipairs(requiredRoles) do
    copied[role] = copySourceRef(sources[role], role)
  end
  return copied
end

local function copyIdList(value, field)
  assert(type(value) == "table" and #value > 0, field .. " must be a nonempty dense array")
  local seen, copied = {}, {}
  local count = 0
  for key in pairs(value) do
    count = count + 1
    assert(isInteger(key) and key >= 1 and key <= #value, field .. " must be densely indexed")
  end
  assert(count == #value, field .. " must be densely indexed")
  for index, item in ipairs(value) do
    assert(isU32(item), field .. " entries must be zero-based u32 values")
    assert(seen[item] == nil, field .. " entries must be distinct")
    seen[item] = true
    copied[index] = item
  end
  return copied
end

local function copyPaletteEntries(value)
  assert(type(value) == "table" and #value > 0, "palette entries must be a nonempty dense array")
  local copied = {}
  local count = 0
  for key in pairs(value) do
    count = count + 1
    assert(isInteger(key) and key >= 1 and key <= #value, "palette entries must be densely indexed")
  end
  assert(count == #value, "palette entries must be densely indexed")
  for index, entry in ipairs(value) do
    assertExactKeys(entry, keySet({ "bank", "index" }), keySet({ "bank", "index" }), "palette entry")
    assert(isU32(entry.bank), "palette bank must be a zero-based u32")
    assert(
      isInteger(entry.index) and entry.index >= 0 and entry.index <= 15,
      "palette index must be within one 4bpp bank"
    )
    copied[index] = { bank = entry.bank, index = entry.index }
  end
  return copied
end

local function copyOptionalCellOptions(parameters, copied)
  if parameters.paletteOverride ~= nil then
    assert(isU32(parameters.paletteOverride), "paletteOverride must be a zero-based u32")
    copied.paletteOverride = parameters.paletteOverride
  end
  if parameters.mapping ~= nil then
    assert(
      isInteger(parameters.mapping) and parameters.mapping >= 0 and parameters.mapping <= 3,
      "mapping must be within 0..3"
    )
    copied.mapping = parameters.mapping
  end
  if parameters.emptyCell ~= nil then
    assert(
      parameters.emptyCell == "error" or parameters.emptyCell == "transparent_pixel",
      "emptyCell must be error or transparent_pixel"
    )
    copied.emptyCell = parameters.emptyCell
  end
end

local function copyFrameBinding(binding)
  assertExactKeys(
    binding,
    keySet({ "kind", "directory", "prefix", "suffix", "minDigits" }),
    keySet({ "kind", "directory", "prefix", "suffix", "minDigits" }),
    "frame output binding"
  )
  assert(binding.kind == "id", "frame output binding kind must be id")
  assertNormalizedPath(binding.directory, "frame output directory")
  assert(
    type(binding.prefix) == "string" and not binding.prefix:find("[/\\]", 1, false),
    "frame prefix must be one path segment stem"
  )
  assert(
    type(binding.suffix) == "string" and not binding.suffix:find("[/\\]", 1, false),
    "frame suffix must be one path segment suffix"
  )
  assert(
    isInteger(binding.minDigits) and binding.minDigits >= 0 and binding.minDigits <= 99,
    "frame minDigits must be a small nonnegative integer"
  )
  return {
    kind = "id",
    directory = binding.directory,
    prefix = binding.prefix,
    suffix = binding.suffix,
    minDigits = binding.minDigits,
  }
end

local function descriptor(name, operation, sources, parameters, outputs)
  return {
    name = assertName(name),
    operation = operation,
    sources = sources,
    parameters = parameters,
    outputs = outputs,
    size = "normal",
  }
end

---@param versionId string active version selecting catalog archives
---@param alias string curated archive alias or catalog symbol
---@param memberId integer zero-based NARC member
---@return table<string, unknown> frozen NARC member source reference
function UiAssets.member(versionId, alias, memberId)
  assert(type(alias) == "string" and #alias > 0, "member source requires an archive alias")
  assert(type(versionId) == "string" and #versionId > 0, "member source version must be a nonempty string")
  assert(isU32(memberId), "member source id must be a zero-based u32")
  local entry = HgssArchives.resolve(alias, versionId)
  assertNormalizedPath(entry.path, "resolved archive path")
  return {
    kind = "narc_member",
    archive = { kind = "rom_file", path = entry.path },
    memberId = memberId,
  }
end

---@param name string
---@param sources table<string, unknown>
---@param parameters { transparentZero: boolean, backdrop: boolean }
---@param outputPath string normalized generated image path
---@return table<string, unknown>
function UiAssets.screen(name, sources, parameters, outputPath)
  assertNormalizedPath(outputPath, "screen output path")
  assertExactKeys(
    parameters,
    keySet({ "transparentZero", "backdrop" }),
    keySet({ "transparentZero", "backdrop" }),
    "screen parameters"
  )
  assert(type(parameters.transparentZero) == "boolean", "screen transparentZero must be a boolean")
  assert(type(parameters.backdrop) == "boolean", "screen backdrop must be a boolean")
  return descriptor(
    name,
    "nitro.g2d.screen",
    copySources(sources, { "character", "palette", "screen" }),
    { transparentZero = parameters.transparentZero, backdrop = parameters.backdrop },
    { image = { kind = "file", path = outputPath } }
  )
end

---@param name string
---@param sources table<string, unknown>
---@param parameters { cellId: integer, paletteOverride: integer?, mapping: integer?, emptyCell: string? }
---@param outputPath string normalized generated image path
---@return table<string, unknown>
function UiAssets.cell(name, sources, parameters, outputPath)
  assertNormalizedPath(outputPath, "cell output path")
  assertExactKeys(
    parameters,
    keySet({ "cellId", "paletteOverride", "mapping", "emptyCell" }),
    keySet({ "cellId" }),
    "cell parameters"
  )
  assert(isU32(parameters.cellId), "cellId must be a zero-based u32")
  local copied = { cellId = parameters.cellId }
  copyOptionalCellOptions(parameters, copied)
  return descriptor(
    name,
    "nitro.g2d.cell",
    copySources(sources, { "character", "palette", "cells" }),
    copied,
    { image = { kind = "file", path = outputPath } }
  )
end

---@param name string
---@param sources table<string, unknown>
---@param parameters { sequenceId: integer, frameIds: integer[]?, paletteOverride: integer?, mapping: integer?, emptyCell: string? }
---@param outputBinding table<string, unknown> frozen id output binding for sequence frames
---@return table<string, unknown>
function UiAssets.animation(name, sources, parameters, outputBinding)
  assertExactKeys(
    parameters,
    keySet({ "sequenceId", "frameIds", "paletteOverride", "mapping", "emptyCell" }),
    keySet({ "sequenceId" }),
    "animation parameters"
  )
  assert(isU32(parameters.sequenceId), "sequenceId must be a zero-based u32")
  local copied = { sequenceId = parameters.sequenceId }
  if parameters.frameIds ~= nil then
    copied.frameIds = copyIdList(parameters.frameIds, "frameIds")
  end
  copyOptionalCellOptions(parameters, copied)
  return descriptor(
    name,
    "nitro.g2d.animation",
    copySources(sources, { "character", "palette", "cells", "animation" }),
    copied,
    { frames = copyFrameBinding(outputBinding) }
  )
end

---@param name string
---@param sources table<string, unknown>
---@param parameters { entries: { bank: integer, index: integer }[] }
---@return table<string, unknown>
function UiAssets.palette(name, sources, parameters)
  assertExactKeys(parameters, keySet({ "entries" }), keySet({ "entries" }), "palette parameters")
  return descriptor(
    name,
    "nitro.g2d.palette",
    copySources(sources, { "palette" }),
    { entries = copyPaletteEntries(parameters.entries) },
    {}
  )
end

---@param name string
---@param sources table<string, unknown>
---@param parameters { messageIds: integer[] }
---@return table<string, unknown>
function UiAssets.messages(name, sources, parameters)
  assertExactKeys(parameters, keySet({ "messageIds" }), keySet({ "messageIds" }), "message parameters")
  return descriptor(
    name,
    "hgss.message_entries",
    copySources(sources, { "bank" }),
    { messageIds = copyIdList(parameters.messageIds, "messageIds") },
    {}
  )
end

return UiAssets
