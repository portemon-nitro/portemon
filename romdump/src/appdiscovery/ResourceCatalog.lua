-- Exhaustive ROM resource evidence: every named NitroFS file and every
-- member of every valid NARC, classified through native inspection
-- queries, plus ROM-derived numeric NARC-ID pointer-run candidates
-- recovered from the normalized main ARM9 image and the NARC path
-- strings it contains. No resource composition is guessed; each member
-- is evidence about itself only.

local Errors = require("libs.errors.src.Errors")

---@class ResourceCatalog.RomSource
---@field nitroFs fun(self: ResourceCatalog.RomSource): { byFileId: table<integer, string> }
---@field readFatFile fun(self: ResourceCatalog.RomSource, fileId: integer): string

---@class ResourceCatalog.FileRecord
---@field fileId integer
---@field path string
---@field size integer
---@field sha1 string
---@field magic string
---@field kind "narc"|"file"|"malformed-narc"

---@class ResourceCatalog.MemberRecord
---@field memberId integer
---@field rawSize integer
---@field rawSha1 string
---@field compression "none"|"lz10"|"lz11"
---@field compressionCandidate "lz10"|nil
---@field decodedSize integer|nil
---@field decodedSha1 string|nil
---@field kind string
---@field status "decoded"|"unknown"|"decode-failed"|"compression-unsupported"
---@field summary table<string, string|number>|nil

---@class ResourceCatalog.DetailSelection
---@field fileId integer
---@field memberId integer

---@class ResourceCatalog.Detail
---@field fileId integer
---@field memberId integer
---@field narcPath string
---@field kind string
---@field status string
---@field compression string
---@field compressionCandidate string|nil
---@field rawSize integer
---@field rawSha1 string
---@field decodedSize integer|nil
---@field decodedSha1 string|nil
---@field payloadBasis "raw"|"lz10-decoded"
---@field payload string
---@field payloadSize integer
---@field payloadSha1 string
---@field structure table<string, unknown>|nil

---@class ResourceCatalog.NarcRecord
---@field fileId integer
---@field path string
---@field size integer
---@field sha1 string
---@field memberCount integer
---@field members ResourceCatalog.MemberRecord[]

---@class ResourceCatalog.CandidateEntry
---@field index integer
---@field pointerAddress integer
---@field stringAddress integer
---@field path string

---@class ResourceCatalog.Candidate
---@field address integer
---@field entryCount integer
---@field primaryCandidate boolean
---@field entries ResourceCatalog.CandidateEntry[]

---@class ResourceCatalog.Coverage
---@field enumerationComplete boolean
---@field namedFileCount integer
---@field scannedFileCount integer
---@field narcCount integer
---@field narcMemberCount integer
---@field decodedMemberCount integer
---@field unknownMemberCount integer
---@field failedMemberCount integer
---@field unsupportedMemberCount integer

---@class ResourceCatalog.Evidence
---@field schema "g4-resource-evidence-1"
---@field files ResourceCatalog.FileRecord[]
---@field narcs ResourceCatalog.NarcRecord[]
---@field narcIdCandidates ResourceCatalog.Candidate[]
---@field gaps table<string, unknown>[]
---@field details ResourceCatalog.Detail[]
---@field coverage ResourceCatalog.Coverage

local ResourceCatalog = {}

local PRIMARY_CANDIDATE_MIN_ENTRIES = 16
local CANDIDATE_RUN_MIN_ENTRIES = 4

--------------------------------------------------------------------------
local function selectionKey(fileId, memberId)
  return fileId .. ":" .. memberId
end

