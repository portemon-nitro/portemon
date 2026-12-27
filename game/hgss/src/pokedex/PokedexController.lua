-- The deterministic browser state machine: cover, sparse numbered grid,
-- transactional search with source feedback timing, result origin, entry
-- pages, comparison, return, and the close lifecycle. Borrows the
-- generated catalog and the authoritative knowledge owner, delegates
-- page-specific policy to four leaf helpers, and projects a detached
-- semantic view with one-shot effects for the presentation owner. Pure
-- policy: no love, no rendering, no I/O, no history writes.

local Errors = require("libs.errors.src.Errors")
local PokedexArea = require("game.hgss.src.pokedex.PokedexArea")
local PokedexForms = require("game.hgss.src.pokedex.PokedexForms")
local PokedexSearch = require("game.hgss.src.pokedex.PokedexSearch")
local PokedexSize = require("game.hgss.src.pokedex.PokedexSize")

---@class PokedexController
---@field _catalog table<string, unknown> borrowed generated catalog
---@field _monCatalog table<string, unknown> borrowed resolved mon catalog
---@field _dex table<string, unknown> borrowed authoritative knowledge owner
---@field _playerGender string trainer gender selecting height records
---@field _playerName string? trainer display name behind the size page
---@field _playerPosition table<string, integer> captured global block cell
---@field _nativeLanguage string selected game language key
---@field _mode string active dex mode
---@field _profileName string frozen per-open measurement profile
---@field _nationalUnlocked boolean cached national availability
---@field _page string top-level page
---@field _origin string entry/results origin
---@field _cursor integer zero-based grid/results cursor
---@field _pageIndex integer current grid/results page
---@field _selection table<string, unknown> current selection facts
---@field _resumeSelection string? last eligible in-session species
---@field _search PokedexSearch criteria owner
---@field _feedback { phase: string, tick: integer, wait: integer, list: string[]? }? running search feedback sequence
---@field _results string[] completed result species list
---@field _area PokedexArea? entry area helper
---@field _size PokedexSize? entry size helper
---@field _forms PokedexForms? entry forms helper
---@field _entrySpecies string? open entry species
---@field _originGrid { page: integer, cursor: integer } saved grid cursor for entry/results return
---@field _originResults { list: string[], cursor: integer, page: integer }? saved results list for entry return
---@field _key integer resource demand generation
---@field _revision integer observed knowledge revision
---@field _effects table[] pending one-shot effects
---@field _result { kind: string }? terminal close result
---@field _closing boolean close sequence running
---@field _areaPanRegion integer viewed map region driving the scroll, 0 johto or 1 kanto
---@field _areaPanOffset integer current SUB BG0 X scroll in native pixels
---@field _disposed boolean teardown flag
---@field _coverOffset integer cover slide position
---@field _coverDrag { originX: number, preOffset: integer, fromPage: string }? in-progress cover drag
---@field _coverSlide { target: integer }? snapping cover/list offset
---@field _held { left: boolean, right: boolean, touch: boolean } last held snapshot
---@field _transition { phase: string, tick: integer, ticks?: integer, inTicks?: integer, kind?: string, targetPage?: integer, targetCursor?: integer, direction?: integer, step?: integer, blocking?: boolean, apply?: fun() } named visual phase and tick
---@field _flash { id: string, tick: integer, pendingEditor: string?, pendingPage: string?, pendingEditorClose: string?, pendingClose: boolean?, pendingOpen: { species: string, tab: string?, origin: string }? }? pressed-control flash owning its deferred editor or page switch atomically
local PokedexController = {}
PokedexController.__index = PokedexController

PokedexController.LANGUAGE_ORDER = { "english", "french", "german", "italian", "spanish", "japanese" }

-- Source feedback gates in fixed updates. The label/rise/retract gates
-- match the compiled search sprite animation dwell totals (28/52/20);
-- the policy keeps these fixed ticks because it never reads the
-- presentation manifest, and the 32-tick hold plus the 60-tick empty
-- timeout stay as the verifiable retail waits.
PokedexController.FEED_LABEL_TICKS = 28
PokedexController.FEED_RISE_TICKS = 52
PokedexController.FEED_HOLD_TICKS = 32
PokedexController.FEED_MOVE_TICKS = 24
PokedexController.FEED_BUTTONS_TICKS = 5
PokedexController.FEED_RETRACT_TICKS = 20
PokedexController.FEED_TIMEOUT_TICKS = 60

-- Pressed-control flash and entry fade in fixed updates: the retail
-- button palettes swap normal->flash->normal over 6 ticks, and entry
-- tab switches fade out/in instead of swapping instantly.
PokedexController.FLASH_TICKS = 6
PokedexController.FADE_TICKS = 4

-- The search root uses its source 2D DpadMenuBox graph; names index the
-- published nodes for the compact rows and the criterion shortcut.
local SEARCH_MENU_GRAPH = PokedexSearch.FOCUS.menu
local SEARCH_MENU_NAMES = SEARCH_MENU_GRAPH.names

-- Scrollbar families: source thresholds map to authored thumb lengths.
PokedexController.SCROLL_THRESHOLDS = { 15, 45, 90, 135, 180, 225, 270, 315, 360, 405, 450, 495 }
PokedexController.SCROLL_LENGTHS = { 110, 102, 94, 86, 78, 70, 62, 54, 46, 38, 30, 22 }
PokedexController.SCROLL_TOP = 21
PokedexController.SCROLL_BOTTOM = 131
-- The area map rides SUB BG0: settled native X scroll per region with an
-- eight-pixel per-frame travel between the two settled positions.
PokedexController.AREA_PAN_STEP = 8
PokedexController.AREA_PAN_JOHTO = -72
PokedexController.AREA_PAN_KANTO = 104

-- Compact result paging reserves the return slot alongside the matches.
PokedexController.RESULT_SLOTS = 15

local function fail(message, context)
  Errors.raise("POKEDEX_INVALID", message, context)
end

---@param value unknown
---@param what string
---@return table<string, unknown>
local function checkTable(value, what)
  if type(value) ~= "table" then
    fail("browser needs " .. what, {})
  end
  assert(type(value) == "table", "the browser reads its borrowed state")
  return value
end

---@param list unknown
---@param what string
local function checkDenseStrings(list, what)
  if type(list) ~= "table" then
    fail("browser catalog is missing its " .. what, {})
  end
  assert(type(list) == "table", "the browser reads its borrowed catalog")
  local count = 0
  for key in pairs(list) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 then
      fail("browser catalog needs a dense " .. what, {})
    end
    count = count + 1
  end
  for index = 1, count do
    if type(list[index]) ~= "string" then
      fail("browser catalog needs a dense " .. what, {})
    end
  end
end

---@param catalog table<string, unknown>
local function checkCatalog(catalog)
  checkTable(catalog, "the generated catalog")
  assert(type(catalog) == "table", "the browser reads its borrowed catalog")
  local orders = checkTable(catalog.dexOrders, "dex orders")
  checkDenseStrings(orders.johto, "johto order")
  checkDenseStrings(orders.national, "national order")
  local speciesRecords = checkTable(catalog.species, "species records")
  for _, mode in ipairs({ "johto", "national" }) do
    for _, key in ipairs(orders[mode]) do
      local record = speciesRecords[key]
      if type(record) ~= "table" then
        fail("browser catalog is missing its species record", { species = key })
      end
      local policy = record.formPolicy
      if type(policy) ~= "table" or type(policy.variants) ~= "table" then
        fail("browser catalog is missing its form policy", { species = key })
      end
    end
  end
  local profiles = checkTable(catalog.measurementProfiles, "measurement profiles")
  for _, name in ipairs({ "base", "giratina_origin" }) do
    local profile = profiles[name]
    if type(profile) ~= "table" then
      fail("browser catalog is missing its measurement profile", { profile = name })
    end
    local measurements = profile.measurements
    if type(measurements) ~= "table" then
      fail("browser catalog is missing its measurements", { profile = name })
    end
    for _, key in ipairs(orders.national) do
      local row = measurements[key]
      if type(row) ~= "table" or type(row.heightDm) ~= "number" or type(row.weightHg) ~= "number" then
        fail("browser catalog is missing its legal measurement row", { species = key, profile = name })
      end
    end
  end
  local sorts = checkTable(catalog.sortOrders, "sort orders")
  checkDenseStrings(sorts.alphabetical, "alphabetical order")
  checkTable(catalog.criteria, "search criteria lists")
  local steps = checkTable(catalog.sliderSteps, "slider steps")
  for position = 1, 153 do
    local step = steps[position]
    if type(step) ~= "table" or type(step.heightDm) ~= "number" or type(step.weightHg) ~= "number" then
      fail("browser catalog is missing its slider step", { step = position })
    end
  end
  checkTable(catalog.areaGeometry, "area geometry")
  if type(catalog.areaOrder) ~= "table" then
    fail("browser catalog is missing its area order", {})
  end
  checkTable(catalog.habitats, "habitats")
end

---@param dex table<string, unknown>
---@param method string
---@param argument string?
---@return unknown
local function tryDex(dex, method, argument)
  local reader = dex[method]
  if type(reader) ~= "function" then
    return nil
  end
  local ok, result = pcall(reader, dex, argument)
  if not ok then
    return nil
  end
  return result
end

---@param args { catalog: table<string, unknown>, monCatalog: table<string, unknown>, dex: table<string, unknown>, playerGender: string, playerPosition: table<string, unknown>, playerName: string?, nativeLanguage: string }
---@return PokedexController
function PokedexController.new(args)
  if type(args) ~= "table" then
    fail("browser needs a construction record", {})
  end
  assert(type(args) == "table", "the browser reads its construction record")
  checkCatalog(checkTable(args.catalog, "the generated catalog"))
  if type(args.monCatalog) ~= "table" then
    fail("browser needs the resolved mon catalog", {})
  end
  if type(args.dex) ~= "table" then
    fail("browser needs the knowledge owner", {})
  end
  if args.playerGender ~= "male" and args.playerGender ~= "female" then
    fail("browser needs the trainer gender", {})
  end
  if args.playerName ~= nil and (type(args.playerName) ~= "string" or args.playerName == "") then
    fail("browser needs a nonempty trainer name when one travels", {})
  end
  local position = checkTable(args.playerPosition, "the captured player cell")
  if type(position.mapX) ~= "number" or type(position.mapY) ~= "number" then
    fail("browser needs the captured global block cell", {})
  end
  if type(args.nativeLanguage) ~= "string" or args.nativeLanguage == "" then
    fail("browser needs the native language key", {})
  end
  local dex = args.dex
  local nationalUnlocked = tryDex(dex, "hasNationalDex") == true
  local resume = tryDex(dex, "resume")
  if type(resume) ~= "table" then
    resume = {}
  end
  assert(type(resume) == "table", "the browser reads the resume record")
  local mode = "johto"
  if resume.mode == "national" and nationalUnlocked == true then
    mode = "national"
  elseif resume.mode == "johto" then
    mode = "johto"
  elseif nationalUnlocked == true then
    mode = "national"
  end
  local profileName = "base"
  local giratinaCaught = tryDex(dex, "isCaught", "GIRATINA") == true
  if giratinaCaught == true then
    local variants = tryDex(dex, "observedVariants", "GIRATINA")
    if type(variants) == "table" and type(variants[1]) == "number" then
      local catalog = args.catalog
      assert(type(catalog) == "table", "the browser reads its borrowed catalog")
      local speciesRecords = catalog.species
      assert(type(speciesRecords) == "table", "the browser reads species records")
      local record = speciesRecords.GIRATINA
      if type(record) == "table" and type(record.formPolicy) == "table" then
        local entries = record.formPolicy.variants
        if type(entries) == "table" then
          for _, entry in ipairs(entries) do
            if entry.id == variants[1] and entry.form == 1 then
              profileName = "giratina_origin"
            end
          end
        end
      end
    end
  end
  local self = setmetatable({
    _catalog = args.catalog,
    _monCatalog = args.monCatalog,
    _dex = dex,
    _playerGender = args.playerGender,
    _playerName = args.playerName,
    _playerPosition = { mapX = position.mapX, mapY = position.mapY },
    _nativeLanguage = args.nativeLanguage,
    _mode = mode,
    _profileName = profileName,
    _nationalUnlocked = nationalUnlocked,
    _page = "cover",
    _origin = "grid",
    _cursor = 0,
    _pageIndex = 0,
    _selection = { seen = false, caught = false, language = args.nativeLanguage },
    _resumeSelection = nil,
    _search = PokedexSearch.new({ catalog = args.catalog, dex = dex }),
    _feedback = nil,
    _results = {},
    _searchFocus = "order",
    _searchMenu = { node = 0, returnInput = nil, column = 0 },
    _area = nil,
    _size = nil,
    _forms = nil,
    _entrySpecies = nil,
    _originGrid = { page = 0, cursor = 0 },
    _originResults = nil,
    _key = 1,
    _spriteTick = 0,
    _objectAges = {},
    _objectPage = nil,
    _revision = 0,
    _effects = {},
    _result = nil,
    _closing = false,
    _areaPanRegion = 0,
    _areaPanOffset = PokedexController.AREA_PAN_JOHTO,
    _disposed = false,
    _coverOffset = 0,
    _coverDrag = nil,
    _coverSlide = nil,
    _held = { left = false, right = false, touch = false },
    _transition = { phase = "rest", tick = 0 },
    _flash = nil,
  }, PokedexController)
  local revision = tryDex(dex, "revision")
  if type(revision) == "number" then
    self._revision = revision
  end
  self._search:setContext({ mode = mode, profileName = profileName, nationalUnlocked = nationalUnlocked })
  self:_restoreSelection(resume.species)
  -- Retail opens under scene 54: the field BGM keeps playing while its
  -- player ducks, so the open ducks through the music sink and the
  -- close path below restores. No new BGM sequence starts here.
  self:_emitMusic("duck")
  return self
end

---@return string[] the active regional order backing every numbered operation
function PokedexController:_activeOrder()
  local orders = self._catalog.dexOrders
  assert(type(orders) == "table", "the browser reads its dex orders")
  local order = assert(orders[self._mode], "the browser reads the active dex order")
  assert(type(order) == "table", "the browser reads the active dex order")
  return order
end

---@return boolean whether the cursor addresses the single global search-return slot
function PokedexController:_isSearchReturnSlot()
  return self._pageIndex == 0 and self._cursor == 0
end

---@param speciesKey string?
function PokedexController:_restoreSelection(speciesKey)
  local dex = self._dex
  local order = self:_activeOrder()
  local target = nil
  if type(speciesKey) == "string" and tryDex(dex, "isSeen", speciesKey) == true then
    for _, key in ipairs(order) do
      if key == speciesKey then
        target = speciesKey
        break
      end
    end
  end
  if target == nil then
    for _, key in ipairs(order) do
      if tryDex(dex, "isSeen", key) == true then
        target = key
        break
      end
    end
  end
  if target == nil then
    self._selection = { seen = false, caught = false, language = self._nativeLanguage }
    self._cursor = 0
    self._pageIndex = 0
    return
  end
  for index, key in ipairs(order) do
    if key == target then
      self._pageIndex = math.floor((index - 1) / PokedexController.RESULT_SLOTS)
      self._cursor = (index - 1) % PokedexController.RESULT_SLOTS
    end
  end
  self:_select(target)
end

---@param speciesKey string?
function PokedexController:_select(speciesKey)
  if type(speciesKey) ~= "string" then
    self._selection = { seen = false, caught = false, language = self._nativeLanguage }
    return
  end
  local seen = tryDex(self._dex, "isSeen", speciesKey) == true
  if seen ~= true then
    self._selection = { seen = false, caught = false, language = self._nativeLanguage }
    return
  end
  local caught = tryDex(self._dex, "isCaught", speciesKey) == true
  local language = self._selection.language
  if type(language) ~= "string" then
    language = self._nativeLanguage
  end
  if language ~= self._nativeLanguage and not self:_languageAcquired(speciesKey, language) then
    language = self._nativeLanguage
  end
  local order = self:_activeOrder()
  local dexNumber = nil
  for index, key in ipairs(order) do
    if key == speciesKey then
      dexNumber = index
    end
  end
  self._selection = { species = speciesKey, dexNumber = dexNumber, seen = true, caught = caught, language = language }
  self._resumeSelection = speciesKey
end

-- After a regional mode change the cursor keeps its eligible selection in
-- the new order, or falls back to the first member of the new order.
-- Dex history is never touched: only the ephemeral cursor moves.
function PokedexController:_reconcileModeSelection()
  local order = self:_activeOrder()
  local species = self._selection.species
  if type(species) == "string" and tryDex(self._dex, "isSeen", species) == true then
    for index, key in ipairs(order) do
      if key == species then
        self:_select(species)
        self._pageIndex = math.floor((index - 1) / PokedexController.RESULT_SLOTS)
        self._cursor = (index - 1) % PokedexController.RESULT_SLOTS
        return
      end
    end
  end
  self:_restoreSelection(nil)
end

---@param speciesKey string
---@param language string
---@return boolean
function PokedexController:_languageAcquired(speciesKey, language)
  local languages = tryDex(self._dex, "caughtLanguages", speciesKey)
  if type(languages) ~= "table" then
    return false
  end
  for _, key in ipairs(languages) do
    if key == language then
      return true
    end
  end
  return false
end

function PokedexController:_bumpKey()
  self._key = self._key + 1
end

-- Starts the 6-tick pressed-control flash behind one touched control.
-- The flash owns its deferred criterion editor atomically: while a flash
-- with a pending editor is active, fresh inputs are dropped and the
-- editor commits only at the flash edge on the still-owning search page.
-- Starting any new flash discards a previous pending editor with it.
---@param id string flash target behind the pressed rect
---@param pendingEditor string? deferred criterion editor owned by this flash
---@param pendingPage string? deferred page switch owned by this flash (source flash completes first)
---@param pendingEditorClose string? deferred editor dismissal ("commit" or "cancel") owned by this flash
---@param pendingClose boolean? deferred browser close owned by this flash
---@param pendingOpen { species: string, tab: string?, origin: "grid"|"results" }? deferred entry open owned by this flash
function PokedexController:_startFlash(id, pendingEditor, pendingPage, pendingEditorClose, pendingClose, pendingOpen)
  if type(id) ~= "string" or id == "" then
    return
  end
  if pendingEditor ~= nil and type(pendingEditor) ~= "string" then
    return
  end
  if pendingPage ~= nil and type(pendingPage) ~= "string" then
    return
  end
  if pendingEditorClose ~= nil and pendingEditorClose ~= "commit" and pendingEditorClose ~= "cancel" then
    return
  end
  if pendingClose ~= nil and pendingClose ~= true then
    return
  end
  if pendingOpen ~= nil then
    if type(pendingOpen) ~= "table" or type(pendingOpen.species) ~= "string" then
      return
    end
    if pendingOpen.tab ~= nil and type(pendingOpen.tab) ~= "string" then
      return
    end
    if pendingOpen.origin ~= "grid" and pendingOpen.origin ~= "results" then
      return
    end
  end
  local pendingCount = 0
  if pendingEditor ~= nil then
    pendingCount = pendingCount + 1
  end
  if pendingPage ~= nil then
    pendingCount = pendingCount + 1
  end
  if pendingEditorClose ~= nil then
    pendingCount = pendingCount + 1
  end
  if pendingClose ~= nil then
    pendingCount = pendingCount + 1
  end
  if pendingOpen ~= nil then
    pendingCount = pendingCount + 1
  end
  assert(pendingCount <= 1, "a flash owns at most one deferred destination")
  self._flash = {
    id = id,
    tick = 0,
    pendingEditor = pendingEditor,
    pendingPage = pendingPage,
    pendingEditorClose = pendingEditorClose,
    pendingClose = pendingClose,
    pendingOpen = pendingOpen,
  }
end

-- Whether a deferred flash owns its interval: fresh semantic edges are
-- denied while owned lifetime continuations (held/drag) still settle.
---@return boolean
function PokedexController:_deferredFlashPending()
  return self._flash ~= nil
    and (
      self._flash.pendingEditor ~= nil
      or self._flash.pendingPage ~= nil
      or self._flash.pendingEditorClose ~= nil
      or self._flash.pendingClose ~= nil
      or self._flash.pendingOpen ~= nil
    )
end

-- Starts the entry fade envelope around a tab switch or size restart.
-- The page already swapped; the published palette fades carry the
-- out/in while the phase settles back to rest on its own ticks.
---@param blocking boolean? whether fresh inputs are dropped through the fade
function PokedexController:_startEntryFade(blocking)
  self._transition = { phase = "fade", tick = 0, blocking = blocking == true }
end

-- Commits a flash-owned deferred page switch at the native 6-tick edge:
-- the source flash has completed, so the destination page, cover offset,
-- and entry fade apply atomically with a demand bump.
---@param pendingPage string deferred destination page behind the flash
function PokedexController:_commitFlashNavigation(pendingPage)
  if pendingPage == "grid" then
    if self._page == "results" then
      self._page = "grid"
      self._coverOffset = 256
      self:_restoreSelection(self._resumeSelection)
      self:_startEntryFade(true)
      self:_bumpKey()
    elseif self._page == "search" then
      self._page = "grid"
      self._coverOffset = 256
      self:_startEntryFade(true)
      self:_bumpKey()
    elseif self._page == "cover" then
      -- The cover OPEN flash completes on the source before the slide:
      -- the list art is already loaded under the cover, so publish the
      -- grid generation before the 512-wide plane slides.
      self._page = "grid"
      self:_bumpKey()
      self:_beginCoverSlide(256)
    end
    return
  end
  if pendingPage == "search" then
    if self._page == "cover" or self._page == "grid" or self._page == "results" then
      self:_openSearch()
    end
    return
  end
  if pendingPage == "entry-cancel" then
    self:_returnToOrigin()
    return
  end
  if pendingPage == "compare-close" then
    if self._forms ~= nil then
      self._forms:closeComparison()
    end
    self:_startEntryFade(true)
    self:_bumpKey()
    return
  end
  local tab = pendingPage:match("^entry:(.+)$")
  if tab ~= nil then
    self:_applyEntryTab(tab)
    return
  end
end

-- Commits a flash-owned deferred browser close at the native 6-tick edge:
-- the cancel tone already played at press time, so the closing transition
-- and result apply atomically with a demand bump.
function PokedexController:_commitFlashClose()
  if self._closing == true then
    return
  end
  if self._page ~= "cover" and self._page ~= "grid" and self._page ~= "results" then
    return
  end
  self._closing = true
  self._transition = { phase = "close", tick = 0 }
  self:_emitResume()
  self:_emitMusic("restore")
  self._result = { kind = "close" }
  self:_bumpKey()
end

