-- Defines the strict project-owned GameSave record. The storage service owns
-- publication, GameSave owns envelope normalization and supported
-- migrations, and each runtime domain owner restores the nested state it
-- actually uses. Pure domain code.

local Errors = require("libs.errors.src.Errors")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")
local FieldTravelState = require("libs.hgss.src.field.FieldTravelState")
local PlayerData = require("libs.hgss.src.save.PlayerData")

local FashionCaseState = require("libs.hgss.src.save.FashionCaseState")
local MartSave = require("libs.hgss.src.save.MartSave")
local Mailbox = require("libs.hgss.src.save.Mailbox")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local FieldFriendshipSave = require("libs.hgss.src.save.FieldFriendshipSave")
local FieldPoisonSave = require("libs.hgss.src.save.FieldPoisonSave")
local SysInfoState = require("libs.hgss.src.save.SysInfoState")
local DaycareState = require("libs.hgss.src.save.DaycareState")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")
local PokeathlonSave = require("libs.hgss.src.save.PokeathlonSave")
local BerryPotsSave = require("libs.hgss.src.save.BerryPotsSave")
local BattleFrontierRecords = require("libs.hgss.src.save.BattleFrontierRecords")

local GameSave = {}

GameSave.SCHEMA = "g4-game-save-v25"
GameSave.LEGACY_V24_SCHEMA = "g4-game-save-v24"
GameSave.LEGACY_V23_SCHEMA = "g4-game-save-v23"
GameSave.LEGACY_V22_SCHEMA = "g4-game-save-v22"
GameSave.LEGACY_V21_SCHEMA = "g4-game-save-v21"
GameSave.LEGACY_V20_SCHEMA = "g4-game-save-v20"
GameSave.LEGACY_V19_SCHEMA = "g4-game-save-v19"
GameSave.LEGACY_V18_SCHEMA = "g4-game-save-v18"
GameSave.LEGACY_V17_SCHEMA = "g4-game-save-v17"
GameSave.LEGACY_V16_SCHEMA = "g4-game-save-v16"
GameSave.LEGACY_V15_SCHEMA = "g4-game-save-v15"
GameSave.LEGACY_V14_SCHEMA = "g4-game-save-v14"
GameSave.LEGACY_V13_SCHEMA = "g4-game-save-v13"
GameSave.LEGACY_V12_SCHEMA = "g4-game-save-v12"
GameSave.LEGACY_V11_SCHEMA = "g4-game-save-v11"
GameSave.LEGACY_V10_SCHEMA = "g4-game-save-v10"
GameSave.LEGACY_V9_SCHEMA = "g4-game-save-v9"
GameSave.LEGACY_V8_SCHEMA = "g4-game-save-v8"
GameSave.LEGACY_V7_SCHEMA = "g4-game-save-v7"
GameSave.LEGACY_V5_SCHEMA = "g4-game-save-v5"
GameSave.LEGACY_V6_SCHEMA = "g4-game-save-v6"

GameSave.MAX_PLAY_TIME_SECONDS = 999 * 60 * 60 + 59 * 60 + 59

local TOP_LEVEL_FIELDS = {
  avatar = true,
  audio = true,
  auxiliaryUi = true,
  bag = true,
  battleFrontier = true,
  battlePoints = true,
  berryPots = true,
  daycare = true,
  encounters = true,
  facing = true,
  fashionCase = true,
  fieldFriendship = true,
  fieldPoison = true,
  fieldTravel = true,
  followingMon = true,
  gymmick = true,
  hallOfFame = true,
  pokegear = true,
  pokeathlon = true,
  fieldX = true,
  fieldZ = true,
  gameStats = true,
  mapId = true,
  mart = true,
  mailbox = true,
  mons = true,
  playTimeSeconds = true,
  pokedex = true,
  playerData = true,
  photoAlbum = true,
  safari = true,
  saveId = true,
  schema = true,
  scripts = true,
  surfaceId = true,
  sysInfo = true,
  suppression = true,
  terrainDependencyHash = true,
  versionId = true,
  world = true,
  worldY = true,
  weatherId = true,
}

