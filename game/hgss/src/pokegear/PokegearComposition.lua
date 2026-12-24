-- Concrete pocket-gear composition for the retail field runtime: one owner
-- wires the durable companion state, the compiled catalog and asset
-- family, the civil clock, the audio boundary, the message references,
-- and the real world adapters into the normal screen factory, the
-- script host, the incoming-call owner, and the radio effect reader.
-- Construction order is fixed: shared state, calendar, and streams
-- first, then the catalog-backed world adapters, then the host, then
-- incoming, then the factories. Factories borrow shared state and read
-- live field owners only when a tab opens; the composition owns its
-- services; views own only their transient resources. Disposal releases
-- the owned services exactly once and never touches borrowed state,
-- committed contacts, gifts, markings, or surviving radio audio.
-- Source policy stays in the feature modules; this file only connects
-- owners. The bundle is closed, never a registry.
-- Pure wiring: no love dependency.

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")
local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local ScriptIdentity = require("libs.assets.src.ScriptIdentity")

---@class PokegearCompositionBundle
---@field screenFactory fun(entry: table<string, unknown>?): table<string, unknown>
---@field scriptHost table<string, unknown>
---@field incoming table<string, unknown>
---@field radioEffects table<string, unknown>
---@field mapContext fun(): table<string, unknown>
---@field flyDestinations fun(): string[]
---@field dispose fun()
local PokegearComposition = {}

-- The unresolved-greeting identity behind scripted and notified calls. Phone
-- greeting refs are per-contact phone-bank entries whose bank mapping the
-- runtime never serves, and the shared host cannot hold per-contact refs
-- anyway. Composition never installs this identity: callers supply resolved
-- references, and any path that mistakes this sentinel for real text fails
-- loudly through message resolution (and at composition through the guard
-- below). It is never displayed on any composed path: the
-- scheduler lane never views, and the idle list places no calls.
local UNRESOLVED_GREETING = "phone.greeting.unresolved"

-- The standard-bank script behind a forced phone trigger: the source starts
-- it as the raw std index 0x7FF (2000 + 47), whose body plays the two
-- PHONE0 tones, covers the screen, launches the call, restores the
-- overworld and reveals it again.
local PHONE_CALL_SCRIPT_BANK = 3
local PHONE_CALL_SCRIPT_INDEX = 47
-- The radio region names of the native header regions a field map carries.
local REGION_NAMES = { JOHTO = "johto", KANTO = "kanto" }

---@param value unknown
---@param what string
---@return table<string, unknown> the borrowed owner
local function checkOwner(value, what)
  if type(value) ~= "table" then
    Errors.raise(ScriptErrors.SCRIPT_SERVICE_MISSING, "companion composition borrows " .. what, {})
  end
  return value --[[@as table<string, unknown>]]
end

-- The ring tone owner over the composed field audio: the coordinator
-- speaks its source sequence identity while the runtime resolves the
-- audio symbol. Missing or partial audio (headless composition) means a
-- silent ring; the banner still notifies.
---@param audio table<string, unknown>?
---@return table<string, unknown>?
local function ringAudioFor(audio)
  if audio == nil then
    return nil
  end
  if type(audio.play) ~= "function" or type(audio.isEffectPlaying) ~= "function" or type(audio.stop) ~= "function" then
    return nil
  end
  local symbol = "SEQ_SE_GS_PHONE1"
  local function playRing(_, sequence)
    assert(sequence == "PHONE1", "the field ring tone plays its source sequence")
    audio:play(symbol)
  end
  local function isRingPlaying()
    return audio:isEffectPlaying(symbol)
  end
  return {
    playRing = playRing,
    isRingPlaying = isRingPlaying,
  }
end

-- Resolves the live region-map context: the current field map, its header
-- world-map placement, the live player position, and the profile gender
-- through the shared phone projection.
---@param runtime table<string, unknown>
---@param world table<string, unknown>
---@return table<string, unknown> the region-map context
local function liveMapContext(runtime, world)
  local session = checkOwner(runtime.session, "the live field session")
  local currentMap = checkOwner(session.currentMap, "the live field map")
  local mapSymbol = currentMap.mapSymbol
  if type(mapSymbol) ~= "string" or mapSymbol == "" then
    Errors.raise(ScriptErrors.FEATURE_UNAVAILABLE, "the region map needs its live map symbol", {})
  end
  local player = checkOwner(runtime.player, "the live player")
  local playerData = checkOwner(runtime.playerData, "the live player data")
  local fieldData = checkOwner(currentMap.fieldData, "the live field map data")
  local profile = playerData.profile
  assert(type(profile) == "table", "the region map reads the live profile")
  local playerGender = ({ [0] = "male", [1] = "female" })[profile.gender]
  if playerGender == nil then
    Errors.raise(ScriptErrors.FEATURE_UNAVAILABLE, "the region map needs a known player gender", {})
  end
  local mapInit = world.mapInit --[[@as fun(self: table<string, unknown>, field: table<string, unknown>): table<string, unknown>]]
  assert(type(mapInit) == "function", "map contexts resolve through the shared phone projection")
  return mapInit(world, {
    mapSymbol = mapSymbol,
    playerX = assert(player.fieldX, "the region map reads the live player column"),
    playerZ = assert(player.fieldZ, "the region map reads the live player row"),
    worldMap = assert(fieldData.worldMap, "the region map reads the header world-map placement"),
    playerGender = playerGender,
  })
end

-- Derives contact placements from the compiled phonebook: each contact's
-- native map resolves through the compiled location table. Contacts on
-- unmapped maps project nothing rather than a fabricated location.
---@param catalog table<string, unknown>
---@return table<string, string> contact key to location key
local function contactPlaces(catalog)
  local contacts = assert(catalog.contacts, "placements read the compiled contacts")
  assert(type(contacts) == "table", "placements read the compiled contact list")
  local locations = assert(catalog.locations, "placements read the compiled locations")
  assert(type(locations) == "table", "placements read the compiled location list")
  local locationByMapRef = {}
  for _, record in
    ipairs(locations --[[@as table<integer, unknown>]])
  do
    local entry = record --[[@as table<string, unknown>]]
    if type(entry.mapRef) == "number" and type(entry.key) == "string" then
      locationByMapRef[entry.mapRef] = entry.key
    end
  end
  local places = {}
  for _, record in
    ipairs(contacts --[[@as table<integer, unknown>]])
  do
    local entry = record --[[@as table<string, unknown>]]
    if type(entry.key) == "string" and type(entry.mapId) == "number" then
      local location = locationByMapRef[entry.mapId]
      if location ~= nil then
        places[entry.key] = location
      end
    end
  end
  return places
