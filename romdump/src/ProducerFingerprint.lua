-- The frozen launch/package producer receipt, read once at invocation
-- startup and never computed from sources in Lua. Development reads the
-- digest pair the runtime launcher installs in the environment; packaged
-- execution loads the staged producer stamp (schema 1). Either way the
-- contract digest must match the embedded runtime handshake. There is no
-- counter, empty-digest, or source-enumeration fallback: a missing or
-- mismatched receipt is a structured failure directing the caller to the
-- standard launcher/build.

local Errors = require("libs.errors.src.Errors")

local ProducerFingerprint = {}

---@param development boolean
---@param runtimeInfo PortemonRuntimeInfo
---@return { luaDigest: string, assetContractSourceDigest: string }?
---@return Errors.Error?
function ProducerFingerprint.current(development, runtimeInfo)
  assert(type(runtimeInfo) == "table", "producer receipt requires the runtime handshake")
  local handshake = runtimeInfo.assetContractSourceDigest
  assert(type(handshake) == "string", "runtime handshake requires its contract digest")
  local luaDigest, contractDigest
  if development == true then
    luaDigest = os.getenv("PORTEMON_PRODUCER_DIGEST")
    contractDigest = os.getenv("PORTEMON_ASSET_CONTRACT_DIGEST")
    if luaDigest == nil or contractDigest == nil then
      return nil,
        Errors.new(
          "PRODUCER_RECEIPT_MISSING",
          "producer receipt is missing from the launch environment; launch through the standard runtime launcher",
          {}
        )
    end
  else
    local host = rawget(_G, "love")
    if host == nil or host.filesystem == nil then
      return nil, Errors.new("PRODUCER_RECEIPT_MISSING", "packaged producer receipt requires the love filesystem", {})
    end
    local chunk, loadError = host.filesystem.load("data/manifests/producer_stamp.lua")
    if chunk == nil then
      return nil,
        Errors.new(
          "PRODUCER_RECEIPT_MISSING",
          "packaged producer receipt data/manifests/producer_stamp.lua is missing: " .. tostring(loadError),
          {}
        )
    end
    local ok, stamp = pcall(chunk)
    if not ok or type(stamp) ~= "table" then
      return nil, Errors.new("PRODUCER_RECEIPT_INVALID", "packaged producer receipt did not decode to a record", {})
    end
    if stamp.schema ~= 1 then
      return nil,
        Errors.new("PRODUCER_RECEIPT_INVALID", "packaged producer receipt schema must be 1", {
          schema = tostring(stamp.schema),
        })
    end
    luaDigest, contractDigest = stamp.luaDigest, stamp.assetContractSourceDigest
  end
  if
    type(luaDigest) ~= "string"
    or not luaDigest:match("^d[0-9a-f]+$")
    or #luaDigest ~= 65
    or type(contractDigest) ~= "string"
    or not contractDigest:match("^[0-9a-f]+$")
    or #contractDigest ~= 64
  then
    return nil, Errors.new("PRODUCER_RECEIPT_INVALID", "producer receipt digests are malformed", {})
  end
  if contractDigest ~= handshake then
    return nil,
      Errors.new(
        "PRODUCER_RECEIPT_MISMATCH",
        "producer receipt contract digest does not match the embedded runtime handshake",
        {}
      )
  end
  return { luaDigest = luaDigest, assetContractSourceDigest = contractDigest }
end

return ProducerFingerprint