local function finite(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function integer(value)
  return finite(value) and value % 1 == 0
end

local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, child in pairs(value) do
    result[key] = deepCopy(child)
  end
  return result
end

local function safeComponent(value)
  return type(value) == "string" and value ~= "" and value:match("^[%w%-_]+$") ~= nil
end

local function validateSaveIdRaised(saveId)
  if not safeComponent(saveId) then
    Errors.raise(
      GameSaveErrors.GAME_SAVE_SAVE_ID_INVALID,
      "save id must be one safe path component",
      { saveId = saveId }
    )
  end
end

local function validateLegacyShape(record, schema)
  assert(type(record) == "table" and record.schema == schema, "legacy migration requires its declared schema")
  local allowed = {}
  for key, value in pairs(TOP_LEVEL_FIELDS) do
    if
      key ~= "fashionCase"
      and key ~= "mart"
      and key ~= "mailbox"
      and key ~= "photoAlbum"
      and key ~= "sysInfo"
      and key ~= "fieldPoison"
      and key ~= "fieldFriendship"
      and key ~= "gymmick"
      and key ~= "followingMon"
    then
      allowed[key] = value
    end
  end
  local required = {
    "saveId",
    "versionId",
    "playTimeSeconds",
    "mapId",
    "fieldX",
    "fieldZ",
    "worldY",
    "surfaceId",
    "terrainDependencyHash",
    "facing",
    "playerData",
    "world",
    "scripts",
    "auxiliaryUi",
    "audio",
    "mons",
    "bag",
  }
  if schema == "g4-game-save-v4" then
    required[#required + 1] = "fieldTravel"
  end
  for key in pairs(record) do
    if not allowed[key] then
      Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "legacy save has an unknown field", { field = key })
    end
  end
  for _, key in ipairs(required) do
    if record[key] == nil then
      Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "legacy save field is required", { bucket = key })
    end
  end
  for _, key in ipairs({ "playerData", "world", "scripts", "auxiliaryUi", "audio", "mons", "bag" }) do
    if type(record[key]) ~= "table" then
      Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "legacy save bucket must be a record", { bucket = key })
    end
  end
  if schema == "g4-game-save-v4" and type(record.fieldTravel) ~= "table" then
    Errors.raise(
      GameSaveErrors.GAME_SAVE_BUCKET_INVALID,
      "legacy save fieldTravel bucket is invalid",
      { bucket = "fieldTravel" }
    )
  end
end

-- Persistence routing for a current-schema record: only record identity (a
-- table), the current schema, the safe save id, and the safe version id
-- stay strict, since the store needs them to route and publish the save.
-- Every other value -- play time, coordinates, facing, avatar, weather,
-- nested buckets, unknown top-level fields -- passes through untouched for
-- its owning runtime domain or display metadata to validate on use.
-- Returns the record itself, never a normalized copy.
local function canonicalizeCurrent(record)
  if record.schema ~= GameSave.SCHEMA then
    Errors.raise(
      GameSaveErrors.GAME_SAVE_SCHEMA_UNSUPPORTED,
      "unsupported game save schema",
      { schema = record.schema }
    )
  end
  validateSaveIdRaised(record.saveId)
  if not safeComponent(record.versionId) then
    Errors.raise(
      GameSaveErrors.GAME_SAVE_VERSION_INVALID,
      "game save version is missing",
      { versionId = record.versionId }
    )
  end
  return record
end

-- Pure v3 -> v4 migration: copies every known field without mutating the
-- input, initializes the badge mask to zero (old profiles had no badge
-- owner, so no achievement is invented; the mask converts to the open
-- badge set at the v10 step), and falls back to the documented
-- mother-spawn respawn with no cave entrance. The result still passes
-- through canonical v4 validation afterwards; this step never repairs
-- malformed current data.
---@param record table<string, unknown> a v3 save record
---@return table<string, unknown> the migrated v4 record
function GameSave.migrateV3(record)
  validateLegacyShape(record, "g4-game-save-v3")
  assert(type(record.playerData) == "table", "GameSave.migrateV3 requires a playerData bucket")
  assert(type(record.playerData.profile) == "table", "GameSave.migrateV3 requires a player profile")
  local migrated = {}
  for key, value in pairs(record) do
    migrated[key] = value
  end
  local profile = {}
  for key, value in pairs(record.playerData.profile) do
    profile[key] = value
  end
  profile.badges = 0
  local playerData = {}
  for key, value in pairs(record.playerData) do
    playerData[key] = value
  end
  playerData.profile = profile
  migrated.playerData = playerData
  migrated.schema = "g4-game-save-v4"
  migrated.fieldTravel = { lastHealSpawn = FieldTravelState.DEFAULT_LAST_HEAL_SPAWN }
  return migrated
end

-- v4 saves predate the national Dex flag and the durable mart bucket.
-- Preserve the existing state and initialize only that master-era delta;
-- Fashion Case arrives through a later dedicated step.
---@param record table<string, unknown> a v4 save record
---@return table<string, unknown> the migrated master-era v5 record
function GameSave.migrateV4(record)
  validateLegacyShape(record, "g4-game-save-v4")
  assert(
    type(record.playerData) == "table" and type(record.playerData.profile) == "table",
    "v4 player data is required"
  )
  if record.fashionCase ~= nil or record.mart ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v4 save cannot contain v5 buckets", {})
  end
  local migrated = deepCopy(record)
  local profile = migrated.playerData.profile
  profile.nationalDex = false
  local mart = MartSave.empty()
  mart.schema = MartSave.LEGACY_V2_SCHEMA
  mart.aprijuice = nil
  migrated.mart = mart
  migrated.schema = GameSave.LEGACY_V5_SCHEMA
  return migrated
end

-- Pure v5 -> v6 conversion. Only the predecessor shape is checked: no
-- newer bucket may already be present and the migrated mons bucket must be
-- a record (its own migration reports malformed content). Nested state is
-- copied, never semantically rechecked.
function GameSave.migrateV5(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V5_SCHEMA, "GameSave.migrateV5 requires v5")
  if record.fashionCase ~= nil or record.mailbox ~= nil or record.photoAlbum ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v5 save cannot contain newer buckets", {})
  end
  if type(record.mons) ~= "table" then
    Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "v5 mons bucket is required for migration", {
      bucket = "mons",
    })
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V6_SCHEMA
  migrated.fashionCase = FashionCaseState.empty()
  local MonsSave = require("libs.mons.src.MonsSave")
  migrated.mons = MonsSave.migrateV1(migrated.mons)
  return migrated
