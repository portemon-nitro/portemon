-- Move-icons recipe: Lua-owned composition over generic operations. One

local HgssArchives = require("romdump.src.config.HgssArchives")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local MoveIconAssetSchema = require("libs.assets.src.MoveIconAssetSchema")
local MoveIconSources = require("romdump.src.config.MoveIconSources")
local MonSources = require("romdump.src.config.MonSources")

local martLiteral = require("romdump.src.build.recipes.menus.Mart").martLiteral

-- Move-icons recipe: Lua-owned composition over generic operations. One
-- cell leaf per semantic icon renders the shared animation frame cell
-- with the icon's palette override; the cell projections carry the
-- manifest geometry. A source-facts leaf hashes the archive and every
-- consumed member for provenance; buildMoveIconsFinalize assembles the
-- manifest, provenance and marker emitted by the emit.bundle root.
local function moveIconsFamilies(version)
  local archive = HgssArchives.resolve(MoveIconSources.archive.symbol, version.id)
  local families = {}
  local function add(family)
    families[#families + 1] = family
  end
  local function member(memberId)
    return { kind = "narc_member", path = archive.path, memberId = memberId, lz10 = "auto" }
  end
  local function iconFamily(name, charMember, paletteOverride, imageName)
    add({
      name = name,
      operation = "nitro.g2d.cell",
      sources = {
        character = member(charMember),
        palette = member(MoveIconSources.shared.palette),
        cells = member(MoveIconSources.shared.cell),
      },
      parameters = { cellId = MoveIconSources.shared.frameCell, paletteOverride = paletteOverride },
      outputs = { image = { kind = "file", path = MoveIconCache.assetDir() .. "/" .. imageName .. ".g4im" } },
      size = "normal",
    })
  end
  for id = 0, 17 do
    local key = assert(MonSources.typeKeys[id], "move icon type key is missing")
    iconFamily(
      "move-icons.type-" .. key,
      assert(MoveIconSources.typeChars[id], "move icon type char is missing"),
      assert(MoveIconSources.typePaletteOverrides[id + 1], "move icon type palette is missing"),
      "type-" .. key
    )
  end
  for id = 0, 2 do
    local key = assert(MonSources.damageCategories[id], "move icon category key is missing")
    iconFamily(
      "move-icons.category-" .. key,
      assert(MoveIconSources.categoryChars[id], "move icon category char is missing"),
      assert(MoveIconSources.categoryPaletteOverrides[id + 1], "move icon category palette is missing"),
      "category-" .. key
    )
  end
  local factSelections = {
    { role = "archive-narc", source = { kind = "rom_file", path = archive.path } },
    { role = "palette", source = member(MoveIconSources.shared.palette) },
    { role = "cell", source = member(MoveIconSources.shared.cell) },
    { role = "animation", source = member(MoveIconSources.shared.animation) },
  }
  for id = 0, 17 do
    local key = assert(MonSources.typeKeys[id], "move icon type key is missing")
    factSelections[#factSelections + 1] = {
      role = "type-" .. key,
      source = member(assert(MoveIconSources.typeChars[id], "move icon type char is missing")),
    }
  end
  for id = 0, 2 do
    local key = assert(MonSources.damageCategories[id], "move icon category key is missing")
    factSelections[#factSelections + 1] = {
      role = "category-" .. key,
      source = member(assert(MoveIconSources.categoryChars[id], "move icon category char is missing")),
    }
  end
  add({
    name = "move-icons.source-facts",
    operation = "hgss.source_facts",
    sources = {},
    parameters = { facts = factSelections },
    outputs = {},
    size = "normal",
  })
  add({
    name = "move-icons",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = MoveIconCache.manifestPath() },
      provenance = { kind = "file", path = MoveIconCache.provenancePath() },
      marker = { kind = "file", path = MoveIconCache.markerPath() },
    },
    size = "normal",
  })
  return families
end

