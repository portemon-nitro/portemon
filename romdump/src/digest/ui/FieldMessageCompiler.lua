-- Compiles source-referenced HGSS message banks into compact indexed binary
-- bank payloads (FieldMessageAsset). Each bank member is validated and
-- decrypted by FieldMessageBank (Decrypt1/Decrypt2) and then tokenized by
-- FieldMessageTokenizer; the normalized token stream is encoded once into the
-- final bytes and no expanded bank survives the call. Bank selection comes
-- from frozen map and script references; static font configuration remains in
-- FieldMessages.

local Errors = require("libs.errors.src.Errors")
local Hashing = require("romdump.src.digest.Hashing")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local FieldMessageTokenizer = require("romdump.src.digest.ui.FieldMessageTokenizer")
local FieldMessageAsset = require("libs.assets.src.field.FieldMessageAsset")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local MenuProtocol = require("libs.assets.src.MenuProtocol")
local charmap = require("romdump.src.catalog.hgss.charmap")
local MapCatalog = require("romdump.src.digest.map.MapCatalog")
local ScriptMembers = require("romdump.src.catalog.hgss.script_members")
local manifest = require("romdump.src.config.FieldMessages")
local BattleSources = require("romdump.src.config.BattleSources")

-- Oak's scripted opening introduction reads its dialogue directly from this
-- bank (game/hgss/src/newgame/OakIntroComposition.lua). The opening script bank is
-- not an ordinary field script bank, so it has no `sScriptBankMapping` entry
-- and no map header references it either; it must be listed explicitly.
local OAK_INTRO_MESSAGE_BANK = 219

-- The opposite protagonist's canonical name bank: the field
-- name-resolution boundary reads it through the player gender
-- (`BufferFriendsName`), so no map header or script bank entry references
-- it either; it must be listed explicitly.
local OPPOSITE_PROTAGONIST_NAME_BANK = 445
local BLACKOUT_MESSAGE_BANK = 203
local APRICORN_BOX_MESSAGE_BANK = 21

-- The naming screen reads the default name its empty-entry case stores
-- straight from its own bank: `NamingScreen_SetDefaultName` in
-- src/naming_screen.c resolves FIRST_DEFAULT_NAME_RIVAL (row 84 under
-- HEARTGOLD, row 85 otherwise). No map header or script bank references
-- bank 254, so it must be listed explicitly.
local NAMING_SCREEN_MESSAGE_BANK = 254

---@class FieldMessageCompiler.Bank
---@field bankId integer
---@field messageCount integer
---@field messages table<integer, { tokens: FieldMessageText.Token[] }>

---@class FieldMessageCompiler.Bundle
---@field marker string
---@field index FieldMessageCache.Index
---@field banks table<integer, love.Data>
---@field dependencies FieldMessageCompiler.Dependencies

---@class FieldMessageCompiler.BankBundle
---@field bankId integer
---@field data love.Data
---@field marker string
---@field dependencies FieldMessageCompiler.Dependencies

---@class FieldMessageCompiler.Dependencies
---@field cacheFormat string
---@field charmapVersion string
---@field manifestSchema string
---@field versionRomSha1 string
---@field messageNarc FieldMessageCompiler.NarcIdentity

---@class FieldMessageCompiler.NarcIdentity
---@field symbol string
---@field alias string
---@field narcId integer
---@field fileId integer
---@field path string
---@field sha1 string

---@class FieldMessageCompiler.Session
---@field compileBank FieldMessageCompiler.CompileBank
---@field close FieldMessageCompiler.CloseSession

---@alias FieldMessageCompiler.CompileBank fun(self: FieldMessageCompiler.Session, bankId: integer): FieldMessageCompiler.BankBundle?, Errors.Error?
---@alias FieldMessageCompiler.CloseSession fun(self: FieldMessageCompiler.Session)

local FieldMessageCompiler = {}

-- The charmap catalog identity. Implementation freshness belongs to the
-- producer fingerprint.
FieldMessageCompiler.CHARMAP_VERSION = "hgss-charmap-v1"

local function must(value, err)
  if value == nil then
    error(err)
  end
  return value
end

