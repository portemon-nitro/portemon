-- The care host routes ordered pointer events into the hatch scene only after
-- the presentation lease is ready.

local Assert = require("tests.support.Assert")
local PokemonCareScriptHost = require("game.hgss.src.field.PokemonCareScriptHost")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local EggHatchRenderer = require("libs.hgss.src.ui.EggHatchRenderer")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = { tests = {} }

local function audio()
  return {
    play = function() end,
    playMusic = function() end,
    playFanfare = function() end,
    playCry = function() end,
    isCryFinished = function()
      return true
    end,
    isFanfarePlaying = function()
      return false
    end,
  }
end

function T.tests.ready_hatch_routes_answer_pointer_and_pending_hatch_discards_it()
  local renderer = setmetatable({
    _manifest = {
      window = { x = 8, y = 128, width = 240, height = 56 },
      messages = { yes = { align = "center" }, no = { align = "right" } },
    },
    _pointerCapture = nil,
    updateFixed = function() end,
    emitParticles = function() end,
  }, EggHatchRenderer)
  local prepares = 0
  local lease = {
    prepare = function()
      prepares = prepares + 1
      if prepares == 1 then
        return { kind = "pending" }
      end
      return { kind = "ready", assets = {}, presentation = { renderer = renderer, name = "PICHU" } }
    end,
    presentation = function()
      return { renderer = renderer, name = "PICHU" }
    end,
    release = function() end,
  }
  local drains = 0
  local host = PokemonCareScriptHost.new({
    runtime = {
      audio = audio(),
      input = {
        takePointerEvents = function()
          drains = drains + 1
          return {}
        end,
      },
      acquirePokemonCarePresentation = function()
        return lease
      end,
    },
  })
  local handle = host:open({
    kind = "hatch",
    variant = "egg",
    species = 172,
    form = 0,
    nickname = "PICHU",
  })
  local pointerTap = {
    { type = "pointer_down", pointerId = "touch:1", x = 134, y = 148 },
    { type = "pointer_up", pointerId = "touch:1", x = 134, y = 148 },
  }
  host:step(handle, { uiEvents = pointerTap })
  Assert.equal(drains, 1, "pending preparation drains the field pointer tail")

  for _ = 1, 2000 do
    host:step(handle, {})
    local status = assert(host:snapshot())
    if status.question then
      break
    end
  end
  Assert.isTrue(assert(host:snapshot()).question, "the ready scene reaches its nickname question")
  host:step(handle, { uiEvents = {
    { type = "pointer_down", pointerId = "abandoned", x = 134, y = 148 },
  } })
  host:cancelPointerCapture()
  host:step(handle, { uiEvents = {
    { type = "pointer_up", pointerId = "abandoned", x = 134, y = 148 },
  } })
  Assert.isTrue(assert(host:snapshot()).question, "focus cancellation discards the abandoned answer gesture")
  host:step(handle, { uiEvents = pointerTap })
  Assert.equal(host:snapshot().phase, "fade_out", "the mapped Yes enters the hatch answer transition")

  for _ = 1, 20 do
    host:step(handle, {})
    if host:result(handle) ~= nil then
      break
    end
  end
  Assert.isTrue(assert(host:result(handle)).wantToName, "the host publishes the pointer Yes result")
  host:close(handle)

  local noHandle = host:open({ kind = "hatch", variant = "egg", species = 172, form = 0, nickname = "PICHU" })
  for _ = 1, 2000 do
    host:step(noHandle, {})
    if assert(host:snapshot()).question then
      break
    end
  end
  host:step(noHandle, {
    uiEvents = {
      { type = "pointer_down", pointerId = "touch:no", x = 218, y = 164 },
      { type = "pointer_up", pointerId = "touch:no", x = 218, y = 164 },
    },
  })
  for _ = 1, 20 do
    host:step(noHandle, {})
    if host:result(noHandle) ~= nil then
      break
    end
  end
  Assert.isFalse(assert(host:result(noHandle)).wantToName, "the painted No answer reaches the no-nickname result")
  host:close(noHandle)
end

