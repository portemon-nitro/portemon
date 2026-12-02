-- The generated asset bytes a committed compile produces live in memory as
-- immutable ZIP member bodies: one owner prepares a whole batch privately,
-- publishes it in one non-yielding commit, and materializes logical bytes only
-- when a reader asks. Nothing here knows job keys, ROM identity, or eviction.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local StorageErrors = require("libs.storage.src.errors")

local T = {}

local SOURCE_ID = "base:probe-generation"
local VERSION = "resident-probe"

---@return table
local function requireResidentCache()
  local ok, resident = pcall(require, "libs.storage.src.ResidentCache")
  Assert.isTrue(
    ok and resident ~= nil and type(resident.new) == "function",
    "no resident generated-byte owner exists to publish compiled output in memory: " .. tostring(resident)
  )
  return resident --[[@as table]]
end

local function byteData(text)
  return assert(love.data.newByteData(text), "the probe needs a real LÖVE Data buffer")
end

---@param path string
---@param text string
---@return table entry
local function entry(path, text)
  local logical = byteData(text)
  local packed = requireResidentCache().pack(logical, path)
  return {
    path = path,
    body = packed.body,
    size = packed.size,
    method = packed.method,
    unsignedCrc32 = packed.unsignedCrc32,
    compressedSha256 = packed.compressedSha256,
    sourceId = SOURCE_ID,
    contentId = "probe-generation\0" .. path,
  }
end

local function newOwner()
  return requireResidentCache().new(VERSION, SOURCE_ID)
end

-- A refused preparation may report a typed failure or raise; either way the
-- batch must not reach the visible mapping.
local function assertRefused(fn, message)
  local ok, result = pcall(fn)
  Assert.isTrue(not ok or result == nil, message)
end

