-- Coverage projection wiring for saved-object props: the runtime
-- projection's prop descriptors convert to cell-local placements
-- on the live cell presentation at build, and a refresh after
-- placement/removal replaces the lane in the same step as the
-- permission overlay, without touching the base cell.

local Assert = require("tests.support.Assert")
local FieldCoverage = require("libs.hgss.src.world.FieldCoverage")

local T = {}

local function makeIndex()
  local cells = {}
  for z = 0, 2 do
    for x = 0, 4 do
      local index = z * 5 + x
      cells[#cells + 1] = {
        matrixMemberId = 212,
        index = index,
        x = x,
        z = z,
        origin = { x = x * 32, y = ((x + z) % 2) * 0.5, z = z * 32 },
        mapHeaderId = 60,
        altitude = (x + z) % 2,
        landDataMemberId = 1,
        areaDataMemberId = 1,
        file = "cell/" .. index,
      }
    end
  end
  return {
    schema = "g4-field-cell-index-v2",
    matrices = { { matrixMemberId = 212, width = 5, height = 3, cells = cells } },
  }
end

function T.projection_drives_the_presentation_lane_at_build_and_refresh()
  -- The anchor cell (1,1) projects one bench prop; the mutable
  -- projection fact stands in for the committed record set.
  local projected = {
    props = {
      {
        objectId = 12,
        modelKey = "saf_eo01",
        x = 5,
        y = 2,
        z = 10,
        width = 2,
        height = 1,
        translation = { x = 16 * 5 + 8 * 2 - 0x100, y = 2, z = 16 * 10 + 8 * 1 - 0x100 },
      },
    },
    permissions = { ["5:10"] = 0x8023 },
  }
  local laneCalls = {}
  local overridesSeen = {}
  local retainedOverrides = nil
  local releases = 0
  local function loadCell(descriptor)
    local overrides = nil
    local runtime = {
      key = descriptor.x .. ":" .. descriptor.z,
      x = descriptor.x,
      z = descriptor.z,
      altitude = descriptor.altitude,
      collision = {
        setPermissionOverrides = function(_, nextOverrides)
          overrides = nextOverrides
          if descriptor.x == 1 and descriptor.z == 1 then
            retainedOverrides = nextOverrides
            overridesSeen[#overridesSeen + 1] = nextOverrides
          end
        end,
        containsLocal = function()
          return true
        end,
      },
      terrain = {
        plates = {
          { id = 0, minX = 0, maxX = 32, minZ = 0, maxZ = 32, normal = { x = 0, y = 1, z = 0 }, distance = 0 },
        },
        artifact = { source = { bdhcSha1 = descriptor.file } },
      },
      presentation = {
        safariEnrolled = true,
        replaceSafariProps = function(_, placements)
          if descriptor.x == 1 and descriptor.z == 1 then
            laneCalls[#laneCalls + 1] = placements
          end
        end,
        release = function() end,
      },
      release = function()
        releases = releases + 1
      end,
    }
    return runtime
  end
  local coverage = FieldCoverage.new({
    matrixMemberId = 212,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = loadCell,
    cellProjection = function(descriptor)
      if descriptor.x == 1 and descriptor.z == 1 then
        return projected
      end
      return nil
    end,
  })

  Assert.equal(#laneCalls, 1, "the build applies the projected lane to the cell presentation")
  Assert.equal(#laneCalls[1], 1, "one placement derives per projected prop")
  Assert.equal(laneCalls[1][1].modelKey, "saf_eo01", "the placement carries the gendered model key")
  local transform = laneCalls[1][1].transform
  -- Cell (1,1) origin height is ((1+1)%2)*0.5 = 0; native folds /16.
  Assert.equal(transform[13], (16 * 5 + 8 * 2 - 0x100) / 16, "placement x folds native units per tile")
  Assert.equal(transform[14], 2, "placement y is relative to the cell origin height")
  Assert.equal(transform[15], (16 * 10 + 8 * 1 - 0x100) / 16, "placement z folds native units per tile")
  Assert.equal(retainedOverrides["5:10"], 0x8023, "the permission overlay lands with the lane")

  projected = nil
  coverage:refreshSafariProjection()
  Assert.equal(#laneCalls, 2, "the refresh re-derives the lane after removal")
  Assert.equal(#laneCalls[2], 0, "removal clears the presentation lane")
  Assert.isNil(retainedOverrides, "the refresh drops the permission overlay with the prop")

  coverage:release()
  Assert.isTrue(releases > 0, "cells release exactly through the coverage owner")
end

return { tests = T }
