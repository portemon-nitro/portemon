-- The save directory under RecompLauncher. The folder is only read by LÖVE when
-- it starts, so love.conf either leaves the boot alone or restarts it before a
-- window exists.

local Assert = require("tests.support.Assert")
local DataRoot = require("app.src.DataRoot")

local T = {}

---@param redirect fun(): boolean
---@param argv string[]
---@param fn fun(t: table)
local function withConf(redirect, argv, fn)
  local savedArg, savedConf, savedRun, savedRedirect = arg, love.conf, love.run, DataRoot.redirect
  arg = argv
  DataRoot.redirect = redirect
  local ok, err = pcall(function()
    local t = { window = {}, modules = {} }
    love.conf(t)
    fn(t)
  end)
  arg, love.conf, love.run, DataRoot.redirect = savedArg, savedConf, savedRun, savedRedirect
  if not ok then
    error(err, 0)
  end
end

local function never()
  return false
end

function T.without_the_launcher_variable_nothing_is_moved()
  local savedGetenv = os.getenv
  for _, value in ipairs({ false, "" }) do
    os.getenv = function()
      return value or nil
    end
    local ok, restart = pcall(DataRoot.redirect)
    os.getenv = savedGetenv
    Assert.isTrue(ok)
    Assert.isFalse(restart)
  end
end

function T.a_platform_whose_save_directory_cannot_move_is_left_alone()
  local savedGetenv, savedOs = os.getenv, jit.os
  for _, platform in ipairs({ "OSX", "BSD", "Other" }) do
    local home = savedGetenv("HOME")
    os.getenv = function(name)
      return name == "RECOMPLAUNCHER_DATA" and "/data" or savedGetenv(name)
    end
    jit.os = platform
    local ok, restart = pcall(DataRoot.redirect)
    os.getenv, jit.os = savedGetenv, savedOs
    Assert.isTrue(ok, tostring(restart))
    Assert.isFalse(restart)
    Assert.equal(os.getenv("HOME"), home)
  end
end

function T.a_moved_data_folder_restarts_before_any_window_opens()
  withConf(function()
    return true
  end, {}, function(t)
    Assert.isFalse(t.modules.window)
    Assert.isFalse(t.modules.graphics)
    Assert.equal(love.run()(), "restart")
  end)
end

function T.an_ordinary_boot_keeps_its_window_and_main_loop()
  local run = love.run
  withConf(never, {}, function(t)
    Assert.isNil(t.modules.window)
    Assert.equal(love.run, run)
  end)
end

function T.prepare_opens_no_window()
  withConf(never, { "--prepare" }, function(t)
    Assert.isFalse(t.modules.window)
    Assert.isFalse(t.modules.graphics)
    Assert.isFalse(t.modules.audio)
    Assert.isNil(t.modules.thread, "the importer runs on a thread")
  end)
end

return { tests = T }
