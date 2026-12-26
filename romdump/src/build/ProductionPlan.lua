-- Lua-owned production profile, discovery projections, and request membership.

local GameVersion = require("romdump.src.source.GameVersion")
local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")
local ScriptSchema = require("libs.script.src.Schema")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
local FieldMoveSources = require("romdump.src.config.FieldMoveSources")
local SummarySources = require("romdump.src.config.SummarySources")
local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
local PlanValidation = require("romdump.src.build.plan.PlanValidation")

local ProductionPlan = {}
---@class ProductionPlanInstance
---@field version table<string, unknown>
---@field adopted table<string, unknown>
---@field adoptedResults table<string, unknown>
---@field summaryBankIds integer[]?
---@field _payloadFetcher (fun(jobRef: table<string, unknown>): table<string, unknown>?))?
---@field _bytesFetcher (fun(path: string): string?))? committed store byte reader injected by the session owner
---@field _generationId string?
---@field scopes fun(self: ProductionPlanInstance): PortemonRuntimeScopes?, table<string, unknown>[]?
---@field validate fun(self: ProductionPlanInstance, cacheFs: CacheFs, jobRef: table<string, unknown>): boolean, string?
local Plan = {}
Plan.__index = Plan

local FAMILIES = PlanRegistries.FAMILIES
local MART_REQUIRED_NAMES = PlanRegistries.MART_REQUIRED_NAMES
local PARTY_REQUIRED_NAMES = PlanRegistries.PARTY_REQUIRED_NAMES
local BANK_REQUIRED_NAMES = PlanRegistries.BANK_REQUIRED_NAMES
local ALPH_INSCRIPTION_REQUIRED_NAMES = PlanRegistries.ALPH_INSCRIPTION_REQUIRED_NAMES
local ALPH_PUZZLE_REQUIRED_NAMES = PlanRegistries.ALPH_PUZZLE_REQUIRED_NAMES
local BERRY_POTS_REQUIRED_NAMES = PlanRegistries.BERRY_POTS_REQUIRED_NAMES
local BUG_CONTEST_SWAP_REQUIRED_NAMES = PlanRegistries.BUG_CONTEST_SWAP_REQUIRED_NAMES
local UNOWN_REPORT_REQUIRED_NAMES = PlanRegistries.UNOWN_REPORT_REQUIRED_NAMES
local VOLTORB_FLIP_REQUIRED_NAMES = PlanRegistries.VOLTORB_FLIP_REQUIRED_NAMES
local SAFARI_OBJECT_MODEL_REQUIRED_NAMES = PlanRegistries.SAFARI_OBJECT_MODEL_REQUIRED_NAMES
local SAFARI_AREA_CUSTOMIZER_REQUIRED_NAMES = PlanRegistries.SAFARI_AREA_CUSTOMIZER_REQUIRED_NAMES
local SAFARI_DECORATION_REQUIRED_NAMES = PlanRegistries.SAFARI_DECORATION_REQUIRED_NAMES
local POKEWALKER_REQUIRED_NAMES = PlanRegistries.POKEWALKER_REQUIRED_NAMES
local SUMMARY_LEAF_NAMES = PlanRegistries.SUMMARY_LEAF_NAMES
local summaryLeafRefs = PlanRegistries.summaryLeafRefs
local EASY_CHAT_LEAF_NAMES = PlanRegistries.EASY_CHAT_LEAF_NAMES
local pokedexLeafRefs = PlanRegistries.pokedexLeafRefs
local pokedexPrerequisiteRefs = PlanRegistries.pokedexPrerequisiteRefs
local easyChatLeafRefs = PlanRegistries.easyChatLeafRefs
local APRICORN_REQUIRED_NAMES = PlanRegistries.APRICORN_REQUIRED_NAMES
local MOVE_ICON_REQUIRED_NAMES = PlanRegistries.MOVE_ICON_REQUIRED_NAMES
local careLeafNamesFor = PlanRegistries.careLeafNamesFor
local careLeafRefs = PlanRegistries.careLeafRefs
local FOLLOWER_INTERACTIONS_LEAF_NAME = PlanRegistries.FOLLOWER_INTERACTIONS_LEAF_NAME
local NEW_GAME_INIT_LEAF_NAME = PlanRegistries.NEW_GAME_INIT_LEAF_NAME
local STARTUP_LOADER_LEAF_NAME = PlanRegistries.STARTUP_LOADER_LEAF_NAME
local INTRO_LEAF_NAMES = PlanRegistries.INTRO_LEAF_NAMES
local introLeafRefs = PlanRegistries.introLeafRefs
local ENDING_LEAF_NAMES = PlanRegistries.ENDING_LEAF_NAMES
local endingLeafRefs = PlanRegistries.endingLeafRefs
local STARTER_CHOICE_LEAF_NAMES = PlanRegistries.STARTER_CHOICE_LEAF_NAMES
local starterChoiceLeafRefs = PlanRegistries.starterChoiceLeafRefs
local STARTUP_TITLE_LEAF_NAMES = PlanRegistries.STARTUP_TITLE_LEAF_NAMES
local startupTitleLeafRefs = PlanRegistries.startupTitleLeafRefs
local openingSceneLeafRefs = PlanRegistries.openingSceneLeafRefs
local ACTORS_LEAF_NAME = PlanRegistries.ACTORS_LEAF_NAME
local FIELD_ENTRY_REQUIRED_NAMES = PlanRegistries.FIELD_ENTRY_REQUIRED_NAMES
local CUT_IN_BANNER_REQUIRED_NAMES = PlanRegistries.CUT_IN_BANNER_REQUIRED_NAMES
local FIELD_FONT_LEAF_NAMES = PlanRegistries.FIELD_FONT_LEAF_NAMES
local fieldFontLeafRefs = PlanRegistries.fieldFontLeafRefs
local fieldEffectsLeafNamesFor = PlanRegistries.fieldEffectsLeafNamesFor
local fieldEffectsLeafRefs = PlanRegistries.fieldEffectsLeafRefs
local FIELD_UI_REQUIRED_NAMES = PlanRegistries.FIELD_UI_REQUIRED_NAMES
local fieldUiLeafRefs = PlanRegistries.fieldUiLeafRefs
local fieldUiRequiredRef = PlanRegistries.fieldUiRequiredRef
local trainerPictureLeafRefs = PlanRegistries.trainerPictureLeafRefs
local ballRows = PlanRegistries.ballRows
local ballLeafRefs = PlanRegistries.ballLeafRefs
local evolutionLeafRefs = PlanRegistries.evolutionLeafRefs
local battleGlobalLeafRefs = PlanRegistries.battleGlobalLeafRefs
local battleSceneLeafRefs = PlanRegistries.battleSceneLeafRefs
local battleEffectLeafRefs = PlanRegistries.battleEffectLeafRefs
local COMPLETE_STATIC = PlanRegistries.COMPLETE_STATIC
local FIELD_RUNTIME = PlanRegistries.FIELD_RUNTIME
local easyChatPrerequisiteRefs = PlanRegistries.easyChatPrerequisiteRefs
local martPrerequisiteRefs = PlanRegistries.martPrerequisiteRefs
local BAG_REQUIRED_NAMES = PlanRegistries.BAG_REQUIRED_NAMES
local bagLeafRefs = PlanRegistries.bagLeafRefs
local PC_REQUIRED_NAMES = PlanRegistries.PC_REQUIRED_NAMES
local pcLeafRefs = PlanRegistries.pcLeafRefs
local pcPrerequisiteRefs = PlanRegistries.pcPrerequisiteRefs
local POKEGEAR_REQUIRED_NAMES = PlanRegistries.POKEGEAR_REQUIRED_NAMES
local pokegearLeafRefs = PlanRegistries.pokegearLeafRefs
local martLeafRefs = PlanRegistries.martLeafRefs
local partyLeafRefs = PlanRegistries.partyLeafRefs
local bankLeafRefs = PlanRegistries.bankLeafRefs
local alphInscriptionLeafRefs = PlanRegistries.alphInscriptionLeafRefs
local alphPuzzleLeafRefs = PlanRegistries.alphPuzzleLeafRefs
local berryPotsLeafRefs = PlanRegistries.berryPotsLeafRefs
local bugContestSwapLeafRefs = PlanRegistries.bugContestSwapLeafRefs
local unownReportLeafRefs = PlanRegistries.unownReportLeafRefs
local voltorbFlipLeafRefs = PlanRegistries.voltorbFlipLeafRefs
local safariObjectModelLeafRefs = PlanRegistries.safariObjectModelLeafRefs
local safariAreaCustomizerLeafRefs = PlanRegistries.safariAreaCustomizerLeafRefs
local safariDecorationLeafRefs = PlanRegistries.safariDecorationLeafRefs
local pokewalkerLeafRefs = PlanRegistries.pokewalkerLeafRefs
local bankSpriteRefs = PlanRegistries.bankSpriteRefs
local fieldEntryLeafRefs = PlanRegistries.fieldEntryLeafRefs
local cutInBannerLeafRefs = PlanRegistries.cutInBannerLeafRefs
local moveIconsLeafRefs = PlanRegistries.moveIconsLeafRefs
local apricornLeafRefs = PlanRegistries.apricornLeafRefs
local apricornPrerequisiteRefs = PlanRegistries.apricornPrerequisiteRefs
local partyPrerequisiteRefs = PlanRegistries.partyPrerequisiteRefs

local copy = PlanValidation.copy
local equal = PlanValidation.equal
local isId = PlanValidation.isId
local assertData = PlanValidation.assertData
local validateSourcePlan = PlanValidation.validateSourcePlan
local validateMonLayout = PlanValidation.validateMonLayout
local refKey = PlanValidation.refKey
local parseGlobal = PlanValidation.parseGlobal
local validateSelector = PlanValidation.validateSelector

function ProductionPlan.create(versionId)
  local version = assert(GameVersion.VERSIONS[versionId], "unknown production version")
  return setmetatable({
    version = copy(version),
    adopted = {},
    adoptedResults = {},
    sweepIndex = nil,
    sweep = nil,
  }, Plan)
end