end

-- Reconciles either independently published v6 layout into the v7 save.
-- Only the top-level layout shape is checked: exactly one of the two
-- published bucket groups must be present before the missing state is
-- initialized. Nested state is copied, never semantically rechecked.
function GameSave.migrateV6(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V6_SCHEMA, "GameSave.migrateV6 requires v6")
  local hasFashionCase = record.fashionCase ~= nil
  local hasMailbox = record.mailbox ~= nil
  local hasPhotoAlbum = record.photoAlbum ~= nil
  if hasFashionCase and not hasMailbox and not hasPhotoAlbum then
    -- Master layout: fashion case only.
  elseif not hasFashionCase and hasMailbox and hasPhotoAlbum then
    -- PC layout: mailbox and photo album only.
  else
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v6 save has an incomplete or mixed bucket layout", {})
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V7_SCHEMA
  migrated.fashionCase = migrated.fashionCase or FashionCaseState.empty()
  migrated.mailbox = migrated.mailbox or Mailbox.new():capture()
  migrated.photoAlbum = migrated.photoAlbum or PhotoAlbum.new():capture()
  return migrated
end

-- Pure v7 -> v8 conversion. Only the nested persisted-format delta is
-- applied: mons v2 and scripts v1 buckets normalize into their current
-- fingerprint-free shapes while every unrelated top-level field is
-- preserved byte-identically. Nested buckets already at their current
-- schemas pass through copied. No script quiescence is required: dropping
-- obsolete fingerprints never needs an empty continuation.
---@param record table<string, unknown> a v7 save record
---@return table<string, unknown> the migrated v8 record
function GameSave.migrateV7(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V7_SCHEMA, "GameSave.migrateV7 requires v7")
  if type(record.mons) ~= "table" or type(record.scripts) ~= "table" then
    Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "v7 mons and scripts buckets are required for migration", {})
  end
  assert(type(record.mons) == "table" and type(record.scripts) == "table", "v7 nested buckets are required")
  local MonsSave = require("libs.mons.src.MonsSave")
  local ScriptSave = require("libs.script.src.ScriptSave")
  local monsSchema = record.mons.schema
  local migratedMons
  if monsSchema == MonsSave.LEGACY_V3_SCHEMA then
    migratedMons = deepCopy(record.mons)
  elseif monsSchema == MonsSave.LEGACY_V2_SCHEMA then
    migratedMons = MonsSave.migrateV2(record.mons)
  else
    Errors.raise(
      GameSaveErrors.GAME_SAVE_BUCKET_INVALID,
      "v7 mons bucket schema is unsupported",
      { schema = monsSchema }
    )
    error("unreachable", 0)
  end
  local scriptsSchema = record.scripts.schema
  local migratedScripts
  if scriptsSchema == ScriptSave.SCHEMA_NAME then
    migratedScripts = deepCopy(record.scripts)
  elseif scriptsSchema == ScriptSave.LEGACY_SCHEMA_NAME then
    migratedScripts = ScriptSave.migrateV1(record.scripts)
  else
    Errors.raise(
      GameSaveErrors.GAME_SAVE_BUCKET_INVALID,
      "v7 scripts bucket schema is unsupported",
      { schema = scriptsSchema }
    )
    error("unreachable", 0)
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V8_SCHEMA
  migrated.mons = migratedMons
  migrated.scripts = migratedScripts
  return migrated
end

-- v8 profiles predate the Running Shoes flag and its auto-run lock: the step
-- initializes both to false and leaves every other field and bucket as it
-- was. The result still
-- passes canonical validation afterwards; this step never repairs malformed
-- current data.
-- The radio-card acquisition flag behind the companion migration: a set
-- flag proves the card, so only that bit is reconstructed. No source flag
-- proves a received Map Card, and no defeat or story flag invents optional
-- phone numbers, so those stay absent for explicit repair.
local RADIO_CARD_FLAG = 138

---@param world unknown
---@return boolean
local function hasRadioCardEvidence(world)
  if type(world) ~= "table" then
    return false
  end
  local flags = world.flags
  if type(flags) ~= "table" then
    return false
  end
  return flags[RADIO_CARD_FLAG] == true
end

-- Deterministic identity seed for the companion migration: a byte hash of
-- the save id, never host time, so the same predecessor always migrates
-- to the same daily identity.
---@param saveId unknown
---@return integer
local function migrationSeed(saveId)
  local text = type(saveId) == "string" and saveId or ""
  local hash = 0
  for index = 1, #text do
    hash = (hash * 31 + text:byte(index)) % 4294967296
  end
  return hash
end

