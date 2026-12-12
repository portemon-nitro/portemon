-- The sole ordinary field Safari area customizer factory: constructs
-- the retail policy controller over the detached personal set,
-- acquires the late-bound per-open lease, and builds the per-open
-- screen. Construction is exception safe: a failed open releases what
-- it acquired and raises the real cause before host input is captured.

local SafariAreaCustomizerController = require("game.hgss.src.safari.SafariAreaCustomizerController")
local SafariAreaCustomizerScreenState = require("game.hgss.src.safari.SafariAreaCustomizerScreenState")

---@class SafariAreaCustomizerComposition
local SafariAreaCustomizerComposition = {}

---@param runtime table<string, unknown> the owning field runtime
---@param request table<string, unknown> validated open request { set, objectsUnlocked, objectData, inputMode }
---@return table<string, unknown> the complete usable customizer screen
function SafariAreaCustomizerComposition.open(runtime, request)
  assert(type(runtime) == "table", "the customizer factory needs its owning runtime")
  assert(type(request) == "table", "the customizer factory requires its open request")
  local function playSequence(sequence)
    if runtime.audio ~= nil then
      runtime.audio:play(sequence)
    end
  end
  local controller = SafariAreaCustomizerController.new({
    set = request.set,
    objectsUnlocked = request.objectsUnlocked,
    objectData = request.objectData,
    inputMode = request.inputMode,
    effect = playSequence,
  })
  local binding = runtime._safariAreaCustomizerPreparation
  if type(binding) ~= "table" or type(binding.acquire) ~= "function" then
    controller:dispose()
    error("safari area customizer opens require the bound preparation seam", 0)
  end
  local okLease, lease = pcall(binding.acquire)
  if not okLease then
    controller:dispose()
    error(lease, 0)
  end
  assert(type(lease) == "table", "the preparation binding acquires a per-open lease")
  local function measureDisplay()
    return assert(runtime.presentationDisplay, "the customizer screen measures its display")
  end
  local overrides = runtime.presentationOverrides
  local customizerOverrides = nil
  if type(overrides) == "table" then
    customizerOverrides = overrides.safariAreaCustomizer
  end
  local promptShape = nil
  local uiManifest = runtime.uiManifest
  if type(uiManifest) == "table" and type(uiManifest.yesNoPrompt) == "table" then
    local shapes = uiManifest.yesNoPrompt.shapes
    if type(shapes) == "table" then
      promptShape = shapes.compact
    end
  end
  local okScreen, screen = pcall(SafariAreaCustomizerScreenState.new, {
    controller = controller,
    lease = lease,
    measureDisplay = measureDisplay,
    overrides = customizerOverrides,
    promptShape = promptShape,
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

return SafariAreaCustomizerComposition
