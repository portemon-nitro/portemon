-- Two independently synthesized managed-edition fixtures over the real import
-- host. The public edition identities keep real worker validation meaningful;
-- every ROM byte, banner pixel, archive, sidecar, and save marker is test-owned.

local Assert = require("tests.support.Assert")
local BannerIconFixture = require("tests.support.BannerIconFixture")
local GameVersion = require("romdump.src.source.GameVersion")
local ManagedRomFixture = require("tests.support.ManagedRomFixture")
local NdsBuilder = require("tests.support.NdsBuilder")
local RomArchive = require("romdump.src.source.RomArchive")
local RomSource = require("romdump.src.source.RomSource")

local Fixture = {}

local fixtureProducerInstance

local function fixtureProducer()
  if fixtureProducerInstance == nil then
    fixtureProducerInstance = require("portemon.runtime").newProducer()
  end
  return fixtureProducerInstance
end

local function writeHostFile(path, bytes)
  local file = assert(io.open(path, "wb"))
  file:write(bytes)
  Assert.isTrue(file:close(), "fixture file did not close: " .. path)
end

-- Installs one managed archive (and optional icon sidecar) directly in
-- canonical form, replacing the retired RomArchive.prepare/publish path:
-- the on-disk managed ZIP and PNG sidecar are the same formats the native
-- importer publishes.
---@param edition table
---@param pngBytes string?
function Fixture.installManaged(edition, pngBytes)
  local canonical = RomArchive.path(edition.cart.sha1)
  love.filesystem.createDirectory("roms")
  Assert.isTrue(
    love.filesystem.write(
      canonical,
      require("tests.support.ZipBuilder").build({ { name = "game.nds", data = edition.cart.data } })
    ),
    "managed archive fixture setup failed"
  )
  if pngBytes ~= nil then
    local png = love.data.newByteData(pngBytes)
    Assert.isTrue(RomArchive.publishIcon(edition.cart.sha1, png), "managed icon fixture setup failed")
    png:release()
  end
  return canonical
end