-- Pure v8 -> v9 conversion. Copies every bucket without mutating the
-- input and creates the source-neutral companion bucket: empty contact
-- history, the base companion card, and only the radio bit when its
-- acquisition flag proves it. Nested buckets pass through to their owning
-- domains untouched; malformed current companion data is never repaired
-- here, only validated on restore.
---@param record table<string, unknown> a v8 save record
---@return table<string, unknown> the migrated v9 record
function GameSave.migrateV8(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V8_SCHEMA, "GameSave.migrateV8 requires v8")
  if type(record.playerData) ~= "table" or type(record.playerData.profile) ~= "table" then
    Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "v8 player profile is required for migration", {})
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V9_SCHEMA
  migrated.playerData.profile.runningShoes = false
  migrated.playerData.profile.runningShoesLock = false
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local gear = PokegearState.new({ seed = migrationSeed(record.saveId) }, nil)
  if hasRadioCardEvidence(record.world) then
    gear:registerCard("radio")
  end
  migrated.pokegear = gear:capture()
  return migrated
end

-- v9 profiles predate the saved rival name: the step gives them the
-- default a new game carries and leaves every other field and bucket as it
-- was. Malformed profiles are reported, never repaired.
---@param record table<string, unknown> a v9 save record
---@return table<string, unknown> the migrated v10 record
function GameSave.migrateV9(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V9_SCHEMA, "GameSave.migrateV9 requires v9")
  if type(record.playerData) ~= "table" or type(record.playerData.profile) ~= "table" then
    Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "v9 player profile is required for migration", {})
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V10_SCHEMA
  migrated.playerData.profile.rivalName = PlayerData.DEFAULT_RIVAL_NAME
  return migrated
end

-- v10 profiles carry badges as a retail 16-bit mask: the step converts
-- set bits to the canonical retail keys in native order and leaves every
-- other field and bucket as it was. Malformed profiles and masks are
-- reported, never repaired.
---@param record table<string, unknown> a v10 save record
---@return table<string, unknown> the migrated v11 record
function GameSave.migrateV10(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V10_SCHEMA, "GameSave.migrateV10 requires v10")
  if type(record.playerData) ~= "table" or type(record.playerData.profile) ~= "table" then
    Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "v10 player profile is required for migration", {})
  end
  local mask = record.playerData.profile.badges
  if
    type(mask) ~= "number"
    or mask ~= mask
    or mask == math.huge
    or mask == -math.huge
    or mask % 1 ~= 0
    or mask < 0
    or mask > 0xFFFF
  then
    Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "v10 player badges must be a 16-bit mask", {
      badges = mask,
    })
  end
  local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")
  local migrated = deepCopy(record)
  local badges = {}
  for index, key in ipairs(PlayerProgression.BADGE_ORDER) do
    if (math.floor(mask / (2 ^ (index - 1))) % 2) == 1 then
      badges[key] = true
    end
  end
  migrated.schema = GameSave.LEGACY_V11_SCHEMA
  migrated.playerData.profile.badges = badges
  return migrated
end

-- Pure v11 -> v12 conversion. Only the SysInfo mystery-gift delta is
-- applied: v11 records predate the durable flag, so they initialize it
-- inactive. Every other top-level field and nested bucket passes through
-- copied; malformed predecessors are reported, never repaired.
---@param record table<string, unknown> a v11 save record
---@return table<string, unknown> the migrated v12 record
function GameSave.migrateV11(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V11_SCHEMA, "GameSave.migrateV11 requires v11")
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V12_SCHEMA
  migrated.sysInfo = SysInfoState.empty()
  return migrated
end

-- Pure v12 -> v13 conversion. Only the field-poison step-counter delta is
-- applied: v12 records predate the overworld poison cadence, so they
-- initialize it on phase zero. Every other top-level field and nested
-- bucket passes through copied; malformed predecessors are reported,
-- never repaired.
---@param record table<string, unknown> a v12 save record
---@return table<string, unknown> the migrated v13 record
function GameSave.migrateV12(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V12_SCHEMA, "GameSave.migrateV12 requires v12")
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V13_SCHEMA
  migrated.fieldPoison = FieldPoisonSave.initial()
  return migrated
end

-- Pure v13 -> v14 conversion. Only the gym delta is applied: v13 records
-- predate every gym mechanism, so they initialize the single inactive union
-- and the clear follower inhibit bit. No badge, badge flag, or story flag is
-- inferred from either bucket, and every other field and bucket passes
-- through copied. A predecessor that already carries one of the new buckets
-- is malformed, not migrated.
---@param record table<string, unknown> a v13 save record
---@return table<string, unknown> the migrated v14 record
function GameSave.migrateV13(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V13_SCHEMA, "GameSave.migrateV13 requires v13")
  if record.gymmick ~= nil or record.followingMon ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v13 save cannot contain v14 buckets", {})
  end
  local GymMechanismState = require("libs.hgss.src.field.GymMechanismState")
  local FollowingMonState = require("libs.hgss.src.save.FollowingMonState")
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V14_SCHEMA
  migrated.gymmick = GymMechanismState.restore(nil):capture()
  migrated.followingMon = FollowingMonState.new():capture()
  return migrated
end

-- Pure v14 -> v15 conversion. Only the envelope moves: v14 records predate
-- the source roamer metadata inside the encounter bucket, whose own owner
-- migrates its stored state on restore without drawing a random value. Every
-- field and bucket passes through copied; a predecessor that already carries
-- a migrated encounter bucket is malformed, not silently re-migrated.
---@param record table<string, unknown> a v14 save record
---@return table<string, unknown> the migrated v15 record
function GameSave.migrateV14(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V14_SCHEMA, "GameSave.migrateV14 requires v14")
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V15_SCHEMA
  return migrated
