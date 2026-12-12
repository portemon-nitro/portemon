-- Lower-level walker source compilation and cache publication contracts,
-- exercised through the public compile/stage paths over a synthetic
-- cartridge: column-bitplane payloads decode to the verified geometries,
-- malformed sources fail with typed source errors, both editions share
-- one source entry, retail icons key by canonical selector, and a staged
-- bundle publishes a loadable catalog through the shared artifact
-- lifecycle. Synthetic bytes only; the real cartridge census lives in
-- the ROM layer.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local Errors = require("libs.errors.src.Errors")
local FakeCache = require("tests.support.FakeCache")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local NarcBuilder = require("tests.support.NarcBuilder")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local PokewalkerAssets = require("romdump.src.build.PokewalkerAssets")
local PokewalkerSources = require("romdump.src.config.PokewalkerSources")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")

local T = {}

local function soulsilver()
  local entry, reason = PokewalkerSources.forVersion("soulsilver")
  assert(entry ~= nil, tostring(reason))
  return entry
end

local RAM_ADDRESS = 0x021E0000
local OVERLAY_SIZE = 0x21000

local MARKS = {
  { x = 0, y = 0, color = 3 },
  { x = 3, y = 2, color = 1 },
  { x = 7, y = 7, color = 2 },
}

-- One column-bitplane frame payload: two bytes per column per 8-row band,
-- plane 0 ahead of plane 1.
---@param width integer
---@param height integer
---@param marks table[] {x, y, color} records
---@return string payload bytes
local function columnPayload(width, height, marks)
  local bytes = {}
  for i = 1, (height / 8) * width * 2 do
    bytes[i] = 0
  end
  for _, mark in ipairs(marks) do
    local base = math.floor(mark.y / 8) * width * 2 + mark.x * 2
    if mark.color % 2 == 1 then
      bytes[base + 1] = bytes[base + 1] + 2 ^ mark.y
    end
    if mark.color >= 2 then
      bytes[base + 2] = bytes[base + 2] + 2 ^ mark.y
    end
  end
  local chars = {}
  for i = 1, #bytes do
    chars[i] = string.char(bytes[i])
  end
  return table.concat(chars)
end

