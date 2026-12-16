-- Bank recipe: Lua-owned composition over generic operations. Leaf

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local BankCache = require("libs.assets.src.BankCache")
local BankAssetSchema = require("libs.assets.src.BankAssetSchema")
local BankSources = require("romdump.src.config.BankSources")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martScreenLayer = require("romdump.src.build.recipes.menus.Mart").martScreenLayer
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local martTokenize = require("romdump.src.build.recipes.menus.Mart").martTokenize

-- Bank recipe: Lua-owned composition over generic operations. Leaf
-- jobs render the keypad layer and the sprite first frames, pack the
-- atlas and project the compact facts (layer size, atlas rects,
-- message words, source hashes) that buildBankFinalize consumes to
-- assemble the manifest, provenance and marker emitted by the
-- emit.bundle root.

local function bankFactSelections()
  local resources = BankSources.archive.resources
  local digit = resources.digit
  local pad = resources.pad
  return {
    { role = "archive-narc", narc = true },
    { role = "bg-char", memberId = resources.bg.char },
    { role = "bg-palette", memberId = resources.bg.palette },
    { role = "bg-screen", memberId = resources.bg.screen },
    { role = "pad-char", memberId = pad.char },
    { role = "pad-palette", memberId = pad.palette },
    { role = "pad-cell", memberId = pad.cell },
    { role = "pad-animation", memberId = pad.animation },
    { role = "digit-char", memberId = digit.char },
    { role = "digit-palette", memberId = digit.palette },
    { role = "digit-cell", memberId = digit.cell },
    { role = "digit-animation", memberId = digit.animation },
    { role = "messages-narc", narc = true, messages = true },
    { role = "button-labels", memberId = BankSources.messages.bank, messages = true },
  }
end

