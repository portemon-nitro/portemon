-- Composes one companion screen over a walker session and its scoped
-- visual preparation, in either publication context. Standalone opening
-- borrows the selected epoch's CPU runtime behind its own GPU pool (the
-- Main Menu pattern: the pool lifetime never overlaps a field's); the
-- live field child borrows the field's shared pool at preparation time
-- instead, and borrows the field's Storage renderer for the box picker
-- where the standalone route composes its own. The session itself is
-- composed by the caller (offline in the standalone route, live-borrowed
-- in the field) and is never closed here: its owner closes it.

local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local MonCache = require("libs.assets.src.MonCache")
local MonCatalog = require("libs.mons.src.MonCatalog")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local MonIconAssetProvider = require("libs.hgss.src.presentation.MonIconAssetProvider")
local PcCache = require("libs.assets.src.PcCache")
local PcStorageRenderer = require("libs.hgss.src.ui.PcStorageRenderer")
local PokewalkerDevice = require("game.hgss.src.pokewalker.PokewalkerDevice")
local PokewalkerScreen = require("game.hgss.src.pokewalker.PokewalkerScreen")
local PokewalkerVisuals = require("game.hgss.src.pokewalker.PokewalkerVisuals")

---@class PokewalkerCompositionOptions
---@field versionId string?
---@field cacheFs table<string, unknown> selected epoch's installed generated view
---@field assetRuntime table<string, unknown>? borrowed selected CPU runtime
---@field session PokewalkerSession the composed walker session
---@field stepSource PokewalkerStepSource? borrowed installation step source
---@field nativeWalker table<string, unknown>? borrowed native shortcut adapter
---@field origin string? "title"|"shortcut"|"pc"|"field"
---@field measureDisplay fun(): DisplayMeasurement fresh host display facts the fixed device pane is placed in
---@field onResult fun(result: table<string, unknown>)?
---@field imagePool MenuImageScopePool? precomposed shared pool (live field)
---@field derivedAssets table<string, unknown>? semantic derived-asset host for icon-page demands
---@field graphics table<string, unknown>?
---@field walkerIcons PokewalkerWalkerIcon[]? catalog walker icon records (loaded from cacheFs when absent)
---@field audio { playMenuCue: fun(kind: string) }? borrowed cue callback (standalone route)
---@field lcd table<string, unknown>? catalog LCD art family (loaded from cacheFs when absent)
---@field scores table<integer, table<string, unknown>>? catalog scores (loaded from cacheFs when absent)
---@field catalog table<string, unknown>? full walker manifest (loaded from cacheFs when absent)
---@field names { monCatalog: table<string, unknown>?, itemCatalog: table<string, unknown>? }? localized name catalogs (loaded from cacheFs when absent)
---@field audioHost { audio: table<string, unknown>, sound: table<string, unknown> }? host audio namespaces for score output
---@field audioMuted boolean? explicit no-score setting for activity scores
---@field devicePreferences table<string, function>? borrowed installation-wide device port; a committed volume of zero maps to the explicit no-score setting when audioMuted is absent

---@class PokewalkerComposition
local PokewalkerComposition = {}