-- Expected RGBA pixels for one marked frame under a shade table indexed
-- by color index + 1.
---@param width integer
---@param height integer
---@param shades integer[]
---@param marks table[]
---@return string rgba bytes
local function expectedPixels(width, height, shades, marks)
  local bySpot = {}
  for _, mark in ipairs(marks) do
    bySpot[mark.y * width + mark.x] = mark.color
  end
  local out = {}
  for index = 0, width * height - 1 do
    local color = bySpot[index] or 0
    local shade = shades[color + 1]
    local alpha = color == 0 and shade == 0 and 0 or 255
    out[#out + 1] = string.char(shade, shade, shade, alpha)
  end
  return table.concat(out)
end

local function u16le(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32le(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

-- Minimal G2D containers for the synthetic ordinary-icon archive the
-- fingerprint baseline reads (palette bank, animation, cells, chars),
-- mirroring the mon presentation compiler fixtures.
local function g2dContainer(magic, blocks)
  local body = {}
  local size = 0x10
  for _, blk in ipairs(blocks) do
    body[#body + 1] = blk
    size = size + #blk
  end
  return magic .. string.char(0xFF, 0xFE) .. u16le(0x0100) .. u32le(size) .. u16le(0x10) .. u16le(#blocks) .. table.concat(body)
end

local function g2dBlock(magic, payload)
  return magic:reverse() .. u32le(8 + #payload) .. payload
end

local function syntheticIconArchive()
  local paletteWords = { 0x0000 }
  for _ = 2, 256 do
    paletteWords[#paletteWords + 1] = 0x7FFF
  end
  local paletteBody = {}
  for _, word in ipairs(paletteWords) do
    paletteBody[#paletteBody + 1] = u16le(word)
  end
  local palette = g2dContainer(
    "NCLR",
    { g2dBlock("PLTT", string.char(3, 0) .. u16le(#paletteWords) .. u32le(0) .. u32le(12) .. table.concat(paletteBody)) }
  )
  local cellEntries = u16le(1) .. u16le(0) .. u32le(0) .. u16le(1) .. u16le(0) .. u32le(6)
  local cellAttrs = (u16le(0) .. u16le(0) .. u16le(0)):rep(2)
  local cells = g2dContainer(
    "RECN",
    { g2dBlock("CEBK", u16le(2) .. u16le(0) .. u32le(0x18) .. u32le(0) .. string.rep("\0", 12) .. cellEntries .. cellAttrs) }
  )
  local frames = { { duration = 6, cell = 0 }, { duration = 6, cell = 1 } }
  local animHeader = u16le(1)
    .. u16le(#frames)
    .. u32le(0x18)
    .. u32le(0x18 + 16)
    .. u32le(0x18 + 16 + 8 * #frames)
    .. string.rep("\0", 8)
  local animEntry = u32le(#frames) .. u16le(0) .. u16le(1) .. u32le(1) .. u32le(0)
  local frameBlocks, frameData = {}, {}
  for i, frame in ipairs(frames) do
    frameBlocks[#frameBlocks + 1] = u32le((i - 1) * 2) .. u16le(frame.duration) .. u16le(0)
    frameData[#frameData + 1] = u16le(frame.cell)
  end
  local anim = g2dContainer("RNAN", { g2dBlock("ABNK", animHeader .. animEntry .. table.concat(frameBlocks) .. table.concat(frameData)) })
  local tiles = string.rep(string.char(0x11), 1024)
  local charPayload = u16le(8) .. u16le(0x20) .. u32le(3) .. u16le(0) .. u16le(0) .. u32le(0) .. u32le(#tiles) .. u32le(0x18) .. tiles
  local char = g2dContainer("RGCN", { g2dBlock("CHAR", charPayload) })
  return {
    memberCount = function()
      return 2048
    end,
    readMember = function(_, memberId)
      if memberId == 0 then
        return palette
      elseif memberId == 1 then
        return anim
      elseif memberId == 2 then
        return cells
      end
      return char
    end,
  }
end

-- Synthetic cartridge reader: overlay course table and route pointers at
-- the curated addresses relative to RAM_ADDRESS, plain (uncompressed)
-- walker icon members, and a message archive carrying the course bank.
---@param opts { shortIconMember: integer?, routePointerBroken: boolean?, truncatedOverlay: boolean?, decreasingWatts: boolean? }?
---@return table romFs fake cartridge reader
local function fakeRomFs(opts)
  opts = opts or {}
  local sources = soulsilver()
  local ram = RAM_ADDRESS
  local bytes = {}
  for i = 1, OVERLAY_SIZE do
    bytes[i] = string.char(0)
  end
  local function putU32(offset, value)
    local word = u32le(value)
    for i = 1, 4 do
      bytes[offset + i] = word:sub(i, i)
    end
  end
  local function putBytes(offset, payload)
    for i = 1, #payload do
      bytes[offset + i] = payload:sub(i, i)
    end
  end
  local courseBase = sources.courseTableAddress - ram
  for courseId = 0, sources.courseRecordCount - 1 do
    local watts = courseId <= 19 and courseId * 10 or 0
    if opts.decreasingWatts and courseId == 2 then
      watts = 0
    end
    putU32(courseBase + courseId * sources.courseRecordStride, watts)
    putU32(courseBase + courseId * sources.courseRecordStride + 4, courseId % sources.routeImageCount + 1)
  end
  local routeBase = sources.routeImageTableAddress - ram
  local payloadBase = routeBase + sources.routeImageCount * 4
  for index = 1, sources.routeImageCount do
    local target = payloadBase + (index - 1) * sources.routeImageBytes
    if opts.routePointerBroken and index == 1 then
      target = OVERLAY_SIZE + 0x1000
    end
    putU32(routeBase + (index - 1) * 4, ram + target)
  end
  putBytes(payloadBase, columnPayload(sources.routeImageWidth, sources.routeImageHeight, MARKS))
  local overlayBytes = opts.truncatedOverlay and string.rep(string.char(0), 64) or table.concat(bytes)

  local markedIcon = columnPayload(sources.walkerIconWidth, sources.walkerIconHeight, MARKS)
    .. string.rep(string.char(0), sources.walkerIconFrameBytes)
  local iconArchive = {}
  function iconArchive:memberCount()
    return sources.walkerIconMemberCount
  end
  function iconArchive:readMember(memberId)
    if opts.shortIconMember == memberId then
      return string.rep(string.char(0), 100)
    end
    if memberId == 25 then
      return markedIcon
    end
    return string.rep(string.char(0), sources.walkerIconPayloadBytes)
  end

  local messages = {}
  for courseId = 0, 138 do
    messages[courseId + 1] = { 0x012F, 0xFFFF }
  end
  local bankMembers = {}
  for memberId = 1, 275 do
    bankMembers[memberId] = ""
  end
  bankMembers[275] = FieldMessageBank.encodeForTests(messages, 0x1234)
  local messagesNarc = NarcBuilder.build(bankMembers)

  local fs = {}
  function fs:version()
    return "soulsilver"
  end
  function fs:metadata()
    return { sha1 = "synthetic-walker-sha" }
  end
  function fs:readOverlay(_, _)
    return overlayBytes,
      { ramAddress = ram, fileId = sources.overlayId, path = "system/overlay9/overlay_112.bin" }
  end
  function fs:readSourcePath(path)
    if path == "a/0/2/7" then
      return messagesNarc
    end
    return nil, "unexpected source path " .. tostring(path)
  end
  local ordinaryIconArchive = syntheticIconArchive()
  function fs:openNarc(symbol)
    if symbol == sources.walkerIconSymbol then
      return iconArchive
    end
    if symbol == "pokemon_icons" then
      return ordinaryIconArchive
    end
    return nil, "unexpected archive " .. tostring(symbol)
  end
  return fs
end

---@param opts table?
---@return table? bundle
---@return Errors.Error? err
local function compileFake(opts)
  return PokewalkerAssets.compile(fakeRomFs(opts))
end

function T.compiled_fixture_decodes_bitplanes_and_keys_icons_by_selector()
  local bundle, err = compileFake()
  Assert.notNil(bundle, "the synthetic cartridge compiles: " .. tostring(err and err.message or err))
  assert(bundle ~= nil)
  local manifest = bundle.manifest --[[@as table]]
  local assets = bundle.assets --[[@as table<string, string>]]

  Assert.equal(manifest.courses[0].requiredWatts, 0, "the first course needs no watts")
  Assert.equal(manifest.courses[2].requiredWatts, 20, "the third course threshold reads back")
  Assert.equal(manifest.courses[19].requiredWatts, 190, "the last ordinary threshold reads back")

  local routeShades = { 255, 190, 118, 36 }
  local route = soulsilver()
  Assert.equal(
    assets[manifest.courses[0].scene],
    RasterEncoder.encode(32, 24, expectedPixels(32, 24, routeShades, MARKS)),
    "the route motif bitplanes decode to the marked shades"
  )
  Assert.equal(route.routeImageWidth, 32, "route scenes are 32 wide")
  Assert.equal(route.routeImageHeight, 24, "route scenes are 24 tall")

  local iconShades = { 0, 190, 118, 36 }
  Assert.equal(
    assets["assets/generated/pokewalker/walker-icon-25-0.g4im"],
    RasterEncoder.encode(32, 24, expectedPixels(32, 24, iconShades, MARKS)),
    "the walker icon bitplanes decode to the marked shades"
  )

  local bySelector = {}
  for _, icon in ipairs(manifest.walkerIcons) do
    Assert.isNil(bySelector[icon.selector], "walker icon selectors are unique: " .. tostring(icon.selector))
    bySelector[icon.selector] = icon
  end
  local function firstFramePath(selector)
    local icon = bySelector[selector]
    Assert.notNil(icon, "the selector publishes a walker icon: " .. selector)
    assert(icon ~= nil)
    return icon.frames[1].image
  end
  local dir = "assets/generated/pokewalker/"
  Assert.equal(firstFramePath("NONE/f0"), dir .. "walker-icon-0-0.g4im", "the empty species keys member zero")
  Assert.equal(firstFramePath("BULBASAUR/f0"), dir .. "walker-icon-1-0.g4im", "the first species keys its member")
  Assert.equal(firstFramePath("PIKACHU/f0"), dir .. "walker-icon-25-0.g4im", "Pikachu keys its species member")
  Assert.equal(firstFramePath("UNOWN/f1"), dir .. "walker-icon-500-0.g4im", "the Unown form keys its form member")
  Assert.equal(firstFramePath("BULBASAUR/egg"), dir .. "walker-icon-494-0.g4im", "the shared egg keys the egg member")
  Assert.equal(firstFramePath("MANAPHY/egg"), dir .. "walker-icon-495-0.g4im", "the Manaphy egg keys its own member")
  Assert.equal(
    firstFramePath("ARCEUS/f5"),
    firstFramePath("ARCEUS/f0"),
    "forms the retail icon does not separate share one member"
  )
  local pikachu = bySelector["PIKACHU/f0"]
  assert(pikachu ~= nil)
  Assert.equal(#pikachu.frames, 2, "the icon payload carries two frames")
  Assert.equal(pikachu.frames[1].width, 32, "icon frames are 32 wide")
  Assert.equal(pikachu.frames[1].height, 24, "icon frames are 24 tall")
  Assert.equal(pikachu.frames[1].durationTicks, 8, "icon frames carry the compiled timing")
  Assert.isTrue(
    type(pikachu.iconFingerprint) == "string" and pikachu.iconFingerprint ~= "",
    "the retail record carries the ordinary-icon fingerprint baseline"
  )
  PokewalkerCache.assertManifest(manifest)
end

function T.malformed_fixture_sources_fail_compilation_typed()
  local variants = {
    { label = "a short icon member", opts = { shortIconMember = 7 } },
    { label = "a route pointer outside the overlay", opts = { routePointerBroken = true } },
    { label = "a course table outside the overlay", opts = { truncatedOverlay = true } },
    { label = "decreasing course thresholds", opts = { decreasingWatts = true } },
  }
  for _, variant in ipairs(variants) do
    local bundle, err = compileFake(variant.opts)
    Assert.isNil(bundle, variant.label .. " compiles nothing")
    Assert.isTrue(Errors.is(err), variant.label .. " fails with a typed error: " .. tostring(err))
    Assert.equal(
      assert(err).code,
      PokewalkerAssets.ERROR.SOURCE_INVALID,
      variant.label .. " names the source failure"
    )
  end
end

function T.both_editions_share_one_source_entry()
  local heartgold, heartgoldReason = PokewalkerSources.forVersion("heartgold")
  assert(heartgold ~= nil, tostring(heartgoldReason))
  Assert.isTrue(heartgold == soulsilver(), "both editions resolve to the same shared entry")
  local entry, reason = PokewalkerSources.forVersion("unknown-edition")
  Assert.isNil(entry, "an unsupported edition has no walker source entry")
  Assert.isTrue(
    type(reason) == "string" and reason:find("unknown-edition", 1, true) ~= nil,
    "the refusal names the edition: " .. tostring(reason)
  )
end

local function syntheticManifest()
  local courses = {}
  local watts = 0
  for courseId = 0, 19 do
    courses[courseId] = {
      id = courseId,
      name = "Course " .. courseId,
      description = "Description " .. courseId,
      requiredWatts = watts,
      scene = "assets/generated/pokewalker/course-" .. courseId .. "-scene.g4im",
    }
    watts = watts + 10
  end
  return {
    schema = PokewalkerCache.SCHEMA,
    courses = courses,
    walkerIcons = {
      {
        selector = "BULBASAUR/f0",
        frames = {
          {
            image = "assets/generated/pokewalker/walker-icon-0-0.g4im",
            width = 32,
            height = 24,
            durationTicks = 8,
          },
        },
      },
    },
  }
end

function T.cache_manifest_validation()
  local manifest = syntheticManifest()
  PokewalkerCache.assertManifest(manifest)

  local decreasing = syntheticManifest()
  decreasing.courses[3].requiredWatts = 0
  local err = Assert.throws(function()
    PokewalkerCache.assertManifest(decreasing)
  end)
  Assert.notNil(err, "decreasing thresholds are rejected")

  local leaking = syntheticManifest()
  leaking.courses[0].narcId = 250
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(leaking)
  end)
  Assert.notNil(err, "physical source identities are rejected from course records")

  local withEvent = syntheticManifest()
  withEvent.courses[20] = { id = 20, name = "Event", description = "Event", requiredWatts = 0, scene = "x" }
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(withEvent)
  end)
  Assert.notNil(err, "event rows are rejected from the ordinary catalog")

  local duplicate = syntheticManifest()
  duplicate.walkerIcons[#duplicate.walkerIcons + 1] = {
    selector = "BULBASAUR/f0",
    frames = duplicate.walkerIcons[1].frames,
  }
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(duplicate)
  end)
  Assert.notNil(err, "a duplicate walker icon selector is rejected")

  for _, selector in ipairs({ "BULBASAUR", "member-25", "BULBASAUR/f01", "BULBASAUR/g0" }) do
    local malformed = syntheticManifest()
    malformed.walkerIcons[1].selector = selector
    err = Assert.throws(function()
      PokewalkerCache.assertManifest(malformed)
    end)
    Assert.notNil(err, "a non-canonical walker icon selector is rejected: " .. selector)
  end

  local selectorless = syntheticManifest()
  selectorless.walkerIcons[1].selector = nil
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(selectorless)
  end)
  Assert.notNil(err, "a walker icon record without its selector is rejected")

  local empty = syntheticManifest()
  empty.walkerIcons = {}
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(empty)
  end)
  Assert.notNil(err, "an empty walker icon catalog is rejected")

  local leakingIcon = syntheticManifest()
  leakingIcon.walkerIcons[1].memberId = 0
  err = Assert.throws(function()
    PokewalkerCache.assertManifest(leakingIcon)
  end)
  Assert.notNil(err, "physical source identities are rejected from walker icon records")
end

local function syntheticBundle(marker)
  local manifest = syntheticManifest()
  local assets = {}
  for _, path in ipairs(PokewalkerCache.referencedPaths(manifest)) do
    assets[path] = "pixels"
  end
  return {
    marker = marker,
    manifest = manifest,
    dependencies = { cacheFormat = PokewalkerCache.FORMAT, schema = PokewalkerCache.SCHEMA },
    assets = assets,
  }
end

function T.staged_bundle_publishes_a_ready_catalog()
  local cache = CacheFs.forVersion("soulsilver", FakeCache.new())
  local marker = PokewalkerCache.marker("abc", "dep")
  Assert.isTrue(
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, syntheticBundle(marker))
    end),
    "publication reports success"
  )
  Assert.isTrue(PokewalkerCache.isReady(cache, marker), "ready after staging")
  local catalog = PokewalkerCache.loadCatalog(cache)
  Assert.equal(catalog.courses[0].name, "Course 0", "the staged catalog loads back")
  Assert.equal(catalog.courses[19].requiredWatts, 190, "the last ordinary threshold loads back")
  Assert.equal(
    catalog.walkerIcons[1].selector,
    "BULBASAUR/f0",
    "the staged walker icon keeps its selector"
  )
end

function T.catalog_readiness_ignores_rom_sha_but_requires_dep_hash_and_valid_marker()
  local cache = CacheFs.forVersion("soulsilver", FakeCache.new())
  local marker = PokewalkerCache.marker("sha-a", "dep")
  Assert.isTrue(
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, syntheticBundle(marker))
    end),
    "publication reports success"
  )
  -- Only the ROM SHA-1 component differs: the marker still records it
  -- as provenance, but readiness and loading are not blocked on it.
  Assert.isTrue(
    PokewalkerCache.isReady(cache, PokewalkerCache.marker("sha-b", "dep")),
    "a different ROM SHA-1 in the marker does not block readiness"
  )
  local catalog = PokewalkerCache.loadCatalog(cache)
  Assert.equal(catalog.courses[0].name, "Course 0", "the catalog loads under a foreign ROM SHA-1 marker")
  Assert.isFalse(
    PokewalkerCache.isReady(cache, PokewalkerCache.marker("sha-a", "other-dep")),
    "a wrong dependency hash still blocks readiness"
  )
  Assert.isFalse(PokewalkerCache.isReady(cache, "garbage"), "a malformed expected marker blocks readiness")
  Assert.isFalse(
    PokewalkerCache.isReady(cache, PokewalkerCache.marker("sha-a", "dep") .. ":extra"),
    "a marker with extra components blocks readiness"
  )
  cache:write(PokewalkerCache.markerPath(), "other-format:sha-a:dep")
  Assert.isFalse(PokewalkerCache.isReady(cache, marker), "a stored marker with the wrong format blocks readiness")
  cache:write(PokewalkerCache.markerPath(), marker)
  Assert.isTrue(PokewalkerCache.isReady(cache, marker), "restoring the marker restores readiness")
  cache:writeLua(PokewalkerCache.manifestPath(), { schema = "bogus" })
  Assert.isFalse(PokewalkerCache.isReady(cache, marker), "an invalid manifest schema still blocks readiness")
  Assert.throws(function()
    PokewalkerCache.loadCatalog(cache)
  end, "an invalid manifest still refuses to load")
end

function T.malformed_bundle_publishes_nothing()
  local cache = CacheFs.forVersion("soulsilver", FakeCache.new())
  local bad = syntheticBundle(PokewalkerCache.marker("abc", "dep"))
  bad.manifest = { schema = PokewalkerCache.SCHEMA }
  Assert.throws(function()
    ResidentArtifactFixture.publish(cache, "pokewalker", "global", function(artifact)
      return PokewalkerAssets.stage(artifact, bad)
    end)
  end)
  Assert.isNil(cache:read(PokewalkerCache.markerPath()), "no ready marker after rejection")
end

return { tests = T }