end

-- Samples the live roamer records once for the region map tab: only key,
-- species, location, and lifecycle cross the boundary, sorted by key for a
-- deterministic snapshot. The map never moves a roamer and never draws;
-- reopening samples fresh owners. A runtime without a roamer owner fails
-- loudly instead of projecting an empty map.
---@param runtime table<string, unknown>
---@return table<integer, table<string, unknown>> the creation-time roamer snapshot
local function roamerSnapshot(runtime)
  local roamers = checkOwner(runtime.roamerState, "the live roamer state")
  local capture = roamers.capture --[[@as fun(self: table<string, unknown>): table<string, unknown>]]
  assert(type(capture) == "function", "roamer snapshots read through the encounter owner")
  local taken = capture(roamers)
  assert(type(taken) == "table", "roamer snapshots read the encounter capture")
  local records = (taken --[[@as table<string, unknown>]]).roamers
  assert(type(records) == "table", "roamer snapshots read the roamer records")
  local projection = {}
  for key, record in
    pairs(records --[[@as table<string, table<string, unknown>>]])
  do
    assert(type(record) == "table", "the roamer capture carries records")
    local mon = record.mon
    assert(type(mon) == "table", "roamer records carry their mon")
    projection[#projection + 1] = {
      key = key,
      species = (mon --[[@as table<string, unknown>]]).species,
      location = record.location,
      lifecycle = record.lifecycle,
    }
  end
  table.sort(projection, function(first, second)
    return (first --[[@as table<string, unknown>]]).key < (second --[[@as table<string, unknown>]]).key
  end)
  return projection
end

-- The broadcast world projection behind the radio card: daily identity,
-- field events, the live daily outbreak selection, dex, and bag through
-- their live owners. Every dependency is required; a missing owner fails
-- loudly instead of inventing broadcast facts.
---@param runtime table<string, unknown>
---@param state table<string, unknown>
---@param calendar table<string, unknown>
---@param region string the reception region name ("johto" or "kanto")
---@return table<string, unknown> the broadcast world projection
function PokegearComposition.radioWorld(runtime, state, calendar, region)
  local RadioWorldContext = require("game.hgss.src.pokegear.RadioWorldContext")
  local scripts = checkOwner(runtime.scripts, "the live field scripts")
  local currentOutbreak = runtime.currentOutbreak
  if type(currentOutbreak) ~= "function" then
    Errors.raise(ScriptErrors.FEATURE_UNAVAILABLE, "the radio broadcast needs the live daily outbreak projection", {})
  end
  local function currentOutbreakProjection()
    return currentOutbreak(runtime)
  end
  local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")
  local playerData = checkOwner(runtime.playerData, "the live player data")
  local profile = checkOwner(playerData.profile, "the live player profile")
  local progression = PlayerProgression.new(profile)
  local function badgeCount()
    local count = 0
    for _, key in ipairs(PlayerProgression.BADGE_ORDER) do
      if progression:hasBadge(key) then
        count = count + 1
      end
    end
    return count
  end
  local function hasBadge(key)
    return progression:hasBadge(key)
  end
  local badges = { count = badgeCount, has = hasBadge }
  local function projectTalkMaps(regionName, includeRoutes4748)
    local project = runtime.radioTalkMaps
    assert(type(project) == "function", "the field runtime projects talk candidate maps")
    return project(runtime, regionName, includeRoutes4748)
  end
  local talkMaps = projectTalkMaps
  local world = RadioWorldContext.new({
    state = state,
    calendar = calendar,
    eventState = checkOwner(scripts.worldState, "the live world event store"),
    currentOutbreak = currentOutbreakProjection,
    dex = checkOwner(runtime.dexKnowledge, "the live dex knowledge"),
    bag = checkOwner(runtime.bagService, "the live bag service"),
    badges = badges,
    talkMaps = talkMaps,
    region = region,
  })
  return world
end

-- The live radio facts behind channel selection (source
-- Radio_GetAvailableChannels): the current map's header region, its
-- membership in the compiled reception sets (Alph, Mahogany, and the maps
-- whose header refuses a radio signal), and the live story-flag set read
-- through the borrowed field event store. This only ever selects a named
-- table, never real audio.
---@param runtime table<string, unknown>
---@param catalog table<string, unknown> the borrowed compiled map catalog
---@return { map: table<string, unknown>, flags: table<string, unknown>, readFlags: fun(): table<string, boolean> }
function PokegearComposition.radioFacts(runtime, catalog)
  local session = checkOwner(runtime.session, "the live field session")
  local currentMap = checkOwner(session.currentMap, "the live field map")
  local mapSymbol = currentMap.mapSymbol
  if type(mapSymbol) ~= "string" or mapSymbol == "" then
    Errors.raise(ScriptErrors.FEATURE_UNAVAILABLE, "channel selection needs its live map", {})
  end
  assert(type(catalog) == "table", "channel selection borrows its compiled catalog")
  local reception = catalog.reception --[[@as table<string, unknown>]]
  assert(
    type(reception) == "table"
      and type(reception.alph) == "table"
      and type(reception.mahogany) == "table"
      and type(reception.forbidden) == "table",
    "channel selection reads its compiled reception sets"
  )
  local fieldData = checkOwner(currentMap.fieldData, "the live field map data")
  local region = REGION_NAMES[fieldData.region]
  assert(region ~= nil, "the live field map carries its native header region")
  local function inReceptionSet(set)
    for _, symbol in
      ipairs(set --[[@as table<integer, unknown>]])
    do
      if symbol == mapSymbol then
        return true
      end
    end
    return false
  end
  local inAlph = inReceptionSet(reception.alph)
  local inMahogany = inReceptionSet(reception.mahogany)
  local forbidden = inReceptionSet(reception.forbidden)
  local scripts = checkOwner(runtime.scripts, "the live field scripts")
  local events = checkOwner(scripts.worldState, "the live world event store")
  local isFlagSet = events.isFlagSet --[[@as fun(self: table<string, unknown>, flag: integer): boolean]]
  assert(type(isFlagSet) == "function", "channel selection reads story facts through the field event store")
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local flagsByName = FieldScriptSymbols.flagsByName
  assert(type(flagsByName) == "table", "channel selection reads its field flag identities")
  local getVar = events.getVar --[[@as fun(self: table<string, unknown>, variable: integer): integer]]
  assert(type(getVar) == "function", "channel selection reads the takeover scene through the field event store")
  local takeoverVariable = FieldScriptSymbols.variablesByName.VAR_SCENE_ROCKET_TAKEOVER --[[@as integer]]
  assert(type(takeoverVariable) == "number", "the takeover scene variable carries its field identity")
  local function readFlags()
    local scene = getVar(events, takeoverVariable)
    return {
      powerRestored = isFlagSet(events, flagsByName.FLAG_RESTORED_POWER) == true,
      kantoExpansion = isFlagSet(events, flagsByName.FLAG_GOT_EXPN_CARD) == true,
      hideoutCleared = isFlagSet(events, flagsByName.FLAG_ROCKET_HIDEOUT_CLEARED) == true,
      rocketTakeover = type(scene) == "number" and scene >= 2 and scene <= 4,
    }
  end
  return {
    map = { key = mapSymbol, region = region, allowsRadio = forbidden ~= true, alph = inAlph, mahogany = inMahogany },
    flags = readFlags(),
    readFlags = readFlags,
  }
