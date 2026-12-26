-- Headless ROM/asset command runner for the romdump CLI. Each command prints
-- machine-readable output and exits with a status code so agents and scripts
-- can drive imports and verification without a human. Synchronous commands quit
-- inside load(); the ROM import is a coroutine pumped by update() so progress
-- stays responsive. All love coupling lives here; the underlying work is done
-- by the romdump app and the shared libraries under libs/

local GameVersion = require("romdump.src.source.GameVersion")
local RomImporter = require("romdump.src.source.RomImporter")
local Errors = require("libs.errors.src.Errors")
local Cli = require("romdump.src.cli.Cli")

local Runner = {}

-- Versions with a strict persisted source binding. The binding is metadata
-- only: no ROM is opened here, and a complete current cache builds nothing
-- on the batch path without touching its source.
local function readyVersions()
  local out = {}
  for _, id in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(id) then
      out[#out + 1] = id
    end
  end
  return out
end

-- The one invocation-owned native producer and its frozen receipt,
-- created lazily by commands that need production and shut down before
-- the process quits. Module registration alone starts no pool.
local function invocationProducer()
  if Runner._producer == nil then
    local runtime = require("portemon.runtime")
    local ProducerFingerprint = require("romdump.src.ProducerFingerprint")
    local receipt, failure = ProducerFingerprint.current(Runner.opts ~= nil and Runner.opts.dev == true, runtime.info())
    assert(receipt ~= nil, "producer receipt is required: " .. tostring(failure and failure.message or failure))
    Runner._producer = runtime.newProducer()
    Runner._receipt = receipt
  end
  return Runner._producer, Runner._receipt
end

local function shutdownProducer()
  if Runner._producer ~= nil then
    local producer = Runner._producer
    Runner._producer = nil
    Runner._receipt = nil
    producer:shutdown()
  end
end

-- Dispatch the parsed command. Cli.parse rejects conflicting commands, so
-- exactly one action runs per invocation; a missing command is a usage fault.
function Runner.load(opts)
  Runner.opts = opts or {}
  Runner.importer = nil

  local command = Runner.opts.command
  if command == "import" then
    assert(Runner.opts.romPath, "import requires a ROM path")
    return Runner._startImport(Runner.opts.romPath)
  end
  if command == "build-cache" then
    return Runner._runBuildCache()
  end
  if command == "check-derived-cache" then
    return Runner._runCheckDerivedCache()
  end
  if command == "discover-app" then
    return Runner._runDiscoverApp()
  end
  if command == "probe-rom" then
    return Runner._runProbeRom()
  end
  if command == "prepare-cache" then
    return Runner._runPrepareCache()
  end
  print(
    "romdump: no command given (expected --import-rom, --check-derived-cache, --build-cache,"
      .. " --discover-app, --probe-rom, or --prepare-cache)"
  )
  love.event.quit(Cli.EXIT_USAGE)
end

-- Direct ROM-only discovery: never touches the import/cache pipeline.
-- AppDiscovery is lazy-required so no other command pays for loading it.
function Runner._runDiscoverApp()
  local opts = Runner.opts
  local AppDiscovery = require("romdump.src.appdiscovery.AppDiscovery")
  local producer = invocationProducer()
  local result, err = AppDiscovery.runPath({
    romPath = opts.romPath,
    target = opts.discoveryTarget,
    outputPath = opts.outputPath,
    resourceDetails = opts.resourceDetails,
    producer = producer,
  })
  if not result then
    print("appdiscovery failed [" .. tostring(err and err.code or "ERROR") .. "]: " .. Errors.format(err))
    shutdownProducer()
    return love.event.quit(1)
  end
  local s = result.summary
  local targetLabel
  if s.target.kind == "arm9-main" then
    targetLabel = string.format("arm9-main template 0x%08X", s.target.templateAddress)
  else
    targetLabel = "overlay " .. s.target.overlayId
  end
  print("app discovery complete: " .. result.outputPath)
  print(
    "  "
      .. targetLabel
      .. " ("
      .. s.versionId
      .. "): "
      .. s.entrypointCandidateCount
      .. " entrypoint candidate(s), "
      .. s.functionCount
      .. " function(s), "
      .. s.applicationGapCount
      .. " application gap(s)"
  )
  print(
    "  resources: "
      .. s.resourceFileCount
      .. " file(s), "
      .. s.narcCount
      .. " NARC(s), "
      .. s.narcMemberCount
      .. " member(s), "
      .. s.resourceGapCount
      .. " gap(s)"
  )
  shutdownProducer()
  love.event.quit(0)
end

-- Build the derived cache from every registered source; with an explicit
-- ROM path the source is registered first and the build runs when the
-- registration completes.
function Runner._runBuildCache()
  local opts = Runner.opts
  if opts.romPath then
    return Runner._startImport(opts.romPath)
  end
  local targets = readyVersions()
  if #targets > 0 then
    return Runner._runBuild({ allowCompileExclusions = opts.allowCompileExclusions, dev = opts.dev })
  end
  print("build-cache: no registered source; pass a ROM path")
  return love.event.quit(Cli.EXIT_USAGE)
end

-- Explicit manual check that the current derived cache is usable without
-- recompiling. Generated bytes are resident only: this command inspects the
-- generation the snapshot owner hydrated for the selected version, walks the
-- exhaustive inventory for that exact identity, and fails on a foreign or
-- absent generation, missing planning metadata, or a damaged payload.
-- Ordinary startup and warm reuse never invoke this walk. Read-only: it
-- performs no repair and no writes.
function Runner._runCheckDerivedCache()
  local DerivedCacheAudit = require("romdump.src.DerivedCacheAudit")
  local ProductionSession = require("romdump.src.build.ProductionSession")
  local RomArchive = require("romdump.src.source.RomArchive")
  local targets = readyVersions()
  if #targets == 0 then
    print("check-derived-cache: no registered source")
    return love.event.quit(1)
  end
  local producer, receipt = invocationProducer()
  local allOk = true
  for _, version in ipairs(targets) do
    local binding, bindingError = RomArchive.sourceSelection(version)
    local coordinator = ProductionSession.new({
      producer = producer,
      receipt = receipt,
      versionId = version,
      mode = "batch",
      binding = binding,
      bindingError = bindingError,
      readOnly = true,
    })
    ---@type boolean
    local ok = false
    ---@type string?
    local reason = "no usable derived-cache snapshot"
    local deadline = love.timer.getTime() + 120
    while true do
      coordinator:update(love.timer.getTime(), false)
      local identity = coordinator:identity()
      local reader = coordinator:reader()
      if identity ~= nil and reader ~= nil then
        ok, reason = DerivedCacheAudit.isAvailable(reader, coordinator.session, identity, coordinator.plan)
        break
      end
      local status = coordinator.session:status()
      if status ~= nil and status.state == "failed" then
        reason = "native session failed"
        break
      end
      if love.timer.getTime() >= deadline then
        break
      end
      love.timer.sleep(0.001)
    end
    coordinator:close()
    print("derived cache: " .. version .. " -> " .. (ok and "PASS" or "FAIL"))
    if not ok then
      allOk = false
      print("  " .. tostring(reason))
    end
  end
  shutdownProducer()
  love.event.quit(allOk and 0 or 1)
end

-- Build the derived cache for every listed version (or every ready version)
-- and quit with the build status. The pipeline itself lives in CacheBuilder;
-- this wrapper owns only the process exit codes; the machine-readable report
-- is the builder's own, passed through unchanged. The development flag is
-- forwarded explicitly to the build owners: true selects the development
-- cache identity (producer working-tree bytes), false the release identity
-- (the explicit per-game counter). The mode is never inferred from the
-- working directory. A map whose cell could not
-- be selected is recorded as `excluded`; a resolved map
-- rejected with a structured compiler error is recorded as `compileExcluded`,
-- writes no partial artifacts, and makes the build exit nonzero unless the
-- allowCompileExclusions option accepts them. A map whose completion marker
-- already matches the current build is left in place, so an unchanged cache
-- rebuilds only what is stale. The option wins over any CLI state; callers
-- pass the parsed flag through explicitly.
---@param options { versionIds: string[]?, allowCompileExclusions: boolean?, dev: boolean?, developmentRepositoryRoot?: string, noQuit: boolean? }|nil
---@return table<string, unknown>|nil, string|nil
function Runner._runBuild(options)
  options = options or {}
  local dev = options.dev
  if dev == nil then
    dev = Runner.opts ~= nil and Runner.opts.dev == true
  end
  -- The batch builder resolves development sources against this checkout
  -- root; default to the repository root this process runs from. All love
  -- coupling stays in this CLI owner; the builder receives an explicit root.
  local producer, receipt = invocationProducer()
  local CacheBuilder = require("romdump.src.CacheBuilder")
  local report, err = CacheBuilder.buildVersions(options.versionIds or readyVersions(), {
    producer = producer,
    receipt = receipt,
    allowCompileExclusions = options.allowCompileExclusions,
    dev = dev,
  })
  if report then
    if not options.noQuit then
      shutdownProducer()
      love.event.quit(0)
    end
    return report
  end
  if not options.noQuit then
    shutdownProducer()
    love.event.quit(1)
  end
  return nil, err
end

-- Validate one ROM path through the canonical source owner and report its
-- version identity without importing, creating cache state, or starting
-- compiler workers. The hash covers the selected NDS bytes, never a ZIP
-- container or filename.
function Runner._runProbeRom()
  local path = assert(Runner.opts.romPath, "probe requires a ROM path")
  local RomSource = require("romdump.src.source.RomSource")
  local NdsRom = require("romdump.src.source.NdsRom")
  local producer = invocationProducer()
  local source, sourceErr = RomSource.fromPath(path, producer)
  if source == nil then
    print("probe failed: " .. Errors.format(sourceErr))
    shutdownProducer()
    return love.event.quit(1)
  end
  local rom, romErr = NdsRom.open(source)
  if rom == nil then
    source:release()
    print("probe failed: " .. Errors.format(romErr))
    shutdownProducer()
    return love.event.quit(1)
  end
  local versionId = rom:versionInfo().id
  local sha1 = source:sha1()
  rom:release()
  print("version=" .. versionId)
  print("rom_sha1=" .. sha1)
  shutdownProducer()
  return love.event.quit(0)
end

-- Prepare exactly the declared closure through the common session. A targeted
-- scope never starts an unrelated sweep and its success never attests a
-- complete cache; only an explicitly requested complete scope can publish
-- full attestation. Usage faults exit 2, genuine preparation failures exit 1.
function Runner._runPrepareCache()
  local opts = Runner.opts
  local version = assert(opts.version, "prepare requires a version")
  local requirements = assert(opts.requirements, "prepare requires at least one requirement")
  local rebuild = opts.rebuild or {}
  if #rebuild > 0 then
    if opts.dev ~= true then
      print("prepare-cache: --rebuild requires --dev")
      return love.event.quit(Cli.EXIT_USAGE)
    end
    local exhaustive = false
    for _, requirement in ipairs(requirements) do
      if requirement == "complete" then
        exhaustive = true
      end
    end
    for _, job in ipairs(rebuild) do
      local included = exhaustive
      if not included then
        for _, requirement in ipairs(requirements) do
          if requirement == job then
            included = true
            break
          end
        end
      end
      if not included then
        print("prepare-cache: --rebuild '" .. job .. "' is not in --require")
        return love.event.quit(Cli.EXIT_USAGE)
      end
    end
  end
  -- Warm snapshot first: preparation binds a source only when genuine
  -- new work requires it, so absent registration alone never rejects a
  -- matching warm cache here. Cold work reports source-required as a
  -- preparation failure below.
  local producer, receipt = invocationProducer()
  local CacheBuilder = require("romdump.src.CacheBuilder")
  local report, err = CacheBuilder.prepareVersion(version, {
    producer = producer,
    receipt = receipt,
    requirements = requirements,
    rebuild = rebuild,
    allowCompileExclusions = opts.allowCompileExclusions,
    keepGoing = opts.keepGoing == true,
    dev = opts.dev == true,
  })
  if report == nil then
    print("prepare-cache: " .. version .. " failed: " .. Errors.format(err))
    shutdownProducer()
    return love.event.quit(1)
  end
  if report.requestedReady ~= true then
    print(
      string.format(
        "prepare-cache: %s not ready (requestedReady=%s complete=%s planned=%d successful=%d failed=%d cancelled=%d excluded=%d)",
        version,
        tostring(report.requestedReady),
        tostring(report.complete),
        report.counts.planned,
        report.counts.successful,
        report.counts.failed,
        report.counts.cancelled,
        report.counts.excluded
      )
    )
    shutdownProducer()
    return love.event.quit(1)
  end
  for _, requirement in ipairs(requirements) do
    if requirement == "complete" and report.complete ~= true then
      print(
        string.format(
          "prepare-cache: %s ready=%s complete=%s planned=%d successful=%d failed=%d cancelled=%d excluded=%d",
          version,
          tostring(report.requestedReady),
          tostring(report.complete),
          report.counts.planned,
          report.counts.successful,
          report.counts.failed,
          report.counts.cancelled,
          report.counts.excluded
        )
      )
      shutdownProducer()
      return love.event.quit(1)
    end
  end
  -- Success is the persisted snapshot, not the in-memory result: the builder
  -- already flushed this sequence, so a later process can open it.
  print(
    string.format(
      "prepare-cache: %s ready=%s complete=%s snapshot=%d planned=%d successful=%d failed=%d cancelled=%d excluded=%d",
      version,
      tostring(report.requestedReady),
      tostring(report.complete),
      report.sequence or 0,
      report.counts.planned,
      report.counts.successful,
      report.counts.failed,
      report.counts.cancelled,
      report.counts.excluded
    )
  )
  shutdownProducer()
  return love.event.quit(0)
end

function Runner._startImport(path)
  local producer = invocationProducer()
  Runner.importer = RomImporter.new({ producer = producer })
  Runner.importer:startPath(path)
end

-- Print a compact summary of a finished registration for scripted
-- consumers. Registration records only the source binding; derived caches
-- compile from the user-owned ROM on demand afterwards.
local function printImportResult(status)
  local r = status.report or {}
  print("import complete: " .. status.versionId)
  print("  sha1:   " .. tostring(r.sha1))
  if r.kind == "zip" then
    print("  source: zip " .. tostring(r.path) .. " member " .. tostring(r.zipEntry))
  elseif r.path then
    print("  source: " .. tostring(r.path))
  else
    print("  source: ephemeral (not reopenable; reselection will be requested on a later miss)")
  end
end

function Runner._maybeExit()
  local imp = Runner.importer
  if not imp then
    return
  end
  local s = RomImporter.STATES
  if imp.state == s.COMPLETE then
    local status = imp:status()
    printImportResult(status)
    Runner.importer = nil
    if Runner.opts.command == "build-cache" then
      return Runner._finishImport(status)
    end
    shutdownProducer()
    love.event.quit(0)
  elseif imp.state == s.ERROR then
    local status = imp:status()
    print("import failed [" .. tostring(status.errorCode or "ERROR") .. "]: " .. Errors.format(status.error))
    shutdownProducer()
    love.event.quit(1)
  end
end

-- Complete a finished build-cache registration: build the derived cache
-- for the registered version, and use an already-loaded runtime verifier
-- when the host supplies one. The optional lookup keeps this source-only
-- app independent of the game runtime while preserving the completion seam
-- used by integration hosts.
---@param status table<string, unknown>
---@return nil
function Runner._finishImport(status)
  local versionId = status.versionId
  assert(type(versionId) == "string", "import must report versionId")
  local report, err = Runner._runBuild({
    versionIds = { versionId },
    allowCompileExclusions = Runner.opts.allowCompileExclusions,
    dev = Runner.opts.dev,
    noQuit = true,
  })
  if not report then
    print("build-cache: " .. versionId .. " failed: " .. tostring(err))
    shutdownProducer()
    return love.event.quit(1)
  end
  local runtime = package.loaded["game.hgss.src.field.FieldRuntime"]
  if runtime then
    local game = {
      versionId = versionId,
      location = {
        mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F",
        fieldX = 6,
        fieldZ = 6,
      },
      playerData = {},
    }
    local ok, instance = pcall(runtime.new, game)
    if not ok then
      print("build-cache: runtime boot failed: " .. tostring(instance))
      shutdownProducer()
      return love.event.quit(1)
    end
    assert(instance):dispose()
  end
  shutdownProducer()
  return love.event.quit(0)
end

function Runner.update()
  local imp = Runner.importer
  if not imp then
    return
  end
  if imp:isBusy() then
    imp:update()
  end
  Runner._maybeExit()
end

return Runner
