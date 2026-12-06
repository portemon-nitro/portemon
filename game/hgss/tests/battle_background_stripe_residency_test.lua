-- BG3/stripe upload residency (F02): the battlefield painter captures its
-- scene image before the transition painter uploads the panel-slide
-- stripe in the same composition. The production preparation owner must
-- keep the two rasters in independent launch-local slots so the stripe
-- upload never releases the battlefield image, and each slot must
-- replace/release exactly once. No ROM: synthetic packed rasters drive
-- the real services closure and the real holder routing.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
local BattlePresentationAssets = require("game.hgss.src.battle.BattlePresentationAssets")
local BattlePresentationManifestFixture = require("tests.support.BattlePresentationManifestFixture")

local T = {}

local SHADOW_REGIONS = BattlePresentationManifestFixture.manifest().pictures.shadow.regions
local SCENE_KEY = "general/grass/day"

---@param fill string repeated byte filling the raster pixels
---@return table<string, unknown> synthetic packed raster with stable identity
local function raster(fill)
  return { width = 8, height = 8, pixels = string.rep(fill, 8 * 8 * 4) }
end

-- The real preparation services behind a minimal envelope: only the
-- fields the background/stripe upload and release paths touch.
---@param graphics table<string, unknown> injected host graphics
---@return table<string, unknown> production preparation services
local function productionServices(graphics)
  local envelope = {
    _cacheFs = {},
    _graphics = graphics,
    _images = {},
    _leases = {},
    _warmPinned = {},
    _pool = nil,
  }
  return FieldBattlePresentation._preparationServices(envelope)
end

function T.stripe_upload_keeps_the_captured_battlefield_image_alive()
  local graphics = FakeGraphics.new()
  local services = productionServices(graphics)
  local bgRaster = raster("b")
  local stripeRaster = raster("s")
  -- The production call sequence: prepare the battlefield first, then
  -- paint the transition stripe in the same composition.
  local bg = assert(services.background(bgRaster))
  local stripe = assert(services.stripeBackground(stripeRaster))
  Assert.isFalse(bg == stripe, "BG3 and the stripe resolve to distinct images")
  Assert.isFalse(bg.released, "the stripe upload releases no captured battlefield image")
  Assert.isFalse(stripe.released, "the fresh stripe image is live")
  -- Re-uploading an unchanged raster reuses its slot's image.
  Assert.isTrue(services.background(bgRaster) == bg, "an unchanged BG3 raster reuses its image")
  Assert.isTrue(services.stripeBackground(stripeRaster) == stripe, "an unchanged stripe raster reuses its image")
end

function T.background_and_stripe_replace_only_their_own_slot()
  local graphics = FakeGraphics.new()
  local services = productionServices(graphics)
  local bg = assert(services.background(raster("b")))
  local stripe = assert(services.stripeBackground(raster("s")))
  local bg2 = assert(services.background(raster("B")))
  Assert.isTrue(bg.released, "a BG3 replacement releases the previous BG3 image")
  Assert.isFalse(stripe.released, "a BG3 replacement leaves the stripe image alone")
  Assert.isFalse(bg2.released, "the replacement BG3 image is live")
  local stripe2 = assert(services.stripeBackground(raster("S")))
  Assert.isTrue(stripe.released, "a stripe replacement releases the previous stripe image")
  Assert.isFalse(bg2.released, "a stripe replacement leaves the BG3 image alone")
  Assert.isFalse(stripe2.released, "the replacement stripe image is live")
end

function T.background_and_stripe_release_independently_and_exactly_once()
  local graphics = FakeGraphics.new()
  local services = productionServices(graphics)
  local bg = assert(services.background(raster("b")))
  local stripe = assert(services.stripeBackground(raster("s")))
  services.release("battle-stripes")
  Assert.isTrue(stripe.released, "releasing the stripe slot releases the stripe image")
  Assert.equal(stripe.releaseCount, 1, "the stripe image releases exactly once")
  Assert.isFalse(bg.released, "releasing the stripe slot leaves BG3 alone")
  services.release("battle-stripes")
  Assert.equal(stripe.releaseCount, 1, "a second stripe release releases nothing again")
  services.release("battle-background")
  Assert.isTrue(bg.released, "releasing the BG3 slot releases the BG3 image")
  Assert.equal(bg.releaseCount, 1, "the BG3 image releases exactly once")
  services.release("battle-background")
  Assert.equal(bg.releaseCount, 1, "a second BG3 release releases nothing again")
