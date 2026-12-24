-- Broadcast-side projection of companion, field, and encounter facts for
-- the native radio programs: national-dex and key-item unlocks, the shared
-- daily outbreak identity, the field password variable, the heard flag,
-- and the scripted takeover state. Facts stay with their owners; this
-- module only projects them through the published boundaries. A missing
-- required fact is an attributed broadcast failure, never an invented
-- program answer.

local Errors = require("libs.errors.src.Errors")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")

---@class RadioWorldContext
---@field private _state table<string, unknown>
---@field private _calendar table<string, unknown>
---@field private _events table<string, unknown>
---@field private _currentOutbreak fun(): table<string, unknown>?
---@field private _dex table<string, unknown>
---@field private _bag table<string, unknown>
---@field private _badges RadioBadgeFacts
---@field private _talkMaps fun(region: string, includeRoutes4748: boolean): table<integer, unknown>
---@field private _region string
---@class RadioBadgeFacts
---@field count fun(): integer
---@field has fun(key: string): boolean

local RadioWorldContext = {}
RadioWorldContext.__index = RadioWorldContext

RadioWorldContext.ERROR = {
  FACT_UNAVAILABLE = "POKEGEAR_RADIO_FACT_UNAVAILABLE",
}

-- The shared password identity modulus: the broadcast voices the field
-- password-set variable modulo thirty, the same answer the field script
-- consults.
local PASSWORD_MODULO = 30

---@param fact string
local function failFact(fact)
  Errors.raise(RadioWorldContext.ERROR.FACT_UNAVAILABLE, "the radio broadcast needs " .. fact, { fact = fact })
end

---@param candidate unknown
---@param method string
---@return boolean
local function hasMethod(candidate, method)
  return type(candidate) == "table" and type(candidate[method]) == "function"
end

-- Projects the facts the broadcast programs read. Every dependency is
-- required: the companion state and its calendar, the field event store,
-- the live daily outbreak projection, and the dex and bag readers.
---@class RadioWorldContext.Options
---@field state table<string, unknown>
---@field calendar table<string, unknown>
---@field eventState table<string, unknown>
---@field currentOutbreak fun(): table<string, unknown>?
---@field dex table<string, unknown>
---@field bag table<string, unknown>
---@field badges RadioBadgeFacts
---@field talkMaps fun(region: string, includeRoutes4748: boolean): table<integer, unknown>
---@field region string

---@param opts RadioWorldContext.Options
---@return RadioWorldContext
function RadioWorldContext.new(opts)
  assert(type(opts) == "table", "the broadcast projection needs its fact owners")
  if not hasMethod(opts.state, "readDailyIdentity") then
    failFact("the companion daily identity")
  end
  if type(opts.calendar) ~= "table" then
    failFact("the companion calendar")
  end
  if
    not hasMethod(opts.eventState, "getVar")
    or not hasMethod(opts.eventState, "setFlag")
    or not hasMethod(opts.eventState, "isFlagSet")
  then
    failFact("the field event store")
  end
  if type(opts.currentOutbreak) ~= "function" then
    failFact("the live daily outbreak projection")
  end
  if not hasMethod(opts.dex, "hasNationalDex") or not hasMethod(opts.dex, "hasPokedex") then
    failFact("the dex ownership facts")
  end
  if not hasMethod(opts.bag, "has") then
    failFact("the bag inventory fact")
  end
  local badges = opts.badges --[[@as RadioBadgeFacts]]
  if type(badges) ~= "table" or type(badges.count) ~= "function" or type(badges.has) ~= "function" then
    failFact("the profile badge facts")
  end
  if type(opts.talkMaps) ~= "function" then
    failFact("the talk candidate map projection")
  end
  if opts.region ~= "johto" and opts.region ~= "kanto" then
    failFact("the reception region")
  end
  return setmetatable({
    _state = opts.state,
    _calendar = opts.calendar,
    _events = opts.eventState,
    _currentOutbreak = opts.currentOutbreak,
    _dex = opts.dex,
    _bag = opts.bag,
    _badges = badges,
    _talkMaps = opts.talkMaps,
    _region = opts.region,
  }, RadioWorldContext)
end

-- Records one civil sample at a broadcast start boundary so the shared
-- daily identity steps exactly when the field calendar says a day passed.
-- Mid-broadcast samples never arrive here: a half-printed show keeps the
-- identity it started with.
---@param sample table<string, integer>
---@return table<string, unknown>
function RadioWorldContext:observeCivilMoment(sample)
  local calendar = self._calendar
  assert(type(calendar) == "table", "the broadcast projection keeps its calendar")
  local observe = calendar.observeField
  assert(type(observe) == "function", "the companion calendar observes civil samples")
  return observe(calendar, sample)
end

