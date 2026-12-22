-- Product presentation boundary for battle display facts. This module
-- converts privileged runtime snapshots into detached frontend records:
-- the opening roster, per-packet dynamic views, and sanitized event
-- batches. It owns names, privacy filtering, and presentation identity
-- (front/back selectors, party-slot mapping); the kernel keeps owning
-- legality, randomness, and settlement. Every function is pure: it reads
-- the supplied snapshot and scenario and returns detached plain data,
-- never the live session, generator state, trainer policy, unrevealed
-- enemy reserves, enemy move sets, or sealed peer choices.

local BattleProtocol = require("libs.battle.src.BattleProtocol")
local Experience = require("libs.mons.src.gen4.Experience")
local Mon = require("libs.mons.src.Mon")
local MonCache = require("libs.assets.src.MonCache")
local MonStats = require("libs.mons.src.gen4.MonStats")
local Personality = require("libs.mons.src.gen4.Personality")
local BattleMusicSelection = require("game.hgss.src.battle.BattleMusicSelection")

---@class BattlePresentationModel
local BattlePresentationModel = {}

---@param value unknown
---@return unknown detached copy without shared mutable state
local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, item in pairs(value) do
    out[key] = copyValue(item)
  end
  return out
end

---@param mon table<string, unknown> battle-local mon record under inspection
---@return string? major condition key, nil when healthy
local function majorConditionOf(mon)
  local condition = mon.condition --[[@as table<string, unknown>?]]
  if type(condition) ~= "table" then
    return nil
  end
  local effects = (condition --[[@as table<string, unknown>]]).effects --[[@as table<integer, unknown>?]]
  if type(effects) ~= "table" then
    return nil
  end
  local current = (effects --[[@as table<integer, unknown>]])[1] --[[@as table<string, unknown>?]]
  if type(current) ~= "table" or type(current.key) ~= "string" then
    return nil
  end
  return current.key --[[@as string]]
end

---@param deps table<string, unknown>? model dependencies carrying the mon catalog and dex knowledge
---@param species string species key under caught lookup
---@return boolean? true when the dex marks the species caught, false when uncaught, nil without dex facts
local function dexCaught(deps, species)
  if type(deps) ~= "table" or type(species) ~= "string" or species == "" then
    return nil
  end
  local dex = (deps --[[@as table<string, unknown>]]).dex --[[@as table<string, unknown>?]]
  if type(dex) ~= "table" then
    return nil
  end
  local isCaught = dex.isCaught --[[@as fun(self: table<string, unknown>, key: string): boolean?]]
  if type(isCaught) ~= "function" then
    return nil
  end
  local ok, caught = pcall(isCaught, dex, species)
  if not ok or type(caught) ~= "boolean" then
    return nil
  end
  return caught --[[@as boolean]]
end

---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param species string species key under lookup
---@return table<string, unknown>? species record, nil without a catalog or entry
local function speciesRecord(deps, species)
  if type(deps) ~= "table" then
    return nil
  end
  local catalog = (deps --[[@as table<string, unknown>]]).catalog --[[@as table<string, unknown>?]]
  if type(catalog) ~= "table" then
    return nil
  end
  local lookup = catalog.species --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>?]]
  if type(lookup) ~= "function" then
    return nil
  end
  local ok, record = pcall(lookup, catalog, species)
  if not ok or type(record) ~= "table" then
    return nil
  end
  return record --[[@as table<string, unknown>]]
end

---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param mon table<string, unknown> battle-local mon record under level resolution
---@param species table<string, unknown>? species record carrying the growth curve
---@return integer? battle level, nil when no level or experience fact resolves
local function combatLevel(deps, mon, species)
  if type(mon.level) == "number" then
    return mon.level --[[@as integer]]
  end
  if type(mon.experience) ~= "number" then
    return nil
  end
  if type(deps) ~= "table" or species == nil then
    return nil
  end
  local catalog = (deps --[[@as table<string, unknown>]]).catalog --[[@as table<string, unknown>?]]
  if type(catalog) ~= "table" then
    return nil
  end
  local curveKey = species.growthCurve --[[@as string?]]
  if type(curveKey) ~= "string" then
    return nil
  end
  local curveOf = catalog.growthCurve --[[@as fun(self: table<string, unknown>, key: string): table<integer, integer>?]]
  if type(curveOf) ~= "function" then
    return nil
  end
  local ok, curve = pcall(curveOf, catalog, curveKey)
  if not ok or type(curve) ~= "table" then
    return nil
  end
  local okLevel, level = pcall(Experience.level, curve, mon.experience --[[@as integer]])
  if not okLevel or type(level) ~= "number" then
    return nil
  end
  return level --[[@as integer]]
end

---@param combatant table<string, unknown> combatant carrying its battle-local form
---@return integer stored form when known
local function weatherForm(combatant)
  local mon = combatant.mon --[[@as table<string, unknown>]]
  local active = combatant.active --[[@as table<string, unknown>?]]
  local form = active ~= nil and active.form or mon.form
  return type(form) == "number" and form or 0
end

---@param mon table<string, unknown> battle-local mon record under inspection
---@return string? ability key, nil when the record names none
local function combatAbility(mon)
  if type(mon.ability) == "string" and mon.ability ~= "" then
    return mon.ability --[[@as string]]
  end
  return nil
end

-- The summary page reads the computed battle stats behind its staged
-- stat values (retail ROM CalcMonStats): level from the growth curve
-- and stats from the exact stat formula through the shared derivation.
-- Anything unanswerable stays silent instead of inventing numbers.
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param mon table<string, unknown> battle-local mon record under inspection
---@return MonStats.Facts? derived battle stats, nil when the record or catalog cannot answer
local function combatStats(deps, mon)
  if type(deps) ~= "table" then
    return nil
  end
  local catalog = (deps --[[@as table<string, unknown>]]).catalog --[[@as table<string, unknown>?]]
  if type(catalog) ~= "table" then
    return nil
  end
  local ok, facts = pcall(MonStats.derive, mon, catalog)
  if not ok or type(facts) ~= "table" then
    return nil
  end
  return facts --[[@as MonStats.Facts]]
end

-- The summary page reads the remaining experience behind its staged
-- next-experience value (PrintLevelAndNextExp): the next growth-curve
-- entry minus the stored experience, zero at the level cap. Anything
-- unanswerable stays silent instead of inventing progress.
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param mon table<string, unknown> battle-local mon record under inspection
---@param species table<string, unknown>? species record carrying the growth curve
---@param level integer? resolved battle level
---@return integer? remaining experience to the next level, nil when unanswerable
local function combatNextExp(deps, mon, species, level)
  if type(level) ~= "number" then
    return nil
  end
  if level >= 100 then
    return 0
  end
  if type(mon.experience) ~= "number" then
    return nil
  end
  if type(deps) ~= "table" or species == nil then
    return nil
  end
  local catalog = (deps --[[@as table<string, unknown>]]).catalog --[[@as table<string, unknown>?]]
  if type(catalog) ~= "table" then
    return nil
  end
  local curveKey = species.growthCurve --[[@as string?]]
  if type(curveKey) ~= "string" then
    return nil
  end
  local curveOf = catalog.growthCurve --[[@as fun(self: table<string, unknown>, key: string): table<integer, integer>?]]
  if type(curveOf) ~= "function" then
    return nil
  end
  local ok, curve = pcall(curveOf, catalog, curveKey)
  if not ok or type(curve) ~= "table" then
    return nil
  end
  local okExp, remaining = pcall(Experience.expFor, curve, level + 1)
  if not okExp or type(remaining) ~= "number" then
    return nil
  end
  return remaining - mon.experience --[[@as integer]]
