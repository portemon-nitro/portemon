-- Synthetic compressed-cache input for storage and composition scenarios. The
-- fixture uses native LÖVE Data/compression and the production Zip32 framing,
-- but never the production packer, archive writer, or hydration owner: tests
-- must be able to author the new persisted contract before that code exists.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local LuaWriter = require("libs.codec.src.LuaWriter")
local ResidentCache = require("libs.storage.src.ResidentCache")
local SnapshotArchive = require("tests.support.SnapshotArchive")
local Zip32 = require("libs.codec.src.Zip32")

local CompressedCacheFixture = {}
CompressedCacheFixture.SCHEMA = "portemon-cache-zip-v2"

---@param data love.Data|string
---@return string
function CompressedCacheFixture.sha256(data)
  return (love.data.hash("sha256", data):gsub(".", function(char)
    return string.format("%02x", string.byte(char))
  end))
end

-- Real compiler-thread entry for the publication-boundary scenario. Only the
-- synthetic family stage and ROM open are replaced; PreparedArtifact sealing,
-- CompilerWorker completion transport, native compression/Data, and thread
-- channels remain production code. Trace records share the result channel so
-- validation-before-compression is observable without a mock worker.
function CompressedCacheFixture.publicationWorkerSource()
  return [[
local input, output, developmentPath = ...
if type(developmentPath) == "string" and developmentPath ~= "" then
  package.path = developmentPath
end
pcall(require, "love.data")
pcall(require, "love.timer")
local RomFs = require("romdump.src.source.RomFs")
RomFs.open = function()
  return { close = function() end }
end
local PngEncoder = require("romdump.src.digest.PngEncoder")
local PreparedArtifact = require("romdump.src.build.PreparedArtifact")
local realFinish = PreparedArtifact.finishSuccess
PreparedArtifact.finishSuccess = function(self, result)
  local sealed = realFinish(self, result)
  output:push({ probe = "validated" })
  return sealed
end
local realCompress = love.data.compress
love.data.compress = function(container, format, ...)
  if format == "deflate" then
    output:push({ probe = "compress" })
  end
  return realCompress(container, format, ...)
end
local Worker = require("romdump.src.build.CompilerWorker")
Worker.execute = function(job, context)
  local artifact = PreparedArtifact.new({
    cacheFs = assert(context.cacheFs),
    facts = context.artifactFacts,
    generationId = job.generationId,
    epoch = job.epoch,
    kind = job.kind,
    key = job.key,
    jobKey = job.kind .. ":" .. job.key,
  })
  local scenePath = "data/generated/maps/" .. job.key .. "/scene.lua"
  local imagePath = "assets/generated/maps/" .. job.key .. "/deferred.png"
  artifact:addOwnedRoot("data/generated/maps/" .. job.key)
  artifact:addOwnedRoot("assets/generated/maps/" .. job.key)
  if job.payload.fail then
    artifact:write("data/generated/maps/" .. job.key .. "/private.lua", "never publish")
    error("synthetic validation failure", 0)
  end
  artifact:write(scenePath, string.rep("validated-before-pack\n", 64))
  artifact:deferImage(imagePath, 1, 1, string.char(255, 0, 0, 255))
  artifact:write(imagePath, PngEncoder.encode(1, 1, string.char(255, 0, 0, 255)))
  local sealed = artifact:finishSuccess({ marker = "native-worker-ready" })
  return { status = "prepared", sealed = sealed }
end
Worker.run(1, input, output)
]]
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
  if #text > 0 and method ~= 0 and path:sub(-4) ~= ".png" then
    local ok, candidate = pcall(love.data.compress, "data", "deflate", logical, 1)
    Assert.isTrue(ok, "native ByteData deflate must accept the logical fixture: " .. tostring(candidate))
    Assert.equal(type(candidate), "userdata", "native deflate returns Data")
    if candidate:getSize() < logical:getSize() then
      body, chosen = candidate, 8
      local roundTrip = assert(
        love.data.decompress("data", "deflate", candidate),
        "native raw DEFLATE ByteData round-trip returns Data"
      )
      Assert.equal(roundTrip:type(), "Data", "the native ByteData raw-DEFLATE overload returns generic Data")
      Assert.equal(roundTrip:getString(), text, "native ByteData raw DEFLATE is byte-exact")
      roundTrip:release()
    else
      Assert.isTrue(method ~= 8, "a forced DEFLATE fixture must actually be smaller: " .. path)
      candidate:release()
    end
  end
  if method ~= nil then
    Assert.equal(chosen, method, "the requested fixture representation is available")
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
    unsignedCrc32 = SnapshotArchive.crc32(text),
    compressedSha256 = CompressedCacheFixture.sha256(body),
  }
end

---@param identity table<string, unknown>
---@param sequence integer
---@param entries table<string, unknown>[]
---@param options table<string, unknown>?
---@return table<string, unknown>
function CompressedCacheFixture.cut(identity, sequence, entries, options)
  options = options or {}
  local sorted = {}
  for index, entry in ipairs(entries) do
    sorted[index] = entry
  end
  table.sort(sorted, function(first, second)
    return first.path < second.path
  end)
  local artifacts = {}
  for index, artifact in ipairs(options.artifacts or {}) do
    local copy = {}
    for key, value in pairs(artifact) do
      copy[key] = value
    end
    artifacts[index] = copy
  end
  return {
    schema = options.schema or CompressedCacheFixture.SCHEMA,
    generationId = identity.generationId,
    identity = identity,
    epoch = options.epoch or 1,
    sequence = sequence,
    entries = sorted,
    artifacts = artifacts,
    milestones = options.milestones or {},
    firstPlay = options.firstPlay == true,
    complete = options.complete == true,
  }
