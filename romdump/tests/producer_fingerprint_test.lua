-- ProducerFingerprint reads the frozen launch receipt and nothing else:
-- a missing packed receipt and a contract-digest mismatch against the
-- runtime handshake are structured failures with no fallback identity,
-- and the development receipt comes from the launcher environment.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local ProducerFingerprint = require("romdump.src.ProducerFingerprint")

local T = {}

function T.current_rejects_a_missing_packed_receipt_without_a_fallback_identity()
  Assert.isTrue(
    type(ProducerFingerprint.current) == "function",
    "the producer identity is the frozen launch receipt read at startup"
  )
  Assert.isNil(ProducerFingerprint.compute, "the receipt is read, never computed in Lua")
  Assert.isNil(ProducerFingerprint.checkoutBackend, "no source enumeration backend remains in Lua")
  Assert.isNil(ProducerFingerprint.appBackend, "no source enumeration backend remains in Lua")
  local runtimeInfo = require("portemon.runtime").info()
  local ok, receipt, failure = pcall(ProducerFingerprint.current, false, runtimeInfo)
  if ok then
    Assert.isNil(receipt, "no packed receipt means no receipt identity is invented")
    Assert.isTrue(Errors.is(failure), "the missing receipt is a structured failure: " .. tostring(failure))
  else
    Assert.isTrue(Errors.is(receipt), "the missing receipt raises a structured failure: " .. tostring(receipt))
  end
end

function T.current_rejects_a_contract_mismatch_against_the_runtime_handshake()
  Assert.isTrue(type(ProducerFingerprint.current) == "function", "the producer identity is the frozen launch receipt")
  local runtimeInfo = require("portemon.runtime").info()
  local mismatched = {}
  for key, value in pairs(runtimeInfo) do
    mismatched[key] = value
  end
  mismatched.assetContractSourceDigest = string.rep("0", 64)
  local ok, receipt, failure = pcall(ProducerFingerprint.current, false, mismatched)
  if ok then
    Assert.isNil(receipt, "a mismatched handshake yields no receipt identity")
    Assert.isTrue(Errors.is(failure), "the mismatch is a structured failure: " .. tostring(failure))
  else
    Assert.isTrue(Errors.is(receipt), "the mismatch raises a structured failure: " .. tostring(receipt))
  end
end

function T.current_reads_the_development_receipt_from_the_launcher_environment()
  local runtimeInfo = require("portemon.runtime").info()
  local receipt, failure = ProducerFingerprint.current(true, runtimeInfo)
  if receipt ~= nil then
    Assert.isTrue(
      receipt.luaDigest:match("^d[0-9a-f]+$") ~= nil and #receipt.luaDigest == 65,
      "the development receipt carries the launcher Lua digest"
    )
    Assert.equal(
      receipt.assetContractSourceDigest,
      runtimeInfo.assetContractSourceDigest,
      "the development receipt matches the runtime handshake"
    )
  else
    Assert.isTrue(Errors.is(failure), "a missing development receipt is a structured failure")
    Assert.isNil(os.getenv("PORTEMON_PRODUCER_DIGEST"), "the failure names the absent launcher environment")
  end
end

return { tests = T }
