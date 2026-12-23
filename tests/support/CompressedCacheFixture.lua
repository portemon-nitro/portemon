-- Synthetic compressed-cache input for storage and composition scenarios.
-- Fixture payloads are authored as immutable member bodies (STORE or raw
-- DEFLATE via native LÖVE compression) and served through the same
-- resident reader shape as installed bytes. The retired ZIP-v2 snapshot
-- writer and compiler-worker publication probe are gone with the archive
-- owner they served.

local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")

local CompressedCacheFixture = {}

local function crc32(text)
  local crc = 0xFFFFFFFF
  for index = 1, #text do
    crc = bit.bxor(crc, text:byte(index))
    for _ = 1, 8 do
      if bit.band(crc, 1) ~= 0 then
        crc = bit.bxor(bit.rshift(crc, 1), 0xEDB88320)
      else
        crc = bit.rshift(crc, 1)
      end
    end
  end
  return bit.bxor(crc, 0xFFFFFFFF) % 4294967296
end

---@param data love.Data|string
---@return string
function CompressedCacheFixture.sha256(data)
  return (
    love.data.hash("sha256", data):gsub(".", function(char)
      return string.format("%02x", string.byte(char))
    end)
  )
end

---@param identity table<string, unknown>
---@param path string
---@param text string
---@param method integer?
---@return table<string, unknown>
function CompressedCacheFixture.blob(identity, path, text, method)
  local logical
  if text == "" then
    logical = assert(love.filesystem.newFileData("", path), "zero-size native FileData")
  else
    logical = assert(love.data.newByteData(text), "compressed fixture needs native logical Data")
  end
  local body, chosen = logical, 0
  if #text > 0 and method ~= 0 then
    local ok, candidate = pcall(love.data.compress, "data", "deflate", logical, 1)
    assert(ok, "native ByteData deflate must accept the logical fixture: " .. tostring(candidate))
    assert(type(candidate) == "userdata", "native deflate returns Data")
    if candidate:getSize() < logical:getSize() then
      body, chosen = candidate, 8
    else
      assert(method ~= 8, "a forced DEFLATE fixture must actually be smaller: " .. path)
      candidate:release()
    end
  end
  if method ~= nil then
    assert(chosen == method, "the requested fixture representation is available")
  end
  if body ~= logical then
    logical:release()
  end
  return {
    path = path,
    sourceId = "base:" .. identity.generationId,
    contentId = identity.generationId .. "\0" .. path,
    size = #text,
    method = chosen,
    body = body,
    unsignedCrc32 = crc32(text),
    compressedSha256 = CompressedCacheFixture.sha256(body),
  }
end

---@param versionId string
---@param assets table<string, string>
---@param methods table<string, integer>?
---@return CacheFs reader
---@return ResidentCache store
function CompressedCacheFixture.resident(versionId, assets, methods)
  local identity = { generationId = "fixture-" .. versionId }
  local entries = {}
  for path, text in pairs(assets) do
    entries[#entries + 1] = CompressedCacheFixture.blob(identity, path, text, methods and methods[path] or nil)
  end
  local view = GeneratedCacheFixture.residentEntries(versionId, entries, "base:" .. identity.generationId)
  return view.reader, view.store
end

return CompressedCacheFixture
