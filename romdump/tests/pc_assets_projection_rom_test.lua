-- Source-projected PC geometry and timing from the canonical HGSS data.
-- Source: the retail ROM.

local Assert = require("tests.support.Assert")
local PngReader = require("tests.support.PngReader")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local function countKeys(values)
  local count = 0
  for _ in pairs(values) do
    count = count + 1
  end
  return count
end

function T.source_projection_keeps_pc_geometry_and_animation_ticks(romFs, _)
  local loaded, PcAssetCompiler = pcall(require, "romdump.src.digest.ui.PcAssetCompiler")
  Assert.isTrue(loaded, "the PC source projection compiler is missing")
  local bundle = assert(PcAssetCompiler.compile(romFs), "the PC source projection compiles")
  local manifest = assert(bundle.manifest)

  local storage = assert(manifest.storage)
  Assert.isTrue(next(storage.backgrounds) ~= nil, "Storage backgrounds have required semantic records")
  Assert.isTrue(next(storage.ui) ~= nil, "Storage UI roles have required semantic records")
  local windowFrames = assert(storage.ui.windowFrames)
  Assert.equal(countKeys(windowFrames), 4, "Storage retains both frame strips and their fill colors")
  Assert.isTrue(windowFrames.fill ~= nil and windowFrames.accentFill ~= nil, "frame plates carry their interior fills")
  local framePixels = {}
  for _, style in ipairs({ "standard", "accent" }) do
    local banks = assert(windowFrames[style], "Storage text-window frame style resolves: " .. style)
    Assert.equal(countKeys(banks), 2, "each frame strip exposes both source palette banks")
    framePixels[style] = {}
    for _, bank in ipairs({ "paletteBank0", "paletteBank1" }) do
      local frame = assert(banks[bank], "Storage frame palette bank resolves: " .. style .. "/" .. bank)
      Assert.equal(frame.width, 96, "Storage frame style retains its twelve source cells: " .. style .. "/" .. bank)
      Assert.equal(frame.height, 8, "Storage frame atlas retains 8x8 tile row height: " .. style .. "/" .. bank)
      local width, height, rgba = PngReader.rgba(assert(bundle.assets[frame.image]))
      Assert.equal(width, 96, "Storage frame PNG retains its source tile strip width")
      Assert.equal(height, 8, "Storage frame PNG retains its source tile strip height")
      Assert.equal(#rgba, 96 * 8 * 4, "Storage frame PNG retains decoded pixel data")
      framePixels[style][bank] = rgba
    end
    Assert.isTrue(
      framePixels[style].paletteBank0 ~= framePixels[style].paletteBank1,
      "member65 local palette banks render distinct pixels for " .. style
    )
  end
  local markings = assert(storage.ui.markings)
  Assert.equal(countKeys(markings), 6, "Storage exposes six source marking bits")
  for bit = 0, 5 do
    local pair = assert(markings[bit], "Storage marking bit resolves: " .. bit)
    Assert.equal(countKeys(pair), 2, "each marking bit has clear and set visuals")
    local rendered = {}
    for _, state in ipairs({ "clear", "set" }) do
      local visual = assert(pair[state], "Storage marking state resolves: " .. bit .. "/" .. state)
      Assert.equal(visual.width, 8, "marking visuals preserve one source tile width")
      Assert.equal(visual.height, 8, "marking visuals preserve one source tile height")
      local width, height, rgba = PngReader.rgba(assert(bundle.assets[visual.image]))
      Assert.equal(width, 8, "marking PNG retains the decoded tile width")
      Assert.equal(height, 8, "marking PNG retains the decoded tile height")
      Assert.equal(#rgba, 8 * 8 * 4, "marking PNG retains every decoded source pixel")
      rendered[state] = rgba
    end
    Assert.isTrue(
      rendered.clear ~= rendered.set,
      "clear and set source tile IDs render distinct pixels for bit " .. bit
    )
  end
  local wallpaperMap = assert(storage.geometry.wallpaperMap)
  Assert.equal(wallpaperMap.width, 168, "wallpaper source map width in logical pixels")
  Assert.equal(wallpaperMap.height, 160, "wallpaper source map height in logical pixels")
  Assert.equal(wallpaperMap.columns, 21, "wallpaper source map tile columns")
  Assert.equal(wallpaperMap.rows, 20, "wallpaper source map tile rows")
  Assert.equal(wallpaperMap.tileIdWrap, 64, "wallpaper tile IDs wrap at the source BG tile limit")

  local mailbox = assert(manifest.mailbox)
  Assert.isTrue(next(mailbox.ui) ~= nil, "Mailbox UI roles have required semantic records")
  Assert.equal(mailbox.geometry.visibleLetters, 10, "Mailbox shows ten letters per page")

  local mail = assert(manifest.mail)
  Assert.equal(mail.geometry.iconSlots, 3, "stationery keeps its three source icon locations")
  Assert.isTrue(next(mail.geometry.iconLocations) ~= nil, "stationery icon locations are present")
  Assert.equal(#mail.geometry.iconLocations, 3, "all three stationery icon locations are retained")
  Assert.isNil(mail.text, "PC mail carries no duplicate template catalog")
  local writeZero = assert(mail.stationery[0].write, "stationery zero carries its write chrome")
  Assert.isTrue(#writeZero.highlights == 5, "projected write chrome carries five highlights")
  Assert.isTrue(#writeZero.hitMasks == 5, "projected write chrome carries five touch masks")

  local photoAlbum = assert(manifest.photoAlbum)
  Assert.equal(countKeys(mailbox.ui.backgrounds), 1, "Mailbox source UI background roles are retained")
  Assert.equal(countKeys(photoAlbum.ui.backgrounds), 2, "Photo Album source background roles are retained")
  local sprites = assert(photoAlbum.ui.sprites)
  Assert.equal(#sprites, 5, "the source album creates five sprite roles")
  for spriteIndex, sprite in ipairs(sprites) do
    Assert.equal(sprite.animationSpeed, 0x1000, "album sprite animation speed " .. spriteIndex)
  end
  Assert.isFalse(sprites[1].initiallyAnimating, "album's first sprite starts with animation stopped")
  Assert.isFalse(sprites[2].initiallyVisible, "album's second sprite starts hidden")
  Assert.isTrue(sprites[5].initiallyAnimating, "album's fifth sprite starts animated")
  local animations = assert(photoAlbum.ui.animations)
  Assert.isTrue(next(manifest.sequences) ~= nil, "PC source animation sequences are present")
  Assert.equal(countKeys(animations), 10, "album member 3 carries ten source animations")
  local expectedDurations = {
    [0] = { 2 },
    [1] = { 2 },
    [2] = { 2 },
    [3] = { 2 },
    [4] = { 2 },
    [5] = { 2 },
    [6] = { 1, 1 },
    [7] = { 2 },
    [8] = { 1 },
    [9] = { 2, 2, 2, 2 },
  }
  local frameCount = 0
  local totalDuration = 0
  for animationId = 0, 9 do
    local animation = assert(animations[animationId], "album animation resolves: " .. animationId)
    local sequence = assert(manifest.sequences["photoAlbum.animation." .. animationId])
    Assert.isFalse(sequence.loop, "album forward animation is not a looping sequence " .. animationId)
    Assert.equal(#sequence.frames, #animation.frames, "album sequence frame links " .. animationId)
    local expected = expectedDurations[animationId]
    Assert.equal(#animation.frames, #expected, "album animation frame count " .. animationId)
    for frameIndex, duration in ipairs(expected) do
      local frame = animation.frames[frameIndex]
      Assert.equal(frame.duration, duration, "album animation tick count " .. animationId .. "/" .. frameIndex)
      Assert.notNil(frame.image, "album animation frame image " .. animationId .. "/" .. frameIndex)
      frameCount = frameCount + 1
      totalDuration = totalDuration + duration
    end
  end
  Assert.equal(frameCount, 14, "album member 3 has fourteen source frames")
  Assert.equal(totalDuration, 25, "album member 3 has twenty-five source ticks")
end

-- The album grid draws each photo with the source location icon for its
-- saved icon id (sheet entry icon+1), blanks with sheet entry zero, page
-- variants from the page-arrow layer, and the viewer sub-screen art.
function T.photo_album_projection_carries_native_location_page_and_viewer_art(romFs, _)
  local loaded, PcAssetCompiler = pcall(require, "romdump.src.digest.ui.PcAssetCompiler")
  Assert.isTrue(loaded, "the PC source projection compiler is missing")
  local bundle = assert(PcAssetCompiler.compile(romFs), "the PC source projection compiles")
  local manifest = assert(bundle.manifest)
  local ui = assert(manifest.photoAlbum.ui, "the album UI projection is present")

  local function pngSize(visual, label)
    local width, height = PngReader.rgba(assert(bundle.assets[visual.image], label .. " image is compiled"))
    Assert.equal(width, visual.width, label .. " PNG retains the declared width")
    Assert.equal(height, visual.height, label .. " PNG retains the declared height")
    return width, height
  end

  local locationIcons = assert(ui.locationIcons, "location icons keyed by saved photo icon id are compiled")
  local renderedIcons = {}
  for _, iconId in ipairs({ 0, 1, 4, 5, 6, 7, 8, 9 }) do
    local visual = assert(locationIcons[iconId], "location icon " .. iconId .. " is compiled")
    Assert.equal(visual.width, 40, "location icon " .. iconId .. " is forty pixels wide")
    Assert.equal(visual.height, 40, "location icon " .. iconId .. " is forty pixels tall")
    pngSize(visual, "location icon " .. iconId)
    local _, _, pixels = PngReader.rgba(assert(bundle.assets[visual.image]))
    renderedIcons[iconId] = pixels
  end
  local blankIcon = assert(ui.blankIcon, "the blank grid icon is compiled")
  Assert.equal(blankIcon.width, 40, "the blank icon is forty pixels wide")
  Assert.equal(blankIcon.height, 40, "the blank icon is forty pixels tall")
  pngSize(blankIcon, "blank icon")
  local _, _, blankPixels = PngReader.rgba(assert(bundle.assets[blankIcon.image]))
  Assert.isTrue(renderedIcons[1] ~= blankPixels, "a location icon is not the blank icon")
  Assert.isTrue(renderedIcons[1] ~= renderedIcons[4], "distinct location icons render distinct tiles")

  local viewerBackground = assert(ui.viewerBackground, "viewer sub-screen art is compiled")
  Assert.equal(viewerBackground.width, 256, "viewer sub-screen art is a full surface wide")
  Assert.equal(viewerBackground.height, 192, "viewer sub-screen art is a full surface tall")
  pngSize(viewerBackground, "viewer sub-screen art")

  local pageArt = assert(ui.pageArt, "page and arrow art variants are compiled")
  Assert.isTrue(countKeys(pageArt) >= 3, "every page count has its own page art variant")
  for variant, visual in pairs(pageArt) do
    Assert.equal(visual.width, 256, "page art variant " .. tostring(variant) .. " is a full surface wide")
    Assert.equal(visual.height, 192, "page art variant " .. tostring(variant) .. " is a full surface tall")
    pngSize(visual, "page art variant " .. tostring(variant))
  end

  local loadedSchema, PcAssetSchema = pcall(require, "libs.assets.src.PcAssetSchema")
  Assert.isTrue(loadedSchema, "the PC manifest schema is present")
  local function withoutAlbumUiField(field)
    local copy = {}
    for key, value in pairs(manifest) do
      copy[key] = value
    end
    local photoAlbum = {}
    for key, value in pairs(manifest.photoAlbum) do
      photoAlbum[key] = value
    end
    local uiCopy = {}
    for key, value in pairs(ui) do
      uiCopy[key] = value
    end
    uiCopy[field] = nil
    photoAlbum.ui = uiCopy
    copy.photoAlbum = photoAlbum
    return copy
  end
  Assert.isFalse(PcAssetSchema.isValidManifest(withoutAlbumUiField("locationIcons")),
    "a manifest without location icons is refused, not defaulted")
  Assert.isFalse(PcAssetSchema.isValidManifest(withoutAlbumUiField("viewerBackground")),
    "a manifest without viewer sub-screen art is refused, not defaulted")
  Assert.isFalse(PcAssetSchema.isValidManifest(withoutAlbumUiField("pageArt")),
    "a manifest without page art is refused, not defaulted")
end

return RomSuite.fromFacts(T)