end

-- The region map's text and flag facts over the live owners: region names,
-- landmark names, and flavor text read through the field message provider,
-- and the flypoint visited flags through the field event store. Saved
-- marking words are decimal word identities; the shared catalog resolves
-- their display fragments once through the numeric transport.
---@param runtime table<string, unknown>
---@return table<string, unknown> messages
---@return table<string, unknown> facts
local function regionMapOwners(runtime)
  local provider = checkOwner(runtime.messageProvider, "the live message provider")
  local acquire = provider.acquireBank --[[@as fun(self: table<string, unknown>, bank: integer): table<string, unknown>?, Errors.Error?]]
  local release = provider.releaseBank --[[@as fun(self: table<string, unknown>, bank: integer)]]
  local get = provider.get --[[@as fun(self: table<string, unknown>, bank: integer, entry: integer): table<string, unknown>?]]
  local function read(bank, entry)
    assert(acquire(provider, bank), "the region map text bank is available")
    local template = get(provider, bank, entry)
    release(provider, bank)
    assert(type(template) == "table", "the region map text entry is available")
    return (template --[[@as table<string, unknown>]]).text --[[@as string]]
  end
  local function regionName(name)
    return read(273, name == "johto" and 1 or 0)
  end
  local function landmarkName(entry)
    return read(279, entry)
  end
  local function flavorText(entry)
    return read(273, entry)
  end
  local function flyPrompt(landmark)
    if landmark == nil then
      return read(273, 4)
    end
    return (read(273, 5):gsub("{STRVAR_1[^}]*}", landmark))
  end
  local function closeLabel()
    return read(273, 6)
  end
  local function menuLabel(index)
    return read(273, 7 + index)
  end
  local function wordText(key)
    local catalog = runtime.easyChatCatalog
    if catalog == nil then
      return key
    end
    local id = tonumber(key)
    if id == nil then
      return key
    end
    local shared = catalog
    if type(shared.wordTokens) ~= "function" then
      local EasyChatCatalog = require("libs.hgss.src.ui.EasyChatCatalog")
      shared = EasyChatCatalog.new(catalog)
    end
    local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
    local ok, resolved = pcall(shared.wordTokens, shared, id)
    if not ok then
      error("saved marking word is not a known identity: " .. key, 0)
    end
    return FieldMessageText.tokensToText(resolved)
  end
  local messages = {
    region = regionName,
    landmark = landmarkName,
    flavor = flavorText,
    flyPrompt = flyPrompt,
    close = closeLabel,
    menuLabel = menuLabel,
    word = wordText,
  }
  local scripts = checkOwner(runtime.scripts, "the live field scripts")
  local events = checkOwner(scripts.worldState, "the live world event store")
  local isFlagSet = events.isFlagSet --[[@as fun(self: table<string, unknown>, flag: integer): boolean]]
  assert(type(isFlagSet) == "function", "flypoint flags read through the field event store")
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local firstFlypointFlag = assert(FieldScriptSymbols.flagsByName.FLAG_SYS_FLYPOINT_PALLET, "flypoint flags are named")
  local function flypointVisited(index)
    return isFlagSet(events, firstFlypointFlag + index) == true
  end
  return messages, { flypointVisited = flypointVisited }
end

