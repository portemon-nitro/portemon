-- Checked-in source identity is immutable and contains no update channel.

local Assert = require("tests.support.Assert")

local T = {}

function T.source_build_identity_includes_native_runtime_receipt()
  local BuildInfo = require("app.src.BuildInfo")
  Assert.keySet(
    BuildInfo,
    "assetContractSourceDigest,runtimeInputDigest,runtimeProtocol,version"
  )
  Assert.equal(BuildInfo.version, "dev")
  Assert.equal(BuildInfo.runtimeProtocol, 1)
  Assert.isTrue(type(BuildInfo.runtimeInputDigest) == "string")
  Assert.equal(#BuildInfo.runtimeInputDigest, 64)
  Assert.isTrue(BuildInfo.runtimeInputDigest:match("^[0-9a-f]+$") ~= nil)
  Assert.isTrue(type(BuildInfo.assetContractSourceDigest) == "string")
  Assert.equal(#BuildInfo.assetContractSourceDigest, 64)
  Assert.isTrue(BuildInfo.assetContractSourceDigest:match("^[0-9a-f]+$") ~= nil)
end

return { tests = T }