end

-- Pure v15 -> v16 conversion. Only the Hall of Fame delta is applied: v15
-- records predate the recorded-clear history, so the step initializes the
-- empty current history and leaves every other field and bucket copied. The
-- nested SysInfo and game-stats buckets keep their stored shapes until their
-- own owners migrate them on restore, so no first-clear moment and no League
-- win is invented here. A predecessor that already carries a Hall of Fame
-- bucket is malformed, not silently re-migrated.
---@param record table<string, unknown> a v15 save record
---@return table<string, unknown> the migrated v16 record
function GameSave.migrateV15(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V15_SCHEMA, "GameSave.migrateV15 requires v15")
  if record.hallOfFame ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v15 save cannot contain a Hall of Fame bucket", {})
  end
  local HallOfFameState = require("libs.hgss.src.save.HallOfFameState")
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V16_SCHEMA
  migrated.hallOfFame = HallOfFameState.empty():capture()
  return migrated
end

-- Pure v16 -> v17 conversion. Only the Day Care delta is applied: v16 records
-- predate custody, so the step initializes the empty current Day Care and
-- leaves every other field and bucket copied. No parent, pending egg, cycle
-- progress, or gift identity is invented here, and the nested game-stats
-- bucket keeps its stored shape until its own owner migrates it on restore. A
-- predecessor that already carries a Day Care bucket is malformed, not
-- silently re-migrated.
---@param record table<string, unknown> a v16 save record
---@return table<string, unknown> the migrated v17 record
function GameSave.migrateV16(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V16_SCHEMA, "GameSave.migrateV16 requires v16")
  if record.daycare ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v16 save cannot contain a Day Care bucket", {})
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V17_SCHEMA
  migrated.daycare = DaycareState.initial()
  -- The nested statistics bucket advances with this envelope: its two Day Care
  -- counters arrive at zero, and the stored registration set rides along
  -- untouched for the runtime restore that validates it against the catalog.
  if type(migrated.gameStats) == "table" then
    local GameStatsSave = require("libs.hgss.src.save.GameStatsSave")
    migrated.gameStats = GameStatsSave.migrate(migrated.gameStats, nil)
  end
  return migrated
end

-- Pure v17 -> v18 conversion. Only the Battle Point wallet delta is applied:
-- v17 records predate the source wallet, so the step initializes the empty
-- balance from its own owner and advances the nested statistics bucket to its
-- two Point counters at zero. No point, spend, or Frontier challenge record is
-- invented. A predecessor that already carries a wallet is malformed, not
-- silently re-migrated.
---@param record table<string, unknown> a v17 save record
---@return table<string, unknown> the migrated v18 record
function GameSave.migrateV17(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V17_SCHEMA, "GameSave.migrateV17 requires v17")
  if record.battlePoints ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v17 save cannot contain a Battle Point wallet", {})
  end
  local BattlePointsState = require("libs.hgss.src.save.BattlePointsState")
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V18_SCHEMA
  migrated.battlePoints = BattlePointsState.new():capture()
  -- The nested statistics bucket advances with this envelope: its two Point
  -- counters arrive at zero and every earlier statistic rides along.
  if type(migrated.gameStats) == "table" then
    local GameStatsSave = require("libs.hgss.src.save.GameStatsSave")
    migrated.gameStats = GameStatsSave.migrate(migrated.gameStats, nil)
  end
  return migrated
end

-- Pure v18 -> v19 conversion. Only the saved Game Corner coin balance is
-- applied: v18 profiles predate the wallet, so the step initializes the empty
-- balance the source's Coins_Init writes on the canonical profile. No money,
-- savings, or points state is invented, and a predecessor that already carries
-- the coin field is malformed rather than silently re-migrated.
---@param record table<string, unknown> a v18 save record
---@return table<string, unknown> the migrated v19 record
function GameSave.migrateV18(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V18_SCHEMA, "GameSave.migrateV18 requires v18")
  local playerData = record.playerData
  if type(playerData) ~= "table" or type(playerData.profile) ~= "table" then
    Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "v18 save carries no player profile", {
      bucket = "playerData",
    })
  end
  ---@cast playerData table<string, unknown>
  local profile = playerData.profile --[[@as table<string, unknown>]]
  if profile.coins ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v18 profile cannot contain a coin balance", {})
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V19_SCHEMA
  local migratedProfile = assert(migrated.playerData --[[@as table]]).profile --[[@as table<string, unknown>]]
  migratedProfile.coins = 0
  return migrated
end

-- Pure v19 -> v20 conversion. Only the walking-friendship counter delta is
-- applied: v19 records predate the retail 128-step whole-party friendship
-- tick, so the step initializes its counter on phase zero. Every other
-- top-level field and nested bucket passes through copied; a predecessor
-- that already carries a friendship counter is malformed, not migrated.
---@param record table<string, unknown> a v19 save record
---@return table<string, unknown> the migrated v20 record
function GameSave.migrateV19(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V19_SCHEMA, "GameSave.migrateV19 requires v19")
  if record.fieldFriendship ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v19 save cannot contain a friendship counter", {})
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V20_SCHEMA
  migrated.fieldFriendship = FieldFriendshipSave.initial()
  return migrated
