---@meta

---@class PortemonRuntimeInfo
---@field protocol 1
---@field inputDigest string
---@field assetContractSourceDigest string
---@field loveCommit string
---@field target string

---@class PortemonRuntime
local runtime = {}

---@return PortemonRuntimeInfo info
function runtime.info() end

return runtime