-- The radio broadcast line adapter: resolves one supplied message
-- reference through the real field message provider, constructing its
-- substitution context from the caller's semantic parameters and the
-- existing label, species, and player-name owners, then releases the bank
-- on every path. The returned formatted record is detached and carries
-- valid provider-produced Unicode text.
---@param runtime table<string, unknown>
---@param catalog table<string, unknown>
---@return { line: fun(_, bank: integer, entry: integer, params: table<string, unknown>?): table<string, unknown> }
local function radioMessageFormatter(runtime, catalog)
  local FieldMessageProvider = require("libs.hgss.src.interaction.FieldMessageProvider")
  local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
  local Episodes = require("game.hgss.src.pokegear.radio.Episodes")
  local provider = checkOwner(runtime.messageProvider, "the live message provider")
  local acquire = provider.acquireBank --[[@as fun(self: table<string, unknown>, bank: integer): table<string, unknown>?, Errors.Error?]]
  local release = provider.releaseBank --[[@as fun(self: table<string, unknown>, bank: integer)]]
  local get = provider.get --[[@as fun(self: table<string, unknown>, bank: integer, entry: integer): table<string, unknown>?, Errors.Error?]]
  local format = provider.format --[[@as fun(self: table<string, unknown>, template: table<string, unknown>, context: table<string, unknown>, resolvers: table<integer, function>): table<string, unknown>]]
  assert(
    type(acquire) == "function"
      and type(release) == "function"
      and type(get) == "function"
      and type(format) == "function",
    "broadcast lines resolve through the live message provider"
  )
  local function fail(message, context)
    Errors.raise("POKEGEAR_RADIO_MESSAGE_INVALID", message, context or {})
  end
  local function fontDef()
    local font = checkOwner(runtime.fontDef, "the live field font")
    assert(type(font.charmap) == "table", "the broadcast formatter reads the live field charmap")
    return font
  end
  local function glyphTokens(text, bank, entry, parameter)
    if type(text) ~= "string" then
      fail(
        "broadcast message "
          .. tostring(bank)
          .. "."
          .. tostring(entry)
          .. " parameter "
          .. parameter
          .. " must resolve text",
        {
          bankId = bank,
          messageId = entry,
          parameter = parameter,
        }
      )
    end
    local ok, tokens = pcall(FieldMessageProvider.asciiGlyphTokens, text, fontDef())
    if not ok or type(tokens) ~= "table" then
      fail(
        "broadcast message "
          .. tostring(bank)
          .. "."
          .. tostring(entry)
          .. " parameter "
          .. parameter
          .. " is not representable in field glyphs",
        { bankId = bank, messageId = entry, parameter = parameter, value = text, cause = not ok and tokens or nil }
      )
    end
    return tokens --[[@as table]]
  end
  local function readLabelCount(bank, entry)
    local acquired, acquireErr = acquire(provider, bank)
    if acquired == nil or acquired == false then
      fail(
        "broadcast message "
          .. tostring(bank)
          .. "."
          .. tostring(entry)
          .. " cannot open its label bank "
          .. tostring(bank),
        { bankId = bank, messageId = entry, cause = acquireErr }
      )
    end
    local count = (acquired --[[@as table<string, unknown>]]).messageCount
    if type(count) ~= "number" then
      local okRelease, releaseErr = pcall(release, provider, bank)
      if not okRelease and releaseErr ~= nil then
        fail("broadcast message " .. tostring(bank) .. "." .. tostring(entry) .. " cannot release its label bank", {
          bankId = bank,
          messageId = entry,
        })
      end
      fail(
        "broadcast message "
          .. tostring(bank)
          .. "."
          .. tostring(entry)
          .. " label bank "
          .. tostring(bank)
          .. " carries no message count",
        { bankId = bank, messageId = entry }
      )
    end
    release(provider, bank)
    return count --[[@as integer]]
  end
  local function formatLine(bank, entry, params, allowPassword)
    if type(bank) ~= "number" or bank % 1 ~= 0 or bank < 0 then
      fail("broadcast message reference has an invalid bank " .. tostring(bank), { bankId = bank, messageId = entry })
    end
    if type(entry) ~= "number" or entry % 1 ~= 0 or entry < 0 then
      fail("broadcast message " .. tostring(bank) .. " has an invalid entry " .. tostring(entry), {
        bankId = bank,
        messageId = entry,
      })
    end
    if params ~= nil and type(params) ~= "table" then
      fail("broadcast message " .. tostring(bank) .. "." .. tostring(entry) .. " carries non-record parameters", {
        bankId = bank,
        messageId = entry,
      })
    end
    local context = params or {}
    local acquired, acquireErr = acquire(provider, bank)
    if acquired == nil or acquired == false then
      fail(
        "broadcast message "
          .. tostring(bank)
          .. "."
          .. tostring(entry)
          .. " cannot acquire its bank: "
          .. tostring(acquireErr and acquireErr.message or acquireErr),
        { bankId = bank, messageId = entry, cause = acquireErr, params = context }
      )
    end
    local ok, result = pcall(function()
      local template, getErr = get(provider, bank, entry)
      if type(template) ~= "table" then
        fail(
          "broadcast message "
            .. tostring(bank)
            .. "."
            .. tostring(entry)
            .. " is unavailable: "
            .. tostring(getErr and getErr.message or getErr),
          { bankId = bank, messageId = entry, cause = getErr, params = context }
        )
      end
      local templateRecord = template --[[@as table<string, unknown>]]
      local function playerNameTokens()
        local playerData = checkOwner(runtime.playerData, "the live player data")
        local profile = checkOwner(playerData.profile, "the live player profile")
        return glyphTokens(assert(profile.name, "the live player profile carries its name"), bank, entry, "playerName")
      end
      local function speciesTokens(value)
        local monCatalog = checkOwner(runtime.monCatalog, "the live mon catalog")
        local okRecord, resolved = pcall(function()
          if type(value) == "string" and value ~= "" then
            return monCatalog:species(value)
          elseif type(value) == "number" and value % 1 == 0 then
            return monCatalog:speciesByNativeId(value)
          end
          return nil
        end)
        if not okRecord or type(resolved) ~= "table" or type(resolved.name) ~= "string" or resolved.name == "" then
          fail(
            "broadcast message "
              .. tostring(bank)
              .. "."
              .. tostring(entry)
              .. " parameter species cannot resolve "
              .. tostring(value),
            {
              bankId = bank,
              messageId = entry,
              parameter = "species",
              value = value,
              cause = not okRecord and resolved or nil,
            }
          )
        end
        assert(
          type(resolved) == "table" and type(resolved.name) == "string" and resolved.name ~= "",
          "the resolved species record carries its name"
        )
        return glyphTokens(resolved.name, bank, entry, "species")
      end
      local function landmarkTokens(value)
        if type(value) == "string" and value ~= "" then
          return glyphTokens(value, bank, entry, "landmark")
        end
        if type(value) ~= "number" or value % 1 ~= 0 or value < 0 then
          fail(
            "broadcast message "
              .. tostring(bank)
              .. "."
              .. tostring(entry)
              .. " parameter landmark must name a section",
            { bankId = bank, messageId = entry, parameter = "landmark", value = value }
          )
        end
        local labels = catalog.landmarkLabels
        if
          type(labels) ~= "table"
          or type(labels.bank) ~= "number"
          or type(labels.fallbackBank) ~= "number"
          or type(labels.fallbackEntry) ~= "number"
        then
          fail(
            "broadcast message "
              .. tostring(bank)
              .. "."
              .. tostring(entry)
              .. " cannot resolve its landmark label owner",
            { bankId = bank, messageId = entry, parameter = "landmark" }
          )
        end
        local labelBank, labelEntry = labels.bank, value
        local count = readLabelCount(labelBank, entry)
        if labelEntry == 0 or labelEntry >= count then
          labelBank, labelEntry = labels.fallbackBank, labels.fallbackEntry
        end
        local formatted = formatLine(labelBank, labelEntry, {}, true)
        return glyphTokens(formatted.text, bank, entry, "landmark")
      end
      local function passwordTokens(value)
        if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value >= 30 then
          fail(
            "broadcast message "
              .. tostring(bank)
              .. "."
              .. tostring(entry)
              .. " parameter password must be a thirty-entry index",
            { bankId = bank, messageId = entry, parameter = "password", value = value }
          )
        end
        local formatted =
          formatLine(Episodes.PASSWORD_LABEL_BANK, Episodes.PASSWORD_LABEL_ENTRY_BASE + value, {}, false)
        return glyphTokens(formatted.text, bank, entry, "password")
      end
      local function scalarTokens(value, parameter)
        if type(value) ~= "string" and type(value) ~= "number" then
          fail(
            "broadcast message "
              .. tostring(bank)
              .. "."
              .. tostring(entry)
              .. " parameter "
              .. parameter
              .. " has no text form",
            { bankId = bank, messageId = entry, parameter = parameter, value = value }
          )
        end
        return glyphTokens(tostring(value), bank, entry, parameter)
      end
      local function resolveParameter(value, parameter)
        if parameter == "species" then
          return speciesTokens(value)
        elseif parameter == "landmark" then
          return landmarkTokens(value)
        elseif parameter == "password" then
          return passwordTokens(value)
        end
        return scalarTokens(value, parameter)
      end
      local function selectParameter(args, contextRecord)
        local slot = type(args) == "table" and args[1] or 0
        if slot == 1 then
          if contextRecord.species ~= nil then
            return contextRecord.species, "species"
          end
          return nil, nil
        elseif slot == 2 then
          if contextRecord.phrase1 ~= nil then
            return contextRecord.phrase1, "phrase1"
          end
          return nil, nil
        elseif slot == 3 then
          if contextRecord.phrase2 ~= nil then
            return contextRecord.phrase2, "phrase2"
          end
          return nil, nil
        end
        local order = { "landmark", "password", "species", "phrase1", "phrase2", "episode", "step" }
        for _, parameter in ipairs(order) do
          local value = contextRecord[parameter]
          if value ~= nil then
            return value, parameter
          end
        end
        return nil, nil
      end
      local function resolveStrvar(args, contextRecord)
        local value, parameter = selectParameter(args, contextRecord)
        if value == nil or parameter == nil then
          return nil
        end
        if parameter == "password" and not allowPassword then
          return nil
        end
        return resolveParameter(value, parameter)
      end
      local function playerNameResolver()
        return playerNameTokens()
      end
      local function strvarResolver(_, args)
        return resolveStrvar(args, context)
      end
      local resolvers = {}
      local seen = {}
      local tokens = templateRecord.tokens
      if type(tokens) ~= "table" then
        fail("broadcast message " .. tostring(bank) .. "." .. tostring(entry) .. " carries no token stream", {
          bankId = bank,
          messageId = entry,
        })
      end
      for _, token in
        ipairs(tokens --[[@as table<integer, table<string, unknown>>]])
      do
        if token.kind == "substitution" then
          local control = assert(token.control, "a substitution token carries its control code")
          if seen[control] == nil then
            seen[control] = true
            if control == FieldMessageText.TRNAME then
              resolvers[control] = playerNameResolver
            elseif FieldMessageText.isStrvarFamily(control) then
              resolvers[control] = strvarResolver
            end
          end
        end
      end
      local formatted = format(provider, templateRecord, context, resolvers)
      if
        type(formatted) ~= "table" or type((formatted --[[@as table<string, unknown>]]).text) ~= "string"
      then
        fail("broadcast message " .. tostring(bank) .. "." .. tostring(entry) .. " did not format as a text record", {
          bankId = bank,
          messageId = entry,
        })
      end
      local record = formatted --[[@as table<string, unknown>]]
      if record.hadUnresolvedSubstitutions == true then
        fail(
          "broadcast message " .. tostring(bank) .. "." .. tostring(entry) .. " has an unresolved substitution",
          { bankId = bank, messageId = entry, params = context }
        )
      end
      return formatted
    end)
    release(provider, bank)
    if not ok then
      error(result, 0)
    end
    return result
  end
  local function line(_, bank, entry, params)
    local formatted = formatLine(bank, entry, params, true)
    local record = formatted --[[@as table<string, unknown>]]
    return {
      bankId = record.bankId,
      messageId = record.messageId,
      text = record.text,
      tokens = record.tokens,
      hadUnresolvedSubstitutions = false,
    }
  end
  return { line = line }