end

---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param move string move identity under display
---@param entry table<string, unknown> battle-local move entry carrying power points
---@return table<string, unknown> display facts for one own move
local function moveFacts(deps, move, entry)
  local display = {
    move = move,
    name = move,
    pp = entry.pp,
    maxPp = entry.pp,
  } --[[@as table<string, unknown>]]
  if type(deps) == "table" then
    local catalog = (deps --[[@as table<string, unknown>]]).catalog --[[@as table<string, unknown>?]]
    if type(catalog) == "table" then
      local lookup = catalog.move --[[@as fun(self: table<string, unknown>, key: string): table<string, unknown>?]]
      if type(lookup) == "function" then
        local ok, facts = pcall(lookup, catalog, move)
        if ok and type(facts) == "table" then
          local record = facts --[[@as table<string, unknown>]]
          if type(record.name) == "string" then
            display.name = record.name
          end
          if type(record.moveType) == "string" then
            display.type = record.moveType
          end
          -- The move-detail page prints power, accuracy, class, and
          -- the catalog description from the move facts, like the names
          -- and types above.
          if type(record.description) == "string" and record.description ~= "" then
            display.description = record.description
          end
          if type(record.power) == "number" then
            display.power = record.power
          end
          if type(record.accuracy) == "number" then
            display.accuracy = record.accuracy
          end
          if type(record.category) == "string" then
            display.category = record.category
          end
          if type(record.basePp) == "number" then
            local ups = entry.ppUps
            if type(ups) ~= "number" then
              ups = 0
            end
            display.maxPp = record.basePp --[[@as integer]]
              + math.floor(record.basePp --[[@as integer]] * ups --[[@as integer]] / 5)
          end
        end
      end
    end
  end
  return display
end

---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param mon table<string, unknown> battle-local mon record under projection
---@return table<string, unknown>[] display facts for the own move set
local function ownMoves(deps, mon)
  local out = {} ---@type table<string, unknown>[]
  local moves = mon.moves --[[@as table<integer, unknown>?]]
  if type(moves) ~= "table" then
    return out
  end
  for index = 1, #moves do
    local entry = moves[index] --[[@as table<string, unknown>?]]
    if type(entry) == "table" and type(entry.move) == "string" then
      out[#out + 1] = moveFacts(deps, entry.move --[[@as string]], entry)
    end
  end
  return out
end

---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param mon table<string, unknown> battle-local mon record under projection
---@param species table<string, unknown>? species record for name and gender facts
---@return string visible mon name: nickname first, catalog name next, species key last
local function visibleName(deps, mon, species)
  if type(mon.nickname) == "string" and mon.nickname ~= "" then
    return mon.nickname --[[@as string]]
  end
  if species ~= nil and type(species.name) == "string" then
    return species.name --[[@as string]]
  end
  if type(deps) == "table" then
    local catalog = (deps --[[@as table<string, unknown>]]).catalog
    if catalog ~= nil then
      local ok, name = pcall(Mon.displayName, mon, catalog)
      if ok and type(name) == "string" then
        return name --[[@as string]]
      end
    end
  end
  return tostring(mon.species)
end

---@param mon table<string, unknown> battle-local mon record under projection
---@param species table<string, unknown>? species record carrying the gender ratio
---@return string? gender word in the shared male/female/genderless vocabulary, nil when unanswerable
local function visibleGender(mon, species)
  if type(mon.personality) ~= "number" then
    return nil
  end
  if species == nil or type(species.genderRatio) ~= "number" then
    return nil
  end
  local ok, gender = pcall(Personality.gender, species.genderRatio --[[@as integer]], mon.personality --[[@as integer]])
  if not ok then
    return nil
  end
  if gender ~= "male" and gender ~= "female" and gender ~= "genderless" then
    return nil
  end
  return gender --[[@as string]]
end

---@param mon table<string, unknown> battle-local mon record under projection
---@return boolean? true when the record is shiny, nil when it cannot answer
local function visibleShiny(mon)
  local origin = mon.origin --[[@as table<string, unknown>?]]
  if type(origin) ~= "table" or type(origin.trainerId) ~= "number" then
    return nil
  end
  if type(mon.personality) ~= "number" then
    return nil
  end
  local ok, shiny = pcall(Personality.shiny, origin.trainerId --[[@as integer]], mon.personality --[[@as integer]])
  if not ok or type(shiny) ~= "boolean" then
    return nil
  end
  return shiny --[[@as boolean]]
end

---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param mon table<string, unknown> battle-local mon record under projection
---@param species table<string, unknown>? species record carrying the gender ratio
---@param facing string portrait facing for the record side: back for own, front for foes
---@return string? canonical portrait selector, nil when a required production fact is unavailable or invalid
local function portraitSelectorFor(deps, mon, species, facing)
  if facing ~= "front" and facing ~= "back" then
    return nil
  end
  local speciesKey = mon.species
  local form = mon.form
  local personality = mon.personality
  if type(speciesKey) ~= "string" or speciesKey == "" then
    return nil
  end
  if type(form) ~= "number" or form % 1 ~= 0 or form < 0 then
    return nil
  end
  if type(personality) ~= "number" then
    return nil
  end
  local origin = mon.origin --[[@as table<string, unknown>?]]
  if type(origin) ~= "table" or type(origin.trainerId) ~= "number" then
    return nil
  end
  if species == nil or type(species.genderRatio) ~= "number" then
    return nil
  end
  local okGender, gender =
    pcall(Personality.gender, species.genderRatio --[[@as integer]], personality --[[@as integer]])
  if not okGender then
    return nil
  end
  local okShiny, shiny = pcall(Personality.shiny, origin.trainerId --[[@as integer]], personality --[[@as integer]])
  if not okShiny or type(shiny) ~= "boolean" then
    return nil
  end
  local variant = gender
  if gender == "genderless" then
    -- Genderless species reuse the generated form's declared portrait
    -- variant recomposed with the actual shininess, the same source
    -- rule the summary projection owns; nothing is ever guessed.
    if type(deps) ~= "table" then
      return nil
    end
    local catalog = (deps --[[@as table<string, unknown>]]).catalog --[[@as table<string, unknown>?]]
    if type(catalog) ~= "table" or type(catalog.form) ~= "function" then
      return nil
    end
    local formOf = catalog.form --[[@as fun(self: table<string, unknown>, key: string, form: integer): table<string, unknown>?]]
    local okForm, formRecord = pcall(formOf, catalog, speciesKey --[[@as string]], form --[[@as integer]])
    if not okForm or type(formRecord) ~= "table" or type(formRecord.portrait) ~= "string" then
      return nil
    end
    local declared = (formRecord.portrait --[[@as string]]):match("^[^/]+/[^/]+/([^/]+)/[^/]+$")
    if declared ~= "male" and declared ~= "female" then
      return nil
    end
    variant = declared
  elseif gender ~= "male" and gender ~= "female" then
    return nil
  end
  local okSelector, selector = pcall(
    MonCache.portraitSelector,
    speciesKey --[[@as string]],
    form --[[@as integer]],
    variant --[[@as string]],
    shiny --[[@as boolean]],
    facing --[[@as string]]
  )
  if not okSelector or type(selector) ~= "string" then
    return nil
  end
  return selector --[[@as string]]
end

---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param snapshot table<string, unknown> detached battle snapshot under projection
---@param id integer combatant identity under projection
---@param own boolean true for the owning side, false for visible opponents
---@return table<string, unknown> public display record for one combatant
local function combatantRecord(deps, snapshot, id, own)
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>]]
  local combatant = combatants[id] --[[@as table<string, unknown>]]
  local mon = combatant.mon --[[@as table<string, unknown>]]
  local form = weatherForm(combatant)
  local appearanceMon = copyValue(mon) --[[@as table<string, unknown>]]
  appearanceMon.form = form
  local species = nil
  if type(mon.species) == "string" then
    species = speciesRecord(deps, mon.species --[[@as string]])
  end
  local ceiling = combatant.maxHp
  if type(ceiling) ~= "number" then
    ceiling = combatant.entryHp
  end
  -- Eggs never become battle combatants, but the egg flag rides the
  -- record when present so roster consumers (battle party menus) keep
  -- their egg guards instead of treating a staged egg as a normal mon.
  local record = {
    combatant = id,
    participant = combatant.participant,
    side = nil,
    active = combatant.active ~= nil,
    hp = combatant.hp,
    maxHp = ceiling,
    isEgg = mon.isEgg == true,
    condition = majorConditionOf(mon),
    species = mon.species,
    form = form,
    name = visibleName(deps, mon, species),
    level = combatLevel(deps, mon, species),
    selector = own and "back" or "front",
  } --[[@as table<string, unknown>]]
  local participants = snapshot.participants --[[@as table<integer, table<string, unknown>>?]]
  if type(participants) == "table" then
    local participant = participants[
      combatant.participant --[[@as integer]]
    ] --[[@as table<string, unknown>?]]
    if type(participant) == "table" then
      record.side = participant.side
      record.controller = participant.controller
    end
  end
  if combatant.active ~= nil then
    local active = combatant.active --[[@as table<string, unknown>]]
    record.position = active.position
    record.activation = active.activation
  end
  local gender = visibleGender(mon, species)
  if gender ~= nil then
    record.gender = gender
  end
  local shiny = visibleShiny(mon)
  if shiny ~= nil then
    record.shiny = shiny
  end
  -- Retail foe health bars carry the Pokedex caught flag per species
  -- (battle_controller.c EmitHealthbarSlideIn/RefreshHealthbar via
  -- BattleSystem_CheckMonCaught): the presentation gates the marker to
  -- wild foes, but the record always carries the boolean when dex
  -- facts answer, so trainer foes correctly suppress it downstream.
  if not own and type(mon.species) == "string" then
    local caught = dexCaught(deps, mon.species --[[@as string]])
    if type(caught) == "boolean" then
      record.caught = caught
    end
  end
  local portrait = portraitSelectorFor(deps, appearanceMon, species, own and "back" or "front")
  if portrait ~= nil then
    record.portraitSelector = portrait
  end
  local origin = mon.origin --[[@as table<string, unknown>?]]
  if type(origin) == "table" and type(origin.ball) == "string" then
    record.ballKey = origin.ball
  end
  -- Retail party-menu embargo (battle_party_menu.c TryUseItemOnMon msg 95):
  -- the chosen mon is refused while its field slot carries Embargo.
  -- The flag rides the detached roster beside the slot facts so the
  -- item-target seam can refuse without resealing.
  local effects = snapshot.effects --[[@as table<integer, table<string, unknown>>?]]
  if type(effects) == "table" and type(combatant.active) == "table" then
    local token = (combatant.active --[[@as table<string, unknown>]]).activation
    for _, effect in ipairs(effects) do
      if type(effect) == "table" and effect.key == "embargo" then
        local scope = effect.scope --[[@as table<string, unknown>?]]
        if type(scope) == "table" and scope.combatant == id then
          local effectToken = scope.activation
          if effectToken == nil or effectToken == token then
            record.embargoed = true
            break
          end
        end
      end
    end
  end
  if own then
    -- The owning side reads its own roster in full: party-slot mapping,
    -- move power points, progression, and holdings. Opponents never
    -- receive these fields.
    local source = combatant.source --[[@as table<string, unknown>?]]
    if type(source) == "table" and source.kind == "party" and type(source.slot) == "number" then
      record.slot = source.slot --[[@as integer]] - 1
    end
    record.moves = ownMoves(deps, mon)
    if type(mon.experience) == "number" then
      record.experience = mon.experience
    end
    if type(mon.heldItem) == "string" then
      record.heldItem = mon.heldItem
    end
    -- The summary page reads the ability, battle stats, and remaining
    -- experience beside the slot facts above: each stays absent when
    -- its source facts cannot answer, never an invented value.
    local ability = combatAbility(mon)
    if ability ~= nil then
      record.ability = ability
    end
    local stats = combatStats(deps, mon)
    if stats ~= nil then
      record.attack = stats.attack
      record.defense = stats.defense
      record.speed = stats.speed
      record.specialAttack = stats.specialAttack
      record.specialDefense = stats.specialDefense
    end
    local nextExp = combatNextExp(deps, mon, species, record.level)
    if nextExp ~= nil then
      record.nextExp = nextExp
    end
  end
  return record
