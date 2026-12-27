-- Bank recipe: Lua-owned composition over generic operations. Leaf

local HgssArchives = require("romdump.src.config.HgssArchives")
local FieldMessages = require("romdump.src.config.FieldMessages")
local BankCache = require("libs.assets.src.BankCache")
local BankAssetSchema = require("libs.assets.src.BankAssetSchema")
local BankSources = require("romdump.src.config.BankSources")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")

local martCopy = require("romdump.src.build.recipes.menus.Mart").martCopy
local martNarcMember = require("romdump.src.build.recipes.menus.Mart").martNarcMember
local martScreenLayer = require("romdump.src.build.recipes.menus.Mart").martScreenLayer
local martMessageCharmap = require("romdump.src.build.recipes.menus.Mart").martMessageCharmap
local FieldMessageTokenizer = require("romdump.src.build.recipes.support.FieldMessageTokenizer")
local charmap = require("romdump.src.catalog.hgss.charmap")

-- Bank recipe: Lua-owned composition over generic operations. Leaf
-- jobs render the keypad layer and the sprite first frames, pack the
-- atlas and project the compact facts (layer size, atlas rects,
-- message words) that buildBankFinalize consumes to assemble the
-- manifest emitted by the emit.bundle root.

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
  add({
    name = "bank",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = BankCache.manifestPath() },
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
-- metadata.
local function buildBankFinalize(results)
  local function result(name)
    return assert(results[name], "bank finalize needs adopted results for " .. name)
  end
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
    local text = FieldMessageText.tokensToText(FieldMessageTokenizer.tokenizeWords(entry.tokens, charmap))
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
  return {
    records = {
      { role = "manifest", value = manifest },
    },
    references = BankCache.referencedPaths(manifest),
  }
end

return {
  families = bankFamilies,
  buildBankFinalize = buildBankFinalize,
}
