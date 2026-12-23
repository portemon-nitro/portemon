-- CPU-only entry point for the presentation preparation worker. Decodes the
-- resident payload the main thread resolved for one request: mesh upload
-- buffers, image data, or private image derivatives, replying with flat
-- records carrying love Data/ImageData. The payload crosses as its own
-- immutable Data reference, so this state opens no generated file, keeps no
-- parsed bank or asset corpus between jobs, and hands every job's temporary
-- views back after it replies. Never touches love.graphics: GPU realization
-- stays on the main thread.
--
-- The module is resolved through the packaged require path by a small
-- literal bootstrap: the queue starts its thread from that bootstrap, which
-- installs the explicitly supplied development search path when required
-- and then calls run with the queue's channel pair. Requiring this module
-- in any other state only exposes run without starting any work.

local Worker = {}

---@param requestChannel table<string, unknown> borrowed queue request channel
---@param replyChannel table<string, unknown> borrowed queue reply channel
function Worker.run(requestChannel, replyChannel)
  assert(requestChannel and replyChannel, "preparation worker requires its request/reply channels")

  -- Register the embedded runtime's Data types in this receiving
  -- worker state before any channel payload crosses into it.
  pcall(require, "portemon.runtime")
  pcall(require, "love.image")

  local Errors = require("libs.errors.src.Errors")
  local StorageErrors = require("libs.storage.src.errors")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
  local NativeTextureBank = require("libs.assets.src.model.NativeTextureBank")
  local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
  local SceneMesh = require("libs.hgss.src.presentation.SceneMesh")

  ---@param payload unknown
  ---@return love.Data
  local function payloadData(payload)
    assert(
      type(payload) == "userdata" and type(payload.getString) == "function",
      "preparation worker requires its resident payload"
    )
    return payload --[[@as love.Data]]
  end

  local function fail(token, kind, path, cause)
    local text = Errors.is(cause) and Errors.format(cause) or tostring(cause)
    replyChannel:push({ token = token, ok = false, kind = kind, path = path, error = text })
  end

  local function prepareMesh(token, data, path)
    local ok, prepared = pcall(SceneMesh.prepareUpload, payloadData(data), path)
    if not ok then
      fail(token, "mesh", path, prepared)
      return
    end
    replyChannel:push({
      token = token,
      ok = true,
      kind = "mesh",
      path = path,
      vertexData = prepared.vertexData,
      indexData = prepared.indexData,
      vertexCount = prepared.vertexCount,
      indexCount = prepared.indexCount,
      indexType = prepared.indexType,
      centerX = prepared.centerX,
      centerY = prepared.centerY,
      centerZ = prepared.centerZ,
      minX = prepared.minX,
      maxX = prepared.maxX,
      minY = prepared.minY,
      maxY = prepared.maxY,
      minZ = prepared.minZ,
      maxZ = prepared.maxZ,
    })
  end

  -- Generated raster members already contain their canonical indexed or RGBA
  -- payload. Copy only the selected spans into worker-owned Data for the reply.
  local function prepareImageDerivative(token, data, path)
    local function work()
      local raster = assert(RasterImageFormat.view(payloadData(data)))
      local copied = ImageDerivative.copyRaster(raster)
      replyChannel:push({
        token = token,
        ok = true,
        kind = "image-derivative",
        path = path,
        pixelHash = copied.pixelHash,
        width = copied.width,
        height = copied.height,
        representation = copied.representation,
        colors = copied.colors,
        indexData = copied.indexData,
        paletteData = copied.paletteData,
      })
    end
    local ok, err = pcall(work)
    if not ok then
      fail(token, "image-derivative", path, err)
    end
  end

  -- One whole native model bank, already packed by the producer: preparation
  -- validates framing and copies the selected vertex/index spans for upload.
  -- No ROM source and no GPU object.
  local function prepareNativeBank(token, data, path)
    local function work()
      return SceneMesh.prepareNativeBank(payloadData(data))
    end
    local ok, prepared = pcall(work)
    if not ok then
      fail(token, "g4gx", path, prepared)
      return
    end
    replyChannel:push({
      token = token,
      ok = true,
      kind = "g4gx",
      path = path,
      draws = prepared.draws,
    })
  end

  -- One resolved G4TX pair: verify the requested selector against the
  -- envelope and return its already prepared G4IM payload.
  local function prepareNativeTexture(token, data, path, selector)
    local function work()
      assert(
        type(selector) == "table" and type(selector.textureName) == "string",
        "native texture preparation requires a named texture"
      )
      local bank = assert(NativeTextureBank.view(payloadData(data)))
      if bank.textureName ~= selector.textureName or bank.paletteName ~= selector.paletteName then
        error("resolved texture pair selector does not match " .. tostring(path), 0)
      end
      return ImageDerivative.copyRaster(bank.raster)
    end
    local ok, prepared = pcall(work)
    if not ok then
      fail(token, "g4tx", path, prepared)
      return
    end
    replyChannel:push({
      token = token,
      ok = true,
      kind = "image-derivative",
      path = path,
      pixelHash = prepared.pixelHash,
      width = prepared.width,
      height = prepared.height,
      representation = prepared.representation,
      colors = prepared.colors,
      indexData = prepared.indexData,
      paletteData = prepared.paletteData,
    })
  end

  -- Generated .g4im images use the shared raw raster adapter. Other
  -- explicit image paths, such as imported icons and bundled artwork, keep
  -- the ordinary host PNG/image decoder.
  local function prepareImage(token, data, path)
    local function work()
      if path:sub(-5) == ".g4im" then
        return ImageDerivative.imageData(assert(RasterImageFormat.view(payloadData(data))))
      end
      local imageData, imageError = love.image.newImageData(payloadData(data) --[[@as love.FileData]])
      if imageData == nil then
        error("unreadable image source: " .. tostring(path) .. ": " .. tostring(imageError), 0)
      end
      return imageData
    end
    local ok, imageData = pcall(work)
    if not ok then
      fail(token, "image", path, imageData)
      return
    end
    replyChannel:push({ token = token, ok = true, kind = "image", path = path, imageData = imageData })
  end

  -- Materialize the exact selected winner on this worker. Package refs keep
  -- their confined physical read; compressed base refs use the storage
  -- owner's native materialization path. STORE base refs never dispatch here.
  local function prepareSource(token, job)
    assert(type(job.path) == "string" and job.path ~= "", "source preparation requires its logical path")
    assert(type(job.size) == "number" and job.size >= 0, "source preparation requires a declared size")
    assert(
      type(job.sourceId) == "string" and type(job.contentId) == "string",
      "source preparation requires its source identity"
    )
    local packageSource = type(job.physicalPath) == "string"
    local residentSource = type(job.body) == "userdata" and job.method == 8
    assert(
      packageSource ~= residentSource
        and (not packageSource or job.physicalPath ~= "")
        and (not residentSource or (type(job.unsignedCrc32) == "number" and type(job.compressedSha256) == "string")),
      "source preparation requires exactly one selected source representation"
    )
    local fileData ---@type love.Data
    if residentSource then
      local ok, result = pcall(ResidentCache.readBlob, {
        path = job.path,
        sourceId = job.sourceId,
        contentId = job.contentId,
        size = job.size,
        method = job.method,
        body = job.body,
        unsignedCrc32 = job.unsignedCrc32,
        compressedSha256 = job.compressedSha256,
      })
      if not ok then
        local code = StorageErrors.CACHE_READ_FAILED
        local text = tostring(result)
        if Errors.is(result) then
          local failure = result --[[@as Errors.Error]]
          code = failure.code
          text = Errors.format(failure)
        end
        replyChannel:push({
          token = token,
          ok = false,
          kind = "source",
          path = job.path,
          sourceId = job.sourceId,
          contentId = job.contentId,
          code = code,
          error = text,
        })
        return
      end
      fileData = result --[[@as love.Data]]
    else
      local readData = love.filesystem.read --[[@as fun(container: "data", path: string): love.FileData?]]
      ---@type boolean, love.FileData?, unknown
      local callOk, bytes, readError = pcall(readData, "data", job.physicalPath)
      if not callOk then
        readError = bytes
        bytes = nil
      end
      if bytes == nil then
        local text = string.format(
          "%s: selected source %s at %s could not be read: %s",
          StorageErrors.MOD_ASSET_READ_FAILED,
          job.sourceId,
          job.path,
          tostring(readError)
        )
        replyChannel:push({
          token = token,
          ok = false,
          kind = "source",
          path = job.path,
          sourceId = job.sourceId,
          contentId = job.contentId,
          code = StorageErrors.MOD_ASSET_READ_FAILED,
          error = text,
        })
        return
      end
      fileData = bytes --[[@as love.FileData]]
    end
    local actual = fileData:getSize()
    if actual ~= job.size then
      fileData:release()
      local text = string.format(
        "%s: selected source %s at %s carries %d bytes but the manifest declares %d",
        packageSource and StorageErrors.MOD_ASSET_READ_FAILED or StorageErrors.CACHE_READ_FAILED,
        job.sourceId,
        job.path,
        actual,
        job.size
      )
      replyChannel:push({
        token = token,
        ok = false,
        kind = "source",
        path = job.path,
        sourceId = job.sourceId,
        contentId = job.contentId,
        code = packageSource and StorageErrors.MOD_ASSET_READ_FAILED or StorageErrors.CACHE_READ_FAILED,
        error = text,
      })
      return
    end
    replyChannel:push({
      token = token,
      ok = true,
      kind = "source",
      path = job.path,
      sourceId = job.sourceId,
      contentId = job.contentId,
      size = actual,
      payload = fileData,
    })
  end

  while true do
    local job = requestChannel:demand()
    if type(job) ~= "table" or job.op == "shutdown" then
      break
    end
    if job.op == "prepare" and job.kind == "source" then
      prepareSource(job.token, job)
    elseif job.op == "prepare" and job.kind == "mesh" then
      local ok, err = pcall(prepareMesh, job.token, job.data, job.path)
      if not ok then
        fail(job.token, job.kind, job.path, err)
      end
    elseif job.op == "prepare" and job.kind == "image" then
      local ok, err = pcall(prepareImage, job.token, job.data, job.path)
      if not ok then
        fail(job.token, job.kind, job.path, err)
      end
    elseif job.op == "prepare" and job.kind == "image-derivative" then
      local ok, err = pcall(prepareImageDerivative, job.token, job.data, job.path)
      if not ok then
        fail(job.token, job.kind, job.path, err)
      end
    elseif job.op == "prepare" and job.kind == "g4gx" then
      local ok, err = pcall(prepareNativeBank, job.token, job.data, job.path)
      if not ok then
        fail(job.token, job.kind, job.path, err)
      end
    elseif job.op == "prepare" and job.kind == "g4tx" then
      local ok, err = pcall(prepareNativeTexture, job.token, job.data, job.path, job.selector)
      if not ok then
        fail(job.token, job.kind, job.path, err)
      end
    else
      fail(job.token, job.kind, job.path, "unknown preparation request")
    end
  end
end

-- A directly started thread entry carries its channels as chunk arguments;
-- a plain require carries the module name instead and only exposes run.
local directRequest, directReply = ...
if type(directRequest) == "table" and type(directReply) == "table" then
  Worker.run(directRequest, directReply)
end

return Worker