end

---@param views table<string, unknown>? detached before/after views
---@param combatant integer own combatant under lookup
---@return table<string, unknown>? complete own-side roster record
local function fullOwnRecord(views, combatant)
  if type(views) ~= "table" then
    return nil
  end
  for _, key in ipairs({ "before", "after" }) do
    local view = views[key]
    if type(view) == "table" and type(view.own) == "table" then
      for _, record in ipairs(view.own) do
        if type(record) == "table" and record.combatant == combatant then
          return record
        end
      end
    end
  end
  return nil
end

---@param id integer combatant identity under projection
---@param checkpoint table<string, unknown> activation-scoped public observation
---@param views table<string, unknown>? detached endpoint views carrying complete own rosters
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@return table<string, unknown> arrival display record
local function eventTimeRecordFor(id, checkpoint, views, deps)
  local own = checkpoint.side == 1
  local mon = {
    species = checkpoint.species,
    form = checkpoint.form,
    nickname = checkpoint.nickname,
    personality = checkpoint.personality,
    origin = checkpoint.origin,
    level = checkpoint.level,
    experience = checkpoint.experience,
  } ---@type table<string, unknown>
  ---@type table<string, unknown>?
  local species = speciesRecord(deps, mon.species --[[@as string]])
  local record = {
    combatant = id,
    participant = checkpoint.participant,
    side = checkpoint.side,
    controller = checkpoint.controller,
    active = true,
    position = checkpoint.position,
    activation = checkpoint.activation,
    hp = checkpoint.hp,
    maxHp = checkpoint.maxHp,
    condition = checkpoint.condition,
    species = checkpoint.species,
    form = checkpoint.form,
    name = visibleName(deps, mon, species),
    level = checkpoint.level or combatLevel(deps, mon, species),
    selector = own and "back" or "front",
  } --[[@as table<string, unknown>]]
  local gender = visibleGender(mon, species)
  if gender ~= nil then
    record.gender = gender
  end
  local shiny = visibleShiny(mon)
  if shiny ~= nil then
    record.shiny = shiny
  end
  if not own and type(checkpoint.species) == "string" then
    local caught = dexCaught(deps, checkpoint.species --[[@as string]])
    if type(caught) == "boolean" then
      record.caught = caught
    end
  end
  local portrait = portraitSelectorFor(deps, mon, species, record.selector --[[@as string]])
  if portrait ~= nil then
    record.portraitSelector = portrait
  end
  if type(checkpoint.ball) == "string" then
    record.ballKey = checkpoint.ball
  end
  if own then
    local full = fullOwnRecord(views, id)
    if full ~= nil then
      for _, key in ipairs({ "slot", "moves", "experience" }) do
        if full[key] ~= nil then
          record[key] = copyValue(full[key])
        end
      end
      if record.ballKey == nil and type(full.ballKey) == "string" then
        record.ballKey = full.ballKey
      end
    end
  end
  return record
