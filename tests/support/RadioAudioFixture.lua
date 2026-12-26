-- Synthetic normalized radio audio content and supplied role bindings for
-- audio preparation and field-effect scenarios. Every current broadcast role
-- maps to its own canonical sequence symbol across several banks, with finite
-- jingle cues and continuing broadcast tracks plus an unrelated field-music
-- bank. The same synthetic source can be compiled through the ordinary audio
-- writer and loaded by the real provider/player; no commercial bytes or
-- generated media enter the repository.

local AudioCache = require("libs.assets.src.audio.AudioCache")
-- The digest audio compiler/writer seam is retired with the native
-- cutover; stageContent below requires it lazily so pure-data
-- consumers (binding/index/bundle) keep working.
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local ResidentCache = require("libs.storage.src.ResidentCache")
-- ResidentArtifactFixture is required lazily by stageContent: its
-- digest-era publication seam retired with the native cutover.
local AudioFixture = require("tests.support.AudioFixture")
local Music = require("game.hgss.src.pokegear.radio.Music")
local Episodes = require("game.hgss.src.pokegear.radio.Episodes")
local Special = require("game.hgss.src.pokegear.radio.Special")
-- Sound decoders are required lazily inside withDecoderSeams for the
-- same reason: the synthetic SDAT path is the only consumer.
local PokegearSources = require("romdump.src.config.PokegearSources")

local Fixture = {}

local FIELD_MUSIC_ID = 200
local FIELD_MUSIC_BANK_ID = 13
local FIELD_MUSIC_SYMBOL = "SEQ_TEST_FIELD_MUSIC"

local JINGLE_BANK_ID = 10
local MUSIC_BANK_ID = 11
local SPECIAL_BANK_ID = 12

local ROLE_BANK_SYMBOL = {
  [JINGLE_BANK_ID] = "BANK_TEST_RADIO_JINGLE",
  [MUSIC_BANK_ID] = "BANK_TEST_RADIO_MUSIC",
  [SPECIAL_BANK_ID] = "BANK_TEST_RADIO_SPECIAL",
  [FIELD_MUSIC_BANK_ID] = "BANK_TEST_FIELD_MUSIC",
}