-- Applies an entry-tab page switch selected from a completed tab flash.
---@param tab string entry tab behind the completed flash
function PokedexController:_applyEntryTab(tab)
  if type(self._entrySpecies) ~= "string" then
    return
  end
  local before = self._page
  if tab == "area" then
    local nationalUnlocked = self._nationalUnlocked
    self._area = PokedexArea.new({
      catalog = self._catalog,
      dex = self._dex,
      species = self._entrySpecies,
      nationalUnlocked = nationalUnlocked,
      playerPosition = self._playerPosition,
    })
    self._areaPanRegion = 0
    self._areaPanOffset = PokedexController.AREA_PAN_JOHTO
    self._page = "area"
  elseif tab == "size" then
    if tryDex(self._dex, "isCaught", self._entrySpecies) ~= true then
      return
    end
    self._size = PokedexSize.new({
      catalog = self._catalog,
      species = self._entrySpecies,
      profileName = self._profileName,
      playerGender = self._playerGender,
    })
    self._page = "size"
  elseif tab == "forms" then
    self._forms = PokedexForms.new({
      catalog = self._catalog,
      dex = self._dex,
      species = self._entrySpecies,
    })
    self._page = "forms"
  elseif tab == "return" then
    self._page = "return"
  else
    return
  end
  if self._page ~= before then
    self:_startEntryFade()
  end
  self:_bumpKey()
end

-- Runs an out/in envelope around a page swap: the old page fades to
-- black over outTicks, the apply closure swaps content, then the new
-- page fades back in over inTicks.
---@param outTicks integer fade-out duration
---@param inTicks integer fade-in duration
---@param apply fun() content swap at the midpoint
function PokedexController:_beginFade(outTicks, inTicks, apply)
  self._transition = {
    phase = "out",
    tick = 0,
    ticks = outTicks,
    inTicks = inTicks,
    apply = apply,
  }
end

