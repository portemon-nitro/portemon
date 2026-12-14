-- Assembles a synthetic RomFs-shaped object sufficient for a deterministic
-- FieldMapDataCompiler.compile of any catalog map: a zone-event member, a 1x1
-- map matrix that resolves every map id to one land member (the map matrix
-- header set is absent, so every cell defaults to the compiled map's own id),
-- and that land member carrying the test's BGS soundplate payload. Matches the
-- production romFs surface (resolvedNarc/openNarc/read/metadata/version), so
-- fixture tests behave like a real-dump compile without needing one, and the
-- fixture works identically whether the compiler resolves land data through
-- the map matrix or receives it some other way. Test-only.

local NB = require("tests.support.NitroBuilder")
local LandDataBuilder = require("tests.support.LandDataBuilder")
local ZoneEventsBuilder = require("tests.support.ZoneEventsBuilder")

local FieldMapDataFixture = {}

FieldMapDataFixture.LAND_MEMBER_ID = 244
FieldMapDataFixture.MATRIX_MEMBER_ID = 100
FieldMapDataFixture.EVENT_MEMBER_ID = 57
FieldMapDataFixture.SAFARI_MATRIX_MEMBER_ID = 212

-- A map-matrix member with no header/altitude sections, so MapMatrix
-- defaults every cell to the compiled map's id and selects the one land
-- member. The Safari matrix carries six inner slots at x=1..3, z=1..2, so
-- its fixture shape spans those coordinates instead of the shared 1x1.
function FieldMapDataFixture.matrixMember(landMemberId, width, height)
  local name = "mat1"
  local cells = {}
  for _ = 1, (width or 1) * (height or 1) do
    cells[#cells + 1] = NB.u16(landMemberId)
  end
  return NB.u8(width or 1)
    .. NB.u8(height or 1)
    .. NB.u8(0)
    .. NB.u8(0)
    .. NB.u8(#name)
    .. name
    .. table.concat(cells)
end

-- opts (all optional):
--   zoneEventsMember  raw zone-event member bytes (default an empty events record)
--   landBgsPayload    the land member's BGS/soundplate payload (default "")
--   landMemberId / matrixMemberId / eventMemberId
--   areaDataMember    raw 8-byte area-data member bytes served for any requested
--                       area member (default an outdoor record with light type 0)
--   fieldLightProfile source text of the field-light profile served for any
--                       field-light source path (default one valid record)
--   members           extra { alias = { memberId = bytes } } merged in
---@param opts table|nil
---@return table romFs
function FieldMapDataFixture.build(opts)
  opts = opts or {}
  local landMemberId = opts.landMemberId or FieldMapDataFixture.LAND_MEMBER_ID
  local matrixMemberId = opts.matrixMemberId or FieldMapDataFixture.MATRIX_MEMBER_ID
  local eventMemberId = opts.eventMemberId or FieldMapDataFixture.EVENT_MEMBER_ID

  -- The default area record selects no texture packs, no dynamic-texture
  -- animation, the outdoor area type, and light type 0. Every catalog map
  -- names its own area member; the shared 1x1 fixture serves the same bytes
  -- for any requested id so any map compiles, exactly like the zone-event
  -- and matrix members above.
  local defaultArea = NB.u16(0) .. NB.u16(0) .. NB.u16(0xFFFF) .. NB.u8(1) .. NB.u8(0)
  local areaBytes = opts.areaDataMember or defaultArea
  -- One valid field-light record block (CRLF): threshold, 4 light slots,
  -- 4 colours, then EOF. Served for any field-light source path the area
  -- record's light type resolves to.
  local defaultLight = table.concat({
    "0,",
    "1,11,11,11,-296,-296,-296,",
    "0,0,0,0,0,0,0,",
    "0,0,0,0,0,0,0,",
    "0,0,0,0,0,0,0,",
    "14,14,16,",
    "10,10,10,",
    "14,14,16,",
    "8,8,11,",
    "",
  }, "\r\n") .. "\r\nEOF\r\n"
  local lightText = opts.fieldLightProfile or defaultLight

  local members = {
    map_matrices = {
      [matrixMemberId] = FieldMapDataFixture.matrixMember(landMemberId),
      [FieldMapDataFixture.SAFARI_MATRIX_MEMBER_ID] = FieldMapDataFixture.matrixMember(landMemberId, 4, 3),
    },
    land_data = {
      [landMemberId] = LandDataBuilder.build({ bgsPayload = opts.landBgsPayload or "" }),
    },
    zone_events = { [eventMemberId] = opts.zoneEventsMember or ZoneEventsBuilder.build() },
    field_script_headers = { [opts.scriptHeaderMemberId or 618] = opts.scriptHeaderMember or "" },
    area_data = {},
    rock_smash_items = {},
    headbutt_encounters = {},
  }
  for alias, byId in pairs(opts.members or {}) do
    for memberId, bytes in pairs(byId) do
      members[alias] = members[alias] or {}
      members[alias][memberId] = bytes
    end
  end

  local romFs = {
    resolvedNarc = function(_, alias)
      if alias == "zone_events" then
        return {
          symbol = "NARC_fielddata_eventdata_zone_event",
          alias = "zone_events",
          narcId = 32,
          fileId = 99,
          path = "a/0/3/2",
        }
      end
      return { symbol = "NARC_" .. alias, alias = alias, narcId = 1, fileId = 1, path = "a/0/0/1" }
    end,
    openNarc = function(_, alias)
      local byId = assert(members[alias], "fixture has no archive " .. alias)
      return {
        memberCount = function()
          return 965
        end,
        readMember = function(_, memberId)
          -- Every catalog map names its own event and matrix members; the
          -- shared 1x1 fixture serves the same bytes for any requested id so
          -- any map compiles. The land member id, conversely, is the one the
          -- matrix references and must exist exactly.
          if alias == "zone_events" then
            return assert(members.zone_events[opts.eventMemberId or FieldMapDataFixture.EVENT_MEMBER_ID])
          end
          if alias == "map_matrices" then
            return byId[memberId] or assert(members.map_matrices[opts.matrixMemberId or FieldMapDataFixture.MATRIX_MEMBER_ID])
          end
          if alias == "field_script_headers" then
            return assert(members.field_script_headers[opts.scriptHeaderMemberId or 618])
          end
          if alias == "area_data" then
            return assert(byId[memberId] or areaBytes)
          end
          local bytes = byId[memberId]
          -- Maps without field-move encounters read the all-zero member.
          if bytes == nil and (alias == "rock_smash_items" or alias == "headbutt_encounters") then
            return string.rep("\0", 4)
          end
          assert(bytes, string.format("fixture %s has no member %d", alias, memberId))
          return bytes
        end,
      }
    end,
    read = function(_, fileId)
      return "synthetic-" .. tostring(fileId)
    end,
    readSourcePath = function(_, path)
      assert(
        path:sub(1, 9) == "data/area" or path:sub(1, 9) == "data/dun2",
        "fixture only serves field-light profiles, got " .. path
      )
      return lightText
    end,
    metadata = function()
      return { sha1 = "rom-sha" }
    end,
    version = function()
      return "heartgold"
    end,
  }
  return romFs
end

return FieldMapDataFixture
