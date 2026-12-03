-- Build-time JIT evidence probe for the macOS shell. This file is never part
-- of the product archive; scripts/build_macos.sh packages it into throwaway
-- probe copies of the freshly built bundle to prove the native per-state
-- JIT policy in the main state and in one real worker thread.
local CHANNEL = "portemon_macos_jit_probe"
local mode = (os.getenv("PORTEMON_MACOS_JIT") == "0") and "off" or "on"
local expected_on = (mode == "on")

local DEFINITION = [==[
local function exercise(expected)
  local status = jit.status()
  assert(status == expected, "jit.status mismatch: expected " .. tostring(expected) .. ", saw " .. tostring(status))
  local ffi = require("ffi")
  local buffer = ffi.new("uint8_t[4]")
  buffer[0], buffer[1], buffer[2], buffer[3] = 1, 2, 3, 4
  assert(buffer[0] + buffer[1] + buffer[2] + buffer[3] == 10, "ffi round-trip failed")
  local function hot(limit)
    local total = 0
    for i = 1, limit do total = total + (i % 7) end
    return total
  end
  if expected then
    jit.flush()
    jit.opt.start("hotloop=1")
  end
  local result = 0
  for _ = 1, 200 do result = hot(500) end
  assert(result == 1497, "hot loop result mismatch: " .. tostring(result))
  local util = require("jit.util")
  local traces = 0
  for id = 1, 256 do
    local ok, info = pcall(util.traceinfo, id)
    if ok and info ~= nil then traces = traces + 1 end
  end
  if expected then
    assert(traces >= 1, "expected at least one compiled trace on capable silicon")
  else
    assert(traces == 0, "interpreter mode must not compile traces")
  end
  return string.format("result=%d traces=%d", result, traces)
end
]==]

local exercise = assert(loadstring(DEFINITION .. "\nreturn exercise"))()

function love.load()
  assert(jit.arch == "arm64", "probe requires Apple Silicon, saw " .. tostring(jit.arch))
  local main_detail = exercise(expected_on)
  local channel = love.thread.getChannel(CHANNEL)
  channel:clear()
  local worker = love.thread.newThread(
    DEFINITION
      .. "\nlocal channel = love.thread.getChannel('"
      .. CHANNEL
      .. "')"
      .. "\nchannel:push(exercise("
      .. tostring(expected_on)
      .. "))"
  )
  worker:start()
  local deadline = love.timer.getTime() + 60
  while worker:isRunning() and love.timer.getTime() < deadline do
    love.timer.sleep(0.05)
  end
  assert(not worker:isRunning(), "worker thread timed out")
  local failure = worker:getError()
  assert(failure == nil, "worker thread failed: " .. tostring(failure))
  local worker_detail = channel:pop()
  assert(worker_detail ~= nil, "worker thread produced no JIT evidence")
  local main_result = tostring(main_detail):match("^result=(%d+)")
  local worker_result = tostring(worker_detail):match("^result=(%d+)")
  assert(main_result ~= nil and main_result == worker_result, "main and worker states disagreed")
  print(
    "MACOS_JIT_SMOKE_OK "
      .. string.format("mode=%s arch=%s main=%s worker=%s", mode, jit.arch, main_detail, tostring(worker_detail))
  )
  love.event.quit(0)
end