-- The shared daily outbreak selection: reads the live owner at a show
-- boundary and returns one detached event carrying the current sampled
-- identity, its actual applicable replacement methods, and the species
-- that projection resolved for the stored seed, or nil while inactive
-- or when no eligible event exists. The broadcast never invents a
-- species or map outside the supplied projection.
---@return { seed: integer, mapId: integer, mapSymbol: string, sectionEntry: integer, memberId: integer, species: string, methods: table<integer, { method: string, species: string }> }?
function RadioWorldContext:dailySwarm()
  local read = self._currentOutbreak
  assert(type(read) == "function", "the broadcast projection keeps the live outbreak callback")
  local event = read()
  if event == nil then
    return nil
  end
  if type(event) ~= "table" then
    failFact("the detached daily outbreak selection")
  end
  local seed, mapId, mapSymbol, sectionEntry, memberId, species =
    event.seed, event.mapId, event.mapSymbol, event.sectionEntry, event.memberId, event.species
  if
    type(seed) ~= "number"
    or seed % 1 ~= 0
    or seed < 0
    or type(mapId) ~= "number"
    or mapId % 1 ~= 0
    or mapId < 0
    or type(mapSymbol) ~= "string"
    or mapSymbol == ""
    or type(sectionEntry) ~= "number"
    or sectionEntry % 1 ~= 0
    or sectionEntry < 0
    or type(memberId) ~= "number"
    or memberId % 1 ~= 0
    or memberId < 0
    or memberId >= 255
    or type(species) ~= "string"
    or species == ""
  then
    failFact("the daily outbreak identity")
  end
  local sourceMethods = event.methods
  if type(sourceMethods) ~= "table" then
    failFact("the daily outbreak method facts")
  end
  if #sourceMethods == 0 then
    return nil
  end
  local methods = {}
  for index, method in ipairs(sourceMethods) do
    if
      type(method) ~= "table"
      or type(method.method) ~= "string"
      or method.method == ""
      or type(method.species) ~= "string"
      or method.species == ""
    then
      failFact("the daily outbreak method entry")
    end
    methods[index] = { method = method.method, species = method.species }
  end
  return {
    seed = seed,
    mapId = mapId,
    mapSymbol = mapSymbol,
    sectionEntry = sectionEntry,
    memberId = memberId,
    species = species,
    methods = methods,
  }
end

-- The broadcast password index: the field password-set variable modulo
-- thirty, the same identity the field script consults. Listening never
-- writes it.
---@return integer
function RadioWorldContext:buenaPassword()
  local events = self._events
  assert(type(events) == "table", "the broadcast projection keeps its event store")
  local getVar = events.getVar
  assert(type(getVar) == "function", "the event store reads variables")
  local variable = FieldScriptSymbols.variablesByName.VAR_BUENAS_PASSWORD_SET
  assert(type(variable) == "number", "the password variable carries its field identity")
  local password = getVar(events, variable) % PASSWORD_MODULO
  assert(password >= 0 and password < PASSWORD_MODULO, "the broadcast password stays a thirty-entry index")
  return password
end

-- Commits the heard flag once the password show advances past its
-- introduction. Merely tuning or reading the title never calls this path.
function RadioWorldContext:markBuenaHeard()
  local events = self._events
  assert(type(events) == "table", "the broadcast projection keeps its event store")
  local setFlag = events.setFlag
  assert(type(setFlag) == "function", "the event store writes flags")
  local flag = FieldScriptSymbols.flagsByName.FLAG_DAILY_HEARD_BUENAS_PASSWORD
  assert(type(flag) == "number", "the heard flag carries its field identity")
  setFlag(events, flag)
end

-- True once the password show committed its heard flag through this
-- projection.
---@return boolean
function RadioWorldContext:hasHeardBuena()
  local events = self._events
  assert(type(events) == "table", "the broadcast projection keeps its event store")
  local isFlagSet = events.isFlagSet
  assert(type(isFlagSet) == "function", "the event store reads flags")
  local flag = FieldScriptSymbols.flagsByName.FLAG_DAILY_HEARD_BUENAS_PASSWORD
  assert(type(flag) == "number", "the heard flag carries its field identity")
  return isFlagSet(events, flag) == true
end

-- True when the profile owns the (Johto) pokedex behind the commercial
-- pokedex unlocks.
---@return boolean
function RadioWorldContext:hasPokedex()
  local dex = self._dex
  assert(type(dex) == "table", "the broadcast projection keeps its dex reader")
  local read = dex.hasPokedex
  assert(type(read) == "function", "the dex reader answers pokedex ownership")
  return read(dex) == true
end

-- The reception region name captured at composition ("johto" or
-- "kanto"), behind the commercial region bitmask and talk map pool.
---@return string
function RadioWorldContext:region()
  return assert(self._region, "the broadcast projection keeps its region")
end

