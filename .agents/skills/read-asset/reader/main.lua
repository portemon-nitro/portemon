-- Windowless inspector. Opens the prepared snapshot into a private resident
-- view and reads generated logical bytes from it, so the inspector sees
-- exactly the members the next boot would hydrate; a generated root that only
-- carries old loose files is not a cache and is refused.
local function parse(argv)
  local opts = {}
  local valid = {
    ["--repo-root"] = "root",
    ["--version"] = "version",
    ["--path"] = "path",
    ["--output"] = "output",
    ["--list"] = "list",
    ["--message-text"] = "messageText",
  }
  if #argv % 2 ~= 0 then
    error("each reader option requires a value")
  end
  for i = 1, #argv, 2 do
    local key = valid[argv[i]]
    if not key or opts[key] ~= nil or not argv[i + 1] or argv[i + 1] == "" then
      error("invalid or duplicate option: " .. tostring(argv[i]))
    end
    opts[key] = argv[i + 1]
  end
  if not opts.root or (opts.version ~= "heartgold" and opts.version ~= "soulsilver") then
    error("reader requires --repo-root and a supported --version")
  end
  local modes = 0
  for _, mode in ipairs({ "path", "list", "messageText" }) do
    if opts[mode] ~= nil then
      modes = modes + 1
    end
  end
  if modes ~= 1 then
    error("reader requires exactly one of --list DIRECTORY, --path FILE, or --message-text BANK")
  end
  if opts.list ~= nil and opts.output ~= nil then
    error("--list takes no --output")
  end
  if opts.list == nil and opts.output == nil then
    error("--path and --message-text require --output FILE")
  end
  return opts
end

-- Writes one output file through the checked open/write/close sequence, so a
-- failed write never leaves a partial decoded file behind.
local function writeOutput(output, bytes)
  local file, openError = io.open(output, "wb")
  if not file then
    error("could not open decoded output: " .. tostring(openError))
  end
  local written, writeError = file:write(bytes)
  local closed, closeError = file:close()
  if not written or not closed then
    os.remove(output)
    error("could not write decoded output: " .. tostring(writeError or closeError))
  end
end

local function hashHex(algorithm, bytes)
  return (
    love.data.hash(algorithm, bytes):gsub(".", function(char)
      return string.format("%02x", char:byte())
    end)
  )
end

local function sha1hex(bytes)
  return hashHex("sha1", bytes)
end