local function normalizeSelections(resourceDetails)
  assert(type(resourceDetails) == "table", "resource detail selections must be a table")
  local normalized = {}
  local seen = {}
  for _, selection in ipairs(resourceDetails) do
    assert(type(selection) == "table", "resource detail selection must be a table")
    local fileId, memberId = selection.fileId, selection.memberId
    assert(
      type(fileId) == "number"
        and fileId >= 0
        and fileId % 1 == 0
        and type(memberId) == "number"
        and memberId >= 0
        and memberId % 1 == 0,
      "resource detail selection ids must be non-negative integers"
    )
    local key = selectionKey(fileId, memberId)
    assert(not seen[key], "duplicate resource detail selection: " .. key)
    seen[key] = true
    normalized[#normalized + 1] = { fileId = fileId, memberId = memberId }
  end
  table.sort(normalized, function(a, b)
    return a.fileId < b.fileId or (a.fileId == b.fileId and a.memberId < b.memberId)
  end)
  return normalized, seen
end
--------------------------------------------------------------------------
-- ROM-derived numeric NARC-ID pointer-run candidate reconstruction.
--------------------------------------------------------------------------

local function u32le(bytes, offset)
  local b1, b2, b3, b4 = string.byte(bytes, offset + 1, offset + 4)
  return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
end

local function findStringOccurrences(bytes, ramAddress, path)
  local pattern = path .. "\0"
  local occurrences = {}
  local from = 1
  while true do
    local start = string.find(bytes, pattern, from, true)
    if not start then
      break
    end
    occurrences[#occurrences + 1] = { address = ramAddress + (start - 1), path = path }
    from = start + 1
  end
  return occurrences
end

local function findNarcIdCandidates(mainImage, narcPaths)
  local bytes, ramAddress = mainImage.bytes, mainImage.ramAddress

  local targetsByAddress = {}
  for _, path in ipairs(narcPaths) do
    for _, occ in ipairs(findStringOccurrences(bytes, ramAddress, path)) do
      targetsByAddress[occ.address] = occ.path
    end
  end

  local runs = {}
  local current = {}
  local length = #bytes
  local offset = 0
  while offset + 4 <= length do
    local target = targetsByAddress[u32le(bytes, offset)]
    if target then
      current[#current + 1] = {
        index = #current,
        pointerAddress = ramAddress + offset,
        stringAddress = u32le(bytes, offset),
        path = target,
      }
    else
      if #current >= CANDIDATE_RUN_MIN_ENTRIES then
        runs[#runs + 1] = current
      end
      current = {}
    end
    offset = offset + 4
  end
  if #current >= CANDIDATE_RUN_MIN_ENTRIES then
    runs[#runs + 1] = current
  end

  local candidates = {}
  for _, entries in ipairs(runs) do
    candidates[#candidates + 1] = {
      address = entries[1].pointerAddress,
      entryCount = #entries,
      primaryCandidate = false,
      entries = entries,
    }
  end

  table.sort(candidates, function(a, b)
    if a.entryCount ~= b.entryCount then
      return a.entryCount > b.entryCount
    end
    return a.address < b.address
  end)

  if #candidates > 0 then
    local maxLength = candidates[1].entryCount
    local tieCount = 0
    for _, c in ipairs(candidates) do
      if c.entryCount == maxLength then
        tieCount = tieCount + 1
      end
    end
    if tieCount == 1 and maxLength >= PRIMARY_CANDIDATE_MIN_ENTRIES then
      candidates[1].primaryCandidate = true
    end
  end

  return candidates
end

--------------------------------------------------------------------------
-- Scan.
--------------------------------------------------------------------------

---@param rom ResourceCatalog.RomSource
---@param romImage RomImage
---@param resourceDetails ResourceCatalog.DetailSelection[]|nil
---@param inspectNative (fun(query: table<string, unknown>): table<string, unknown>, table<string, unknown>?)?
---@return ResourceCatalog.Evidence
function ResourceCatalog.scan(rom, romImage, resourceDetails, inspectNative)
  assert(rom, "ResourceCatalog.scan requires an NdsRom")
  assert(romImage, "ResourceCatalog.scan requires a RomImage")
  assert(type(inspectNative) == "function", "ResourceCatalog.scan requires native inspection")
  local selections, selectionSet = normalizeSelections(resourceDetails or {})
  local matchedSelections = {}

  local named = rom:nitroFs().byFileId
  local fileIds = {}
  for fileId in pairs(named) do
    fileIds[#fileIds + 1] = fileId
  end
  table.sort(fileIds)

  local files, narcs, gaps, details = {}, {}, {}, {}
  local narcPaths = {}
  local enumerationComplete = true
  local narcMemberCount, decodedMemberCount, unknownMemberCount, failedMemberCount, unsupportedMemberCount =
    0, 0, 0, 0, 0

  local function appendMember(fileId, members, member, detail, memberError)
    members[member.memberId + 1] = member
    narcMemberCount = narcMemberCount + 1
    if member.status == "decoded" then
      decodedMemberCount = decodedMemberCount + 1
    elseif member.status == "unknown" then
      unknownMemberCount = unknownMemberCount + 1
    elseif member.status == "decode-failed" then
      failedMemberCount = failedMemberCount + 1
    elseif member.status == "compression-unsupported" then
      unsupportedMemberCount = unsupportedMemberCount + 1
    else
      error("unrecognized resource member status: " .. tostring(member.status))
    end

    local key = selectionKey(fileId, member.memberId)
    if selectionSet[key] then
      if detail then
        details[#details + 1] = detail
      else
        Errors.raise(
          "APPDISCOVERY_RESOURCE_DETAIL_NOT_FOUND",
          "native inspection omitted a requested resource detail",
          { fileId = fileId, memberId = member.memberId }
        )
      end
      matchedSelections[key] = true
    end

    if member.compressionCandidate == "lz10" then
      gaps[#gaps + 1] = {
        kind = "decode_failed",
        fileId = fileId,
        memberId = member.memberId,
        format = "lz10",
        compressionCandidate = "lz10",
        error = memberError,
      }
    elseif member.status == "compression-unsupported" then
      gaps[#gaps + 1] = { kind = "unsupported_lz11", fileId = fileId, memberId = member.memberId }
    elseif member.status == "decode-failed" then
      gaps[#gaps + 1] = {
        kind = "decode_failed",
        fileId = fileId,
        memberId = member.memberId,
        format = member.kind,
        error = memberError,
      }
    end
  end

  for _, fileId in ipairs(fileIds) do
    local path = named[fileId]
    local inspected = assert(inspectNative({ kind = "file", fileId = fileId }))
    local size, sha1, magic = inspected.size, inspected.sha1, inspected.magic

    local kind = "file"
    if magic == "NARC" then
      local narc, narcErr = inspectNative({ kind = "narc", fileId = fileId })
      if narc then
        kind = "narc"
        local memberCount = narc.memberCount
        local members = {}
        for memberId = 0, memberCount - 1 do
          local memberResult = assert(inspectNative({
            kind = "member",
            fileId = fileId,
            memberId = memberId,
            detail = false,
          }))
          local member = {
            memberId = memberId,
            rawSize = memberResult.rawSize,
            rawSha1 = memberResult.rawSha1,
            compression = memberResult.compression,
            compressionCandidate = memberResult.compressionCandidate,
            decodedSize = memberResult.decodedSize,
            decodedSha1 = memberResult.decodedSha1,
            kind = memberResult.kind,
            status = memberResult.status,
            summary = memberResult.summary,
          }
          local detail
          if selectionSet[selectionKey(fileId, memberId)] then
            local detailResult = assert(inspectNative({
              kind = "member",
              fileId = fileId,
              memberId = memberId,
              detail = true,
            }))
            detail = {
              fileId = fileId,
              memberId = memberId,
              narcPath = detailResult.narcPath,
              kind = detailResult.kind,
              status = detailResult.status,
              compression = detailResult.compression,
              compressionCandidate = detailResult.compressionCandidate,
              rawSize = detailResult.rawSize,
              rawSha1 = detailResult.rawSha1,
              decodedSize = detailResult.decodedSize,
              decodedSha1 = detailResult.decodedSha1,
              payloadBasis = detailResult.payloadBasis,
              payload = detailResult.payload:getString(),
              payloadSize = detailResult.payloadSize,
              payloadSha1 = detailResult.payloadSha1,
              structure = detailResult.structure,
            }
          end
          appendMember(fileId, members, member, detail, memberResult.error)
        end
        narcs[#narcs + 1] = {
          fileId = fileId,
          path = path,
          size = size,
          sha1 = sha1,
          memberCount = memberCount,
          members = members,
        }
        narcPaths[#narcPaths + 1] = path
      else
        kind = "malformed-narc"
        enumerationComplete = false
        gaps[#gaps + 1] = {
          kind = "malformed_narc",
          fileId = fileId,
          path = path,
          error = narcErr and narcErr.message,
        }
      end
    end

    files[#files + 1] = { fileId = fileId, path = path, size = size, sha1 = sha1, magic = magic, kind = kind }
  end

  for _, selection in ipairs(selections) do
    local key = selectionKey(selection.fileId, selection.memberId)
    if not matchedSelections[key] then
      Errors.raise(
        "APPDISCOVERY_RESOURCE_DETAIL_NOT_FOUND",
        "requested resource detail does not identify a valid NARC member",
        { fileId = selection.fileId, memberId = selection.memberId }
      )
    end
  end

  table.sort(details, function(a, b)
    return a.fileId < b.fileId or (a.fileId == b.fileId and a.memberId < b.memberId)
  end)

  local mainImage = romImage:mainArm9()
  local narcIdCandidates = findNarcIdCandidates(mainImage, narcPaths)

  assert(
    decodedMemberCount + unknownMemberCount + failedMemberCount + unsupportedMemberCount == narcMemberCount,
    "resource member status census must reconcile"
  )

  return {
    schema = "g4-resource-evidence-1",
    files = files,
    narcs = narcs,
    narcIdCandidates = narcIdCandidates,
    gaps = gaps,
    details = details,
    coverage = {
      enumerationComplete = enumerationComplete,
      namedFileCount = #files,
      scannedFileCount = #files,
      narcCount = #narcs,
      narcMemberCount = narcMemberCount,
      decodedMemberCount = decodedMemberCount,
      unknownMemberCount = unknownMemberCount,
      failedMemberCount = failedMemberCount,
      unsupportedMemberCount = unsupportedMemberCount,
    },
  }
end

return ResourceCatalog