---@param role string
function PokedexController:_emitSound(role)
  self._effects[#self._effects + 1] = { kind = "sound", role = role }
end

-- Queues a field-music request behind the sound sinks: duck lowers the
-- still-playing field BGM for the dex scene, restore returns it on
-- close. The presentation owner routes these through its music sink;
-- headless tests observe them as one-shot effects like sounds.
---@param action string "duck" or "restore"
function PokedexController:_emitMusic(action)
  self._effects[#self._effects + 1] = { kind = "music", action = action }
end

---@param speciesKey string
---@param form integer
function PokedexController:_emitCry(speciesKey, form)
  self._effects[#self._effects + 1] = { kind = "cry", species = speciesKey, form = form, mode = 0, key = speciesKey }
end

---@return string? species behind the active list cursor, nil for an empty slot
function PokedexController:_cursorSpecies()
  local page = self._page
  if page == "results" then
    if self:_isSearchReturnSlot() then
      return nil
    end
    local key = self._results[self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor]
    return type(key) == "string" and key or nil
  end
  if page == "area" or page == "size" or page == "forms" or page == "return" then
    local savedResults = self._originResults
    if self._origin == "results" and savedResults ~= nil then
      if savedResults.page == 0 and savedResults.cursor == 0 then
        return nil
      end
      local key = self._results[savedResults.page * PokedexController.RESULT_SLOTS + savedResults.cursor]
      return type(key) == "string" and key or nil
    end
    local saved = self._originGrid
    return self:_gridSlotSpecies(saved.page * PokedexController.RESULT_SLOTS + saved.cursor)
  end
  return self:_gridSlotSpecies(self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor)
end

function PokedexController:_emitResume()
  self._effects[#self._effects + 1] = { kind = "resume", mode = self._mode, species = self:_cursorSpecies() }
end

---@param preparation { readyKey: integer }?
---@return boolean whether the update carries matching readiness
function PokedexController:_isReady(preparation)
  return type(preparation) == "table" and preparation.readyKey == self._key
end

---@return integer highest seen active-mode number, zero when empty
function PokedexController:_sparseLength()
  local order = self:_activeOrder()
  local length = 0
  for index, key in ipairs(order) do
    if tryDex(self._dex, "isSeen", key) == true then
      length = index
    end
  end
  return length
end

---@return integer last grid page guarding zero at empty
function PokedexController:_gridLastPage()
  local length = self:_sparseLength()
  if length <= 0 then
    return 0
  end
  return math.floor((length - 1) / PokedexController.RESULT_SLOTS) --[[@as integer]]
end

---@param length integer list length
---@return integer authored scrollbar thumb
function PokedexController:_scrollLength(length)
  for position, threshold in ipairs(PokedexController.SCROLL_THRESHOLDS) do
    if length <= threshold then
      return PokedexController.SCROLL_LENGTHS[position]
    end
  end
  return PokedexController.SCROLL_LENGTHS[#PokedexController.SCROLL_LENGTHS]
end

---@param length integer
---@param lastPage integer
---@param page integer
---@return { length: integer, position: integer } scrollbar projection
function PokedexController:_scrollbar(length, lastPage, page)
  local thumb = self:_scrollLength(length)
  local half = math.floor(thumb / 2)
  local minY = PokedexController.SCROLL_TOP + half
  local maxY = PokedexController.SCROLL_BOTTOM - half
  local position = maxY
  if lastPage > 0 then
    if page >= lastPage then
      position = maxY
    else
      local step = math.floor((maxY - minY) * 256 / lastPage)
      position = minY + math.floor(step * page / 256)
    end
  end
  return { length = thumb, position = position, top = minY, bottom = maxY }
end

---@param speciesKey string
---@return { id: integer, form: integer, gender: string } first seen form facts for portraits and size
function PokedexController:_firstSeenVariant(speciesKey)
  local speciesRecords = self._catalog.species
  assert(type(speciesRecords) == "table", "the browser reads species records")
  local record = speciesRecords[speciesKey]
  local entries = nil
  if type(record) == "table" and type(record.formPolicy) == "table" then
    entries = record.formPolicy.variants
  end
  assert(type(entries) == "table" and type(entries[1]) == "table", "the species declares its form policy")
  local variants = tryDex(self._dex, "observedVariants", speciesKey)
  if type(variants) == "table" and type(variants[1]) == "number" then
    for _, entry in ipairs(entries) do
      if entry.id == variants[1] and type(entry.form) == "number" then
        local genders = tryDex(self._dex, "observedGenders", speciesKey)
        local gender = entry.gender
        if type(gender) ~= "string" then
          gender = type(genders) == "table" and genders[1] or "genderless"
        end
        return { id = entry.id, form = entry.form, gender = gender }
      end
    end
  end
  local first = entries[1]
  local genders = tryDex(self._dex, "observedGenders", speciesKey)
  local gender = first.gender
  if type(gender) ~= "string" then
    gender = type(genders) == "table" and genders[1] or "genderless"
  end
  return {
    id = type(first.id) == "number" and first.id or 0,
    form = type(first.form) == "number" and first.form or 0,
    gender = gender,
  }
end

---@param speciesKey string
---@return string canonical first-seen icon key behind list and portrait art
function PokedexController:_iconKey(speciesKey)
  local form = self:_firstSeenVariant(speciesKey).form
  return speciesKey .. "/f" .. math.floor(form)
end

---@param speciesKey string
---@return integer first observed physical form for cries
function PokedexController:_cryForm(speciesKey)
  return self:_firstSeenVariant(speciesKey).form
end

---@param pageIndex integer zero-based grid page behind the buffer
---@return { firstIndex: integer, yOffset: integer, entries: { index: integer, dexNumber: integer?, species: string?, seen: boolean, caught: boolean, returnToSearch: boolean }[] } detached grid buffer of thirty semantic entries
function PokedexController:_gridBufferAt(pageIndex)
  local order = self:_activeOrder()
  local length = self:_sparseLength()
  local firstIndex = pageIndex * PokedexController.RESULT_SLOTS
  local entries = {}
  for position = 1, 30 do
    local global = firstIndex + position - 1
    local key = order[global + 1]
    -- Numbers exist only inside the sparse visible extent; beyond the
    -- highest seen entry there is no number even when the order still
    -- names an unseen key. Holes inside keep their number.
    if global >= length then
      entries[#entries + 1] = { index = global, seen = false, caught = false, returnToSearch = false }
    elseif type(key) == "string" and tryDex(self._dex, "isSeen", key) == true then
      entries[#entries + 1] = {
        index = global,
        dexNumber = global + 1,
        species = key,
        seen = true,
        caught = tryDex(self._dex, "isCaught", key) == true,
        returnToSearch = false,
        iconKey = self:_iconKey(key),
      }
    elseif type(key) == "string" then
      entries[#entries + 1] =
        { index = global, dexNumber = global + 1, seen = false, caught = false, returnToSearch = false }
    else
      entries[#entries + 1] = { index = global, seen = false, caught = false, returnToSearch = false }
    end
  end
  return { firstIndex = firstIndex, yOffset = 0, entries = entries }
end

---@return { firstIndex: integer, yOffset: integer, entries: { index: integer, dexNumber: integer?, species: string?, seen: boolean, caught: boolean, returnToSearch: boolean }[] } detached grid buffer of thirty semantic entries
function PokedexController:_gridBuffer()
  return self:_gridBufferAt(self._pageIndex)
end

---@param pageIndex integer zero-based results page behind the buffer
---@return { firstIndex: integer, yOffset: integer, entries: { index: integer, dexNumber: integer?, species: string?, seen: boolean, caught: boolean, returnToSearch: boolean }[] } detached result buffer with the leading return slot
function PokedexController:_resultsBufferAt(pageIndex)
  local firstIndex = pageIndex * PokedexController.RESULT_SLOTS
  local entries = {}
  for position = 1, 30 do
    local global = firstIndex + position - 1
    if global == 0 then
      entries[#entries + 1] = { index = 0, seen = false, caught = false, returnToSearch = true }
    else
      local key = self._results[global]
      if type(key) == "string" then
        entries[#entries + 1] = {
          index = global,
          dexNumber = self:_activeNumber(key),
          species = key,
          seen = true,
          caught = tryDex(self._dex, "isCaught", key) == true,
          returnToSearch = false,
          iconKey = self:_iconKey(key),
        }
      else
        entries[#entries + 1] = { index = global, seen = false, caught = false, returnToSearch = false }
      end
    end
  end
  return { firstIndex = firstIndex, yOffset = 0, entries = entries }
end

---@return { firstIndex: integer, yOffset: integer, entries: { index: integer, dexNumber: integer?, species: string?, seen: boolean, caught: boolean, returnToSearch: boolean }[] } detached result buffer with the leading return slot
function PokedexController:_resultsBuffer()
  return self:_resultsBufferAt(self._pageIndex)
end

---@param speciesKey string
---@return integer? active-mode number
function PokedexController:_activeNumber(speciesKey)
  local order = self:_activeOrder()
  for index, key in ipairs(order) do
    if key == speciesKey then
      return index
    end
  end
  return nil
end

---@return integer last results page including the return slot
function PokedexController:_resultsLastPage()
  return math.floor(#self._results / PokedexController.RESULT_SLOTS)
end

---@param speciesKey string entry species
---@param origin string grid or results
---@param tab string? entry tab to open after the fade midpoint
function PokedexController:_openEntry(speciesKey, origin, tab)
  self:_beginFade(8, 4, function()
    self._entrySpecies = speciesKey
    self._origin = origin
    local nationalUnlocked = self._nationalUnlocked
    self._area = PokedexArea.new({
      catalog = self._catalog,
      dex = self._dex,
      species = speciesKey,
      nationalUnlocked = nationalUnlocked,
      playerPosition = self._playerPosition,
    })
    self._forms = PokedexForms.new({
      catalog = self._catalog,
      dex = self._dex,
      species = speciesKey,
    })
    self._size = nil
    if tryDex(self._dex, "isCaught", speciesKey) == true then
      self._size = PokedexSize.new({
        catalog = self._catalog,
        species = speciesKey,
        profileName = self._profileName,
        playerGender = self._playerGender,
      })
    end
    self._page = "area"
    self._areaPanRegion = 0
    self._areaPanOffset = PokedexController.AREA_PAN_JOHTO
    self:_startEntryFade()
    if type(tab) == "string" then
      self:_switchEntryTab(tab)
    end
  end)
end

function PokedexController:_closeEntry()
  self._area = nil
  self._size = nil
  self._forms = nil
  self._entrySpecies = nil
end

function PokedexController:_returnToOrigin()
  local origin = self._origin
  self:_closeEntry()
  self:_emitResume()
  if origin == "results" and self._originResults ~= nil then
    local saved = self._originResults
    assert(type(saved) == "table", "entry return restores its saved results")
    self._results = saved.list
    self._cursor = saved.cursor
    self._pageIndex = saved.page
    self._page = "results"
    self._coverOffset = 256
    self:_startEntryFade(true)
    self:_refreshResultsSelection()
  else
    self._page = "grid"
    self._coverOffset = 256
    self:_startEntryFade(true)
    self._cursor = self._originGrid.cursor
    self._pageIndex = self._originGrid.page
    local species = self:_gridSlotSpecies(self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor)
    if species ~= nil then
      self:_select(species)
    else
      self:_restoreSelection(self._resumeSelection)
    end
  end
  self:_bumpKey()
end

---@param global integer zero-based grid slot
---@return string? seen species at the slot
function PokedexController:_gridSlotSpecies(global)
  local order = self:_activeOrder()
  local key = order[global + 1]
  if type(key) == "string" and tryDex(self._dex, "isSeen", key) == true then
    return key
  end
  return nil
end

---@param global integer zero-based grid slot
---@return boolean valid true while the slot lies inside the sparse visible extent
function PokedexController:_isValidGridSlot(global)
  if type(global) ~= "number" or global < 0 or global % 1 ~= 0 then
    return false
  end
  return global < self:_sparseLength()
end

---@param global integer zero-based results slot
---@return boolean valid true while the slot names the return panel or a result row
function PokedexController:_isValidResultsSlot(global)
  if type(global) ~= "number" or global < 0 or global % 1 ~= 0 then
    return false
  end
  if global == 0 then
    return true
  end
  return global >= 1 and global <= #self._results
end

function PokedexController:_refreshGridSelection()
  local species = self:_gridSlotSpecies(self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor)
  if species ~= nil then
    self:_select(species)
  else
    self._selection = { seen = false, caught = false, language = self._nativeLanguage }
  end
end

function PokedexController:_refreshResultsSelection()
  local global = self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor
  if self:_isSearchReturnSlot() then
    self._selection = { seen = false, caught = false, language = self._nativeLanguage }
    return
  end
  local key = self._results[global]
  if type(key) == "string" then
    self:_select(key)
  else
    self._selection = { seen = false, caught = false, language = self._nativeLanguage }
  end
end

function PokedexController:_rebuildFromKnowledge()
  local dex = self._dex
  self._nationalUnlocked = tryDex(dex, "hasNationalDex") == true
  if self._mode == "national" and self._nationalUnlocked ~= true then
    self._mode = "johto"
  end
  self._search:setContext({
    mode = self._mode,
    profileName = self._profileName,
    nationalUnlocked = self._nationalUnlocked,
  })
  self._search:cancelDrag()
  self._coverDrag = nil
  local selectionSpecies = self._selection.species
  if type(selectionSpecies) == "string" and tryDex(dex, "isSeen", selectionSpecies) ~= true then
    selectionSpecies = nil
  end
  if self._page == "results" then
    local ok, list = pcall(function()
      return self._search:run()
    end)
    if ok == true and type(list) == "table" then
      self._results = list
    end
    local lastPage = self:_resultsLastPage()
    if self._pageIndex > lastPage then
      self._pageIndex = lastPage
    end
    if self._cursor > PokedexController.RESULT_SLOTS - 1 then
      self._cursor = PokedexController.RESULT_SLOTS - 1
    end
    self:_refreshResultsSelection()
  elseif self._page == "area" or self._page == "size" or self._page == "forms" or self._page == "return" then
    if type(self._entrySpecies) == "string" and tryDex(dex, "isSeen", self._entrySpecies) == true then
      local species = self._entrySpecies
      local page = self._page
      self:_openEntry(assert(species), assert(self._origin))
      if page == "size" and self._size == nil then
        self._page = "area"
      elseif page ~= "area" and page ~= "return" then
        self._page = page
      end
      self._key = self._key + 1
    else
      self:_closeEntry()
      self._page = "grid"
      self:_restoreSelection(selectionSpecies)
      self:_bumpKey()
    end
  else
    if type(selectionSpecies) == "string" then
      local order = self:_activeOrder()
      local positioned = false
      for index, key in ipairs(order) do
        if key == selectionSpecies then
          self:_select(selectionSpecies)
          self._pageIndex = math.floor((index - 1) / PokedexController.RESULT_SLOTS)
          self._cursor = (index - 1) % PokedexController.RESULT_SLOTS
          positioned = true
        end
      end
      if positioned ~= true then
        self:_restoreSelection(nil)
      end
    else
      self:_restoreSelection(nil)
    end
  end
  local revision = tryDex(dex, "revision")
  if type(revision) == "number" then
    self._revision = revision
  end
end

-- A fresh A/B/touch edge may end the empty-result wait: new confirms
-- and cancels plus fresh touch-down (an activate edge or the start of a
-- pointer drag). Held keys, navigation, and drag motion never dismiss.
---@param event table<string, unknown>
---@return boolean whether a fresh edge may end the empty wait
local function isFreshEdge(event)
  if type(event) ~= "table" then
    return false
  end
  if event.type == "confirm" or event.type == "cancel" or event.type == "activate" then
    return true
  end
  return event.type == "drag" and event.phase == "begin"
end

---@param events table<integer, table<string, unknown>> batch for one fixed update
---@return boolean whether the batch carries a fresh start edge
local function hasStart(events)
  for _, event in ipairs(events) do
    if type(event) == "table" and event.type == "start" then
      return true
    end
  end
  return false
end

---@param events table<integer, table<string, unknown>> batch for one fixed update
---@return table<string, unknown>? the cancel edge when present
local function findCancel(events)
  for _, event in ipairs(events) do
    if type(event) == "table" and event.type == "cancel" then
      return event
    end
  end
  return nil
end

---@param event table<string, unknown>
---@return boolean whether the event may change pages or close entries
local function consumesTransition(event)
  if type(event) ~= "table" then
    return false
  end
  if event.type == "navigate" or event.type == "confirm" or event.type == "menu" or event.type == "x" then
    return true
  end
  if event.type == "y" or event.type == "l" or event.type == "r" or event.type == "select" then
    return true
  end
  if event.type == "activate" then
    local action = event.action
    return action == "grid-slot"
      or action == "entry-tab"
      or action == "compare"
      or action == "compare-back"
      or action == "return-list"
      or action == "search-run"
      or action == "search-reset"
      or action == "criterion"
      or action == "cancel"
      or action == "editor-ok"
      or action == "editor-cancel"
  end
  return false
end

---@param events table<integer, table<string, unknown>>
---@param preparation { readyKey: integer }?
function PokedexController:updateFixed(events, preparation)
  if self._disposed == true then
    return
  end
  if type(events) ~= "table" then
    fail("browser updates consume an event batch", {})
  end
  local revision = tryDex(self._dex, "revision")
  if type(revision) == "number" and revision ~= self._revision then
    self:_rebuildFromKnowledge()
  end
  if self._feedback ~= nil and self._feedback.phase == "wait" then
    for _, event in ipairs(events) do
      if isFreshEdge(event) then
        self._feedback = nil
        self._page = "search"
        self:_bumpKey()
        return
      end
    end
  end
  local cancel = findCancel(events)
  if cancel ~= nil then
    -- A repeated cancel while its own close/return flash is already
    -- active never restarts the interval: drop the edge here so the
    -- pending flash still advances below instead of slipping forever.
    if
      self._flash ~= nil
      and (
        self._flash.pendingClose ~= nil
        or self._flash.pendingPage == "grid"
        or self._flash.pendingPage == "entry-cancel"
        or self._flash.pendingPage == "compare-close"
      )
    then
      -- Fall through to flash and phase advancement.
    else
      self:_handleCancel()
      return
    end
  end
  -- The flash interval advances even while a bundle is pending, so a
  -- deferred close/return still commits instead of stalling on the
  -- stale preparation below.
  self:_advanceFlash()
  if self:_isReady(preparation) ~= true then
    -- A captured slider gesture is a lifetime event, not newly admitted
    -- navigation: its move/end/cancel settles the owned search
    -- transaction even while the bumped visual generation is pending.
    -- Every unrelated edge stays gated until readiness returns.
    local activeTarget = self._search:dragTarget()
    if activeTarget ~= nil then
      for _, event in ipairs(events) do
        if
          type(event) == "table"
          and event.type == "drag"
          and (event.phase == "move" or event.phase == "end" or event.phase == "cancel")
          and event.target == activeTarget
        then
          self:_handleDrag(event)
        end
      end
    end
    return
  end
  local keyBeforeAdvance = self._key
  self:_advancePhases()
  -- A tick that commits a new demand (key bump) retires the old input:
  -- the new page has not been prepared or shown yet, so stale edges
  -- must not be interpreted against it on the same tick. Wait for real
  -- readiness instead.
  if self._key ~= keyBeforeAdvance then
    return
  end
  -- The flash owns its interval: while a deferred criterion editor,
  -- editor dismissal, or page switch is pending, fresh inputs are
  -- dropped so no second action, run/START, or cancel interleaves
  -- before the edge commits or discards the pair.
  if self:_deferredFlashPending() then
    return
  end
  if
    self._closing == true
    or self._coverSlide ~= nil
    or self._transition.phase == "turn"
    or self._transition.phase == "rows"
    or self._transition.phase == "out"
    or (self._transition.phase == "fade" and self._transition.blocking == true)
  then
    return
  end
  if self._feedback ~= nil then
    return
  end
  if hasStart(events) then
    self:_handleStart()
    return
  end
  local transitionTaken = false
  for _, event in ipairs(events) do
    if type(event) ~= "table" then
      fail("browser events are records", {})
    end
    -- Once an exclusive flash phase is created mid-batch, skip fresh
    -- semantic edges but still settle owned gesture lifetime: a later
    -- held/drag end in the same batch must still visit so captures
    -- never stick. This keeps a criterion activation and a later
    -- editor-choice in the same public batch from overwriting the
    -- deferred criterion.
    if self:_deferredFlashPending() and event.type ~= "drag" and event.type ~= "held" then
      if consumesTransition(event) then
        transitionTaken = true
      end
    else
      if event.type == "held" then
        self._held = { left = event.left == true, right = event.right == true, touch = event.touch == true }
        if event.left ~= true and event.right ~= true and event.touch ~= true then
          self._search:resetOpCount()
        end
      elseif event.type == "drag" then
        self:_handleDrag(event)
      elseif consumesTransition(event) and transitionTaken == true then
        -- At most one navigation or transition per batch; later edges drop.
      else
        if consumesTransition(event) then
          transitionTaken = true
        end
        self:_handleEvent(event)
      end
    end
  end
end

function PokedexController:_handleCancel()
  if self._feedback ~= nil then
    return
  end
  if self._closing == true then
    return
  end
  -- Every B edge behind the browser plays the cancel tone once: cover
  -- and grid close, editor dismissal, search and result dismissal,
  -- comparison dismissal, and entry return all funnel through here.
  -- One policy owns the flash: any interrupted flash is discarded
  -- regardless of source page so stale feedback never survives its
  -- owning page. A repeated cancel while its own close/return flash is
  -- already active never restarts the interval, so the edge still
  -- commits instead of slipping forever.
  if
    self._flash ~= nil
    and (
      self._flash.pendingClose ~= nil
      or self._flash.pendingPage == "grid"
      or self._flash.pendingPage == "entry-cancel"
      or self._flash.pendingPage == "compare-close"
    )
  then
    return
  end
  self:_emitSound("SEQ_SE_GS_GEARCANCEL")
  self._flash = nil
  if self._page == "cover" or self._page == "grid" then
    -- The bottom-right CANCEL button flashes before the close, like the
    -- native FlashBottomButton(24,8) then close: hold the source page
    -- through the flash interval and close at the edge.
    self:_startFlash("cancel", nil, nil, nil, true)
    return
  end
  if self._page == "results" then
    -- The results CANCEL button flashes before returning to the list,
    -- like the native FlashBottomButton(24,8) then slide: hold the
    -- results through the flash interval and return at the edge.
    self:_startFlash("cancel", nil, "grid")
    return
  end
  if self._page == "search" then
    -- The source flashes its back/cancel button before the page change
    -- and holds the editor open through the editor's cancel flash.
    if self._search:isEditorOpen() then
      self:_startFlash("editor-cancel", nil, nil, "cancel")
    else
      self:_startFlash("search-back", nil, "grid")
    end
    self:_bumpKey()
    return
  end
  if self._page == "forms" and self._forms ~= nil and self._forms:comparison() ~= nil then
    self:_startFlash("compare-cancel", nil, "compare-close")
    self:_bumpKey()
    return
  end
  if self._page == "return" or self._page == "area" or self._page == "size" or self._page == "forms" then
    self:_startFlash("entry-tab:return", nil, "entry-cancel")
    self:_bumpKey()
    return
  end
  self:_returnToOrigin()
end

function PokedexController:_handleStart()
  if self._feedback ~= nil then
    return
  end
  if self._page ~= "cover" and self._page ~= "grid" and self._page ~= "search" then
    return
  end
  if self._page == "cover" then
    -- The cover START mirrors its A key: the decide tone, then the flash,
    -- then the source slide into the sparse grid at the flash edge.
    self:_emitSound("SEQ_SE_GS_BUTTON01")
    self:_startFlash("open", nil, "grid")
    return
  end
  if self._page == "grid" then
    self:_emitSound("SEQ_SE_GS_BUTTON01")
    self:_beginCoverSlide(0)
    self:_bumpKey()
    return
  end
  if self._page ~= "search" then
    return
  end
  if self._search:isEditorOpen() then
    -- START in an editor commits it like its OK button, without
    -- running the search.
    self:_commitEditor()
    return
  end
  -- START on the search root runs the search through the source run
  -- button feedback.
  self:_emitSound("SEQ_SE_GS_ZKN04")
  self:_startFlash("search-run")
  self:_runSearch()
end

function PokedexController:_openSearch()
  self._searchFocus = "order"
  self._searchMenu = { node = 0, returnInput = nil, column = 0 }
  self._search:setContext({
    mode = self._mode,
    profileName = self._profileName,
    nationalUnlocked = self._nationalUnlocked,
  })
  self._feedback = nil
  self._page = "search"
  self:_startEntryFade()
  self:_bumpKey()
end

function PokedexController:_runSearch()
  self._feedback = { phase = "label", tick = 0, wait = 0 }
  self:_emitSound("SEQ_SE_DP_Z_SEARCH")
  self:_bumpKey()
end

function PokedexController:_advanceFeedback()
  local feedback = self._feedback
  if feedback == nil then
    return
  end
  assert(type(feedback) == "table", "the browser reads its feedback sequence")
  feedback.tick = feedback.tick + 1
  if feedback.phase == "label" then
    if feedback.tick >= PokedexController.FEED_LABEL_TICKS then
      local list = self._search:run()
      if #list == 0 then
        self._feedback = { phase = "retract", tick = 0, wait = 0 }
      else
        self._feedback = { phase = "rise", tick = 0, wait = 0, list = list }
      end
    end
    return
  end
  if feedback.phase == "rise" then
    if feedback.tick >= PokedexController.FEED_RISE_TICKS then
      self._feedback = { phase = "hold", tick = 0, wait = 0, list = feedback.list }
    end
    return
  end
  if feedback.phase == "hold" then
    if feedback.tick >= PokedexController.FEED_HOLD_TICKS then
      -- The results-found chime fires after the hold, before the
      -- results page slides in. Publish the result-grid demand before
      -- movement so the settled summary art owns the endpoint pixels
      -- and the move cannot jump at commit.
      self:_emitSound("SEQ_SE_GS_ZUKAN06")
      self._results = feedback.list or {}
      self._cursor = 0
      self._pageIndex = 0
      self._origin = "search"
      self:_refreshResultsSelection()
      self._feedback = { phase = "move", tick = 0, wait = 0, list = self._results }
      self:_bumpKey()
    end
    return
  end
  if feedback.phase == "move" then
    if feedback.tick >= PokedexController.FEED_MOVE_TICKS then
      self._results = feedback.list or self._results or {}
      self._cursor = 0
      self._pageIndex = 0
      self._origin = "search"
      self._page = "results"
      self._coverOffset = 256
      -- The result buttons slide in over five ticks after the move;
      -- controls stay gated until the strip settles.
      self._feedback = { phase = "buttons", tick = 0, wait = 0, list = self._results }
      self:_refreshResultsSelection()
      self:_bumpKey()
    end
    return
  end
  if feedback.phase == "buttons" then
    if feedback.tick >= PokedexController.FEED_BUTTONS_TICKS then
      self._feedback = nil
      self._page = "results"
      self:_bumpKey()
    end
    return
  end
  if feedback.phase == "retract" then
    if feedback.tick >= PokedexController.FEED_RETRACT_TICKS then
      self:_emitSound("SEQ_SE_DP_CUSTOM06")
      self._feedback = { phase = "wait", tick = 0, wait = 0 }
    end
    return
  end
  if feedback.phase == "wait" then
    feedback.wait = feedback.wait + 1
    if feedback.wait >= PokedexController.FEED_TIMEOUT_TICKS then
      self._feedback = nil
      self._page = "search"
      self:_bumpKey()
    end
  end
end

-- Reads the controller's current area-region state into the pan region:
-- kanto only while national travel is unlocked, johto otherwise. Kept in
-- one helper so region switches, entry opens, and per-tick updates agree.
function PokedexController:_syncAreaPanRegion()
  local region = 0
  if self._area ~= nil then
    if self._area:targetRegion() == "kanto" and self._nationalUnlocked == true then
      region = 1
    end
  end
  self._areaPanRegion = region
end

---@param region string viewed map region
function PokedexController:_setAreaRegion(region)
  if self._area == nil then
    return
  end
  self._area:setRegion(region)
  self:_syncAreaPanRegion()
end

-- Eases the area scroll eight pixels per fixed update toward the settled
-- position of the currently viewed region. The renderer only reads the
-- published offset; it never advances the travel itself.
function PokedexController:_advanceAreaPan()
  if self._area == nil or self._area:isRefreshing() ~= true then
    return
  end
  self:_syncAreaPanRegion()
  local target = PokedexController.AREA_PAN_JOHTO
  if self._areaPanRegion == 1 then
    target = PokedexController.AREA_PAN_KANTO
  end
  local offset = self._areaPanOffset
  if offset < target then
    offset = math.min(offset + PokedexController.AREA_PAN_STEP, target)
  elseif offset > target then
    offset = math.max(offset - PokedexController.AREA_PAN_STEP, target)
  end
  self._areaPanOffset = offset
end

-- Ticks the pressed-control flash independent of bundle readiness: the
-- flash owns its 6-tick interval and deferred destination atomically,
-- so the edge commits even while a pending bundle holds the display.
-- Starting a new flash discards a previous pending destination.
function PokedexController:_advanceFlash()
  if self._flash == nil then
    return
  end
  self._flash.tick = self._flash.tick + 1
  if self._flash.tick < PokedexController.FLASH_TICKS then
    return
  end
  local pendingEditor = self._flash.pendingEditor
  local pendingPage = self._flash.pendingPage
  local pendingEditorClose = self._flash.pendingEditorClose
  local pendingClose = self._flash.pendingClose
  local pendingOpen = self._flash.pendingOpen
  self._flash = nil
  if pendingEditorClose ~= nil then
    if pendingEditorClose == "commit" then
      self:_finishEditorCommit()
    elseif pendingEditorClose == "cancel" then
      self:_finishEditorCancel()
    end
  elseif pendingEditor ~= nil and self._page == "search" and not self._search:isEditorOpen() then
    self._search:openEditor(pendingEditor)
    self:_startEntryFade()
    self:_bumpKey()
  elseif pendingPage ~= nil then
    self:_commitFlashNavigation(pendingPage)
  elseif pendingClose == true then
    self:_commitFlashClose()
  elseif pendingOpen ~= nil then
    self:_openEntry(pendingOpen.species, pendingOpen.origin, pendingOpen.tab)
  end
end

-- The accepted source clock behind live sprite intents: bumped once per
-- accepted fixed update, never on projections or draws. A feedback phase
-- change installs new animation art, so it advances the demand key while
-- pure animation ticks keep the key quiet.
function PokedexController:_advancePhases()
  self._spriteTick = self._spriteTick + 1
  if self._coverSlide ~= nil then
    local target = self._coverSlide.target
    local offset = self._coverOffset
    if offset < target then
      offset = math.min(offset + 16, target)
    elseif offset > target then
      offset = math.max(offset - 16, target)
    end
    self._coverOffset = offset
    if target == 256 then
      if offset >= 192 and self._page ~= "grid" then
        self._page = "grid"
        self:_bumpKey()
      end
    elseif offset < 64 and self._page ~= "cover" then
      self._page = "cover"
      self:_bumpKey()
    end
    if offset == target then
      self._coverSlide = nil
    end
  end
  local visual = self._transition
  if type(visual) == "table" and visual.phase == "out" then
    visual.tick = visual.tick + 1
    if visual.tick >= visual.ticks then
      local apply = visual.apply
      if type(apply) == "function" then
        apply()
      end
      self._transition = { phase = "in", tick = 0, ticks = visual.inTicks }
      self:_bumpKey()
    end
  elseif type(visual) == "table" and visual.phase == "in" then
    visual.tick = visual.tick + 1
    if visual.tick >= visual.ticks then
      self._transition = { phase = "rest", tick = 0 }
    end
  elseif type(visual) == "table" and visual.phase == "fade" then
    visual.tick = visual.tick + 1
    if visual.tick >= PokedexController.FADE_TICKS then
      self._transition = { phase = "rest", tick = 0 }
    end
  elseif type(visual) == "table" and visual.phase == "rows" then
    visual.tick = visual.tick + 1
    if visual.tick >= visual.ticks then
      self._transition = { phase = "rest", tick = 0 }
    end
  elseif type(visual) == "table" and visual.phase == "turn" then
    visual.tick = visual.tick + 1
    if visual.tick >= visual.ticks then
      self._pageIndex = visual.targetPage
      self._cursor = visual.targetCursor
      if visual.kind == "results" then
        self:_refreshResultsSelection()
      else
        self:_refreshGridSelection()
      end
      self._transition = { phase = "rest", tick = 0 }
      self:_bumpKey()
    end
  end
  if self._feedback ~= nil then
    local phase = self._feedback.phase
    self:_advanceFeedback()
    local next = self._feedback ~= nil and self._feedback.phase or nil
    if next ~= phase then
      self:_bumpKey()
    end
  end
  self:_advanceAreaPan()
  if self._area ~= nil and self._page == "area" then
    local areaChanged = self._area:update()
    if areaChanged then
      self:_bumpKey()
    end
  end
  if self._size ~= nil and self._page == "size" then
    self._size:update()
    local sound = self._size:takeSound()
    if sound ~= nil then
      self:_emitSound(sound)
    end
  end
  self._search:tick()
end

---@param destination integer 0 for the cover, 256 for the list
function PokedexController:_beginCoverSlide(destination)
  assert(destination == 0 or destination == 256, "cover slides rest on the cover or list")
  self._coverSlide = { target = destination }
end

---@param event table<string, unknown>
function PokedexController:_handleDrag(event)
  local target = event.target
  local phase = event.phase
  local value = event.value
  if target == "cover" then
    if phase == "begin" then
      if self._coverSlide ~= nil then
        return
      end
      -- Beginning the cover/list drag plays the decide tone; the rest of
      -- the gesture stays silent until a page actually changes.
      self:_emitSound("SEQ_SE_GS_BUTTON01")
      local originX = type(value) == "number" and value or 0
      self._coverDrag = { originX = originX, preOffset = self._coverOffset, fromPage = self._page }
    elseif phase == "move" and self._coverDrag ~= nil then
      if type(value) == "number" then
        local drag = assert(self._coverDrag)
        local base = drag.fromPage == "cover" and drag.preOffset or 256
        local offset = base + (drag.originX - value)
        if offset < 0 then
          offset = 0
        elseif offset > 256 then
          offset = 256
        end
        self._coverOffset = math.floor(offset) --[[@as integer]]
      end
    elseif phase == "cancel" and self._coverDrag ~= nil then
      self._coverOffset = self._coverDrag.preOffset
      self._coverDrag = nil
    elseif phase == "end" and self._coverDrag ~= nil then
      local drag = assert(self._coverDrag)
      self._coverDrag = nil
      local threshold = drag.fromPage == "cover" and 64 or 192
      local destination = self._coverOffset >= threshold and 256 or 0
      self:_beginCoverSlide(destination)
    end
    return
  end
  if target == "height-min" or target == "height-max" or target == "weight-min" or target == "weight-max" then
    -- Only the captured endpoint moves: a continuation naming any other
    -- endpoint is stale and must neither mutate the bound nor clear the
    -- owned transaction.
    if target ~= self._search:dragTarget() and phase ~= "begin" then
      return
    end
    local criterion = "height"
    if target == "weight-min" or target == "weight-max" then
      criterion = "weight"
    end
    local endpoint = "min"
    if target == "height-max" or target == "weight-max" then
      endpoint = "max"
    end
    if phase == "begin" then
      if type(value) ~= "number" then
        fail("browser drags carry positions", {})
      end
      self._search:beginDrag(criterion, endpoint, math.floor(value))
      self:_bumpKey()
    elseif phase == "move" then
      if self._search:isDragging() and type(value) == "number" then
        local bounds = self._search:criteria()[criterion]
        assert(type(bounds) == "table", "search reads its slider bounds")
        local before = bounds[endpoint]
        self._search:moveDrag(math.floor(value))
        local moved = self._search:criteria()[criterion]
        assert(type(moved) == "table", "search reads its dragged slider bounds")
        -- Slider drags play the cursor tone and publish a new resource
        -- generation on change only: the bound digits are prepared
        -- sprite choices, so a moved bound needs its own closure.
        if moved[endpoint] ~= before then
          self:_emitSound("SEQ_SE_GS_ZKN03")
          self:_bumpKey()
        end
      end
    elseif phase == "end" then
      self._search:endDrag(true)
      self:_bumpKey()
    elseif phase == "cancel" then
      self._search:cancelDrag()
      self:_bumpKey()
    end
    return
  end
  if target == "grid-scroll" or target == "area-scroll" or target == "forms-scroll" then
    if phase ~= "begin" and phase ~= "move" and phase ~= "end" then
      return
    end
    if type(value) ~= "number" then
      return
    end
    local fraction = value
    if fraction < 0 then
      fraction = 0
    end
    if fraction > 1 then
      fraction = 1
    end
    if target == "grid-scroll" and (self._page == "grid" or self._page == "results") then
      local lastPage = self:_gridLastPage()
      if self._page == "results" then
        lastPage = self:_resultsLastPage()
      end
      local before = self._pageIndex
      self._pageIndex = math.floor(fraction * lastPage)
      if self._pageIndex > lastPage then
        self._pageIndex = lastPage
      end
      -- Scrollbar drags play the cursor tone when the page changes.
      if self._pageIndex ~= before then
        self:_emitSound("SEQ_SE_GS_ZKN03")
      end
      if self._page == "grid" then
        self:_refreshGridSelection()
      else
        self:_refreshResultsSelection()
      end
      self:_bumpKey()
    elseif target == "area-scroll" and self._page == "area" and self._area ~= nil then
      local count = self._area:rowCount()
      if count > 0 then
        if self._area:goRow(math.floor(fraction * count)) then
          self:_emitSound("SEQ_SE_GS_ZKN03")
          self:_bumpKey()
        end
      end
    elseif target == "forms-scroll" and self._page == "forms" and self._forms ~= nil then
      local count = self._forms:count()
      if count > 0 then
        if self._forms:goRow(math.floor(fraction * count)) then
          self:_emitSound("SEQ_SE_GS_ZKN03")
        end
        self:_bumpKey()
      end
    end
  end
end

---@param event table<string, unknown>
function PokedexController:_handleEvent(event)
  if self._feedback ~= nil then
    if self._feedback.phase == "wait" and isFreshEdge(event) then
      self._feedback = nil
      self._page = "search"
      self:_bumpKey()
    end
    return
  end
  -- A pending deferred flash owns its interval: fresh semantic edges
  -- are dropped so a later activate cannot overwrite the pending
  -- editor or page switch with an unrelated visual-only flash.
  if self:_deferredFlashPending() then
    return
  end
  -- Touch presses flash their control for 6 ticks through the visual
  -- pipeline; key and navigation edges never start a flash. Only
  -- validated admitted actions start a flash: the page handlers below
  -- own their deferred flashes, while this generic path covers
  -- visual-only presses that name no deferred demand. A rejected
  -- disabled control never flashes: the Size tab stays inert while
  -- seen-only, so validating before flashing keeps feedback unchanged.
  if event.type == "activate" then
    local action = event.action
    if type(action) == "string" then
      local disabledSizeTab = action == "entry-tab" and event.value == "size" and self._size == nil
      local disabledEntryTab = action == "entry-tab" and self._entrySpecies == nil
      if not disabledSizeTab and not disabledEntryTab then
        local id = action
        if type(event.value) == "string" or type(event.value) == "number" then
          id = action .. ":" .. tostring(event.value)
        end
        self:_startFlash(id)
      end
    end
  end
  if self._page == "cover" then
    self:_handleCover(event)
  elseif self._page == "grid" then
    self:_handleGrid(event)
  elseif self._page == "search" then
    self:_handleSearch(event)
  elseif self._page == "results" then
    self:_handleResults(event)
  elseif self._page == "area" then
    self:_handleArea(event)
  elseif self._page == "size" then
    self:_handleSize(event)
  elseif self._page == "forms" then
    self:_handleForms(event)
  elseif self._page == "return" then
    self:_handleReturn(event)
  end
end

-- Opens the sparse grid from the cover like the retail cover
-- confirm/START path. The list art is already loaded under the cover,
-- so publish the grid generation before the 512-wide plane slides.
-- The page flip changes the demanded sprite closure (the grid projects
-- selection art the cover never demands), so the splice advances the
-- demand key: reusing the cover generation would pair the grid view
-- with the committed cover bundle, which carries none of its parts.
function PokedexController:_openCoverGrid()
  self:_emitSound("SEQ_SE_GS_BUTTON01")
  self._page = "grid"
  self:_bumpKey()
  self:_beginCoverSlide(256)
end

---@param event table<string, unknown>
function PokedexController:_handleCover(event)
  if event.type == "confirm" then
    -- The center OPEN button flashes before the slide, like the native
    -- FlashBottomButton(8,16) then slide: hold the cover through the
    -- flash interval and slide at the edge.
    self:_emitSound("SEQ_SE_GS_BUTTON01")
    self:_startFlash("open", nil, "grid")
  elseif event.type == "navigate" then
    if event.direction == "left" then
      if self._nationalUnlocked == true and self._mode ~= "national" then
        self:_emitSound("SEQ_SE_GS_ZKN_BUTTON8")
        self._mode = "national"
        self:_reconcileModeSelection()
        self:_bumpKey()
      end
    elseif event.direction == "right" then
      if self._mode ~= "johto" then
        self:_emitSound("SEQ_SE_GS_ZKN_BUTTON8")
        self._mode = "johto"
        self:_reconcileModeSelection()
        self:_bumpKey()
      end
    end
  elseif event.type == "y" then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_startFlash("search", nil, "search")
  elseif event.type == "activate" and event.action == "mode" then
    if event.value == "national" and self._nationalUnlocked == true then
      if self._mode ~= "national" then
        self:_emitSound("SEQ_SE_GS_ZKN_BUTTON8")
      end
      self._mode = "national"
      self:_reconcileModeSelection()
      self:_bumpKey()
    elseif event.value == "johto" then
      if self._mode ~= "johto" then
        self:_emitSound("SEQ_SE_GS_ZKN_BUTTON8")
      end
      self._mode = "johto"
      self:_reconcileModeSelection()
      self:_bumpKey()
    end
  elseif event.type == "activate" and event.action == "search" then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_startFlash("search", nil, "search")
  end
end

-- Starts the three-tick row nudge behind an accepted area/forms row move.
---@param kind string area or forms family
---@param step integer +1 down, -1 up
function PokedexController:_beginRowScroll(kind, step)
  self._transition = { phase = "rows", tick = 0, ticks = 3, kind = kind, step = step }
end

-- Starts the source fifteen-tick icon/page scroll toward another page.
-- The committed page and cursor change only at the end of the turn.
---@param kind string grid or results family
---@param targetPage integer zero-based destination page
---@param targetCursor integer zero-based destination cursor
function PokedexController:_beginPageTurn(kind, targetPage, targetCursor)
  local direction = targetPage > self._pageIndex and 1 or -1
  self._transition = {
    phase = "turn",
    tick = 0,
    ticks = 15,
    kind = kind,
    direction = direction,
    targetPage = targetPage,
    targetCursor = targetCursor,
  }
  self:_emitSound("SEQ_SE_GS_ZKN04")
  self:_bumpKey()
end

-- Source list grid movement: row/column steps that cross a page edge
-- turn the page and wrap to the matching row, while an edge with no
-- neighbouring page refuses the move and stays silent.
---@param delta integer -5, -1, 1, or 5
function PokedexController:_moveGridCursor(delta)
  local lastPage = self:_gridLastPage()
  local page, cursor = self._pageIndex, self._cursor
  if delta == -1 then
    if cursor > 0 then
      cursor = cursor - 1
    elseif page > 0 then
      page = page - 1
      cursor = 14
    else
      return
    end
  elseif delta == 1 then
    if cursor < 14 then
      cursor = cursor + 1
    elseif page < lastPage then
      page = page + 1
      cursor = 0
    else
      return
    end
  elseif delta == -5 then
    if cursor >= 5 then
      cursor = cursor - 5
    elseif page > 0 then
      page = page - 1
      cursor = cursor + 10
    else
      return
    end
  elseif delta == 5 then
    if cursor < 10 then
      cursor = cursor + 5
    elseif page < lastPage then
      page = page + 1
      cursor = cursor - 10
    else
      return
    end
  else
    return
  end
  if page ~= self._pageIndex then
    self:_beginPageTurn("grid", page, cursor)
    return
  end
  self._cursor = cursor
  self:_refreshGridSelection()
  self:_emitSound("SEQ_SE_GS_ZKN03")
  self:_bumpKey()
end

---@param event table<string, unknown>
function PokedexController:_handleGrid(event)
  if event.type == "navigate" then
    if event.direction == "left" then
      self:_moveGridCursor(-1)
    elseif event.direction == "right" then
      self:_moveGridCursor(1)
    elseif event.direction == "up" then
      self:_moveGridCursor(-5)
    elseif event.direction == "down" then
      self:_moveGridCursor(5)
    end
  elseif event.type == "confirm" then
    local species = self:_gridSlotSpecies(self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor)
    if species ~= nil then
      self:_emitSound("SEQ_SE_GS_ZKN04")
      self:_select(species)
      self._originGrid = { page = self._pageIndex, cursor = self._cursor }
      self:_startFlash("entry-tab:area", nil, nil, nil, nil, { species = species, origin = "grid" })
    end
  elseif event.type == "menu" or event.type == "x" then
    local species = self:_gridSlotSpecies(self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor)
    if species ~= nil then
      self:_emitCry(species, self:_cryForm(species))
      self:_startFlash("cry")
    end
  elseif event.type == "y" then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_startFlash("search", nil, "search")
  elseif event.type == "select" then
    self:_cycleLanguage()
  elseif event.type == "l" then
    if self._pageIndex > 0 then
      self:_beginPageTurn("grid", self._pageIndex - 1, self._cursor)
    end
  elseif event.type == "r" then
    if self._pageIndex < self:_gridLastPage() then
      self:_beginPageTurn("grid", self._pageIndex + 1, self._cursor)
    end
  elseif event.type == "activate" then
    self:_handleGridActivate(event)
  end
end

---@param event table<string, unknown>
function PokedexController:_handleGridActivate(event)
  if event.action == "grid-slot" then
    local slot = event.value
    if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 0 or slot > PokedexController.RESULT_SLOTS - 1 then
      return
    end
    if slot == self._cursor then
      local species = self:_gridSlotSpecies(self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor)
      if species ~= nil then
        self:_emitSound("SEQ_SE_GS_ZKN04")
        self:_select(species)
        self._originGrid = { page = self._pageIndex, cursor = self._cursor }
        self:_openEntry(species, "grid")
      end
    else
      self:_emitSound("SEQ_SE_GS_ZKN04")
      self._cursor = math.floor(slot) --[[@as integer]]
      self:_refreshGridSelection()
      self:_bumpKey()
    end
  elseif event.action == "entry-tab" then
    local species = self:_gridSlotSpecies(self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor)
    if species == nil then
      return
    end
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_select(species)
    self._originGrid = { page = self._pageIndex, cursor = self._cursor }
    self:_startFlash("entry-tab:" .. tostring(event.value), nil, nil, nil, nil, {
      species = species,
      tab = event.value,
      origin = "grid",
    })
  elseif event.action == "cry" then
    local species = self:_gridSlotSpecies(self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor)
    if species ~= nil then
      self:_emitCry(species, self:_cryForm(species))
      -- Visual-only flash: no navigation, so the generic touch flash
      -- already owns the interval; keyboard paths start it here.
      if self._flash == nil then
        self:_startFlash("cry")
      end
    end
  elseif event.action == "language" then
    self:_cycleLanguage()
  elseif event.action == "search" then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_startFlash("search", nil, "search")
  elseif event.action == "cover" then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_beginCoverSlide(0)
    self:_bumpKey()
  elseif event.action == "page-next" then
    local lastPage = self:_gridLastPage()
    if self._pageIndex < lastPage then
      self:_beginPageTurn("grid", self._pageIndex + 1, self._cursor)
    end
  elseif event.action == "page-prev" then
    if self._pageIndex > 0 then
      self:_beginPageTurn("grid", self._pageIndex - 1, self._cursor)
    end
  end
end

function PokedexController:_cycleLanguage()
  local species = self._selection.species
  if type(species) ~= "string" or self._selection.seen ~= true then
    return
  end
  local current = self._selection.language
  if type(current) ~= "string" then
    current = self._nativeLanguage
  end
  local position = 1
  for index, key in ipairs(PokedexController.LANGUAGE_ORDER) do
    if key == current then
      position = index
    end
  end
  local count = #PokedexController.LANGUAGE_ORDER
  for step = 1, count do
    local candidate = PokedexController.LANGUAGE_ORDER[(position + step - 1) % count + 1]
    if candidate == self._nativeLanguage or self:_languageAcquired(species, candidate) then
      if candidate ~= current then
        self._selection.language = candidate
        self:_bumpKey()
      end
      return
    end
  end
end

---@param direction string navigate direction
function PokedexController:_moveSearchFocus(direction)
  if PokedexSearch.moveFocus(SEARCH_MENU_GRAPH, self._searchMenu, direction) ~= true then
    return
  end
  self._searchFocus = SEARCH_MENU_NAMES[self._searchMenu.node + 1]
  self:_emitSound("SEQ_SE_GS_ZKN03")
  self:_bumpKey()
end

-- Moves the open editor focus through the source 2D graph. Slider
-- left/right steps stay intercepted by the slider owner, exactly like
-- the native handlers that read the arrows before the grid.
---@param direction string navigate direction
function PokedexController:_moveEditorFocus(direction)
  local editor = self._search:editorView()
  if editor == nil then
    return
  end
  local kind = editor.criterion
  if (kind == "height" or kind == "weight") and (direction == "left" or direction == "right") then
    if editor.node ~= 0 and editor.node ~= 1 then
      if self._search:moveEditorFocus(direction) then
        self:_emitSound("SEQ_SE_GS_ZKN03")
        self:_bumpKey()
      end
      return
    end
    local endpoint = editor.node == 1 and "min" or "max"
    if self._search:stepSlider(kind, endpoint, direction == "left" and -1 or 1) then
      self:_emitSound("SEQ_SE_GS_ZKN04")
      self:_bumpKey()
    end
    return
  end
  if self._search:moveEditorFocus(direction) ~= true then
    return
  end
  self:_emitSound("SEQ_SE_GS_ZKN03")
  self:_bumpKey()
end

---@param name string search criterion node name
---@return integer zero-based source focus node
local function searchCriterionNode(name)
  for index, candidate in ipairs(SEARCH_MENU_NAMES) do
    if candidate == name then
      return index - 1
    end
  end
  return 0
end

-- Commits the open editor through its OK node: the source plays the
-- decide tone and flashes the OK control before the page returns.
-- The editor stays open through the flash interval so the editor role
-- (and its editor-ok flash binding) publishes until the edge commits.
function PokedexController:_commitEditor()
  local editor = self._search:editorView()
  if editor == nil then
    return
  end
  self:_emitSound("SEQ_SE_GS_ZKN04")
  self:_startFlash("editor-ok", nil, nil, "commit")
  self:_bumpKey()
end

-- Applies the deferred editor accept at the flash edge: the source
-- commits the criterion, then the criteria page resumes.
function PokedexController:_finishEditorCommit()
  local editor = self._search:editorView()
  if editor == nil then
    return
  end
  if self._page ~= "search" then
    return
  end
  local kind = editor.criterion
  self._search:closeEditor(true)
  self:_startEntryFade(true)
  self._searchFocus = kind
  self._searchMenu.node = searchCriterionNode(kind)
  self._searchMenu.column = self._searchMenu.node
  self._searchMenu.returnInput = nil
  self:_bumpKey()
end

-- Cancels the open editor through its cancel node: the source restores
-- the criterion backup, plays the cancel tone, and flashes cancel.
-- The editor stays open through the flash interval like the OK path.
function PokedexController:_cancelEditor()
  local editor = self._search:editorView()
  if editor == nil then
    return
  end
  self:_emitSound("SEQ_SE_GS_GEARCANCEL")
  self:_startFlash("editor-cancel", nil, nil, "cancel")
  self:_bumpKey()
end

-- Applies the deferred editor cancel at the flash edge.
function PokedexController:_finishEditorCancel()
  local editor = self._search:editorView()
  if editor == nil then
    return
  end
  if self._page ~= "search" then
    return
  end
  local kind = editor.criterion
  self._search:closeEditor(false)
  self:_startEntryFade(true)
  self._searchFocus = kind
  self._searchMenu.node = searchCriterionNode(kind)
  self._searchMenu.column = self._searchMenu.node
  self._searchMenu.returnInput = nil
  self:_bumpKey()
end

function PokedexController:_confirmSearchFocus()
  local node = self._searchMenu.node
  if node == 8 then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_startFlash("search-run")
    self:_runSearch()
    return
  end
  if node == 9 then
    self:_emitSound("SEQ_SE_GS_GEARCANCEL")
    -- The return flash completes on the search source before the page
    -- switches, like the native source-page flash then navigation.
    self:_startFlash("search-back", nil, "grid")
    self:_bumpKey()
    return
  end
  if node == 7 then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_startFlash("search-reset")
    self._search:reset()
    self:_bumpKey()
    return
  end
  local name = SEARCH_MENU_NAMES[node + 1]
  if type(name) ~= "string" then
    return
  end
  self:_emitSound("SEQ_SE_GS_ZKN04")
  -- Hold the criteria page through the native flash interval: the editor
  -- opens when the flash completes in the tick handler.
  self:_startFlash("search-option:" .. name, name)
  self:_bumpKey()
end

---@param event table<string, unknown>
function PokedexController:_handleSearch(event)
  if self._search:isEditorOpen() then
    self:_handleEditor(event)
    return
  end
  if event.type == "navigate" then
    self:_moveSearchFocus(event.direction)
  elseif event.type == "confirm" then
    self:_confirmSearchFocus()
  elseif event.type == "activate" and event.action == "criterion" then
    if type(event.value) == "string" then
      local node = nil
      for index, name in ipairs(SEARCH_MENU_NAMES) do
        if name == event.value then
          node = index - 1
        end
      end
      if node ~= nil then
        self:_emitSound("SEQ_SE_GS_ZKN04")
        self:_startFlash("search-option:" .. event.value, event.value)
        self._searchFocus = event.value
        self._searchMenu.node = node
        self._searchMenu.column = node
        self._searchMenu.returnInput = nil
        self:_bumpKey()
      end
    end
  elseif event.type == "activate" and event.action == "search-run" then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_startFlash("search-run")
    self:_runSearch()
  elseif event.type == "activate" and event.action == "search-reset" then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_startFlash("search-reset")
    self._search:reset()
    self:_bumpKey()
  elseif event.type == "activate" and event.action == "cancel" then
    self:_emitSound("SEQ_SE_GS_GEARCANCEL")
    self:_startFlash("search-back", nil, "grid")
    self:_bumpKey()
  end
end

---@param event table<string, unknown>
function PokedexController:_handleEditor(event)
  local editor = self._search:editorView()
  if editor == nil then
    return
  end
  local kind = editor.criterion
  if event.type == "navigate" then
    self:_moveEditorFocus(event.direction)
    return
  end
  if event.type == "confirm" then
    if editor.node == editor.ok then
      self:_commitEditor()
    elseif editor.node == editor.cancel then
      self:_cancelEditor()
    elseif kind == "height" or kind == "weight" then
      -- The native A on a slider handle starts a handle drag rather than
      -- committing the editor; START or the OK node commits.
      return
    else
      local focus = editor.focus
      if type(focus) == "string" then
        self:_emitSound("SEQ_SE_GS_ZKN04")
        self._search:choose(focus)
        self:_bumpKey()
      end
    end
    return
  end
  if event.type == "activate" and event.action == "editor-choice" then
    if type(event.value) == "string" then
      for index, option in ipairs(self._search:editorOptions(kind)) do
        if option == event.value then
          self._search:focusNode(index - 1)
        end
      end
      self:_emitSound("SEQ_SE_GS_ZKN04")
      self._search:choose(event.value)
      self:_bumpKey()
    end
  elseif event.type == "activate" and event.action == "slider-step" then
    if self._search:stepSlider(event.criterion, event.endpoint, event.direction) then
      self:_emitSound("SEQ_SE_GS_ZKN04")
      self:_bumpKey()
    end
  elseif event.type == "activate" and event.action == "editor-ok" then
    self:_commitEditor()
  elseif event.type == "activate" and event.action == "editor-cancel" then
    self:_cancelEditor()
  end
end

---@param delta integer
function PokedexController:_moveResultsCursor(delta)
  local lastPage = self:_resultsLastPage()
  local page, cursor = self._pageIndex, self._cursor
  if delta == -1 then
    if cursor > 0 then
      cursor = cursor - 1
    elseif page > 0 then
      page = page - 1
      cursor = 14
    else
      return
    end
  elseif delta == 1 then
    if cursor < 14 then
      cursor = cursor + 1
    elseif page < lastPage then
      page = page + 1
      cursor = 0
    else
      return
    end
  elseif delta == -5 then
    if cursor >= 5 then
      cursor = cursor - 5
    elseif page > 0 then
      page = page - 1
      cursor = cursor + 10
    else
      return
    end
  elseif delta == 5 then
    if cursor < 10 then
      cursor = cursor + 5
    elseif page < lastPage then
      page = page + 1
      cursor = cursor - 10
    else
      return
    end
  else
    return
  end
  if page ~= self._pageIndex then
    self:_beginPageTurn("results", page, cursor)
    return
  end
  self._cursor = cursor
  self:_refreshResultsSelection()
  self:_emitSound("SEQ_SE_GS_ZKN03")
  self:_bumpKey()
end

---@param event table<string, unknown>
function PokedexController:_handleResults(event)
  if event.type == "navigate" then
    if event.direction == "left" then
      self:_moveResultsCursor(-1)
    elseif event.direction == "right" then
      self:_moveResultsCursor(1)
    elseif event.direction == "up" then
      self:_moveResultsCursor(-5)
    elseif event.direction == "down" then
      self:_moveResultsCursor(5)
    end
  elseif event.type == "confirm" then
    -- Key A is inert on the leading return slot and blank slots; touch
    -- and Y own the search-return path.
    if self:_isSearchReturnSlot() then
      return
    end
    local key = self._results[self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor]
    if type(key) == "string" then
      self:_emitSound("SEQ_SE_GS_ZKN04")
    end
    self:_activateResultsSlot()
  elseif event.type == "menu" or event.type == "x" then
    if self:_isSearchReturnSlot() ~= true then
      local key = self._results[self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor]
      if type(key) == "string" then
        self:_emitCry(key, self:_cryForm(key))
        self:_startFlash("cry")
      end
    end
  elseif event.type == "y" then
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_startFlash("search", nil, "search")
  elseif event.type == "select" then
    self:_cycleLanguage()
  elseif event.type == "l" then
    if self._pageIndex > 0 then
      self:_beginPageTurn("results", self._pageIndex - 1, self._cursor)
    end
  elseif event.type == "r" then
    local lastPage = self:_resultsLastPage()
    if self._pageIndex < lastPage then
      self:_beginPageTurn("results", self._pageIndex + 1, self._cursor)
    end
  elseif event.type == "activate" then
    if event.action == "grid-slot" and type(event.value) == "number" then
      local slot = event.value
      if slot >= 0 and slot < PokedexController.RESULT_SLOTS and slot % 1 == 0 then
        if slot ~= self._cursor then
          -- A fresh slot only moves the cursor; it never opens on the
          -- first tap.
          self:_emitSound("SEQ_SE_GS_ZKN04")
          self._cursor = slot
          self:_refreshResultsSelection()
          self:_bumpKey()
          return
        end
        -- The active return slot is the audible criteria recap.
        self:_emitSound("SEQ_SE_GS_ZKN04")
        self:_activateResultsSlot()
        self:_bumpKey()
      end
      return
    end
    -- The results footer carries the same commands as the grid list: the
    -- search word reopens the criteria, the cover word returns to the
    -- list, the cry reads the highlighted species, and the language and
    -- page arrows act on the current result page.
    if event.action == "search" then
      self:_emitSound("SEQ_SE_GS_ZKN04")
      self:_startFlash("search", nil, "search")
    elseif event.action == "cover" then
      self:_emitSound("SEQ_SE_GS_ZKN04")
      self:_beginCoverSlide(0)
      self:_bumpKey()
    elseif event.action == "cry" then
      if self:_isSearchReturnSlot() ~= true then
        local key = self._results[self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor]
        if type(key) == "string" then
          self:_emitCry(key, self:_cryForm(key))
          if self._flash == nil then
            self:_startFlash("cry")
          end
        end
      end
    elseif event.action == "language" then
      self:_cycleLanguage()
    elseif event.action == "page-next" then
      if self._pageIndex < self:_resultsLastPage() then
        self:_beginPageTurn("results", self._pageIndex + 1, self._cursor)
      end
    elseif event.action == "page-prev" then
      if self._pageIndex > 0 then
        self:_beginPageTurn("results", self._pageIndex - 1, self._cursor)
      end
    elseif event.action == "entry-tab" then
      -- The result footer opens the highlighted result on its own entry
      -- tab, exactly like the list footer; the leading return slot names
      -- no species, so it stays inert.
      if self:_isSearchReturnSlot() ~= true then
        local key = self._results[self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor]
        if type(key) == "string" then
          self:_emitSound("SEQ_SE_GS_ZKN04")
          self._originResults = {
            list = self._results,
            cursor = self._cursor,
            page = self._pageIndex,
          }
          self:_select(key)
          self:_startFlash("entry-tab:" .. tostring(event.value), nil, nil, nil, nil, {
            species = key,
            tab = event.value,
            origin = "results",
          })
        end
      end
    end
  end
end

function PokedexController:_activateResultsSlot()
  if self:_isSearchReturnSlot() then
    self._page = "search"
    self:_bumpKey()
    return
  end
  local key = self._results[self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor]
  if type(key) ~= "string" then
    return
  end
  self._originResults = {
    list = self._results,
    cursor = self._cursor,
    page = self._pageIndex,
  }
  self:_select(key)
  self:_openEntry(key, "results")
end

---@param event table<string, unknown>
function PokedexController:_handleArea(event)
  if self._area == nil then
    return
  end
  if event.type == "confirm" then
    self._area:cycleTime()
    -- The daypart always advances, so the key cycle plays the cursor tone.
    self:_emitSound("SEQ_SE_GS_ZKN03")
    self:_bumpKey()
  elseif event.type == "select" then
    local before = self._area:targetRegion()
    if before == "johto" then
      self:_setAreaRegion("kanto")
    else
      self:_setAreaRegion("johto")
    end
    if self._area:targetRegion() ~= before then
      self:_emitSound("SEQ_SE_GS_ZKN03")
    end
    self:_bumpKey()
  elseif event.type == "l" then
    local before = self._area:targetRegion()
    self:_setAreaRegion("johto")
    if self._area:targetRegion() ~= before then
      self:_emitSound("SEQ_SE_GS_ZKN03")
    end
    self:_bumpKey()
  elseif event.type == "r" then
    local before = self._area:targetRegion()
    self:_setAreaRegion("kanto")
    if self._area:targetRegion() ~= before then
      self:_emitSound("SEQ_SE_GS_ZKN03")
    end
    self:_bumpKey()
  elseif event.type == "navigate" then
    if event.direction == "up" then
      if self._area:moveRow(-1) then
        self:_beginRowScroll("area", -1)
        self:_emitSound("SEQ_SE_GS_ZKN03")
        self:_bumpKey()
      end
    elseif event.direction == "down" then
      if self._area:moveRow(1) then
        self:_beginRowScroll("area", 1)
        self:_emitSound("SEQ_SE_GS_ZKN03")
        self:_bumpKey()
      end
    elseif event.direction == "left" or event.direction == "right" then
      -- Entry tabs move per screen like the retail area handler: left
      -- reaches the back tab, right reaches size when caught and forms
      -- otherwise. Key moves play the cursor tone on change.
      local accepted = false
      if event.direction == "left" then
        accepted = self:_switchEntryTab("return")
      elseif tryDex(self._dex, "isCaught", self._entrySpecies) == true then
        accepted = self:_switchEntryTab("size")
      else
        accepted = self:_switchEntryTab("forms")
      end
      if accepted then
        self:_emitSound("SEQ_SE_GS_ZKN03")
      end
    end
  elseif event.type == "activate" then
    if event.action == "area-time" then
      local before = self._area:targetTime()
      self._area:setTime(event.value)
      if self._area:targetTime() ~= before then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
      self:_bumpKey()
    elseif event.action == "area-region" then
      local before = self._area:targetRegion()
      self:_setAreaRegion(event.value)
      if self._area:targetRegion() ~= before then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
      self:_bumpKey()
    elseif event.action == "area-scroll" then
      local step = event.value > 0 and 1 or -1
      local moved = false
      for _ = 1, math.abs(event.value) do
        if self._area:moveRow(step) then
          moved = true
        end
      end
      if moved then
        self:_beginRowScroll("area", step)
        self:_emitSound("SEQ_SE_GS_ZKN04")
        self:_bumpKey()
      end
    elseif event.action == "area-row" then
      if self._area:goRow(event.value) then
        self:_emitSound("SEQ_SE_GS_ZKN04")
        self:_bumpKey()
      end
    elseif event.action == "entry-tab" then
      if self:_switchEntryTab(event.value) then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
    elseif event.action == "compare-back" then
      self:_emitSound("SEQ_SE_GS_GEARCANCEL")
      self:_startFlash("entry-tab:return", nil, "entry-cancel")
      self:_bumpKey()
    end
  end
end

---@param event table<string, unknown>
function PokedexController:_handleSize(event)
  if event.type == "confirm" then
    -- Confirming always rebuilds the weight check like the retail size
    -- default: the key plays the cursor tone even on a settled check.
    if self._size ~= nil then
      self:_emitSound("SEQ_SE_GS_ZKN03")
      self:_restartSizeCheck()
    end
  elseif event.type == "navigate" then
    if event.direction == "left" or event.direction == "right" then
      -- The retail size keys move per screen: left back to area, right
      -- on to forms. Key moves play the cursor tone on change.
      local accepted = false
      if event.direction == "left" then
        accepted = self:_switchEntryTab("area")
      else
        accepted = self:_switchEntryTab("forms")
      end
      if accepted then
        self:_emitSound("SEQ_SE_GS_ZKN03")
      end
    end
  elseif event.type == "activate" then
    if event.action == "size-restart" then
      if self._size ~= nil then
        self:_emitSound("SEQ_SE_GS_ZKN04")
        self:_restartSizeCheck()
      end
    elseif event.action == "entry-tab" then
      if self:_switchEntryTab(event.value) then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
    elseif event.action == "compare-back" then
      self:_emitSound("SEQ_SE_GS_GEARCANCEL")
      self:_startFlash("entry-tab:return", nil, "entry-cancel")
      self:_bumpKey()
    end
  end
end

-- Rebuilds the size helper from scratch so a confirm or restart
-- always reruns the full weight check, even on a settled one. The
-- rebuilt check fades back in through the shared entry fade envelope.
function PokedexController:_restartSizeCheck()
  if self._size == nil or type(self._entrySpecies) ~= "string" then
    return
  end
  self._size = PokedexSize.new({
    catalog = self._catalog,
    species = self._entrySpecies,
    profileName = self._profileName,
    playerGender = self._playerGender,
  })
  self:_startEntryFade()
  self:_bumpKey()
end

---@param event table<string, unknown>
function PokedexController:_handleForms(event)
  if self._forms == nil then
    return
  end
  if self._forms:comparison() ~= nil then
    self:_handleComparison(event)
    return
  end
  if event.type == "confirm" then
    -- Confirming the list opens the comparison when the row carries
    -- two or more seen forms; a single form stays silent. The helper
    -- keeps its own preconditions, and the open plays the touch tone.
    if self._forms:openComparison() then
      self:_emitSound("SEQ_SE_GS_ZKN04")
      self:_bumpKey()
    end
  elseif event.type == "navigate" then
    if event.direction == "up" then
      if self._forms:moveRow(-1) then
        self:_emitSound("SEQ_SE_GS_ZKN03")
        self:_bumpKey()
      end
    elseif event.direction == "down" then
      if self._forms:moveRow(1) then
        self:_emitSound("SEQ_SE_GS_ZKN03")
        self:_bumpKey()
      end
    elseif event.direction == "left" or event.direction == "right" then
      -- The retail forms keys move per screen: left reaches size when
      -- caught and area otherwise, right reaches the back tab. Key
      -- moves play the cursor tone on accepted navigation: the deferred
      -- tab flash keeps the source page through the interval, so the
      -- accepted boolean (not a synchronous page comparison) drives
      -- the tone like the area/size callers.
      local accepted = false
      if event.direction == "left" then
        if tryDex(self._dex, "isCaught", self._entrySpecies) == true then
          accepted = self:_switchEntryTab("size")
        else
          accepted = self:_switchEntryTab("area")
        end
      else
        accepted = self:_switchEntryTab("return")
      end
      if accepted then
        self:_emitSound("SEQ_SE_GS_ZKN03")
      end
    end
  elseif event.type == "activate" then
    if event.action == "forms-row" then
      if self._forms:goRow(event.value) then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
      self:_bumpKey()
    elseif event.action == "forms-scroll" and type(event.value) == "number" and event.value ~= 0 then
      local step = event.value > 0 and 1 or -1
      local moved = false
      for _ = 1, math.abs(event.value) do
        if self._forms:moveRow(step) then
          moved = true
        end
      end
      if moved then
        self:_beginRowScroll("forms", step)
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
      self:_bumpKey()
    elseif event.action == "compare" then
      if self._forms:openComparison() then
        self:_emitSound("SEQ_SE_GS_ZKN04")
        self:_bumpKey()
      end
    elseif event.action == "entry-tab" then
      if self:_switchEntryTab(event.value) then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
    elseif event.action == "compare-back" then
      self:_emitSound("SEQ_SE_GS_GEARCANCEL")
      self:_startFlash("entry-tab:return", nil, "entry-cancel")
      self:_bumpKey()
    end
  end
end

---@param event table<string, unknown>
function PokedexController:_handleComparison(event)
  if self._forms == nil then
    return
  end
  if event.type == "confirm" then
    -- Dismissing the comparison by key plays the cancel tone, flashes
    -- the shared cancel button, then fades back to the forms list.
    self:_emitSound("SEQ_SE_GS_GEARCANCEL")
    self:_startFlash("compare-cancel", nil, "compare-close")
    self:_bumpKey()
  elseif event.type == "menu" or event.type == "x" then
    self._forms:flip()
    self:_emitSound("SEQ_SE_GS_ZKN04")
    self:_bumpKey()
  elseif event.type == "navigate" then
    local comparison = self._forms:comparison()
    local active = 0
    if comparison ~= nil and comparison.activeSide == 1 then
      active = 1
    end
    if event.direction == "up" then
      if self._forms:cycle(active, -1) then
        self:_emitSound("SEQ_SE_GS_ZKN03")
      end
    elseif event.direction == "down" then
      if self._forms:cycle(active, 1) then
        self:_emitSound("SEQ_SE_GS_ZKN03")
      end
    elseif event.direction == "left" then
      -- The retail compare keys only select their own side, gated on
      -- three or more seen forms; stepping stays with up and down.
      if self._forms:count() >= 3 then
        if self._forms:setActiveSide(0) then
          self:_emitSound("SEQ_SE_GS_ZKN03")
        end
      end
    elseif event.direction == "right" then
      if self._forms:count() >= 3 then
        if self._forms:setActiveSide(1) then
          self:_emitSound("SEQ_SE_GS_ZKN03")
        end
      end
    end
    self:_bumpKey()
  elseif event.type == "activate" then
    if event.action == "compare-flip" then
      self._forms:flip()
      self:_emitSound("SEQ_SE_GS_ZKN04")
      self:_bumpKey()
    elseif event.action == "compare-side" then
      if self._forms:setActiveSide(event.value) then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
      self:_bumpKey()
    elseif event.action == "compare-cycle" then
      if self._forms:cycle(event.side, event.delta) then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
      self:_bumpKey()
    elseif event.action == "compare-back" then
      self:_emitSound("SEQ_SE_GS_GEARCANCEL")
      self:_startFlash("compare-cancel", nil, "compare-close")
      self:_bumpKey()
    elseif event.action == "entry-tab" then
      self._forms:closeComparison()
      if self:_switchEntryTab(event.value) then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
    end
  end
end

---@param event table<string, unknown>
function PokedexController:_handleReturn(event)
  if event.type == "confirm" then
    self:_emitSound("SEQ_SE_GS_GEARCANCEL")
    self:_returnToOrigin()
  elseif event.type == "navigate" then
    if event.direction == "left" then
      if self:_switchEntryTab("forms") then
        self:_emitSound("SEQ_SE_GS_ZKN03")
      end
    elseif event.direction == "right" then
      if self:_switchEntryTab("area") then
        self:_emitSound("SEQ_SE_GS_ZKN03")
      end
    end
  elseif event.type == "activate" then
    if event.action == "return-list" then
      self:_emitSound("SEQ_SE_GS_GEARCANCEL")
      self:_returnToOrigin()
    elseif event.action == "entry-tab" then
      if self:_switchEntryTab(event.value) then
        self:_emitSound("SEQ_SE_GS_ZKN04")
      end
    end
  end
end

---@param tab string?
---@return boolean accepted true when the tab started its press feedback
function PokedexController:_switchEntryTab(tab)
  if type(self._entrySpecies) ~= "string" then
    return false
  end
  if tab ~= "area" and tab ~= "size" and tab ~= "forms" and tab ~= "return" then
    return false
  end
  if tab == "size" and self._size == nil then
    return false
  end
  -- The tab flash completes on the source entry page before navigation,
  -- like the native flash-then-next-sequence: defer the page switch to
  -- the flash edge instead of swapping under the flash. Callers play
  -- their own key (cursor) or touch (decide) tone at press time.
  -- The return tab defers like the other tabs so its flash binding
  -- publishes on the source page through the interval.
  self:_startFlash("entry-tab:" .. tab, nil, "entry:" .. tab)
  self:_bumpKey()
  return true
end

---@param form integer resolved physical form
---@param gender string picture gender
---@param personality integer picture personality
---@param species string? picture species, defaulting to the open entry
---@return { species: string?, form: integer, gender: string, personality: integer, language: string, isEgg: boolean, shiny: boolean } detached semantic specimen for one picture
function PokedexController:_specimen(form, gender, personality, species)
  return {
    species = species or self._entrySpecies,
    form = form,
    gender = gender,
    personality = personality,
    language = self._selection.language,
    isEgg = false,
    shiny = false,
  }
end

---@return { mon: number, trainer: number }? sourced height magnification factors, nil without resolved geometry
function PokedexController:_heightScale()
  if type(self._entrySpecies) ~= "string" then
    return nil
  end
  local profiles = self._catalog.measurementProfiles
  if type(profiles) ~= "table" then
    return nil
  end
  local profile = profiles[self._profileName]
  if type(profile) ~= "table" or type(profile.measurements) ~= "table" then
    return nil
  end
  local row = profile.measurements[self._entrySpecies]
  if type(row) ~= "table" or type(row.scale) ~= "table" then
    return nil
  end
  local gendered = row.scale[self._playerGender]
  if type(gendered) ~= "table" or type(gendered.mon) ~= "number" or type(gendered.trainer) ~= "number" then
    return nil
  end
  -- Retail magnifies both height portraits by 256 native units per
  -- scale unit: the mon BG affine inverts scale << 12 against 0x100000
  -- (SetMonPicBgAffine) and the trainer sprite divides 1 << 20 by
  -- player_scale << 12 (ScaleSizeCheckTrainer), both reducing to
  -- 256 / raw. A zero raw scale keeps the fixed authored rects.
  if gendered.mon == 0 or gendered.trainer == 0 then
    return nil
  end
  return { mon = 256 / gendered.mon, trainer = 256 / gendered.trainer }
end

---@return { slot: integer, specimen: table<string, unknown>, facing: string, mode: string }[] front portrait for the highlighted list/result species
function PokedexController:_selectionPictures()
  local selection = self:_selectionView()
  if type(selection.species) ~= "string" or selection.seen ~= true then
    return {}
  end
  local personality = tryDex(self._dex, "firstPersonality", selection.species)
  if type(personality) ~= "number" then
    personality = 0
  end
  return {
    {
      slot = 0,
      specimen = self:_specimen(selection.form, selection.gender, personality, selection.species),
      facing = "front",
      mode = "portrait",
    },
  }
end

---@return { slot: integer, specimen: table<string, unknown>, facing: string, mode: string }[] picture slots for the open entry
function PokedexController:_entryPictures()
  local pictures = {}
  if type(self._entrySpecies) ~= "string" or self._forms == nil then
    return pictures
  end
  local mode = "portrait"
  if self._forms:comparison() ~= nil then
    local comparison = self._forms:comparison()
    if comparison ~= nil then
      local variants = self._forms:variants()
      local facing = comparison.facing
      local facePersonality = 0
      if facing == "front" then
        local firstPersonality = tryDex(self._dex, "firstPersonality", self._entrySpecies)
        if type(firstPersonality) == "number" then
          facePersonality = firstPersonality
        end
      end
      for side = 0, 1 do
        local variant = variants[comparison.indices[side + 1] + 1]
        if variant ~= nil then
          pictures[#pictures + 1] = {
            slot = side,
            specimen = self:_specimen(variant.form, variant.gender, facePersonality),
            facing = facing,
            mode = mode,
          }
        end
      end
      return pictures
    end
  end
  local facts = self._forms:firstPictureFacts()
  if self._page == "forms" then
    facts = self._forms:currentPictureFacts()
  end
  pictures[#pictures + 1] = {
    slot = 0,
    specimen = self:_specimen(facts.form, facts.gender, facts.frontPersonality),
    facing = "front",
    mode = mode,
  }
  pictures[#pictures + 1] = {
    slot = 1,
    specimen = self:_specimen(facts.form, facts.gender, facts.backPersonality),
    facing = "back",
    mode = mode,
  }
  return pictures
end

---@param number integer dex number in the active order
---@return string zero-padded display digits
local function padNumber(number)
  return string.format("%03d", number)
end

-- Ordered search criteria behind the native criteria root. The editor
-- projection names its criterion under either spelling; both resolve to
-- the same contracted slots.
local SEARCH_CRITERIA = { "order", "letter", "type", "height", "weight", "area", "shape" }

---@param controller PokedexController browser controller under construction of its text slots
---@return table<string, unknown> bound search text bindings
local function searchTextBindings(controller)
  local catalog = controller._catalog
  if type(catalog) ~= "table" then
    fail("search text needs its generated catalog", {})
  end
  assert(type(catalog) == "table", "search text reads its generated catalog")
  return checkTable(catalog.searchText, "search text bindings")
end

---@param records table<string, integer> bound message ids by option key
---@param key string? staged option key
---@param what string attribution behind the lookup
---@return integer bound source message identity
local function searchMessageId(records, key, what)
  if type(records) ~= "table" then
    fail("search text names no " .. what .. " table", {})
  end
  local id = type(key) == "string" and records[key] or nil
  if type(id) ~= "number" then
    fail("search text names no " .. what, { key = key })
  end
  assert(type(id) == "number", "search text binds its message")
  return id
end

-- Lenient variant for catalog-driven type keys: a synthetic catalog may
-- stage a key with no native bank entry, in which case there is no
-- source-backed label and the caller skips the slot instead of failing
-- the whole page. Real catalogs only carry native keys.
---@param records table<string, integer>? bound message ids by option key
---@param key string? staged option key
---@return integer? bound source message identity, or nil without a native entry
local function searchMessageIdOrNil(records, key)
  if type(records) ~= "table" then
    return nil
  end
  local id = type(key) == "string" and records[key] or nil
  if type(id) ~= "number" then
    return nil
  end
  return id
end

---@param slots table[] detached semantic text slot requests under construction
---@param role string contracted window role
---@param messageId integer source UI bank entry
---@param language string selected game language key
local function appendUiSlot(slots, role, messageId, language)
  slots[#slots + 1] = { role = role, kind = "ui", messageId = messageId, language = language }
end

-- Bounded selected-detail family for the adapted inspector: number and
-- name for seen-only highlights, plus the caught-protected category,
-- flavor, height, and weight once caught. Unseen slots publish nothing.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
local function appendCompactDetails(controller, slots)
  local selection = controller._selection
  if selection.seen ~= true or type(selection.species) ~= "string" then
    return
  end
  if type(selection.dexNumber) == "number" then
    slots[#slots + 1] = { role = "compact.detail-number", kind = "numeric", value = padNumber(selection.dexNumber) }
  end
  slots[#slots + 1] = {
    role = "compact.detail-name",
    kind = "species_name",
    species = selection.species,
    language = selection.language,
  }
  if selection.caught ~= true then
    return
  end
  slots[#slots + 1] = {
    role = "compact.detail-category",
    kind = "category",
    species = selection.species,
    language = selection.language,
  }
  slots[#slots + 1] =
    { role = "compact.detail-flavor", kind = "flavor", species = selection.species, language = selection.language }
  slots[#slots + 1] = { role = "compact.detail-height", kind = "height", species = selection.species }
  slots[#slots + 1] = { role = "compact.detail-weight", kind = "weight", species = selection.species }
end

-- Compact-only inspector close caption: the BACK word behind the close
-- toggle on every page, so a carried-open overlay never draws an
-- unlabeled control. The id is an already-bound bank-802 entry
-- reached through the existing kind="ui" path.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
local function appendCompactClose(controller, slots)
  local searchText = searchTextBindings(controller)
  appendUiSlot(slots, "compact.action-back", searchText.buttons.back, controller._nativeLanguage)
end

-- Compact-only action captions for the grid/results footer: the SEARCH
-- word and the return-to-title word behind the cover/search buttons.
-- Every id is an already-bound bank-802 entry reached through the
-- existing kind="ui" path, so no producer or schema change is needed.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
local function appendCompactListActions(controller, slots)
  local searchText = searchTextBindings(controller)
  local language = controller._nativeLanguage
  appendUiSlot(slots, "compact.action-search", searchText.buttons.run, language)
  appendUiSlot(slots, "compact.action-cover", searchText.returnCancel, language)
end

-- The cover's two count captions and their zero-padded quantities.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
local function appendCountSlots(controller, slots)
  local listText = checkTable(searchTextBindings(controller).list, "list text bindings")
  appendUiSlot(slots, "grid.seen-caption", listText.seen, controller._nativeLanguage)
  appendUiSlot(slots, "grid.caught-caption", listText.caught, controller._nativeLanguage)
  local seen = tryDex(controller._dex, "countSeen", controller._mode)
  local caught = tryDex(controller._dex, "countCaught", controller._mode)
  slots[#slots + 1] = {
    role = "grid.seen-count",
    kind = "numeric",
    value = padNumber(type(seen) == "number" and seen or 0),
  }
  slots[#slots + 1] = {
    role = "grid.caught-count",
    kind = "numeric",
    value = padNumber(type(caught) == "number" and caught or 0),
  }
end

---@param controller PokedexController browser controller under construction of its text slots
---@return table<string, unknown> bound entry-page text bindings
local function entryTextBindings(controller)
  local catalog = controller._catalog
  if type(catalog) ~= "table" then
    fail("entry text needs its generated catalog", {})
  end
  assert(type(catalog) == "table", "entry text reads its generated catalog")
  return checkTable(catalog.entryText, "entry text bindings")
end

---@param controller PokedexController browser controller under construction of its text slots
---@return table<string, unknown> bound form-name policy bindings
local function formNameBindings(controller)
  local catalog = controller._catalog
  if type(catalog) ~= "table" then
    fail("form names need their generated catalog", {})
  end
  assert(type(catalog) == "table", "form names read their generated catalog")
  return checkTable(catalog.formNames, "form name bindings")
end

-- Species-specific form-name message behind one list/compare row,
-- transcribed from the native form-name policy: fixed Unown names, the
-- Shellos/Gastrodon, Burmy/Wormadam, Deoxys, Shaymin, Giratina, Rotom,
-- Castform and Cherrim runs indexed by form id, the Pichu mapping, the
-- gendered male/female rows, and the generic species-named entry. A
-- form id outside its native run fails instead of inventing a label,
-- and a raw numeric index is never shown.
---@param formNames table<string, unknown> bound form-name policy bindings
---@param species string entry species key
---@param variant { id: integer, form: integer, gender: string } visible list variant
---@return integer bound source UI message identity
---@return boolean whether the message names the species through the native field
local function formNameMessageId(formNames, species, variant)
  local fixed = type(formNames.fixed) == "table" and formNames.fixed[species] or nil
  if type(fixed) == "number" then
    ---@cast fixed integer
    return fixed, false
  end
  if species == "PICHU" then
    local pichu = checkTable(formNames.pichu, "pichu form names")
    local entry = pichu[variant.id]
    if type(entry) == "number" then
      ---@cast entry integer
      return entry, false
    end
    return searchMessageId({ other = pichu.other }, "other", "pichu form"), false
  end
  local base = type(formNames.base) == "table" and formNames.base[species] or nil
  if type(base) == "number" then
    local count = type(formNames.count) == "table" and formNames.count[species] or nil
    if type(count) ~= "number" or variant.form < 0 or variant.form >= count then
      fail("form names cover no such variant", { species = species, form = variant.form })
    end
    assert(type(count) == "number", "form names bound their run length")
    ---@cast base integer
    return base + variant.form, false
  end
  if variant.gender == "male" then
    return searchMessageId(formNames, "male", "gendered form"), false
  end
  if variant.gender == "female" then
    return searchMessageId(formNames, "female", "gendered form"), false
  end
  return searchMessageId(formNames, "generic", "gendered form"), true
end

-- One form-name row behind a list, selected, or compare slot: plain UI
-- bank entries resolve directly while the generic species-named entry
-- travels as a species-templated slot for preparation to expand.
---@param slots table[] detached semantic text slot requests under construction
---@param role string contracted window role
---@param species string entry species key
---@param variant { id: integer, form: integer, gender: string } visible list variant
---@param language string selected game language key
---@param formNames table<string, unknown> bound form-name policy bindings
local function appendFormNameSlot(slots, role, species, variant, language, formNames)
  local messageId, namesSpecies = formNameMessageId(formNames, species, variant)
  if namesSpecies then
    slots[#slots + 1] =
      { role = role, kind = "named_ui", messageId = messageId, species = species, language = language }
    return
  end
  appendUiSlot(slots, role, messageId, language)
end

-- One physical slider step behind a measurement window: integer step
-- 0..152 indexes the borrowed catalog table at step + 1 and selects
-- the height or weight physical field. Shared by staged text slots and
-- sprite digits so both projections convert the same source value.
---@param controller PokedexController browser controller under construction of its text slots
---@param kind string height or weight measurement behind the window
---@param step integer slider step behind the bound
---@return integer physical decimetres or hectograms behind the step
local function sliderPhysical(controller, kind, step)
  if kind ~= "height" and kind ~= "weight" then
    fail("slider measurements name a known kind", { kind = kind })
  end
  if type(step) ~= "number" or step % 1 ~= 0 or step < 0 or step > 152 then
    fail("slider measurements read a bounded step", { kind = kind, step = step })
  end
  assert(type(step) == "number", "slider steps stay integral")
  local catalog = controller._catalog
  if type(catalog) ~= "table" then
    fail("slider measurements need their generated catalog", {})
  end
  assert(type(catalog) == "table", "slider steps read their borrowed catalog")
  local steps = checkTable(catalog.sliderSteps, "slider steps")
  local row = steps[step + 1]
  if type(row) ~= "table" then
    fail("browser catalog is missing its slider step", { step = step + 1 })
  end
  assert(type(row) == "table", "slider steps carry their physical row")
  local field = kind == "height" and "heightDm" or "weightHg"
  local value = row[field]
  if type(value) ~= "number" then
    fail("browser catalog is missing its slider step", { step = step + 1 })
  end
  assert(type(value) == "number", "slider steps carry their physical value")
  ---@cast value integer
  return value
end

-- Source height conversion shared by text fields and sprite digits:
-- decimetres to feet plus a zero-padded inch remainder through the
-- original integer rounding. The 999 sentinel pins the 99'00" ceiling.
---@param dm integer height decimetres behind the handle
---@return integer feet behind the readout
---@return integer inch remainder behind the readout
local function heightParts(dm)
  if type(dm) ~= "number" then
    fail("height conversion reads its decimetres", {})
  end
  local inches = dm == 999 and 1188 or math.floor((math.floor(10000 * dm / 254) + 5) / 10)
  return math.floor(inches / 12), inches % 12
end

-- Source weight conversion shared by text fields and sprite digits:
-- hectograms to integer tenths of a pound through the original integer
-- rounding. The 9999 sentinel pins the 9999.0 ceiling.
---@param hg integer weight hectograms behind the handle
---@return integer tenths of a pound behind the readout
local function weightTenths(hg)
  if type(hg) ~= "number" then
    fail("weight conversion reads its hectograms", {})
  end
  if hg == 9999 then
    return 99990
  end
  return math.floor((hg * 220462 + 50000) / 100000)
end

-- One staged measurement window behind a role: the physical source value
-- for the step travels through the borrowed bank-802 height or weight
-- template with major/minor fields in the selected game language.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
---@param role string contracted window role
---@param kind string height or weight measurement behind the window
---@param step integer slider step behind the bound
local function appendSliderUiSlot(controller, slots, role, kind, step)
  local searchText = searchTextBindings(controller)
  local templates = searchText.measureTemplates
  if type(templates) ~= "table" then
    fail("search text names no measurement templates", {})
  end
  assert(type(templates) == "table", "slider text reads its borrowed templates")
  local messageId = templates[kind]
  if type(messageId) ~= "number" then
    fail("search text names no measurement template", { kind = kind })
  end
  assert(type(messageId) == "number", "slider text binds its source template")
  local language = controller._nativeLanguage
  local major, minor
  if kind == "height" then
    local feet, inchPart = heightParts(sliderPhysical(controller, kind, step))
    major, minor = tostring(feet), string.format("%02d", inchPart)
  elseif kind == "weight" then
    local tenths = weightTenths(sliderPhysical(controller, kind, step))
    major, minor = tostring(math.floor(tenths / 10)), tostring(tenths % 10)
  else
    fail("slider measurements name a known kind", { kind = kind })
    error("unreachable slider kind", 0)
  end
  assert(type(major) == "string", "slider text formats its major unit")
  assert(type(minor) == "string", "slider text formats its minor unit")
  slots[#slots + 1] = {
    role = role,
    kind = "ui",
    messageId = messageId,
    language = language,
    fields = { [0] = major, [1] = minor },
  }
end

-- Shared staged search values behind a role prefix: the menu prefix
-- paints the main-screen value windows while the summary prefix paints
-- the return-slot recap on the results screen from the same staged
-- criteria and message bindings.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
---@param prefix string window role prefix behind the staged values
local function appendStagedValueSlots(controller, slots, prefix)
  local searchText = searchTextBindings(controller)
  local language = controller._nativeLanguage
  local criteria = controller._search:criteria()
  appendUiSlot(slots, prefix .. "order", searchMessageId(searchText.orders, criteria.order, "sort"), language)
  local letterKey = type(criteria.letter) == "string" and criteria.letter:upper() or "unrestricted"
  appendUiSlot(slots, prefix .. "letter", searchMessageId(searchText.letters, letterKey, "letter"), language)
  local typeGroup = searchText.types
  for index, valueRole in ipairs({ prefix .. "type-1", prefix .. "type-2" }) do
    local staged = index == 1 and criteria.type1 or criteria.type2
    local typeId = searchMessageIdOrNil(typeGroup, staged or "unrestricted")
    if typeId ~= nil then
      appendUiSlot(slots, valueRole, typeId, language)
    end
  end
  for _, measure in ipairs({ "height", "weight" }) do
    local bounds = criteria[measure]
    assert(type(bounds) == "table", "search reads its slider bounds")
    appendSliderUiSlot(controller, slots, prefix .. measure .. "-min", measure, bounds.min)
    appendSliderUiSlot(controller, slots, prefix .. measure .. "-max", measure, bounds.max)
  end
  appendUiSlot(
    slots,
    prefix .. "area",
    searchMessageId(searchText.areas, criteria.area or "unrestricted", "area scope"),
    language
  )
end

-- One option row per editor choice: six sorts, 27 letter marks, the
-- catalog type set with its empty mark, area scopes honoring their
-- enabled flags, and integer slider bounds stay with the value slots.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
---@param kind string open editor criterion
---@param language string selected game language key
---@param searchText table<string, unknown> bound search text bindings
local function appendEditorOptions(controller, slots, kind, language, searchText)
  local enabled = nil
  local editor = controller._search:editorView()
  if kind == "area" and type(editor) == "table" and type(editor.choices) == "table" then
    local areaChoices = editor.choices.area
    if type(areaChoices) == "table" then
      enabled = {}
      for name, record in pairs(areaChoices) do
        if type(record) == "table" and record.enabled == true then
          enabled[name] = true
        end
      end
    end
  end
  local group = searchText[kind .. "s"]
  for _, option in ipairs(controller._search:editorOptions(kind)) do
    if enabled ~= nil and enabled[option] ~= true then
      -- A disabled scope keeps its blank native window.
    elseif kind == "type" then
      local optionId = searchMessageIdOrNil(type(group) == "table" and group or nil, option)
      if optionId ~= nil then
        appendUiSlot(slots, "search.option-" .. kind .. "-" .. option, optionId, language)
      end
    else
      appendUiSlot(slots, "search.option-" .. kind .. "-" .. option, searchMessageId(group, option, kind), language)
    end
  end
end

-- Source-backed search text: menu captions with staged values and
-- run/reset/back on the root; each editor carries its own title and
-- current-value windows plus one option row per choice and the commit
-- buttons. The shape editor publishes its title and buttons only: the
-- source prints no option labels and the silhouettes are sprite art.
-- Disabled scopes (the Kanto scope before the national unlock) publish
-- no label, matching the blank native window.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
local function appendSearchSlots(controller, slots)
  local searchText = searchTextBindings(controller)
  local language = controller._nativeLanguage
  local criteria = controller._search:criteria()
  local editor = controller._search:editorView()
  if editor == nil then
    for _, name in ipairs(SEARCH_CRITERIA) do
      appendUiSlot(slots, "search.caption-" .. name, searchMessageId(searchText.criteria, name, "caption"), language)
    end
    appendStagedValueSlots(controller, slots, "search.value-")
    appendUiSlot(slots, "search.button-run", searchMessageId(searchText.buttons, "run", "button"), language)
    appendUiSlot(slots, "search.button-reset", searchMessageId(searchText.buttons, "reset", "button"), language)
    appendUiSlot(slots, "search.button-back", searchMessageId(searchText.buttons, "back", "button"), language)
    return
  end
  local kind = editor.criterion
  if type(kind) ~= "string" then
    kind = editor.kind
  end
  assert(type(kind) == "string", "search editors name their criterion")
  appendUiSlot(slots, "search.title-" .. kind, searchMessageId(searchText.criteria, kind, "caption"), language)
  if kind == "height" or kind == "weight" then
    local bounds = criteria[kind]
    assert(type(bounds) == "table", "search reads its slider bounds")
    appendSliderUiSlot(controller, slots, "search.current-" .. kind .. "-min", kind, bounds.min)
    appendSliderUiSlot(controller, slots, "search.current-" .. kind .. "-max", kind, bounds.max)
  elseif kind == "type" then
    local typeGroup = searchText.types
    local current1 = searchMessageIdOrNil(typeGroup, criteria.type1 or "unrestricted")
    if current1 ~= nil then
      appendUiSlot(slots, "search.current-type-1", current1, language)
    end
    local current2 = searchMessageIdOrNil(typeGroup, criteria.type2 or "unrestricted")
    if current2 ~= nil then
      appendUiSlot(slots, "search.current-type-2", current2, language)
    end
    appendEditorOptions(controller, slots, kind, language, searchText)
  elseif kind == "area" then
    appendUiSlot(
      slots,
      "search.current-area",
      searchMessageId(searchText.areas, criteria.area or "unrestricted", "area scope"),
      language
    )
    appendEditorOptions(controller, slots, kind, language, searchText)
  elseif kind ~= "shape" then
    if kind == "letter" then
      local letterKey = type(criteria.letter) == "string" and criteria.letter:upper() or "unrestricted"
      appendUiSlot(slots, "search.current-letter", searchMessageId(searchText.letters, letterKey, "letter"), language)
    elseif kind == "order" then
      appendUiSlot(slots, "search.current-order", searchMessageId(searchText.orders, criteria.order, "sort"), language)
    end
    appendEditorOptions(controller, slots, kind, language, searchText)
  end
  appendUiSlot(slots, "search.button-ok", searchMessageId(searchText.editorButtons, "ok", "button"), language)
  appendUiSlot(slots, "search.button-cancel", searchMessageId(searchText.editorButtons, "cancel", "button"), language)
end

-- The six visible area rows around the list cursor: the region row
-- names the viewed region while habitat rows resolve their landmark
-- names through the compiled map-section bindings. Positions outside the
-- list stay unpublished so their windows stay blank; a habitat row with
-- no compiled name binding fails instead of inventing a label.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
---@param entryText table<string, unknown> bound entry-page text bindings
---@param areaView { row: integer, region: string, rows: { kind: string, mapKey: string? }[] } detached area projection
local function appendAreaRows(controller, slots, entryText, areaView)
  local language = controller._nativeLanguage
  local geometry = checkTable(controller._catalog.areaGeometry, "area geometry")
  for position = 1, 6 do
    local row = areaView.rows[areaView.row + position - 2]
    if row ~= nil then
      local role = position == 1 and "area.location" or "area.row-" .. position
      if row.kind == "all" then
        if areaView.region == "johto" then
          appendUiSlot(slots, role, entryText.areaRegionJohto, language)
        elseif areaView.region == "kanto" then
          appendUiSlot(slots, role, entryText.areaRegionKanto, language)
        else
          fail("area text names a known region", { region = areaView.region })
        end
      else
        local record = geometry[row.mapKey]
        if type(record) ~= "table" then
          fail("area text names a mapped habitat row", { mapKey = row.mapKey })
        end
        assert(type(record) == "table", "area rows read their compiled geometry")
        local name = record.name
        if type(name) ~= "table" or name.bankId == 0 then
          fail("area text names a mapped habitat row", { mapKey = row.mapKey })
        end
        assert(type(name.bankId) == "number", "area names bind their bank")
        assert(type(name.messageId) == "number", "area names bind their entry")
        slots[#slots + 1] = { role = role, kind = "area_name", bankId = name.bankId, messageId = name.messageId }
      end
    end
  end
end

-- Area screen text: title, daypart, region tabs, the unknown banner when
-- the list holds only the region entry, and the six scrolled rows.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
---@param entryText table<string, unknown> bound entry-page text bindings
local function appendAreaSlots(controller, slots, entryText)
  local area = controller._area
  assert(area ~= nil, "area text reads the open area helper")
  local areaView = area:view()
  if type(areaView.time) ~= "number" or areaView.time < 0 or areaView.time > 2 then
    fail("area text names a known daypart", { time = areaView.time })
  end
  assert(type(areaView.region) == "string", "area reads its viewed region")
  local searchText = searchTextBindings(controller)
  local language = controller._nativeLanguage
  appendUiSlot(slots, "area.title", entryText.areaTitle, language)
  slots[#slots + 1] = {
    role = "area.time",
    kind = "ui",
    messageId = searchText.timeBase + areaView.time,
    language = language,
  }
  appendUiSlot(slots, "area.caption", entryText.areaCaption, language)
  if controller._nationalUnlocked == true then
    appendUiSlot(slots, "area.tab-johto", searchText.areas.johto, language)
    appendUiSlot(slots, "area.tab-kanto", searchText.areas.kanto, language)
  else
    appendUiSlot(slots, "area.tab-johto-solo", searchText.areas.johto, language)
  end
  if #areaView.rows <= 1 then
    appendUiSlot(slots, "area.unknown", entryText.areaUnknown, language)
  end
  appendAreaRows(controller, slots, entryText, areaView)
end

-- Size screen text: title, species and trainer names, height/weight
-- captions, unit marks and trainer-gender words. Measurements stay
-- with the caught-gated entry slots; seen-only pages leave them blank.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
---@param entryText table<string, unknown> bound entry-page text bindings
---@param species string entry species key
---@param language string selected game language key
local function appendSizeSlots(controller, slots, entryText, species, language)
  local native = controller._nativeLanguage
  appendUiSlot(slots, "size.title", entryText.sizeTitle, native)
  slots[#slots + 1] = { role = "size.species-name", kind = "species_name", species = species, language = language }
  if type(controller._playerName) == "string" and controller._playerName ~= "" then
    slots[#slots + 1] = { role = "size.player-name", kind = "player_name", value = controller._playerName }
  end
  appendUiSlot(slots, "size.caption-height", entryText.sizeCaptionHeight, native)
  appendUiSlot(slots, "size.mark-height-left", entryText.sizeMarkHeight, native)
  appendUiSlot(slots, "size.mark-height-right", entryText.sizeMarkHeight, native)
  if controller._playerGender == "male" then
    appendUiSlot(slots, "size.gender-height", entryText.sizeMaleHeight, native)
  else
    appendUiSlot(slots, "size.gender-height", entryText.sizeFemaleHeight, native)
  end
  appendUiSlot(slots, "size.caption-weight", entryText.sizeCaptionWeight, native)
  appendUiSlot(slots, "size.mark-weight-left", entryText.sizeMarkWeight, native)
  appendUiSlot(slots, "size.mark-weight-right", entryText.sizeMarkWeight, native)
  if controller._playerGender == "male" then
    appendUiSlot(slots, "size.gender-weight", entryText.sizeMaleWeight, native)
  else
    appendUiSlot(slots, "size.gender-weight", entryText.sizeFemaleWeight, native)
  end
  if tryDex(controller._dex, "isCaught", species) == true then
    slots[#slots + 1] = { role = "size.species-weight", kind = "weight", species = species }
  end
end

-- Forms screen text: title, species header, selected form name and the
-- six visible form rows around the cursor, plus the multi-form caption.
-- The compare pairing replaces the list with both compared names and
-- labels on both sides.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
---@param entryText table<string, unknown> bound entry-page text bindings
---@param formNames table<string, unknown> bound form-name policy bindings
---@param species string entry species key
---@param language string selected game language key
local function appendFormsSlots(controller, slots, entryText, formNames, species, language)
  local forms = controller._forms
  assert(forms ~= nil, "forms text reads the open forms helper")
  local formsView = forms:view()
  local native = controller._nativeLanguage
  appendUiSlot(slots, "forms.title", entryText.formsTitle, native)
  local comparison = formsView.comparison
  if comparison ~= nil then
    slots[#slots + 1] = {
      role = "forms.compare-header",
      kind = "named_ui",
      messageId = entryText.formsCompareHeader,
      species = species,
      language = language,
    }
    appendUiSlot(slots, "forms.compare-caption", entryText.formsTitle, native)
    appendUiSlot(slots, "forms.compare-label-left", entryText.formsCompareLeft, native)
    appendUiSlot(slots, "forms.compare-label-right", entryText.formsCompareRight, native)
    local indices = comparison.indices
    assert(type(indices) == "table", "forms comparisons pair two variants")
    for side = 1, 2 do
      local variant = formsView.variants[indices[side] + 1]
      if variant == nil then
        fail("forms comparisons pair known variants", { side = side })
      end
      assert(type(variant) == "table", "forms comparisons pair known variants")
      local role = side == 1 and "forms.compare-left" or "forms.compare-right"
      appendFormNameSlot(slots, role, species, variant, language, formNames)
    end
    return
  end
  slots[#slots + 1] = {
    role = "forms.header",
    kind = "named_ui",
    messageId = entryText.formsHeader,
    species = species,
    language = language,
  }
  local selected = formsView.variants[formsView.row + 1]
  if selected == nil then
    fail("forms text names the selected variant", { species = species })
  end
  assert(type(selected) == "table", "forms text names the selected variant")
  appendFormNameSlot(slots, "forms.selected", species, selected, language, formNames)
  if #formsView.variants > 1 then
    appendUiSlot(slots, "forms.caption", entryText.formsCaption, native)
  end
  for position = 1, 6 do
    local variant = formsView.variants[formsView.row + position - 2]
    if variant ~= nil then
      appendFormNameSlot(slots, "forms.row-" .. position, species, variant, language, formNames)
    end
  end
end

-- The native list/results information header: INFO label, English dex
-- number and species name (windows 8/9 always pass LANGUAGE_ENGLISH in
-- the source), the cycled-language name bar (window 6), and the caught
-- block's category, flavor, HT/WT marks and values. Seen-only rows keep
-- only the identity fields their source windows can fill today.
---@param controller PokedexController browser controller under construction of its text slots
---@param slots table[] detached semantic text slot requests under construction
---@param listText table<string, unknown> bound list caption ids
---@param language string cycled entry language key
local function appendListInfo(controller, slots, listText, language)
  -- Slot validity, not species presence, drives the INFO label: an unseen
  -- hole inside the extent keeps the native INFO label, while slots beyond
  -- the extent clear it. The search return slot shows only the criteria
  -- recap: entry details stay cleared like the native ClearSearchEntryWindows
  -- path, so no INFO label travels with the summary state. During a page
  -- turn the selected-name window hides.
  local detailVariant = controller:_detailVariant(controller._selection)
  if detailVariant == "empty" or detailVariant == "summary" then
    return
  end
  if controller._transition.phase == "turn" then
    -- Native turn clears only the controls name-bar window 6: the
    -- settled information header (number, species name, category,
    -- flavor, HT/WT) stays until the commit calls UpdateListEntry.
    -- Suppress only grid.name-bar here.
    appendUiSlot(slots, "grid.info-label", listText.info, controller._nativeLanguage)
    local selection = controller._selection
    if type(selection.species) ~= "string" then
      return
    end
    if type(selection.dexNumber) == "number" then
      slots[#slots + 1] = { role = "grid.selected-number", kind = "numeric", value = padNumber(selection.dexNumber) }
    end
    slots[#slots + 1] =
      { role = "grid.selected-name", kind = "species_name", species = selection.species, language = "english" }
    if selection.caught == true then
      slots[#slots + 1] =
        { role = "grid.category", kind = "category", species = selection.species, language = "english" }
      slots[#slots + 1] = { role = "grid.flavor", kind = "flavor", species = selection.species, language = language }
    else
      slots[#slots + 1] = { role = "grid.category", kind = "category_placeholder", language = "english" }
    end
    if language == "english" then
      appendUiSlot(slots, "grid.height-mark", listText.heightMark, controller._nativeLanguage)
      appendUiSlot(slots, "grid.weight-mark", listText.weightMark, controller._nativeLanguage)
      if selection.caught == true then
        slots[#slots + 1] = { role = "grid.height", kind = "height", species = selection.species }
        slots[#slots + 1] = { role = "grid.weight", kind = "weight", species = selection.species }
      else
        slots[#slots + 1] = { role = "grid.height", kind = "height_placeholder" }
        slots[#slots + 1] = { role = "grid.weight", kind = "weight_placeholder" }
      end
    end
    return
  end
  local selection = controller._selection
  if type(selection.species) ~= "string" then
    appendUiSlot(slots, "grid.info-label", listText.info, controller._nativeLanguage)
    return
  end
  appendUiSlot(slots, "grid.info-label", listText.info, controller._nativeLanguage)
  if type(selection.dexNumber) == "number" then
    slots[#slots + 1] = { role = "grid.selected-number", kind = "numeric", value = padNumber(selection.dexNumber) }
  end
  slots[#slots + 1] =
    { role = "grid.selected-name", kind = "species_name", species = selection.species, language = "english" }
  slots[#slots + 1] =
    { role = "grid.name-bar", kind = "species_name", species = selection.species, language = language }
  if selection.caught == true then
    slots[#slots + 1] = { role = "grid.category", kind = "category", species = selection.species, language = "english" }
    slots[#slots + 1] = { role = "grid.flavor", kind = "flavor", species = selection.species, language = language }
  else
    slots[#slots + 1] = { role = "grid.category", kind = "category_placeholder", language = "english" }
  end
  if language == "english" then
    appendUiSlot(slots, "grid.height-mark", listText.heightMark, controller._nativeLanguage)
    appendUiSlot(slots, "grid.weight-mark", listText.weightMark, controller._nativeLanguage)
    if selection.caught == true then
      slots[#slots + 1] = { role = "grid.height", kind = "height", species = selection.species }
      slots[#slots + 1] = { role = "grid.weight", kind = "weight", species = selection.species }
    else
      slots[#slots + 1] = { role = "grid.height", kind = "height_placeholder" }
      slots[#slots + 1] = { role = "grid.weight", kind = "weight_placeholder" }
    end
  end
end

-- The two-line native search help window: the mode/result title on line
-- one and the active page's instruction on line two. The searching label
-- holds through the animation gates; the results count replaces it when
-- the move starts; the empty-result pair replaces both after the
-- retract. Editor pages name their criterion's help entry.
---@param controller PokedexController browser controller under construction of its text slots
---@param searchText table<string, unknown> bound search text
---@return integer titleId
---@return integer? detailId
---@return string? detailCount
local function searchHelpEntry(controller, searchText)
  local help = checkTable(searchText.help, "search help bindings")
  local feedback = controller._feedback
  if feedback ~= nil then
    if feedback.phase == "retract" or feedback.phase == "wait" then
      return help.noResultsTitle, help.noResultsDetail, nil
    end
    if feedback.phase == "move" and type(feedback.list) == "table" then
      return help.resultsTitle, help.resultsCount, padNumber(#feedback.list)
    end
    return help.title, help.searching, nil
  end
  local editor = controller._search:editorView()
  if editor ~= nil then
    local kind = editor.criterion
    if type(kind) ~= "string" then
      kind = editor.kind
    end
    local detail = type(kind) == "string" and help[kind] or nil
    return help.title, type(detail) == "number" and detail or help.criteria, nil
  end
  return help.title, help.criteria, nil
end

-- Detached semantic text requests for the visible page: counts, the
-- regional selection identity, source-backed search captions/values and
-- per-editor options, area daypart/region, return actions, the selected
-- form name, bounded selected-detail strings, and the open specimen
-- facts the prepared renderer resolves through its message banks. Only
-- fact-derived slots with a verified source message reference are
-- published here, so preparation never fetches an invented bank entry.
---@return table[] detached semantic text slot requests for the visible page
function PokedexController:_textSlots()
  local slots = {}
  if self._page == "cover" then
    local coverText = searchTextBindings(self)
    local coverLanguage = self._nativeLanguage
    appendUiSlot(slots, "compact.action-search", coverText.buttons.run, coverLanguage)
    appendUiSlot(slots, "compact.action-open", coverText.returnAction, coverLanguage)
    appendCountSlots(self, slots)
    appendCompactClose(self, slots)
  elseif self._page == "grid" then
    local text = searchTextBindings(self)
    local listText = checkTable(text.list, "list text bindings")
    local language = self._selection.language
    if type(language) ~= "string" then
      language = self._nativeLanguage
    end
    appendListInfo(self, slots, listText, language)
    appendCompactDetails(self, slots)
    appendCompactListActions(self, slots)
    appendCompactClose(self, slots)
  elseif self._page == "search" then
    local text = searchTextBindings(self)
    local titleId, detailId, detailCount = searchHelpEntry(self, text)
    slots[#slots + 1] = { role = "search.feedback", kind = "ui", messageId = titleId, language = self._nativeLanguage }
    if detailId ~= nil then
      slots[#slots + 1] = {
        role = "search.feedback-detail",
        kind = "ui",
        messageId = detailId,
        fields = detailCount ~= nil and { [0] = detailCount } or nil,
        language = self._nativeLanguage,
      }
    end
    appendSearchSlots(self, slots)
    appendCompactClose(self, slots)
  elseif self._page == "results" then
    local text = searchTextBindings(self)
    local listText = checkTable(text.list, "list text bindings")
    -- The return slot shows the search criteria recap with no INFO header:
    -- publish the results INFO label only behind a real entry highlight,
    -- matching the native ClearSearchEntryWindows path and the grid
    -- empty-slot suppression in appendListInfo.
    local resultsVariant = self:_detailVariant(self._selection)
    if resultsVariant == "native" or resultsVariant == "foreign" then
      slots[#slots + 1] =
        { role = "search.results", kind = "ui", messageId = listText.info, language = self._nativeLanguage }
    end
    -- The search results screen carries no seen/obtained totals: the native
    -- list count windows belong to the list cover, and the results grid
    -- must never paint them over its icons. Result quantities travel
    -- through the search feedback and return-cell paths instead.
    local language = self._selection.language
    if type(language) ~= "string" then
      language = self._nativeLanguage
    end
    appendListInfo(self, slots, listText, language)
    appendCompactDetails(self, slots)
    appendCompactListActions(self, slots)
    appendCompactClose(self, slots)
    -- The leading return slot shows the criteria recap the species
    -- highlight replaces: gated by the projected summary state, never by
    -- bare species absence, so a nil-species beyond-result slot cannot leak
    -- summary text.
    if self:_detailVariant(self._selection) == "summary" then
      local summaryText = searchTextBindings(self)
      local summaryLanguage = self._nativeLanguage
      for _, name in ipairs(SEARCH_CRITERIA) do
        appendUiSlot(
          slots,
          "search.summary-caption-" .. name,
          searchMessageId(summaryText.criteria, name, "caption"),
          summaryLanguage
        )
      end
      appendStagedValueSlots(self, slots, "search.summary-value-")
    end
  elseif self._page == "area" or self._page == "size" or self._page == "forms" or self._page == "return" then
    local species = self._entrySpecies
    if type(species) == "string" and tryDex(self._dex, "isSeen", species) == true then
      local language = self._selection.language
      if type(language) ~= "string" then
        language = self._nativeLanguage
      end
      local dexNumber = self:_activeNumber(species)
      if type(dexNumber) == "number" then
        slots[#slots + 1] = { role = "entry.dex-number", kind = "numeric", value = padNumber(dexNumber) }
      end
      slots[#slots + 1] = { role = "entry.species-name", kind = "species_name", species = species, language = language }
      if tryDex(self._dex, "isCaught", species) == true then
        slots[#slots + 1] = { role = "entry.category", kind = "category", species = species, language = language }
        slots[#slots + 1] = { role = "entry.flavor", kind = "flavor", species = species, language = language }
        slots[#slots + 1] = { role = "entry.height", kind = "height", species = species }
      end
    end
    if self._page == "area" and self._area ~= nil then
      appendAreaSlots(self, slots, entryTextBindings(self))
    elseif self._page == "size" then
      local sizeSpecies = self._entrySpecies
      if type(sizeSpecies) == "string" then
        local sizeLanguage = self._selection.language
        if type(sizeLanguage) ~= "string" then
          sizeLanguage = self._nativeLanguage
        end
        appendSizeSlots(self, slots, entryTextBindings(self), sizeSpecies, sizeLanguage)
      end
    elseif self._page == "forms" and self._forms ~= nil then
      local formsSpecies = self._entrySpecies
      if type(formsSpecies) == "string" then
        local formsLanguage = self._selection.language
        if type(formsLanguage) ~= "string" then
          formsLanguage = self._nativeLanguage
        end
        appendFormsSlots(self, slots, entryTextBindings(self), formNameBindings(self), formsSpecies, formsLanguage)
      end
    elseif self._page == "return" then
      local searchText = searchTextBindings(self)
      appendUiSlot(slots, "return.title", searchText.returnCancel, self._nativeLanguage)
      appendUiSlot(slots, "return.action", searchText.returnAction, self._nativeLanguage)
    end
    local tabText = searchTextBindings(self)
    local tabEntry = entryTextBindings(self)
    local tabLanguage = self._nativeLanguage
    appendUiSlot(slots, "compact.tab-area", tabEntry.areaTitle, tabLanguage)
    appendUiSlot(slots, "compact.tab-size", tabEntry.sizeTitle, tabLanguage)
    appendUiSlot(slots, "compact.tab-forms", tabEntry.formsTitle, tabLanguage)
    appendUiSlot(slots, "compact.tab-return", tabText.returnCancel, tabLanguage)
    appendCompactClose(self, slots)
  end
  return slots
end

---@return { species: string?, dexNumber: integer?, form: integer?, gender: string?, seen: boolean, caught: boolean, language: string, detailVariant: string } detached selection snapshot
function PokedexController:_selectionView()
  local selection = self._selection
  local detailVariant = self:_detailVariant(selection)
  if selection.species == nil then
    return { seen = false, caught = false, language = self._nativeLanguage, detailVariant = detailVariant }
  end
  local first = self:_firstSeenVariant(selection.species)
  return {
    species = selection.species,
    dexNumber = selection.dexNumber,
    form = first.form,
    gender = first.gender,
    seen = selection.seen == true,
    caught = selection.caught == true,
    language = selection.language,
    detailVariant = detailVariant,
  }
end

---@return { information: { first: string[], second: string[], eva: integer, evb: integer }, controls: { first: string[], second: string[], eva: integer, evb: integer } } information and controls blend policies
function PokedexController:_blendView()
  local information = { first = {}, second = {}, eva = 0, evb = 0 }
  local controls = { first = {}, second = { "bg0", "bg1", "bg2", "bg3" }, eva = 6, evb = 10 }
  if self._page == "area" and self._area ~= nil then
    local area = self._area:view()
    if area.phase == "refresh" then
      local q = area.refresh
      controls = { first = { "bg2" }, second = { "bg3" }, eva = 31 - q, evb = q }
    end
    information = { first = {}, second = { "bg0" }, eva = area.alpha, evb = 31 - area.alpha }
  end
  return { information = information, controls = controls }
end

-- Publishes the pressed-control flash: active for 6 ticks behind the
-- pressed rect target, then inert. Pure visual state for the renderer.
---@return { active: boolean, tick: integer, target: string? } flash view
function PokedexController:_flashView()
  if self._flash == nil then
    return { active = false, tick = 0 }
  end
  return { active = true, tick = self._flash.tick, target = self._flash.id }
end

-- Publishes the entry fade envelope as per-pane black fades: 4 ticks
-- out to full black, 4 ticks back in, read by the composite shader.
---@return table[] per-pane fade entries with their black coefficient
function PokedexController:_paletteFades()
  local visual = self._transition
  if type(visual) ~= "table" then
    return {}
  end
  if visual.phase == "out" then
    local total = visual.ticks
    local coefficient = total > 0 and math.floor(16 * visual.tick / total + 0.5) or 0
    local target = { r = 0, g = 0, b = 0 }
    return {
      { pane = "information", target = target, coeff = math.min(16, coefficient) },
      { pane = "controls", target = target, coeff = math.min(16, coefficient) },
    }
  end
  if visual.phase == "in" then
    local total = visual.ticks
    local coefficient = total > 0 and math.floor(16 * (total - visual.tick) / total + 0.5) or 0
    local target = { r = 0, g = 0, b = 0 }
    return {
      { pane = "information", target = target, coeff = math.min(16, coefficient) },
      { pane = "controls", target = target, coeff = math.min(16, coefficient) },
    }
  end
  if visual.phase ~= "fade" then
    return {}
  end
  local tick = visual.tick
  if type(tick) ~= "number" then
    return {}
  end
  local total = PokedexController.FADE_TICKS
  local coefficient = math.floor(16 * (total - tick) / total + 0.5)
  if coefficient < 0 then
    coefficient = 0
  end
  if coefficient > 16 then
    coefficient = 16
  end
  local target = { r = 0, g = 0, b = 0 }
  return {
    { pane = "information", target = target, coeff = coefficient },
    { pane = "controls", target = target, coeff = coefficient },
  }
end

-- Native area marker silhouettes: the twelve width/height pairs behind
-- shape selection (sPokedexAreaMarkerSizes in pokedex_rodata.s), kept
-- beside the shape projection so the player overlap test uses the exact
-- source extents without a producer round trip.
local AREA_MARKER_SIZES = {
  { 8, 8 },
  { 16, 8 },
  { 24, 8 },
  { 32, 8 },
  { 40, 8 },
  { 48, 8 },
  { 8, 16 },
  { 8, 24 },
  { 8, 32 },
  { 8, 40 },
  { 16, 16 },
  { 24, 16 },
}

-- Area scrollbar family: the source size steps over the row count with
-- the shared scrollbar lengths around center 96 on a track of 86
-- (sPokedexAreaScrollbarSizeSteps, sPokedexScrollbarLengths and the
-- SyncAreaScrollbar center/track in the pinned sources).
local AREA_SCROLL_THRESHOLDS = { 1, 4, 7, 10, 13, 16, 20, 24, 255 }
local AREA_SCROLL_LENGTHS = { 86, 78, 70, 62, 54, 46, 38, 30, 22 }
local AREA_SCROLL_CENTER = 96
local AREA_SCROLL_TRACK = 86

---@param objects table[] intent list under projection
---@param subject string semantic subject behind the intent
---@param choice string selected animation choice behind the intent
---@param pane string authored engine pane behind the intent
---@param x integer native horizontal origin behind the intent
---@param y integer native vertical origin behind the intent
---@param age integer accepted ticks since the choice was installed
---@param instance integer? repeated-marker index behind the intent
local function emitIntent(objects, subject, choice, pane, x, y, age, instance)
  local record = { subject = subject, choice = choice, pane = pane, x = x, y = y, age = age, visible = true }
  if instance ~= nil then
    record.instance = instance
  end
  objects[#objects + 1] = record
end

---@param pageKey integer demand generation behind the projection
---@param key string per-generation object identity
---@param choice string selected animation choice behind the object
---@return integer accepted ticks since the choice was installed
function PokedexController:_trackObjectAge(pageKey, key, choice)
  if self._objectPage ~= pageKey then
    self._objectAges = {}
    self._objectPage = pageKey
  end
  local slot = self._objectAges[key]
  if slot == nil or slot.choice ~= choice then
    slot = { choice = choice, since = self._spriteTick }
    self._objectAges[key] = slot
  end
  return self._spriteTick - slot.since
end

---@param thresholds integer[] ascending count thresholds behind the bucket
---@param count integer ranked count behind the bucket
---@return integer 1-based bucket position behind the count
local function bucketIndex(thresholds, count)
  for position, threshold in ipairs(thresholds) do
    if count <= threshold then
      return position
    end
  end
  return #thresholds
end

---@param species string selected species behind the art
---@return string[]? ordered type names behind the selected specimen
function PokedexController:_selectionTypes(species)
  local form = self:_cryForm(species)
  local okForm, formRecord = pcall(self._monCatalog.form, self._monCatalog, species, form)
  if okForm and type(formRecord) == "table" and type(formRecord.types) == "table" then
    return formRecord.types
  end
  local okSpecies, definition = pcall(self._monCatalog.species, self._monCatalog, species)
  if okSpecies and type(definition) == "table" and type(definition.types) == "table" then
    return definition.types
  end
  return nil
end

---@param mapKey string? habitat map key behind the marker
---@param kind string? habitat row kind behind the marker
---@return integer 0-based native marker shape behind the row
function PokedexController:_areaMarkerShape(mapKey, kind)
  if kind == "dungeon" then
    if type(mapKey) ~= "string" then
      fail("browser area needs its dungeon map key", {})
    end
    local dungeonGeometry = checkTable(self._catalog.areaGeometry, "area geometry")
    local dungeonGeo = dungeonGeometry[mapKey]
    if type(dungeonGeo) ~= "table" or dungeonGeo.kind ~= "dungeon" then
      fail("browser area needs its dungeon geometry", { mapKey = mapKey })
    end
    local shape = dungeonGeo.markerShape
    if type(shape) ~= "number" or shape % 1 ~= 0 or shape < 0 or shape > 11 then
      fail("browser area needs its dungeon marker shape", { mapKey = mapKey })
    end
    return shape --[[@as integer]]
  end
  local geometry = self._catalog.areaGeometry
  if type(geometry) ~= "table" or type(mapKey) ~= "string" then
    return 0
  end
  local geo = geometry[mapKey]
  if type(geo) ~= "table" or geo.kind ~= "outdoor" or type(geo.rect) ~= "table" then
    return 0
  end
  local width, height = geo.rect.width, geo.rect.height
  if width == 1 then
    if height == 1 then
      return 0
    elseif height == 2 then
      return 6
    elseif height == 3 then
      return 7
    elseif height == 4 then
      return 8
    elseif height == 5 then
      return 9
    end
  elseif width == 2 then
    if height == 1 then
      return 1
    else
      return 10
    end
  elseif width == 3 then
    if height == 1 then
      return 2
    else
      return 11
    end
  elseif width == 4 then
    return 3
  elseif width == 5 then
    return 4
  elseif width == 6 then
    return 5
  end
  return 0
end

-- Native dex-flag order behind the language icons (sDexFlagToLanguage in
-- pokedex_language.c): flag 0 japanese, 1 english, 2 french, 3 german,
-- 4 italian, 5 spanish. UpdateLanguageIcons walks the cycle table
-- backwards (which 5 down to 0) and right-aligns the shown icons from
-- x 124 in 24px steps; the shown language highlights with anim flag
-- while the rest dim with anim flag + 6. Only the international view
-- gates the icons; SELECT cycling stays untouched.
local DEX_FLAG_LANGUAGES = { "japanese", "english", "french", "german", "italian", "spanish" }
local DEX_CYCLE_FLAGS = { 1, 2, 3, 4, 5, 0 }
local DEX_FLAG_BY_LANGUAGE = { japanese = 0, english = 1, french = 2, german = 3, italian = 4, spanish = 5 }

---@param objects table[] intent list under projection
---@param pageKey integer demand generation behind the projection
---@param species string selected species behind the art
local function projectLanguageObjects(self, objects, pageKey, species)
  if tryDex(self._dex, "hasInternationalDex") ~= true then
    return
  end
  local function ageOf(key, choice)
    return self:_trackObjectAge(pageKey, key, choice)
  end
  local acquired = {}
  local languages = tryDex(self._dex, "caughtLanguages", species)
  if type(languages) == "table" then
    for _, key in ipairs(languages) do
      acquired[key] = true
    end
  end
  local current = self._selection.language
  if type(current) ~= "string" then
    current = self._nativeLanguage
  end
  local shown = 0
  for which = 5, 0, -1 do
    local language = DEX_FLAG_LANGUAGES[DEX_CYCLE_FLAGS[which + 1] + 1]
    if language == self._nativeLanguage or acquired[language] == true then
      local choice = language
      if language ~= current then
        choice = language .. "-dim"
      end
      emitIntent(
        objects,
        "lang-flag",
        choice,
        "information",
        124 + 24 * (5 - shown),
        8,
        ageOf("lang-flag-" .. shown, choice)
      )
      shown = shown + 1
    end
  end
  if DEX_FLAG_BY_LANGUAGE[current] ~= nil then
    emitIntent(objects, "lang-current", current, "controls", 92, 136, ageOf("lang-current", current))
  end
end

---@param objects table[] intent list under projection
---@param pageKey integer demand generation behind the projection
local function projectGridObjects(self, objects, pageKey)
  local function ageOf(key, choice)
    return self:_trackObjectAge(pageKey, key, choice)
  end
  -- During a page turn the native hides the cursor, language indicators
  -- and selected-name window, animates the appropriate arrow, and moves
  -- the scrollbar on each of the 15 updates. Only the number/icon ring
  -- tracks the sliding content; overlays snap at the commit boundary.
  local turning = self._transition.phase == "turn"
  if not turning then
    local cursor = self._cursor
    emitIntent(
      objects,
      "cursor",
      "active",
      "controls",
      48 + 40 * (cursor % 5),
      24 + 40 * math.floor(cursor / 5),
      ageOf("cursor", "active")
    )
  end
  local lastPage = self:_gridLastPage()
  local length = self:_sparseLength()
  if self._page == "results" then
    lastPage = self:_resultsLastPage()
    length = #self._results
  end
  local upChoice = self._pageIndex > 0 and "enabled" or "disabled"
  local downChoice = self._pageIndex < lastPage and "enabled" or "disabled"
  if turning and type(self._transition.direction) == "number" then
    -- Native turn animates the arrow of the travel direction with its
    -- moving sequence (backward anim 6 / forward anim 9, 1-based 7/10)
    -- while the opposite arrow keeps its resting choice.
    if self._transition.direction < 0 then
      upChoice = "moving"
    elseif self._transition.direction > 0 then
      downChoice = "moving"
    end
  end
  emitIntent(objects, "arrow-up", upChoice, "controls", 242, 12, ageOf("arrow-up", upChoice))
  emitIntent(objects, "arrow-down", downChoice, "controls", 242, 140, ageOf("arrow-down", downChoice))
  local bucket = bucketIndex(PokedexController.SCROLL_THRESHOLDS, length)
  local scroll = self:_scrollbar(length, lastPage, self._pageIndex)
  if turning and type(self._transition.targetPage) == "number" and type(self._transition.tick) == "number" then
    local targetScroll = self:_scrollbar(length, lastPage, self._transition.targetPage)
    local tick = math.max(0, math.min(15, self._transition.tick))
    -- Native thumb recurrence: integer truncating step computed once
    -- from the settled endpoints, applied per update, synced at commit.
    -- A sub-15-pixel delta holds still during motion by construction.
    local delta = targetScroll.position - scroll.position
    local magnitude = math.floor(math.abs(delta) / 15)
    local step = delta < 0 and -magnitude or magnitude
    scroll = {
      length = scroll.length,
      position = scroll.position + step * tick,
      top = scroll.top,
      bottom = scroll.bottom,
    }
  end
  emitIntent(
    objects,
    "scrollbar",
    "size" .. (bucket - 1),
    "controls",
    242,
    scroll.position,
    ageOf("scrollbar", "size" .. (bucket - 1))
  )
  local selection = self:_selectionView()
  -- The leading return slot carries its own arrow over the first grid cell
  -- (sprite 25 at 48,24 on page 0, hidden once the list pages). It tracks
  -- the settled page only; page turns hide it like the cursor overlay.
  if self._page == "results" and self._pageIndex == 0 and not turning then
    emitIntent(objects, "return", "shown", "controls", 48, 24, ageOf("return", "shown"))
  end
  if self._nationalUnlocked == true and not turning then
    -- The switch sprite belongs to the sliding list cover: it tracks
    -- the published cover offset so the settled list parks it on the
    -- left edge like the source plane move.
    local x = self._mode == "johto" and 144 or 112
    emitIntent(objects, "dex-mode", "shown", "controls", x - self._coverOffset, 128, ageOf("dex-mode", "shown"))
  end
  -- Placeholder only for valid unseen holes inside the extent; slots
  -- beyond the extent use the empty end with no placeholder art.
  if selection.species == nil and self:_isSearchReturnSlot() ~= true and selection.detailVariant ~= "empty" then
    emitIntent(objects, "placeholder", "shown", "information", 48, 72, ageOf("placeholder", "shown"))
  end
  if type(selection.species) == "string" and not turning and tryDex(self._dex, "hasInternationalDex") == true then
    local languages = tryDex(self._dex, "caughtLanguages", selection.species)
    local foreign = false
    if type(languages) == "table" then
      for _, language in ipairs(languages) do
        if language ~= self._nativeLanguage then
          foreign = true
        end
      end
    end
    if foreign then
      emitIntent(objects, "intl-pair", "left", "controls", 64, 136, ageOf("intl-pair-left", "left"))
      emitIntent(objects, "intl-pair", "right", "controls", 184, 136, ageOf("intl-pair-right", "right"))
    end
  end
  -- Type, footprint and caught-mark art is native-language only: an
  -- acquired foreign language shows its own detail state without the
  -- native-only protected sprites.
  local nativeDetail = selection.language == self._nativeLanguage
  if selection.caught == true and nativeDetail and type(selection.species) == "string" then
    local species = selection.species
    local types = self:_selectionTypes(species)
    if type(types) == "table" and type(types[1]) == "string" then
      emitIntent(objects, "type-1", types[1], "information", 168, 72, ageOf("type-1", types[1]))
      if type(types[2]) == "string" and types[2] ~= types[1] then
        emitIntent(objects, "type-2", types[2], "information", 217, 72, ageOf("type-2", types[2]))
      end
    end
    local originHidden = species == "GIRATINA" and self:_cryForm(species) == 1
    if not originHidden then
      emitIntent(objects, "footprint", species, "information", 120, 80, ageOf("footprint", species))
    end
    emitIntent(objects, "caught-mark", "shown", "information", 112, 32, ageOf("caught-mark", "shown"))
  end
  if type(selection.species) == "string" then
    projectLanguageObjects(self, objects, pageKey, selection.species)
  end
end

---@param value integer height decimetres behind the handle
---@return integer[] four decimal digits behind the height readout
local function heightDigits(value)
  local feet, remainder = heightParts(value)
  return {
    feet >= 10 and math.floor(feet / 10) or nil,
    feet % 10,
    math.floor(remainder / 10),
    remainder % 10,
  }
end

---@param value integer weight hectograms behind the handle
---@return (integer?)[] five decimal digits behind the weight readout, nil for hidden leading zeroes
local function weightDigits(value)
  local shown = weightTenths(value)
  local digits = {}
  local started, divisor = false, 10000
  for position = 1, 5 do
    local digit = math.floor(shown / divisor)
    if digit ~= 0 or started or position >= 4 then
      started = true
      digits[position] = digit
    else
      digits[position] = nil
    end
    shown = shown % divisor
    divisor = math.floor(divisor / 10)
  end
  return digits
end

---@param bound integer slider bound behind the limit arrows
---@return string limit arrow choice behind the bound
local function limitChoice(bound)
  if bound == 0 then
    return "at-min"
  elseif bound == 152 then
    return "at-max"
  end
  return "mid"
end

---@param objects table[] intent list under projection
---@param pageKey integer demand generation behind the projection
---@param kind string height or weight editor kind behind the handles
---@param bounds { min: integer, max: integer } published slider bounds behind the handles
local function projectSliderObjects(self, objects, pageKey, kind, bounds)
  local function ageOf(key, choice)
    return self:_trackObjectAge(pageKey, key, choice)
  end
  local maxX = 52 + bounds.max
  local minX = 52 + bounds.min
  emitIntent(objects, "slider-max", kind, "controls", maxX, 68, ageOf("slider-max", kind))
  emitIntent(objects, "slider-min", kind, "controls", minX, 132, ageOf("slider-min", kind))
  local maxPhysical = sliderPhysical(self, kind, bounds.max)
  local minPhysical = sliderPhysical(self, kind, bounds.min)
  local maxDigits = kind == "height" and heightDigits(maxPhysical) or weightDigits(maxPhysical)
  local minDigits = kind == "height" and heightDigits(minPhysical) or weightDigits(minPhysical)
  local offsets = kind == "height" and { -20, -12, 4, 12 } or { -20, -12, -4, 4, 20 }
  local digitCount = kind == "height" and 4 or 5
  for position = 1, digitCount do
    local digit = maxDigits[position]
    if digit ~= nil then
      local key = "digit-max-" .. position
      emitIntent(objects, key, "d" .. digit, "controls", maxX + offsets[position], 64, ageOf(key, "d" .. digit))
    end
  end
  for position = 1, digitCount do
    local digit = minDigits[position]
    if digit ~= nil then
      local key = "digit-min-" .. position
      emitIntent(objects, key, "d" .. digit, "controls", minX + offsets[position], 136, ageOf(key, "d" .. digit))
    end
  end
  local maxChoice, minChoice = limitChoice(bounds.max), limitChoice(bounds.min)
  emitIntent(objects, "limit-max-left", maxChoice, "controls", 18, 60, ageOf("limit-max-left", maxChoice))
  emitIntent(objects, "limit-max-right", maxChoice, "controls", 238, 60, ageOf("limit-max-right", maxChoice))
  emitIntent(objects, "limit-min-left", minChoice, "controls", 18, 132, ageOf("limit-min-left", minChoice))
  emitIntent(objects, "limit-min-right", minChoice, "controls", 238, 132, ageOf("limit-min-right", minChoice))
end

-- Emits the source search cursor at its current dpad node: the graph
-- position for both the root menu and every editor, with the slider
-- handle nodes sitting on their live bounds.
---@param objects table[] intent list under projection
---@param pageKey integer demand generation behind the projection
local function projectSearchCursor(self, objects, pageKey)
  local editor = self._search:editorView()
  local kind, node, x, y
  if editor ~= nil then
    kind = editor.criterion
    node = editor.node or 0
    local graph = PokedexSearch.FOCUS[kind]
    assert(type(graph) == "table", "search editors carry their focus graph")
    local spec = graph.nodes[node + 1]
    assert(type(spec) == "table", "search focus nodes address the graph")
    x, y = spec.x, spec.y
    if (kind == "height" or kind == "weight") and (node == 0 or node == 1) then
      local bounds = self._search:criteria()[kind]
      assert(type(bounds) == "table", "search sliders carry their bounds")
      x = 52 + (node == 0 and bounds.max or bounds.min)
    end
  else
    node = self._searchMenu.node
    local spec = SEARCH_MENU_GRAPH.nodes[node + 1]
    assert(type(spec) == "table", "the search menu focus node addresses its graph")
    x, y = spec.x, spec.y
  end
  local choice = "n" .. node
  emitIntent(objects, "cursor", choice, "controls", x, y, self:_trackObjectAge(pageKey, "cursor", choice))
end

---@param objects table[] intent list under projection
---@param pageKey integer demand generation behind the projection
local function projectSearchObjects(self, objects, pageKey)
  projectSearchCursor(self, objects, pageKey)
  -- No dex-mode switch on search pages: retail creates no switch sprite
  -- behind the criteria or editor pages (the switch belongs to the
  -- sliding list cover and the return journey only).
  -- The successful search moves its SUB summary sprites with the same
  -- progress as the BG cells: the feedback and body icon ride the
  -- published row offset instead of pinning to fixed page positions.
  local moveDy = 0
  if self._feedback ~= nil and self._feedback.phase == "move" then
    moveDy = -8 * self._feedback.tick
  end
  if self._feedback ~= nil and self._feedback.phase ~= "wait" then
    local phase = self._feedback.phase
    local choice = phase == "label" and "label" or (phase == "retract" and "retract" or "rise")
    emitIntent(
      objects,
      "feedback",
      choice,
      "information",
      128,
      80 + moveDy,
      self:_trackObjectAge(pageKey, "feedback", choice)
    )
  end
  local editor = self._search:editorView()
  local shape = self._search:criteria().shape
  if shape ~= nil and (editor == nil or editor.kind == "shape") then
    local x, y = 224, 72 + moveDy
    if editor ~= nil then
      x, y = 152, 20 + moveDy
    end
    emitIntent(objects, "body-icon", shape, "controls", x, y, self:_trackObjectAge(pageKey, "body-icon", shape))
  end
  if type(editor) == "table" and (editor.kind == "height" or editor.kind == "weight") then
    local slider = editor.slider
    if type(slider) == "table" and type(slider.bounds) == "table" then
      projectSliderObjects(self, objects, pageKey, editor.kind, slider.bounds)
    end
  end
end

---@param area table<string, unknown> detached area projection behind the intents
---@return boolean whether the player stands inside a visible habitat marker
local function areaPlayerHit(self, area)
  local px, py = area.player.x * 8 + 68, area.player.y * 8 + 44
  local rows = area.rows
  local markers = area.markers
  for position = 2, #rows do
    local marker = markers[position - 1]
    local row = rows[position]
    if type(marker) == "table" and (area.row == 0 or area.row == position - 1) and type(row) == "table" then
      local shape = self:_areaMarkerShape(row.mapKey, row.kind)
      local size = AREA_MARKER_SIZES[shape + 1]
      if size ~= nil and type(marker.position) == "table" then
        local halfWidth, halfHeight = size[1] / 2, size[2] / 2
        if px >= marker.position.x - halfWidth and px < marker.position.x + halfWidth then
          if py >= marker.position.y - halfHeight and py < marker.position.y + halfHeight then
            return true
          end
        end
      end
    end
  end
  -- Special markers use the shape-0 8x8 extents like their placed art.
  if type(area.specialMarkers) == "table" then
    local selectedRow = area.rows[area.row + 1]
    for _, extra in ipairs(area.specialMarkers) do
      if
        type(extra) == "table"
        and type(extra.position) == "table"
        and (area.row == 0 or (type(selectedRow) == "table" and selectedRow.mapKey == extra.mapKey))
      then
        if px >= extra.position.x - 4 and px < extra.position.x + 4 then
          if py >= extra.position.y - 4 and py < extra.position.y + 4 then
            return true
          end
        end
      end
    end
  end
  return false
end

---@param area table<string, unknown> detached area projection behind the intents
---@return { length: integer, position: integer, top: integer, bottom: integer } area scrollbar geometry
local function areaScrollbarOf(area)
  local count = #area.rows
  local bucket = bucketIndex(AREA_SCROLL_THRESHOLDS, count)
  local length = AREA_SCROLL_LENGTHS[bucket]
  local half = math.floor(length / 2)
  local minY = AREA_SCROLL_CENTER - math.floor(AREA_SCROLL_TRACK / 2) + half
  local maxY = AREA_SCROLL_CENTER + math.floor(AREA_SCROLL_TRACK / 2) - half
  local y = maxY
  local last = count - 1
  if last > 0 and area.row ~= last then
    local step = math.floor((maxY - minY) * 256 / last)
    y = minY + math.floor(step * area.row / 256)
  end
  return { length = length, position = y, top = minY, bottom = maxY }
end

---@param objects table[] intent list under projection
---@param pageKey integer demand generation behind the projection
---@param area table<string, unknown> detached area projection behind the intents
local function projectAreaObjects(self, objects, pageKey, area)
  local function ageOf(key, choice)
    return self:_trackObjectAge(pageKey, key, choice)
  end
  local gender = self._playerGender == "female" and "female" or "male"
  local choice = gender
  if areaPlayerHit(self, area) then
    choice = gender .. "-here"
  end
  local record = {
    subject = "player",
    choice = choice,
    pane = "information",
    x = area.player.x * 8 + 68,
    y = area.player.y * 8 + 44,
    age = ageOf("player", choice),
    visible = area.player.visible == true,
  }
  objects[#objects + 1] = record
  emitIntent(objects, "time-cursor", "active", "controls", 32, 76 + 32 * area.time, ageOf("time-cursor", "active"))
  local instance = 0
  for position = 2, #area.rows do
    local marker = area.markers[position - 1]
    local row = area.rows[position]
    if type(marker) == "table" and type(row) == "table" and (area.row == 0 or area.row == position - 1) then
      instance = instance + 1
      local shape = self:_areaMarkerShape(row.mapKey, row.kind)
      local shapeChoice = "shape" .. shape .. "-" .. tostring(marker.palette or 0)
      local markerRecord = {
        subject = "marker",
        choice = shapeChoice,
        pane = "information",
        x = marker.position.x,
        y = marker.position.y,
        age = self:_trackObjectAge(pageKey, "marker-" .. instance, shapeChoice),
        visible = marker.visible == true,
        instance = instance,
      }
      objects[#objects + 1] = markerRecord
    end
  end
  -- Fixed special markers ride beside their dungeon row: every row while
  -- the list shows all, only the matching row once one is selected.
  if type(area.specialMarkers) == "table" then
    for _, extra in ipairs(area.specialMarkers) do
      local selectedRow = area.rows[area.row + 1]
      if
        type(extra) == "table"
        and type(extra.position) == "table"
        and (area.row == 0 or (type(selectedRow) == "table" and selectedRow.mapKey == extra.mapKey))
      then
        instance = instance + 1
        local extraChoice = "shape0-" .. tostring(extra.palette or 0)
        local extraRecord = {
          subject = "marker",
          choice = extraChoice,
          pane = "information",
          x = extra.position.x,
          y = extra.position.y,
          age = self:_trackObjectAge(pageKey, "marker-" .. instance, extraChoice),
          visible = extra.visible == true,
          instance = instance,
        }
        objects[#objects + 1] = extraRecord
      end
    end
  end
  local count = #area.rows
  local bucket = bucketIndex(AREA_SCROLL_THRESHOLDS, count)
  local scrollbar = areaScrollbarOf(area)
  local last = count - 1
  local scrollChoice = "size" .. (bucket - 1)
  emitIntent(objects, "scrollbar", scrollChoice, "controls", 242, scrollbar.position, ageOf("scrollbar", scrollChoice))
  local upChoice = area.row > 0 and "enabled" or "disabled"
  local downChoice = area.row < last and "enabled" or "disabled"
  emitIntent(objects, "arrow-up", upChoice, "controls", 242, 44, ageOf("arrow-up", upChoice))
  emitIntent(objects, "arrow-down", downChoice, "controls", 242, 148, ageOf("arrow-down", downChoice))
end

---@param objects table[] intent list under projection
---@param pageKey integer demand generation behind the projection
local function projectEntryObjects(self, objects, pageKey)
  local function ageOf(key, choice)
    return self:_trackObjectAge(pageKey, key, choice)
  end
  local tabIndex = 0
  if self._page == "size" then
    tabIndex = 1
  elseif self._page == "forms" then
    tabIndex = 2
  elseif self._page == "return" then
    tabIndex = 3
  end
  emitIntent(objects, "tab-cursor", "active", "controls", 32 + 64 * tabIndex, 176, ageOf("tab-cursor", "active"))
  if self._page == "area" and self._area ~= nil then
    projectAreaObjects(self, objects, pageKey, self._area:view())
  elseif self._page == "size" and self._size ~= nil then
    local size = self._size:view()
    if type(size.pans) == "table" and size.pans[1] ~= nil and size.pans[2] ~= nil then
      emitIntent(objects, "pan-left", "active", "controls", size.pans[1].x, size.pans[1].y, ageOf("pan-left", "active"))
      emitIntent(
        objects,
        "pan-right",
        "active",
        "controls",
        size.pans[2].x,
        size.pans[2].y,
        ageOf("pan-right", "active")
      )
    end
    emitIntent(objects, "beam-top", "active", "controls", 128, 104, ageOf("beam-top", "active"))
    emitIntent(objects, "beam-bottom", "active", "controls", 128, 104, ageOf("beam-bottom", "active"))
    local beamAngle = 0
    if type(size.weight) == "table" and type(size.weight.beamAngle) == "number" then
      beamAngle = size.weight.beamAngle
    end
    local beamBottom = objects[#objects]
    -- Sprite 7 rotates by the source angle; its affine matrix then
    -- translates the rendered art four pixels up without moving that
    -- rotation center. The separate top pivot stays at (128,104).
    beamBottom.rotation = 2 * math.pi * beamAngle / 65536
    beamBottom.y = 100
    local gender = self._playerGender == "female" and "female" or "male"
    local yOffset = 0
    local trainerScale = 1
    if type(size.height) == "table" then
      if type(size.height.trainer) == "table" then
        yOffset = size.height.trainer.yOffset or 0
      end
      if type(size.height.scale) == "table" and type(size.height.scale.trainer) == "number" then
        trainerScale = size.height.scale.trainer
      end
    end
    emitIntent(objects, "trainer", gender, "information", 184, 112 + yOffset, ageOf("trainer", gender))
    objects[#objects].scale = trainerScale
    -- The weight figure rides its pan: the player is on the right and
    -- the mon icon is on the left.
    if type(size.figures) == "table" and type(size.pans) == "table" and size.pans[2] ~= nil then
      for _, figure in ipairs(size.figures) do
        if figure.side == "trainer" and figure.visible ~= false then
          emitIntent(
            objects,
            "trainer-figure",
            gender,
            "controls",
            size.pans[2].x,
            figure.y,
            ageOf("trainer-figure", gender)
          )
          if figure.thrown == true then
            emitIntent(
              objects,
              "trainer-copy",
              gender,
              "information",
              size.pans[2].x,
              figure.y + 192,
              ageOf("trainer-copy", gender)
            )
          end
        end
      end
    end
  elseif self._page == "forms" and self._forms ~= nil then
    local forms = self._forms:view()
    local comparison = self._forms:comparison()
    if comparison ~= nil then
      local variants = forms.variants
      if type(variants) == "table" and #variants >= 3 then
        local corners = {
          { choice = "tl", x = 64, y = 56 },
          { choice = "tr", x = 192, y = 56 },
          { choice = "bl", x = 64, y = 128 },
          { choice = "br", x = 192, y = 128 },
        }
        for _, corner in ipairs(corners) do
          emitIntent(
            objects,
            "compare-frame",
            corner.choice,
            "controls",
            corner.x,
            corner.y,
            ageOf("compare-frame-" .. corner.choice, corner.choice)
          )
        end
      end
      local side = comparison.activeSide == 0 and "left" or "right"
      emitIntent(
        objects,
        "compare-side",
        side,
        "controls",
        side == "left" and 64 or 192,
        88,
        ageOf("compare-side", side)
      )
    else
      local count = type(forms.variants) == "table" and #forms.variants or 0
      local bucket = bucketIndex(PokedexForms.SCROLLBAR_THRESHOLDS, count)
      local scrollChoice = "size" .. (bucket - 1)
      emitIntent(
        objects,
        "scrollbar",
        scrollChoice,
        "controls",
        242,
        forms.scrollbar.position,
        ageOf("scrollbar", scrollChoice)
      )
      local upChoice = forms.row > 0 and "enabled" or "disabled"
      local downChoice = forms.row < count - 1 and "enabled" or "disabled"
      emitIntent(objects, "arrow-up", upChoice, "controls", 242, 12, ageOf("arrow-up", upChoice))
      emitIntent(objects, "arrow-down", downChoice, "controls", 242, 116, ageOf("arrow-down", downChoice))
    end
  end
end

---@param buffer table<string, unknown> source buffer behind the turn
---@param tick integer? accepted turn tick behind the row position
---@param direction integer? turn direction, 1 for the next page, -1 for the previous
---@param destBuffer table<string, unknown>? destination buffer behind recycled rows
---@return { x: integer, y: integer, entry: table<string, unknown>? }[] thirty native slot records
function PokedexController:_nativeSlots(buffer, tick, direction, destBuffer)
  local entries = {}
  if type(buffer) == "table" and type(buffer.entries) == "table" then
    entries = buffer.entries
  end
  local sourceFirst = 0
  if type(buffer) == "table" and type(buffer.firstIndex) == "number" then
    sourceFirst = buffer.firstIndex
  end
  local byIndex = {}
  for _, entry in ipairs(entries) do
    if type(entry) == "table" and type(entry.index) == "number" then
      byIndex[entry.index] = entry
    end
  end
  if type(destBuffer) == "table" and type(destBuffer.entries) == "table" then
    for _, entry in
      ipairs(destBuffer.entries --[[@as table[] ]])
    do
      if type(entry) == "table" and type(entry.index) == "number" and byIndex[entry.index] == nil then
        byIndex[entry.index] = entry
      end
    end
  end
  local steps = 0
  if type(tick) == "number" and tick > 0 then
    steps = math.floor(tick)
  end
  local backward = direction == -1
  local slots = {}
  for index = 1, 30 do
    local column = (index - 1) % 5
    local row = math.floor((index - 1) / 5)
    local x = 48 + 40 * column
    local y = 24 + 40 * row
    -- Native page turns recycle the 30-slot ring: a row scrolling past
    -- the edge rebinds to the preceding/succeeding entries, not the stale
    -- identities it carried. Track wraps so the wrapped row resolves to
    -- its destination global (source row +/- one full ring of 30).
    local wraps = 0
    for _ = 1, steps do
      if backward then
        local next = ((y + 8 + 16) % 240) - 16
        if next < y and y >= 200 then
          wraps = wraps - 1
        end
        y = next
      else
        local next = ((y - 8 + 16) % 240) - 16
        if next > y and y <= 0 then
          wraps = wraps + 1
        end
        y = next
      end
    end
    local global = sourceFirst + (index - 1) + wraps * 30
    local entry = byIndex[global]
    if entry == nil then
      entry = entries[index]
    end
    slots[index] = { x = x, y = y, entry = entry }
  end
  return slots
end

---@param selection table<string, unknown> detached selection snapshot
---@return string semantic detail state behind background and sprite selection
function PokedexController:_detailVariant(selection)
  if self._page == "results" and self._pageIndex == 0 and self._cursor == 0 then
    return "summary"
  end
  -- Validity follows the absolute list extent, knowledge stays
  -- independent: an unseen hole inside the sparse list keeps the normal
  -- details background, only slots beyond the extent use the empty end.
  local valid = true
  if self._page == "grid" then
    local global = self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor
    valid = self:_isValidGridSlot(global)
  elseif self._page == "results" then
    local global = self._pageIndex * PokedexController.RESULT_SLOTS + self._cursor
    valid = self:_isValidResultsSlot(global)
  end
  if valid ~= true then
    return "empty"
  end
  if type(selection.species) ~= "string" then
    return "native"
  end
  if selection.language ~= self._nativeLanguage then
    return "foreign"
  end
  return "native"
end

---@return { key: integer, mode: string, page: string, origin: string, selection: { species: string?, dexNumber: integer?, seen: boolean, caught: boolean, language: string, detailVariant: string }, counts: { seen: integer, caught: integer }, visual: { coverOffset: integer, barOffset: integer, paletteFades: table[], blend: table<string, unknown>, flash: table<string, unknown>, transition: table<string, unknown>, spriteTick: integer }, areaPan: { region: integer, offset: integer }, pictures: table[], text: table[], controls: table<string, unknown>, objects: table[]?, grid: table<string, unknown>?, search: table<string, unknown>?, area: table<string, unknown>?, size: table<string, unknown>?, forms: table<string, unknown>?, returnPanel: table<string, unknown>? } detached semantic snapshot for presentation
function PokedexController:view()
  local seen = tryDex(self._dex, "countSeen", self._mode)
  local caught = tryDex(self._dex, "countCaught", self._mode)
  local feedback = self._feedback
  local informationClip = type(feedback) == "table" and feedback.phase == "move" or false
  -- The successful search retract slides its already-composed MAIN layers
  -- up one tile row per accepted update while the information clip gates
  -- OBJ: a single published offset over the existing composition,
  -- never a generated cell inventory.
  local retract = nil
  if type(feedback) == "table" and feedback.phase == "move" then
    retract = { tick = feedback.tick, dy = -8 * feedback.tick }
  end
  -- The results priority switch follows the same slot state: the search
  -- summary parks SUB2 behind the summary text, the entry detail parks
  -- SUB3 behind it. Every other page keeps the base priority vector.
  local priorityVariant = nil
  if self._page == "results" then
    if self._pageIndex == 0 and self._cursor == 0 then
      priorityVariant = "summary"
    else
      priorityVariant = "detail"
    end
  end
  local snapshot = {
    key = self._key,
    mode = self._mode,
    nationalUnlocked = self._nationalUnlocked == true,
    page = self._page,
    origin = self._origin,
    selection = self:_selectionView(),
    counts = {
      seen = type(seen) == "number" and seen or 0,
      caught = type(caught) == "number" and caught or 0,
    },
    visual = {
      coverOffset = self._coverOffset,
      barOffset = 0,
      paletteFades = self:_paletteFades(),
      informationClip = informationClip,
      retract = retract,
      priorityVariant = priorityVariant,
      blend = self:_blendView(),
      flash = self:_flashView(),
      transition = { phase = self._transition.phase, tick = self._transition.tick },
      spriteTick = self._spriteTick,
    },
    measureProfile = self._profileName,
    areaPan = { region = self._areaPanRegion, offset = self._areaPanOffset },
    pictures = {},
    controls = {},
  }
  local turn = nil
  local turnTick, turnDirection = nil, nil
  if self._transition.phase == "turn" then
    turnTick = self._transition.tick
    turnDirection = self._transition.direction
    turn = {
      offset = 8 * self._transition.tick,
      direction = self._transition.direction,
    }
  end
  if self._page == "grid" then
    local buffers = { self:_gridBuffer() }
    if turn ~= nil then
      buffers[2] = self:_gridBufferAt(self._transition.targetPage)
    end
    snapshot.grid = {
      page = self._pageIndex,
      lastPage = self:_gridLastPage(),
      cursor = self._cursor,
      buffers = buffers,
      nativeSlots = self:_nativeSlots(buffers[1], turnTick, turnDirection, buffers[2]),
      scrollbar = self:_scrollbar(self:_sparseLength(), self:_gridLastPage(), self._pageIndex),
      turn = turn,
    }
    snapshot.pictures = self:_selectionPictures()
  elseif self._page == "search" then
    snapshot.search = {
      criteria = self._search:criteria(),
      focus = self._searchFocus,
      node = self._searchMenu.node,
    }
    local editor = self._search:editorView()
    if editor ~= nil then
      local kind = editor.criterion
      if kind ~= "height" and kind ~= "weight" then
        editor.options = self._search:editorOptions(kind)
      end
      snapshot.search.editor = editor
      snapshot.search.focus = editor.focus
      snapshot.search.node = editor.node
    end
    local slider = self._search:sliderView()
    if slider ~= nil then
      snapshot.search.slider = slider
    end
    if self._feedback ~= nil then
      snapshot.search.feedback = {
        phase = self._feedback.phase,
        bodyTick = self._feedback.tick,
        labelTick = self._feedback.tick,
        holdTick = self._feedback.tick,
        offset = 0,
      }
    end
  elseif self._page == "results" then
    local buffers = { self:_resultsBuffer() }
    if turn ~= nil then
      buffers[2] = self:_resultsBufferAt(self._transition.targetPage)
    end
    snapshot.grid = {
      page = self._pageIndex,
      lastPage = self:_resultsLastPage(),
      cursor = self._cursor,
      buffers = buffers,
      nativeSlots = self:_nativeSlots(buffers[1], turnTick, turnDirection, buffers[2]),
      scrollbar = self:_scrollbar(#self._results, self:_resultsLastPage(), self._pageIndex),
      turn = turn,
    }
    snapshot.pictures = self:_selectionPictures()
  elseif self._page == "area" and self._area ~= nil then
    snapshot.area = self._area:view()
    snapshot.area.scrollbar = areaScrollbarOf(snapshot.area)
    if self._transition.phase == "rows" and self._transition.kind == "area" then
      snapshot.area.scroll = { offset = -self._transition.step * self._transition.tick }
    end
  elseif self._page == "size" and self._size ~= nil then
    snapshot.size = self._size:view()
    local scale = self:_heightScale()
    if scale ~= nil then
      snapshot.size.height.scale = scale
    end
    snapshot.pictures = self:_entryPictures()
  elseif self._page == "forms" and self._forms ~= nil then
    snapshot.forms = self._forms:view()
    if self._transition.phase == "rows" and self._transition.kind == "forms" then
      snapshot.forms.scroll = {
        offset = -self._transition.step * self._transition.tick,
        iconOffset = -self._transition.step * 8 * self._transition.tick,
      }
    end
    snapshot.pictures = self:_entryPictures()
  elseif self._page == "return" then
    snapshot.returnPanel = { focused = true }
  end
  snapshot.text = self:_textSlots()
  local objects = {}
  if self._page == "grid" or self._page == "results" then
    projectGridObjects(self, objects, self._key)
  elseif self._page == "search" then
    projectSearchObjects(self, objects, self._key)
  elseif self._page == "area" or self._page == "size" or self._page == "forms" or self._page == "return" then
    projectEntryObjects(self, objects, self._key)
  end
  if #objects > 0 then
    snapshot.objects = objects
  end
  return snapshot
end

---@return table[] pending one-shot effects, cleared on read
function PokedexController:drainEffects()
  local pending = self._effects
  self._effects = {}
  return pending
end

---@return { kind: string }? the one-use close result
function PokedexController:takeResult()
  local result = self._result
  self._result = nil
  return result
end

function PokedexController:cancelPointerCapture()
  self._search:cancelDrag()
  if self._coverDrag ~= nil then
    self._coverOffset = self._coverDrag.preOffset
    self._coverDrag = nil
  end
  self._held = { left = false, right = false, touch = false }
end

function PokedexController:dispose()
  if self._disposed == true then
    return
  end
  self._disposed = true
  self._effects = {}
  self._coverDrag = nil
  self._feedback = nil
  self._area = nil
  self._size = nil
  self._forms = nil
end

return PokedexController