-- The complete current production radio playback role vocabulary: the music
-- show cues and bounded card-selection tracks, the episodic jingle, and the
-- five special broadcast cues. Finite roles are the tune-in jingles whose
-- natural completion drives the show and the bounded commercial cue that
-- shares the radio jingle classification; every other role is a continuing
-- track.
local ROLE_ORDER = {
  Music.MARCH_SEQUENCE,
  Music.LULLABY_SEQUENCE,
  Music.HOENN_SEQUENCE,
  Music.SINNOH_SEQUENCE,
  Episodes.JINGLE_SEQUENCE,
  "radio.talk.program",
  "radio.search-party.program",
  "radio.serial-drama.program",
  "radio.buena.program",
  "radio.trainer-profiles.program",
  "radio.town-people.program",
  Special.FLUTE_SEQUENCE,
  Special.UNOWN_SEQUENCE,
  "radio.rocket",
  "radio.mahogany",
}
for index = 1, 25 do
  ROLE_ORDER[#ROLE_ORDER + 1] = string.format("radio.music.card.%02d", index)
end

local FINITE_ROLES = {
  [Episodes.JINGLE_SEQUENCE] = true,
}

local SPECIAL_ROLES = {
  [Special.FLUTE_SEQUENCE] = true,
  [Special.UNOWN_SEQUENCE] = true,
  ["radio.rocket"] = true,
  ["radio.mahogany"] = true,
}

local ROLE_SEQUENCE_ID = {}
local ROLE_CANONICAL_SYMBOL = {}
local ROLE_BANK_ID = {}
local FINITE_SEQUENCE_IDS = {}
local FINITE_SYMBOLS = {}

---@param role string
---@return string
local function canonicalSymbolFor(role)
  return "SEQ_TEST_RADIO_" .. role:upper():gsub("[^A-Z0-9]", "_")
end

for position, role in ipairs(ROLE_ORDER) do
  local sequenceId = 100 + position
  local canonical = canonicalSymbolFor(role)
  local bankId
  if FINITE_ROLES[role] then
    bankId = JINGLE_BANK_ID
  elseif SPECIAL_ROLES[role] then
    bankId = SPECIAL_BANK_ID
  else
    bankId = MUSIC_BANK_ID
  end
  ROLE_SEQUENCE_ID[role] = sequenceId
  ROLE_CANONICAL_SYMBOL[role] = canonical
  ROLE_BANK_ID[role] = bankId
  if FINITE_ROLES[role] then
    FINITE_SEQUENCE_IDS[sequenceId] = true
    FINITE_SYMBOLS[canonical] = true
  end
end

Fixture.FIELD_MUSIC_ID = FIELD_MUSIC_ID
Fixture.FIELD_MUSIC_BANK_ID = FIELD_MUSIC_BANK_ID
Fixture.FIELD_MUSIC_SYMBOL = FIELD_MUSIC_SYMBOL
Fixture.JINGLE_BANK_ID = JINGLE_BANK_ID
Fixture.MUSIC_BANK_ID = MUSIC_BANK_ID
Fixture.SPECIAL_BANK_ID = SPECIAL_BANK_ID

---@return string[]
function Fixture.roleKeys()
  local roles = {}
  for index, role in ipairs(ROLE_ORDER) do
    roles[index] = role
  end
  return roles
end

---@param role string
---@return string
function Fixture.canonicalFor(role)
  return assert(ROLE_CANONICAL_SYMBOL[role], "unknown radio role " .. tostring(role))
end

---@param role string
---@return integer
function Fixture.sequenceIdFor(role)
  return assert(ROLE_SEQUENCE_ID[role], "unknown radio role " .. tostring(role))
end

---@param role string
---@return integer
function Fixture.bankIdFor(role)
  return assert(ROLE_BANK_ID[role], "unknown radio role " .. tostring(role))
end

---@param role string
---@return boolean
function Fixture.isFinite(role)
  return FINITE_ROLES[role] == true
end

---@return string[]
function Fixture.finiteRoles()
  local roles = {}
  for _, role in ipairs(ROLE_ORDER) do
    if FINITE_ROLES[role] then
      roles[#roles + 1] = role
    end
  end
  return roles
end

---@return string[]
function Fixture.continuingRoles()
  local roles = {}
  for _, role in ipairs(ROLE_ORDER) do
    if not FINITE_ROLES[role] then
      roles[#roles + 1] = role
    end
  end
  return roles
end

-- One complete supplied role-to-canonical-symbol binding. The record is also
-- callable and answers version lookups with itself so it can be consumed as a
-- plain record or through the existing version-selected configuration seam.
---@return table<string, string>
function Fixture.binding()
  local binding = {}
  for _, role in ipairs(ROLE_ORDER) do
    binding[role] = ROLE_CANONICAL_SYMBOL[role]
  end
  return setmetatable(binding, {
    __call = function(self, _)
      return self
    end,
    __index = function(self, key)
      if key == "heartgold" or key == "soulsilver" then
        return self
      end
      return nil
    end,
  })
end

---@param binding table<string, string>
---@param fn fun()
function Fixture.withBinding(binding, fn)
  local saved = PokegearSources.radioAudio
  PokegearSources.radioAudio = binding
  local ok, err = pcall(fn)
  PokegearSources.radioAudio = saved
  if not ok then
    error(err, 0)
  end
end

---@return table<string, unknown>
function Fixture.index()
  local sequences, sequenceBySymbol = {}, {}
  for _, role in ipairs(ROLE_ORDER) do
    local id = ROLE_SEQUENCE_ID[role]
    local symbol = ROLE_CANONICAL_SYMBOL[role]
    sequences[id] = { id = id, symbol = symbol, bankId = ROLE_BANK_ID[role], playerId = 1 }
    sequenceBySymbol[symbol] = id
  end
  sequences[FIELD_MUSIC_ID] = {
    id = FIELD_MUSIC_ID,
    symbol = FIELD_MUSIC_SYMBOL,
    bankId = FIELD_MUSIC_BANK_ID,
    playerId = 1,
  }
  sequenceBySymbol[FIELD_MUSIC_SYMBOL] = FIELD_MUSIC_ID
  local banks, bankBySymbol = {}, {}
  for bankId, symbol in pairs(ROLE_BANK_SYMBOL) do
    banks[bankId] = { id = bankId, symbol = symbol }
    bankBySymbol[symbol] = bankId
  end
  return {
    schema = AudioCache.INDEX_SCHEMA,
    version = "heartgold",
    sequences = sequences,
    banks = banks,
    players = {
      [1] = { id = 1, maxSequences = 16, channelMask = 0xFFFF },
    },
    sequenceBySymbol = sequenceBySymbol,
    bankBySymbol = bankBySymbol,
  }
end

local function finiteProgram()
  return {
    entry = 1,
    initialTrackMask = 0x0001,
    instructions = {
      { op = "program", program = 0 },
      { op = "note", key = 60, velocity = 127, duration = 1 },
      { op = "end" },
    },
  }
end

local function loopingProgram()
  return {
    entry = 1,
    initialTrackMask = 0x0001,
    instructions = {
      { op = "program", program = 0 },
      { op = "note", key = 60, velocity = 96, duration = 24 },
      { op = "wait", duration = 12 },
      { op = "jump", target = 2 },
    },
  }
end

local function sampleVoice(key)
  return {
    generator = { kind = "sample", sample = key },
    originalKey = 60,
    envelope = { attack = 127, decay = 0, sustain = 127, release = 127 },
    pan = 0,
  }
end

-- A full resident-ready normalized audio bundle carrying the same canonical
-- symbols and banks as the synthetic source below.
---@return table<string, unknown>
function Fixture.bundle()
  local key = AudioFixture.key(1)
  local bundle = {
    marker = AudioCache.marker("rom-sha", "radio-audio-fixture"),
    index = Fixture.index(),
    sequences = {},
    banks = {},
    samples = {
      [key] = AudioFixture.pcm16le({ 1000, 2000, 3000, 4000 }),
    },
    sampleMetadata = {
      [key] = AudioFixture.sampleMetadata(key, { frames = 4 }),
    },
  }
  local function addSequence(id, symbol, bankId, finite)
    bundle.sequences[id] = AudioFixture.sequence(
      id,
      symbol,
      bankId,
      1,
      finite and finiteProgram() or loopingProgram(),
      { id = 1, initialVolume = 127, playerPriority = 64, channelPriority = 64 }
    )
  end
  for _, role in ipairs(ROLE_ORDER) do
    addSequence(ROLE_SEQUENCE_ID[role], ROLE_CANONICAL_SYMBOL[role], ROLE_BANK_ID[role], FINITE_ROLES[role] == true)
  end
  addSequence(FIELD_MUSIC_ID, FIELD_MUSIC_SYMBOL, FIELD_MUSIC_BANK_ID, false)
  for bankId, symbol in pairs(ROLE_BANK_SYMBOL) do
    bundle.banks[bankId] = AudioFixture.bank(bankId, symbol, { key }, {
      [0] = { kind = "direct", voice = sampleVoice(key) },
    })
  end
  return bundle
end

local function fakeRomFs()
  return {
    readSourcePath = function()
      return "fake-sdat-bytes"
    end,
    metadata = function()
      return { sha1 = "rom-sha" }
    end,
    version = function()
      return "heartgold"
    end,
    fileIdForPath = function()
      return 13
    end,
  }
end

local function fakeSdat()
  local sequenceCount = 201
  local bankCount = 14
  local playerCount = 2
  local sdat = {
    counts = { sequences = sequenceCount, banks = bankCount, players = playerCount },
    sequences = {},
    banks = {},
    players = {},
    waveArchives = { [0] = { fileId = 3000 } },
    symbols = {
      sequences = {},
      sequenceArchives = {},
      banks = {},
      waveArchives = {},
      players = {},
      groups = {},
      streamPlayers = {},
      streams = {},
    },
  }
  for id = 0, sequenceCount - 1 do
    sdat.sequences[id] = { fileId = nil }
  end
  for id = 0, bankCount - 1 do
    sdat.banks[id] = { fileId = nil }
  end
  for id = 0, playerCount - 1 do
    sdat.players[id] = { maxSequences = 16, channelMask = 0xFFFF }
  end
  local function addSequence(id, symbol, bankId)
    sdat.sequences[id] = {
      fileId = 1000 + id,
      bankId = bankId,
      playerId = 1,
      volume = 127,
      playerPriority = 64,
      channelPriority = 64,
    }
    sdat.symbols.sequences[id] = symbol
  end
  for _, role in ipairs(ROLE_ORDER) do
    addSequence(ROLE_SEQUENCE_ID[role], ROLE_CANONICAL_SYMBOL[role], ROLE_BANK_ID[role])
  end
  addSequence(FIELD_MUSIC_ID, FIELD_MUSIC_SYMBOL, FIELD_MUSIC_BANK_ID)
  for bankId, symbol in pairs(ROLE_BANK_SYMBOL) do
    sdat.banks[bankId] = { fileId = 2000 + bankId, waveArchives = { [0] = 0 } }
    sdat.symbols.banks[bankId] = symbol
  end
  function sdat:readFile(fileId)
    return "sdat-file-" .. tostring(fileId)
  end
  return sdat
end

local function withDecoderSeams(fn)
  local Sbnk = require("libs.nds.src.nitro.sound.Sbnk")
  local Sdat = require("libs.nds.src.nitro.sound.Sdat")
  local Swar = require("libs.nds.src.nitro.sound.Swar")
  local Swav = require("libs.nds.src.nitro.sound.Swav")
    local saved = {
    open = Sdat.open,
    sbnk = Sbnk.decode,
    swar = Swar.decode,
    swav = Swav.decode,
    lower = SequenceLowering.lower,
  }
  local sdat = fakeSdat()
  local pcm = AudioFixture.pcm16le({ 1000, 2000, 3000, 4000 })
  Sdat.open = function()
    return sdat
  end
  Sbnk.decode = function()
    return {
      instruments = {
        [0] = {
          type = Sbnk.TYPE_PCM,
          param = {
            rootKey = 60,
            attack = 127,
            decay = 0,
            sustain = 127,
            release = 127,
            pan = 0,
            swarSlot = 0,
            swav = 0,
          },
        },
      },
    }
  end
  Swar.decode = function(bytes)
    local waveId = string.match(bytes, "^sdat%-file%-(%d+)$")
    assert(waveId ~= nil, "unexpected wave archive bytes " .. tostring(bytes))
    return {
      readMember = function(_, member)
        return "swav-bytes:" .. waveId .. ":" .. tostring(member)
      end,
    }
  end
  Swav.decode = function(bytes)
    assert(string.match(bytes, "^swav%-bytes:") ~= nil, "unexpected wave bytes " .. tostring(bytes))
    return {
      pcm16le = pcm,
      baseTimer = 8006,
      loopEnabled = true,
      loop = { startFrame = 0, endFrame = 4 },
      frames = 4,
    }
  end
  SequenceLowering.lower = function(_, context)
    local finite = FINITE_SEQUENCE_IDS[context.sequenceId] or FINITE_SYMBOLS[context.symbol]
    return finite and finiteProgram() or loopingProgram()
  end
  local ok, err = pcall(fn)
  Sdat.open = saved.open
  Sbnk.decode = saved.sbnk
  Swar.decode = saved.swar
  Swav.decode = saved.swav
  SequenceLowering.lower = saved.lower
  if not ok then
    error(err, 0)
  end
end

---@return CacheFs
function Fixture.newCache()
  return CacheFs.forVersion("heartgold", FakeCache.new())
end

-- Converts one physical staged cache into the resident reader shape the
-- runtime provider installs, keeping the staged bytes unchanged.
---@param physical CacheFs
---@return CacheFs reader
---@return ResidentCache store
function Fixture.residentFromPhysical(physical)
  local backend = physical.backend
  local prefix = physical.versionId .. "/"
  local paths = {}
  for path in pairs(backend.files) do
    paths[#paths + 1] = path
  end
  table.sort(paths)
  local entries = {}
  for _, path in ipairs(paths) do
    local relative = path:sub(1, #prefix) == prefix and path:sub(#prefix + 1) or path
    local bytes = backend.files[path]
    if type(bytes) ~= "string" then
      bytes = bytes:getString()
    end
    local logical = assert(love.data.newByteData(bytes))
    local packed = ResidentCache.pack(logical, relative)
    entries[#entries + 1] = {
      path = relative,
      body = packed.body,
      size = packed.size,
      method = packed.method,
      unsignedCrc32 = packed.unsignedCrc32,
      compressedSha256 = packed.compressedSha256,
      sourceId = "base:radio-audio-fixture",
      contentId = "heartgold\0" .. relative,
    }
  end
  local store = ResidentCache.new(physical.versionId, "base:radio-audio-fixture")
  store:commit(store:prepare(entries))
  return CacheFs.fromStore(store), store
end

-- Stages the synthetic normalized content through the ordinary audio writer:
-- the runtime catalog and then each requested bank closure, in ascending
-- bank order. Returns the compiled plan and sound identity plus the staged
-- reader installed from the sealed output.
---@param opts { catalogOnly: boolean?, skipCatalog: boolean?, bankIds: integer[]? }?
---@return { reader: CacheFs, store: ResidentCache, plan: table<string, unknown>, identity: table<string, unknown> }
function Fixture.stageContent(opts)
  opts = opts or {}
  local physical = Fixture.newCache()
  local staged = {}
  local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
  local AudioCompiler = require("romdump.src.digest.audio.AudioCompiler")
  local AudioCacheWriter = require("romdump.src.digest.audio.AudioCacheWriter")
  withDecoderSeams(function()
    local romFs = fakeRomFs()
    local planned = assert(AudioCompiler.planSource(romFs))
    staged.plan = planned.plan
    staged.identity = planned.identity
    if opts.skipCatalog ~= true then
      ResidentArtifactFixture.publish(physical, "audio-catalog", "global", function(artifact)
        return AudioCacheWriter.stageCatalog(artifact, planned.plan, planned.identity)
      end)
    end
    if opts.catalogOnly ~= true then
      local wanted = {}
      if opts.bankIds ~= nil then
        for _, bankId in ipairs(opts.bankIds) do
          wanted[bankId] = true
        end
      else
        for _, bankPlan in ipairs(planned.plan.bankPlans) do
          wanted[bankPlan.bankId] = true
        end
      end
      for _, bankPlan in ipairs(planned.plan.bankPlans) do
        if wanted[bankPlan.bankId] then
          ResidentArtifactFixture.publish(physical, "audio-bank", tostring(bankPlan.bankId), function(artifact)
            return AudioCacheWriter.stageBank(artifact, romFs, bankPlan)
          end)
        end
      end
    end
  end)
  local reader, store = Fixture.residentFromPhysical(physical)
  staged.reader = reader
  staged.store = store
  return staged
end

return Fixture