function Fixture.with(fn)
  local savedHeartGold = GameVersion.VERSIONS.heartgold
  local savedSoulSilver = GameVersion.VERSIONS.soulsilver
  local heartGoldBanner = BannerIconFixture.staticBanner()
  local soulSilverBanner = BannerIconFixture.transparentBanner()
  local ok, err = pcall(ManagedRomFixture.with, function(heartGold)
    local sourceInfo = heartGold.cart.info
    local heartGoldInfo = {
      id = "heartgold",
      label = "Synthetic HeartGold",
      displayName = "Synthetic HeartGold",
      sha1 = sourceInfo.sha1,
      gameCode = "IPKE",
      expectedSize = sourceInfo.expectedSize,
      cachePrefix = "heartgold/",
    }
    local heartGoldVersions = {
      info = function(versionId)
        return versionId == heartGoldInfo.id and heartGoldInfo or nil
      end,
      forSha1 = function(value)
        return value == heartGoldInfo.sha1 and heartGoldInfo or nil
      end,
      forGameCode = function(value)
        return value == "IPKE" and heartGoldInfo or nil
      end,
      ORDER = { "heartgold" },
    }
    local heartGoldEdition = {}
    for key, value in pairs(heartGold) do
      heartGoldEdition[key] = value
    end
    heartGoldEdition.cart = {
      data = heartGold.cart.data,
      sha1 = heartGold.cart.sha1,
      info = heartGoldInfo,
      versions = heartGoldVersions,
    }

    local soulSilverSpec = BannerIconFixture.spec("IPGE", soulSilverBanner.block, "SS-BANNER")
    -- The soulsilver ROM must be unique per fixture instance: parallel test
    -- workers share one save directory, so a static payload would map every
    -- worker onto the same canonical archive and trip the unowned assertion.
    -- The banner pixels stay fixed for the icon oracle; only unmapped
    -- payload bytes carry the owner label (the title field is 12 bytes, so
    -- uniqueness must not live there).
    soulSilverSpec.overlays9 = { "OVERLAY0-SOULSILVER-" .. heartGold.label }
    soulSilverSpec.unmapped = { "UNMAPPED-SOULSILVER-" .. heartGold.label }
    local soulSilverData = NdsBuilder.build(soulSilverSpec)
    local soulSilverSha1 = assert(RomSource.fromString(soulSilverData, "managed-fixture.nds", fixtureProducer())):sha1()
    local soulSilverInfo = {
      id = "soulsilver",
      label = "Synthetic SoulSilver",
      displayName = "Synthetic SoulSilver",
      sha1 = soulSilverSha1,
      gameCode = "IPGE",
      expectedSize = #soulSilverData,
      cachePrefix = "soulsilver/",
    }
    local soulSilverVersions = {
      info = function(versionId)
        return versionId == soulSilverInfo.id and soulSilverInfo or nil
      end,
      forSha1 = function(value)
        return value == soulSilverSha1 and soulSilverInfo or nil
      end,
      forGameCode = function(value)
        return value == "IPGE" and soulSilverInfo or nil
      end,
      ORDER = { "soulsilver" },
    }
    local soulSilver = {
      cart = { data = soulSilverData, sha1 = soulSilverSha1, info = soulSilverInfo, versions = soulSilverVersions },
      host = heartGold.host,
      originalPath = heartGold.root .. "/soulsilver.nds",
      archivePath = heartGold.root .. "/soulsilver.zip",
      canonical = RomArchive.path(soulSilverSha1),
      stage = RomArchive.path(soulSilverSha1) .. ".new",
      backup = RomArchive.path(soulSilverSha1) .. ".bak",
      icon = RomArchive.path(soulSilverSha1):gsub("%.zip$", ".png"),
    }
    soulSilver.iconStage = soulSilver.icon .. ".new"
    soulSilver.iconBackup = soulSilver.icon .. ".bak"
    Assert.isNil(love.filesystem.getInfo(soulSilver.canonical), "synthetic SoulSilver archive must be unowned")
    writeHostFile(soulSilver.originalPath, soulSilverData)
    writeHostFile(
      soulSilver.archivePath,
      require("tests.support.ZipBuilder").build({ { name = "game.nds", data = soulSilverData } })
    )

    GameVersion.VERSIONS.heartgold = heartGoldInfo
    GameVersion.VERSIONS.soulsilver = soulSilverInfo
    local catalog = {
      VERSIONS = { heartgold = heartGoldInfo, soulsilver = soulSilverInfo },
      ORDER = { "heartgold", "soulsilver" },
      info = function(versionId)
        if versionId == "heartgold" then
          return heartGoldInfo
        end
        if versionId == "soulsilver" then
          return soulSilverInfo
        end
        return nil
      end,
      forSha1 = function(value)
        if value == heartGoldInfo.sha1 then
          return heartGoldInfo
        end
        if value == soulSilverInfo.sha1 then
          return soulSilverInfo
        end
        return nil
      end,
      forGameCode = function(value)
        if value == "IPKE" then
          return heartGoldInfo
        end
        if value == "IPGE" then
          return soulSilverInfo
        end
        return nil
      end,
    }
    local fixture = {
      host = heartGold.host,
      heartgold = heartGoldEdition,
      soulsilver = soulSilver,
      catalog = catalog,
      heartGoldBanner = heartGoldBanner,
      soulSilverBanner = soulSilverBanner,
    }
    local ok, err = pcall(fn, fixture)
    for _, path in ipairs({
      soulSilver.canonical,
      soulSilver.stage,
      soulSilver.backup,
      soulSilver.icon,
      soulSilver.iconStage,
      soulSilver.iconBackup,
      "heartgold/derived/sentinel.lua",
      "soulsilver/derived/sentinel.lua",
      "saves/heartgold/sentinel.lua",
      "saves/soulsilver/sentinel.lua",
    }) do
      pcall(love.filesystem.remove, path)
    end
    if not ok then
      error(err, 0)
    end
  end, { gameCode = "IPKE", banner = heartGoldBanner.block })
  GameVersion.VERSIONS.heartgold = savedHeartGold
  GameVersion.VERSIONS.soulsilver = savedSoulSilver
  if not ok then
    error(err, 0)
  end
end

return Fixture