end

---@param event table<string, unknown> native event carrying its emission checkpoint
---@param views table<string, unknown>? detached before/after views carrying complete own rosters
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@return table<string, unknown>? detached event-time dynamic view
local function eventTimeViewFor(event, views, deps)
  local observation = type(event.observation) == "table" and event.observation or nil
  local combatants = type(observation) == "table" and observation.combatants or nil
  if type(combatants) ~= "table" then
    return nil
  end
  local ids = {} ---@type integer[]
  for id, checkpoint in pairs(combatants) do
    if type(id) == "number" and type(checkpoint) == "table" then
      ids[#ids + 1] = id --[[@as integer]]
    end
  end
  table.sort(ids)
  local view = { own = {}, foes = {} } ---@type table<string, unknown>
  for _, id in ipairs(ids) do
    local checkpoint = combatants[id] --[[@as table<string, unknown>]]
    local own = checkpoint.side == 1
    local group = own and view.own or view.foes
    group[#group + 1] = eventTimeRecordFor(id, checkpoint, views, deps)
  end
  if #view.own == 0 and #view.foes == 0 then
    return nil
  end
  return view
end

---@param snapshot table<string, unknown> detached battle snapshot under projection
---@return table<integer, boolean> participant identities owned by the player controller
local function playerParticipants(snapshot)
  local owned = {} ---@type table<integer, boolean>
  local participants = snapshot.participants --[[@as table<integer, table<string, unknown>>?]]
  if type(participants) ~= "table" then
    return owned
  end
  for id, participant in pairs(participants) do
    if type(participant) == "table" and participant.controller == "player" then
      owned[
        id --[[@as integer]]
      ] = true
    end
  end
  return owned
end

-- Retail ball statuses behind the party gauge (battle_controller.c
-- SelectCommand packet): 0 absent, 1 healthy, 2 fainted, 3 statused.
-- Eggs and empty species consume no ball, so they never advance the
-- packing; an unreadable combatant stays absent instead of guessing.
---@param combatant table<string, unknown>? battle-local combatant under inspection
---@return integer? packed ball status, nil when the slot consumes no ball
local function ballStatusOf(combatant)
  if type(combatant) ~= "table" then
    return nil
  end
  local mon = combatant.mon --[[@as table<string, unknown>?]]
  if type(mon) == "table" then
    if mon.isEgg == true then
      return nil
    end
    local species = mon.species
    if type(species) ~= "string" or species == "" or species == "NONE" or species == "EGG" then
      return nil
    end
  end
  local hp = combatant.hp
  if type(hp) ~= "number" then
    return nil
  end
  if hp <= 0 then
    return 2
  end
  if type(mon) == "table" and majorConditionOf(mon) ~= nil then
    return 3
  end
  return 1
end

-- Packs one side's ball statuses in party order. A lone roster fills
-- from the first ball; paired multi/tag rosters fill the first party
-- from the first ball and the second party from the fourth ball
-- (battle_controller.c restarts the second party at count 3).
---@param snapshot table<string, unknown> detached battle snapshot under projection
---@param rosters table<integer, table<integer, integer>> ordered participant rosters under packing
---@return table<integer, integer> six committed ball statuses
local function packBallStatuses(snapshot, rosters)
  local statuses = { 0, 0, 0, 0, 0, 0 } ---@type table<integer, integer>
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>?]]
  if type(combatants) ~= "table" then
    return statuses
  end
  for rosterIndex, roster in ipairs(rosters) do
    local slot = rosterIndex == 1 and 1 or 4
    if type(roster) == "table" then
      for _, id in ipairs(roster) do
        if slot > 6 then
          break
        end
        local status = ballStatusOf(combatants[
          id --[[@as integer]]
        ])
        if status ~= nil then
          statuses[slot] = status --[[@as integer]]
          slot = slot + 1
        end
      end
    end
    if rosterIndex >= 2 then
      break
    end
  end
  return statuses
end