local function loadSource(romFs, sha1hex)
  local archiveInfo = romFs:resolvedNarc("messages")
  if not archiveInfo then
    Errors.raise("ROMFS_NARC_UNRESOLVED", "messages NARC is unavailable", { name = "messages" })
  end
  local archiveBytes = must(romFs:read(archiveInfo.fileId))
  local archive = must(romFs:openNarc("messages"))
  return {
    archive = archive,
    archiveInfo = archiveInfo,
    archiveSha1 = sha1hex(archiveBytes),
  }
end

local function compileBank(source, bankId, sha1hex)
  local memberBytes = must(source.archive:readMember(bankId))
  local bank = must(FieldMessageBank.decode(memberBytes, {
    label = "msgdata-member-" .. bankId,
    messageId = bankId,
  }))
  local memberSha1 = sha1hex(memberBytes)

  -- One transient normalized bank in the encoder's input shape: no display
  -- text, no second copy of a message. The compact payload is the only
  -- representation that leaves this call.
  local messages = {}
  for index = 0, bank.messageCount - 1 do
    local message = bank.messages[index + 1]
    local tokens, tokenizeErr = FieldMessageTokenizer.tokenize(message.raw, charmap, {
      bankId = bankId,
      messageId = index,
    })
    if not tokens then
      tokenizeErr = assert(tokenizeErr)
      tokenizeErr.context = tokenizeErr.context or {}
      tokenizeErr.context.bankId = bankId
      tokenizeErr.context.messageId = index
      error(tokenizeErr)
    end
    messages[index] = { tokens = tokens }
  end

  local normalized = { bankId = bankId, messageCount = bank.messageCount, messages = messages }
  local size = FieldMessageAsset.encodedSize(normalized)
  local data = love.data.newByteData(size)
  local pointer = assert(data:getFFIPointer(), "compact message bank Data has no FFI pointer")
  local written = FieldMessageAsset.encodeInto(normalized, pointer, size)
  assert(written == size, "compact message encoding wrote " .. written .. " of " .. size .. " bytes")
  return data, memberSha1
end

---@param bankId unknown
local function checkBankId(bankId)
  assert(type(bankId) == "number" and bankId >= 0 and bankId % 1 == 0, "bankId must be a non-negative integer")
end

local function bankDependencies(source, romFs, bankId, memberSha1)
  return {
    cacheFormat = FieldMessageCache.FORMAT,
    charmapVersion = FieldMessageCompiler.CHARMAP_VERSION,
    manifestSchema = manifest.schema,
    versionRomSha1 = romFs:metadata().sha1,
    messageNarc = {
      symbol = source.archiveInfo.symbol,
      alias = source.archiveInfo.alias,
      narcId = source.archiveInfo.narcId,
      fileId = source.archiveInfo.fileId,
      path = source.archiveInfo.path,
      sha1 = source.archiveSha1,
    },
    ["bank" .. bankId .. "MemberSha1"] = memberSha1,
  }
end

