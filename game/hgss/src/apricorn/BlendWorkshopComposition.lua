-- The sole blend workshop application factory shared by the ordinary Bag
-- route and the registered ingredient-box route. Resolves the live service,
-- party, profile and display owners once per open and returns one complete
-- usable child; construction failure propagates before host input capture.

local BlendWorkshopScreenState = require("game.hgss.src.apricorn.BlendWorkshopScreenState")

---@class BlendWorkshopComposition
local BlendWorkshopComposition = {}

---@param runtime table<string, unknown> the owning field runtime
---@param opts { measureDisplay: (fun(): DisplayMeasurement), effect?: fun(sequence: string), standOfferIndex?: integer, overrides?: table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan> }
---@return table<string, unknown> the complete usable workshop child
function BlendWorkshopComposition.open(runtime, opts)
  assert(type(runtime) == "table", "the blend workshop factory needs its owning runtime")
  assert(type(opts) == "table", "the blend workshop factory requires its open options")
  local service = assert(runtime.martService, "the blend workshop factory borrows the live mart service")
  assert(type(service) == "table", "the blend workshop factory borrows the live mart service")
  local monService = assert(runtime.monService, "the blend workshop factory borrows the live mon service")
  assert(type(monService) == "table", "the blend workshop factory borrows the live mon service")
  local playerData = assert(runtime.playerData, "the blend workshop factory borrows the live player data")
  assert(type(playerData) == "table", "the blend workshop factory borrows the live player data")
  local profile = assert(playerData.profile, "the blend workshop factory borrows the live profile")
  assert(type(profile) == "table", "the blend workshop factory borrows the live profile")
  assert(type(opts.measureDisplay) == "function", "the blend workshop factory requires live display measurement")
  assert(opts.effect == nil or type(opts.effect) == "function", "the blend workshop factory effect is a function")
  assert(
    opts.standOfferIndex == nil
      or (type(opts.standOfferIndex) == "number" and opts.standOfferIndex % 1 == 0 and opts.standOfferIndex >= 0),
    "the blend workshop factory stand offer must be a nonnegative integer"
  )
  assert(opts.overrides == nil or type(opts.overrides) == "table", "the blend workshop factory overrides are a record")
  return BlendWorkshopScreenState.new({
    service = service,
    monService = monService,
    profile = profile,
    measureDisplay = opts.measureDisplay,
    effect = opts.effect,
    standOfferIndex = opts.standOfferIndex,
    overrides = opts.overrides,
  })
end

return BlendWorkshopComposition