function Plan:profile(luaDigest, assetContract)
  assert(
    type(luaDigest) == "string" and luaDigest:match("^d[0-9a-fA-F]+$") and #luaDigest == 65,
    "Lua digest must be SHA-256 hex with its identity prefix"
  )
  assert(type(assetContract) == "table", "asset contract is required")
  local version = self.version
  local MapSources = require("romdump.src.config.MapSources")
  local MapCatalog = MapSources.catalog
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local MovementCommands = require("romdump.src.catalog.hgss.movement_commands")
  local FieldMessages = require("romdump.src.config.FieldMessages")
  local StdScriptCatalog = require("romdump.src.catalog.hgss.std_script_catalog")
  local ScriptMembers = require("romdump.src.catalog.hgss.script_members")
  local SequenceCatalog = require("romdump.src.catalog.hgss.sndseq").byId
  local AudioSources = require("romdump.src.config.AudioSources")
  local ScriptCache = require("libs.assets.src.ScriptCache")
  local scriptArchive = HgssArchives.resolve("field_scripts", version.id)
  local maps = {}
  local fullMaps = {}
  for record in MapCatalog.all() do
    fullMaps[#fullMaps + 1] = record
    maps[#maps + 1] = {
      id = record.id,
      symbol = record.symbol,
      mapCode = record.mapCode,
      wildEncounterMemberId = record.wildEncounterMemberId,
      areaDataMemberId = record.areaDataMemberId,
      moveModelBank = record.moveModelBank,
      worldMapX = record.worldMapX,
      worldMapY = record.worldMapY,
      matrixMemberId = record.matrixMemberId,
      scriptsMemberId = record.scriptsMemberId,
      scriptHeaderMemberId = record.scriptHeaderMemberId,
      messageMemberId = record.messageMemberId,
      dayMusic = record.dayMusic,
      nightMusic = record.nightMusic,
      eventMemberId = record.eventMemberId,
      mapSection = record.mapSection,
      mapSectionNativeId = record.mapSectionNativeId,
      areaIcon = record.areaIcon,
      momCallIntroParam = record.momCallIntroParam,
      region = record.region,
      weather = record.weather,
      mapType = record.mapType,
      cameraType = record.cameraType,
      followMode = record.followMode,
      battleBackground = record.battleBackground,
      bikeAllowed = record.bikeAllowed,
      runningAllowedUnused = record.runningAllowedUnused,
      escapeRopeAllowed = record.escapeRopeAllowed,
      flyAllowed = record.flyAllowed,
      outgoingCalls = record.outgoingCalls,
      incomingCalls = record.incomingCalls,
      radioSignal = record.radioSignal,
    }
  end
  local sourcePlanMaps = {}
  for _, record in ipairs(maps) do
    sourcePlanMaps[#sourcePlanMaps + 1] = {
      id = record.id,
      symbol = record.symbol,
      mapCode = record.mapCode,
      matrixMemberId = record.matrixMemberId,
      areaDataMemberId = record.areaDataMemberId,
      mapSection = record.mapSection,
      mapSectionNativeId = record.mapSectionNativeId,
      followMode = record.followMode,
      momCallIntroParam = record.momCallIntroParam,
      outgoingCalls = record.outgoingCalls,
      incomingCalls = record.incomingCalls,
    }
  end
  local scriptNames = {}
  for id, name in pairs(StdScriptCatalog.namesById) do
    scriptNames[#scriptNames + 1] = { id = id, value = name }
  end
  table.sort(scriptNames, function(left, right)
    return left.id < right.id
  end)
  local scriptBanks = {}
  for memberId, bankId in pairs(ScriptMembers.banks) do
    scriptBanks[#scriptBanks + 1] = { memberId = memberId, bankId = bankId }
  end
  table.sort(scriptBanks, function(left, right)
    return left.memberId < right.memberId
  end)
  local variableNames = {}
  for name, id in pairs(FieldScriptSymbols.variablesByName) do
    variableNames[#variableNames + 1] = { id = id, value = name }
  end
  table.sort(variableNames, function(left, right)
    return left.id < right.id
  end)
  local Spawns = require("romdump.src.catalog.hgss.spawns")
  local spawnNames = {}
  for id, name in pairs(Spawns.byId) do
    spawnNames[#spawnNames + 1] = { id = id, value = name }
  end
  table.sort(spawnNames, function(left, right)
    return left.id < right.id
  end)
  local sequences = {}
  for sequenceId, symbol in pairs(SequenceCatalog) do
    sequences[#sequences + 1] = { sequenceId = sequenceId, symbol = symbol }
  end
  table.sort(sequences, function(left, right)
    return left.sequenceId < right.sequenceId
  end)
  local function sourceRef(path)
    return { kind = "rom_file", path = path }
  end
  -- The source inventory selects every bank a plan edge can name: the
  -- required field banks plus the pokedex presentation's buildable fixed
  -- text banks, which the retired producer compiled on demand from the
  -- same archive. The message summary still indexes only the required
  -- banks (see the stored list below).
  local requiredBankIds = FieldMessages.requiredBankIds(fullMaps, ScriptMembers.banks)
  self.summaryBankIds = copy(requiredBankIds)
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local selectableBankIds = copy(requiredBankIds)
  local selectableSeen = {}
  for _, bankId in ipairs(selectableBankIds) do
    selectableSeen[bankId] = true
  end
  for _, bankId in ipairs(PokedexSources.messageBankIds()) do
    if not PokedexSources.unbuildableMessageBanks[bankId] and not selectableSeen[bankId] then
      selectableSeen[bankId] = true
      selectableBankIds[#selectableBankIds + 1] = bankId
    end
  end
  table.sort(selectableBankIds)
  local FieldRecipes = require("romdump.src.build.recipes.Field")
  local MonRecipes = require("romdump.src.build.recipes.Mons")
  local ItemRecipes = require("romdump.src.build.recipes.Items")
  local BattleRecipes = require("romdump.src.build.recipes.Battle")
  local MenuRecipes = require("romdump.src.build.recipes.Menus")
  local families = {
    {
      name = "source-plan",
      operation = "hgss.source_plan",
      sources = {
        mapMatrices = sourceRef(HgssArchives.resolve("map_matrices", version.id).path),
        scripts = sourceRef(HgssArchives.resolve("field_scripts", version.id).path),
        sound = sourceRef(AudioSources.sdatPath),
      },
      parameters = {
        mapCatalog = sourcePlanMaps,
        messageBankIds = selectableBankIds,
        mapDataIds = copy(MapSources.supportedMapIds()),
        stdScriptCatalog = { names = scriptNames, groups = copy(StdScriptCatalog.groups) },
        scriptMemberBanks = scriptBanks,
        sequenceSymbols = sequences,
        scriptConfig = {
          cacheFormat = ScriptCache.FORMAT,
          indexSchema = ScriptCache.INDEX_SCHEMA,
          memberSchema = ScriptCache.MEMBER_SCHEMA,
          commandCatalog = ScriptCommands.version,
          stdCatalog = StdScriptCatalog.version,
          memberBanks = ScriptMembers.version,
          archiveSymbol = scriptArchive.symbol,
          archiveAlias = scriptArchive.alias,
          archiveNarcId = scriptArchive.narcId,
        },
      },
      outputs = {},
      size = "normal",
    },
  }
  for _, family in ipairs(FieldRecipes.families(version, maps)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(MonRecipes.families(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(ItemRecipes.families(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(BattleRecipes.families(version)) do
    families[#families + 1] = family
  end
  for _, family in ipairs(MenuRecipes.families(version)) do
    families[#families + 1] = family
  end
  local StartupRecipes = require("romdump.src.build.recipes.Startup")
  for _, family in ipairs(StartupRecipes.families(version)) do
    families[#families + 1] = family
  end
  families[#families + 1] = {
    name = "script-member",
    operation = "hgss.script_member",
    sources = { scripts = sourceRef(scriptArchive.path) },
    parameters = {
      commandCatalog = (function()
        local records = {}
        for opcode, entry in pairs(ScriptCommands.byOpcode) do
          local value = { name = entry.name, widths = copy(entry.widths or {}) }
          if entry.classification ~= nil then
            value.classification = entry.classification
          end
          if entry.variants ~= nil then
            value.variants = copy(entry.variants)
          end
          if entry.feature ~= nil then
            value.feature = entry.feature
          end
          if entry.disposition ~= nil then
            value.disposition = entry.disposition
          end
          if entry.deferredReason ~= nil then
            value.deferredReason = entry.deferredReason
          end
          if entry.deferredNote ~= nil then
            value.deferredNote = entry.deferredNote
          end
          records[#records + 1] = { id = opcode, value = value }
        end
        table.sort(records, function(left, right)
          return left.id < right.id
        end)
        return records
      end)(),
      movementCatalog = (function()
        local records = {}
        for code, entry in pairs(MovementCommands.byCode) do
          records[#records + 1] = { id = code, value = { name = entry.name, args = entry.args } }
        end
        table.sort(records, function(left, right)
          return left.id < right.id
        end)
        return records
      end)(),
      productionNeeds = copy(ScriptSchema.productionNeeds()),
      stdScriptNames = copy(scriptNames),
      variableNames = variableNames,
      spawnNames = spawnNames,
      badgeKeys = copy(FieldMoveSources.BADGE_KEYS),
      ribbonFields = (function()
        local records = {}
        for _, ribbon in ipairs(SummarySources.ribbons) do
          records[#records + 1] = { bitGroup = ribbon.bitGroup, bit = ribbon.bit }
        end
        return records
      end)(),
      eventKeys = {
        { variable = "VAR_UNK_4043", magic = 0x06F2 },
        { variable = "VAR_UNK_4044", magic = 0xAD7C },
      },
      memberBanks = copy(scriptBanks),
    },
    outputs = {
      bundle = { kind = "key", directory = ScriptCache.generationsDir() .. "/", suffix = ".lua" },
    },
    size = "heavy",
  }
  families[#families + 1] = {
    name = "script-summary",
    operation = "hgss.script_summary",
    sources = {},
    parameters = {},
    outputs = {
      index = { kind = "file", path = ScriptCache.activeIndexPath() },
      coverage = { kind = "file", path = ScriptCache.coverageReportPath() },
    },
    size = "heavy",
  }
  return {
    versionId = version.id,
    romSha1 = version.sha1,
    luaDigest = luaDigest,
    assetContract = copy(assetContract),
    families = families,
  }
end

function Plan:adopt(kind, metadata)
  assert(kind == "source-plan" or kind == "mon-layout", "unsupported production inventory " .. tostring(kind))
  assert(type(metadata) == "table", "production inventory must be a table")
  if kind == "source-plan" then
    validateSourcePlan(metadata)
  else
    validateMonLayout(metadata)
  end
  local snapshot = copy(metadata)
  local current = self.adopted[kind]
  assert(current == nil or equal(current, snapshot), "conflicting " .. kind .. " inventory")
  if current == nil then
    self.adopted[kind] = snapshot
  end
  return true
end

function Plan:adoptResult(jobRef, metadata)
  assert(
    type(jobRef) == "table" and type(jobRef.family) == "string" and type(jobRef.selector) == "table",
    "adopted result requires a job reference"
  )
  local ref = self:reference(jobRef.family, jobRef.selector)
  assert(type(metadata) == "table", "adopted result must be a table")
  assertData(metadata)
  local snapshot = copy(metadata)
  local key = refKey(ref)
  local current = self.adoptedResults[key]
  if type(current) == "table" and current.committed == true then
    current = nil
  end
  if type(current) == "table" and current.prunedHash ~= nil then
    local Hashing = require("romdump.src.build.Hashing")
    assert(current.prunedHash == Hashing.hashLua(snapshot), "conflicting typed result for " .. key)
    return true
  end
  assert(current == nil or equal(current, snapshot), "conflicting typed result for " .. key)
  if current == nil then
    self.adoptedResults[key] = snapshot
  end
  return true
end

function Plan:adoptedResult(jobRef)
  assert(
    type(jobRef) == "table" and type(jobRef.family) == "string" and type(jobRef.selector) == "table",
    "adopted result requires a job reference"
  )
  local current = self.adoptedResults[refKey(self:reference(jobRef.family, jobRef.selector))]
  if current == nil then
    return nil
  end
  if type(current) == "table" and current.committed == true then
    -- Committed presence marker (bundle/monostate fact without a
    -- metadata projection): gates read presence only; there is no
    -- payload to fetch or copy.
    return {}
  end
  if type(current) == "table" and current.prunedHash ~= nil and self._payloadFetcher ~= nil then
    -- Fetch-at-finalize: payloads prune to hash markers at adoption and
    -- materialize once, on demand, for the finalize builder that reads
    -- them. The committed store never changes a result, so the fetched
    -- payload needs no second hash; adoptResult rejects conflicts.
    local payload = self._payloadFetcher(jobRef)
    assert(payload ~= nil, "adopted result payload is unavailable for " .. jobRef.family)
    return copy(payload)
  end
  return copy(current)
end

-- Presence-only check for coordinator polls: a pruned hash marker (or a
-- retained payload) proves adoption without fetching, copying, or
-- hashing the payload again.
---@param jobRef table<string, unknown>
---@return boolean present
function Plan:hasAdoptedResult(jobRef)
  return self.adoptedResults[refKey(self:reference(jobRef.family, jobRef.selector))] ~= nil
end

-- Record committed presence for a fact whose result carries no Lua
-- metadata projection (bundle definitions and monostate leaves):
-- presence gates read the marker, and no payload exists to fetch.
---@param jobRef table<string, unknown>
---@return boolean recorded
function Plan:adoptCommitted(jobRef)
  local key = refKey(self:reference(jobRef.family, jobRef.selector))
  if self.adoptedResults[key] ~= nil then
    return false
  end
  self.adoptedResults[key] = { committed = true }
  return true
end

---@param jobRef table<string, unknown>
---@return boolean committed
function Plan:hasCommittedResult(jobRef)
  local current = self.adoptedResults[refKey(self:reference(jobRef.family, jobRef.selector))]
  return type(current) == "table" and current.committed == true
end

-- Adopted payloads prune to hash markers at adoption: presence gates
-- read the marker, and finalize builders fetch the payload once via
-- _payloadFetcher (injected by the session owner) instead of the plan
-- retaining every job result for the whole preparation.
---@param jobRef table<string, unknown>
---@return boolean pruned
function Plan:pruneAdoptedResult(jobRef)
  local key = refKey(self:reference(jobRef.family, jobRef.selector))
  local current = self.adoptedResults[key]
  if current ~= nil and current.committed == true then
    return false
  end
  if current ~= nil and current.prunedHash == nil then
    local Hashing = require("romdump.src.build.Hashing")
    self.adoptedResults[key] = { prunedHash = Hashing.hashLua(current) }
    return true
  end
  return false
end

-- Drop this settled root's finalize-consumer claim on each dependency;
-- a leaf payload prunes only when its last consumer finalize submitted.
-- Finalize tables memoize per ref only until their job submits; after
-- submission the native owner holds the payload and re-expansions fetch
-- leaf results on demand again.
---@param jobRef table<string, unknown>
function Plan:dropFinalizeCache(jobRef)
  if self._finalizeCache ~= nil then
    self._finalizeCache[refKey(jobRef)] = nil
  end
end

---@param rootRef table<string, unknown>
---@param dependencies table<string, unknown>[]
function Plan:releaseFinalizeConsumers(rootRef, dependencies)
  -- Consumers register incrementally when a finalize job is built (see
  -- request()); there is no up-front bundle census. A leaf whose last
  -- registered consumer releases prunes to its hash marker, and any
  -- later finalize re-fetches the payload from the native store, so an
  -- unregistered future consumer stays correct.
  if self._finalizeConsumers == nil then
    return
  end
  local rootKey = refKey(rootRef)
  for _, dependency in ipairs(dependencies or {}) do
    local depKey = refKey(dependency)
    local consumers = self._finalizeConsumers[depKey]
    if consumers ~= nil then
      consumers[rootKey] = nil
      if next(consumers) == nil then
        self._finalizeConsumers[depKey] = nil
        self:pruneAdoptedResult(dependency)
      end
    end
  end
end

-- Opening-scene leaf refs ride a method so request() gains no new
-- upvalue (it sits at the Lua function upvalue limit).
function Plan:openingSceneLeafRefs(selector)
  return openingSceneLeafRefs(self, selector)
end

-- Battle-scene leaf refs ride a method like opening scenes.
function Plan:battleSceneLeafRefs(selector)
  return battleSceneLeafRefs(self, selector)
end

-- Battle-effect leaf refs ride a method like opening scenes.
function Plan:battleEffectLeafRefs(selector)
  return battleEffectLeafRefs(self, selector)
end

-- Battle-global leaf refs ride a method like opening scenes.
function Plan:battleGlobalLeafRefs()
  return battleGlobalLeafRefs(self)
end

-- Alph-inscription leaf refs when any required leaf is unadopted.
function Plan:alphInscriptionMissingRefs()
  for _, name in ipairs(ALPH_INSCRIPTION_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      return alphInscriptionLeafRefs(self)
    end
  end
  return nil
end

function Plan:alphInscriptionLeafRefs()
  return alphInscriptionLeafRefs(self)
end

function Plan:alphPuzzleMissingRefs()
  for _, name in ipairs(ALPH_PUZZLE_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      return alphPuzzleLeafRefs(self)
    end
  end
  return nil
end

function Plan:alphPuzzleLeafRefs()
  return alphPuzzleLeafRefs(self)
end

function Plan:berryPotsMissingRefs()
  for _, name in ipairs(BERRY_POTS_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      return berryPotsLeafRefs(self)
    end
  end
  return nil
end

function Plan:berryPotsLeafRefs()
  return berryPotsLeafRefs(self)
end

function Plan:pokewalkerMissingRefs()
  local missing = {}
  for _, name in ipairs(POKEWALKER_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      missing[#missing + 1] = self:reference(name)
    end
  end
  local Menus = require("romdump.src.build.recipes.Menus")
  for _, combo in ipairs(Menus.pokewalkerFingerprintSelections()) do
    local ref = self:reference("pokewalker.icon-fingerprint", { naix = combo.naix, palette = combo.palette })
    if not self:hasAdoptedResult(ref) then
      missing[#missing + 1] = ref
    end
  end
  if #missing > 0 then
    return missing
  end
  return nil
end

function Plan:pokewalkerLeafRefs()
  return pokewalkerLeafRefs(self)
end

function Plan:safariObjectModelMissingRefs()
  for _, name in ipairs(SAFARI_OBJECT_MODEL_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      return safariObjectModelLeafRefs(self)
    end
  end
  return nil
end

function Plan:safariObjectModelLeafRefs()
  return safariObjectModelLeafRefs(self)
end

function Plan:safariAreaCustomizerMissingRefs()
  for _, name in ipairs(SAFARI_AREA_CUSTOMIZER_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      return safariAreaCustomizerLeafRefs(self)
    end
  end
  return nil
end

function Plan:safariAreaCustomizerLeafRefs()
  return safariAreaCustomizerLeafRefs(self)
end

function Plan:safariDecorationMissingRefs()
  for _, name in ipairs(SAFARI_DECORATION_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      return safariDecorationLeafRefs(self)
    end
  end
  return nil
end

function Plan:safariDecorationLeafRefs()
  return safariDecorationLeafRefs(self)
end

function Plan:bugContestSwapMissingRefs()
  for _, name in ipairs(BUG_CONTEST_SWAP_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      return bugContestSwapLeafRefs(self)
    end
  end
  return nil
end

function Plan:bugContestSwapLeafRefs()
  return bugContestSwapLeafRefs(self)
end

function Plan:unownReportMissingRefs()
  for _, name in ipairs(UNOWN_REPORT_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      return unownReportLeafRefs(self)
    end
  end
  return nil
end

function Plan:unownReportLeafRefs()
  return unownReportLeafRefs(self)
end

function Plan:voltorbFlipMissingRefs()
  for _, name in ipairs(VOLTORB_FLIP_REQUIRED_NAMES) do
    if not self:hasAdoptedResult(self:reference(name)) then
      return voltorbFlipLeafRefs(self)
    end
  end
  return nil
end

function Plan:voltorbFlipLeafRefs()
  return voltorbFlipLeafRefs(self)
end

function Plan:voltorbFlipFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(VOLTORB_FLIP_REQUIRED_NAMES) do
    results[name] =
      assert(self:adoptedResult(self:reference(name)), "voltorb-flip leaf result is not adopted: " .. name)
  end
  return Menus.buildVoltorbFlipFinalize(results, self.version.sha1, self.version.id)
end

function Plan:unownReportFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(UNOWN_REPORT_REQUIRED_NAMES) do
    results[name] =
      assert(self:adoptedResult(self:reference(name)), "unown-report leaf result is not adopted: " .. name)
  end
  return Menus.buildUnownReportFinalize(results, self.version.sha1)
end

function Plan:pokewalkerFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(POKEWALKER_REQUIRED_NAMES) do
    results[name] = assert(self:adoptedResult(self:reference(name)), "pokewalker leaf result is not adopted: " .. name)
  end
  local fingerprints = {}
  for _, combo in ipairs(Menus.pokewalkerFingerprintSelections()) do
    local ref = self:reference("pokewalker.icon-fingerprint", { naix = combo.naix, palette = combo.palette })
    local visual = assert(self:adoptedResult(ref), "pokewalker icon fingerprint is not adopted")
    fingerprints[combo.naix .. ":" .. combo.palette] = visual.framePixels
  end
  return Menus.buildPokewalkerFinalize(results, self.version.sha1, self.version.id, fingerprints)
end

function Plan:safariObjectModelsFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(SAFARI_OBJECT_MODEL_REQUIRED_NAMES) do
    results[name] =
      assert(self:adoptedResult(self:reference(name)), "safari-object-model leaf result is not adopted: " .. name)
  end
  return Menus.buildSafariObjectModelsFinalize(results, self.version.sha1)
end

function Plan:safariAreaCustomizerFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(SAFARI_AREA_CUSTOMIZER_REQUIRED_NAMES) do
    results[name] =
      assert(self:adoptedResult(self:reference(name)), "safari-area-customizer leaf result is not adopted: " .. name)
  end
  assert(self._bytesFetcher ~= nil, "safari-area-customizer finalize needs the session byte reader")
  local mainBytes = self._bytesFetcher(assert(results["safari-area-customizer.screen-main"].path))
  return Menus.buildSafariAreaCustomizerFinalize(results, self.version.sha1, mainBytes)
end

function Plan:safariDecorationFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(SAFARI_DECORATION_REQUIRED_NAMES) do
    results[name] =
      assert(self:adoptedResult(self:reference(name)), "safari-decoration leaf result is not adopted: " .. name)
  end
  return Menus.buildSafariDecorationFinalize(results, self.version.sha1)
end

function Plan:bugContestSwapFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(BUG_CONTEST_SWAP_REQUIRED_NAMES) do
    results[name] =
      assert(self:adoptedResult(self:reference(name)), "bug-contest-swap leaf result is not adopted: " .. name)
  end
  return Menus.buildBugContestSwapFinalize(results, self.version.sha1, self.version.id)
end

function Plan:berryPotsFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(BERRY_POTS_REQUIRED_NAMES) do
    results[name] = assert(self:adoptedResult(self:reference(name)), "berry-pots leaf result is not adopted: " .. name)
  end
  return Menus.buildBerryPotsFinalize(results, self.version.sha1, self.version.id)
end

function Plan:alphPuzzleFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(ALPH_PUZZLE_REQUIRED_NAMES) do
    results[name] = assert(self:adoptedResult(self:reference(name)), "alph-puzzle leaf result is not adopted: " .. name)
  end
  return Menus.buildAlphPuzzleFinalize(results, self.version.sha1)
end

function Plan:alphInscriptionFinalize()
  local Menus = require("romdump.src.build.recipes.Menus")
  local results = {}
  for _, name in ipairs(ALPH_INSCRIPTION_REQUIRED_NAMES) do
    results[name] =
      assert(self:adoptedResult(self:reference(name)), "alph-inscription leaf result is not adopted: " .. name)
  end
  return Menus.buildAlphInscriptionFinalize(results, self.version.sha1)
end

-- Forced-rebuild omit refs for one root: root plus own leaves.
function Plan:forcedRebuildRefs(ref)
  return PlanRegistries.forcedRebuildRefs(self, ref)
end

function Plan:reference(kind, selector)
  assert(FAMILIES[kind], "unknown production family " .. tostring(kind))
  assert(selector == nil or type(selector) == "table", "family selector must be a table")
  local result = { family = kind, selector = copy(selector or {}) }
  validateSelector(kind, result.selector)
  return result
end

function Plan:request(kind, selector)
  local root = self:reference(kind, selector)
  if
    (
      kind == "map"
      or kind == "field-cell"
      or kind == "script-member"
      or kind == "message-bank"
      or kind == "message-summary"
      or kind == "script-summary"
      or kind == "audio-bank"
      or kind == "audio-catalog"
      or kind == "audio-summary"
      or kind == "apricorn-box"
      or kind == "pc"
      or kind == "mart"
      or kind == "party"
      or kind == "easy-chat"
    ) and self.adopted["source-plan"] == nil
  then
    return nil, { self:reference("source-plan") }
  end
  if
    (
      kind == "mon-icon-page"
      or kind == "mon-portrait-page"
      or kind == "mon-summary"
      or kind == "mon-icon-page.pack"
      or kind == "mon-portrait-page.pack"
    ) and self.adopted["mon-layout"] == nil
  then
    return nil, { self:reference("mon-layout") }
  end
  if kind == "mon-icon-page" or kind == "mon-portrait-page" then
    -- Two-phase root: the pack leaf must commit (and its result be
    -- adopted) before the emit.bundle marker finalizer is admitted.
    local packRef = self:reference(kind .. ".pack", { pageId = selector.pageId })
    if not self:hasAdoptedResult(packRef) then
      return nil, { packRef }
    end
  end
  if kind == "summary" and self.adopted["mon-layout"] == nil then
    return nil, { self:reference("mon-layout") }
  end
  if kind == "summary" then
    local missing = false
    for _, name in ipairs(SUMMARY_LEAF_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, summaryLeafRefs(self)
    end
    if not self:hasAdoptedResult(self:reference("mon-catalog")) then
      return nil, { self:reference("mon-catalog") }
    end
  end
  if kind == "mon-summary" and not self:hasAdoptedResult(self:reference("mon-catalog")) then
    -- Two-phase root: page roots and the catalog fact (for its digest)
    -- must commit before the emit.bundle finalizer is admitted.
    local prerequisites = {}
    for _, pageId in ipairs(self.adopted["mon-layout"].iconPageIds) do
      prerequisites[#prerequisites + 1] = self:reference("mon-icon-page", { pageId = pageId })
    end
    for _, pageId in ipairs(self.adopted["mon-layout"].portraitPageIds) do
      prerequisites[#prerequisites + 1] = self:reference("mon-portrait-page", { pageId = pageId })
    end
    prerequisites[#prerequisites + 1] = self:reference("mon-catalog")
    prerequisites[#prerequisites + 1] = self:reference("mon-layout")
    prerequisites[#prerequisites + 1] = self:reference("source-plan")
    return nil, prerequisites
  end
  if kind == "mart" then
    local missing = false
    for _, name in ipairs(MART_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      local prerequisites = martLeafRefs(self)
      for _, ref in ipairs(martPrerequisiteRefs(self)) do
        prerequisites[#prerequisites + 1] = ref
      end
      return nil, prerequisites
    end
  end
  if kind == "field-entry" then
    local missing = false
    for _, name in ipairs(FIELD_ENTRY_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, fieldEntryLeafRefs(self)
    end
  end
  if kind == "field-move-cut-in-banner" then
    local missing = false
    for _, name in ipairs(CUT_IN_BANNER_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, cutInBannerLeafRefs(self)
    end
  end
  if kind == "field-font" then
    local missing = false
    for _, name in ipairs(FIELD_FONT_LEAF_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, fieldFontLeafRefs(self)
    end
  end
  if kind == "field-effects" then
    local missing = false
    for _, name in ipairs(fieldEffectsLeafNamesFor(self.version.id)) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, fieldEffectsLeafRefs(self)
    end
  end
  if kind == "field-ui" then
    local missing = false
    for _, name in ipairs(FIELD_UI_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(fieldUiRequiredRef(self, name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, fieldUiLeafRefs(self)
    end
  end
  if kind == "move-icons" then
    local missing = false
    for _, name in ipairs(MOVE_ICON_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, moveIconsLeafRefs(self)
    end
  end
  if kind == "bank" then
    local missing = false
    for _, name in ipairs(BANK_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, bankLeafRefs(self)
    end
  end
  if kind == "alph-inscription" then
    local missingRefs = self:alphInscriptionMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "alph-puzzle" then
    local missingRefs = self:alphPuzzleMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "berry-pots" then
    local missingRefs = self:berryPotsMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "bug-contest-swap" then
    local missingRefs = self:bugContestSwapMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "unown-report" then
    local missingRefs = self:unownReportMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "pokewalker" then
    local missingRefs = self:pokewalkerMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "safari-object-models" then
    local missingRefs = self:safariObjectModelMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "safari-area-customizer" then
    local missingRefs = self:safariAreaCustomizerMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "safari-decoration" then
    local missingRefs = self:safariDecorationMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "voltorb-flip" then
    local missingRefs = self:voltorbFlipMissingRefs()
    if missingRefs ~= nil then
      return nil, missingRefs
    end
  end
  if kind == "apricorn-box" then
    local missing = false
    for _, name in ipairs(APRICORN_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      local prerequisites = apricornLeafRefs(self)
      for _, ref in ipairs(apricornPrerequisiteRefs(self)) do
        prerequisites[#prerequisites + 1] = ref
      end
      return nil, prerequisites
    end
  end
  if kind == "party" then
    local missing = false
    for _, name in ipairs(PARTY_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      local prerequisites = partyLeafRefs(self)
      for _, ref in ipairs(partyPrerequisiteRefs(self)) do
        prerequisites[#prerequisites + 1] = ref
      end
      return nil, prerequisites
    end
  end
  if kind == "pc" then
    local missing = false
    for _, name in ipairs(PC_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      local prerequisites = pcLeafRefs(self)
      for _, ref in ipairs(pcPrerequisiteRefs(self)) do
        prerequisites[#prerequisites + 1] = ref
      end
      return nil, prerequisites
    end
  end
  if kind == "easy-chat" then
    local missing = false
    for _, name in ipairs(EASY_CHAT_LEAF_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      local prerequisites = easyChatLeafRefs(self)
      for _, ref in ipairs(easyChatPrerequisiteRefs(self)) do
        prerequisites[#prerequisites + 1] = ref
      end
      return nil, prerequisites
    end
  end
  if kind == "pokedex" then
    local missing = not self:hasAdoptedResult(self:reference("pokedex-data"))
    if not missing then
      for _, ref in ipairs(pokedexLeafRefs(self)) do
        if not self:hasAdoptedResult(ref) then
          missing = true
          break
        end
      end
    end
    if missing then
      local prerequisites = pokedexLeafRefs(self)
      for _, ref in ipairs(pokedexPrerequisiteRefs(self)) do
        prerequisites[#prerequisites + 1] = ref
      end
      return nil, prerequisites
    end
  end
  if kind == "pokegear" then
    local missingRefs = {}
    for _, name in ipairs(POKEGEAR_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missingRefs[#missingRefs + 1] = self:reference(name)
      end
    end
    local PokegearSources = require("romdump.src.config.PokegearSources")
    if PokegearSources.radioAudio ~= nil then
      local binding, bindingErr = PokegearSources.radioAudioRecords(self.version.id)
      assert(binding ~= nil, "pokegear radio audio binding is unavailable: " .. tostring(bindingErr))
      local sourcePlan = self.adopted["source-plan"]
      if sourcePlan == nil then
        missingRefs[#missingRefs + 1] = self:reference("source-plan")
      else
        local bankBySymbol = {}
        for _, sequence in ipairs(sourcePlan.audioSequences or {}) do
          if sequence.symbol ~= nil then
            bankBySymbol[sequence.symbol] = sequence.bankId
          end
        end
        local bankSeen, bankIds = {}, {}
        for _, role in ipairs(PokegearSources.radioAudioRoles) do
          local canonical = binding[role]
          local bankId = assert(
            bankBySymbol[canonical],
            "pokegear radio role " .. role .. " references unknown audio sequence " .. tostring(canonical)
          )
          if not bankSeen[bankId] then
            bankSeen[bankId] = true
            bankIds[#bankIds + 1] = bankId
          end
        end
        table.sort(bankIds)
        for _, bankId in ipairs(bankIds) do
          local ref = self:reference("audio-bank", { bankId = bankId })
          if not self:hasAdoptedResult(ref) then
            missingRefs[#missingRefs + 1] = ref
          end
        end
      end
    end
    if #missingRefs > 0 then
      return nil, missingRefs
    end
  end
  if kind == "bag" then
    local missing = false
    for _, name in ipairs(BAG_REQUIRED_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, bagLeafRefs(self)
    end
  end
  if kind == "pokemon-care" then
    local missing = false
    for _, name in ipairs(careLeafNamesFor(self.version.id)) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, careLeafRefs(self)
    end
  end
  if kind == "follower-interactions" then
    -- Two-phase root: the catalog leaf must commit (and its result be
    -- adopted) before the emit.bundle finalizer is admitted. No
    -- source-plan gate, matching the retired baseline job.
    if not self:hasAdoptedResult(self:reference(FOLLOWER_INTERACTIONS_LEAF_NAME)) then
      return nil, { self:reference(FOLLOWER_INTERACTIONS_LEAF_NAME) }
    end
  end
  if kind == "actors" then
    -- Two-phase root: the visuals leaf must commit (and its result be
    -- adopted) before the emit.bundle finalizer is admitted. No
    -- source-plan gate, matching the retired baseline job.
    if not self:hasAdoptedResult(self:reference(ACTORS_LEAF_NAME)) then
      return nil, { self:reference(ACTORS_LEAF_NAME) }
    end
  end
  if kind == "new-game-init" then
    -- Two-phase root: the standard-init source leaf must commit (and
    -- its fact be adopted) before the emit.bundle finalizer is admitted.
    -- No source-plan gate, matching the retired baseline job.
    if not self:hasAdoptedResult(self:reference(NEW_GAME_INIT_LEAF_NAME)) then
      return nil, { self:reference(NEW_GAME_INIT_LEAF_NAME) }
    end
  end
  if kind == "startup-loader" then
    -- Two-phase root: the visuals leaf must commit (and its result be
    -- adopted) before the emit.bundle finalizer is admitted. No
    -- source-plan gate, matching the retired baseline job.
    if not self:hasAdoptedResult(self:reference(STARTUP_LOADER_LEAF_NAME)) then
      return nil, { self:reference(STARTUP_LOADER_LEAF_NAME) }
    end
  end
  if kind == "intro" then
    -- Two-phase root: every intro leaf must commit (and its result be
    -- adopted) before the emit.bundle finalizer is admitted. No
    -- source-plan gate, matching the retired baseline job.
    local missing = false
    for _, name in ipairs(INTRO_LEAF_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, introLeafRefs(self)
    end
  end
  if kind == "ending" then
    -- Two-phase root: every ending leaf must commit (and its result be
    -- adopted) before the emit.bundle finalizer is admitted. The
    -- message-bank list is a frozen fact in the provenance/marker, not
    -- an adopted-result gate, and there is no source-plan gate,
    -- matching the retired baseline job.
    local missing = false
    for _, name in ipairs(ENDING_LEAF_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, endingLeafRefs(self)
    end
  end
  if kind == "starter-choice" then
    -- Two-phase root: every starter-choice leaf must commit (and its
    -- result be adopted) before the emit.bundle finalizer is admitted.
    -- No source-plan gate, matching the retired baseline job.
    local missing = false
    for _, name in ipairs(STARTER_CHOICE_LEAF_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, starterChoiceLeafRefs(self)
    end
  end
  if kind == "startup-title" then
    -- Two-phase root: every startup-title leaf must commit (and its
    -- result be adopted) before the emit.bundle finalizer is admitted.
    -- No source-plan gate and no field-font job edge (the font is a
    -- milestone sibling only), matching the retired baseline job.
    local missing = false
    for _, name in ipairs(STARTUP_TITLE_LEAF_NAMES) do
      if not self:hasAdoptedResult(self:reference(name)) then
        missing = true
        break
      end
    end
    if missing then
      return nil, startupTitleLeafRefs(self)
    end
  end
  if kind == "opening-scene" then
    -- Two-phase root: every leaf of the selected scene must commit
    -- (and its result be adopted) before the emit.bundle finalizer
    -- is admitted. No source-plan gate, matching the retired
    -- baseline job (scenes decode straight from the dump).
    local refs = self:openingSceneLeafRefs(selector)
    for _, ref in ipairs(refs) do
      if not self:hasAdoptedResult(ref) then
        return nil, refs
      end
    end
  end
  if kind == "battle-trainer-picture" then
    local framesRef, paletteRef = trainerPictureLeafRefs(self, selector)
    if not self:hasAdoptedResult(framesRef) or not self:hasAdoptedResult(paletteRef) then
      return nil, { framesRef, paletteRef }
    end
  end
  if kind == "battle-ball" then
    local refs = ballLeafRefs(self, selector)
    for _, ref in ipairs(refs) do
      if not self:hasAdoptedResult(ref) then
        return nil, refs
      end
    end
  end
  if kind == "battle-effect" then
    local refs = self:battleEffectLeafRefs(selector)
    if not self:hasAdoptedResult(refs[2]) or not self:hasAdoptedResult(refs[1]) then
      return nil, refs
    end
  end
  if kind == "battle-scene" then
    -- The global prerequisite carries no result projection (monostate);
    -- its ordering rides the finalizer job dependencies. The scene leaf
    -- and the adopted global presentation gate admission here: expanding
    -- this root builds the global finalizer, which reads every adopted
    -- leaf result, so the presentation result must exist first.
    local refs = self:battleSceneLeafRefs(selector)
    if not self:hasAdoptedResult(refs[2]) or not self:hasAdoptedResult(refs[1]) then
      return nil, refs
    end
  end
  if kind == "battle-evolution" then
    local refs = evolutionLeafRefs(self)
    for _, ref in ipairs(refs) do
      if not self:hasAdoptedResult(ref) then
        return nil, refs
      end
    end
  end
  if kind == "battle-presentation" then
    -- Two-phase root: every grouped leaf must commit (and its result
    -- be adopted) before the emit.bundle finalizer is admitted. The
    -- wild-cell-orders leaf is monostate (its payload is config), so
    -- only its commitment rides the finalizer dependencies. No
    -- audio-bank prerequisite: finalizer deps are the leaves only.
    local refs = self:battleGlobalLeafRefs()
    for _, ref in ipairs(refs) do
      if ref.family ~= "battle-global.wild-cell-orders" and not self:hasAdoptedResult(ref) then
        return nil, refs
      end
    end
  end
  local source = self.adopted["source-plan"]
  local jobs, states = {}, {}
  local requestedKey = refKey(root)
  local function dependencies(ref)
    local refKind, selection = ref.family, ref.selector
    local children = {}
    if refKind == "source-plan" then
      return children
    end
    if refKind == "mon-layout" then
      return { self:reference("mon-catalog") }
    end
    if refKind == "map-data" then
      local universe
      if self.adopted["source-plan"] ~= nil then
        universe = self.adopted["source-plan"].mapIds
      else
        universe = require("romdump.src.config.MapSources").supportedMapIds()
      end
      local found = false
      for _, mapId in ipairs(universe) do
        if mapId == selection.mapId then
          found = true
        end
      end
      assert(found, "unknown map-data selector")
      return {}
    end
    if refKind == "field-cell" then
      assert(source ~= nil, "field-cell source inventory is not adopted")
      local found = false
      for _, cell in ipairs(source.cells) do
        if cell.matrixMemberId == selection.matrixMemberId and cell.index == selection.index then
          found = true
        end
      end
      if not found then
        -- Scene-topology neighbors may be matrix cells outside the flat
        -- supported-cell list; they are still valid field-cell selectors
        -- via the adopted cell index. Safari alternate descriptors
        -- reserve indices past the canonical cells on the safari
        -- matrix and are equally valid selectors.
        for _, matrix in ipairs(source.cellIndex or {}) do
          if matrix.matrixMemberId == selection.matrixMemberId then
            for _, cell in ipairs(matrix.cells) do
              if cell.index == selection.index then
                found = true
              end
            end
            for _, cell in ipairs(matrix.safariVariants or {}) do
              if cell.index == selection.index then
                found = true
              end
            end
          end
        end
      end
      assert(found, "unknown field-cell selector")
      return { self:reference("source-plan"), self:reference("field-cell-index") }
    end
    if refKind == "field-cell-index" or refKind == "world-catalog" then
      return { self:reference("source-plan") }
    end
    if refKind == "map" then
      assert(source ~= nil, "map source inventory is not adopted")
      local found = false
      for _, mapId in ipairs(source.mapIds) do
        if mapId == selection.mapId then
          found = true
        end
      end
      assert(found, "unknown map selector")
      children = { self:reference("source-plan"), self:reference("world-catalog"), self:reference("field-cell-index") }
      local enrolled = {}
      local function enrollCell(cell)
        local key = tostring(cell.matrixMemberId) .. ":" .. tostring(cell.index)
        if not enrolled[key] then
          enrolled[key] = true
          children[#children + 1] = self:reference("field-cell", cell)
        end
      end
      for _, group in ipairs(source.mapCells) do
        if group.mapId == selection.mapId then
          for _, cell in ipairs(group.cells) do
            enrollCell(cell)
          end
        end
      end
      -- Scene topology also reads the eight neighboring cells around the
      -- map's central cell in its matrix; those belong to adjacent maps,
      -- so enroll them explicitly (mirrors the native topology choice).
      local matrix
      for _, group in ipairs(source.mapCells) do
        if group.mapId == selection.mapId and group.cells[1] ~= nil then
          for _, candidate in ipairs(source.cellIndex or {}) do
            if candidate.matrixMemberId == group.cells[1].matrixMemberId then
              matrix = candidate
            end
          end
        end
      end
      if matrix ~= nil then
        local matching = {}
        for _, cell in ipairs(matrix.cells) do
          if cell.mapHeaderId == selection.mapId then
            matching[#matching + 1] = cell
          end
        end
        if #matching > 0 then
          local centerX, centerZ = 0, 0
          for _, cell in ipairs(matching) do
            centerX = centerX + cell.x
            centerZ = centerZ + cell.z
          end
          centerX = centerX / #matching
          centerZ = centerZ / #matching
          local central, best = nil, nil
          for _, cell in ipairs(matching) do
            local dx, dz = cell.x - centerX, cell.z - centerZ
            local distance = dx * dx + dz * dz
            if best == nil or distance < best then
              best = distance
              central = cell
            end
          end
          local centerCell = assert(central, "a non-empty cell match always centers on a cell")
          for dz = -1, 1 do
            for dx = -1, 1 do
              if dx ~= 0 or dz ~= 0 then
                local nx, nz = centerCell.x + dx, centerCell.z + dz
                for _, cell in ipairs(matrix.cells) do
                  ---@cast cell table<string, unknown>
                  if cell.x == nx and cell.z == nz then
                    enrollCell({ matrixMemberId = matrix.matrixMemberId, index = cell.index })
                  end
                end
              end
            end
          end
        end
      end
      return children
    end
    if refKind == "message-bank" then
      assert(source ~= nil, "message-bank source inventory is not adopted")
      local found = false
      for _, id in ipairs(source.messageBankIds) do
        if id == selection.bankId then
          found = true
        end
      end
      assert(found, "unknown message-bank selector")
      return { self:reference("source-plan") }
    end
    if refKind == "message-summary" then
      assert(source ~= nil, "message-summary source inventory is not adopted")
      children[1] = self:reference("source-plan")
      for _, id in ipairs(self.summaryBankIds or source.messageBankIds) do
        children[#children + 1] = self:reference("message-bank", { bankId = id })
      end
      return children
    end
    if refKind == "script-member" then
      assert(source ~= nil, "script-member source inventory is not adopted")
      local found = false
      for _, id in ipairs(source.scriptMemberIds) do
        if id == selection.memberId then
          found = true
        end
      end
      assert(found, "unknown script-member selector")
      return { self:reference("source-plan") }
    end
    if refKind == "script-summary" then
      assert(source ~= nil, "script-summary source inventory is not adopted")
      children[1] = self:reference("source-plan")
      for _, id in ipairs(source.scriptMemberIds) do
        children[#children + 1] = self:reference("script-member", { memberId = id })
      end
      return children
    end
    if refKind == "audio-bank" then
      assert(source ~= nil, "audio-bank source inventory is not adopted")
      local found = false
      for _, id in ipairs(source.audioBankIds) do
        if id == selection.bankId then
          found = true
        end
      end
      assert(found, "unknown audio-bank selector")
      return { self:reference("source-plan") }
    end
    if refKind == "audio-catalog" then
      return { self:reference("source-plan") }
    end
    if refKind == "audio-summary" then
      assert(source ~= nil, "audio-summary source inventory is not adopted")
      children[1] = self:reference("source-plan")
      children[2] = self:reference("audio-catalog")
      for _, id in ipairs(source.audioBankIds) do
        children[#children + 1] = self:reference("audio-bank", { bankId = id })
      end
      return children
    end
    if refKind == "field-entry" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()). Field-entry has no other
      -- prerequisites and no source-plan gate.
      return fieldEntryLeafRefs(self)
    end
    if refKind == "field-move-cut-in-banner" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()). Cut-in banner has no
      -- other prerequisites and no source-plan gate.
      return cutInBannerLeafRefs(self)
    end
    if refKind == "field-font" then
      -- Two-phase root: every field-font leaf must commit before the
      -- emit.bundle finalizer is admitted (see request()).
      return fieldFontLeafRefs(self)
    end
    if refKind == "field-effects" then
      -- Two-phase root: every field-effects leaf must commit before the
      -- emit.bundle finalizer is admitted (see request()).
      return fieldEffectsLeafRefs(self)
    end
    if refKind == "follower-interactions" then
      -- Two-phase root: the catalog leaf, plus the field-effects root
      -- whose follower-reaction definition files the catalog references.
      return { self:reference(FOLLOWER_INTERACTIONS_LEAF_NAME), self:reference("field-effects") }
    end
    if refKind == "actors" then
      -- Two-phase root: the visuals leaf must commit before the
      -- emit.bundle finalizer is admitted (see request()).
      return { self:reference(ACTORS_LEAF_NAME) }
    end
    if refKind == "new-game-init" then
      -- Two-phase root: the standard-init source leaf must commit before
      -- the emit.bundle finalizer is admitted (see request()).
      return { self:reference(NEW_GAME_INIT_LEAF_NAME) }
    end
    if refKind == "startup-loader" then
      -- Two-phase root: the visuals leaf must commit before the
      -- emit.bundle finalizer is admitted (see request()).
      return { self:reference(STARTUP_LOADER_LEAF_NAME) }
    end
    if refKind == "intro" then
      -- Two-phase root: every intro leaf must commit before the
      -- emit.bundle finalizer is admitted (see request()).
      return introLeafRefs(self)
    end
    if refKind == "ending" then
      -- Two-phase root: every ending leaf must commit before the
      -- emit.bundle finalizer is admitted (see request()). Message
      -- banks are frozen dependency facts, never job edges here.
      return endingLeafRefs(self)
    end
    if refKind == "starter-choice" then
      -- Two-phase root: every starter-choice leaf must commit before
      -- the emit.bundle finalizer is admitted (see request()).
      return starterChoiceLeafRefs(self)
    end
    if refKind == "startup-title" then
      -- Two-phase root: every startup-title leaf must commit before
      -- the emit.bundle finalizer is admitted (see request()).
      return startupTitleLeafRefs(self)
    end
    if refKind == "field-weather" then
      -- Leaf-free emit.bundle root: the finalizer runs as soon as the
      -- root itself is admitted; there are no leaves to gate on.
      return {}
    end
    if refKind == "opening-scene" then
      -- Two-phase root: every leaf of the selected scene must commit
      -- before the emit.bundle finalizer is admitted (see request()).
      return self:openingSceneLeafRefs(selection)
    end
    if refKind == "field-ui" then
      -- Two-phase root: every field-ui leaf must commit before the
      -- emit.bundle finalizer is admitted (see request()).
      return fieldUiLeafRefs(self)
    end
    if refKind == "field-ui-input-glyphs" then
      children = {
        self:reference("field-ui-input-glyph-face-a"),
        self:reference("field-ui-input-glyph-face-b"),
      }
      for _, symbol in ipairs({ "x", "y", "psCross", "psCircle", "psSquare", "psTriangle" }) do
        children[#children + 1] = self:reference("field-ui-input-glyph-symbol-" .. symbol)
      end
      for _, key in ipairs({ "keyTab", "keyEscape", "keyReturn", "keyY", "keyU" }) do
        children[#children + 1] = self:reference("field-ui-input-glyph-key-" .. key)
      end
      return children
    end
    if refKind == "field-ui-start-menu-icons" then
      children = {}
      local spriteRowIndex = 0
      for _, row in ipairs(FieldUiAssets.startMenu.iconRows) do
        if row.art == "sprite" then
          spriteRowIndex = spriteRowIndex + 1
          local variants = { "normal", "selected" }
          if row.femaleChar then
            variants[#variants + 1] = "female-normal"
            variants[#variants + 1] = "female-selected"
          end
          for _, suffix in ipairs(variants) do
            children[#children + 1] = self:reference("field-ui-start-menu-icon-" .. spriteRowIndex .. "-" .. suffix)
          end
        end
      end
      for _, suffix in ipairs({ "button-off", "button-on", "indicator-off", "indicator-on" }) do
        children[#children + 1] = self:reference("field-ui-start-menu-shoes-" .. suffix)
      end
      for tabIndex = 1, #FieldUiAssets.startMenu.registeredItems do
        children[#children + 1] = self:reference("field-ui-start-menu-icon-tab-" .. tabIndex)
      end
      return children
    end
    if refKind == "field-ui-start-menu-caller-bubble" then
      return {
        self:reference("field-ui-start-menu-caller-bubble-left"),
        self:reference("field-ui-start-menu-caller-bubble-right"),
        self:reference("field-ui-start-menu-caller-bubble-top"),
        self:reference("field-ui-start-menu-caller-bubble-bottom"),
      }
    end
    if refKind:sub(1, 21) == "field-ui-options-row-" and refKind:sub(-6) == "-stack" then
      local plate = refKind:sub(22, -7)
      local rowCount = plate == "frame" and 9 or 3
      children = {}
      for rowIndex = 1, rowCount do
        children[#children + 1] = self:reference(refKind:sub(1, -7) .. "-row-" .. rowIndex)
      end
      return children
    end
    if
      refKind == "field-ui-options-row-odd"
      or refKind == "field-ui-options-row-even"
      or refKind == "field-ui-options-row-frame"
    then
      return { self:reference(refKind .. "-stack") }
    end
    if refKind == "field-ui-options-chrome" then
      children = {}
      for slot = 0, 9 do
        children[#children + 1] = self:reference("field-ui-options-chrome-seq-" .. slot)
      end
      return children
    end
    if refKind == "move-icons" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()). Move-icons has no other
      -- prerequisites and no source-plan gate.
      return moveIconsLeafRefs(self)
    end
    if refKind == "bank" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()). Bank has no other
      -- prerequisites and no source-plan gate.
      return bankLeafRefs(self)
    end
    if refKind == "alph-inscription" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()). Alph-inscription has no
      -- other prerequisites and no source-plan gate.
      return self:alphInscriptionLeafRefs()
    end
    if refKind == "alph-puzzle" then
      return self:alphPuzzleLeafRefs()
    end
    if refKind == "berry-pots" then
      return self:berryPotsLeafRefs()
    end
    if refKind == "bug-contest-swap" then
      return self:bugContestSwapLeafRefs()
    end
    if refKind == "unown-report" then
      return self:unownReportLeafRefs()
    end
    if refKind == "voltorb-flip" then
      return self:voltorbFlipLeafRefs()
    end
    if refKind == "safari-object-models" then
      return self:safariObjectModelLeafRefs()
    end
    if refKind == "safari-area-customizer" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()). No source-plan gate.
      return self:safariAreaCustomizerLeafRefs()
    end
    if refKind == "safari-decoration" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()). No source-plan gate.
      return self:safariDecorationLeafRefs()
    end
    if refKind == "pokewalker" then
      return self:pokewalkerLeafRefs()
    end
    if refKind == "bank.pack-atlas" then
      return bankSpriteRefs(self)
    end
    if refKind == "party" then
      -- Two-phase root: every leaf and prerequisite must commit before
      -- the emit.bundle finalizer is admitted (see request()).
      children = partyPrerequisiteRefs(self)
      for _, partyRef in ipairs(partyLeafRefs(self)) do
        children[#children + 1] = partyRef
      end
      return children
    end
    if refKind == "bag" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()).
      return bagLeafRefs(self)
    end
    if refKind == "pokemon-care" then
      -- Two-phase root: every leaf (catalog included) must commit before
      -- the emit.bundle finalizer is admitted (see request()).
      return careLeafRefs(self)
    end
    local martBrowseCount = refKind:match("^mart%.browse%-(%d+)$")
    if martBrowseCount ~= nil then
      return { self:reference("mart.browse-" .. martBrowseCount .. "-overlay") }
    end
    if refKind == "mart" then
      -- Two-phase root: every leaf and prerequisite must commit before
      -- the emit.bundle finalizer is admitted (see request()).
      children = martPrerequisiteRefs(self)
      for _, martRef in ipairs(martLeafRefs(self)) do
        children[#children + 1] = martRef
      end
      return children
    end
    if refKind == "apricorn-box" then
      -- Two-phase root: every leaf and prerequisite must commit before
      -- the emit.bundle finalizer is admitted (see request()).
      children = apricornPrerequisiteRefs(self)
      for _, apricornRef in ipairs(apricornLeafRefs(self)) do
        children[#children + 1] = apricornRef
      end
      return children
    end
    if refKind == "pc" then
      -- Two-phase root: the baseline field-font/items/mon-catalog plan
      -- edges are preserved exactly (the PC leaves read their ROM
      -- archives directly and consume no adopted bytes), and every
      -- leaf must commit before the emit.bundle finalizer is admitted.
      children = pcPrerequisiteRefs(self)
      for _, pcRef in ipairs(pcLeafRefs(self)) do
        children[#children + 1] = pcRef
      end
      return children
    end
    if refKind == "easy-chat-data" then
      return { self:reference("mon-catalog") }
    end
    if refKind == "pokedex-data" then
      return { self:reference("mon-catalog") }
    end
    if refKind == "pokedex.footprint-atlas" then
      return { self:reference("pokedex-data"), self:reference("mon-catalog") }
    end
    if refKind == "pokedex" then
      -- Two-phase root: the baseline data/layout/font/message edges
      -- are preserved exactly (see request()), and every leaf must
      -- commit before the emit.bundle finalizer is admitted.
      children = pokedexPrerequisiteRefs(self)
      for _, pokedexRef in ipairs(pokedexLeafRefs(self)) do
        children[#children + 1] = pokedexRef
      end
      return children
    end
    if refKind == "easy-chat" then
      -- Two-phase root: the baseline data/field-ui/field-font/audio
      -- edges are preserved exactly (see request()), and every leaf
      -- must commit before the emit.bundle finalizer is admitted.
      children = easyChatPrerequisiteRefs(self)
      for _, easyChatRef in ipairs(easyChatLeafRefs(self)) do
        children[#children + 1] = easyChatRef
      end
      return children
    end
    if refKind == "pokegear" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()). Pokégear has no
      -- baseline plan edges.
      return pokegearLeafRefs(self)
    end
    if refKind == "battle-data" or refKind == "trainers" then
      return { self:reference("mon-catalog"), self:reference("items") }
    end
    if refKind == "encounters" then
      return { self:reference("mon-catalog") }
    end
    if refKind == "battle-trainer-picture" then
      local framesRef, paletteRef = trainerPictureLeafRefs(self, selection)
      return { framesRef, paletteRef }
    end
    if refKind == "battle-ball" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()).
      return ballLeafRefs(self, selection)
    end
    if refKind == "battle-effect" then
      return self:battleEffectLeafRefs(selection)
    end
    if refKind == "battle-scene" then
      -- Two-phase root: the scene leaf and the baseline global
      -- prerequisite must commit before the emit.bundle finalizer is
      -- admitted (see request()).
      return self:battleSceneLeafRefs(selection)
    end
    if refKind == "battle-evolution" then
      -- Two-phase root: every leaf must commit before the emit.bundle
      -- finalizer is admitted (see request()).
      return evolutionLeafRefs(self)
    end
    if refKind == "battle-presentation" then
      -- Two-phase root: every grouped leaf must commit before the
      -- emit.bundle finalizer is admitted (see request()). No
      -- audio-bank edge; dependencies are the leaves only.
      return self:battleGlobalLeafRefs()
    end
    if refKind == "mon-icon-page" or refKind == "mon-portrait-page" then
      local field = refKind == "mon-icon-page" and "iconPageIds" or "portraitPageIds"
      local found = false
      for _, candidate in ipairs(self.adopted["mon-layout"][field]) do
        if candidate == selection.pageId then
          found = true
        end
      end
      assert(found, "unknown mon page selector")
      return {
        self:reference("mon-layout"),
        self:reference(refKind .. ".pack", { pageId = selection.pageId }),
      }
    end
    if refKind == "mon-icon-page.pack" or refKind == "mon-portrait-page.pack" then
      local layout = self.adopted["mon-layout"]
      local portraits = refKind == "mon-portrait-page.pack"
      local idField = portraits and "portraitPageIds" or "iconPageIds"
      local position
      for index, candidate in ipairs(layout[idField]) do
        if candidate == selection.pageId then
          position = index
        end
      end
      assert(position ~= nil, "unknown mon page selector")
      return { self:reference("mon-layout") }
    end
    if refKind == "summary" then
      children[1] = self:reference("mon-catalog")
      children[2] = self:reference("mon-layout")
      for _, name in ipairs(SUMMARY_LEAF_NAMES) do
        children[#children + 1] = self:reference(name)
      end
      return children
    end
    if refKind == "summary.egg-f0" or refKind == "summary.egg-f1" then
      local Mons = require("romdump.src.build.recipes.Mons")
      local form = refKind == "summary.egg-f0" and 0 or 1
      return { self:reference("mon-portrait-visual", Mons.summaryEggSelector(form)) }
    end
    if refKind == "mon-summary" then
      children[1] = self:reference("source-plan")
      children[2] = self:reference("mon-catalog")
      children[3] = self:reference("mon-layout")
      for _, id in ipairs(self.adopted["mon-layout"].iconPageIds) do
        children[#children + 1] = self:reference("mon-icon-page", { pageId = id })
      end
      for _, id in ipairs(self.adopted["mon-layout"].portraitPageIds) do
        children[#children + 1] = self:reference("mon-portrait-page", { pageId = id })
      end
      return children
    end
    return children
  end
  local function visit(ref)
    local key = refKey(ref)
    assert(states[key] ~= "visiting", "production request graph contains a cycle")
    if states[key] == "done" then
      return
    end
    if key ~= requestedKey and self:hasCommittedResult(ref) then
      -- Already committed: name it as a satisfied dependency instead of
      -- expanding it, because a restarted process never adopts its leaves.
      states[key] = "done"
      jobs[#jobs + 1] = { family = ref.family, selector = copy(ref.selector), depends = {}, bundleMarker = true }
      return
    end
    states[key] = "visiting"
    local children = dependencies(ref)
    for _, child in ipairs(children or {}) do
      visit(child)
    end
    states[key] = "done"
    local job = { family = ref.family, selector = copy(ref.selector), depends = copy(children or {}) }
    local cachedFinalize = self._finalizeCache ~= nil and self._finalizeCache[key] or nil
    if cachedFinalize ~= nil then
      job.finalize = cachedFinalize
    else
      if ref.family == "mart" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        for _, name in ipairs(MART_REQUIRED_NAMES) do
          results[name] = assert(self:adoptedResult(self:reference(name)), "mart leaf result is not adopted: " .. name)
        end
        job.finalize = Menus.buildMartFinalize(results, self.version.sha1)
      end
      if ref.family == "field-entry" then
        local Field = require("romdump.src.build.recipes.Field")
        local results = {}
        for _, name in ipairs(FIELD_ENTRY_REQUIRED_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "field-entry leaf result is not adopted: " .. name)
        end
        job.finalize = Field.buildFieldEntryFinalize(results, self.version.sha1)
      end
      if ref.family == "field-move-cut-in-banner" then
        local Field = require("romdump.src.build.recipes.Field")
        local results = {}
        for _, name in ipairs(CUT_IN_BANNER_REQUIRED_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "cut-in banner leaf result is not adopted: " .. name)
        end
        job.finalize = Field.buildFieldMoveCutInBannerFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "field-font" then
        -- Field-font is also a baseline prerequisite of other roots (pc):
        -- reached as a nested dependency before its leaves are adopted it
        -- emits a plain job and its own root request drives the leaves;
        -- as the root, request() already gated on adoption above.
        local Field = require("romdump.src.build.recipes.Field")
        local results = {}
        local adoptedAll = true
        for _, name in ipairs(FIELD_FONT_LEAF_NAMES) do
          if not self:hasAdoptedResult(self:reference(name)) then
            adoptedAll = false
          else
            results[name] = self:adoptedResult(self:reference(name))
          end
        end
        if adoptedAll then
          job.finalize = Field.buildFieldFontFinalize(results, self.version.sha1)
        else
          job.bundleMarker = true
        end
      end
      if ref.family == "field-weather" then
        local Field = require("romdump.src.build.recipes.Field")
        job.finalize = Field.buildFieldWeatherFinalize({}, self.version.sha1)
      end
      if ref.family == "field-effects" then
        -- As with field-font, attach the finalize only once every leaf is
        -- adopted; reached unadopted as a nested dependency the plain job
        -- is emitted and the root request drives the leaves.
        local Field = require("romdump.src.build.recipes.Field")
        local results = {}
        local adoptedAll = true
        for _, name in ipairs(fieldEffectsLeafNamesFor(self.version.id)) do
          if not self:hasAdoptedResult(self:reference(name)) then
            adoptedAll = false
          else
            results[name] = self:adoptedResult(self:reference(name))
          end
        end
        if adoptedAll then
          job.finalize = Field.buildFieldEffectsFinalize(results, self.version.sha1, self.version.id)
        else
          job.bundleMarker = true
        end
      end
      if ref.family == "follower-interactions" then
        local Field = require("romdump.src.build.recipes.Field")
        local results = {
          [FOLLOWER_INTERACTIONS_LEAF_NAME] = assert(
            self:adoptedResult(self:reference(FOLLOWER_INTERACTIONS_LEAF_NAME)),
            "follower-interactions leaf result is not adopted"
          ),
        }
        job.finalize = Field.buildFollowerInteractionsFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "actors" then
        local Field = require("romdump.src.build.recipes.Field")
        local results = {
          [ACTORS_LEAF_NAME] = assert(
            self:adoptedResult(self:reference(ACTORS_LEAF_NAME)),
            "actors visuals leaf result is not adopted"
          ),
        }
        job.finalize = Field.buildActorsFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "new-game-init" then
        local Startup = require("romdump.src.build.recipes.Startup")
        local results = {
          [NEW_GAME_INIT_LEAF_NAME] = assert(
            self:adoptedResult(self:reference(NEW_GAME_INIT_LEAF_NAME)),
            "new-game-init source leaf result is not adopted"
          ),
        }
        job.finalize = Startup.buildNewGameInitFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "startup-loader" then
        local Startup = require("romdump.src.build.recipes.Startup")
        local results = {
          [STARTUP_LOADER_LEAF_NAME] = assert(
            self:adoptedResult(self:reference(STARTUP_LOADER_LEAF_NAME)),
            "startup-loader visuals leaf result is not adopted"
          ),
        }
        job.finalize = Startup.buildStartupLoaderFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "intro" then
        local Startup = require("romdump.src.build.recipes.Startup")
        local results = {}
        for _, name in ipairs(INTRO_LEAF_NAMES) do
          results[name] = assert(self:adoptedResult(self:reference(name)), "intro leaf result is not adopted: " .. name)
        end
        job.finalize = Startup.buildIntroFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "ending" then
        local Startup = require("romdump.src.build.recipes.Startup")
        local results = {}
        for _, name in ipairs(ENDING_LEAF_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "ending leaf result is not adopted: " .. name)
        end
        job.finalize = Startup.buildEndingFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "starter-choice" then
        local Startup = require("romdump.src.build.recipes.Startup")
        local results = {}
        for _, name in ipairs(STARTER_CHOICE_LEAF_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "starter-choice leaf result is not adopted: " .. name)
        end
        job.finalize = Startup.buildStarterChoiceFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "startup-title" then
        local Startup = require("romdump.src.build.recipes.Startup")
        local results = {}
        for _, name in ipairs(STARTUP_TITLE_LEAF_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "startup-title leaf result is not adopted: " .. name)
        end
        job.finalize = Startup.buildStartupTitleFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "opening-scene" then
        local Startup = require("romdump.src.build.recipes.Startup")
        local results = {}
        for _, leafRef in ipairs(self:openingSceneLeafRefs(ref.selector)) do
          results[leafRef.family] =
            assert(self:adoptedResult(leafRef), "opening-scene leaf result is not adopted: " .. leafRef.family)
        end
        job.finalize = Startup.buildOpeningSceneFinalize(
          results,
          self.version.sha1,
          self.version.id,
          ref.selector.sceneNumber,
          self._generationId
        )
      end
      if ref.family == "spawns" then
        -- Leafless root: the index is a pure projection of frozen config,
        -- so the payload is built here at request time; there are no
        -- leaves to gate on and no dependencies to declare.
        local Field = require("romdump.src.build.recipes.Field")
        job.finalize = Field.buildSpawnsFinalize(self.version.sha1)
      end
      if ref.family == "field-ui" then
        -- Field-ui is also a baseline prerequisite of other roots
        -- (easy-chat): reached as a nested dependency before its leaves
        -- are adopted it emits a plain job and its own root request
        -- drives the leaves; as the root, request() already gated on
        -- adoption above.
        local Field = require("romdump.src.build.recipes.Field")
        local results = {}
        local adoptedAll = true
        for _, name in ipairs(FIELD_UI_REQUIRED_NAMES) do
          if not self:hasAdoptedResult(fieldUiRequiredRef(self, name)) then
            adoptedAll = false
          else
            results[name] = self:adoptedResult(fieldUiRequiredRef(self, name))
          end
        end
        if adoptedAll then
          job.finalize = Field.buildFieldUiFinalize(results, self.version.sha1)
        end
      end
      if ref.family == "move-icons" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        for _, name in ipairs(MOVE_ICON_REQUIRED_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "move-icons leaf result is not adopted: " .. name)
        end
        job.finalize = Menus.buildMoveIconsFinalize(results, self.version.sha1)
      end
      if ref.family == "bank" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        for _, name in ipairs(BANK_REQUIRED_NAMES) do
          results[name] = assert(self:adoptedResult(self:reference(name)), "bank leaf result is not adopted: " .. name)
        end
        job.finalize = Menus.buildBankFinalize(results, self.version.sha1)
      end
      if ref.family == "alph-inscription" then
        job.finalize = self:alphInscriptionFinalize()
      end
      if ref.family == "alph-puzzle" then
        job.finalize = self:alphPuzzleFinalize()
      end
      if ref.family == "berry-pots" then
        job.finalize = self:berryPotsFinalize()
      end
      if ref.family == "bug-contest-swap" then
        job.finalize = self:bugContestSwapFinalize()
      end
      if ref.family == "unown-report" then
        job.finalize = self:unownReportFinalize()
      end
      if ref.family == "voltorb-flip" then
        job.finalize = self:voltorbFlipFinalize()
      end
      if ref.family == "safari-object-models" then
        job.finalize = self:safariObjectModelsFinalize()
      end
      if ref.family == "safari-area-customizer" then
        job.finalize = self:safariAreaCustomizerFinalize()
      end
      if ref.family == "safari-decoration" then
        job.finalize = self:safariDecorationFinalize()
      end
      if ref.family == "pokewalker" then
        job.finalize = self:pokewalkerFinalize()
      end
      if ref.family == "apricorn-box" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        for _, name in ipairs(APRICORN_REQUIRED_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "apricorn leaf result is not adopted: " .. name)
        end
        job.finalize = Menus.buildApricornFinalize(results, self.version.sha1)
      end
      if ref.family == "party" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        for _, name in ipairs(PARTY_REQUIRED_NAMES) do
          results[name] = assert(self:adoptedResult(self:reference(name)), "party leaf result is not adopted: " .. name)
        end
        job.finalize = Menus.buildPartyFinalize(results, self.version.sha1)
      end
      if ref.family == "pc" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        for _, name in ipairs(PC_REQUIRED_NAMES) do
          results[name] = assert(self:adoptedResult(self:reference(name)), "pc leaf result is not adopted: " .. name)
        end
        job.finalize = Menus.buildPcFinalize(results, self.version.sha1, self.adopted["source-plan"])
      end
      if ref.family == "easy-chat" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        for _, name in ipairs(EASY_CHAT_LEAF_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "easy-chat leaf result is not adopted: " .. name)
        end
        job.finalize = Menus.buildEasyChatFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "pokedex" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        results["pokedex-data"] =
          assert(self:adoptedResult(self:reference("pokedex-data")), "pokedex leaf result is not adopted: pokedex-data")
        for _, pokedexRef in ipairs(pokedexLeafRefs(self)) do
          results[pokedexRef.family] =
            assert(self:adoptedResult(pokedexRef), "pokedex leaf result is not adopted: " .. pokedexRef.family)
        end
        job.finalize = Menus.buildPokedexFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "pokegear" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        for _, name in ipairs(POKEGEAR_REQUIRED_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "pokegear leaf result is not adopted: " .. name)
        end
        job.finalize = Menus.buildPokegearFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "bag" then
        local Menus = require("romdump.src.build.recipes.Menus")
        local results = {}
        for _, name in ipairs(BAG_REQUIRED_NAMES) do
          results[name] = assert(self:adoptedResult(self:reference(name)), "bag leaf result is not adopted: " .. name)
        end
        job.finalize = Menus.buildBagFinalize(results, self.version.sha1)
      end
      if ref.family == "pokemon-care" then
        local Items = require("romdump.src.build.recipes.Items")
        local results = {}
        for _, name in ipairs(careLeafNamesFor(self.version.id)) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "pokemon-care leaf result is not adopted: " .. name)
        end
        job.finalize = Items.buildPokemonCareFinalize(results, self.version.sha1, self.version)
      end
      if ref.family == "battle-trainer-picture" then
        local Battle = require("romdump.src.build.recipes.Battle")
        local framesRef, paletteRef = trainerPictureLeafRefs(self, ref.selector)
        job.finalize = Battle.buildBattleTrainerPictureFinalize(
          ref.selector,
          assert(self:adoptedResult(framesRef), "trainer picture frames result is not adopted: " .. framesRef.family),
          assert(self:adoptedResult(paletteRef), "trainer picture palette result is not adopted: " .. paletteRef.family),
          self.version.sha1,
          self.version.id
        )
      end
      if ref.family == "battle-ball" then
        local Battle = require("romdump.src.build.recipes.Battle")
        local refs = ballLeafRefs(self, ref.selector)
        local results = {}
        for _, leafRef in ipairs(refs) do
          results[leafRef.family] =
            assert(self:adoptedResult(leafRef), "battle-ball leaf result is not adopted: " .. leafRef.family)
        end
        local row
        for _, candidate in ipairs(ballRows()) do
          if candidate.itemKey == ref.selector.itemKey then
            row = candidate
            break
          end
        end
        assert(row ~= nil, "unknown battle-ball item")
        job.finalize = Battle.buildBattleBallFinalize(
          ref.selector,
          results[row.throwFamily],
          results[row.openingFamily],
          results[row.paletteFamily],
          results["battle-ball.fade-colors"],
          results[row.sealFamily],
          results[row.burstFamily],
          results[row.genericFamily],
          self.version.sha1,
          self.version.id
        )
      end
      if ref.family == "battle-effect" then
        local Battle = require("romdump.src.build.recipes.Battle")
        local leafRef = self:reference("battle-effect.program", { effectKey = ref.selector.effectKey })
        job.finalize = Battle.buildBattleEffectFinalize(
          ref.selector,
          assert(self:adoptedResult(leafRef), "battle-effect leaf result is not adopted: " .. leafRef.family),
          self.version.sha1,
          self.version.id
        )
      end
      if ref.family == "battle-scene" then
        local Battle = require("romdump.src.build.recipes.Battle")
        local leafRef = self:reference("battle-scene.program", { sceneKey = ref.selector.sceneKey })
        job.finalize = Battle.buildBattleSceneFinalize(
          ref.selector,
          assert(self:adoptedResult(leafRef), "battle-scene leaf result is not adopted: " .. leafRef.family),
          self.version.sha1,
          self.version.id
        )
      end
      if ref.family == "battle-evolution" then
        local Battle = require("romdump.src.build.recipes.Battle")
        local results = {}
        for _, leafRef in ipairs(evolutionLeafRefs(self)) do
          results[leafRef.family] =
            assert(self:adoptedResult(leafRef), "battle-evolution leaf result is not adopted: " .. leafRef.family)
        end
        job.finalize = Battle.buildBattleEvolutionFinalize(
          results["battle-evolution.main"],
          results["battle-evolution.sub"],
          results["battle-evolution.menu"],
          results["battle-evolution.cursor-idle"],
          results["battle-evolution.cursor-select"],
          results["battle-evolution.text-palette"],
          results["battle-evolution.particles"],
          self.version.sha1,
          self.version.id
        )
      end
      if ref.family == "battle-presentation" then
        local Battle = require("romdump.src.build.recipes.Battle")
        local BattleGlobal = require("romdump.src.build.recipes.BattleGlobal")
        local results = {}
        for _, leafName in ipairs(BattleGlobal.leafNames()) do
          if self:hasAdoptedResult(self:reference(leafName)) then
            results[leafName] = self:adoptedResult(self:reference(leafName))
          end
        end
        job.finalize = Battle.buildBattleGlobalFinalize(results, self.version.sha1, self.version.id)
      end
      if ref.family == "mon-icon-page" then
        local Mons = require("romdump.src.build.recipes.Mons")
        job.finalize = Mons.buildMonIconPageFinalize(self.adopted["mon-layout"], ref.selector.pageId)
      end
      if ref.family == "mon-portrait-page" then
        local Mons = require("romdump.src.build.recipes.Mons")
        job.finalize = Mons.buildMonPortraitPageFinalize(self.adopted["mon-layout"], ref.selector.pageId)
      end
      if ref.family == "mon-summary" then
        local Mons = require("romdump.src.build.recipes.Mons")
        local catalog =
          assert(self:adoptedResult(self:reference("mon-catalog")), "mon-summary catalog digest is not adopted")
        job.finalize = Mons.buildMonSummaryFinalize(catalog.catalogHash, self.adopted["mon-layout"], self.version.id)
      end
      if ref.family == "summary" then
        local Mons = require("romdump.src.build.recipes.Mons")
        local results = {}
        for _, name in ipairs(SUMMARY_LEAF_NAMES) do
          results[name] =
            assert(self:adoptedResult(self:reference(name)), "summary leaf result is not adopted: " .. name)
        end
        local catalog =
          assert(self:adoptedResult(self:reference("mon-catalog")), "summary catalog projection is not adopted")
        job.finalize =
          Mons.buildSummaryFinalize(results, catalog, self.adopted["mon-layout"], self.version.sha1, self.version.id)
      end
      if job.finalize ~= nil then
        if self._finalizeCache == nil then
          self._finalizeCache = {}
        end
        self._finalizeCache[key] = job.finalize
      end
    end
    jobs[#jobs + 1] = job
    if job.finalize ~= nil then
      if self._finalizeConsumers == nil then
        self._finalizeConsumers = {}
      end
      local rootKey = refKey(ref)
      for _, dependency in ipairs(job.depends or {}) do
        local depKey = refKey(dependency)
        if self._finalizeConsumers[depKey] == nil then
          self._finalizeConsumers[depKey] = {}
        end
        self._finalizeConsumers[depKey][rootKey] = true
      end
    end
  end
  visit(root)
  return { roots = { root }, jobs = jobs }
end

function Plan:scopes()
  local missing = {}
  if self.adopted["source-plan"] == nil then
    missing[#missing + 1] = self:reference("source-plan")
  end
  if self.adopted["mon-layout"] == nil then
    missing[#missing + 1] = self:reference("mon-layout")
  end
  if #missing > 0 then
    return nil, missing
  end
  local source, pages = self.adopted["source-plan"], self.adopted["mon-layout"]
  local complete = {}
  for _, entry in ipairs(COMPLETE_STATIC) do
    complete[#complete + 1] = parseGlobal(entry)
  end
  for _, id in ipairs(source.audioBankIds) do
    complete[#complete + 1] = self:reference("audio-bank", { bankId = id })
  end
  for _, id in ipairs(source.scriptMemberIds) do
    complete[#complete + 1] = self:reference("script-member", { memberId = id })
  end
  for _, id in ipairs(pages.iconPageIds) do
    complete[#complete + 1] = self:reference("mon-icon-page", { pageId = id })
  end
  for _, id in ipairs(pages.portraitPageIds) do
    complete[#complete + 1] = self:reference("mon-portrait-page", { pageId = id })
  end
  for _, cell in ipairs(source.cells) do
    complete[#complete + 1] = self:reference("field-cell", cell)
  end
  for _, id in ipairs(source.mapIds) do
    complete[#complete + 1] = self:reference("map", { mapId = id })
  end
  for _, id in ipairs(source.mapIds) do
    complete[#complete + 1] = self:reference("map-data", { mapId = id })
  end
  local Battle = require("romdump.src.build.recipes.Battle")
  for _, row in ipairs(Battle.trainerPictureClassRows()) do
    complete[#complete + 1] = self:reference("battle-trainer-picture", { side = row.side, classKey = row.classKey })
  end
  for _, row in ipairs(Battle.ballRows()) do
    complete[#complete + 1] = self:reference("battle-ball", { itemKey = row.itemKey })
  end
  local BattleAnimationSources = require("romdump.src.config.BattleAnimationSources")
  for _, root in ipairs(BattleAnimationSources.listSemanticRoots()) do
    complete[#complete + 1] = self:reference("battle-effect", { effectKey = root.key })
  end
  for _, sceneKey in ipairs(PlanRegistries.battleSceneKeys()) do
    complete[#complete + 1] = self:reference("battle-scene", { sceneKey = sceneKey })
  end
  local function parseList(entries)
    local roots = {}
    for _, entry in ipairs(entries) do
      roots[#roots + 1] = parseGlobal(entry)
    end
    return roots
  end
  local intro = parseList({
    "source-plan",
    "field-ui",
    "field-font",
    "intro",
    "new-game-init",
    "mon-catalog",
    "items",
    "message-bank:219",
    "audio-catalog",
  })
  local function audioBanks(references, direct)
    local selected, seen = {}, {}
    local function include(bankId)
      assert(isId(bankId), "audio milestone references an invalid bank")
      if not seen[bankId] then
        seen[bankId] = true
        selected[#selected + 1] = bankId
      end
    end
    for _, sequence in ipairs(references) do
      local found
      for _, record in ipairs(source.audioSequences) do
        if record.sequenceId == sequence or record.symbol == sequence then
          found = record
          break
        end
      end
      assert(found ~= nil, "audio milestone sequence is absent from source discovery: " .. tostring(sequence))
      include(found.bankId)
    end
    for _, bankId in ipairs(direct) do
      include(bankId)
    end
    table.sort(selected)
    local roots = {}
    for _, bankId in ipairs(selected) do
      roots[#roots + 1] = self:reference("audio-bank", { bankId = bankId })
    end
    return roots
  end
  local newGameAudio = audioBanks(
    { 2, "SEQ_GS_STARTING", "SEQ_GS_STARTING2", "SEQ_SE_DP_BOWA2", "SEQ_SE_DP_SELECT", "SEQ_SE_GS_HERO_SHUKUSHOU" },
    { 184 }
  )
  for _, ref in ipairs(newGameAudio) do
    intro[#intro + 1] = ref
  end
  local startupAudio = parseList({ "source-plan", "audio-catalog" })
  for _, ref in ipairs(audioBanks({ "SEQ_GS_TITLE", "SEQ_GS_POKEMON_THEME", "SEQ_SE_DP_SELECT" }, {})) do
    startupAudio[#startupAudio + 1] = ref
  end
  local runtime = parseList(FIELD_RUNTIME)
  local planning = parseList({ "source-plan", "world-catalog", "field-cell-index" })
  local firstPlay, seen = {}, {}
  for _, list in ipairs({ intro, planning, runtime }) do
    for _, ref in ipairs(list) do
      local key = refKey(ref)
      if not seen[key] then
        seen[key] = true
        firstPlay[#firstPlay + 1] = ref
      end
    end
  end
  local milestones = {
    { name = "bootstrap", roots = { self:reference("field-font") } },
    { name = "startup-loader", roots = { self:reference("startup-loader") } },
    { name = "startup-title", roots = { self:reference("startup-title"), self:reference("field-font") } },
    { name = "startup-audio", roots = startupAudio },
    { name = "new-game-intro", roots = intro },
    { name = "field-planning", roots = planning },
    { name = "field-runtime", roots = runtime },
    { name = "first-play", roots = firstPlay },
  }
  -- A complete cache boots offline after it seals, so every root a
  -- milestone can wait for (other than the first-play composite,
  -- whose roots are field-demand compositions) must itself be in
  -- the complete scope.
  local completeSeen = {}
  for _, ref in ipairs(complete) do
    completeSeen[refKey(ref)] = true
  end
  for _, milestone in ipairs(milestones) do
    if milestone.name ~= "first-play" then
      for _, ref in ipairs(milestone.roots) do
        local key = refKey(ref)
        if not completeSeen[key] then
          completeSeen[key] = true
          complete[#complete + 1] = ref
        end
      end
    end
  end
  -- The sweep cursor initializes once: adoption never rewinds it, or a
  -- complete build would restart its thousands of roots on every adopt.
  if self.sweep == nil then
    self.sweep = complete
    self.sweepIndex = 1
  end
  return {
    milestones = milestones,
    complete = complete,
  }
end

function Plan:nextSweep()
  if self.adopted["source-plan"] == nil or self.adopted["mon-layout"] == nil then
    return nil, "pending"
  end
  if self.sweep == nil then
    self:scopes()
  end
  local ref = self.sweep[self.sweepIndex]
  if ref == nil then
    return nil, "done"
  end
  self.sweepIndex = self.sweepIndex + 1
  -- The sweep yields the root reference alone: expansion, prerequisite
  -- enrollment, and root completion all belong to the coordinator's one
  -- admission path, so a root is never consumed before it settles.
  return ref, "pending"
end

-- Explicit audit: reconstruct the expected script-member bundle list
-- solely from the public active script index, then apply the member
-- bundle checks (schema, planned order/identity, generated flag,
-- dependency facts, coverage) to the cached bundle.
local function scriptPlannedScripts(index, memberId)
  local planned = {}
  for _, entry in ipairs(index.resources) do
    if entry.member == memberId then
      planned[#planned + 1] = entry
    end
  end
  table.sort(planned, function(left, right)
    return left.scriptIndex < right.scriptIndex
  end)
  return planned
end

local function auditScriptMember(cacheFs, active, memberId)
  local ScriptCache = require("libs.assets.src.ScriptCache")
  local Validate = require("libs.assets.src.Validate")
  local AssetNeeds = require("libs.script.src.AssetNeeds")
  local expected = scriptPlannedScripts(active.index, memberId)
  if #expected == 0 then
    return false, "script member " .. memberId .. " is not in the active index"
  end
  local ok, bundle = pcall(cacheFs.loadModule, cacheFs, ScriptCache.memberPath(active.generation, memberId))
  if not ok or type(bundle) ~= "table" then
    return false, "script member " .. memberId .. " bundle is unreadable"
  end
  if bundle.schema ~= ScriptCache.MEMBER_SCHEMA then
    return false, "script member " .. memberId .. " bundle is not current"
  end
  if not Validate.isArray(bundle.scripts) or #bundle.scripts ~= #expected then
    return false, "script member " .. memberId .. " bundle script count mismatch"
  end
  local function sortedUniqueStrings(value)
    if not Validate.isArray(value) then
      return false
    end
    local previous
    for _, entry in ipairs(value) do
      if type(entry) ~= "string" or entry == "" or (previous ~= nil and previous >= entry) then
        return false
      end
      previous = entry
    end
    return true
  end
  local function dependencyFacts(value)
    if type(value) ~= "table" then
      return false
    end
    if not sortedUniqueStrings(value.audioSequences) or not sortedUniqueStrings(value.scriptTargets) then
      return false
    end
    if not sortedUniqueStrings(value.assetNeeds) then
      return false
    end
    for _, key in ipairs(value.assetNeeds) do
      if not pcall(AssetNeeds.parse, key) then
        return false
      end
    end
    return true
  end
  if type(bundle.direct) ~= "table" then
    return false, "script member " .. memberId .. " bundle has no dependency facts"
  end
  for position, planned in ipairs(expected) do
    local script = bundle.scripts[position]
    if type(script) ~= "table" or script.id ~= planned.id then
      return false, "script member " .. memberId .. " bundle resource identity mismatch"
    end
    if type(script.metadata) ~= "table" or script.metadata.generated ~= true then
      return false, "script member " .. memberId .. " bundle resource is not a generated base"
    end
    if not dependencyFacts(bundle.direct[planned.scriptIndex]) then
      return false, "script member " .. memberId .. " bundle dependency facts are unusable"
    end
  end
  local coverage = bundle.coverage
  if
    type(coverage) ~= "table"
    or type(coverage.source) ~= "table"
    or type(coverage.opcodes) ~= "table"
    or type(coverage.totals) ~= "table"
    or coverage.totals.members ~= 1
    or coverage.totals.scripts ~= #expected
    or type(coverage.scripts) ~= "table"
    or #coverage.scripts ~= #expected
  then
    return false, "script member " .. memberId .. " bundle coverage is unusable"
  end
  local expectedById = {}
  for _, entry in ipairs(expected) do
    expectedById[entry.id] = entry
  end
  local seen = {}
  for _, entry in ipairs(coverage.scripts) do
    if type(entry) ~= "table" or type(entry.publicId) ~= "string" or seen[entry.publicId] then
      return false, "script member " .. memberId .. " bundle coverage is unusable"
    end
    local planned = expectedById[entry.publicId]
    if
      type(planned) ~= "table"
      or entry.sourceId ~= string.format("hgss.scr_seq.%04d.%03d", memberId, planned.scriptIndex)
    then
      return false, "script member " .. memberId .. " bundle coverage is unusable"
    end
    seen[entry.publicId] = true
  end
  return true
end

local function planValidators()
  local FieldRecipes = require("romdump.src.build.recipes.Field")
  local MonRecipes = require("romdump.src.build.recipes.Mons")
  local ItemRecipes = require("romdump.src.build.recipes.Items")
  local BattleRecipes = require("romdump.src.build.recipes.Battle")
  local MenuRecipes = require("romdump.src.build.recipes.Menus")
  local StartupRecipes = require("romdump.src.build.recipes.Startup")
  local ScriptCache = require("libs.assets.src.ScriptCache")
  local validators = {}
  local function merge(owned)
    for family, validator in pairs(owned) do
      assert(validators[family] == nil, "duplicate audit validator for " .. family)
      validators[family] = validator
    end
  end
  merge(FieldRecipes.validators)
  merge(MonRecipes.validators)
  merge(ItemRecipes.validators)
  merge(BattleRecipes.validators)
  merge(MenuRecipes.validators)
  merge(StartupRecipes.validators)
  local function validateScriptMember(cacheFs, selector)
    local active, reason = ScriptCache.loadActive(cacheFs)
    if active == nil then
      return false, "script-member audit: " .. tostring(reason)
    end
    return auditScriptMember(cacheFs, active, selector.memberId)
  end
  validators["script-member"] = validateScriptMember
  local function validateScriptSummary(cacheFs)
    local active, reason = ScriptCache.loadActive(cacheFs)
    if active == nil then
      return false, "script-summary audit: " .. tostring(reason)
    end
    if not ScriptCache.isReady(cacheFs, active.marker) then
      return false, "script-summary audit: active selection is not ready"
    end
    local members, seen = {}, {}
    for _, entry in ipairs(active.index.resources) do
      if not seen[entry.member] then
        seen[entry.member] = true
        members[#members + 1] = entry.member
      end
    end
    for _, memberId in ipairs(members) do
      local ok, diagnostic = auditScriptMember(cacheFs, active, memberId)
      if not ok then
        return false, "script-summary audit: " .. tostring(diagnostic)
      end
    end
    return true
  end
  validators["script-summary"] = validateScriptSummary
  local function sourcePlanAuditValidator()
    return false, "source-plan audit: no cache payload exists to audit; readiness is the committed fact"
  end
  validators["source-plan"] = sourcePlanAuditValidator
  return validators
end

-- Explicit-audit only: invoke the selected family's recipe validator
-- against the cached payload. Never submits work, reconstructs native
-- facts, or runs on warm readiness.

--- Expand forced-rebuild requests into the native restore omit set: each
--- requested job plus its direct request-graph dependencies. The caller
--- supplies a jobs graph whose direct dependencies are the omit set for
--- each forced job (for an emit.bundle root, its own presentation
--- leaves); shared transitive dependencies stay out, so forcing a root
--- never discards work other families reuse. Plan-domain own-leaf
--- selection, excluding shared prerequisites, is Plan:forcedRebuildRefs.
---@param jobs table[] request jobs with family/selector/depends
---@param refs {family:string, selector:table<string, unknown>}[]
---@return {family:string, selector:table<string, unknown>}[] sorted omit job refs
function ProductionPlan.expandForcedRebuild(jobs, refs)
  assert(type(jobs) == "table" and type(refs) == "table", "forced rebuild expansion needs jobs and refs")
  local byKey = {}
  for _, job in ipairs(jobs) do
    byKey[refKey(job)] = job
  end
  local seen, omit = {}, {}
  local function add(ref)
    local key = refKey(ref)
    if not seen[key] then
      seen[key] = true
      omit[#omit + 1] = { family = ref.family, selector = copy(ref.selector or {}) }
    end
  end
  for _, ref in ipairs(refs) do
    local job = assert(byKey[refKey(ref)], "forced rebuild job is not in the request graph: " .. refKey(ref))
    add(ref)
    for _, dependency in ipairs(job.depends or {}) do
      add(dependency)
    end
  end
  table.sort(omit, function(left, right)
    return refKey(left) < refKey(right)
  end)
  return omit
end

function Plan:validate(cacheFs, jobRef)
  assert(type(cacheFs) == "table" and type(jobRef) == "table", "audit requires a cache and family reference")
  local reference = self:reference(jobRef.family, jobRef.selector)
  local validator = planValidators()[reference.family]
  if validator == nil then
    return false, "no audit validator for family " .. reference.family
  end
  local ok, result, diagnostic = pcall(validator, cacheFs, reference.selector, self.version.id)
  if not ok then
    return false, reference.family .. " audit: " .. tostring(result)
  end
  if result == true then
    return true
  end
  return false, diagnostic or (reference.family .. " audit failed")
end

return ProductionPlan
