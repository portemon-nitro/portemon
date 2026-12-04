-- Immutable installed source identity; release packaging stamps a staging copy.

local runtimeInputDigest = assert(os.getenv("PORTEMON_RUNTIME_INPUT_DIGEST"))
local assetContractSourceDigest = assert(os.getenv("PORTEMON_ASSET_CONTRACT_DIGEST"))

return {
  version = "dev",
  runtimeProtocol = 1,
  runtimeInputDigest = runtimeInputDigest,
  assetContractSourceDigest = assetContractSourceDigest,
}