end

-- Narrow radio text interface over the live field message provider: each
-- call resolves one supplied reference and parameters to a detached
-- formatted record. Kept as a named seam beside composition for callers
-- that read only broadcast text.
---@param runtime table<string, unknown>
---@param catalog table<string, unknown>
---@return { line: fun(_, bank: integer, entry: integer, params: table<string, unknown>?): table<string, unknown> }
function PokegearComposition.radioMessages(runtime, catalog)
  return radioMessageFormatter(runtime, catalog)
end

-- Binds the radio programs' semantic playback roles to the canonical audio
-- symbols supplied by the adopted catalog while every other audio caller
-- keeps its canonical references. The facade borrows the field audio owner
-- and keeps no latch of its own.
---@param audio table<string, unknown>
---@param bindings RadioAudioBindings
---@return table<string, unknown> facade
local function bindRadioAudio(audio, bindings)
  assert(type(audio) == "table", "the radio programs need the field audio facade")
  local requiredMethods = {
    "playRadio",
    "stopRadio",
    "pauseRadio",
    "resumeRadio",
    "currentRadioSequence",
    "currentRadioSymbol",
    "radioIsPlaying",
  }
  for _, method in ipairs(requiredMethods) do
    assert(type(audio[method]) == "function", "the field audio facade answers " .. method .. " for the radio programs")
  end
  local facade = {}
  ---@param role string
  ---@return boolean
  function facade:playRadio(role)
    local canonical = bindings:symbolForRole(role)
    assert(canonical ~= nil, "radio shows request a bound semantic role, got " .. tostring(role))
    return audio:playRadio(canonical)
  end
  ---@param fadeFrames integer?
  function facade:stopRadio(fadeFrames)
    audio:stopRadio(fadeFrames)
  end
  function facade:pauseRadio()
    audio:pauseRadio()
  end
  function facade:resumeRadio()
    audio:resumeRadio()
  end
  ---@return integer?
  function facade:currentRadioSequence()
    return audio:currentRadioSequence()
  end
  ---@return string?
  function facade:currentRadioSymbol()
    return audio:currentRadioSymbol()
  end
  ---@return string?
  function facade:currentRadioRole()
    local symbol = audio:currentRadioSymbol()
    if symbol == nil then
      return nil
    end
    return bindings:roleForSymbol(symbol)
  end
  ---@return boolean
  function facade:radioIsPlaying()
    return audio:radioIsPlaying()
  end
  return facade
end