-- Compiled output becomes reachable only through one commit: a prepared batch
-- that is never committed publishes nothing, and the bytes a reader gets back
-- are the very buffer the owner committed rather than a serialized copy.
function T.committed_bytes_are_visible_only_after_one_commit()
  local owner = newOwner()
  local scene = entry("data/generated/field/30/scene.lua", "return { mapId = 30 }\n")
  local atlas = entry("assets/generated/field/30/atlas.g4im", "PNGDATA")

  local prepared = assert(owner:prepare({ scene, atlas }), "a confined batch prepares")
  Assert.isNil(owner:resolveAsset(scene.path), "a prepared entry is not visible before its commit")
  Assert.isNil(owner:readData(scene.path), "a prepared entry lends no bytes before its commit")
  Assert.equal(#owner:paths(""), 0, "an uncommitted batch adds no visible path")

  owner:commit(prepared)
  local resolved = assert(owner:resolveAsset(scene.path), "a committed entry resolves")
  Assert.equal(resolved.sourceId, SOURCE_ID, "the resolved reference carries the store's source identity")
  Assert.equal(resolved.path, scene.path, "the resolved reference names its logical path")
  Assert.equal(resolved.size, scene.size, "the resolved reference reports its payload size")
  Assert.isTrue(resolved.path:find("^data/generated/") ~= nil, "a resident path stays a logical generated path")

  local borrowed = assert(owner:readData(scene.path), "a committed entry materializes its bytes")
  Assert.equal(borrowed:getSize(), scene.size, "the logical buffer reports the committed payload size")
  Assert.equal(borrowed:getString(), "return { mapId = 30 }\n", "the logical buffer holds the committed bytes")
  if scene.method == 0 then
    Assert.isTrue(borrowed == resolved.body, "STORE reads borrow the committed body")
  else
    Assert.isTrue(borrowed ~= resolved.body, "DEFLATE reads allocate logical bytes without replacing the body")
    borrowed:release()
  end
  Assert.isTrue(owner:readData(atlas.path) == atlas.body, "STORE members lend their own body")

  local listed = owner:paths("data/generated/")
  Assert.equal(#listed, 1, "a prefix lists only the entries beneath it")
  Assert.equal(listed[1], scene.path, "the prefix list carries the logical path")
  Assert.equal(#owner:paths(""), 2, "the whole store lists both generated roots")
  owner:close()
end

-- A batch that a producer got wrong must change nothing: unconfined or
-- duplicate paths and a foreign source identity are refused while the already
-- committed entries keep serving their bytes.
function T.rejected_preparation_leaves_committed_bytes_untouched()
  local owner = newOwner()
  local committed = entry("data/generated/field/31/scene.lua", "committed")
  owner:commit(owner:prepare({ committed }))
  local stable = assert(owner:resolveAsset(committed.path), "the baseline entry is visible")

  local traversal = entry("data/generated/../../saves/heartgold/game.lua", "escape")
  assertRefused(function()
    return owner:prepare({ traversal })
  end, "a path escaping the generated roots must be refused")
  Assert.equal(#owner:paths(""), 1, "a refused batch adds no entry")
  Assert.equal(owner:readData(committed.path):getString(), "committed", "a refused batch keeps committed bytes")

  local duplicate = entry(committed.path, "shadow")
  assertRefused(function()
    return owner:prepare({ committed, duplicate })
  end, "one batch cannot carry the same logical path twice")

  local foreign = entry("data/generated/field/31/other.lua", "other")
  foreign.sourceId = "base:someone-else"
  assertRefused(function()
    return owner:prepare({ foreign })
  end, "entries from another generation may not enter this store")

  local outsideRoot = entry("saves/heartgold/game.lua", "not generated")
  assertRefused(function()
    return owner:prepare({ outsideRoot })
  end, "a path outside the generated roots is not a resident entry")

  local aliased = entry("data/generated/field/31/../31/scene.lua", "aliased")
  assertRefused(function()
    return owner:prepare({ aliased })
  end, "an aliased path must not address a resident entry")

  local embeddedNul = entry("data/generated/field/31/scene.lua\0.g4im", "nul")
  assertRefused(function()
    return owner:prepare({ embeddedNul })
  end, "a path with an embedded NUL is refused")

  local misreported = entry("data/generated/field/31/short.lua", "longer than claimed")
  misreported.size = 3
  assertRefused(function()
    return owner:prepare({ misreported })
  end, "an entry whose size contradicts its buffer is refused")

  -- A batch is prepared as a whole: one bad entry publishes none of its
  -- neighbours either.
  local goodNeighbour = entry("data/generated/field/31/new.lua", "new")
  assertRefused(function()
    return owner:prepare({ goodNeighbour, embeddedNul })
  end, "one rejected entry refuses the whole batch")
  Assert.isNil(owner:resolveAsset(goodNeighbour.path), "a refused batch publishes no part of itself")

  Assert.isTrue(owner:resolveAsset(committed.path) == stable, "the committed reference is unchanged")
  owner:close()
end

-- Closing revokes new lookups without invalidating what a consumer already
-- borrowed: readers that outlive retirement finish their work on the bytes
-- they hold, and a second close is a no-op.
function T.close_revokes_new_lookups_and_keeps_borrowed_bytes_readable()
  local owner = newOwner()
  local scene = entry("data/generated/field/32/scene.lua", "borrowed")
  owner:commit(owner:prepare({ scene }))
  local borrowed = assert(owner:readData(scene.path), "the consumer borrows its bytes while the view is live")

  owner:close()
  Assert.isNil(owner:resolveAsset(scene.path), "a closed view resolves nothing new")
  Assert.isNil(owner:readData(scene.path), "a closed view lends nothing new")
  Assert.equal(#owner:paths(""), 0, "a closed view lists nothing")
  Assert.equal(borrowed:getString(), "borrowed", "the borrowed buffer stays readable after retirement")
  if scene.method == 8 then
    borrowed:release()
  end

  owner:close()
  Assert.isNil(owner:readData(scene.path), "closing twice stays closed")
end

-- A valid level-1 raw stream rejected by the pinned native raw-DEFLATE API is
-- materialized through the storage owner's transient gzip framing path. The
-- wrapper never survives the call, and a damaged body remains a typed failure.
function T.valid_level_one_deflate_uses_native_gzip_fallback_without_retaining_wrappers()
  local ResidentCache = requireResidentCache()
  local path = "data/generated/field/33/source-index.rgba8"
  local parts = {}
  for slot = 0, 255 do
    if slot % 8 < 4 then
      parts[#parts + 1] = string.char(65 + slot % 4, 68 + slot % 3, 72 + slot % 2, 255)
    else
      parts[#parts + 1] = "\0\0\0\0"
    end
  end
  local logical = byteData(table.concat(parts))
  local packed = ResidentCache.pack(logical, path)
  Assert.equal(packed.method, 8, "the repeated logical fixture selects raw DEFLATE")
  local reference = {
    path = path,
    sourceId = SOURCE_ID,
    contentId = "probe-generation\0" .. path,
    size = packed.size,
    method = packed.method,
    body = packed.body,
    unsignedCrc32 = packed.unsignedCrc32,
    compressedSha256 = packed.compressedSha256,
  }
  local realDecompress = love.data.decompress
  local formats, wrappers = {}, {}
  -- The pinned native raw-DEFLATE API rejects some valid level-1 streams,
  -- but the rejection is build-dependent: force the first raw attempt to
  -- fail so the gzip-framing fallback is always exercised deterministically.
  local forceRawFailure = true
  love.data.decompress = function(container, format, data)
    formats[#formats + 1] = format
    if format == "gzip" then
      wrappers[#wrappers + 1] = data
    end
    if format == "deflate" and forceRawFailure then
      forceRawFailure = false
      error("simulated raw DEFLATE rejection for fallback coverage", 0)
    end
    return realDecompress(container, format, data)
  end
  local materialized
  local ok, failure = xpcall(function()
    materialized = assert(ResidentCache.readBlob(reference))
    Assert.equal(materialized:getString(), table.concat(parts), "the fallback returns every logical byte")
    Assert.deepEqual(formats, { "deflate", "gzip" }, "raw native decompression is attempted before gzip framing")
    Assert.equal(#wrappers, 1, "one affected member owns one transient wrapper")
    Assert.isTrue(not pcall(wrappers[1].getSize, wrappers[1]), "the successful wrapper is released before return")

    local bytes = reference.body:getString()
    bytes = bytes:sub(1, -2) .. string.char((bytes:byte(-1) + 1) % 256)
    local damaged = assert(love.data.newByteData(bytes))
    local damagedReference = {}
    for key, value in pairs(reference) do
      damagedReference[key] = value
    end
    damagedReference.body = damaged
    local readFailure = Assert.throws(function()
      ResidentCache.readBlob(damagedReference)
    end)
    Assert.isTrue(Errors.is(readFailure), "a failed native fallback stays typed")
    Assert.equal(readFailure.code, StorageErrors.CACHE_READ_FAILED)
    Assert.equal(readFailure.context.path, path, "the failure names the logical member")
    Assert.isTrue(tostring(readFailure.context.cause):find("raw DEFLATE", 1, true) ~= nil, "the raw cause is retained")
    Assert.isTrue(tostring(readFailure.context.cause):find("gzip", 1, true) ~= nil, "the fallback cause is retained")
    Assert.equal(#wrappers, 2, "the failed member also owns one wrapper")
    Assert.isTrue(not pcall(wrappers[2].getSize, wrappers[2]), "the failed wrapper is released before raising")
    Assert.equal(reference.body:getSize(), packed.body:getSize(), "the original body remains unchanged")
    damaged:release()
  end, debug.traceback)
  love.data.decompress = realDecompress
  if materialized ~= nil then
    materialized:release()
  end
  reference.body:release()
  logical:release()
  if not ok then
    error(failure, 0)
  end
end

return { tests = T }
