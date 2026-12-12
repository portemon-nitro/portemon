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
        prepareSafariProps = function(_, placements)
          return {
            adopt = function()
              if descriptor.x == 1 and descriptor.z == 1 then
                laneCalls[#laneCalls + 1] = placements
              end
            end,
          }
        end,
        replaceSafariProps = function(self, placements)
          return self:prepareSafariProps(placements).adopt()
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
  -- Cell (1,1) origin height is ((1+1)%2)*0.5 = 0; native folds /16,
  -- including the stored native height (record y=2 is 2/16 of a tile).
  Assert.equal(transform[13], (16 * 5 + 8 * 2 - 0x100) / 16, "placement x folds native units per tile")
  Assert.equal(transform[14], 2 / 16, "placement y folds the native stored height per tile")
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

-- A failure preparing the second cell refuses the whole refresh
-- before any cell adopts: no cell describes the new object set
-- after a refused refresh, and no prior lane is rebuilt to roll
-- back to -- it was never touched.
function T.refresh_rolls_back_every_cell_when_a_later_cell_fails()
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
        translation = { x = -160, y = 2, z = -88 },
      },
    },
    permissions = { ["5:10"] = 0x8023 },
  }
  local priorProps = {}
  local priorOverrides = { ["1:1"] = 0x8023 }
  local laneCalls = {}
  local adoptCalls = {}
  local function fakeCell(x, z, failOnRefresh)
    local overrides = priorOverrides
    local cell
    cell = {
      x = x,
      z = z,
      origin = { x = x * 32, y = 0, z = z * 32 },
      safariProps = priorProps,
      collision = {
        permissionOverrides = priorOverrides,
        containsLocal = function()
          return true
        end,
        setPermissionOverrides = function(_, nextOverrides)
          overrides = nextOverrides
          cell.collision.permissionOverrides = nextOverrides
        end,
      },
      presentation = {
        safariEnrolled = true,
        prepareSafariProps = function(_, placements)
          laneCalls[#laneCalls + 1] = { cell = cell, placements = placements }
          if failOnRefresh then
            error("injected lane failure", 0)
          end
          return {
            adopt = function()
              adoptCalls[#adoptCalls + 1] = cell
            end,
          }
        end,
        replaceSafariProps = function(self, placements)
          return self:prepareSafariProps(placements).adopt()
        end,
      },
    }
    cell.currentOverrides = function()
      return overrides
    end
    return cell
  end
  local coverage = FieldCoverage.new({
    matrixMemberId = 212,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      local cell = fakeCell(descriptor.x, descriptor.z, false)
      cell.key = descriptor.x .. ":" .. descriptor.z
      cell.terrain = {
        plates = {
          { id = 0, minX = 0, maxX = 32, minZ = 0, maxZ = 32, normal = { x = 0, y = 1, z = 0 }, distance = 0 },
        },
        artifact = { source = { bdhcSha1 = descriptor.file } },
      }
      cell.release = function() end
      return cell
    end,
    cellProjection = function()
      return projected
    end,
  })
  local first = fakeCell(0, 0, false)
  local failing = fakeCell(9, 9, true)
  coverage.cells["0:0"] = first
  coverage.cells["9:9"] = failing
  local adoptsBeforeRefresh = #adoptCalls
  local ok, failure = pcall(function()
    coverage:refreshSafariProjection()
  end)
  Assert.isFalse(ok, "a failing lane refuses the whole refresh: " .. tostring(failure))
  Assert.isTrue(
    tostring(failure):find("injected lane failure", 1, true) ~= nil,
    "the primary lane failure survives the rollback"
  )
  Assert.equal(first.collision.permissionOverrides, priorOverrides, "the first cell keeps its prior permission overlay")
  Assert.equal(first.safariProps, priorProps, "the first cell keeps its prior prop descriptors")
  Assert.equal(#adoptCalls, adoptsBeforeRefresh, "no prepared lane adopts when a later cell fails preparation")
  Assert.equal(failing.collision.permissionOverrides, priorOverrides, "the failing cell keeps its prior overlay")
  Assert.equal(failing.safariProps, priorProps, "the failing cell keeps its prior descriptors")
  coverage:release()
end

-- Staged pending runtimes refresh with the resident cells instead of
-- publishing the previous object set when they finish staging.
function T.refresh_reaches_staged_pending_cells()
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
        translation = { x = -160, y = 2, z = -88 },
      },
    },
    permissions = { ["5:10"] = 0x8023 },
  }
  local coverage = FieldCoverage.new({
    matrixMemberId = 212,
    index = makeIndex(),
    anchorX = 1,
    anchorZ = 1,
    loadCell = function(descriptor)
      return {
        key = descriptor.x .. ":" .. descriptor.z,
        x = descriptor.x,
        z = descriptor.z,
        altitude = descriptor.altitude,
        collision = {
          setPermissionOverrides = function() end,
          containsLocal = function()
            return true
          end,
        },
        terrain = { plates = {}, artifact = { source = { bdhcSha1 = descriptor.file } } },
        release = function() end,
      }
    end,
    cellProjection = function(descriptor)
      if descriptor.x == 1 and descriptor.z == 1 then
        return projected
      end
      return nil
    end,
  })
  local pendingOverrides = nil
  local pendingRuntime = {
    x = 1,
    z = 1,
    origin = { x = 32, y = 0, z = 32 },
    collision = {
      setPermissionOverrides = function(_, nextOverrides)
        pendingOverrides = nextOverrides
      end,
    },
  }
  coverage.pendingPrefetches[#coverage.pendingPrefetches + 1] = { runtime = pendingRuntime, cellKey = "1:1" }
  coverage:refreshSafariProjection()
  Assert.equal(pendingRuntime.safariProps, projected.props, "the staged runtime gains the new prop descriptors")
  Assert.equal(pendingOverrides, projected.permissions, "the staged runtime gains the new permission overlay")
  coverage:release()
end

return { tests = T }
