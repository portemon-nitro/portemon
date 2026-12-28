-- Lua-owned production profile, job graph declaration (dependencies and
-- the closure walk), finalize payloads, and discovery projections.

local GameVersion = require("romdump.src.source.GameVersion")
local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")
local ScriptSchema = require("libs.script.src.Schema")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldUiAssets = require("romdump.src.config.FieldUiAssets")
local EndingSources = require("romdump.src.config.EndingSources")
local FieldMoveSources = require("romdump.src.config.FieldMoveSources")
local StartupSources = require("romdump.src.config.StartupSources")
local SummarySources = require("romdump.src.config.SummarySources")
local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
local PlanFinalizers = require("romdump.src.build.plan.PlanFinalizers")
local PlanValidation = require("romdump.src.build.plan.PlanValidation")
local MapCellCenter = require("romdump.src.build.recipes.support.MapCellCenter")

local ProductionPlan = {}
---@class ProductionPlanInstance
---@field version table<string, unknown>
---@field adopted table<string, unknown> discovery inventories by family (`source-plan`, `mon-layout`)
---@field summaryBankIds integer[]?
---@field _generationId string? epoch generation stamped on opening-scene and loader manifests
---@field _indexes table<string, unknown> membership and cell indexes over the adopted inventories, built on first use
---@field scopes fun(self: ProductionPlanInstance): PortemonRuntimeScopes?, table<string, unknown>[]?
---@field validate fun(self: ProductionPlanInstance, cacheFs: CacheFs, jobRef: table<string, unknown>): boolean, string?
local Plan = {}
Plan.__index = Plan

local FAMILIES = PlanRegistries.FAMILIES
local SUMMARY_LEAF_NAMES = PlanRegistries.SUMMARY_LEAF_NAMES
local COMPLETE_STATIC = PlanRegistries.COMPLETE_STATIC
local FIELD_RUNTIME = PlanRegistries.FIELD_RUNTIME

local copy = PlanValidation.copy
local isId = PlanValidation.isId
local refKey = PlanValidation.refKey
local parseGlobal = PlanValidation.parseGlobal
local validateSelector = PlanValidation.validateSelector