end

-- Pure v20 -> v21 conversion. Only the party custody rows and Aprijuice
-- mixer deltas are applied: the mons bucket advances v3 -> v4 with one
-- zero row per occupant, and the mart bucket advances to v3 with an
-- empty mixer record (a legacy v1 mart bucket first takes its v2 Kurt-era
-- fields at zero). This is a shape upgrade only, with no catalog read:
-- each nested owner validates its own state on restore. Recognized
-- bucket shapes advance; absent or successor buckets pass through
-- copied, and the source record is never mutated.
---@param record table<string, unknown> a v20 save record
---@return table<string, unknown> the migrated v21 record
function GameSave.migrateV20(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V20_SCHEMA, "GameSave.migrateV20 requires v20")
  local MonsSave = require("libs.mons.src.MonsSave")
  local migrated = deepCopy(record)
  if type(migrated.mons) == "table" and migrated.mons.schema == MonsSave.LEGACY_V3_SCHEMA then
    migrated.mons = MonsSave.migrateV3(migrated.mons)
  end
  if type(migrated.mart) ~= "table" then
    migrated.schema = GameSave.LEGACY_V21_SCHEMA
    return migrated
  end
  -- A legacy mart payload carrying mixer state would lose it to the
  -- empty record this step installs: only the exact empty placeholder
  -- migrates losslessly; carried state refuses as malformed instead.
  if migrated.mart.aprijuice ~= nil then
    local function sameValue(left, right)
      if type(left) ~= type(right) then
        return false
      end
      if type(left) ~= "table" then
        return left == right
      end
      for key, value in pairs(left) do
        if not sameValue(value, right[key]) then
          return false
        end
      end
      for key in pairs(right) do
        if left[key] == nil then
          return false
        end
      end
      return true
    end
    if not sameValue(migrated.mart.aprijuice, MartSave.emptyJuice()) then
      Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v20 save mart bucket cannot carry aprijuice state", {})
    end
  end
  if migrated.mart.schema == MartSave.LEGACY_V1_SCHEMA then
    if migrated.mart.apricornDayOrdinal == nil then
      migrated.mart.apricornDayOrdinal = 0
    end
    if migrated.mart.apricornHarvestedMask == nil then
      migrated.mart.apricornHarvestedMask = 0
    end
    migrated.mart.schema = MartSave.V3_SCHEMA
    migrated.mart.aprijuice = MartSave.emptyJuice()
  elseif migrated.mart.schema == MartSave.LEGACY_V2_SCHEMA then
    migrated.mart.schema = MartSave.V3_SCHEMA
    migrated.mart.aprijuice = MartSave.emptyJuice()
  end
  migrated.schema = GameSave.LEGACY_V21_SCHEMA
  return migrated
end

-- Pure v21 -> v22 conversion. Only the solo Safari bucket delta is
-- applied: the bucket initializes from its owning module under the saved
-- trainer seed, which selects the source default layout. Every other
-- top-level field and nested bucket passes through copied, the source
-- record is never mutated, and a predecessor that already carries a safari
-- bucket is malformed rather than silently re-migrated. Nested rows and
-- juice keep their exact v21 shapes until their own owners validate them.
---@param record table<string, unknown> a v21 save record
---@return table<string, unknown> the migrated v22 record
function GameSave.migrateV21(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V21_SCHEMA, "GameSave.migrateV21 requires v21")
  if record.safari ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v21 save cannot contain a safari bucket", {})
  end
  if
    type(record.playerData) ~= "table"
    or type(record.playerData.profile) ~= "table"
    or not integer(record.playerData.profile.trainerId)
    or record.playerData.profile.trainerId < 0
  then
    Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, "v21 save carries no trainer seed", {
      bucket = "playerData",
    })
  end
  local trainerSeed = record.playerData.profile.trainerId --[[@as integer]]
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V22_SCHEMA
  migrated.safari = SafariZoneSave.initial(trainerSeed)
  return migrated
end

-- Pure v22 -> v23 conversion. Only the solo Pokeathlon achievements
-- delta is applied: the bucket initializes in its native empty state
-- and every other field and bucket passes through copied, including the
-- Athlete Point wallet and the safari bucket. The source record is never
-- mutated, and a predecessor that already carries an achievements bucket
-- is malformed rather than silently re-migrated.
---@param record table<string, unknown> a v22 save record
---@return table<string, unknown> the migrated v23 record
function GameSave.migrateV22(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V22_SCHEMA, "GameSave.migrateV22 requires v22")
  if record.pokeathlon ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v22 save cannot contain a pokeathlon bucket", {})
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V23_SCHEMA
  migrated.pokeathlon = PokeathlonSave.initial()
  return migrated
end

-- Pure v23 -> v24 conversion. Only the berry pot delta is applied: v23
-- records predate the four-pot domain, so they receive its untouched
-- initial bucket and every other field and bucket passes through copied,
-- including the achievements and safari buckets. The source record is
-- never mutated, and a predecessor that already carries a pot bucket is
-- malformed rather than silently re-migrated. The nested statistics
-- bucket keeps its stored shape until its own owner migrates it on
-- restore.
---@param record table<string, unknown> a v23 save record
---@return table<string, unknown> the migrated v24 record
function GameSave.migrateV23(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V23_SCHEMA, "GameSave.migrateV23 requires v23")
  if record.berryPots ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v23 save cannot contain a berry pot bucket", {})
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.LEGACY_V24_SCHEMA
  migrated.berryPots = BerryPotsSave.initial()
  return migrated