-- Returns every source-referenced message bank in stable order. Map headers and
-- script members can both reference the same bank, so the set is deduplicated
-- before it is converted to the public array.
---@return integer[]
function FieldMessageCompiler.requiredBankIds()
  local set = {}
  for map in MapCatalog.all() do
    local bankId = assert(map.messageMemberId)
    assert(type(bankId) == "number" and bankId >= 0 and bankId % 1 == 0)
    set[bankId] = true
  end
  for _, bankId in pairs(ScriptMembers.banks) do
    assert(type(bankId) == "number" and bankId >= 0 and bankId % 1 == 0)
    set[bankId] = true
  end
  -- The source script corpus addresses this global list-menu bank through a
  -- runtime protocol constant rather than a map-header association.
  set[MenuProtocol.STANDARD_MESSAGE_BANK] = true
  set[MenuProtocol.START_MENU_MESSAGE_BANK] = true
  set[OAK_INTRO_MESSAGE_BANK] = true
  set[OPPOSITE_PROTAGONIST_NAME_BANK] = true
  -- The rival naming screen defaults an empty entry from this bank row.
  set[NAMING_SCREEN_MESSAGE_BANK] = true
  -- Follower reaction text is addressed directly by the retail overlay; the
  -- fishing rod prints its results from the same bank.
  set[40] = true
  -- GetItemUseErrorMessage reads the Bag bank's bike and escort refusals.
  set[10] = true
  set[265] = true
  set[BLACKOUT_MESSAGE_BANK] = true
  -- GetStdMsgNaix loads one of these msgdata banks by immediate std index
  -- (day-of-week siblings, field moves, Cameron, pokemart and various
  -- shops); the companion MsgBoxExtern then shows a message from the bank
  -- held in the destination variable. Source authority: pokeheartgold
  -- src/field/scrcmd_message.c gScriptStdMsgBanks. Bank 211 already rides
  -- a member association; the rest are listed explicitly.
  set[752] = true
  set[211] = true
  set[30] = true
  set[435] = true
  -- The common receive-accessory / receive-background std scripts print
  -- the dress-up fashion messages from banks 216-218 (src/message_format.c
  -- reads NARC_msg_msg_0216_bin for fashion names, _0217_bin for the
  -- article form, and _0218_bin for contest background names), which no
  -- map header or script-member association names.
  set[216] = true
  set[217] = true
  set[218] = true
  -- Trainer field speech is addressed by trainer/message-kind pair rather than
  -- any map header or script bank (src/trainer_data.c::GetTrainerMessageByIdPair
  -- reads msgdata bank 728 through the trainer message table).
  set[BattleSources.trainerFieldMessages.messageBank] = true
  -- Apricorn Box labels are addressed directly by the generated source manifest.
  set[APRICORN_BOX_MESSAGE_BANK] = true
  -- The Unown Report book prints bank 1 (title, cover, footer,
  -- research pages, and form names by native id), addressed by
  -- the overlay-113 task rather than any map header or script
  -- association.
  set[1] = true
  -- The field's type-name buffer reads msgdata bank 735 by native type identity
  -- (src/message_format.c::BufferTypeName, reached by ScrCmd_BufferTypeName),
  -- so the bank carries no map header or script association.
  set[735] = true
  -- The Kurt confirm header pluralizes through bank 224
  -- (BufferItemNamePlural, ItemSources.messageBanks.namePlural), addressed
  -- by native item identity rather than any map header or script bank.
  set[224] = true
  -- Per-caller phone greeting banks ride the same demandable pipeline as
  -- the radio broadcast banks above: each phonebook contact's script
  -- messages live in the contact's own bank behind GetPhoneMessageGmm,
  -- addressed through the compiled pokegear catalog rather than any map
  -- header or field script bank. The Oak opening bank above is the
  -- precedent for explicitly listing such code-addressed banks here.
  local PokegearSources = require("romdump.src.config.PokegearSources")
  for _, bankId in ipairs(PokegearSources.phoneMessageBankIds()) do
    set[bankId] = true
  end
  -- The twelve radio broadcast banks (409-420) are addressed only by
  -- the radio show sources (pokegear_radio shows/*.c load
  -- NARC_msg_msg_0409_bin through _0420_bin); no map header or field
  -- script bank names them.
  for bankId = 409, 420 do
    set[bankId] = true
  end
  -- The generic time-of-day phone greeting lives in bank 640 behind
  -- the source sGreetingMsgIDs table, addressed through the contact
  -- greeting set rather than any caller bank.
  set[640] = true
  set[PokegearSources.phoneClassLabels.specialBank] = true
  set[PokegearSources.phoneClassLabels.trainerBank] = true
  set[PokegearSources.phoneClassLabels.landmarkBank] = true
  set[PokegearSources.phoneClassLabels.landmarkFallbackBank] = true
  -- The region map prints its panel text and Fly prompts from this bank.
  set[PokegearSources.regionMapMessageBank] = true
  -- The setup card reads its CHANGE/QUIT context labels from this bank.
  set[PokegearSources.configureMessageBank] = true
  -- Word-command text reads its code-addressed banks through the script
  -- host: the fixed-phrase pair, the raw Frontier intro bank, the plain
  -- and article-bearing trainer class banks, and the Union language bank.
  set[202] = true
  set[723] = true
  set[730] = true
  set[731] = true
  set[738] = true
  -- BufferSafariZoneObjectName reads object names from bank 430 by
  -- native object identity (src/message_format.c), reached by
  -- ScrCmd_BufferSafariZoneObjectName, so the bank carries no map
  -- header or script association.
  set[430] = true
  -- BufferSafariZoneAreaName reads area names from bank 428 by native
  -- area type identity (src/message_format.c), staged by the Baoba
  -- changed-area phone call, so the bank carries no map header or
  -- script association either.
  set[428] = true
  local out = {}
  for bankId in pairs(set) do
    out[#out + 1] = bankId
  end
  table.sort(out)
  return out
end

local function _compile(romFs, sha1hex, hashLua)
  assert(romFs and romFs.read and romFs.openNarc and romFs.resolvedNarc, "compile requires a RomFs-shaped object")
  sha1hex = sha1hex or Hashing.sha1hex
  hashLua = hashLua or Hashing.hashLua
  local source = loadSource(romFs, sha1hex)
  local bankIds = FieldMessageCompiler.requiredBankIds()

  local banks = {}
  local bankSha1s = {}
  for _, bankId in ipairs(bankIds) do
    banks[bankId], bankSha1s[bankId] = compileBank(source, bankId, sha1hex)
  end

  local index = {
    schema = FieldMessageCache.INDEX_SCHEMA,
    version = romFs:version(),
    bankIds = bankIds,
  }

  local dependencies = {
    cacheFormat = FieldMessageCache.FORMAT,
    charmapVersion = FieldMessageCompiler.CHARMAP_VERSION,
    manifestSchema = manifest.schema,
    versionRomSha1 = romFs:metadata().sha1,
    messageNarc = {
      symbol = source.archiveInfo.symbol,
      alias = source.archiveInfo.alias,
      narcId = source.archiveInfo.narcId,
      fileId = source.archiveInfo.fileId,
      path = source.archiveInfo.path,
      sha1 = source.archiveSha1,
    },
  }
  for _, bankId in ipairs(bankIds) do
    dependencies["bank" .. bankId .. "MemberSha1"] = bankSha1s[bankId]
  end

  local marker = FieldMessageCache.marker(romFs:metadata().sha1, hashLua(dependencies))
  return {
    marker = marker,
    index = index,
    banks = banks,
    dependencies = dependencies,
  }
end

---@param romFs RomFs
---@param sha1hex? fun(bytes: string): string|nil
---@param hashLua? fun(value: unknown): string|nil
---@return FieldMessageCompiler.Bundle?
---@return Errors.Error?
function FieldMessageCompiler.compile(romFs, sha1hex, hashLua)
  local ok, result = pcall(_compile, romFs, sha1hex, hashLua)
  if ok then
    return result, nil
  end
  if Errors.is(result) then
    return nil, result --[[@as Errors.Error]]
  end
  error(result)
end

-- A worker-private source session: the message archive and its immutable
-- identity are opened once, then each selected bank compiles through the
-- same one-bank normalization. The session retains no decoded or tokenized
-- bank: each returned bundle belongs to its caller and must be staged or
-- dropped before the next bank starts. Close is idempotent; a closed
-- session compiles nothing. The session never stages or publishes.
---@param romFs RomFs
---@param sha1hex? fun(bytes: string): string|nil
---@param hashLua? fun(value: unknown): string|nil
---@return FieldMessageCompiler.Session
function FieldMessageCompiler.newSession(romFs, sha1hex, hashLua)
  assert(romFs and romFs.read and romFs.openNarc and romFs.resolvedNarc, "session requires a RomFs-shaped object")
  sha1hex = sha1hex or Hashing.sha1hex
  hashLua = hashLua or Hashing.hashLua
  local source = loadSource(romFs, sha1hex)
  local closed = false
  local session = {}
  ---@param bankId integer
  ---@return FieldMessageCompiler.BankBundle?
  ---@return Errors.Error?
  function session:compileBank(bankId)
    if closed then
      return nil
    end
    checkBankId(bankId)
    local ok, data, memberSha1 = pcall(compileBank, source, bankId, sha1hex)
    if not ok then
      if Errors.is(data) then
        return nil, data --[[@as Errors.Error]]
      end
      error(data, 0)
    end
    assert(data ~= nil and memberSha1 ~= nil, "one-bank normalization must return its payload")
    local dependencies = bankDependencies(source, romFs, bankId, memberSha1)
    local marker = FieldMessageCache.marker(romFs:metadata().sha1, hashLua(dependencies))
    return {
      bankId = bankId,
      data = data,
      marker = marker,
      dependencies = dependencies,
    }
  end
  function session:close()
    closed = true
  end
  return session --[[@as FieldMessageCompiler.Session]]
end

return FieldMessageCompiler
