-- The sole ordinary field Safari decoration factory: constructs the
-- retail policy controller over the resolved placement facts,
-- acquires the late-bound per-open lease, and builds the per-open
-- screen. Construction is exception safe: a failed open releases what
-- it acquired and raises the real cause before host input is captured.

local SafariDecorationController = require("game.hgss.src.safari.SafariDecorationController")
local SafariDecorationScreenState = require("game.hgss.src.safari.SafariDecorationScreenState")

---@class SafariDecorationComposition
local SafariDecorationComposition = {}

---@param runtime table<string, unknown> the owning field runtime
---@param request table<string, unknown> validated open request { objects, slotsLeft, surfing, spots, cursorPos, gender, inputMode }
---@return table<string, unknown> the complete usable decoration screen
function SafariDecorationComposition.open(runtime, request)
  assert(type(runtime) == "table", "the decoration factory needs its owning runtime")
  assert(type(request) == "table", "the decoration factory requires its open request")
  local function playSequence(sequence)
    if runtime.audio ~= nil then
      runtime.audio:play(sequence)
    end
  end
  local promptSection = assert(runtime.uiManifest, "the decoration screen requires the field UI manifest").yesNoPrompt
  assert(type(promptSection) == "table", "the field UI manifest carries the compact prompt shape")
  local promptShapes = promptSection.shapes
  assert(type(promptShapes) == "table", "the field UI manifest carries the compact prompt shape")
  local promptShape = assert(promptShapes.compact, "the field UI manifest carries the compact prompt shape")
  --[[@as table<string, unknown>]]
  local controller = SafariDecorationController.new({
    objects = request.objects,
    slotsLeft = request.slotsLeft,
    surfing = request.surfing,
    spots = request.spots,
    cursorPos = request.cursorPos,
    inputMode = request.inputMode,
    promptShape = promptShape,
    effect = playSequence,
  })
  local binding = runtime._safariDecorationPreparation
  if type(binding) ~= "table" or type(binding.acquire) ~= "function" then
    controller:dispose()
    error("safari decoration opens require the bound preparation seam", 0)
  end
  local okLease, lease = pcall(binding.acquire)
  if not okLease then
    controller:dispose()
    error(lease, 0)
  end
  assert(type(lease) == "table", "the preparation binding acquires a per-open lease")
  local function measureDisplay()
    return assert(runtime.presentationDisplay, "the decoration screen measures its display")
  end
  local overrides = runtime.presentationOverrides
  local decorationOverrides = nil
  if type(overrides) == "table" then
    decorationOverrides = overrides.safariDecoration
  end
  local okScreen, screen = pcall(SafariDecorationScreenState.new, {
    controller = controller,
    lease = lease,
    measureDisplay = measureDisplay,
    overrides = decorationOverrides,
    objects = request.objects,
    gender = request.gender,
  })
  if not okScreen then
    local okRelease, releaseFailure = pcall(lease.release, lease)
    controller:dispose()
    if not okRelease then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    if releaseFailure ~= nil then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    error(screen, 0)
  end
  return screen
end

return SafariDecorationComposition
