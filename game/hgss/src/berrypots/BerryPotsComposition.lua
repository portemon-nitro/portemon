-- The sole Berry Pots factory shared by both entry routes: the
-- nested Bag child and the registered direct application. Each open
-- demands the planter assets, acquires the late-bound per-open
-- preparation lease, creates two fresh private Bag cursors (one per
-- pocket, owned by this open only), and builds the per-open screen
-- over the live domain, Bag, clock, and audio owners. Construction
-- is exception safe: a failed open releases what it acquired and
-- raises the real cause. The screen's taken-result disposal publishes
-- the shared input modality on both routes after close.

local BagCache = require("libs.assets.src.BagCache")
local BagCursor = require("libs.hgss.src.items.BagCursor")
local BagScreenState = require("game.hgss.src.field.BagScreenState")
local BerryPotsScreenState = require("game.hgss.src.berrypots.BerryPotsScreenState")
local TextSpeedPolicy = require("libs.hgss.src.ui.TextSpeedPolicy")

---@class BerryPotsComposition
local BerryPotsComposition = {}

-- The nut name a status message prints for one berry: the catalog
-- item name without its trailing berry word.
---@param catalog table<string, unknown>
---@param itemKey string
---@return string
local function nutName(catalog, itemKey)
  local name = assert(catalog:item(itemKey).name, "catalog items carry their display name")
  if name:sub(-6) == " Berry" then
    return name:sub(1, -7)
  end
  return name
end

-- The initial lease projection: every pot's berry/yield/mulch with
-- display strings resolved once from the live catalog.
---@param pots table<string, unknown>
---@param catalog table<string, unknown>
---@return table<string, unknown> projection
local function initialProjection(pots, catalog)
  local entries = {}
  for index = 0, 3 do
    local pot = pots:pot(index)
    local entry = {
      berryKey = pot.berryKey,
      yield = pot.yield,
      mulchKey = pot.mulchKey,
    }
    if pot.berryKey ~= false then
      entry.berryName = nutName(catalog, pot.berryKey)
    end
    if pot.mulchKey ~= false then
      entry.mulchName = catalog:item(pot.mulchKey).name
    end
    entries[index + 1] = entry
  end
  return { pots = entries }
end

---@param runtime table<string, unknown> the owning field runtime
---@param request table<string, unknown> validated open request { origin, inputMode? }
---@return table<string, unknown> the complete usable planter screen
function BerryPotsComposition.open(runtime, request)
  assert(type(runtime) == "table", "the planter factory needs its owning runtime")
  assert(type(request) == "table", "the planter factory requires its open request")
  local origin = assert(request.origin, "the planter factory requires its entry origin")
  assert(origin == "bag" or origin == "registered", "the planter factory opens from the bag or the registered slot")

  local pots = assert(runtime.berryPots, "the planter factory borrows the live pot domain")
  assert(type(pots.pot) == "function", "the planter factory borrows the live pot domain")
  local bag = assert(runtime.bagService, "the planter factory borrows the live Bag")
  assert(type(bag.catalog) == "function", "the planter factory borrows the live Bag")
  local clock = assert(runtime.localClock, "the planter factory borrows the civil clock")
  assert(type(clock.nowLocal) == "function", "the planter factory borrows the civil clock")
  local audio = runtime.audio or (runtime.scriptHosts and runtime.scriptHosts.audio)
  assert(
    audio ~= nil
      and type(audio.play) == "function"
      and type(audio.stopSequenceWithFade) == "function"
      and type(audio.playFanfare) == "function"
      and type(audio.isFanfarePlaying) == "function",
    "the planter factory borrows its audio owner"
  )
  local derivedAssets = assert(runtime.derivedAssets, "the planter factory demands through the semantic asset host")
  assert(
    type(derivedAssets.requestBerryPots) == "function",
    "the planter factory demands through the semantic asset host"
  )
  -- Demand the planter family before anything shows; the lease awaits
  -- complete readiness per tick, this first demand only enrolls it.
  derivedAssets.requestBerryPots("required")

  local catalog = bag:catalog()
  local binding = runtime._berryPotsPreparation
  if type(binding) ~= "table" or type(binding.acquire) ~= "function" then
    error("planter opens require the bound preparation seam", 0)
  end
  local okLease, lease = pcall(binding.acquire, initialProjection(pots, catalog))
  if not okLease then
    error(lease, 0)
  end
  assert(type(lease) == "table", "the preparation binding acquires a per-open lease")

  local function publishMode(mode)
    runtime.menuInputMode = mode
  end

  local okScreen, screen = pcall(function()
    local function measureDisplay()
      return assert(runtime.presentationDisplay, "the planter screen measures its display")
    end
    local bagManifest =
      BagCache.loadManifest(assert(runtime.cacheFs, "the planter Bag child borrows the version cache"))
    local uiManifest = assert(runtime.uiManifest, "the planter Bag child borrows the field UI manifest")
    local monCatalog = assert(runtime.monCatalog, "the planter Bag child borrows the mon catalog")
    local playerData = assert(runtime.playerData, "the planter factory borrows the player data")
    local profile = assert(playerData.profile, "the planter factory borrows the player profile")
    assert(type(profile.name) == "string", "the planter factory borrows the player profile")
    local heroGender = profile.gender == 0 and "male" or "female"
    local playerOptions = assert(playerData.options, "the planter Bag child resolves its text policy")
    local textPolicy =
      TextSpeedPolicy.forSpeed(assert(playerOptions.textSpeed, "the planter Bag child resolves its text policy"))
    local function playSequence(sequence)
      audio:play(sequence)
    end

    local cursors = {}
    for _, pocket in ipairs({ "items", "berries" }) do
      local cursor = BagCursor.new()
      cursor:setPocket(pocket)
      cursors[pocket] = cursor
    end
    local function makeBagChild(pocket, cursor)
      return BagScreenState.new({
        service = bag,
        cursor = cursor,
        manifest = bagManifest,
        uiManifest = uiManifest,
        monCatalog = monCatalog,
        heroGender = heroGender,
        playerName = profile.name,
        measureDisplay = measureDisplay,
        context = "berry_pots",
        berryPotsPocket = pocket,
        effect = playSequence,
        textPolicy = textPolicy,
      })
    end

    local function berryName(itemKey)
      return nutName(catalog, itemKey)
    end
    return BerryPotsScreenState.new({
      pots = pots,
      bag = bag,
      clock = clock,
      audio = audio,
      lease = lease,
      makeBagChild = makeBagChild,
      cursors = cursors,
      measureDisplay = measureDisplay,
      inputMode = request.inputMode or runtime.menuInputMode,
      publishMode = publishMode,
      berryName = berryName,
    })
  end)
  if not okScreen then
    local okRelease, releaseFailure = pcall(lease.release, lease)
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

return BerryPotsComposition
