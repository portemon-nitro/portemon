local FieldMoveCutInBannerAssetCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
local FieldMoveCutInBannerSources = require("romdump.src.config.FieldMoveCutInBannerSources")

local HgssArchives = require("romdump.src.config.HgssArchives")

-- Builds the field-move cut-in banner emit.bundle finalize payload from
-- adopted leaf projections. `results` maps leaf family names to their
-- typed metadata. The banner screen leaf publishes no projection; its
-- dimensions are the cache contract geometry.
local function buildFieldMoveCutInBannerFinalize(results)
  local function result(name)
    return assert(results[name], "cut-in banner finalize needs adopted results for " .. name)
  end
  local assets = {
    banner = {
      image = FieldMoveCutInBannerAssetCache.assetDir() .. "/banner.g4im",
      width = FieldMoveCutInBannerAssetCache.BANNER_WIDTH,
      height = FieldMoveCutInBannerAssetCache.BANNER_HEIGHT,
    },
  }
  local scrollSprites = {}
  for rowIndex, row in ipairs(FieldMoveCutInBannerSources.SCROLL_SPRITES) do
    local leafName = string.format("field-move-cut-in-banner.scroll-%02d", rowIndex)
    local metadata = result(leafName)
    assert(#metadata.frames > 0, "cut-in banner scroll leaf carries frames: " .. leafName)
    local frames = {}
    for frameIndex, frame in ipairs(metadata.frames) do
      local expectedPath =
        string.format("%s/scroll/%02d/frame-%02d.g4im", FieldMoveCutInBannerAssetCache.assetDir(), rowIndex, frameIndex)
      assert(frame.path == expectedPath, "cut-in banner frame path does not match its binding: " .. leafName)
      assets[string.format("scroll_%02d_%02d", rowIndex, frameIndex)] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
      }
      frames[#frames + 1] = {
        image = frame.path,
        width = frame.width,
        height = frame.height,
        offsetX = frame.originX,
        offsetY = frame.originY,
        duration = frame.duration,
      }
    end
    scrollSprites[#scrollSprites + 1] = {
      x = row.x,
      y = row.y,
      speed = row.speed,
      drawPriority = row.priority,
      animation = row.animation,
      layer = row.priority == 0x80 and "front" or "rear",
      frames = frames,
    }
  end
  local manifest = {
    schema = FieldMoveCutInBannerAssetCache.SCHEMA,
    reference = {
      width = FieldMoveCutInBannerSources.BANNER_WIDTH,
      height = FieldMoveCutInBannerSources.BANNER_HEIGHT,
    },
    assets = assets,
    scrollSprites = scrollSprites,
    banner = "banner",
    paletteSlot = FieldMoveCutInBannerSources.PALETTE_SLOT,
  }
  local references = {}
  for _, entry in pairs(assets) do
    references[#references + 1] = entry.image
  end
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = manifest },
    },
    references = references,
  }
end

local function families(version, _)
  -- Field-move cut-in banner recipe: Lua-owned composition over generic
  -- operations. One screen leaf renders the edition-selected BG3 banner
  -- with every tilemap entry rewritten to palette bank zero (the retail
  -- whole-tilemap rewrite); one animation leaf per scroll row renders
  -- that row's selected sequence. The emit.bundle root below carries the
  -- manifest built by buildFieldMoveCutInBannerFinalize.
  local cutInBannerRecipe = {}
  local function addCutInBanner(family)
    cutInBannerRecipe[#cutInBannerRecipe + 1] = family
  end
  local cutInBannerPath = HgssArchives.resolve(FieldMoveCutInBannerSources.ARCHIVE_ALIAS, version.id).path
  local function cutInBannerMember(memberId)
    return { kind = "narc_member", path = cutInBannerPath, memberId = memberId, lz10 = "auto" }
  end
  local cutInBannerMembers = FieldMoveCutInBannerSources.bannerMembers(version.id)
  local cutInSpriteMembers = FieldMoveCutInBannerSources.SCROLL_SPRITE_MEMBERS
  addCutInBanner({
    name = "field-move-cut-in-banner.banner",
    operation = "nitro.g2d.screen",
    sources = {
      character = cutInBannerMember(cutInBannerMembers.char),
      palette = cutInBannerMember(cutInBannerMembers.palette),
      screen = cutInBannerMember(cutInBannerMembers.screen),
    },
    parameters = { transparentZero = true, backdrop = false, forcePaletteZero = true },
    outputs = {
      image = { kind = "file", path = FieldMoveCutInBannerAssetCache.assetDir() .. "/banner.g4im" },
    },
    size = "normal",
  })
  for rowIndex, row in ipairs(FieldMoveCutInBannerSources.SCROLL_SPRITES) do
    addCutInBanner({
      name = string.format("field-move-cut-in-banner.scroll-%02d", rowIndex),
      operation = "nitro.g2d.animation",
      sources = {
        character = cutInBannerMember(cutInSpriteMembers.char),
        palette = cutInBannerMember(cutInSpriteMembers.palette),
        cells = cutInBannerMember(cutInSpriteMembers.cell),
        animation = cutInBannerMember(cutInSpriteMembers.animation),
      },
      parameters = { sequenceId = row.animation },
      outputs = {
        frames = {
          kind = "id",
          directory = string.format("%s/scroll/%02d/frame-", FieldMoveCutInBannerAssetCache.assetDir(), rowIndex),
          suffix = ".g4im",
          minDigits = 2,
          idBase = 1,
        },
      },
      size = "normal",
    })
  end
  addCutInBanner({
    name = "field-move-cut-in-banner",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = FieldMoveCutInBannerAssetCache.manifestPath() },
    },
    size = "normal",
  })
  return cutInBannerRecipe
end
return {
  buildFieldMoveCutInBannerFinalize = buildFieldMoveCutInBannerFinalize,
  families = families,
}