function T.tests.field_focus_loss_cancels_live_care_pointer_before_a_fresh_tap()
  local renderer = setmetatable({
    _manifest = {
      window = { x = 8, y = 128, width = 240, height = 56 },
      messages = { yes = { align = "center" }, no = { align = "right" } },
    },
    _pointerCapture = nil,
    updateFixed = function() end,
    emitParticles = function() end,
  }, EggHatchRenderer)
  local lease = {
    prepare = function()
      return { kind = "ready", assets = {}, presentation = { renderer = renderer, name = "PICHU" } }
    end,
    presentation = function()
      return { renderer = renderer, name = "PICHU" }
    end,
    release = function() end,
  }
  local input = FieldInput.new()
  local host = PokemonCareScriptHost.new({
    runtime = {
      audio = audio(),
      input = input,
      acquirePokemonCarePresentation = function()
        return lease
      end,
    },
  })
  local handle = host:open({
    kind = "hatch",
    variant = "egg",
    species = 172,
    form = 0,
    nickname = "PICHU",
  })
  for _ = 1, 2000 do
    host:step(handle, {})
    if assert(host:snapshot()).question then
      break
    end
  end
  Assert.isTrue(assert(host:snapshot()).question, "the care child reaches its live nickname choice")
  local state = setmetatable({
    runtime = {
      input = input,
      pokemonCareHost = host,
      monNaming = {
        isActive = function()
          return false
        end,
      },
    },
    _menuPresses = {},
    _shortcutTabPresses = {},
    _suppressedHudPointers = {},
    _stalePointerTails = {},
  }, FieldState)

  input:beginUi(0)
  input:pointerDown("touch:A", 134, 148)
  host:step(handle, {})
  Assert.isTrue(renderer._pointerCapture ~= nil, "the first finger reaches the live hatch renderer")
  state:focus(false)
  state:focus(true)
  input:pointerUp("touch:A", 134, 148)
  host:step(handle, {})
  input:pointerDown("touch:B", 134, 148)
  input:pointerUp("touch:B", 134, 148)
  host:step(handle, {})
  Assert.equal(host:snapshot().phase, "fade_out", "a fresh answer tap works after field focus loss")
  host:close(handle)
end

function T.tests.resize_and_topology_reflow_discard_care_pointer_batches_only()
  local renderer = setmetatable({
    _manifest = {
      window = { x = 8, y = 128, width = 240, height = 56 },
      messages = { yes = { align = "center" }, no = { align = "right" } },
    },
    _pointerCapture = nil,
    updateFixed = function() end,
    emitParticles = function() end,
  }, EggHatchRenderer)
  local lease = {
    prepare = function()
      return { kind = "ready", assets = {}, presentation = { renderer = renderer, name = "PICHU" } }
    end,
    presentation = function()
      return { renderer = renderer, name = "PICHU" }
    end,
    release = function() end,
  }
  local input = FieldInput.new()
  local host = PokemonCareScriptHost.new({
    runtime = {
      audio = audio(),
      input = input,
      acquirePokemonCarePresentation = function()
        return lease
      end,
    },
  })
  local handle = host:open({
    kind = "hatch",
    variant = "egg",
    species = 172,
    form = 0,
    nickname = "PICHU",
  })
  for _ = 1, 2000 do
    host:step(handle, {})
    if assert(host:snapshot()).question then
      break
    end
  end
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 640, height = 480 },
    touch = true,
    role = "world",
  })
  local state = setmetatable({
    runtime = {
      input = input,
      pokemonCareHost = host,
      monNaming = {
        isActive = function()
          return false
        end,
      },
      resizePresentation = function() end,
    },
    topologyProvider = function()
      return topology
    end,
    _menuPresses = {},
    _shortcutTabPresses = {},
    _suppressedHudPointers = {},
    _stalePointerTails = {},
  }, FieldState)

  input:beginUi(0)
  input:pressAction("physical:A")
  input:pressCancel("physical:B")
  input:pointerDown("touch:queued", 134, 148)
  input:pointerUp("touch:queued", 134, 148)
  state:resize(640, 480)
  host:step(handle, {})
  Assert.isTrue(assert(host:snapshot()).question, "a queued complete tap is discarded by resize")
  Assert.isTrue(renderer._pointerCapture == nil, "the queued tap never reaches the renderer")
  input:pointerDown("touch:captured", 134, 148)
  host:step(handle, {})
  Assert.isTrue(renderer._pointerCapture ~= nil, "a post-resize finger reaches the hatch renderer")
  local reflowedTopology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 640, height = 480 },
    safeRect = { x = 8, y = 0, width = 632, height = 480 },
    touch = true,
    role = "world",
  })
  state:_publishPresentationGeometry(640, 480, reflowedTopology)
  input:pointerUp("touch:captured", 134, 148)
  host:step(handle, {})
  input:pointerDown("touch:fresh", 134, 148)
  input:pointerUp("touch:fresh", 134, 148)
  host:step(handle, {})
  Assert.equal(host:snapshot().phase, "fade_out", "a fresh tap answers after same-size topology reflow")
  local buttons = input:snapshot()
  Assert.isTrue(buttons.actionDown, "pointer invalidation preserves physical A")
  Assert.isTrue(buttons.cancelDown, "pointer invalidation preserves physical B")
  host:close(handle)
end

return T