end

-- Pure v24 -> v25 conversion. Only the Battle Frontier record delta is
-- applied: v24 records predate the five Trainer Card star counters, so
-- they receive the owner's untouched initial bucket and every other field
-- and bucket passes through copied. The source record is never mutated,
-- and a predecessor that already carries the bucket is malformed rather
-- than silently re-migrated.
---@param record table<string, unknown> a v24 save record
---@return table<string, unknown> the migrated v25 record
function GameSave.migrateV24(record)
  assert(type(record) == "table" and record.schema == GameSave.LEGACY_V24_SCHEMA, "GameSave.migrateV24 requires v24")
  if record.battleFrontier ~= nil then
    Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "v24 save cannot contain a Battle Frontier record bucket", {})
  end
  local migrated = deepCopy(record)
  migrated.schema = GameSave.SCHEMA
  migrated.battleFrontier = BattleFrontierRecords.new():bucket()
  return migrated
end

-- The ordered migration registry is the sole authority for which schemas
-- are supported and how historical records advance: metadata recognition
-- and normalization dispatch both derive from it, so neither keeps its
-- own schema list. Each entry names the predecessor schema and the
-- public migration step that advances it; a step's expected successor
-- is the next entry's schema, or the current schema for the last step.
-- Adding a schema version means defining its step above, registering it
-- here in order, and bumping SCHEMA. The registry is validated at load:
-- a duplicate predecessor, a missing step, or a chain that does not end
-- exactly at the current schema is a programming error, never a silently
-- skipped migration.
local MIGRATIONS = {
  { schema = "g4-game-save-v3", migrate = "migrateV3" },
  { schema = "g4-game-save-v4", migrate = "migrateV4" },
  { schema = GameSave.LEGACY_V5_SCHEMA, migrate = "migrateV5" },
  { schema = GameSave.LEGACY_V6_SCHEMA, migrate = "migrateV6" },
  { schema = GameSave.LEGACY_V7_SCHEMA, migrate = "migrateV7" },
  { schema = GameSave.LEGACY_V8_SCHEMA, migrate = "migrateV8" },
  { schema = GameSave.LEGACY_V9_SCHEMA, migrate = "migrateV9" },
  { schema = GameSave.LEGACY_V10_SCHEMA, migrate = "migrateV10" },
  { schema = GameSave.LEGACY_V11_SCHEMA, migrate = "migrateV11" },
  { schema = GameSave.LEGACY_V12_SCHEMA, migrate = "migrateV12" },
  { schema = GameSave.LEGACY_V13_SCHEMA, migrate = "migrateV13" },
  { schema = GameSave.LEGACY_V14_SCHEMA, migrate = "migrateV14" },
  { schema = GameSave.LEGACY_V15_SCHEMA, migrate = "migrateV15" },
  { schema = GameSave.LEGACY_V16_SCHEMA, migrate = "migrateV16" },
  { schema = GameSave.LEGACY_V17_SCHEMA, migrate = "migrateV17" },
  { schema = GameSave.LEGACY_V18_SCHEMA, migrate = "migrateV18" },
  { schema = GameSave.LEGACY_V19_SCHEMA, migrate = "migrateV19" },
  { schema = GameSave.LEGACY_V20_SCHEMA, migrate = "migrateV20" },
  { schema = GameSave.LEGACY_V21_SCHEMA, migrate = "migrateV21" },
  { schema = GameSave.LEGACY_V22_SCHEMA, migrate = "migrateV22" },
  { schema = GameSave.LEGACY_V23_SCHEMA, migrate = "migrateV23" },
  { schema = GameSave.LEGACY_V24_SCHEMA, migrate = "migrateV24" },
}