end

function T.failed_replacement_preserves_the_live_slot_image()
  local graphics = FakeGraphics.new()
  local services = productionServices(graphics)
  local bgRaster = raster("b")
  local stripeRaster = raster("s")
  local bg = assert(services.background(bgRaster))
  local stripe = assert(services.stripeBackground(stripeRaster))
  -- A raster the driver rejects fails without adopting: the live image
  -- stays owned by its slot and the slot still resolves it.
  local failed, failure = services.background({ width = 8, height = 8, pixels = "too-short" })
  Assert.isNil(failed, "a rejected BG3 raster uploads no image")
  Assert.notNil(failure, "a rejected BG3 raster reports its cause")
  Assert.isFalse(bg.released, "a failed BG3 replacement keeps the live BG3 image")
  local same, sameFailure = services.background(bgRaster)
  Assert.isNil(sameFailure, "the live raster still resolves after a failed replacement")
  Assert.isTrue(same == bg, "the live BG3 image survives a failed replacement")
  local failedStripe, stripeFailure = services.stripeBackground({ width = 8, height = 8, pixels = "too-short" })
  Assert.isNil(failedStripe, "a rejected stripe raster uploads no image")
  Assert.notNil(stripeFailure, "a rejected stripe raster reports its cause")
  Assert.isFalse(stripe.released, "a failed stripe replacement keeps the live stripe image")
end

-- A strict services double modeling the production replacement contract:
-- each upload slot releases only its own previous image.
local function twoSlotServices()
  local services = { released = {} }
  local bgImage, stripeImage = nil, nil
  function services.prepare(_)
    return true
  end
  function services.drawable(_)
    return nil
  end
  function services.release(key)
    services.released[key] = (services.released[key] or 0) + 1
  end
  function services.background(nextRaster)
    if bgImage ~= nil then
      bgImage.released = true
    end
    bgImage = { released = false, raster = nextRaster }
    return bgImage
  end
  function services.stripeBackground(nextRaster)
    if stripeImage ~= nil then
      stripeImage.released = true
    end
    stripeImage = { released = false, raster = nextRaster }
    return stripeImage
  end
  return services
end

local function holderWith(services, launchId)
  return BattlePresentationAssets.new({
    assets = services,
    launchId = launchId or "stripe-residency-probe",
    sceneKey = SCENE_KEY,
    shadowRegions = SHADOW_REGIONS,
  })
end

function T.holder_routes_bg3_and_stripe_through_independent_slots()
  local services = twoSlotServices()
  local assets = holderWith(services)
  local bgRaster, stripeRaster = raster("b"), raster("s")
  -- The exact production call sequence: preparedBattlefield resolves the
  -- scene before the transition painter uploads the stripe.
  local bg = assert(assets:background(bgRaster))
  local stripe = assert(assets:stripeBackground(stripeRaster))
  Assert.isFalse(bg.released, "the stripe upload through the holder releases no battlefield image")
  Assert.isFalse(stripe.released, "the stripe image is live")
  -- Interleaved replacements invalidate only their own plane.
  local stripe2 = assert(assets:stripeBackground(raster("S")))
  Assert.isTrue(stripe.released, "a stripe replacement releases the previous stripe")
  Assert.isFalse(bg.released, "a stripe replacement leaves the holder's BG3 alone")
  local bg2 = assert(assets:background(raster("B")))
  Assert.isTrue(bg.released, "a BG3 replacement releases the previous BG3")
  Assert.isFalse(stripe2.released, "a BG3 replacement leaves the holder's stripe alone")
  Assert.isFalse(bg2.released and stripe2.released, "both current plane images stay live")
  assets:dispose()
  Assert.equal(services.released["battle-background"], 1, "teardown releases the BG3 slot exactly once")
  Assert.equal(services.released["battle-stripes"], 1, "teardown releases the stripe slot exactly once")
end

function T.holder_falls_back_to_the_shared_upload_without_a_stripe_slot()
  local services = twoSlotServices()
  services.stripeBackground = nil
  local assets = holderWith(services, "stripe-fallback-probe")
  local stripe = assets:stripeBackground(raster("s"))
  Assert.notNil(stripe, "a service without a stripe slot still uploads through the shared seam")
  assets:dispose()
end

return { tests = T }