---@param opts PokewalkerCompositionOptions
---@return PokewalkerScreen
local function openScreen(opts)
  assert(type(opts) == "table", "the companion composition requires options")
  assert(type(opts.session) == "table", "the companion composition requires a walker session")
  local pool = opts.imagePool
  local ownsPool = false
  -- CPU-converted frames realize against the actual graphics backend:
  -- default to the host namespace when the caller composed none (the
  -- live field injects its own at preparation time).
  local graphics = opts.graphics
  if graphics == nil and type(_G.love) == "table" and type(_G.love.graphics) == "table" then
    graphics = _G.love.graphics
  end
  local iconProvider = nil
  local textRenderer = nil
  local cacheFs = assert(opts.cacheFs, "the companion composition reads the selected generated view")
  local pcManifest = PcCache.loadManifest(cacheFs)
  local runtime = opts.assetRuntime
  if pool == nil and type(runtime) == "table" then
    local queue = runtime.preparationQueue
    local decoded = runtime.decoded
    if type(queue) == "table" and type(decoded) == "table" then
      -- A runtime that cannot build its pool is broken readiness, not
      -- absent optional art: fail the composition loudly instead of
      -- degrading to a silently imageless screen.
      local createdPool = ImageAssetPool.new(cacheFs, { queue = queue, decoded = decoded, graphics = graphics })
      pool = createdPool --[[@as MenuImageScopePool]]
      ownsPool = true
    end
  end
  local ownsTextRenderer = false
  if pool ~= nil then
    local ok, provider = pcall(MonIconAssetProvider.new, cacheFs, {
      imagePool = pool,
      graphics = graphics,
      derivedAssets = opts.derivedAssets,
    })
    if ok then
      iconProvider = provider
    end
    local textOk, text = pcall(FieldTextRenderer.new, { cacheFs = cacheFs, imagePool = pool })
    if textOk then
      textRenderer = text
      ownsTextRenderer = true
    end
  end
  -- The box picker draws through its own retail Storage renderer over
  -- the composed pool and text; the screen owns and disposes it.
  local storageRenderer = nil
  if pool ~= nil and textRenderer ~= nil and graphics ~= nil then
    storageRenderer = PcStorageRenderer.new({
      graphics = graphics --[[@as love.graphics]],
      cacheFs = cacheFs,
      manifest = pcManifest,
      text = textRenderer,
      imagePool = pool,
    })
  end
  local catalog = opts.catalog
  if catalog == nil then
    local ok, loaded = pcall(PokewalkerCache.loadCatalog, cacheFs)
    if ok and type(loaded) == "table" then
      catalog = loaded --[[@as table<string, unknown>]]
    end
  end
  local walkerIcons = opts.walkerIcons
  if walkerIcons == nil and type(catalog) == "table" and type(catalog.walkerIcons) == "table" then
    walkerIcons = catalog.walkerIcons --[[@as PokewalkerWalkerIcon[] ]]
  end
  local names = opts.names
  if names == nil then
    local okNames, resolved = pcall(function()
      local monRoot = MonCache.loadCatalog(cacheFs)
      local itemCatalog = ItemCatalog.new(ItemCache.loadCatalog(cacheFs))
      return { monCatalog = MonCatalog.new(monRoot, itemCatalog), itemCatalog = itemCatalog }
    end)
    if okNames and type(resolved) == "table" then
      names = resolved --[[@as table<string, unknown>]]
    end
  end
  -- The one explicit-mute mapping: the host's committed device
  -- volume at zero is the accessory's sound-off setting. It is read
  -- at composition only (no walker surface can change it while an
  -- attempt is open); an explicit audioMuted from the caller wins.
  local audioMuted = opts.audioMuted
  if
    audioMuted == nil
    and type(opts.devicePreferences) == "table"
    and type(opts.devicePreferences.current) == "function"
  then
    local okCurrent, current = pcall(opts.devicePreferences.current)
    if okCurrent and type(current) == "table" then
      audioMuted = current.volumePercent == 0
    end
  end
  local audioHost = opts.audioHost
  if
    audioHost == nil
    and type(_G.love) == "table"
    and type(_G.love.audio) == "table"
    and type(_G.love.sound) == "table"
  then
    audioHost = { audio = _G.love.audio, sound = _G.love.sound }
  end
  return PokewalkerScreen.new({
    session = opts.session,
    stepSource = opts.stepSource,
    nativeWalker = opts.nativeWalker,
    origin = opts.origin,
    measureDisplay = opts.measureDisplay,
    onResult = opts.onResult,
    imagePool = pool,
    ownsImagePool = ownsPool,
    iconProvider = iconProvider,
    textRenderer = textRenderer,
    ownsTextRenderer = ownsTextRenderer,
    graphics = graphics,
    walkerIcons = walkerIcons,
    audio = opts.audio,
    lcd = opts.lcd or (type(catalog) == "table" and catalog.lcd or nil),
    scores = opts.scores or (type(catalog) == "table" and catalog.scores or nil),
    catalog = catalog,
    cacheFs = cacheFs,
    names = names,
    audioHost = audioHost,
    audioMuted = audioMuted,
    pcManifest = pcManifest,
    storageRenderer = storageRenderer,
  })
