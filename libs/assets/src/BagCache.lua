-- Readiness and paths for the derived field-bag presentation cache. The bag
-- class is one independently rebuildable derived class (manifest, pane and
-- sprite images, registration markers, semantic text, hero models with
-- pocket-indexed animation states): changing
-- the bag compilers must not disturb the raw ROM dump or any other compiled
-- class. A class is ready only when the completion marker matches exactly
-- and the manifest plus every referenced artifact is present with the
-- expected schema, so a partial build never reads as complete. Item icons
-- stay in the item class; the bag manifest references no icon pixels.
-- Paths are cache-relative; all IO goes through a CacheFs.

---@class BagCache
local BagCache = {}

local Contract = require("libs.assets.src.DerivedAssetContract")
local BagAssetSchema = require("libs.assets.src.BagAssetSchema")
local ModelAsset = require("libs.assets.src.model.ModelAsset")

BagCache.FORMAT = Contract.bag.cacheFormat
BagCache.SCHEMA = Contract.bag.schema

local DATA_DIR = "data/generated/bag"
local ASSET_DIR = "assets/generated/bag"

function BagCache.dir()
  return DATA_DIR
end
function BagCache.assetDir()
  return ASSET_DIR
end
function BagCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end
function BagCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end
function BagCache.markerPath()
  return DATA_DIR .. "/complete"
end

function BagCache.marker(romSha1, depHash)
  return string.format("%s:%s:%s", BagCache.FORMAT, romSha1, depHash)
end