local MIGRATION_BY_SCHEMA = {}
assert(#MIGRATIONS > 0, "GameSave migration registry must not be empty")
local seenSuccessors = {}
for index, step in ipairs(MIGRATIONS) do
  assert(type(step.schema) == "string" and step.schema ~= "", "migration registry entry requires a predecessor schema")
  assert(
    type(step.migrate) == "string" and type(GameSave[step.migrate]) == "function",
    "migration registry entry for " .. step.schema .. " requires a step"
  )
  assert(step.schema ~= GameSave.SCHEMA, "the current schema " .. step.schema .. " has no migration step")
  assert(MIGRATION_BY_SCHEMA[step.schema] == nil, "duplicate migration registry entry for " .. step.schema)
  local nextStep = MIGRATIONS[index + 1]
  local successor = nextStep ~= nil and nextStep.schema or GameSave.SCHEMA
  assert(successor ~= step.schema, "migration for " .. step.schema .. " cannot succeed itself")
  assert(seenSuccessors[successor] == nil, "migration registry produces " .. tostring(successor) .. " twice")
  seenSuccessors[successor] = true
  MIGRATION_BY_SCHEMA[step.schema] = { successor = successor, migrate = step.migrate }
end
assert(seenSuccessors[GameSave.SCHEMA] == true, "migration registry must end at the current schema")

---@param schema unknown
---@return boolean
local function isSupportedSchema(schema)
  return schema == GameSave.SCHEMA or MIGRATION_BY_SCHEMA[schema] ~= nil
end

-- Advances a record from any supported schema to the current one by
-- running each registered step exactly once, in registry order, and
-- verifying that every step produces its expected successor schema. An
-- unregistered schema is unsupported; a step that misses its successor
-- is a broken chain and is reported instead of being skipped or looped.
-- A current record returns itself untouched.
---@param record table<string, unknown>
---@return table<string, unknown>
local function migrateToCurrent(record)
  local current = record
  local visited = {}
  while current.schema ~= GameSave.SCHEMA do
    local step = MIGRATION_BY_SCHEMA[current.schema]
    if step == nil then
      Errors.raise(
        GameSaveErrors.GAME_SAVE_SCHEMA_UNSUPPORTED,
        "unsupported game save schema",
        { schema = current.schema }
      )
    end
    assert(step ~= nil)
    if visited[current.schema] then
      Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "migration chain revisits a schema", {
        schema = current.schema,
      })
    end
    visited[current.schema] = true
    local migrated = GameSave[step.migrate](current)
    if type(migrated) ~= "table" or migrated.schema ~= step.successor then
      Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "migration did not produce its expected successor schema", {
        schema = current.schema,
        expectedSchema = step.successor,
        actualSchema = type(migrated) == "table" and migrated.schema or nil,
      })
    end
    current = migrated
  end
  return current
end

---@param saveId string
---@return boolean|nil, Errors.Error?
function GameSave.validateSaveId(saveId)
  local ok, result = pcall(validateSaveIdRaised, saveId)
  if ok then
    return true
  end
  if Errors.is(result) then
    return nil, result --[[@as Errors.Error]]
  end
  error(result)
end

-- Read-only display envelope for menu listing: save schema/id/version, the
-- display profile name and the integral bounded play time. It performs no
-- generated-cache lookup and implies no semantic validity; a listed record

-- is not thereby loadable. Never throws a validation failure: malformed

-- input returns a structured error instead.
---@param record unknown
---@return table<string, unknown>|nil, Errors.Error?
function GameSave.metadata(record)
  local ok, envelopeOrError = pcall(function()
    if type(record) ~= "table" then
      Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "game save must be a table", {})
    end
    assert(type(record) == "table")
    if not isSupportedSchema(record.schema) then
      Errors.raise(
        GameSaveErrors.GAME_SAVE_SCHEMA_UNSUPPORTED,
        "unsupported game save schema",
        { schema = record.schema }
      )
    end
    validateSaveIdRaised(record.saveId)
    if not safeComponent(record.versionId) then
      Errors.raise(
        GameSaveErrors.GAME_SAVE_VERSION_INVALID,
        "game save version is missing",
        { versionId = record.versionId }
      )
    end
    if
      not integer(record.playTimeSeconds)
      or record.playTimeSeconds < 0
      or record.playTimeSeconds > GameSave.MAX_PLAY_TIME_SECONDS
    then
      Errors.raise(
        GameSaveErrors.GAME_SAVE_PLAY_TIME_INVALID,
        "game save play time exceeds 999:59:59",
        { playTimeSeconds = record.playTimeSeconds }
      )
    end
    local playerData = record.playerData
    if type(playerData) ~= "table" then
      Errors.raise(
        GameSaveErrors.GAME_SAVE_BUCKET_INVALID,
        "game save playerData bucket is required",
        { bucket = "playerData" }
      )
    end
    local profile = playerData.profile
    if type(profile) ~= "table" or type(profile.name) ~= "string" or profile.name == "" then
      Errors.raise(
        GameSaveErrors.GAME_SAVE_BUCKET_INVALID,
        "game save display profile name is required",
        { bucket = "playerData.profile" }
      )
    end
    return {
      saveId = record.saveId,
      versionId = record.versionId,
      playerData = { profile = { name = profile.name } },
      playTimeSeconds = record.playTimeSeconds,
    }
  end)
  if ok then
    return envelopeOrError
  end
  if Errors.is(envelopeOrError) then
    return nil, envelopeOrError --[[@as Errors.Error]]
  end
  error(envelopeOrError)
end

-- Normalizes any supported save record into the current schema: supported
-- historical records migrate forward in order, then only persistence
-- routing identity is checked (table record, current schema, safe save id,
-- safe version id). Play time, coordinates, facing, avatar, weather, nested
-- buckets, and unknown top-level fields pass through to their owning
-- runtime domains untouched. This boundary performs no generated-cache
-- lookup and implies no semantic validity beyond routing. Never throws a
-- validation failure: malformed input returns a structured error instead.
---@param record table<string, unknown>
---@return table<string, unknown>|nil, Errors.Error?
function GameSave.normalize(record)
  local ok, result = pcall(function()
    if type(record) ~= "table" then
      Errors.raise(GameSaveErrors.GAME_SAVE_INVALID, "game save must be a table", {})
    end
    assert(type(record) == "table")
    return canonicalizeCurrent(migrateToCurrent(record))
  end)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result --[[@as Errors.Error]]
  end
  error(result)
end

return GameSave
