-- Import and loading presentation stays operable while the native layout
-- reflows: actions keep a finger-sized host target, receipt and status never
-- overlap, an unpainted receipt is never acknowledged, and a press aimed at
-- the previous plan finds no target after the plan is gone.

local Assert = require("tests.support.Assert")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local LauncherLayout = require("app.src.launcher.LauncherLayout")

local T = {}

local function fonts()
  local body = { height = 12, widthPerCharacter = 6 }
  function body:getHeight()
    return self.height
  end
  function body:getWidth(text)
    return #tostring(text) * self.widthPerCharacter
  end
  function body:getWrap(text, _)
    return #tostring(text) * self.widthPerCharacter, { tostring(text) }
  end
  local prompt = { height = 10, widthPerCharacter = 5 }
  function prompt:getHeight()
    return self.height
  end
  function prompt:getWidth(text)
    return #tostring(text) * self.widthPerCharacter
  end
  function prompt:getWrap(text, _)
    return #tostring(text) * self.widthPerCharacter, { tostring(text) }
  end
  return { body = body, prompt = prompt }
end

local function assertInside(inner, outer, what)
  Assert.isTrue(inner.width > 0 and inner.height > 0, what .. " has positive area")
  Assert.isTrue(inner.x >= outer.x and inner.y >= outer.y, what .. " starts inside the usable viewport")
  Assert.isTrue(
    inner.x + inner.width <= outer.x + outer.width + 1e-7 and inner.y + inner.height <= outer.y + outer.height + 1e-7,
    what .. " ends inside the usable viewport"
  )
end

local function assertDisjoint(first, second, firstWhat, secondWhat)
  Assert.isTrue(
    first.y + first.height <= second.y
      or second.y + second.height <= first.y
      or first.x + first.width <= second.x
      or second.x + second.width <= first.x,
    firstWhat .. " stays clear of " .. secondWhat
  )
end

function T.import_actions_stay_reachable_through_reflow()
  local portrait = { x = 0, y = 0, width = 360, height = 800 }
  local ratio = 3
  local surface = LauncherLayout.surface(portrait, ratio)
  local plan = LauncherLayout.loading(surface.logicalViewport.width, surface.logicalViewport.height, {
    receipt = "SoulSilver.nds",
    gameLabel = "SoulSilver",
    canCancel = true,
    fonts = fonts(),
  })
  local cancel = assert(plan.cancelRect, "the running import keeps an escape action")
  local cancelHost = LayoutGeometry.logicalRectToHost(surface.placement, cancel)
  Assert.isTrue(cancelHost.height >= 46, "the escape action keeps a finger-sized host target")
  assertInside(cancel, plan.viewport, "import escape")
  local receipt = assert(plan.receiptRect, "the running import shows its receipt")
  local status = assert(plan.statusRect, "the running import shows its status")
  assertInside(receipt, plan.viewport, "import receipt")
  assertInside(status, plan.viewport, "import status")
  assertDisjoint(receipt, status, "import receipt", "import status")
  assertDisjoint(status, cancel, "import status", "import escape")
  Assert.notNil(plan.progressTrackRect, "the running import shows its progress")
  Assert.notNil(plan.indicatorRect, "the running import shows its activity")

  local longLabel = string.rep("Very Long Game Title ", 12)
  local longError = string.rep("The import failed because the file could not be read. ", 8)
  local strained = LauncherLayout.loading(surface.logicalViewport.width, surface.logicalViewport.height, {
    receipt = longLabel,
    gameLabel = longLabel,
    error = longError,
    canCancel = true,
    fonts = fonts(),
  })
  Assert.notNil(strained.errorRect, "a long failure keeps its explanation")
  assertInside(strained.errorRect, strained.viewport, "import explanation")
  assertDisjoint(strained.errorRect, strained.cancelRect, "import explanation", "import escape")

  local shortLandscape = { x = 8, y = 4, width = 464, height = 232 }
  local shortSurface = LauncherLayout.surface(shortLandscape, ratio)
  local short = LauncherLayout.loading(shortSurface.logicalViewport.width, shortSurface.logicalViewport.height, {
    receipt = "SoulSilver.nds",
    gameLabel = "SoulSilver",
    canCancel = true,
    fonts = fonts(),
  })
  if short.receiptRect == nil then
    Assert.isNil(short.statusRect, "an unpainted receipt is never acknowledged")
  else
    assertDisjoint(short.receiptRect, short.statusRect, "import receipt", "import status")
  end
  if short.cancelRect ~= nil then
    assertInside(short.cancelRect, short.viewport, "import escape")
  end

  local beforeX = cancel.x + cancel.width / 2
  local beforeY = cancel.y + cancel.height / 2
  Assert.equal(
    LauncherLayout.hitTestLoading(plan, beforeX, beforeY),
    "cancel",
    "the escape action answers before the reflow"
  )
  local tiny = LauncherLayout.loading(160, 120, {
    receipt = "SoulSilver.nds",
    gameLabel = "SoulSilver",
    canCancel = true,
    fonts = fonts(),
  })
  Assert.isNil(tiny.receiptRect, "a tiny region never acknowledges an unpainted receipt")
  Assert.isNil(
    LauncherLayout.hitTestLoading(tiny, beforeX, beforeY),
    "a press aimed at the previous plan finds no target after the reflow"
  )
end

return { tests = T }