-- True when the named field flag is set, read through the live event
-- store by semantic flag name.
---@param name string
---@return boolean
function RadioWorldContext:flagSet(name)
  assert(type(name) == "string" and name ~= "", "flag facts name their flag")
  local events = self._events
  assert(type(events) == "table", "the broadcast projection keeps its event store")
  local isFlagSet = events.isFlagSet
  assert(type(isFlagSet) == "function", "the event store reads flags")
  local flag = FieldScriptSymbols.flagsByName[name]
  assert(type(flag) == "number", "the flag fact carries its field identity: " .. name)
  return isFlagSet(events, flag) == true
end

-- True when the named flypoint has been visited, read through the live
-- flypoint flag run by semantic flypoint name ("VERMILION", ...).
---@param name string
---@return boolean
function RadioWorldContext:flypointVisited(name)
  assert(type(name) == "string" and name ~= "", "flypoint facts name their flypoint")
  return self:flagSet("FLAG_SYS_FLYPOINT_" .. name)
end

-- The profile badge count behind the search-party badge gates.
---@return integer
function RadioWorldContext:badgeCount()
  local badges = assert(self._badges, "the broadcast projection keeps its badge facts")
  local count = badges.count() --[[@as integer]]
  assert(type(count) == "number" and count % 1 == 0 and count >= 0, "badge counts stay integral")
  return count
end

-- True when the profile owns the named badge ("plain", ...).
---@param key string
---@return boolean
function RadioWorldContext:hasBadge(key)
  assert(type(key) == "string" and key ~= "", "badge facts name their badge")
  local badges = assert(self._badges, "the broadcast projection keeps its badge facts") --[[@as RadioBadgeFacts]]
  return badges.has(key) == true
end

-- The talk show's candidate maps for the current region: every map with
-- wild encounters in the region (in map-id order), its landmark section,
-- its deduped species list, and the uncaught subset. Routes 47 and 48
-- join the pool only behind their flypoint fact, exactly like the
-- source sampling (pokemon_talk.c).
---@return table<integer, { section: integer, species: table<integer, string>, uncaught: table<integer, string> }>
function RadioWorldContext:talkCandidates()
  local project = assert(self._talkMaps, "the broadcast projection keeps its talk map projection")
  local includeRoutes = self:flagSet("FLAG_UNK_9C9")
  local candidates = project(assert(self._region, "the broadcast projection keeps its region"), includeRoutes)
  assert(type(candidates) == "table", "talk candidates read as a list")
  local out = {}
  for index, candidate in ipairs(candidates) do
    assert(type(candidate) == "table", "talk candidates carry map records")
    local section, species, uncaught = candidate.section, candidate.species, candidate.uncaught
    assert(type(section) == "number" and section % 1 == 0 and section >= 0, "talk candidates name their section")
    assert(type(species) == "table" and #species > 0, "talk candidates carry species")
    assert(type(uncaught) == "table", "talk candidates carry their uncaught subset")
    local speciesCopy, uncaughtCopy = {}, {}
    for slot, key in ipairs(species) do
      assert(type(key) == "string" and key ~= "", "talk species name their mon keys")
      speciesCopy[slot] = key
    end
    for slot, key in ipairs(uncaught) do
      assert(type(key) == "string" and key ~= "", "talk uncaught species name their mon keys")
      uncaughtCopy[slot] = key
    end
    out[index] = { section = section, species = speciesCopy, uncaught = uncaughtCopy }
  end
  return out
end

-- True when the player profile owns the national dex behind the midweek
-- music gates.
---@return boolean
function RadioWorldContext:hasNationalDex()
  local dex = self._dex
  assert(type(dex) == "table", "the broadcast projection keeps its dex reader")
  local read = dex.hasNationalDex
  assert(type(read) == "function", "the dex reader answers the national-dex fact")
  return read(dex) == true
end

-- True when the bag owns at least the requested quantity of the semantic
-- item key, covering the card item behind the password reply and the
-- Sunday card selection.
---@param itemKey string
---@param quantity integer?
---@return boolean
function RadioWorldContext:hasItem(itemKey, quantity)
  assert(type(itemKey) == "string" and itemKey ~= "", "bag lookups name a semantic item key")
  local bag = self._bag
  assert(type(bag) == "table", "the broadcast projection keeps its bag reader")
  local read = bag.has
  assert(type(read) == "function", "the bag reader answers inventory facts")
  return read(bag, itemKey, quantity or 1) == true
end

-- True while the scripted takeover scene variable sits in its active
-- window (VAR_SCENE_ROCKET_TAKEOVER in 2..4, sys_vars.c), the same fact
-- the reception table reads. An unset variable reads clear.
---@return boolean
function RadioWorldContext:rocketTakeover()
  local events = self._events
  assert(type(events) == "table", "the broadcast projection keeps its event store")
  local getVar = events.getVar
  assert(type(getVar) == "function", "the event store reads variables")
  local variable = FieldScriptSymbols.variablesByName.VAR_SCENE_ROCKET_TAKEOVER
  assert(type(variable) == "number", "the takeover variable carries its field identity")
  local value = getVar(events, variable)
  return type(value) == "number" and value >= 2 and value <= 4
end

return RadioWorldContext
