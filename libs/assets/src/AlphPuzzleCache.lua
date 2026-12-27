-- Paths and readiness for the generated Ruins of Alph picture-puzzle
-- art closure. The manifest is the only runtime contract: the native
-- main/sub panes and hover patches, four boards of sixteen tile
-- visuals, the cursor clips with their native timing, the bank-2
-- texts, the clear-pulse palette subset, the BG bank-3 hint/Quit
-- text colors, the FontPal1 confirmation text colors, and the source
-- sound-cue names. No source archive or member identity survives into this
-- reader.

local Contract = require("libs.assets.src.DerivedAssetContract")

---@class AlphPuzzleCache
local AlphPuzzleCache = {}

AlphPuzzleCache.SCHEMA = Contract.alphPuzzle.schema

local DATA_DIR = "data/generated/alph-puzzle"
local ASSET_DIR = "assets/generated/alph-puzzle"

function AlphPuzzleCache.dir()
  return DATA_DIR
end

function AlphPuzzleCache.assetDir()
  return ASSET_DIR
end

function AlphPuzzleCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

-- Every image the manifest references, family-relative and sorted.
---@param manifest table<string, unknown>
---@return string[]
function AlphPuzzleCache.referencedPaths(manifest)
  local paths = {}
  local seen = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" then
      local path = value.image
      local prefix = ASSET_DIR .. "/"
      assert(path:sub(1, #prefix) == prefix, "puzzle image path must be family-relative")
      assert(not path:find("..", 1, true), "puzzle image path must not traverse its family")
      if not seen[path] then
        paths[#paths + 1] = path
        seen[path] = true
      end
    end
    for _, child in pairs(value) do
      visit(child)
    end
  end
  visit(manifest)
  table.sort(paths)
  return paths
end

---@param cacheFs CacheFs
---@return boolean
function AlphPuzzleCache.isReady(cacheFs)
  local manifest = cacheFs:loadLua(AlphPuzzleCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= AlphPuzzleCache.SCHEMA then
    return false
  end
  local ok, paths = pcall(AlphPuzzleCache.referencedPaths, manifest)
  if not ok then
    return false
  end
  for _, path in ipairs(paths) do
    if not cacheFs:exists(path, "file") then
      return false
    end
  end
  return true
end

-- Trusted runtime load: presence plus the current schema identity is
-- sufficient; whole-manifest validation stays with the producer writer.
---@param cacheFs CacheFs
---@return table<string, unknown>
function AlphPuzzleCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(AlphPuzzleCache.manifestPath())
  assert(type(manifest) == "table" and manifest.schema == AlphPuzzleCache.SCHEMA, "alph puzzle manifest is unavailable")
  return manifest
end

return AlphPuzzleCache