function ProductionPlan.create(versionId)
  local version = assert(GameVersion.VERSIONS[versionId], "unknown production version")
  return setmetatable({
    version = copy(version),
    adopted = {},
    _indexes = {},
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
  -- text banks and the ending's banks, which the retired producer compiled
  -- on demand from the same archive. The message summary still indexes
  -- only the required banks (see the stored list below).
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
  for _, bankId in ipairs(EndingSources.messageBankIds()) do
    if not selectableSeen[bankId] then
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

local FOLLOWER_INTERACTIONS_LEAF_NAME = PlanRegistries.FOLLOWER_INTERACTIONS_LEAF_NAME
local ACTORS_LEAF_NAME = PlanRegistries.ACTORS_LEAF_NAME
local NEW_GAME_INIT_LEAF_NAME = PlanRegistries.NEW_GAME_INIT_LEAF_NAME
local STARTUP_LOADER_LEAF_NAME = PlanRegistries.STARTUP_LOADER_LEAF_NAME

local function pokewalkerLeaves(plan)
  local refs = PlanRegistries.pokewalkerLeafRefs(plan)
  for _, combo in ipairs(require("romdump.src.build.recipes.Menus").pokewalkerFingerprintSelections()) do
    refs[#refs + 1] = plan:reference("pokewalker.icon-fingerprint", { naix = combo.naix, palette = combo.palette })
  end
  return refs
end

local function trainerPictureLeaves(plan, selector)
  local framesRef, paletteRef = PlanRegistries.trainerPictureLeafRefs(plan, selector)
  return { framesRef, paletteRef }
end

local function pcPrerequisites(plan)
  local refs = PlanRegistries.pcPrerequisiteRefs(plan)
  refs[#refs + 1] = plan:reference("source-plan")
  return refs
end

-- Families whose job depends on exactly their leaf references.
local LEAF_DEPENDENCIES = {
  ["field-entry"] = PlanRegistries.fieldEntryLeafRefs,
  ["field-move-cut-in-banner"] = PlanRegistries.cutInBannerLeafRefs,
  ["field-font"] = PlanRegistries.fieldFontLeafRefs,
  ["field-effects"] = PlanRegistries.fieldEffectsLeafRefs,
  ["intro"] = PlanRegistries.introLeafRefs,
  ["ending"] = PlanRegistries.endingLeafRefs,
  ["starter-choice"] = PlanRegistries.starterChoiceLeafRefs,
  ["startup-title"] = PlanRegistries.startupTitleLeafRefs,
  ["opening-scene"] = PlanRegistries.openingSceneLeafRefs,
  ["field-ui"] = PlanRegistries.fieldUiLeafRefs,
  ["move-icons"] = PlanRegistries.moveIconsLeafRefs,
  ["bank"] = PlanRegistries.bankLeafRefs,
  ["bank.pack-atlas"] = PlanRegistries.bankSpriteRefs,
  ["safari-object-models"] = PlanRegistries.safariObjectModelLeafRefs,
  ["pokewalker"] = pokewalkerLeaves,
  ["bag"] = PlanRegistries.bagLeafRefs,
  ["pokemon-care"] = PlanRegistries.careLeafRefs,
  ["battle-ball"] = PlanRegistries.ballLeafRefs,
  ["battle-effect"] = PlanRegistries.battleEffectLeafRefs,
  ["battle-scene"] = PlanRegistries.battleSceneLeafRefs,
  ["battle-evolution"] = PlanRegistries.evolutionLeafRefs,
  ["battle-presentation"] = PlanRegistries.battleGlobalLeafRefs,
  ["battle-trainer-picture"] = trainerPictureLeaves,
}

-- Families whose job depends on shared prerequisites first, then their leaves.
local PREREQUISITE_DEPENDENCIES = {
  ["party"] = {
    prerequisites = PlanRegistries.partyPrerequisiteRefs,
    leaves = PlanRegistries.partyLeafRefs,
    inventory = "source-plan",
  },
  ["mart"] = {
    prerequisites = PlanRegistries.martPrerequisiteRefs,
    leaves = PlanRegistries.martLeafRefs,
    inventory = "source-plan",
  },
  ["easy-chat"] = {
    prerequisites = PlanRegistries.easyChatPrerequisiteRefs,
    leaves = PlanRegistries.easyChatLeafRefs,
    inventory = "source-plan",
  },
  ["apricorn-box"] = {
    prerequisites = PlanRegistries.apricornPrerequisiteRefs,
    leaves = PlanRegistries.apricornLeafRefs,
  },
  ["pc"] = {
    prerequisites = pcPrerequisites,
    leaves = PlanRegistries.pcLeafRefs,
  },
  ["pokedex"] = {
    prerequisites = PlanRegistries.pokedexPrerequisiteRefs,
    leaves = PlanRegistries.pokedexLeafRefs,
    inventory = "source-plan",
  },
  ["alph-inscription"] = {
    prerequisites = PlanRegistries.screenPrerequisites("alph-inscription"),
    leaves = PlanRegistries.alphInscriptionLeafRefs,
  },
  ["alph-puzzle"] = {
    prerequisites = PlanRegistries.screenPrerequisites("alph-puzzle", "AlphPuzzleSources"),
    leaves = PlanRegistries.alphPuzzleLeafRefs,
    inventory = "source-plan",
  },
  ["berry-pots"] = {
    prerequisites = PlanRegistries.screenPrerequisites("berry-pots", "BerryPotsSources", { "items", "bag" }),
    leaves = PlanRegistries.berryPotsLeafRefs,
    inventory = "source-plan",
  },
  ["bug-contest-swap"] = {
    prerequisites = PlanRegistries.screenPrerequisites("bug-contest-swap", "BugContestSwapSources"),
    leaves = PlanRegistries.bugContestSwapLeafRefs,
    inventory = "source-plan",
  },
  ["unown-report"] = {
    prerequisites = PlanRegistries.screenPrerequisites("unown-report", "UnownReportSources"),
    leaves = PlanRegistries.unownReportLeafRefs,
    inventory = "source-plan",
  },
  ["voltorb-flip"] = {
    prerequisites = PlanRegistries.screenPrerequisites("voltorb-flip", "VoltorbFlipSources"),
    leaves = PlanRegistries.voltorbFlipLeafRefs,
    inventory = "source-plan",
  },
  ["safari-area-customizer"] = {
    prerequisites = PlanRegistries.screenPrerequisites("safari-area-customizer", "SafariAreaCustomizerSources"),
    leaves = PlanRegistries.safariAreaCustomizerLeafRefs,
    inventory = "source-plan",
  },
  ["safari-decoration"] = {
    prerequisites = PlanRegistries.screenPrerequisites(
      "safari-decoration",
      "SafariDecorationSources",
      { "safari-object-models" }
    ),
    leaves = PlanRegistries.safariDecorationLeafRefs,
    inventory = "source-plan",
  },
  ["pokegear"] = {
    prerequisites = PlanRegistries.pokegearPrerequisiteRefs,
    leaves = PlanRegistries.pokegearLeafRefs,
    inventory = "source-plan",
  },
}

local function idSet(ids)
  local set = {}
  for _, id in ipairs(ids) do
    set[id] = true
  end
  return set
end

-- Discovery inventories fold in once; the first adoption wins.
---@param kind string `source-plan` or `mon-layout`
---@param inventory table<string, unknown>
function Plan:adopt(kind, inventory)
  assert(kind == "source-plan" or kind == "mon-layout", "unsupported production inventory " .. tostring(kind))
  assert(type(inventory) == "table", "production inventory must be a table")
  if self.adopted[kind] == nil then
    self.adopted[kind] = inventory
  end
end

-- Membership sets over one inventory field, built on first use.
---@param inventoryName string
---@param field string
---@return table<unknown, boolean>
function Plan:_members(inventoryName, field)
  local key = inventoryName .. "." .. field
  local set = self._indexes[key]
  if set == nil then
    set = idSet(assert(self.adopted[inventoryName][field], "inventory lacks " .. key))
    self._indexes[key] = set
  end
  return set
end

---@class PlanCellIndex
---@field cells table<string, boolean> every cell key `matrixMemberId:index`
---@field groups table<integer, table<string, unknown>[]> cell groups by map
---@field matrices table<integer, table<string, unknown>> per matrix its cells by header and grid position

-- Matrix cell lookups for map closures: the cell groups of each map, and per
-- matrix its cells by header and by grid position.
---@return PlanCellIndex index
function Plan:_cellIndex()
  local index = self._indexes.cells
  if index ~= nil then
    return index
  end
  local source = self.adopted["source-plan"]
  local flat = {}
  for _, cell in ipairs(source.cells) do
    flat[cell.matrixMemberId .. ":" .. cell.index] = true
  end
  local groups, matrices = {}, {}
  for _, group in ipairs(source.mapCells) do
    local list = groups[group.mapId]
    if list == nil then
      list = {}
      groups[group.mapId] = list
    end
    list[#list + 1] = group
  end
  for _, matrix in ipairs(source.cellIndex or {}) do
    local byHeader, byPosition = {}, {}
    for _, cell in ipairs(matrix.cells) do
      flat[matrix.matrixMemberId .. ":" .. cell.index] = true
      local headerCells = byHeader[cell.mapHeaderId]
      if headerCells == nil then
        headerCells = {}
        byHeader[cell.mapHeaderId] = headerCells
      end
      headerCells[#headerCells + 1] = cell
      local position = cell.x .. ":" .. cell.z
      local here = byPosition[position]
      if here == nil then
        here = {}
        byPosition[position] = here
      end
      here[#here + 1] = cell
    end
    for _, cell in ipairs(matrix.safariVariants or {}) do
      flat[matrix.matrixMemberId .. ":" .. cell.index] = true
    end
    matrices[matrix.matrixMemberId] = { id = matrix.matrixMemberId, byHeader = byHeader, byPosition = byPosition }
  end
  index = { cells = flat, groups = groups, matrices = matrices }
  self._indexes.cells = index
  return index
end

-- The matrix cells that make up one map (every group the source inventory
-- lists for it), in inventory order.
---@param mapId integer
---@return table<string, unknown>[] cells
function Plan:mapGroupCells(mapId)
  local cells = {}
  for _, group in ipairs(self:_cellIndex().groups[mapId] or {}) do
    for _, cell in ipairs(group.cells) do
      cells[#cells + 1] = cell
    end
  end
  return cells
end

---@param mapId integer
---@return table[] children the cells a map's scene reads: its own plus the eight neighbours of its central cell
function Plan:_mapCells(mapId)
  local index = self:_cellIndex()
  local children, enrolled = {}, {}
  local function enroll(cell)
    local key = cell.matrixMemberId .. ":" .. cell.index
    if not enrolled[key] then
      enrolled[key] = true
      children[#children + 1] = self:reference("field-cell", cell)
    end
  end
  local groups = index.groups[mapId] or {}
  for _, group in ipairs(groups) do
    for _, cell in ipairs(group.cells) do
      enroll(cell)
    end
  end
  -- Scene topology also reads the eight neighbouring cells around the
  -- map's central cell in its matrix; those belong to adjacent maps.
  local matrix
  for _, group in ipairs(groups) do
    if group.cells[1] ~= nil then
      matrix = index.matrices[group.cells[1].matrixMemberId]
    end
  end
  local matching = matrix ~= nil and matrix.byHeader[mapId] or nil
  if matching == nil then
    return children
  end
  local centerCell = MapCellCenter.of(matching)
  for dz = -1, 1 do
    for dx = -1, 1 do
      if dx ~= 0 or dz ~= 0 then
        for _, cell in ipairs(matrix.byPosition[(centerCell.x + dx) .. ":" .. (centerCell.z + dz)] or {}) do
          enroll({ matrixMemberId = matrix.id, index = cell.index })
        end
      end
    end
  end
  return children
end

function Plan:reference(kind, selector)
  assert(FAMILIES[kind], "unknown production family " .. tostring(kind))
  assert(selector == nil or type(selector) == "table", "family selector must be a table")
  local result = { family = kind, selector = copy(selector or {}) }
  validateSelector(kind, result.selector)
  return result
end

-- The jobs one declared job waits for. Returns nil and the inventory name
-- when the closure cannot be named before that discovery inventory is adopted.
---@param ref table<string, unknown>
---@return table<string, unknown>[]? children
---@return string? missingInventory
function Plan:dependencies(ref)
  local family, selection = ref.family, ref.selector
  local source = self.adopted["source-plan"]
  local layout = self.adopted["mon-layout"]
  if family == "source-plan" then
    return {}
  end
  if family == "mon-layout" then
    return { self:reference("mon-catalog") }
  end
  if family == "map-data" then
    local known
    if source ~= nil then
      known = self:_members("source-plan", "mapIds")
    else
      known = self._indexes.supportedMaps
      if known == nil then
        known = idSet(require("romdump.src.config.MapSources").supportedMapIds())
        self._indexes.supportedMaps = known
      end
    end
    assert(known[selection.mapId], "unknown map-data selector")
    return {}
  end
  local needsSource = family == "field-cell"
    or family == "map"
    or family == "message-bank"
    or family == "message-summary"
    or family == "script-member"
    or family == "script-summary"
    or family == "audio-bank"
    or family == "audio-summary"
  if needsSource and source == nil then
    return nil, "source-plan"
  end
  local needsLayout = family == "mon-icon-page" or family == "mon-portrait-page" or family == "mon-summary"
  if needsLayout and layout == nil then
    return nil, "mon-layout"
  end
  if family == "field-cell" then
    assert(self:_cellIndex().cells[selection.matrixMemberId .. ":" .. selection.index], "unknown field-cell selector")
    return { self:reference("source-plan"), self:reference("field-cell-index") }
  end
  if family == "field-cell-index" or family == "world-catalog" then
    return { self:reference("source-plan") }
  end
  if family == "map" then
    assert(self:_members("source-plan", "mapIds")[selection.mapId], "unknown map selector")
    local children =
      { self:reference("source-plan"), self:reference("world-catalog"), self:reference("field-cell-index") }
    for _, cell in ipairs(self:_mapCells(selection.mapId)) do
      children[#children + 1] = cell
    end
    return children
  end
  if family == "message-bank" then
    assert(self:_members("source-plan", "messageBankIds")[selection.bankId], "unknown message-bank selector")
    return { self:reference("source-plan") }
  end
  if family == "message-summary" then
    local children = { self:reference("source-plan") }
    for _, id in ipairs(self.summaryBankIds or source.messageBankIds) do
      children[#children + 1] = self:reference("message-bank", { bankId = id })
    end
    return children
  end
  if family == "script-member" then
    assert(self:_members("source-plan", "scriptMemberIds")[selection.memberId], "unknown script-member selector")
    return { self:reference("source-plan") }
  end
  if family == "script-summary" then
    local children = { self:reference("source-plan") }
    for _, id in ipairs(source.scriptMemberIds) do
      children[#children + 1] = self:reference("script-member", { memberId = id })
    end
    return children
  end
  if family == "audio-bank" then
    assert(self:_members("source-plan", "audioBankIds")[selection.bankId], "unknown audio-bank selector")
    return { self:reference("source-plan") }
  end
  if family == "audio-catalog" then
    return { self:reference("source-plan") }
  end
  if family == "audio-summary" then
    local children = { self:reference("source-plan"), self:reference("audio-catalog") }
    for _, id in ipairs(source.audioBankIds) do
      children[#children + 1] = self:reference("audio-bank", { bankId = id })
    end
    return children
  end
  local leaves = LEAF_DEPENDENCIES[family]
  if leaves ~= nil then
    return leaves(self, selection)
  end
  local composite = PREREQUISITE_DEPENDENCIES[family]
  if composite ~= nil then
    if composite.inventory ~= nil and self.adopted[composite.inventory] == nil then
      return nil, composite.inventory
    end
    local children = composite.prerequisites(self)
    for _, leaf in ipairs(composite.leaves(self)) do
      children[#children + 1] = leaf
    end
    return children
  end
  if family == "follower-interactions" then
    -- The catalog leaf, plus the field-effects root whose follower-reaction
    -- definition files the catalog references.
    return { self:reference(FOLLOWER_INTERACTIONS_LEAF_NAME), self:reference("field-effects") }
  end
  if family == "actors" then
    return { self:reference(ACTORS_LEAF_NAME) }
  end
  if family == "new-game-init" then
    return { self:reference(NEW_GAME_INIT_LEAF_NAME) }
  end
  if family == "startup-loader" then
    return { self:reference(STARTUP_LOADER_LEAF_NAME) }
  end
  if family == "field-weather" then
    return {}
  end
  local children = {}
  if family == "field-ui-input-glyphs" then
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
  if family == "field-ui-start-menu-icons" then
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
  if family == "field-ui-start-menu-caller-bubble" then
    return {
      self:reference("field-ui-start-menu-caller-bubble-left"),
      self:reference("field-ui-start-menu-caller-bubble-right"),
      self:reference("field-ui-start-menu-caller-bubble-top"),
      self:reference("field-ui-start-menu-caller-bubble-bottom"),
    }
  end
  if family:sub(1, 21) == "field-ui-options-row-" and family:sub(-6) == "-stack" then
    local plate = family:sub(22, -7)
    local rowCount = plate == "frame" and 9 or 3
    children = {}
    for rowIndex = 1, rowCount do
      children[#children + 1] = self:reference(family:sub(1, -7) .. "-row-" .. rowIndex)
    end
    return children
  end
  if
    family == "field-ui-options-row-odd"
    or family == "field-ui-options-row-even"
    or family == "field-ui-options-row-frame"
  then
    return { self:reference(family .. "-stack") }
  end
  if family == "field-ui-options-chrome" then
    children = {}
    for slot = 0, 9 do
      children[#children + 1] = self:reference("field-ui-options-chrome-seq-" .. slot)
    end
    return children
  end

  local martBrowseCount = family:match("^mart%.browse%-(%d+)$")
  if martBrowseCount ~= nil then
    return { self:reference("mart.browse-" .. martBrowseCount .. "-overlay") }
  end

  if family == "easy-chat-data" then
    return { self:reference("mon-catalog") }
  end
  if family == "pokedex-data" then
    return { self:reference("mon-catalog") }
  end
  if family == "pokedex.footprint-atlas" then
    return { self:reference("pokedex-data"), self:reference("mon-catalog") }
  end

  if family == "battle-data" or family == "trainers" then
    return { self:reference("mon-catalog"), self:reference("items") }
  end
  if family == "encounters" then
    return { self:reference("mon-catalog") }
  end

  if family == "mon-icon-page" or family == "mon-portrait-page" then
    local field = family == "mon-icon-page" and "iconPageIds" or "portraitPageIds"
    assert(self:_members("mon-layout", field)[selection.pageId], "unknown mon page selector")
    return { self:reference("mon-layout") }
  end
  if family == "summary" then
    children[1] = self:reference("mon-catalog")
    children[2] = self:reference("mon-layout")
    for _, name in ipairs(SUMMARY_LEAF_NAMES) do
      children[#children + 1] = self:reference(name)
    end
    return children
  end
  if family == "summary.egg-f0" or family == "summary.egg-f1" then
    local Mons = require("romdump.src.build.recipes.Mons")
    local form = family == "summary.egg-f0" and 0 or 1
    return { self:reference("mon-portrait-visual", Mons.summaryEggSelector(form)) }
  end
  if family == "mon-summary" then
    children[1] = self:reference("source-plan")
    children[2] = self:reference("mon-catalog")
    children[3] = self:reference("mon-layout")
    for _, id in ipairs(layout.iconPageIds) do
      children[#children + 1] = self:reference("mon-icon-page", { pageId = id })
    end
    for _, id in ipairs(layout.portraitPageIds) do
      children[#children + 1] = self:reference("mon-portrait-page", { pageId = id })
    end
    return children
  end

  return {}
end

---@param family string
---@return boolean
function Plan:isFinalizer(family)
  return PlanFinalizers.builders[family] ~= nil
end

-- Walk the closure of `roots` in dependency order, handing out job
-- declarations in batches. Jobs the caller already declared are skipped
-- (and marked as declared as they are emitted), so several walks over
-- overlapping closures declare each job once. Each call returns
-- `batch, state[, inventory]`: state is "more", "done", or "blocked" when a
-- job needs a discovery inventory that is not adopted yet (resume the same
-- walk after `adopt`).
---@param roots table<string, unknown>[]
---@param declared table<string, boolean>
---@return fun(limit: integer): table<string, unknown>[], string, string?
function Plan:declarations(roots, declared)
  local stack, state, nextRoot = {}, {}, 1
  local function push(ref)
    local key = refKey(ref)
    if state[key] == "visiting" then
      error("production job graph contains a cycle at " .. key, 0)
    end
    if state[key] == nil and not declared[key] then
      state[key] = "visiting"
      stack[#stack + 1] = { ref = ref, key = key, position = 1 }
    end
  end
  local function nextBatch(limit)
    local batch = {}
    while #batch < limit do
      local frame = stack[#stack]
      if frame == nil then
        local root = roots[nextRoot]
        if root == nil then
          return batch, "done"
        end
        nextRoot = nextRoot + 1
        push(root)
      elseif frame.children == nil then
        local children, inventory = self:dependencies(frame.ref)
        if children == nil then
          return batch, "blocked", inventory
        end
        frame.children = children
      elseif frame.children[frame.position] ~= nil then
        local child = frame.children[frame.position]
        frame.position = frame.position + 1
        push(child)
      else
        stack[#stack] = nil
        state[frame.key] = "done"
        declared[frame.key] = true
        local job = { family = frame.ref.family, selector = frame.ref.selector, depends = frame.children }
        if PlanFinalizers.builders[frame.ref.family] ~= nil then
          job.finalizer = true
        end
        batch[#batch + 1] = job
      end
    end
    return batch, "more"
  end
  return nextBatch
end

-- The finalize payload of one declared finalizer job, built from its
-- committed dependencies through `reader` (`result`, `field`, `count`,
-- `leaf` over leaf families or references, and `inventory`).
---@param ref table<string, unknown>
---@param reader table<string, function>
---@return { records: table[], references: string[] } payload
function Plan:finalize(ref, reader)
  local build = assert(PlanFinalizers.builders[ref.family], "no finalizer for family " .. tostring(ref.family))
  return build(self, ref, reader)
end

-- Forced-rebuild omit refs for one root: root plus own leaves.
function Plan:forcedRebuildRefs(ref)
  return PlanRegistries.forcedRebuildRefs(self, ref)
end

local function parseList(entries)
  local roots = {}
  for _, entry in ipairs(entries) do
    roots[#roots + 1] = parseGlobal(entry)
  end
  return roots
end

local STATIC_MILESTONES = {
  bootstrap = { "field-font" },
  ["startup-loader"] = { "startup-loader" },
  ["startup-title"] = { "startup-title", "field-font" },
  ["field-planning"] = { "source-plan", "world-catalog", "field-cell-index" },
  ["field-runtime"] = FIELD_RUNTIME,
}

local MILESTONE_NAMES = {
  "bootstrap",
  "startup-loader",
  "startup-title",
  "startup-audio",
  "new-game-intro",
  "field-planning",
  "field-runtime",
  "first-play",
}

-- The audio banks that carry the named sequences (by id or symbol) plus
-- directly named banks, ascending.
local function audioBankRefs(self, source, references, direct)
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

local function introRoots(self, source)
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
  for _, ref in
    ipairs(
      audioBankRefs(
        self,
        source,
        { 2, "SEQ_GS_STARTING", "SEQ_GS_STARTING2", "SEQ_SE_DP_BOWA2", "SEQ_SE_DP_SELECT", "SEQ_SE_GS_HERO_SHUKUSHOU" },
        { 184 }
      )
    )
  do
    intro[#intro + 1] = ref
  end
  return intro
end

-- Milestone roots; the audio-bearing milestones need the source inventory.
---@param name string
---@return table<string, unknown>[]? roots
---@return string? missingInventory
function Plan:milestoneRoots(name)
  local static = STATIC_MILESTONES[name]
  if static ~= nil then
    return parseList(static)
  end
  local source = self.adopted["source-plan"]
  if source == nil then
    return nil, "source-plan"
  end
  if name == "startup-audio" then
    local roots = parseList({ "source-plan", "audio-catalog" })
    -- The title cry plays the standard cry sequence with the legendary's own
    -- bank, so it needs that sequence's bank and the species bank.
    local crySpeciesId = StartupSources.TITLE_RESOURCES[self.version.id].crySpeciesId
    for _, ref in
      ipairs(
        audioBankRefs(
          self,
          source,
          { "SEQ_GS_TITLE", "SEQ_GS_POKEMON_THEME", "SEQ_SE_DP_SELECT", "SEQ_PV" },
          { crySpeciesId }
        )
      )
    do
      roots[#roots + 1] = ref
    end
    return roots
  elseif name == "new-game-intro" then
    return introRoots(self, source)
  elseif name == "first-play" then
    local firstPlay, seen = {}, {}
    for _, list in ipairs({
      introRoots(self, source),
      parseList(STATIC_MILESTONES["field-planning"]),
      parseList(STATIC_MILESTONES["field-runtime"]),
    }) do
      for _, ref in ipairs(list) do
        local key = refKey(ref)
        if not seen[key] then
          seen[key] = true
          firstPlay[#firstPlay + 1] = ref
        end
      end
    end
    return firstPlay
  end
  error("unknown production milestone scope: " .. tostring(name), 0)
end

-- Both frozen scopes, once discovery has adopted both inventories; otherwise
-- nil and the references of the missing inventories.
---@return PortemonRuntimeScopes?
---@return table<string, unknown>[]? missing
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
  local milestones = {}
  for _, name in ipairs(MILESTONE_NAMES) do
    milestones[#milestones + 1] = { name = name, roots = assert(self:milestoneRoots(name)) }
  end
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
  return { milestones = milestones, complete = complete }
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