end

local function rowFor(path, body, logicalSize, crc, method, offset)
  return {
    path = path,
    uncompressedSize = logicalSize,
    unsignedCrc32 = crc,
    method = method,
    compressedSize = body:getSize(),
    offset = offset,
  }
end

-- Write one exact standard ZIP. Asset bodies are already ZIP member bodies;
-- only the small manifest is authored here as STORE text. Returned spans are
-- zero-based native offsets into the emitted archive bytes.
---@param root string
---@param cut table<string, unknown>
---@param mutate fun(index: table<string, unknown>, bodies: table<string, love.Data>)?
---@return { bytes: string, index: table<string, unknown>, bodies: table<string, love.Data> }
function CompressedCacheFixture.write(root, cut, mutate)
  local index = {
    schema = cut.schema,
    identity = {},
    sequence = cut.sequence,
    complete = cut.complete,
    firstPlay = cut.firstPlay,
    milestones = cut.milestones,
    entries = {},
    artifacts = {},
  }
  local bodies = {}
  for _, entry in ipairs(cut.entries) do
    bodies[entry.path] = entry.body
  end
  for key, value in pairs(cut.identity) do
    index.identity[key] = value
  end
  local positions = {}
  for position, entry in ipairs(cut.entries) do
    positions[entry.path] = position
    index.entries[position] = {
      path = entry.path,
      uncompressedSize = entry.size,
      unsignedCrc32 = entry.unsignedCrc32,
      method = entry.method,
      compressedSize = entry.body:getSize(),
      compressedSha256 = entry.compressedSha256,
    }
  end
  if mutate ~= nil then
    mutate(index, bodies)
  end
  for _, artifact in ipairs(cut.artifacts) do
    local copy = {}
    for key, value in pairs(artifact) do
      copy[key] = value
    end
    copy.files = {}
    for position, path in ipairs(artifact.files or {}) do
      copy.files[position] = assert(positions[path], "artifact names a fixture member: " .. path)
    end
    index.artifacts[#index.artifacts + 1] = copy
  end

  local localParts, centralParts = {}, {}
  local offset = 0
  for position, entry in ipairs(index.entries) do
    local source = assert(cut.entries[position], "fixture index keeps sorted member order")
    local body = assert(bodies[source.path], "fixture member has a body")
    entry.compressedSize = body:getSize()
    if entry.localHeaderOffset == nil then
      entry.localHeaderOffset = offset
    end
    local row = rowFor(entry.path, body, source.size, source.unsignedCrc32, source.method, offset)
    local header = Zip32.localHeader(row)
    localParts[#localParts + 1] = header .. body:getString()
    centralParts[#centralParts + 1] = Zip32.centralRecord(row)
    offset = offset + #header + body:getSize()
  end
  local manifest = LuaWriter.encode(index)
  local manifestData = assert(love.data.newByteData(manifest))
  local manifestRow = rowFor(
    "cache-index.lua",
    manifestData,
    #manifest,
    SnapshotArchive.crc32(manifest),
    0,
    offset
  )
  local manifestHeader = Zip32.localHeader(manifestRow)
  manifestData:release()
  local localBytes = table.concat(localParts) .. manifestHeader .. manifest
  centralParts[#centralParts + 1] = Zip32.centralRecord(manifestRow)
  local centralBytes = table.concat(centralParts)
  local bytes = localBytes .. centralBytes .. Zip32.endRecord(#centralParts, #centralBytes, #localBytes)
  Assert.isTrue(love.filesystem.createDirectory(root), "compressed fixture root is writable")
  Assert.isTrue(love.filesystem.write(root .. "/cache.zip", bytes), "compressed fixture archive is writable")

  if mutate == nil then
    local mountId = "compressed-fixture-" .. tostring({}):match("0x(%x+)")
    local archiveData = assert(love.filesystem.newFileData(bytes, mountId .. ".zip"))
    Assert.isTrue(love.filesystem.mount(archiveData, mountId .. ".zip", mountId), "the synthetic v2 bytes are a standard native ZIP")
    local mountedOk, mountedFailure = pcall(function()
      Assert.isTrue(love.filesystem.read(mountId .. "/cache-index.lua") ~= nil, "standard ZIP carries the manifest")
      for _, entry in ipairs(index.entries) do
        local logical = assert(
          love.filesystem.read("data", mountId .. "/" .. entry.path),
          "standard ZIP carries the logical member: " .. entry.path
        )
        Assert.equal(logical:getSize(), entry.uncompressedSize, "standard ZIP reports logical size: " .. entry.path)
        logical:release()
      end
    end)
    love.filesystem.unmount(mountId .. ".zip")
    archiveData:release()
    Assert.isTrue(mountedOk, "standard ZIP fixture readback: " .. tostring(mountedFailure))
  end
  return { bytes = bytes, index = index, bodies = bodies }
end

---@param versionId string
---@param assets table<string, string>
---@param methods table<string, integer>?
---@return CacheFs reader
---@return ResidentCache store
function CompressedCacheFixture.resident(versionId, assets, methods)
  local identity = { generationId = "fixture-" .. versionId }
  local store = ResidentCache.new(versionId, "base:" .. identity.generationId)
  local entries = {}
  for path, text in pairs(assets) do
    entries[#entries + 1] = CompressedCacheFixture.blob(identity, path, text, methods and methods[path] or nil)
  end
  store:commit(store:prepare(entries))
  return CacheFs.fromStore(store), store
end

return CompressedCacheFixture