end

---@param opts PokewalkerCompositionOptions
---@return PokewalkerScreen
function PokewalkerComposition.open(opts)
  return openScreen(opts)
end

---@class PokewalkerCompanionPreviews
---@field speciesName fun(self: PokewalkerCompanionPreviews, species: string): string localized species name
---@field lcdFrame fun(self: PokewalkerCompanionPreviews, species: string, form: integer): love.ImageData? first effective LCD walk frame, shaded
---@field release fun(self: PokewalkerCompanionPreviews)

-- Away-companion previews for surfaces outside an open screen (the
-- standalone save picker): the localized species name, and the first
-- walk frame resolved through the device's own appearance rule and
-- shaded through its LCD palette. The frame is nil while the walker
-- catalog is still preparing or the selector's icon page has not
-- arrived; a present but malformed catalog fails loudly. The icon
-- provider borrows the caller's image pool until release.
---@param opts { cacheFs: table<string, unknown>, imagePool: table<string, unknown>, graphics: table<string, unknown>? }
---@return PokewalkerCompanionPreviews
function PokewalkerComposition.companionPreviews(opts)
  local cacheFs = assert(opts.cacheFs, "companion previews read the selected generated view")
  local monCatalog = MonCatalog.new(MonCache.loadCatalog(cacheFs), ItemCatalog.new(ItemCache.loadCatalog(cacheFs)))
  -- Loaded on the first demand after the manifest lands, then kept.
  local walkerIcons = nil
  local function loadWalkerIcons()
    if walkerIcons == nil and cacheFs:exists(PokewalkerCache.manifestPath()) then
      local bySelector = {}
      for _, icon in ipairs(PokewalkerCache.loadCatalog(cacheFs).walkerIcons) do
        bySelector[icon.selector] = icon
      end
      walkerIcons = bySelector
    end
    return walkerIcons
  end
  local provider = MonIconAssetProvider.new(cacheFs, { imagePool = opts.imagePool, graphics = opts.graphics })
  local previews = {}
  function previews:speciesName(species)
    return monCatalog:species(species).name --[[@as string]]
  end
  function previews:lcdFrame(species, form)
    local icons = loadWalkerIcons()
    if icons == nil then
      return nil
    end
    local selector = MonCache.iconSelector(species, form, false)
    local appearance = PokewalkerVisuals.appearanceFor(selector, selector, icons[selector], function()
      return PokewalkerVisuals.iconSource(provider, selector)
    end)
    local frames = PokewalkerVisuals.lcdFramesFrom(cacheFs, appearance)
    local frame = frames ~= nil and frames[1] or nil
    if frame == nil then
      return nil
    end
    local imageModule = type(_G.love) == "table" and _G.love.image or nil
    assert(type(imageModule) == "table", "companion preview frames realize through love.image")
    local data = imageModule.newImageData(frame.width, frame.height)
    PokewalkerDevice.paintLcd(data, frame.width, frame.height, frame.pixels)
    return data
  end
  function previews:release()
    provider:release()
  end
  return previews --[[@as PokewalkerCompanionPreviews]]
end

---@param screen PokewalkerScreen
function PokewalkerComposition.close(screen)
  if type(screen) == "table" and type(screen.dispose) == "function" then
    screen:dispose()
  end
end

return PokewalkerComposition