-- Dynamic facts view over one detached snapshot: the current own roster
-- with party-slot mapping and the active visible opponents. Foe
-- reserves, move sets, inventories, trainer policy, and sealed choices
-- never enter the view.
---@param snapshot table<string, unknown> detached battle snapshot under projection
---@param scenario table<string, unknown>? detached scenario carrying the environment
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@return table<string, unknown> detached dynamic facts view
function BattlePresentationModel.view(snapshot, scenario, deps)
  assert(type(snapshot) == "table", "presentation views read their snapshot")
  local owned = playerParticipants(snapshot)
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>?]]
  local combatantOrder = snapshot.combatantOrder --[[@as integer[]?]]
  local own = {} ---@type table<integer, table<string, unknown>>
  local foes = {} ---@type table<integer, table<string, unknown>>
  if type(combatants) == "table" and type(combatantOrder) == "table" then
    for _, id in ipairs(combatantOrder) do
      local combatant = combatants[
        id --[[@as integer]]
      ] --[[@as table<string, unknown>?]]
      if type(combatant) == "table" then
        if
          owned[
            combatant.participant --[[@as integer]]
          ] == true
        then
          own[#own + 1] = combatantRecord(deps, snapshot, id --[[@as integer]], true)
        elseif combatant.active ~= nil then
          foes[#foes + 1] = combatantRecord(deps, snapshot, id --[[@as integer]], false)
        end
      end
    end
  end
  local participants = {} ---@type table<integer, table<string, unknown>>
  local listed = snapshot.participants --[[@as table<integer, table<string, unknown>>?]]
  if type(listed) == "table" then
    local ids = {} ---@type integer[]
    for id in pairs(listed) do
      ids[#ids + 1] = id --[[@as integer]]
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
      local participant = listed[id] --[[@as table<string, unknown>]]
      if type(participant) == "table" then
        participants[#participants + 1] =
          { participant = id, side = participant.side, controller = participant.controller }
      end
    end
  end
  local environment = {}
  local playerName = nil
  local foeTrainers = {} ---@type table<integer, table<string, string>>
  local playerTrainer = nil ---@type table<string, string>?
  if type(scenario) == "table" then
    if type(scenario.environment) == "table" then
      environment = copyValue(scenario.environment)
    end
    local playerContext = scenario.playerContext
    if type(playerContext) == "table" and type(playerContext.trainerName) == "string" then
      playerName = playerContext.trainerName
    end
    if type(playerContext) == "table" and type(playerContext.trainerClassKey) == "string" then
      playerTrainer = { classKey = playerContext.trainerClassKey }
      if type(playerContext.trainerName) == "string" then
        playerTrainer.name = playerContext.trainerName
      end
    end
    if type(scenario.trainer) == "table" then
      for _, trainer in ipairs(scenario.trainer) do
        assert(type(trainer) == "table", "trainer presentation entries are records")
        local classKey = trainer.class
        if type(classKey) == "number" then
          classKey = BattleMusicSelection.trainerClassName(classKey)
        end
        assert(type(classKey) == "string" and classKey ~= "", "trainer presentation resolves a semantic class key")
        local entry = { classKey = classKey }
        if type(trainer.name) == "string" and trainer.name ~= "" then
          entry.name = trainer.name
        end
        -- Each staged battle speech keys by its TRMSG kind under this
        -- prefix.
        if type(trainer.speechSelector) == "string" then
          entry.speechKey = "battle/trainer-speech/" .. trainer.speechSelector
        end
        foeTrainers[#foeTrainers + 1] = entry
      end
    end
  end
  -- Committed six-ball gauge statuses per side (retail ballStatus):
  -- the own gauge walks the player-controlled rosters while the foe
  -- gauge walks every opposing-side roster, so reserves, faints, and
  -- status conditions all surface without ever naming foe species.
  -- Foe reserves never enter the display records above.
  local ownSide = 1
  if type(listed) == "table" then
    for _, participant in pairs(listed) do
      if type(participant) == "table" and participant.controller == "player" then
        if type(participant.side) == "number" then
          ownSide = participant.side --[[@as integer]]
        end
        break
      end
    end
  end
  local ownRosters = {} ---@type table<integer, table<integer, integer>>
  local foeSideRosters = {} ---@type table<integer, table<integer, integer>>
  do
    local order = snapshot.participantOrder --[[@as table<integer, integer>?]]
    local ids = {} ---@type table<integer, integer>
    if type(order) == "table" then
      for _, id in ipairs(order) do
        ids[#ids + 1] = id --[[@as integer]]
      end
    elseif type(listed) == "table" then
      for id in pairs(listed) do
        ids[#ids + 1] = id --[[@as integer]]
      end
      table.sort(ids)
    end
    for _, id in ipairs(ids) do
      local participant = type(listed) == "table" and listed[
        id --[[@as integer]]
      ] or nil
      if type(participant) == "table" and type(participant.roster) == "table" then
        if participant.controller == "player" then
          ownRosters[#ownRosters + 1] = participant.roster --[[@as table<integer, integer>]]
        elseif participant.side ~= ownSide then
          foeSideRosters[#foeSideRosters + 1] = participant.roster --[[@as table<integer, integer>]]
        end
      end
    end
  end
  local ownBalls = packBallStatuses(snapshot, ownRosters)
  local foeBalls = packBallStatuses(snapshot, foeSideRosters)
  -- The safari counter rides every safari view at event time; other
  -- modes carry no counter, and a safari snapshot without a whole
  -- count fails loudly instead of inventing stock.
  local safariBalls = nil
  if snapshot.mode == "safari" then
    safariBalls = snapshot.safariBalls
    assert(
      type(safariBalls) == "number" and safariBalls % 1 == 0 and safariBalls >= 0,
      "safari presentation views carry their whole ball counter"
    )
  end
  -- The contest counter rides contest views the same way, at event
  -- time from the kernel snapshot; other modes carry none.
  local sportBalls = nil
  if snapshot.mode == "contest" then
    sportBalls = snapshot.sportBalls
    assert(
      type(sportBalls) == "number" and sportBalls % 1 == 0 and sportBalls >= 0,
      "contest presentation views carry their whole sport-ball counter"
    )
  end
  return {
    safariBalls = safariBalls,
    sportBalls = sportBalls,
    round = snapshot.round,
    status = snapshot.status,
    own = own,
    foes = foes,
    ownBalls = ownBalls,
    foeBalls = foeBalls,
    participants = participants,
    environment = environment,
    playerName = playerName,
    playerTrainer = playerTrainer,
    foeTrainers = foeTrainers,
    followMonSlot = type(scenario) == "table" and type(scenario.followMonSlot) == "number" and scenario.followMonSlot
      or nil,
  }
end

-- Detached opening record for one launch: the launch identity and kind
-- beside the current dynamic facts. The frontend opens from this
-- record, never from the live session.
---@param snapshot table<string, unknown> detached battle snapshot under projection and preview
---@param options table<string, unknown> detached decision options carrying the shift actor
---@param scenario table<string, unknown>? detached scenario carrying the environment and trainer and player facts
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@return table<string, unknown> detached cosmetic preview for the held offer
function BattlePresentationModel.shiftPreview(snapshot, options, scenario, deps)
  assert(type(snapshot) == "table", "shift previews read their snapshot")
  assert(type(options) == "table", "shift previews read their request options")
  local actors = options.actors --[[@as table<integer, unknown>?]]
  assert(type(actors) == "table", "shift previews address the shift actor")
  local incoming = nil
  for _, actor in
    ipairs(actors --[[@as table<integer, unknown>]])
  do
    if
      type(actor) == "table" and (actor --[[@as table<string, unknown>]]).kind == "shift"
    then
      incoming = (actor --[[@as table<string, unknown>]]).incoming
    end
  end
  if type(incoming) ~= "number" then
    error("shift previews name their frozen arrival", 0)
  end
  local combatants = snapshot.combatants --[[@as table<integer, table<string, unknown>>?]]
  assert(type(combatants) == "table", "shift previews read their combatants")
  local arrival = combatants[
    incoming --[[@as integer]]
  ] --[[@as table<string, unknown>?]]
  if type(arrival) ~= "table" or type(arrival.mon) ~= "table" then
    error("shift previews never choose a different incoming mon", 0)
  end
  local mon = arrival.mon --[[@as table<string, unknown>]]
  if type(mon.species) ~= "string" then
    error("shift previews name their frozen arrival", 0)
  end
  local species = speciesRecord(deps, mon.species --[[@as string]])
  local preview = {
    incomingName = visibleName(deps, mon, species),
    incomingSpecies = mon.species,
  } --[[@as table<string, unknown>]]
  assert(
    type(preview.incomingName) == "string" and preview.incomingName ~= "",
    "shift previews name their frozen arrival"
  )
  if type(scenario) ~= "table" then
    error("shift previews never invent trainer metadata", 0)
  end
  local foeParticipant = arrival.participant --[[@as integer]]
  local foes = {} ---@type table<integer, integer>
  for _, entry in
    ipairs(scenario.participants --[[@as table<integer, unknown>]])
  do
    if
      type(entry) == "table" and (entry --[[@as table<string, unknown>]]).side == 2
    then
      foes[#foes + 1] = (entry --[[@as table<string, unknown>]]).id --[[@as integer]]
    end
  end
  local trainerIndex = nil
  for index, participantId in ipairs(foes) do
    if participantId == foeParticipant then
      trainerIndex = index
    end
  end
  if trainerIndex == nil then
    error("shift previews never invent trainer metadata", 0)
  end
  local trainers = scenario.trainer --[[@as table<integer, unknown>?]]
  if type(trainers) ~= "table" then
    error("shift previews never invent trainer metadata", 0)
  end
  local trainer = trainers[
    trainerIndex --[[@as integer]]
  ] --[[@as table<string, unknown>?]]
  if type(trainer) ~= "table" then
    error("shift previews never invent trainer metadata", 0)
  end
  local classKey = trainer.class
  if type(classKey) == "number" then
    classKey = BattleMusicSelection.trainerClassName(classKey)
  end
  if type(classKey) ~= "string" or classKey == "" then
    error("shift previews never invent trainer metadata", 0)
  end
  if type(trainer.name) ~= "string" or trainer.name == "" then
    error("shift previews never invent trainer metadata", 0)
  end
  preview.trainerClassKey = classKey
  preview.trainerName = trainer.name
  local playerContext = scenario.playerContext --[[@as table<string, unknown>?]]
  if type(playerContext) == "table" and type(playerContext.trainerName) == "string" then
    preview.playerName = playerContext.trainerName
  end
  return preview
end

---@param snapshot table<string, unknown> detached battle snapshot under projection
---@param scenario table<string, unknown>? detached scenario carrying the environment
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@param launch table<string, unknown>? launch identity carrying its id and kind
---@return table<string, unknown> detached opening record
function BattlePresentationModel.opening(snapshot, scenario, deps, launch)
  local dynamic = BattlePresentationModel.view(snapshot, scenario, deps)
  if type(launch) == "table" then
    dynamic.launchId = launch.id
    dynamic.kind = launch.kind
  end
  if type(scenario) == "table" and type(scenario.format) == "string" then
    dynamic.format = scenario.format
  end
  return dynamic
end

-- Visible scalar branch facts carried per event kind: typed numbers,
-- strings, and booleans the playback route may branch on. Nested
-- records (notably move sets) never travel here, so benched reserves
-- and hidden sets cannot leak through message or parameter facts.
local MESSAGE_SCALARS = {
  struck = { "damage", "hitIndex" },
  ["substitute-broke"] = { "hitIndex" },
  recoil = { "damage" },
  drained = { "restored" },
  ["destiny-bond"] = { "damage" },
  grudge = { "move" },
  healed = { "restored" },
  tick = { "key", "amount" },
  leveled = { "health" },
  sketched = { "copied" },
  mimicked = { "copied", "slot" },
  status = { "key" },
  cured = { "key" },
  stage = { "stat", "before", "after" },
  ["status-gate"] = { "key", "outcome" },
  switch = { "position" },
  ["switch-intent"] = { "mode" },
  item = { "item", "restored" },
  flee = { "escaped", "reason", "attempts" },
  join = { "position" },
  strike = { "moveSlot", "roll", "resolved", "before", "after" },
  exp = { "gained" },
  learn = { "move" },
  declined = { "move" },
  throw = { "ball" },
  shake = { "index" },
  caught = { "shakes" },
  broke_free = { "shakes", "safariOutOfBalls" },
}

-- Payload fields holding a combatant identity whose visible name rides
-- the message facts beside the scalar branch values.
local NAMED_ROLES = { "user", "target", "combatant", "from", "to", "copiedFrom" }

---@param views table<string, unknown>? detached before/after views under name lookup
---@param id unknown combatant identity under name lookup
---@return string? visible name, nil when no view names the battler
local function visibleNameOf(views, id)
  if type(views) ~= "table" or type(id) ~= "number" then
    return nil
  end
  for _, viewKey in ipairs({ "eventTime", "before", "after" }) do
    local view = (views --[[@as table<string, unknown>]])[viewKey]
    if type(view) == "table" then
      for _, groupKey in ipairs({ "own", "foes" }) do
        local group = (view --[[@as table<string, unknown>]])[groupKey]
        if type(group) == "table" then
          for _, record in
            ipairs(group --[[@as table<integer, unknown>]])
          do
            if type(record) == "table" then
              local entry = record --[[@as table<string, unknown>]]
              if entry.combatant == id and type(entry.name) == "string" then
                return entry.name --[[@as string]]
              end
            end
          end
        end
      end
    end
  end
  return nil
end

---@param views table<string, unknown>? detached before/after views under appearance lookup
---@param id unknown combatant identity under appearance lookup
---@return string? visible appearance key, nil when no view pictures the battler
local function visibleAppearanceOf(views, id)
  if type(views) ~= "table" or type(id) ~= "number" then
    return nil
  end
  for _, viewKey in ipairs({ "eventTime", "before", "after" }) do
    local view = (views --[[@as table<string, unknown>]])[viewKey]
    if type(view) == "table" then
      for _, groupKey in ipairs({ "own", "foes" }) do
        local group = (view --[[@as table<string, unknown>]])[groupKey]
        if type(group) == "table" then
          for _, record in
            ipairs(group --[[@as table<integer, unknown>]])
          do
            if type(record) == "table" then
              local entry = record --[[@as table<string, unknown>]]
              if entry.combatant == id and type(entry.portraitSelector) == "string" then
                return entry.portraitSelector --[[@as string]]
              end
            end
          end
        end
      end
    end
  end
  return nil
end

---@param entries unknown actor/target records under validation
---@param views table<string, unknown>? detached before/after views picturing the battlers
---@return table<integer, table<string, unknown>> detached records with visible names and appearance
local function checkIdentities(entries, views)
  if entries == nil then
    return {}
  end
  assert(type(entries) == "table", "playback identities stay ordered records")
  local out = {} ---@type table<integer, table<string, unknown>>
  for _, entry in
    ipairs(entries --[[@as table<integer, unknown>]])
  do
    assert(type(entry) == "table", "playback identities name their combatant")
    local record = entry --[[@as table<string, unknown>]]
    assert(
      type(record.combatant) == "number" and record.combatant --[[@as integer]] % 1 == 0,
      "playback identities name their combatant"
    )
    local detached = { combatant = record.combatant } --[[@as table<string, unknown>]]
    for _, key in ipairs({ "activation", "position", "side" }) do
      if record[key] ~= nil then
        assert(type(record[key]) == "number", "playback identity ordinals stay numeric")
        detached[key] = record[key]
      end
    end
    -- Names and appearance resolve from the sanitized views only, so
    -- only legitimately visible battlers can picture an identity.
    local name = visibleNameOf(views, record.combatant)
    if name ~= nil then
      detached.name = name
    end
    local appearance = visibleAppearanceOf(views, record.combatant)
    if appearance ~= nil then
      detached.appearance = appearance
    end
    out[#out + 1] = detached
  end
  return out
end

---@param move unknown move facts under validation
---@return table<string, unknown>? detached move facts, nil when the event carries none
local function checkMove(move)
  if move == nil then
    return nil
  end
  -- Reward-owner award facts duplicate their payload beside it under
  -- the same key; those ride the payload copy while this record stays
  -- the strictly typed strike identity.
  if type(move) ~= "table" then
    return nil
  end
  local record = move --[[@as table<string, unknown>]]
  assert(type(record.selected) == "string" and type(record.executed) == "string", "playback moves name both identities")
  assert(type(record.phase) == "string", "playback moves name their phase")
  local detached = {
    selected = record.selected,
    executed = record.executed,
    phase = record.phase,
  } --[[@as table<string, unknown>]]
  for _, key in ipairs({ "hitOrdinal", "hitCount" }) do
    if record[key] ~= nil then
      assert(type(record[key]) == "number", "playback hit ordinals stay numeric")
      detached[key] = record[key]
    end
  end
  -- Invocation inputs frozen at event time ride beside the strike
  -- identity: effective strike-law weather, terrain, and the explicit
  -- friendship fact. Absent values stay absent; mistyped facts fail
  -- instead of publishing a guess.
  if record.power ~= nil then
    assert(
      type(record.power) == "number" and record.power % 1 == 0 and record.power >= 0 and record.power <= 65535,
      "playback move power stays an unsigned sixteen-bit integer"
    )
    detached.power = record.power
  end
  if record.weather ~= nil then
    assert(type(record.weather) == "string", "frozen strike weather stays a named identity")
    detached.weather = record.weather
  end
  if record.terrain ~= nil then
    assert(type(record.terrain) == "string", "frozen terrain stays a named identity")
    detached.terrain = record.terrain
  end
  if record.friendship ~= nil then
    assert(
      type(record.friendship) == "number"
        and record.friendship % 1 == 0
        and record.friendship >= 0
        and record.friendship <= 255,
      "frozen friendship stays an unsigned byte"
    )
    detached.friendship = record.friendship
  end
  return detached
end

---@param points unknown display checkpoints under validation
---@return table<integer, table<string, unknown>>? detached checkpoints, nil when the event carries none
local function checkCheckpoints(points)
  if points == nil then
    return nil
  end
  assert(type(points) == "table", "playback checkpoints stay ordered records")
  local out = {} ---@type table<integer, table<string, unknown>>
  for _, point in
    ipairs(points --[[@as table<integer, unknown>]])
  do
    assert(type(point) == "table", "playback checkpoints record displayed health")
    local record = point --[[@as table<string, unknown>]]
    assert(
      type(record.hp) == "number" and type(record.maxHp) == "number",
      "playback checkpoints record displayed health"
    )
    local detached = {
      combatant = record.combatant,
      hp = record.hp,
      maxHp = record.maxHp,
    } --[[@as table<string, unknown>]]
    for _, key in ipairs({ "position", "activation", "side" }) do
      if record[key] ~= nil then
        assert(type(record[key]) == "number", "playback checkpoint ordinals stay numeric")
        detached[key] = record[key]
      end
    end
    if type(record.condition) == "string" then
      detached.condition = record.condition
    end
    out[#out + 1] = detached
  end
  return out
end

---@param event table<string, unknown> native event under fact collection
---@param views table<string, unknown>? detached before/after views under name lookup
---@return table<string, unknown> typed visible message arguments: resolved names beside scalar branch values
local function messageArgsFor(event, views)
  local args = {} ---@type table<string, unknown>
  local payload = event.payload --[[@as table<string, unknown>?]]
  if type(payload) == "table" then
    for _, role in ipairs(NAMED_ROLES) do
      local id = (payload --[[@as table<string, unknown>]])[role]
      if type(id) == "number" then
        local name = visibleNameOf(views, id)
        if name ~= nil then
          args[role .. "Name"] = name
        end
      end
    end
    local scalars = MESSAGE_SCALARS[
      event.kind --[[@as string]]
    ]
    if type(scalars) == "table" then
      for _, key in
        ipairs(scalars --[[@as string[] ]])
      do
        local value = (payload --[[@as table<string, unknown>]])[key]
        if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then
          args[key] = value
        end
      end
    end
  end
  local cause = event.cause --[[@as table<string, unknown>?]]
  if type(cause) == "table" then
    if type(cause.key) == "string" then
      args.reason = cause.key
    elseif type(cause.kind) == "string" then
      args.reason = cause.kind
    end
  end
  return args
end

---@param event table<string, unknown> native event under fact collection
---@return table<string, unknown> exact typed branch parameters beside the selected route
local function parametersFor(event)
  local parameters = {} ---@type table<string, unknown>
  local payload = event.payload --[[@as table<string, unknown>?]]
  if type(payload) == "table" then
    local scalars = MESSAGE_SCALARS[
      event.kind --[[@as string]]
    ]
    if type(scalars) == "table" then
      for _, key in
        ipairs(scalars --[[@as string[] ]])
      do
        local value = (payload --[[@as table<string, unknown>]])[key]
        if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then
          parameters[key] = value
        end
      end
    end
  end
  return parameters
end

---@param operation table<string, unknown> transform-applied operation under projection
---@param views table<string, unknown>? detached before/after views picturing the donor
---@return table<string, unknown>? detached transformed appearance inputs, nil for other operations
local function transformedAppearanceFor(operation, views)
  if operation.kind ~= "transform-applied" then
    return nil
  end
  local input = operation.donorAppearanceInput
  if type(input) ~= "table" then
    return nil
  end
  local shown = input --[[@as table<string, unknown>]]
  if type(shown.species) ~= "string" or shown.species == "" then
    return nil
  end
  local appearance = {
    species = shown.species,
    form = shown.form,
    personality = shown.personality,
  } ---@type table<string, unknown>
  local origin = shown.origin
  if
    type(origin) == "table" and type((origin --[[@as table<string, unknown>]]).trainerId) == "number"
  then
    local trainerId = (origin --[[@as table<string, unknown>]]).trainerId --[[@as integer]]
    appearance.origin = { trainerId = trainerId }
    if type(shown.personality) == "number" then
      local ok, shiny = pcall(Personality.shiny, trainerId, shown.personality --[[@as integer]])
      if ok and type(shiny) == "boolean" then
        appearance.shiny = shiny
      end
    end
  end
  -- Gender resolves from the donor's pictured view record: the kernel
  -- inputs carry no catalog for the gender ratio, and the same frozen
  -- donor record pictured the donor before the copy.
  local donor = operation.donor
  if
    type(donor) == "table"
    and type((donor --[[@as table<string, unknown>]]).combatant) == "number"
    and type(views) == "table"
  then
    local id = (donor --[[@as table<string, unknown>]]).combatant --[[@as integer]]
    for _, viewKey in ipairs({ "eventTime", "before", "after" }) do
      local view = (views --[[@as table<string, unknown>]])[viewKey]
      if type(view) == "table" then
        for _, groupKey in ipairs({ "own", "foes" }) do
          local group = (view --[[@as table<string, unknown>]])[groupKey]
          if type(group) == "table" then
            for _, record in ipairs(group) do
              if
                type(record) == "table"
                and (record --[[@as table<string, unknown>]]).combatant == id
                and type((record --[[@as table<string, unknown>]]).gender) == "string"
              then
                appearance.gender = (record --[[@as table<string, unknown>]]).gender
              end
            end
          end
        end
      end
    end
  end
  return appearance
end

---@param operation table<string, unknown> form-changed operation under projection
---@param observation table<string, unknown> event-time checkpoint carrying the subject identity
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@return table<string, unknown>? frozen event-time appearance, nil for other operations
local function formChangeAppearanceFor(operation, observation, deps)
  if operation.kind ~= "form-changed" then
    return nil
  end
  local subject = operation.subject --[[@as table<string, unknown>]]
  local combatant = subject.combatant --[[@as integer]]
  local activation = subject.activation --[[@as integer]]
  local checkpoint = (observation.combatants --[[@as table<integer, table<string, unknown>>]])[combatant]
  local appearance = checkpoint --[[@as table<string, unknown>?]]
  assert(type(appearance) == "table", "form changes carry their event-time subject checkpoint")
  assert(appearance.activation == activation, "form appearance matches its subject activation")
  assert(type(appearance.species) == "string" and appearance.species ~= "", "form changes name their pictured species")
  assert(
    type(operation.form) == "number" and operation.form % 1 == 0 and operation.form >= 0,
    "form changes name their target form"
  )
  local facing = appearance.side == 1 and "back" or appearance.side == 2 and "front" or nil
  assert(facing == "front" or facing == "back", "form changes preserve their pictured facing")
  local appearanceMon = copyValue(appearance) --[[@as table<string, unknown>]]
  appearanceMon.form = operation.form
  local species = speciesRecord(deps, appearance.species)
  local portraitSelector = portraitSelectorFor(deps, appearanceMon, species, facing)
  assert(
    type(portraitSelector) == "string" and portraitSelector ~= "",
    "form changes resolve their event-time portrait"
  )
  return {
    combatant = combatant,
    activation = activation,
    form = operation.form,
    portraitSelector = portraitSelector,
  } ---@type table<string, unknown>
end

---@param event table<string, unknown> native event under sanitizing
---@param views table<string, unknown>? detached before/after views picturing the event battlers
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@return table<string, unknown> public event with its explicit playback facts
function BattlePresentationModel.sanitizeEvent(event, views, deps)
  assert(type(event) == "table", "sanitized packets carry event records")
  local public = {
    sequence = event.sequence,
    kind = event.kind,
    cause = copyValue(event.cause),
    audience = event.audience,
    payload = copyValue(event.payload),
  } --[[@as table<string, unknown>]]
  if event.actionId ~= nil then
    public.actionId = event.actionId
  end
  if event.hitIndex ~= nil then
    public.hitIndex = event.hitIndex
  end
  -- The internal checkpoint already projects active public facts only;
  -- the copy keeps the packet detached from the kernel outbox.
  if type(event.observation) == "table" then
    public.after = copyValue(event.observation)
    local eventTime = eventTimeViewFor(event, views, deps)
    if eventTime ~= nil then
      public.eventTime = eventTime
    end
  else
    public.after = {}
  end
  local identityViews = {
    before = type(views) == "table" and views.before or nil,
    after = type(views) == "table" and views.after or nil,
    eventTime = public.eventTime,
  }
  -- Explicit playback identities pass through untouched when present
  -- and stay empty for legacy emissions; mistyped facts fail loudly
  -- instead of publishing a guess. Appearance and names resolve from
  -- the sanitized views, so hidden battlers can never picture one.
  public.actors = checkIdentities(event.actors, identityViews)
  public.targets = checkIdentities(event.targets, identityViews)
  local move = checkMove(event.move)
  if move ~= nil then
    public.move = move
  end
  local checkpoints = checkCheckpoints(event.checkpoints)
  if checkpoints ~= nil then
    public.checkpoints = checkpoints
  end
  if type(event.flowKey) == "string" then
    public.flowKey = event.flowKey
  elseif type(event.kind) == "string" then
    public.flowKey = event.kind
  end
  if type(event.effectKey) == "string" then
    public.effectKey = event.effectKey
  end
  if type(event.suppression) == "table" then
    public.suppression = copyValue(event.suppression)
  end
  -- Producer semantic facts ride detached beside the payload: the
  -- frozen context plus the optional closed execution, operation, and
  -- health-change records the animation selector reads. The copy keeps
  -- the packet detached from the kernel outbox; validation rejects
  -- malformed projections at this boundary.
  if type(event.presentation) == "table" then
    public.presentation = copyValue(event.presentation)
    local operation = (event.presentation --[[@as table<string, unknown>]]).operation
    if type(operation) == "table" then
      local formAppearance = formChangeAppearanceFor(
        operation --[[@as table<string, unknown>]],
        event.observation --[[@as table<string, unknown>]],
        deps
      )
      if formAppearance ~= nil then
        public.formChangeAppearance = formAppearance
      end
      local projected = transformedAppearanceFor(operation --[[@as table<string, unknown>]], identityViews)
      if projected ~= nil then
        public.transformedAppearance = projected
      end
    end
  end
  -- Occurrence-derived seeds never enter animation cues: the sanitizer
  -- drops any carried seed instead of synthesizing one.
  public.messageArgs = messageArgsFor(public, identityViews)
  public.parameters = parametersFor(public)
  if type(event.options) == "table" then
    public.options = copyValue(event.options)
  end
  BattleProtocol.validateEvent(public)
  return public
end

-- Detached delivery packet for one mechanics result: ordered sanitized
-- events with event-time checkpoints, the detached before/after views
-- for reconciliation, and the optional player request, result summary,
-- and own-party/inventory facts for the next decision. Mutating the
-- packet cannot reach the kernel, the saved request, or later packets.
---@param beforeView table<string, unknown> detached dynamic view preceding the frame
---@param frame table<string, unknown> kernel frame at an atomic boundary
---@param afterView table<string, unknown> detached dynamic view following the frame
---@param context table<string, unknown> delivery context carrying launch and packet identity
---@param deps table<string, unknown>? model dependencies carrying the mon catalog
---@return table<string, unknown> detached validated delivery packet
function BattlePresentationModel.packet(beforeView, frame, afterView, context, deps)
  assert(type(beforeView) == "table", "delivery packets carry their before view")
  assert(type(frame) == "table", "delivery packets carry their mechanics frame")
  assert(type(afterView) == "table", "delivery packets carry their after view")
  assert(type(context) == "table", "delivery packets carry their delivery context")
  local launchId = context.launchId --[[@as string]]
  local packetId = context.packetId --[[@as integer]]
  assert(type(launchId) == "string" and launchId ~= "", "delivery packets carry their launch identity")
  assert(
    type(packetId) == "number" and packetId --[[@as integer]] % 1 == 0 and packetId --[[@as integer]] >= 1,
    "delivery packets carry a monotonic per-launch identity"
  )
  local views = { before = beforeView, after = afterView } --[[@as table<string, unknown>]]
  local events = {} ---@type table<integer, table<string, unknown>>
  if type(frame.events) == "table" then
    for _, event in
      ipairs(frame.events --[[@as table<integer, table<string, unknown>>]])
    do
      events[#events + 1] = BattlePresentationModel.sanitizeEvent(event, views, deps)
    end
  end
  local packet = {
    launchId = launchId,
    packetId = packetId,
    events = events,
    before = copyValue(beforeView),
    after = copyValue(afterView),
  } --[[@as table<string, unknown>]]
  if context.request ~= nil then
    packet.request = copyValue(context.request)
  end
  if context.result ~= nil then
    packet.result = copyValue(context.result)
  end
  if context.party ~= nil then
    packet.party = copyValue(context.party)
  end
  if context.inventory ~= nil then
    packet.inventory = copyValue(context.inventory)
  end
  if context.preparation ~= nil then
    packet.preparation = copyValue(context.preparation)
  end
  if context.trainerMessage ~= nil then
    packet.trainerMessage = copyValue(context.trainerMessage)
  end
  BattleProtocol.validatePacket(packet)
  return packet
end

-- Exact front-facing portrait selector for the committed capture subject:
-- the same canonical identity rule the foe display owns (species, form,
-- personality, trainer identity, gender ratio, shininess), never a guess
-- from staged art availability. Returns nil when a required production
-- fact is unavailable or invalid, so callers fail explicitly instead of
-- painting a plausible but incorrect specimen.
---@param subject table<string, unknown> committed capture mon record
---@param catalog table<string, unknown>? mon catalog carrying species/form facts
---@return string? canonical front selector, nil when the identity cannot resolve exactly
function BattlePresentationModel.captureFrontSelector(subject, catalog)
  if type(subject) ~= "table" then
    return nil
  end
  local speciesKey = subject.species
  if type(speciesKey) == "number" then
    if type(catalog) ~= "table" or type(catalog.speciesKeyByNativeId) ~= "function" then
      return nil
    end
    local ok, key = pcall(function()
      return catalog:speciesKeyByNativeId(speciesKey --[[@as integer]])
    end)
    if not ok or type(key) ~= "string" then
      return nil
    end
    speciesKey = key
  end
  if type(speciesKey) ~= "string" or speciesKey == "" then
    return nil
  end
  local mon = {}
  for key, value in pairs(subject) do
    mon[key] = value
  end
  mon.species = speciesKey
  local deps = { catalog = catalog }
  local species = speciesRecord(deps, speciesKey --[[@as string]])
  return portraitSelectorFor(deps, mon, species, "front")
end

return BattlePresentationModel
