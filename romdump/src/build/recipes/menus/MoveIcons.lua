-- Move-icons recipe: Lua-owned composition over generic operations. One

local HgssArchives = require("romdump.src.config.HgssArchives")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local MoveIconSources = require("romdump.src.config.MoveIconSources")
local MonSources = require("romdump.src.config.MonSources")

-- Move-icons recipe: Lua-owned composition over generic operations. One
-- cell leaf per semantic icon renders the shared animation frame cell
-- with the icon's palette override; the cell projections carry the
-- manifest geometry; buildMoveIconsFinalize assembles the manifest
-- emitted by the emit.bundle root.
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
  add({
    name = "move-icons",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      manifest = { kind = "file", path = MoveIconCache.manifestPath() },
    },
    size = "normal",
  })
  return families
end

-- Builds the move-icons emit.bundle finalize payload from adopted leaf
-- projections. `results` maps leaf family names to their typed metadata.
local function buildMoveIconsFinalize(results)
  local function result(name)
    return assert(results[name], "move-icons finalize needs adopted results for " .. name)
  end
  local function iconVisuals(familyPrefix, imagePrefix, keys, chars, count)
    local visuals = {}
    for id = 0, count - 1 do
      local key = assert(keys[id], "move icon semantic key is missing")
      assert(chars[id], "move icon char member is missing")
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
  return {
    records = {
      { role = "manifest", kind = "lua", value = manifest },
    },
    references = MoveIconCache.referencedPaths(manifest),
  }
end

return {
  families = moveIconsFamilies,
  buildMoveIconsFinalize = buildMoveIconsFinalize,
}