-- Every cache-relative path the manifest references: pane/sprite images
-- plus each hero model's geometry and textures. The manifest must already
-- be accepted by its owning boundary (publication or readiness); traversal
-- never re-audits the contract itself.
---@param manifest table<string, unknown>
---@return string[]
function BagCache.referencedPaths(manifest)
  local paths = {}
  local function addVisual(visual)
    assert(type(visual) == "table", "bag manifest visual is malformed")
    assert(type(visual.image) == "string", "bag manifest visual carries one realized image")
    paths[#paths + 1] = visual.image
  end
  local function addImage(ref)
    assert(type(ref) == "table" and type(ref.image) == "string", "bag manifest image reference is malformed")
    paths[#paths + 1] = ref.image
  end
  local hero = manifest.hero
  addImage(hero.background.male)
  addImage(hero.background.female)
  paths[#paths + 1] = hero.description.frame.image
  addImage(hero.moveSummary.background)
  for _, gender in ipairs({ "male", "female" }) do
    for _, path in ipairs(ModelAsset.referencedPaths(hero.model[gender])) do
      paths[#paths + 1] = path
    end
  end
  local interactive = manifest.interactive
  addVisual(interactive.sale.confirm.visual)
  addVisual(interactive.sale.cancel.visual)
  for _, pocket in ipairs(BagAssetSchema.POCKETS) do
    addVisual(interactive.backgrounds.browse[pocket].base)
    for _, patch in ipairs(interactive.backgrounds.browse[pocket].rows) do
      addVisual(patch)
    end
  end
  for _, state in ipairs({ "actionOverlay", "quantityOverlay", "saleOverlay" }) do
    for _, pocket in ipairs(BagAssetSchema.POCKETS) do
      addVisual(interactive.backgrounds[state][pocket])
    end
  end
  for _, pocket in ipairs(BagAssetSchema.POCKETS) do
    for count = 0, 6 do
      addVisual(interactive.backgrounds.move[pocket][count])
    end
    addVisual(interactive.backgrounds.moveMarker.images[pocket].low)
    addVisual(interactive.backgrounds.moveMarker.images[pocket].high)
  end
  for _, pocket in ipairs(BagAssetSchema.POCKETS) do
    for _, visual in ipairs(interactive.backgrounds.browse[pocket]) do
      addVisual(visual)
    end
  end
  addVisual(interactive.feedback.actionFace.normal)
  addVisual(interactive.feedback.actionFace.selected)
  addVisual(interactive.feedback.cancelFace.normal)
  addVisual(interactive.feedback.cancelFace.selected)
  addVisual(interactive.feedback.quantityConfirm.normal)
  addVisual(interactive.feedback.quantityConfirm.selected)
  for _, key in ipairs({ "unchanged", "changed" }) do
    for _, frame in ipairs(assert(interactive.moveTransition[key], "bag manifest carries its move clips").frames) do
      addVisual(frame)
    end
  end
  addVisual(interactive.moveCursor.original)
  addVisual(interactive.moveCursor.candidate)
  for _, pocket in ipairs(BagAssetSchema.POCKETS) do
    addVisual(interactive.pocketTabs.strips[pocket])
  end
  for _, pocket in ipairs({ "items", "berries" }) do
    addVisual(interactive.pocketTabs.singlePocketStrips[pocket])
  end
  addVisual(interactive.focus.tabs.visual)
  addVisual(interactive.focus.items.visual)
  addVisual(interactive.focus.cancel.visual)
  addVisual(interactive.focus.actions.visual)
  for _, frame in ipairs(assert(interactive.selectionEntry, "bag manifest carries its selection entry").frames) do
    addVisual(frame)
  end
  addVisual(assert(interactive.pageArrows.previous.visual, "bag manifest carries its previous page arrow"))
  addVisual(assert(interactive.pageArrows.next.visual, "bag manifest carries its next page arrow"))
  addVisual(interactive.overlays.actionMenu.face)
  addVisual(interactive.overlays.quantity.visuals.increment.normal)
  addVisual(interactive.overlays.quantity.visuals.increment.pressed)
  addVisual(interactive.overlays.quantity.visuals.decrement.normal)
  addVisual(interactive.overlays.quantity.visuals.decrement.pressed)
  addVisual(interactive.overlays.quantity.confirm.visual)
  addVisual(interactive.overlays.quantity.cancel.visual)
  addVisual(interactive.feedback.quantityCancel.normal)
  addVisual(interactive.feedback.quantityCancel.selected)
  addVisual(interactive.feedback.pagePrevious.normal)
  addVisual(interactive.feedback.pagePrevious.selected)
  addVisual(interactive.feedback.pageNext.normal)
  addVisual(interactive.feedback.pageNext.selected)
  addImage(interactive.itemSlots.registration.slot1)
  addImage(interactive.itemSlots.registration.slot2)
  return paths
end

-- True only when the marker is exact, the persisted manifest still satisfies
-- the current consumer-safe contract, and every referenced artifact is
-- present. Publication proved the staged bytes, not that the live files
-- remain intact, so readiness revalidates the persisted structure before
-- provenance and path closure checks.
function BagCache.isReady(cacheFs, expectedMarker)
  local marker = cacheFs:read(BagCache.markerPath())
  if
    type(marker) ~= "string"
    or type(expectedMarker) ~= "string"
    or marker ~= expectedMarker
    or marker:sub(1, #BagCache.FORMAT + 1) ~= BagCache.FORMAT .. ":"
  then
    return false
  end
  local manifest = cacheFs:loadLua(BagCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= BagCache.SCHEMA then
    return false
  end
  if not BagAssetSchema.isValidManifest(manifest) then
    return false
  end
  local provenance = cacheFs:loadLua(BagCache.provenancePath())
  if
    type(provenance) ~= "table"
    or provenance.cacheFormat ~= BagCache.FORMAT
    or provenance.schema ~= BagCache.SCHEMA
  then
    return false
  end
  local paths = BagCache.referencedPaths(manifest)
  for _, path in ipairs(paths) do
    if not cacheFs:exists(path, "file") then
      return false
    end
  end
  return true
end

function BagCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(BagCache.manifestPath())
  assert(type(manifest) == "table" and manifest.schema == BagCache.SCHEMA, "bag manifest is unavailable")
  return manifest
end

return BagCache
