-- Builds the field-move cut-in banner emit.bundle finalize payload from

local FieldMoveCutInBannerAssetCache = require("libs.assets.src.field.FieldMoveCutInBannerAssetCache")
local FieldMoveCutInBannerSources = require("romdump.src.config.FieldMoveCutInBannerSources")

local literal = require("romdump.src.build.recipes.field.FieldEntry").literal
local HgssArchives = require("romdump.src.config.HgssArchives")

-- Builds the field-move cut-in banner emit.bundle finalize payload from
-- adopted leaf projections, in the oracle's dependency order: the asset
-- contract, the archive, the banner members, then the scroll-sprite
-- members in the configured hash order. `results` maps leaf family
-- names to their typed metadata; `romSha1` is the verified source
-- identity from the frozen profile. The banner screen leaf publishes
-- no projection; its dimensions are the cache contract geometry.
local function buildFieldMoveCutInBannerFinalize(results, romSha1, versionId)
  local Hashing = require("romdump.src.build.Hashing")
  local function result(name)
    return assert(results[name], "cut-in banner finalize needs adopted results for " .. name)
  end
  local shaByRole = {}
  for _, fact in ipairs(result("field-move-cut-in-banner.source-facts").facts) do
    assert(fact.sha1 ~= nil, "cut-in banner source fact is missing its hash: " .. fact.role)
    shaByRole[fact.role] = fact.sha1
  end
  local function factSha1(role)
    return assert(shaByRole[role], "cut-in banner source fact is absent: " .. role)
  end
  local alias = FieldMoveCutInBannerSources.ARCHIVE_ALIAS
  local bannerMembers = FieldMoveCutInBannerSources.bannerMembers(versionId)
  local dependencies = {
    {
      name = "assetContract",
      sha1 = FieldMoveCutInBannerAssetCache.FORMAT .. ":" .. FieldMoveCutInBannerAssetCache.SCHEMA,
    },
    { name = alias .. ":narc", sha1 = factSha1("archive") },
  }
  for _, selection in ipairs({
    { role = "banner-char", memberId = bannerMembers.char },
    { role = "banner-screen", memberId = bannerMembers.screen },
    { role = "banner-palette", memberId = bannerMembers.palette },
  }) do
    dependencies[#dependencies + 1] = {
      archive = alias,
      memberId = selection.memberId,
      role = selection.role,
      sha1 = factSha1(selection.role),
    }
  end
  for _, role in ipairs(FieldMoveCutInBannerSources.SCROLL_SPRITE_HASH_ORDER) do
    dependencies[#dependencies + 1] = {
      archive = alias,
      memberId = FieldMoveCutInBannerSources.SCROLL_SPRITE_MEMBERS[role],
      role = "scroll-sprite",
      sha1 = factSha1("scroll-sprite-" .. role),
    }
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
  local valid, manifestErr = FieldMoveCutInBannerAssetCache.validateManifest(manifest)
  if not valid then
    error(manifestErr, 0)
  end
  local dependencyHash = Hashing.hashLua(dependencies)
  local marker = FieldMoveCutInBannerAssetCache.marker(romSha1, dependencyHash)
  local provenance = { schema = "g4-field-move-cut-in-banner-provenance-v1", dependencies = dependencies }
  local references = {}
  for _, entry in pairs(assets) do
    references[#references + 1] = entry.image
  end
  table.sort(references)
  return {
    records = {
      { role = "manifest", kind = "lua", value = literal(manifest) },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = literal(provenance) },
    },
    references = references,
  }
end

local function families(version, _)
  -- Field-move cut-in banner recipe: Lua-owned composition over generic
  -- operations. One screen leaf renders the edition-selected BG3 banner
  -- with every tilemap entry rewritten to palette bank zero (the retail
  -- whole-tilemap rewrite); one animation leaf per scroll row renders
  -- that row's selected sequence; one source-facts leaf hashes the
  -- archive and every consumed member for provenance. The emit.bundle
  -- root below carries the manifest, provenance and marker built by
  -- buildFieldMoveCutInBannerFinalize.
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
  local cutInBannerFacts = {
    { role = "archive", source = { kind = "rom_file", path = cutInBannerPath } },
    { role = "banner-char", source = cutInBannerMember(cutInBannerMembers.char) },
    { role = "banner-screen", source = cutInBannerMember(cutInBannerMembers.screen) },
    { role = "banner-palette", source = cutInBannerMember(cutInBannerMembers.palette) },
  }
  for _, role in ipairs(FieldMoveCutInBannerSources.SCROLL_SPRITE_HASH_ORDER) do
    cutInBannerFacts[#cutInBannerFacts + 1] = {
      role = "scroll-sprite-" .. role,
      source = cutInBannerMember(cutInSpriteMembers[role]),
    }
  end
  addCutInBanner({
    name = "field-move-cut-in-banner.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = cutInBannerFacts },
    outputs = {},
    size = "normal",
  })
  addCutInBanner({
    name = "field-move-cut-in-banner",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = FieldMoveCutInBannerAssetCache.manifestPath() },
      provenance = { kind = "file", path = FieldMoveCutInBannerAssetCache.provenancePath() },
      marker = { kind = "file", path = FieldMoveCutInBannerAssetCache.markerPath() },
    },
    size = "normal",
  })
  return cutInBannerRecipe
end
return {
  buildFieldMoveCutInBannerFinalize = buildFieldMoveCutInBannerFinalize,
  families = families,
}
