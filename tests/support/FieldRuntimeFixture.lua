-- Supplies the date, asset-preparation, input and reflection collaborators required by
-- FieldRuntime-only test doubles.

local AssetNeedsRegistry = require("libs.hgss.src.field.AssetNeedsRegistry")

local FieldRuntimeFixture = {}

function FieldRuntimeFixture.withApricornDateOwner(runtime)
  runtime.localClock = runtime.localClock
    or {
      nowLocal = function()
        return { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
      end,
    }
  runtime.assetNeeds = runtime.assetNeeds or AssetNeedsRegistry.new()
  runtime.martService = runtime.martService
    or {
      processApricornDate = function()
        return { advanced = false }
      end,
      noteAprijuiceSteps = function() end,
    }
  -- The fixed tick samples the live input owner; a double that models no player
  -- input answers the production snapshot record with no held or fresh edges.
  runtime.input = runtime.input
    or {
      snapshot = function()
        return { heldDirection = nil, actionDown = false, cancelDown = false, menuDown = false }
      end,
    }
  -- Reflections observe the objects a field double does not model.
  runtime.fieldReflections = runtime.fieldReflections or { updateField = function() end }
  -- Actor residency resolves through the runtime's own session map; merge
  -- per field so doubles that already own an actors table (for disposal or
  -- residency guards) still answer the production lookup.
  runtime.actors = runtime.actors or {}
  runtime.actors.activeMap = runtime.actors.activeMap or function()
    return runtime.session.currentMap
  end
  -- The fixed tick brackets the session tick with the map-entry settle
  -- edge; a double that models no entry rests inactive (doubles that own
  -- entry state provide their controller and keep it).
  if runtime.session ~= nil and runtime.session.mapEntryController == nil then
    runtime.session.mapEntryController = {
      isActive = function()
        return false
      end,
    }
  end
  return runtime
end

-- World-swap and warp doubles exercise the ownership transaction without
-- weather or flash presentation: the effective-weather application and the
-- flash-darkness capture/retire hooks are presentation side effects with
-- their own suites, so these doubles answer them as no-ops.
---@param runtime table FieldRuntime double under construction
---@return table runtime
function FieldRuntimeFixture.withSwapPresentationNoops(runtime)
  function runtime:_applyEffectiveWeather() end
  function runtime:_retireFlashDarkness() end
  function runtime:_captureFlashDarknessCameraOffset() end
  return runtime
end

return FieldRuntimeFixture
