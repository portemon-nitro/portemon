-- ROM smoke for the Bag asset producer and its consumer boundary.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Assert = require("tests.support.Assert")
local BagAssetCompiler = require("romdump.src.digest.ui.BagAssetCompiler")
local BagAssetSchema = require("libs.assets.src.BagAssetSchema")
local BagCache = require("libs.assets.src.BagCache")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local FieldMessageTokenizer = require("romdump.src.digest.ui.FieldMessageTokenizer")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local RomSuite = require("tests.rom.support.RomSuite")
local charmap = require("romdump.src.catalog.hgss.charmap")

local T = {}

function T.production_bundle_passes_the_consumer_gate_and_resolves_its_assets(romFs, versionId)
  local bundle, err = BagAssetCompiler.compile(romFs)
  Assert.notNil(bundle, "the Bag producer compiles its generated bundle: " .. tostring(err))
  bundle = assert(bundle)
  Assert.isTrue(BagAssetSchema.isValidManifest(bundle.manifest), "the Bag manifest passes its consumer schema")
  Assert.equal(bundle.manifest.schema, BagCache.SCHEMA)

  local paths = assert(BagCache.referencedPaths(bundle.manifest))
  Assert.isTrue(#paths > 0, "the Bag bundle publishes generated assets")
  for _, path in ipairs(paths) do
    Assert.notNil(bundle.assets[path], versionId .. " generated asset resolves: " .. path)
  end
end

-- The retail registration blit lands in item-list windows bound to sub BG
-- palette 11, which the Bag fills with font palette 1 (graphic/font member 8).
function T.registration_markers_use_the_item_list_font_palette(romFs, versionId)
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local BagSources = require("romdump.src.config.BagSources")
  local bundle = assert(BagAssetCompiler.compile(romFs))
  local source = BagSources.registration.fontPalette
  local fontArchive = assert(romFs:openNarc(source.archive))
  local palette = G2dDecoder.decodePalette(assert(fontArchive:readMember(source.member)), { label = "font" })
  local inks = {}
  for index = 2, 16 do
    local color = palette.colors[index]
    inks[color.r * 65536 + color.g * 256 + color.b] = true
  end
  for _, slot in ipairs({ "slot1", "slot2" }) do
    local visual = bundle.manifest.interactive.itemSlots.registration[slot]
    local image = ImageDerivative.imageDataFromBytes(bundle.assets[visual.image], visual.image)
    local opaque = 0
    for y = 0, image:getHeight() - 1 do
      for x = 0, image:getWidth() - 1 do
        local r, g, b, a = image:getPixel(x, y)
        if a > 0 then
          opaque = opaque + 1
          local key = math.floor(r * 255 + 0.5) * 65536 + math.floor(g * 255 + 0.5) * 256 + math.floor(b * 255 + 0.5)
          Assert.isTrue(inks[key] == true, versionId .. " " .. slot .. " marker ink comes from font palette 1")
        end
      end
    end
    Assert.isTrue(opaque > 0, versionId .. " " .. slot .. " marker carries visible ink")
  end
end

---@param bytes string
---@return string rgba pixels
local function stripPixels(bytes)
  local raster = RasterImageFormat.read(bytes, function()
    return "fixture-hash"
  end)
  Assert.equal(raster.width, 256, "tab strip raster width")
  Assert.equal(raster.height, 32, "tab strip raster height")
  if raster.representation == "rgba8" then
    return raster.indexData
  end
  local palette = assert(raster.paletteData, "indexed strip carries its palette")
  local rgba = {}
  for index = 1, raster.width * raster.height do
    local slot = assert(string.byte(raster.indexData, index), "indexed strip carries every pixel")
    rgba[index] = palette:sub(slot * 4 + 1, slot * 4 + 4)
  end
  return table.concat(rgba)
end

---@param pixels string
---@param x integer
---@param y integer
---@return string pixel
local function pixelAt(pixels, x, y)
  local offset = (y * 256 + x) * 4 + 1
  return pixels:sub(offset, offset + 3)
end

-- The one-pocket presentation (retail BagApp_ShowPocketTabSprites:
-- every absent pocket's tab sprite is hidden, the selected pocket
-- keeps its native placement, and the base tilemap remains): the
-- Items and Berries singleton strips equal their full strips inside
-- the active native tab rect, agree with each other everywhere
-- outside both active rects, and omit the other pocket's tab
-- contribution. The refusal text is bank 10 message 106 lowered
-- through the ordinary template vocabulary, beside the unchanged
-- eight full strips and selected-item template.
function T.single_pocket_strips_carry_only_the_active_native_tab(romFs, versionId)
  local bundle, err = BagAssetCompiler.compile(romFs)
  Assert.notNil(bundle, versionId .. " the Bag producer compiles: " .. tostring(err and err.message or err))
  assert(bundle ~= nil, "compiled bundle asserted above")
  Assert.equal(BagCache.SCHEMA, "g4-bag-assets-v23", versionId .. " the Bag schema bumps exactly one version")
  local manifest = bundle.manifest
  Assert.isTrue(BagAssetSchema.isValidManifest(manifest), versionId .. " the Bag manifest passes its consumer schema")

  local pocketTabs = assert(manifest.interactive.pocketTabs, versionId .. " the manifest carries its pocket tabs")
  local fullStrips = assert(pocketTabs.strips, versionId .. " the manifest carries the eight full strips")
  local single = pocketTabs.singlePocketStrips
  Assert.isTrue(type(single) == "table", versionId .. " the manifest carries the single-pocket strips")
  assert(type(single) == "table", "single-pocket strips asserted above")
  local singleCount = 0
  for _ in pairs(single) do
    singleCount = singleCount + 1
  end
  Assert.equal(singleCount, 2, versionId .. " exactly two single-pocket strips are published")

  -- Pocket order is the native tab order: Items first, Berries fifth.
  local activeRects = { items = pocketTabs.rects[1], berries = pocketTabs.rects[5] }
  local pixels = {}
  for _, pocket in ipairs({ "items", "berries" }) do
    local visual = assert(single[pocket], versionId .. " single-pocket strip " .. pocket .. " resolves")
    Assert.equal(visual.width, 256, versionId .. " " .. pocket .. " single strip width")
    Assert.equal(visual.height, 32, versionId .. " " .. pocket .. " single strip height")
    Assert.notNil(bundle.assets[visual.image], versionId .. " " .. pocket .. " single strip pixels resolve")
    Assert.isTrue(
      visual.image ~= fullStrips[pocket].image,
      versionId .. " " .. pocket .. " single strip is its own compiled image"
    )
    pixels[pocket] = stripPixels(assert(bundle.assets[visual.image]))
    pixels["full-" .. pocket] = stripPixels(assert(bundle.assets[fullStrips[pocket].image]))
  end

  local function inside(x, rect)
    return x >= rect.x and x < rect.x + rect.width
  end
  local omittedBerries, omittedItems = 0, 0
  for y = 0, 31 do
    for x = 0, 255 do
      local inItems, inBerries = inside(x, activeRects.items), inside(x, activeRects.berries)
      if inItems then
        Assert.equal(
          pixelAt(pixels.items, x, y),
          pixelAt(pixels["full-items"], x, y),
          versionId .. " Items single strip keeps the active tab pixel at " .. x .. "," .. y
        )
      end
      if inBerries then
        Assert.equal(
          pixelAt(pixels.berries, x, y),
          pixelAt(pixels["full-berries"], x, y),
          versionId .. " Berries single strip keeps the active tab pixel at " .. x .. "," .. y
        )
      end
      if not inItems and not inBerries then
        Assert.equal(
          pixelAt(pixels.items, x, y),
          pixelAt(pixels.berries, x, y),
          versionId .. " single strips share the base outside both active tabs at " .. x .. "," .. y
        )
      end
      if inBerries and pixelAt(pixels.items, x, y) ~= pixelAt(pixels["full-berries"], x, y) then
        omittedBerries = omittedBerries + 1
      end
      if inItems and pixelAt(pixels.berries, x, y) ~= pixelAt(pixels["full-items"], x, y) then
        omittedItems = omittedItems + 1
      end
    end
  end
  Assert.isTrue(omittedBerries > 0, versionId .. " the Items single strip omits the Berries tab contribution")
  Assert.isTrue(omittedItems > 0, versionId .. " the Berries single strip omits the Items tab contribution")

  local messagesArchive = assert(romFs:openNarc("messages"), versionId .. " message archive opens")
  local bank = assert(
    FieldMessageBank.decode(assert(messagesArchive:readMember(10), versionId .. " bank 10 exists"), { label = "bank 10" }),
    versionId .. " bank 10 decodes"
  )
  local tokens, tokenErr = FieldMessageTokenizer.tokenize(bank.messages[107].raw, charmap, {})
  Assert.notNil(tokens, versionId .. " bank 10 message 106 tokenizes: " .. tostring(tokenErr))
  assert(tokens ~= nil, "tokenized refusal asserted above")
  local segments, pending = {}, {}
  local function flush()
    if #pending > 0 then
      segments[#segments + 1] = { kind = "text", value = table.concat(pending) }
      pending = {}
    end
  end
  for _, token in ipairs(tokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "glyph" then
      pending[#pending + 1] = token.text
    elseif token.kind == "line_break" or token.kind == "page_break" then
      pending[#pending + 1] = "\n"
    elseif token.kind == "substitution" and token.control == FieldMessageText.STRVAR_1 + 8 then
      flush()
      segments[#segments + 1] = { kind = "item" }
    else
      error(versionId .. " bank 10 message 106 carries an unsupported token kind: " .. tostring(token.kind), 0)
    end
  end
  flush()
  Assert.deepEqual(
    manifest.interactive.text.berryPotsCannotChoose,
    { segments = segments },
    versionId .. " the refusal template is bank 10 message 106 in the template vocabulary"
  )
end

local suite = RomSuite.fromFacts(T)
suite.metadata.capabilities = { "rom_dump" }
return suite