-- The distinct (set, sequence) sprite renders in first-appearance
-- order: pad sequence 3 serves back/confirm/quit, so sixteen atlas
-- frames come from fourteen sequence renders.
local function bankSpriteSequences()
  local sequences, seen = {}, {}
  for _, frame in ipairs(BankSources.spriteFrames) do
    local key = frame.set .. ":" .. frame.animation
    if not seen[key] then
      seen[key] = true
      sequences[#sequences + 1] = { set = frame.set, animation = frame.animation }
    end
  end
  return sequences
end

local function bankSpriteFramePath(set, animation)
  return BankCache.assetDir() .. "/sprite-" .. set .. "-" .. animation .. "-0.g4im"
end

local function bankFamilies(version)
  local archive = HgssArchives.resolve(BankSources.archive.symbol, version.id)
  local messages = HgssArchives.resolve(BankSources.messages.archive.alias, version.id)
  local resources = BankSources.archive.resources
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return martNarcMember(archive.path, memberId)
  end
  add({
    name = "bank.layer",
    operation = "nitro.g2d.screen",
    sources = {
      character = member(resources.bg.char),
      palette = member(resources.bg.palette),
      screen = member(resources.bg.screen),
    },
    parameters = { transparentZero = true, backdrop = false },
    outputs = { image = { kind = "file", path = BankCache.assetDir() .. "/keypad.g4im" } },
    size = "normal",
  })
  add({
    name = "bank.metrics-layer",
    operation = "raster.metrics",
    sources = {},
    parameters = {
      images = {
        martScreenLayer(member(resources.bg.char), member(resources.bg.palette), member(resources.bg.screen)),
      },
    },
    outputs = {},
    size = "normal",
  })
  for _, sequence in ipairs(bankSpriteSequences()) do
    local set = resources[sequence.set]
    add({
      name = "bank.sprite-" .. sequence.set .. "-" .. sequence.animation,
      operation = "nitro.g2d.animation",
      sources = {
        character = member(set.char),
        palette = member(set.palette),
        cells = member(set.cell),
        animation = member(set.animation),
      },
      parameters = { sequenceId = sequence.animation, frameIds = { 0 } },
      outputs = {
        frames = {
          kind = "id",
          directory = BankCache.assetDir() .. "/sprite-" .. sequence.set .. "-" .. sequence.animation .. "-",
          suffix = ".g4im",
          minDigits = 1,
        },
      },
      size = "normal",
    })
  end
  local packImages = {}
  for _, frame in ipairs(BankSources.spriteFrames) do
    packImages[#packImages + 1] = {
      kind = "asset",
      asset = {
        job = { family = "bank.sprite-" .. frame.set .. "-" .. frame.animation, selector = "" },
        path = bankSpriteFramePath(frame.set, frame.animation),
      },
    }
  end
  add({
    name = "bank.pack-atlas",
    operation = "raster.pack",
    sources = {},
    parameters = { width = BankSources.display.width, images = packImages },
    outputs = { image = { kind = "file", path = BankCache.assetDir() .. "/sprites.g4im" } },
    size = "normal",
  })
  local messageIds = {}
  for _, messageId in pairs(BankSources.messages.roles) do
    messageIds[#messageIds + 1] = messageId
  end
  table.sort(messageIds)
  add({
    name = "bank.messages",
    operation = "hgss.message_entries",
    sources = { archive = martNarcMember(messages.path, BankSources.messages.bank) },
    parameters = {
      messageIds = messageIds,
      charmapVersion = FieldMessages.charmapVersion,
      charmap = martMessageCharmap(),
    },
    outputs = {},
    size = "normal",
  })
  local factSelections = {}
  for _, selection in ipairs(bankFactSelections()) do
    local source
    if selection.narc then
      source = { kind = "rom_file", path = selection.messages and messages.path or archive.path }
    else
      source = martNarcMember(selection.messages and messages.path or archive.path, selection.memberId)
    end
    factSelections[#factSelections + 1] = { role = selection.role, source = source }
  end
  add({
    name = "bank.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = factSelections },
    outputs = {},
    size = "normal",
  })
  add({
    name = "bank",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = BankCache.manifestPath() },
      provenance = { kind = "file", path = BankCache.provenancePath() },
      marker = { kind = "file", path = BankCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

-- The source touch regions next to the packed frame rects: ten digit
-- cells, the three action keys, the walkable dpad grid and the cursor
-- strips, transcribed from BankSources exactly as the oracle lays out.
local function bankKeyTable()
  local digits = {}
  local grid = BankSources.digitGrid
  for digit = 0, 9 do
    local column = digit % grid.columns
    local row = (digit - column) / grid.columns
    digits[digit + 1] = {
      digit = digit,
      x = grid.originX + column * grid.cell,
      y = grid.originY + row * grid.cell,
      width = grid.cell,
      height = grid.cell,
    }
  end
  local actions = {}
  for _, key in ipairs(BankSources.actionRow.keys) do
    actions[#actions + 1] = {
      key = key.key,
      x = key.x,
      y = BankSources.actionRow.y,
      width = key.width,
      height = BankSources.actionRow.height,
    }
  end
  local strips = {}
  for count = 1, BankSources.maxDigits do
    local offsets = assert(BankSources.digitCellOffsets[count], "the digit-cell offsets cover every count")
    local row = {}
    for index = 1, count do
      row[index] = {
        x = offsets[index] - BankSources.cursorStrip.width / 2,
        y = BankSources.cursorStrip.top,
        width = BankSources.cursorStrip.width,
        height = BankSources.cursorStrip.height,
      }
    end
    strips[count] = row
  end
  return { digits = digits, actions = actions, dpad = martCopy(BankSources.dpadBoxes), cursorStrips = strips }
end

-- Builds the bank emit.bundle finalize payload from adopted leaf
-- projections. `results` maps leaf family names to their typed
-- metadata; `romSha1` is the verified source identity from the frozen
-- profile.
local function buildBankFinalize(results, romSha1)
  local Hashing = require("romdump.src.digest.Hashing")
  local function result(name)
    return assert(results[name], "bank finalize needs adopted results for " .. name)
  end
  local function factSha1(role)
    local metadata = result("bank.source-facts")
    for _, fact in ipairs(metadata.facts) do
      if fact.role == role then
        return assert(fact.sha1, "bank source fact is missing its hash: " .. role)
      end
    end
    error("bank source fact is absent: " .. role)
  end
  local archiveAlias = BankSources.archive.alias
  local messagesAlias = BankSources.messages.archive.alias
  local dependencies = {}
  for _, selection in ipairs(bankFactSelections()) do
    local alias = selection.messages and messagesAlias or archiveAlias
    if selection.narc then
      dependencies[#dependencies + 1] = { name = alias .. ":narc", sha1 = factSha1(selection.role) }
    else
      dependencies[#dependencies + 1] = {
        name = alias .. ":member:" .. selection.memberId,
        role = selection.role,
        sha1 = factSha1(selection.role),
      }
    end
  end
  local dependencyHash = Hashing.hashLua(dependencies)
  local provenance = {
    cacheFormat = BankCache.FORMAT,
    schema = BankCache.SCHEMA,
    versionRomSha1 = romSha1,
    source = martCopy(BankSources.provenance),
    dependencies = dependencies,
    dependencyHash = dependencyHash,
  }

  local layerMetrics = result("bank.metrics-layer")
  local layerSize = assert(layerMetrics.imageSizes[1], "bank finalize needs the keypad layer size")
  local layerPath = BankCache.assetDir() .. "/keypad.g4im"
  local atlasPath = BankCache.assetDir() .. "/sprites.g4im"
  local pack = result("bank.pack-atlas")
  assert(pack.path == atlasPath, "bank pack result path does not match its binding")
  assert(#pack.frames == #BankSources.spriteFrames, "bank pack carries one rect per sprite frame")
  local packedByRole = {}
  for index, frameSpec in ipairs(BankSources.spriteFrames) do
    local packed = pack.frames[index]
    packedByRole[frameSpec.role] = {
      image = atlasPath,
      x = packed.x,
      y = packed.y,
      width = packed.width,
      height = packed.height,
    }
  end
  local function frame(role)
    return assert(packedByRole[role], "bank packed frame is absent: " .. role)
  end
  local digits = {}
  for digitValue = 0, 9 do
    local entry = frame("digit" .. tostring(digitValue))
    entry.digit = digitValue
    digits[digitValue + 1] = entry
  end

  local messageEntries = {}
  for _, entry in ipairs(result("bank.messages").entries) do
    messageEntries[entry.id] = entry
  end
  local labels = {}
  for role, messageId in pairs(BankSources.messages.roles) do
    local entry = assert(messageEntries[messageId], "bank button label is absent: " .. role)
    local text = FieldMessageText.tokensToText(martTokenize(entry.tokens))
    assert(type(text) == "string" and text ~= "", "bank button label has no text: " .. role)
    labels[role] = text
  end

  local manifest = {
    schema = BankAssetSchema.SCHEMA,
    display = martCopy(BankSources.display),
    layer = { image = layerPath, width = layerSize.width, height = layerSize.height },
    sprites = {
      atlas = atlasPath,
      atlasWidth = pack.width,
      atlasHeight = pack.height,
      cursor = frame("cursor"),
      cursorButton = frame("cursorButton"),
      underline = frame("underline"),
      back = frame("back"),
      confirm = frame("confirm"),
      quit = frame("quit"),
      digits = digits,
    },
    keys = bankKeyTable(),
    labels = labels,
    timing = {
      blinkFirstTicks = BankSources.blink.firstTicks,
      blinkSecondTicks = BankSources.blink.secondTicks,
      maxDigits = BankSources.maxDigits,
    },
  }
  local ok, err = pcall(BankAssetSchema.validate, manifest)
  assert(ok, "bank manifest violates its generated contract: " .. tostring(err))
  local marker = BankCache.marker(romSha1, dependencyHash)
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = BankCache.referencedPaths(manifest),
  }
end

return {
  families = bankFamilies,
  buildBankFinalize = buildBankFinalize,
}