-- Builds the move-icons emit.bundle finalize payload from adopted leaf
-- projections, in the oracle's dependency order: the asset contract, the
-- archive itself, the shared palette/cell/animation members, then each
-- icon's character member (types first, then categories). `results` maps
-- leaf family names to their typed metadata; `romSha1` is the verified
-- source identity from the frozen profile.
local function buildMoveIconsFinalize(results, romSha1)
  local Hashing = require("romdump.src.build.Hashing")
  local function result(name)
    return assert(results[name], "move-icons finalize needs adopted results for " .. name)
  end
  local function factSha1(role)
    local metadata = result("move-icons.source-facts")
    for _, fact in ipairs(metadata.facts) do
      if fact.role == role then
        return assert(fact.sha1, "move-icons source fact is missing its hash: " .. role)
      end
    end
    error("move-icons source fact is absent: " .. role)
  end
  local dependencies = {
    { name = "assetContract", sha1 = MoveIconCache.FORMAT .. ":" .. MoveIconCache.SCHEMA },
    { name = "narc8:narc", sha1 = factSha1("archive-narc") },
  }
  local function addMemberDependency(memberId, role)
    dependencies[#dependencies + 1] = {
      name = "move-icons:member:" .. memberId,
      role = role,
      sha1 = factSha1(role),
    }
  end
  addMemberDependency(MoveIconSources.shared.palette, "palette")
  addMemberDependency(MoveIconSources.shared.cell, "cell")
  addMemberDependency(MoveIconSources.shared.animation, "animation")
  local function iconVisuals(familyPrefix, imagePrefix, keys, chars, count)
    local visuals = {}
    for id = 0, count - 1 do
      local key = assert(keys[id], "move icon semantic key is missing")
      addMemberDependency(assert(chars[id], "move icon char member is missing"), imagePrefix .. "-" .. key)
      local metadata = result("move-icons." .. familyPrefix .. "-" .. key)
      local image = MoveIconCache.assetDir() .. "/" .. imagePrefix .. "-" .. key .. ".g4im"
      assert(metadata.path == image, "move-icons cell result path does not match its binding: " .. key)
      local visual = { image = image, width = metadata.width, height = metadata.height }
      if metadata.originX ~= 0 or metadata.originY ~= 0 then
        visual.offset = { x = metadata.originX, y = metadata.originY }
      end
      visuals[key] = visual
    end
    return visuals
  end
  local types = iconVisuals("type", "type", MonSources.typeKeys, MoveIconSources.typeChars, 18)
  local categories = iconVisuals("category", "category", MonSources.damageCategories, MoveIconSources.categoryChars, 3)
  local manifest = { schema = MoveIconCache.SCHEMA, types = types, categories = categories }
  local valid, schemaErr = pcall(MoveIconAssetSchema.assertManifest, manifest)
  assert(valid, "move-icons manifest violates its generated contract: " .. tostring(schemaErr))
  local dependencyHash = Hashing.hashLua(dependencies)
  local archive = HgssArchives.resolve(MoveIconSources.archive.symbol)
  local provenance = {
    cacheFormat = MoveIconCache.FORMAT,
    schema = MoveIconCache.SCHEMA,
    versionRomSha1 = romSha1,
    dependencyHash = dependencyHash,
    source = {
      archive = { alias = MoveIconSources.archive.alias, narcId = archive.narcId, path = archive.path },
    },
    dependencies = dependencies,
  }
  local marker = MoveIconCache.marker(romSha1, dependencyHash)
  return {
    records = {
      { role = "manifest", kind = "lua", value = martLiteral(manifest) },
      { role = "marker", kind = "bytes", value = marker },
      { role = "provenance", kind = "lua", value = martLiteral(provenance) },
    },
    references = MoveIconCache.referencedPaths(manifest),
  }
end

return {
  families = moveIconsFamilies,
  buildMoveIconsFinalize = buildMoveIconsFinalize,
}