local function report(cachePath, output, bytes)
  print("decoded_file=" .. output)
  print("cache_path=" .. cachePath)
  print("bytes=" .. #bytes)
  print("sha1=" .. sha1hex(bytes))
end

local function inspectAsset(path, bytes)
  if path:sub(-5) == ".g4im" then
    local raster = assert(require("libs.assets.src.RasterImageFormat").read(bytes))
    print("format=g4im-v" .. require("libs.assets.src.RasterImageFormat").VERSION)
    print("width=" .. raster.width)
    print("height=" .. raster.height)
    print("representation=" .. raster.representation)
    print("colors=" .. raster.colors)
    print("pixel_sha256=" .. hashHex("sha256", raster.pixelHash))
  elseif path:sub(-5) == ".g4tx" then
    local pair = assert(require("libs.assets.src.model.NativeTextureBank").read(bytes))
    print("format=g4tx-v" .. require("libs.assets.src.model.NativeTextureBank").VERSION)
    print("texture_name=" .. pair.textureName)
    print("palette_name=" .. tostring(pair.paletteName))
    print("width=" .. pair.raster.width)
    print("height=" .. pair.raster.height)
    print("representation=" .. pair.raster.representation)
    print("colors=" .. pair.raster.colors)
    print("pixel_sha256=" .. hashHex("sha256", pair.raster.pixelHash))
  elseif path:sub(-5) == ".g4gx" then
    local bank = assert(require("libs.assets.src.model.NativeGxFormat").read(bytes))
    print("format=g4gx-v" .. require("libs.assets.src.model.NativeGxFormat").VERSION)
    print("draw_count=" .. bank.drawCount)
    for index, draw in ipairs(bank.draws) do
      print(
        string.format(
          "draw=%d vertices=%d indices=%d index_width=%d min=%g,%g,%g max=%g,%g,%g center=%g,%g,%g",
          index - 1,
          draw.vertexCount,
          draw.indexCount,
          draw.indexWidth,
          draw.minX,
          draw.minY,
          draw.minZ,
          draw.maxX,
          draw.maxY,
          draw.maxZ,
          draw.centerX,
          draw.centerY,
          draw.centerZ
        )
      )
    end
  end
end

local function readAsset(cacheFs, path, output)
  local bytes = cacheFs:read(path)
  if bytes == nil then
    error("cache file is absent after preparation: " .. path)
  end
  writeOutput(output, bytes)
  report(path, output, bytes)
  inspectAsset(path, bytes)
end

-- Human-readable export of one compact message bank: the authoritative codec
-- decodes every message in id order, and LuaWriter serializes the result. The
-- export keeps normalized tokens because display text alone cannot show
-- trainer-name packing, control arguments, or tokens after EOS.
local function exportMessages(cacheFs, path, output, modules)
  local FieldMessageCache = modules.FieldMessageCache
  local FieldMessageAsset = modules.FieldMessageAsset
  local digits = path:match("^data/generated/field/messages/banks/(%d+)%.g4msg$")
  if digits == nil then
    error("message export requires one canonical message bank path, got: " .. path)
  end
  local bankId = tonumber(digits)
  if FieldMessageCache.bankPath(bankId) ~= path then
    error("message export requires the canonical bank path for bank " .. tostring(bankId))
  end
  local bytes = cacheFs:read(path)
  if bytes == nil then
    error("cache file is absent after preparation: " .. path)
  end
  FieldMessageAsset.validate(bytes, bankId)
  local view = FieldMessageAsset.open(bytes, bankId)
  local messages = {}
  for messageId = 0, view.messageCount - 1 do
    local template = FieldMessageAsset.message(view, messageId)
    messages[messageId] = { text = template.text, tokens = template.tokens }
  end
  local chunk = modules.LuaWriter.encode({
    bankId = bankId,
    messageCount = view.messageCount,
    messages = messages,
  })
  writeOutput(output, chunk)
  report(path, output, chunk)
end

local function listAssets(cacheFs, directory)
  if not cacheFs:exists(directory, "directory") then
    error("cache directory is absent after preparation: " .. directory)
  end
  local count = 0
  local function walk(path)
    local entries = cacheFs:getDirectoryItems(path)
    table.sort(entries)
    for _, name in ipairs(entries) do
      local child = path == "" and name or path .. "/" .. name
      local info = cacheFs:getInfo(child)
      if info and info.type == "directory" then
        walk(child)
      elseif info and info.type == "file" then
        count = count + 1
        if count > 2000 then
          error("listing exceeds 2000 files; choose a narrower directory")
        end
        print(child)
      end
    end
  end
  walk(directory)
  print("listed_files=" .. count)
end

-- The prepared snapshot as one private resident reader: a read-only
-- native coordinator hydrates the current snapshot and lends its store
-- through the same CacheFs view runtime consumers use. The reader
-- submits no work and persists nothing; a missing or stale snapshot is
-- an actionable error, never a silent regeneration.
---@param versionId string
---@return table<string, unknown> cacheFs
---@return fun() cleanup
local function openSnapshot(versionId)
  local runtime = require("portemon.runtime")
  local ProducerFingerprint = require("romdump.src.ProducerFingerprint")
  local receipt, receiptFailure = ProducerFingerprint.current(true, runtime.info())
  if receipt == nil then
    error("producer receipt is unavailable: " .. tostring(receiptFailure and receiptFailure.message or receiptFailure))
  end
  local producer = runtime.newProducer()
  local RomArchive = require("romdump.src.source.RomArchive")
  local binding, bindingError = RomArchive.sourceSelection(versionId)
  local ProductionSession = require("romdump.src.build.ProductionSession")
  local coordinator = ProductionSession.new({
    producer = producer,
    receipt = receipt,
    versionId = versionId,
    mode = "batch",
    binding = binding,
    bindingError = bindingError,
    readOnly = true,
  })
  local deadline = love.timer.getTime() + 120
  while true do
    coordinator:update(love.timer.getTime(), false)
    local reader = coordinator:reader()
    if reader ~= nil and coordinator:identity() ~= nil then
      return reader, function()
        coordinator:close()
        producer:shutdown()
      end
    end
    local status = coordinator.session:status()
    if status ~= nil and status.state == "failed" then
      coordinator:close()
      producer:shutdown()
      error("no readable prepared snapshot for " .. versionId)
    end
    if love.timer.getTime() >= deadline then
      coordinator:close()
      producer:shutdown()
      error("no readable prepared snapshot for " .. versionId .. " within the reader window")
    end
    love.timer.sleep(0.001)
  end
end

function love.load(argv)
  local ok, result = pcall(function()
    local opts = parse(argv)
    package.path = opts.root .. "/?.lua;" .. opts.root .. "/?/init.lua;" .. package.path
    local cacheFs, cleanup = openSnapshot(opts.version)
    local okRead, readFailure = pcall(function()
      if opts.messageText then
        exportMessages(cacheFs, opts.messageText, opts.output, {
          FieldMessageCache = require("libs.assets.src.field.FieldMessageCache"),
          FieldMessageAsset = require("libs.assets.src.field.FieldMessageAsset"),
          LuaWriter = require("libs.codec.src.LuaWriter"),
        })
      elseif opts.path then
        readAsset(cacheFs, opts.path, opts.output)
      else
        listAssets(cacheFs, opts.list)
      end
    end)
    cleanup()
    if not okRead then
      error(readFailure, 0)
    end
    return
  end)
  if not ok then
    io.stderr:write("read-asset: " .. tostring(result) .. "\n")
    love.event.quit(1)
  else
    love.event.quit(0)
  end
end
