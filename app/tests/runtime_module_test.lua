-- The embedded runtime keeps one identity in the main and worker Lua states.

local Assert = require("tests.support.Assert")

local T = {}

local WORKER = [[
local channel = ...
local ok, runtime = pcall(require, "portemon.runtime")
if not ok then
  channel:push("error")
  channel:push(tostring(runtime))
  return
end
local info = runtime.info()
channel:push("ok")
channel:push(info.protocol)
channel:push(info.inputDigest)
channel:push(info.assetContractSourceDigest)
channel:push(info.loveCommit)
channel:push(info.target)
]]

local function readInfo(runtime)
  local buildInfo = require("app.src.BuildInfo")
  local info = runtime.info()
  Assert.keySet(info, "assetContractSourceDigest,inputDigest,loveCommit,protocol,target")
  Assert.equal(info.protocol, 1)
  Assert.equal(info.inputDigest, buildInfo.runtimeInputDigest)
  Assert.equal(info.assetContractSourceDigest, buildInfo.assetContractSourceDigest)
  Assert.equal(info.loveCommit, "6eb8d546736d5915a8b5af30b2cf33456dfdcb1a")
  Assert.isTrue(type(info.inputDigest) == "string" and #info.inputDigest == 64)
  Assert.isTrue(info.inputDigest:match("^[0-9a-f]+$") ~= nil)
  Assert.isTrue(type(info.assetContractSourceDigest) == "string" and #info.assetContractSourceDigest == 64)
  Assert.isTrue(info.assetContractSourceDigest:match("^[0-9a-f]+$") ~= nil)
  local targets = {
    ["linux-x86_64"] = true,
    ["windows-x86_64"] = true,
    ["macos-universal"] = true,
    ["ios-arm64"] = true,
    ["ios-simulator-arm64"] = true,
    ["ios-simulator-x86_64"] = true,
    ["android-armeabi-v7a"] = true,
    ["android-arm64-v8a"] = true,
    ["android-x86_64"] = true,
  }
  Assert.isTrue(targets[info.target] == true)
  return info
end

function T.runtime_identity_is_available_in_main_and_worker_states()
  local moduleOk, runtime = pcall(require, "portemon.runtime")
  Assert.isTrue(moduleOk, "the project LÖVE host must provide portemon.runtime: " .. tostring(runtime))
  local mainInfo = readInfo(runtime)

  local reply = love.thread.newChannel()
  local worker = love.thread.newThread(WORKER)
  worker:start(reply)
  local deadline = love.timer.getTime() + 10
  while worker:isRunning() and love.timer.getTime() < deadline do
    love.timer.sleep(0.01)
  end
  Assert.isFalse(worker:isRunning(), "the worker must finish its runtime identity query")
  worker:wait()

  local result = reply:pop()
  if result ~= "ok" then
    error("the worker must load the embedded runtime: " .. tostring(reply:pop()), 0)
  end
  Assert.equal(reply:pop(), mainInfo.protocol)
  Assert.equal(reply:pop(), mainInfo.inputDigest)
  Assert.equal(reply:pop(), mainInfo.assetContractSourceDigest)
  Assert.equal(reply:pop(), mainInfo.loveCommit)
  Assert.equal(reply:pop(), mainInfo.target)
end

return { tests = T }
