-- Production app/game composition for the derived-asset lifecycle. The game
-- receives only semantic operations, while App owns producer progress and
-- teardown ordering.

local SourceTick = require("libs.hgss.src.field.SourceTick")
local Assert = require("tests.support.Assert")
local App = require("app.src.App")
local CacheFs = require("libs.storage.src.CacheFs")
local ResidentCache = require("libs.storage.src.ResidentCache")
local HgssGame = require("game.hgss.src.HgssGame")
local MainMenuComposition = require("app.src.mainmenu.MainMenuComposition")
local RomImporter = require("romdump.src.source.RomImporter")
local ProducerFingerprint = require("romdump.src.ProducerFingerprint")
local StartupTitleState = require("app.src.launcher.StartupTitleState")
local FakeStartupTitleState = require("tests.support.FakeStartupTitleState")

local T = {
  metadata = {
    tags = { "app", "game", "provisioning", "lifecycle" },
  },
  tests = {},
}

local function withApp(fn)
  local originalState = App.state
  local originalImporter = App.importer
  local originalProvisioner = App.provisioner
  local originalService = App.service
  local originalOpts = App.opts
  local originalNew = HgssGame.new
  local originalMenuNew = MainMenuComposition.new
  local originalTitleNew = StartupTitleState.new
  local originalReady = RomImporter.isReady
  local RomArchive = require("romdump.src.source.RomArchive")
  local originalRecoverable = RomArchive.recoverablePath
  local originalDimensions = love.graphics.getDimensions
  local originalQuit = love.event.quit
  local originalAppBackend = ProducerFingerprint.appBackend

  -- First play is an installed fact of the selected epoch: ordinary
  -- selections model an epoch whose closure is already captured, so no
  -- extra near preparation runs and no cache file is touched.
  local result = { events = {}, launches = {}, firstPlayReady = true }
  App.state = nil
  App.importer = nil
  App.provisioner = nil
  App.service = nil
  App.opts = { dev = false }
  App.drawableWidth, App.drawableHeight = 800, 600
  RomImporter.isReady = function(versionId)
    return versionId == "heartgold"
  end
  -- App selects through the managed-archive presence, not the readiness
  -- seam: synthetic managed source at the archive boundary.
  RomArchive.recoverablePath = function(sha1)
    local info = require("romdump.src.source.GameVersion").info("heartgold")
    if info ~= nil and sha1 == info.sha1 then
      return "managed/synthetic-heartgold.zip"
    end
    return nil
  end
  love.graphics.getDimensions = function()
    return 800, 600
  end
  love.event.quit = function() end
  ProducerFingerprint.appBackend = function()
    return {
      list = function()
        return {}
      end,
      read = function()
        error("the acceptance fixture has no producer files")
      end,
      getInfo = function(path)
        if path == "romdump/src" then
          return { type = "directory" }
        end
        return nil
      end,
    }
  end
  HgssGame.new = function(options)
    result.launches[#result.launches + 1] = options
    return {
      update = function()
        result.events[#result.events + 1] = "game:update"
      end,
      dispose = function()
        result.events[#result.events + 1] = "game:dispose"
      end,
    }
  end
  MainMenuComposition.new = function(options)
    result.menuOptions = options
    return { dispose = function() end }
  end
  StartupTitleState.new = FakeStartupTitleState.new
  -- The boot wait adopts its selected pair through the themed presentation
  -- before it transfers: model an instantly drawable pair so the warm
  -- handoff exercises the real request/adopt/transfer path instead of
  -- stalling on generated art this acceptance fixture never builds.
  local HgssLoadingPresentation = require("libs.hgss.src.ui.HgssLoadingPresentation")
  local originalLoadingNew = HgssLoadingPresentation.new
  HgssLoadingPresentation.new = function(_)
    local presentation = {}
    function presentation:update() end
    function presentation:resize() end
    function presentation:draw() end
    function presentation:dispose() end
    function presentation:adoptGeneratedAssets()
      return true
    end
    return presentation
  end

  local ok, err = pcall(fn, result)

  HgssLoadingPresentation.new = originalLoadingNew
  App.state = originalState
  App.importer = originalImporter
  App.provisioner = originalProvisioner
  App.service = originalService
  App.opts = originalOpts
  HgssGame.new = originalNew
  MainMenuComposition.new = originalMenuNew
  StartupTitleState.new = originalTitleNew
  RomImporter.isReady = originalReady
  RomArchive.recoverablePath = originalRecoverable
  love.graphics.getDimensions = originalDimensions
  love.event.quit = originalQuit
  ProducerFingerprint.appBackend = originalAppBackend
  if not ok then
    error(err, 0)
  end
end

T.tests["the selected game receives only the semantic provisioning host"] = function()
  withApp(function(result)
    local epoch = 0
    local service = {}
    function service:select(_)
      epoch = epoch + 1
      return epoch
    end
    function service:request(_, _) end
    function service:observe(_, _)
      return true, nil
    end
    function service:offerSource(_, _, _)
      return true
    end
    function service:requestBootSource(_)
      return true
    end
    function service:bootSourceStatus(_)
      return "ready", nil
    end
    function service:enableSweep(_)
      result.warmups = (result.warmups or 0) + 1
    end
    function service:setExecutionPolicy(epoch, loading)
      result.executionPolicies = result.executionPolicies or {}
      result.executionPolicies[#result.executionPolicies + 1] = { epoch = epoch, loading = loading }
    end
    function service:update() end
    function service:retire(_) end
    function service:getCacheFs(_)
      -- The selected epoch's generated view: an installed resident reader, so
      -- App composes the session CPU owners over the same reader shape it uses
      -- in production. This fixture stages no generated bytes.
      local store = ResidentCache.new("heartgold", "base:derived-provisioning-fixture")
      return CacheFs.fromStore(store)
    end
    function service:cacheIdentity(_)
      -- The identity those bytes were produced under: App validates the
      -- ordered package selection against it before any consumer exists.
      return {
        schema = "derived-cache",
        versionId = "heartgold",
        romSha1 = string.rep("0", 40),
        mode = "release",
        producerId = "derived-provisioning-fixture",
        assetRevision = 19,
        scriptApi = 1,
        generationId = "derived-provisioning-fixture",
      }
    end
    function service:firstPlayReady(_)
      return result.firstPlayReady == true
    end
    function service:recordFirstPlay(_) end
    App.service = service
    App._bootMainMenu({ "heartgold" })
    App.update(SourceTick.DT)
    App.update(SourceTick.DT)
    Assert.equal(#result.launches, 0, "selection installs the product menu before launching retail")
    local menuOptions = assert(result.menuOptions)
    menuOptions.onResult({ kind = "new_game" })
    local launch = assert(result.launches[1])
    local host = assert(launch.derivedAssets, "the running game must receive a derived-asset host")
    Assert.keySet(
      host,
      "ensureCell,ensureField,ensureLogicalField,getCacheFs,milestoneStatus,requestAlphInscription,requestAlphPuzzle,requestAudioBank,requestBattleBall,requestBattleEffect,requestBattleEvolution,requestBattlePresentation,requestBattleScene,requestBattleTrainerPicture,requestBerryPots,requestBugContestSwap,requestCell,requestEasyChat,requestEnding,requestField,requestIconPage,requestLogicalField,requestMilestone,requestMonPortraitPage,requestOpeningScene,requestPokedex,requestPokewalker,requestSafariAreaCustomizer,requestSafariDecoration,requestSafariObjectModels,requestStartupWalker,requestUnownReport,requestVoltorbFlip,status"
    )
    Assert.equal(type(host.requestField), "function")
    Assert.equal(type(host.ensureField), "function")
    Assert.equal(type(host.requestLogicalField), "function")
    Assert.equal(type(host.ensureLogicalField), "function")
    Assert.equal(type(host.requestCell), "function")
    Assert.equal(type(host.requestEnding), "function")
    Assert.equal(type(host.ensureCell), "function")
    Assert.isNil(host.update, "the game must not receive producer lifecycle control")
    Assert.isNil(host.dispose, "the game must not receive producer disposal control")
    Assert.isNil(host.startBackgroundWarmup, "the game must not receive warmup lifecycle control")
    Assert.isNil(host.enableSweep, "the game must not receive session authorization control")
    Assert.equal(result.warmups or 0, 1, "menu installation authorizes background completion once after handoff")
  end)
end

T.tests["process cache progress runs before the running game update"] = function()
  withApp(function(result)
    local order = {}
    App.service = {
      update = function()
        order[#order + 1] = "service:update"
      end,
    }
    App.state = {
      update = function()
        order[#order + 1] = "game:update"
      end,
    }
    App.update(SourceTick.DT)
    Assert.deepEqual(order, { "service:update", "game:update" })
    Assert.deepEqual(result.events, {})
  end)
end

T.tests["game disposal precedes producer disposal"] = function()
  withApp(function()
    local events = {}
    App.state = {
      dispose = function()
        events[#events + 1] = "game:dispose"
      end,
    }
    local provisioner = {
      epoch = 1,
      retired = false,
      host = nil,
      dispose = function()
        events[#events + 1] = "provisioner:dispose"
      end,
    }
    App.provisioner = provisioner
    App.service = {
      shutdown = function()
        events[#events + 1] = "service:shutdown"
      end,
    }
    App.quit()
    Assert.deepEqual(events, { "game:dispose", "provisioner:dispose", "service:shutdown" })
    Assert.isNil(App.state)
    Assert.isNil(App.provisioner)
    Assert.isNil(App.service)
  end)
end

return T
