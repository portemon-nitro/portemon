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

-- A data folder of its own on the host, removed afterwards.
---@param fn fun(root: string, sh: fun(command: string): string)
local function withHostFolder(fn)
  local function sh(command)
    local pipe = assert(io.popen(command))
    local output = pipe:read("*a"):gsub("\n$", "")
    pipe:close()
    return output
  end
  local root = sh("mktemp -d")
  assert(root:match("^/.+"), "mktemp -d produced no path")
  local ok, err = pcall(fn, root, sh)
  sh(("rm -rf -- '%s'"):format(root))
  if not ok then
    error(err, 0)
  end
end

function T.the_mac_save_parent_leads_back_to_the_data_folder_even_after_a_move()
  withHostFolder(function(root, sh)
    local before, after = root .. "/before", root .. "/after it moved"
    DataRoot.linkApplicationSupport(before)
    DataRoot.linkApplicationSupport(before)
    Assert.equal(sh(("readlink '%s/Library/Application Support'"):format(before)), "..")

    assert(os.rename(before, after))
    DataRoot.linkApplicationSupport(after)
    sh(("mkdir '%s/Library/Application Support/portemon'"):format(after))
    Assert.equal(sh(("ls '%s'"):format(after)), "Library\nportemon")
  end)
end

function T.anything_else_in_place_of_the_mac_link_stops_the_start_and_stays()
  for _, make in ipairs({ "mkdir '%s'", "touch '%s'", "ln -s ../.. '%s'", "ln -s . '%s'" }) do
    withHostFolder(function(root, sh)
      local link = root .. "/Library/Application Support"
      sh(("mkdir '%s/Library'"):format(root))
      sh(make:format(link))
      local before = sh(("ls -ld '%s'"):format(link))
      local ok, err = pcall(DataRoot.linkApplicationSupport, root)
      Assert.isFalse(ok)
      Assert.notNil(tostring(err):find("something else is there", 1, true))
      Assert.equal(sh(("ls -ld '%s'"):format(link)), before)
    end)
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