-- Builds the closed card-factory set over the shared owners. Factories
-- stay lazy: controllers construct at open, never at composition, so an
-- unopened tab costs nothing. Bodies assert their live owners at open
-- and fail loudly when production cannot supply them.
---@param runtime table<string, unknown>
---@param shared table<string, unknown>
---@return table<string, fun(context: table<string, unknown>): table<string, unknown>>
local function cardFactories(runtime, shared)
  local state = shared.state --[[@as table<string, unknown>]]
  local catalog = shared.catalog --[[@as table<string, unknown>]]
  local assets = shared.assets --[[@as table<string, unknown>]]
  local messages = shared.messages --[[@as table<string, unknown>]]
  local world = shared.world --[[@as table<string, unknown>]]
  local audio = shared.audio
  local random = shared.random
  local clock = shared.clock --[[@as table<string, unknown>]]
  local function phone(context)
    local PhoneController = require("game.hgss.src.pokegear.PhoneController")
    -- The Call/Sort context labels and the action/sort option labels
    -- resolve through the phone text bank (bank 271), following the
    -- setup-menu bank pattern: entries 0 through 7 name the menus in
    -- source sContextMenuParam option order (Call, Sort, Quit, Title,
    -- Alphabet, Location, Move, Quit), entries 20 through 27 the
    -- tooltips. The bank is held only while the sixteen labels are
    -- copied; the controller owns plain strings afterwards, and a
    -- failed read releases the bank while keeping its original failure.
    local phoneBank = 271
    local provider = checkOwner(runtime.messageProvider, "the live message provider")
    local acquire = provider.acquireBank --[[@as fun(self: table<string, unknown>, bank: integer): table<string, unknown>?, Errors.Error?]]
    local getMessage = provider.get --[[@as fun(self: table<string, unknown>, bank: integer, id: integer): table<string, unknown>?]]
    local release = provider.releaseBank --[[@as fun(self: table<string, unknown>, bank: integer)]]
    assert(acquire(provider, phoneBank), "the phone context menu text bank is available")
    ---@type string[]
    local menuLabels = {}
    ---@type string[]
    local tooltips = {}
    local readOk, readErr = pcall(function()
      for entry = 0, 7 do
        local record = getMessage(provider, phoneBank, entry)
        assert(
          type(record) == "table"
            and type((record --[[@as table<string, unknown>]]).text) == "string"
            and (record --[[@as table<string, unknown>]]).text ~= "",
          "the phone context menu reads its option " .. entry
        )
        menuLabels[#menuLabels + 1] = (record --[[@as table<string, unknown>]]).text --[[@as string]]
      end
      for entry = 20, 27 do
        local record = getMessage(provider, phoneBank, entry)
        assert(
          type(record) == "table"
            and type((record --[[@as table<string, unknown>]]).text) == "string"
            and (record --[[@as table<string, unknown>]]).text ~= "",
          "the phone context menu reads its label " .. entry
        )
        tooltips[#tooltips + 1] = (record --[[@as table<string, unknown>]]).text --[[@as string]]
      end
    end)
    release(provider, phoneBank)
    if not readOk then
      error(readErr, 0)
    end
    return PhoneController.new({
      state = state,
      catalog = catalog,
      messages = messages,
      world = world,
      audio = audio,
      random = random,
      assets = assets,
      tooltips = tooltips,
      menuLabels = menuLabels,
      incoming = context.incoming,
    })
  end
  local function map(context)
    local MapController = require("game.hgss.src.pokegear.MapController")
    local mapPlay = nil
    if type(audio) == "table" and type(audio.play) == "function" then
      local playAudio = audio.play --[[@as fun(self: table<string, unknown>, sequence: unknown)]]
      local function playMapEffect(sequence)
        playAudio(audio, sequence)
      end
      mapPlay = playMapEffect
    end
    local PhoneCall = require("game.hgss.src.pokegear.PhoneCall")
    local phoneEngine = PhoneCall.new({
      state = state,
      catalog = catalog,
      messages = messages,
      world = world,
      audio = audio,
      random = random,
    })
    local markers = world.locationMarkers --[[@as fun(self: table<string, unknown>, location: string, phone: table<string, unknown>, places: table<string, string>): table]]
    assert(type(markers) == "function", "contact markers resolve through the shared phone projection")
    local places = contactPlaces(catalog)
    local function phoneProjection(location)
      return markers(world, location, phoneEngine, places)
    end
    local mapMessages, mapFacts = regionMapOwners(runtime)
    return MapController.new({
      state = state,
      assets = assets,
      mapContext = liveMapContext(runtime, world),
      messages = mapMessages,
      facts = mapFacts,
      switched = context.switched,
      phoneProjection = phoneProjection,
      roamerProjection = roamerSnapshot(runtime),
      effect = mapPlay,
    })
  end
  local function radio(_)
    local RadioController = require("game.hgss.src.pokegear.RadioController")
    local RadioProgram = require("game.hgss.src.pokegear.RadioProgram")
    local RadioReception = require("game.hgss.src.pokegear.RadioReception")
    local RadioAudioBindings = require("game.hgss.src.pokegear.RadioAudioBindings")
    if type(audio) ~= "table" then
      Errors.raise(ScriptErrors.FEATURE_UNAVAILABLE, "the radio card requires the field audio owner", {
        application = FieldApplicationIds.POKEGEAR,
      })
    end
    local bindings = RadioAudioBindings.new(catalog.radioAudio)
    local radioAudio = bindRadioAudio(audio --[[@as table<string, unknown> ]], bindings)
    local lineMessages = PokegearComposition.radioMessages(runtime, catalog)
    local function glyphAdvance(char)
      local fontDef = checkOwner(runtime.fontDef, "the live field font")
      assert(type(fontDef.charmap) == "table", "weak reception tiers read the live field charmap")
      assert(type(fontDef.glyphs) == "table", "weak reception tiers read the live field glyphs")
      local code = fontDef.charmap[char] or 0
      local glyph = fontDef.glyphs[code] or fontDef.glyphs[0]
      assert(type(glyph) == "table" and type(glyph.advance) == "number", "field glyphs carry their advances")
      return glyph.advance
    end
    local facts = PokegearComposition.radioFacts(runtime, catalog)
    local program = RadioProgram.new({
      catalog = catalog,
      world = PokegearComposition.radioWorld(
        runtime,
        state,
        checkOwner(runtime.pokegearCalendar, "the companion civil calendar"),
        facts.map.region
      ),
      clock = clock,
      random = random,
      audio = radioAudio,
      messages = lineMessages,
      glyphAdvance = glyphAdvance,
    })
    local PokegearInterface = require("game.hgss.src.pokegear.PokegearInterface")
    local radioPlay = nil
    if type(audio) == "table" and type(audio.play) == "function" then
      local playAudio = audio.play --[[@as fun(self: table<string, unknown>, sequence: unknown)]]
      local function playRadioEffect(sequence)
        playAudio(audio, sequence)
      end
      radioPlay = playRadioEffect
    end
    return RadioController.new({
      state = state,
      catalog = catalog,
      program = program,
      reception = RadioReception,
      presentation = PokegearInterface.defaults(),
      map = facts.map,
      flags = facts.readFlags,
      audio = radioAudio,
      fieldAudio = audio --[[@as table<string, unknown> ]],
      effect = radioPlay,
    })
  end
  local function configure(_)
    local ConfigureController = require("game.hgss.src.pokegear.ConfigureController")
    local play = nil
    if type(audio) == "table" and type(audio.play) == "function" then
      local playAudio = audio.play --[[@as fun(self: table<string, unknown>, sequence: unknown)]]
      local function playConfigureEffect(sequence)
        playAudio(audio, sequence)
      end
      play = playConfigureEffect
    end
    -- The CHANGE/QUIT context labels resolve through message bank 270,
    -- following the region-map bank pattern: entries 0 and 1 in order.
    local provider = checkOwner(runtime.messageProvider, "the live message provider")
    local acquire = provider.acquireBank --[[@as fun(self: table<string, unknown>, bank: integer): table<string, unknown>?, Errors.Error?]]
    local getMessage = provider.get --[[@as fun(self: table<string, unknown>, bank: integer, id: integer): table<string, unknown>?]]
    local release = provider.releaseBank --[[@as fun(self: table<string, unknown>, bank: integer)]]
    assert(acquire(provider, 270), "the setup menu text bank is available")
    local changeEntry = getMessage(provider, 270, 0)
    local quitEntry = getMessage(provider, 270, 1)
    release(provider, 270)
    assert(
      type(changeEntry) == "table" and type((changeEntry --[[@as table<string, unknown>]]).text) == "string",
      "the setup menu reads its CHANGE label"
    )
    assert(
      type(quitEntry) == "table" and type((quitEntry --[[@as table<string, unknown>]]).text) == "string",
      "the setup menu reads its QUIT label"
    )
    return ConfigureController.new({
      state = state,
      assets = assets,
      labels = {
        change = (changeEntry --[[@as table<string, unknown>]]).text --[[@as string]],
        quit = (quitEntry --[[@as table<string, unknown>]]).text --[[@as string]],
      },
      effect = play,
    })
  end
  return { phone = phone, map = map, radio = radio, configure = configure }
end

-- Composes the one concrete feature bundle. The caller supplies real
-- required owners through the record; calendars, streams, and live field
-- owners additionally ride the runtime. Nothing here falls back to a
-- silent locator: a missing owner fails the composition with its name
-- attached.
---@param runtime table<string, unknown> the owning field runtime
---@param owners { state: table<string, unknown>, catalog: table<string, unknown>, assets: table<string, unknown>, clock: table<string, unknown>, audio: table<string, unknown>?, messages: table<string, unknown>, world: table<string, unknown>? }
---@return PokegearCompositionBundle
function PokegearComposition.compose(runtime, owners)
  assert(type(runtime) == "table", "companion composition needs its owning runtime")
  assert(type(owners) == "table", "companion composition needs its owners")
  local state = checkOwner(owners.state, "the durable companion state")
  local catalog = checkOwner(owners.catalog, "the compiled contact catalog")
  assert(type(catalog.contacts) == "table", "the contact catalog carries its contacts")
  local assets = checkOwner(owners.assets, "the compiled asset family")
  local clock = checkOwner(owners.clock, "the civil-time boundary")
  assert(type(clock.nowLocal) == "function", "the clock answers civil samples")
  local audio = owners.audio
  assert(audio == nil or type(audio) == "table", "the audio boundary stays a record")
  local random = checkOwner(runtime.pokegearRandom, "the live companion draw streams")
  local calendar = checkOwner(runtime.pokegearCalendar, "the companion civil calendar")
  local messages = checkOwner(owners.messages, "the shared message references")
  assert(
    messages.greeting ~= UNRESOLVED_GREETING,
    "callers supply resolved greeting references, never the unresolved sentinel"
  )
  local PhoneWorldContext = require("game.hgss.src.pokegear.PhoneWorldContext")
  local world = owners.world
    or PhoneWorldContext.new({ state = state, runtime = runtime, flags = runtime.eventState, catalog = catalog })
  assert(type(world) == "table", "world reads stay a record")

  local function hostMapOwners()
    return regionMapOwners(runtime)
  end
  -- The fly and town entries share the gear card's information pane:
  -- saved markings read through the durable companion owner, and the
  -- rematch/gift icon resolves through the shared phone projection.
  -- Both stay lazy: the conversation engine builds on first use, so an
  -- unopened map costs nothing.
  local panelEngine = nil
  local function panelPhoneEngine()
    if panelEngine == nil then
      local PhoneCall = require("game.hgss.src.pokegear.PhoneCall")
      panelEngine = PhoneCall.new({
        state = state,
        catalog = catalog,
        messages = messages,
        world = world,
        audio = audio,
        random = random,
      })
    end
    return panelEngine
  end
  local function markingFor(symbol)
    if type(symbol) ~= "string" then
      return nil
    end
    local bucket = state:capture()
    local markings = type(bucket) == "table" and bucket.markings or nil
    local stored = type(markings) == "table" and markings[symbol] or nil
    if type(stored) ~= "table" then
      return nil
    end
    return stored
  end
  local function rematchOnMap(mapId)
    if type(mapId) ~= "number" then
      return false
    end
    local markers = world.locationMarkers
    if type(markers) ~= "function" then
      return false
    end
    local places = contactPlaces(catalog)
    for _, record in ipairs(catalog.locations) do
      if type(record) == "table" and record.mapRef == mapId and type(record.key) == "string" then
        local found = markers(world, record.key, panelPhoneEngine(), places)
        assert(type(found) == "table", "contact markers resolve through the shared phone projection")
        for _, marker in ipairs(found) do
          if type(marker) == "table" and (marker.ready == true or marker.gift ~= nil) then
            return true
          end
        end
      end
    end
    return false
  end
  local PokegearScriptHost = require("game.hgss.src.pokegear.PokegearScriptHost")
  local function measureHostDisplay()
    return runtime.presentationDisplay
  end
  local host = PokegearScriptHost.new({
    state = state,
    catalog = catalog,
    messages = messages,
    world = world,
    audio = audio,
    random = random,
    assets = assets,
    regionMapOwners = hostMapOwners,
    mapPanel = { markingFor = markingFor, rematchOnMap = rematchOnMap },
    measureDisplay = measureHostDisplay,
  })

  -- Source GearPhoneRingManager_TryStartCall launches a forced trigger by
  -- starting the standard-bank call script (StartMapSceneScript(sys, 0x7FF),
  -- the script at index 47 of the standard bank that rings twice, covers the
  -- screen and runs the call). The field owns that start; the manager only
  -- asks for it, at the settled boundary where the trigger fired.
  local function startCallScript()
    local scripts = runtime.scripts
    local client = type(scripts) == "table" and scripts.client or nil
    local session = runtime.session
    assert(
      type(client) == "table" and type(client.startSceneScript) == "function",
      "a forced phone call starts its source scene script through the field script client"
    )
    assert(type(session) == "table", "a forced phone call resolves the field tick it starts on")
    local scriptId = ScriptIdentity.formatVanilla(PHONE_CALL_SCRIPT_BANK, PHONE_CALL_SCRIPT_INDEX)
    return client:startSceneScript(scriptId, session.tick + 1)
  end
  -- Source GearPhoneRingManager_TryStartCall refuses every call on a map
  -- whose header forbids incoming calls; the map header catalog answers
  -- through the live world projection.
  local function mapReceivesCalls()
    return world:phoneSignal("incoming") == true
  end
  local IncomingCalls = require("game.hgss.src.pokegear.IncomingCalls")
  local incoming = IncomingCalls.new({
    state = state,
    catalog = catalog,
    calendar = calendar,
    random = random,
    world = world,
    messages = messages,
    host = host,
    audio = ringAudioFor(audio),
    startCallScript = startCallScript,
    mapReceivesCalls = mapReceivesCalls,
  })

  -- The bound radio effect reader: the runtime owns the one
  -- sequence-to-effect mapping, so this service only binds it.
  local function queryRadioMusic(_, effect)
    assert(type(effect) == "string", "radio music queries compare a semantic effect")
    local query = runtime.radioMusicIs --[[@as fun(self: table<string, unknown>, effect: string): boolean]]
    assert(type(query) == "function", "radio queries read through the runtime boundary")
    return query(runtime, effect)
  end
  local radioEffects = {
    musicIs = queryRadioMusic,
  }

  local PokegearInterface = require("game.hgss.src.pokegear.PokegearInterface")
  local shared = {
    state = state,
    catalog = catalog,
    assets = assets,
    messages = messages,
    world = world,
    audio = audio,
    random = random,
    clock = clock,
  }
  local children = cardFactories(runtime, shared)
  local PokegearScreenState = require("game.hgss.src.pokegear.PokegearScreenState")
  -- The top-screen reception indicator follows the source LoadGraphics
  -- rule (pokegear_app_ui PokegearApp_LoadGraphics): lit unless the
  -- current header map forbids outgoing phone calls
  -- (map_header MapHeader_CanPlacePhoneCalls over outgoingCalls). The
  -- map cannot change while the gear owns the tick, so the open-time
  -- header read stays valid for the session.
  local function outgoingCallSignal()
    return world:phoneSignal("outgoing")
  end
  local disposed = false
  local function screenFactory(entry)
    if disposed then
      Errors.raise(ScriptErrors.FEATURE_UNAVAILABLE, "a disposed companion composition opens nothing", {})
    end
    if host:isActive() then
      Errors.raise(
        ScriptErrors.FEATURE_UNAVAILABLE,
        "a scripted companion application holds the feature lease",
        { application = FieldApplicationIds.POKEGEAR }
      )
    end
    local display = runtime.presentationDisplay
    assert(type(display) == "table", "gear screens measure their display")
    local play = nil
    if type(audio) == "table" and type(audio.play) == "function" then
      local playAudio = audio.play --[[@as fun(self: table<string, unknown>, sequence: unknown)]]
      local function playScreenEffect(sequence)
        playAudio(audio, sequence)
      end
      play = playScreenEffect
    end
    local function measurePresentationDisplay()
      return runtime.presentationDisplay
    end
    local EasyChatComposition = require("game.hgss.src.easychat.EasyChatComposition")
    local function openEasyChat(request)
      assert(type(request) == "table", "word edits open through their typed request")
      return EasyChatComposition.open(runtime, request)
    end
    local imageScope = nil
    if runtime.imageAssets ~= nil then
      imageScope = MenuImageScope.new(runtime.imageAssets)
    end
    local okScreen, screen = pcall(PokegearScreenState.new, {
      state = state,
      assets = assets,
      clock = clock,
      children = children,
      presentation = PokegearInterface.defaults(),
      effect = play,
      entry = entry or { kind = "browse" },
      measureDisplay = measurePresentationDisplay,
      signal = outgoingCallSignal(),
      openEasyChat = openEasyChat,
      imageScope = imageScope,
    })
    if not okScreen then
      if imageScope ~= nil then
        local released, failure = pcall(imageScope.release, imageScope)
        if not released then
          error(tostring(screen) .. "; image scope release: " .. tostring(failure), 0)
        elseif failure ~= nil then
          error(tostring(screen) .. "; image scope release: " .. tostring(failure), 0)
        end
      end
      error(screen, 0)
    end
    return screen
  end

  local function dispose()
    if disposed then
      return
    end
    disposed = true
    host:dispose()
    incoming:dispose()
  end

  -- The read-only live map context closure over the existing resolver:
  -- callers read the current field map, global outdoor position, and
  -- profile gender afresh through the shared phone projection. The
  -- closure adds no mutable position cache, no field update work, and no
  -- ownership; it follows existing missing-context failure.
  local function mapContext()
    return liveMapContext(runtime, world)
  end

  -- The player's confirmed fly destinations in source flypoint order. The
  -- compiled region-map row carries the semantic identity alongside its
  -- source flag, so alternate arrival maps never get confused with a map
  -- label or another location's flypoint. Reads live flags; owns nothing.
  local function flyDestinations()
    local regionMap = type(catalog) == "table" and catalog.regionMap or nil
    if type(regionMap) ~= "table" or type(regionMap.flypoints) ~= "table" then
      return {}
    end
    local _, facts = regionMapOwners(runtime)
    local visited = facts.flypointVisited --[[@as fun(index: integer): boolean]]
    local keys = {}
    for _, flypoint in
      ipairs(regionMap.flypoints --[[@as table<integer, table<string, unknown>>]])
    do
      if
        visited(flypoint.flypoint --[[@as integer]]) == true
      then
        keys[#keys + 1] = assert(flypoint.key, "compiled flypoints carry semantic destination identities")
      end
    end
    return keys
  end

  return {
    screenFactory = screenFactory,
    scriptHost = host,
    incoming = incoming,
    radioEffects = radioEffects,
    mapContext = mapContext,
    flyDestinations = flyDestinations,
    dispose = dispose,
  }
end

return PokegearComposition
