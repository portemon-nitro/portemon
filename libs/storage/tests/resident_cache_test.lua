-- ResidentCache is a read-only facade over the native store: bytes are
-- visible only after native publication, close revokes new lookups, and
-- already-borrowed bodies stay readable through their holders.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local ResidentCache = require("libs.storage.src.ResidentCache")
local Schema = require("libs.script.src.Schema")

local T = {}
local PATH = "data/generated/resident-cache/bytes.bin"

local function awaitActive(session)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = session:status()
    if status.state == "active" then
      return
    end
    Assert.isTrue(status.state ~= "failed", "snapshot hydration must succeed")
    Assert.isTrue(love.timer.getTime() < deadline, "snapshot hydration must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitReady(session, ticket)
  local deadline = love.timer.getTime() + 15
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "ready", "synthetic emission must finish successfully")
      return
    end
    Assert.isTrue(love.timer.getTime() < deadline, "synthetic emission must settle")
    love.timer.sleep(0.001)
  end
end

local function selectBytes(producer, runtime, bytes)
  return producer:select({
    versionId = "resident-cache-test",
    romSha1 = string.rep("a", 40),
    luaDigest = "d" .. string.rep("1", 64),
    assetContract = {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    },
    families = {
      {
        name = "fixture.bytes",
        operation = "emit.bytes",
        sources = { bytes = bytes },
        parameters = {},
        outputs = { file = { kind = "file", path = PATH } },
        size = "normal",
      },
    },
  }, nil, "interactive")
end

function T.bytes_are_visible_only_after_native_publication()
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local session = selectBytes(producer, runtime, "committed-bytes")
  awaitActive(session)
  local resident = ResidentCache.fromNative(session:store())
  Assert.isNil(resident:resolveAsset(PATH), "unpublished bytes are absent from the resident view")
  local ticket = session:request({
    roots = { { family = "fixture.bytes", selector = {} } },
    jobs = { { family = "fixture.bytes", selector = {}, depends = {} } },
  }, "required")
  awaitReady(session, ticket)
  local data = assert(resident:readData(PATH), "published bytes are readable through the facade")
  Assert.equal(data:getString(), "committed-bytes")
  producer:shutdown()
end

function T.close_revokes_new_lookups_and_keeps_borrowed_bytes_readable()
  local runtime = require("portemon.runtime")
  local producer = runtime.newProducer()
  local session = selectBytes(producer, runtime, "borrowed-bytes")
  awaitActive(session)
  local ticket = session:request({
    roots = { { family = "fixture.bytes", selector = {} } },
    jobs = { { family = "fixture.bytes", selector = {}, depends = {} } },
  }, "required")
  awaitReady(session, ticket)
  local resident = ResidentCache.fromNative(session:store())
  local borrowed = assert(resident:readData(PATH))
  resident:close()
  Assert.isNil(resident:resolveAsset(PATH), "close revokes new lookups")
  Assert.equal(borrowed:getString(), "borrowed-bytes", "already-borrowed bytes stay readable after close")
  producer:shutdown()
  Assert.equal(borrowed:getString(), "borrowed-bytes", "borrowed bytes survive producer shutdown")
end

return { tests = T }
