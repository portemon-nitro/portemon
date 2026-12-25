-- Radio presentation through the normal field composition: an unlocked
-- radio card opens inside the shared shell, publishes admitted controls
-- and live broadcast text, tunes through controller and pointer input,
-- updates its display as the broadcast advances, and paints the supplied
-- per-skin radio and shell visuals inside the shared information and
-- controls panes on wide, tall, near-native, and dual layouts.

local Assert = require("tests.support.Assert")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local MenuSurface = require("libs.ui.src.MenuSurface")
local RadioShellFixture = require("tests.support.PokegearRadioShellFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")
local StubLease = require("tests.support.StubLease")

local T = {}

local PIXEL_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- Deterministic solid color per manifest path. Distinct roles and skins
-- receive distinct colors so a wrong skin or missing plane is a measured
-- pixel difference.
---@param path string
---@return number red
---@return number green
---@return number blue
local function colorFor(path)
  local hash = 0
  for index = 1, #path do
    hash = (hash * 131 + path:byte(index)) % 2147483647
  end
  local red = 40 + hash % 180
  local green = 40 + math.floor(hash / 181) % 180
  local blue = 40 + math.floor(hash / 32761) % 180
  return red / 255, green / 255, blue / 255
end

---@param path string
---@return { [1]: number, [2]: number, [3]: number }
local function colorTriple(path)
  local red, green, blue = colorFor(path)
  return { red, green, blue }
end

---@param scope table
---@param width integer
---@param height integer
---@param red number
---@param green number
---@param blue number
---@return love.Image
---@param scope table
---@param width integer
---@param height integer
---@param red number
---@param green number
---@param blue number
---@param punchTransparent boolean? clear the globe window (dial area)
---@return love.Image
local function solidImage(scope, width, height, red, green, blue, punchTransparent)
  local canvas = scope:own(love.graphics.newCanvas(width, height))
  love.graphics.setCanvas(canvas)
  love.graphics.setColor(red, green, blue, 1)
  love.graphics.rectangle("fill", 0, 0, width, height)
  love.graphics.setCanvas()
  local data = scope:own(canvas:newImageData())
  if punchTransparent then
    -- The retail main plane is transparent across the globe interior,
    -- which is where the tuner cursor (behind the main plane) and the
    -- blank second plane show through; mirror that window here.
    for y = 32, 159 do
      for x = 64, 191 do
        data:setPixel(x, y, 0, 0, 0, 0)
      end
    end
  end
  return scope:own(love.graphics.newImage(data))
end

---@param manifest table
---@return table<string, { image: string, width: integer, height: integer }>
local function collectVisuals(manifest)
  local out = {}
  local function walk(node)
    if type(node) ~= "table" then
      return
    end
    if type(node.image) == "string" then
      out[node.image] = { image = node.image, width = node.width, height = node.height }
      return
    end
    for _, child in pairs(node) do
      walk(child)
    end
  end
  walk(manifest)
  return out
end

---@param scope table
---@param manifest table
---@return SharedImagePoolFake pool, table<string, table> images
local function seedPreparedImages(scope, manifest)
  local pool = SharedImagePoolFake.new()
  local images = {}
  for path, visual in pairs(collectVisuals(manifest)) do
    local red, green, blue = colorFor(path)
    -- The second radio plane composites behind the main plane, so a
    -- fully opaque main would hide it entirely (as on the retail
    -- skins whose second screen is blank). Punch a transparent
    -- window in the synthetic main so the painted second plane
    -- stays observable through main-transparent pixels.
    local punch = path:find("radio%-main%-") ~= nil
    local image = solidImage(scope, visual.width, visual.height, red, green, blue, punch)
    pool:seedPhysical(path, PIXEL_SAMPLER, {
      image = image,
      width = visual.width,
      height = visual.height,
      kind = "rgba8",
    })
    images[path] = StubLease.over(image)
  end
  return pool, images
end

---@param root unknown
---@return MenuSurface.Plan[]
local function findMenuPlans(root)
  local found = {}
  local seen = {}
  local function walk(value, depth)
    if type(value) ~= "table" or seen[value] or depth > 12 then
      return
    end
    seen[value] = true
    if MenuSurface.isPlan(value) then
      found[#found + 1] = value
      return
    end
    for _, child in pairs(value) do
      walk(child, depth + 1)
    end
  end
  walk(root, 0)
  return found
end

---@param plan MenuSurface.Plan
---@return { texts: unknown[], images: unknown[], fills: table[], customs: table[], clips: table[] }
local function collectSurfaceOps(plan)
  local collected = { texts = {}, images = {}, fills = {}, customs = {}, clips = {} }
  MenuSurface.draw(plan, {
    fill = function(op)
      collected.fills[#collected.fills + 1] = op
    end,
    image = function(op)
      collected.images[#collected.images + 1] = op
    end,
    text = function(op)
      collected.texts[#collected.texts + 1] = op
    end,
    custom = function(op)
      collected.customs[#collected.customs + 1] = op
    end,
    clip = function(rect, draw)
      collected.clips[#collected.clips + 1] = rect
      draw()
    end,
  })
  return collected
end

---@param value unknown
---@return string
local function textValue(value)
  if type(value) == "string" then
    return value
  end
  if type(value) == "table" then
    local record = value --[[@as table<string, unknown>]]
    if type(record.text) == "string" then
      return record.text
    end
    local ok, text = pcall(FieldMessageText.tokensToText, value)
    if ok and type(text) == "string" then
      return text
    end
  end
  return ""
end

---@param real table
---@return table proxy, string[] recorded
local function recordingTextRenderer(real)
  local recorded = {}
  local proxy = {}
  local function note(values)
    local text = textValue(values[1])
    if text ~= "" then
      recorded[#recorded + 1] = text
    end
  end
  for _, name in ipairs({
    "drawText",
    "drawTextWithPalette",
    "drawTextWithColorVariant",
    "drawLine",
    "drawLineWithPalette",
    "drawLineWithColorVariants",
    "drawFocusIndicator",
  }) do
    local method = real[name]
    if type(method) == "function" then
      proxy[name] = function(_, ...)
        note({ ... })
        return method(real, ...)
      end
    end
  end
  for _, name in ipairs({
    "textWidth",
    "lineWidth",
    "windowBackgroundColor",
    "prepareLineQuads",
    "prepareGlyphRepertoire",
  }) do
    local method = real[name]
    if type(method) == "function" then
      proxy[name] = function(_, ...)
        return method(real, ...)
      end
    end
  end
  proxy.fontDef = real.fontDef
  return proxy, recorded
end

---@param status table
---@param id string
---@return table pane
local function findPane(status, id)
  local plan = assert(status.presentation, "the shell publishes its presentation plan")
  for _, pane in ipairs(assert(plan.panes, "the plan carries its panes")) do
    if pane.id == id then
      return pane
    end
  end
  error("the shell plan must carry the " .. id .. " pane", 0)
end

---@param placement table
---@param sourceX number
---@param sourceY number
---@return number hostX
---@return number hostY
local function toHost(placement, sourceX, sourceY)
  local frame = assert(placement.frame, "the pane placement carries its frame")
  local scale = assert(placement.scale, "the pane placement carries its scale")
  local origin = placement.origin or frame
  return origin.x + sourceX * scale, origin.y + sourceY * scale
end

---@param width number
---@param height number
---@param topology table
---@return table facts
local function displayFacts(width, height, topology)
  return {
    width = width,
    height = height,
    topology = topology,
    pixelRatio = 1,
    signature = "pokegear-radio-graphics:" .. width .. "x" .. height,
  }
end

---@param width number
---@param height number
---@return table facts
local function singleDisplay(width, height)
  return displayFacts(
    width,
    height,
    ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      role = "world",
      touch = true,
    })
  )
end

---@return table facts
local function dualFacts()
  return displayFacts(
    256,
    384,
    ScreenTopology.dualDisplay({
      id = "world",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      role = "world",
      touch = false,
    }, {
      id = "aux",
      rect = { x = 0, y = 192, width = 256, height = 192 },
      role = "auxiliary",
      touch = true,
    })
  )
end

---@param shell table
---@param label string
---@param pool SharedImagePoolFake
---@return table status, MenuSurface.Plan[] plans
local function prepareRadioShell(shell, label, pool)
  for _ = 1, 90 do
    shell:updateFixed({})
    local status = shell:status()
    local plans = findMenuPlans(status)
    if #plans > 0 and pool:stats().outstandingLeases > 0 then
      return status, plans
    end
  end
  error(
    label
      .. ": the radio shell neither acquired its prepared visuals through the shared image owner nor published an admitted surface plan",
    0
  )
end

---@param status table
---@param label string
---@return MenuSurface.Plan
local function admittedRadioPlan(status, label)
  local plans = findMenuPlans(status)
  Assert.isTrue(#plans > 0, label .. " publishes an admitted menu surface")
  local withDrag = nil
  for _, plan in ipairs(plans) do
    for _, target in ipairs(MenuSurface.targets(plan)) do
      if target.touchable == true and target.gesture == "drag" then
        withDrag = plan
      end
    end
  end
  Assert.notNil(withDrag, label .. " admits a draggable tuning control")
  return assert(withDrag, label .. " published its tuning surface")
end

---@param plan MenuSurface.Plan
---@return table target
local function dragTarget(plan)
  for _, target in ipairs(MenuSurface.targets(plan)) do
    if target.touchable == true and target.gesture == "drag" then
      return target
    end
  end
  error("the radio menu surface admits no draggable tuning control", 0)
end

---@param shell table
---@param status table
---@return table child
local function currentChild(status)
  local child = assert(status.child, "the gear shell publishes its active child status")
  return child
end

---@param status table
---@param label string
---@param requireBody boolean? assert at least one emitted broadcast line
local function checkDisplayedBroadcast(status, label, requireBody)
  local child = currentChild(status)
  local program = assert(child.program, label .. " publishes the detached broadcast program")
  Assert.notNil(program.title, label .. " displays a broadcast title")
  Assert.isTrue(type(program.title) == "string" and program.title ~= "", label .. " keeps a readable title")
  Assert.isTrue(type(program.body) == "table", label .. " publishes its detached broadcast body")
  if requireBody == true then
    Assert.isTrue(#program.body > 0, label .. " displays printed broadcast lines")
  end
  return child, program
end

---@param data table
---@param frame table
---@param color { [1]: number, [2]: number, [3]: number }
---@return integer count
local function countColorIn(data, frame, color)
  local found = 0
  local x0 = math.max(0, math.floor(frame.x))
  local y0 = math.max(0, math.floor(frame.y))
  local x1 = math.min(data:getWidth() - 1, math.ceil(frame.x + frame.width) - 1)
  local y1 = math.min(data:getHeight() - 1, math.ceil(frame.y + frame.height) - 1)
  for y = y0, y1 do
    for x = x0, x1 do
      local red, green, blue, alpha = data:getPixel(x, y)
      if
        alpha > 0.01
        and math.abs(red - color[1]) < 0.02
        and math.abs(green - color[2]) < 0.02
        and math.abs(blue - color[3]) < 0.02
      then
        found = found + 1
      end
    end
  end
  return found
end

---@param data table
---@param frame table
---@return integer opaque
local function opaqueCount(data, frame)
  local opaque = 0
  local x0 = math.max(0, math.floor(frame.x))
  local y0 = math.max(0, math.floor(frame.y))
  local x1 = math.min(data:getWidth() - 1, math.ceil(frame.x + frame.width) - 1)
  local y1 = math.min(data:getHeight() - 1, math.ceil(frame.y + frame.height) - 1)
  for y = y0, y1, 2 do
    for x = x0, x1, 2 do
      local _, _, _, alpha = data:getPixel(x, y)
      if alpha > 0.5 then
        opaque = opaque + 1
      end
    end
  end
  return opaque
end

---@param first table
---@param second table
---@return integer differing
local function differingPixels(first, second)
  local count = 0
  local width = math.min(first:getWidth(), second:getWidth())
  local height = math.min(first:getHeight(), second:getHeight())
  for y = 0, height - 1, 2 do
    for x = 0, width - 1, 2 do
      local r1, g1, b1, a1 = first:getPixel(x, y)
      local r2, g2, b2, a2 = second:getPixel(x, y)
      if math.abs(r1 - r2) + math.abs(g1 - g2) + math.abs(b1 - b2) + math.abs(a1 - a2) > 0.02 then
        count = count + 1
      end
    end
  end
  return count
end

---@param scope table
---@param shell table
---@param images table
---@param text table
---@param width integer
---@param height integer
---@return table data
local function drawShell(scope, shell, images, text, width, height)
  local status = shell:status()
  local plan = assert(status.presentation, "the shell publishes its presentation plan")
  local canvas = scope:own(love.graphics.newCanvas(width, height))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  love.graphics.setColor(1, 1, 1, 1)
  assert(type(plan.render) == "function", "the published plan carries its render callback")
  plan.render({ graphics = love.graphics, images = images, textRenderer = text }, status, plan)
  love.graphics.setCanvas()
  return scope:own(canvas:newImageData())
end

function T.production_radio_surface_renders_live_status_on_every_layout(scope)
  local manifest = RadioShellFixture.validatedManifest()
  local pool, images = seedPreparedImages(scope, manifest)
  local layouts = {
    { kind = "wide", facts = singleDisplay(512, 192), width = 512, height = 192 },
    { kind = "tall", facts = singleDisplay(256, 384), width = 256, height = 384 },
    { kind = "nativeLike", facts = singleDisplay(640, 480), width = 640, height = 480 },
    { kind = "dual", facts = dualFacts(), width = 256, height = 384 },
  }
  for _, layout in ipairs(layouts) do
    local box = RadioShellFixture.compose({
      manifest = manifest,
      pool = pool,
      facts = layout.facts,
      skin = 1,
      lastApp = "radio",
      seed = 77,
    })
    local shell = box.bundle.screenFactory({ kind = "browse" })
    local status, plans = prepareRadioShell(shell, layout.kind, pool)
    Assert.isTrue(#plans > 0, layout.kind .. " publishes the radio surface plan")
    Assert.equal(status.tab, "radio", layout.kind .. " opens the remembered radio card")
    if layout.kind == "wide" then
      local untunedText = scope:own(FieldTextRenderer.new({ cacheFs = FieldUiFixture.cacheWithFontAndFrames() }))
      local untunedProxy = recordingTextRenderer(untunedText)
      local untunedFrameInfo = assert(findPane(status, "information").placement.frame, "untuned information is placed")
      local untunedFrameControls = assert(findPane(status, "controls").placement.frame, "untuned controls are placed")
      local untunedDraw = drawShell(scope, shell, images, untunedProxy, layout.width, layout.height)
      Assert.isTrue(opaqueCount(untunedDraw, untunedFrameInfo) > 100, "untuned radio paints its information pane")
      Assert.isTrue(opaqueCount(untunedDraw, untunedFrameControls) > 100, "untuned radio paints its controls pane")
    end

    shell:updateFixed({ { type = "confirm" } })
    for _ = 1, 20 do
      if shell:status().entered then
        break
      end
      shell:updateFixed({})
    end
    Assert.isTrue(shell:status().entered, layout.kind .. " confirm enters the radio card")
    for _ = 1, 8 do
      shell:updateFixed({})
    end
    shell:updateFixed({ { type = "confirm" } })
    local tuned = shell:status()
    local tunedChild, tunedProgram = checkDisplayedBroadcast(tuned, layout.kind)
    Assert.equal(tunedChild.station, 0, layout.kind .. " controller confirm tunes the first station")
    Assert.equal(tunedChild.signal, 2, layout.kind .. " controller confirm tunes clear reception")
    Assert.equal(tunedProgram.show, "radio.music", layout.kind .. " tuning opens the music show")

    for _ = 1, 60 do
      shell:updateFixed({})
    end
    local liveStatus = shell:status()
    local child, program = checkDisplayedBroadcast(liveStatus, layout.kind, true)
    local plan = admittedRadioPlan(liveStatus, layout.kind)
    local operations = collectSurfaceOps(plan)
    local planTexts = {}
    for _, op in ipairs(operations.texts) do
      planTexts[#planTexts + 1] = textValue(op.value)
    end
    Assert.deepEqual(MenuSurface.hitConflicts(plan), {}, layout.kind .. " admits no conflicting press geometry")

    local realText = scope:own(FieldTextRenderer.new({ cacheFs = FieldUiFixture.cacheWithFontAndFrames() }))
    local proxyText, drawnTexts = recordingTextRenderer(realText)
    local infoFrame = assert(findPane(liveStatus, "information").placement.frame, layout.kind .. " frames information")
    local controlsFrame = assert(findPane(liveStatus, "controls").placement.frame, layout.kind .. " frames controls")
    local firstDraw = drawShell(scope, shell, images, proxyText, layout.width, layout.height)
    for _ = 1, 3 do
      shell:updateFixed({ { type = "navigate", direction = "left" } })
    end
    local weakChild = currentChild(shell:status())
    Assert.equal(weakChild.station, 0, layout.kind .. " keyboard fine tuning keeps the station")
    Assert.equal(weakChild.signal, 1, layout.kind .. " keyboard fine tuning reaches the weak ring")
    local weakText = recordingTextRenderer(realText)
    local weakDraw = drawShell(scope, shell, images, weakText, layout.width, layout.height)
    Assert.isTrue(
      differingPixels(firstDraw, weakDraw) > 0,
      layout.kind .. " weak reception updates the painted surface"
    )
    for _ = 1, 3 do
      shell:updateFixed({ { type = "navigate", direction = "right" } })
    end
    Assert.equal(currentChild(shell:status()).signal, 2, layout.kind .. " keyboard fine tuning returns to clear")
    local clearText = recordingTextRenderer(realText)
    local clearDraw = drawShell(scope, shell, images, clearText, layout.width, layout.height)
    Assert.isTrue(
      differingPixels(weakDraw, clearDraw) > 0,
      layout.kind .. " clear reception updates the painted surface"
    )
    local allText = table.concat(planTexts, "\n") .. "\n" .. table.concat(drawnTexts, "\n")
    Assert.isTrue(
      allText:find(assert(program.title, "the tuned show displays its title"), 1, true) ~= nil,
      layout.kind .. " renders the live broadcast title"
    )
    for _, line in ipairs(program.body) do
      Assert.isTrue(allText:find(line, 1, true) ~= nil, layout.kind .. " renders each emitted broadcast line")
    end
    Assert.isTrue(opaqueCount(firstDraw, infoFrame) > 100, layout.kind .. " paints opaque information content")
    Assert.isTrue(opaqueCount(firstDraw, controlsFrame) > 100, layout.kind .. " paints opaque controls content")

    local radioMain = assert(manifest.radio.main[1].image, "the supplied radio main visual resolves")
    local radioSecond = assert(manifest.radio.second[1].image, "the supplied radio second visual resolves")
    local radioUpper = assert(manifest.radio.upper[1].image, "the supplied radio upper visual resolves")
    Assert.isTrue(
      countColorIn(firstDraw, controlsFrame, colorTriple(radioMain)) > 0,
      layout.kind .. " paints the active skin radio main plane"
    )
    Assert.isTrue(
      countColorIn(firstDraw, controlsFrame, colorTriple(radioSecond)) > 0,
      layout.kind .. " paints the active skin radio second plane"
    )
    Assert.isTrue(
      countColorIn(firstDraw, infoFrame, colorTriple(radioUpper)) > 0,
      layout.kind .. " paints the active skin radio upper plane"
    )
    local otherMain = assert(manifest.radio.main[0].image, "the other skin radio visual resolves")
    Assert.equal(
      countColorIn(firstDraw, controlsFrame, colorTriple(otherMain)),
      0,
      layout.kind .. " paints no inactive skin radio plane"
    )

    -- Pointer tuning through the admitted draggable control keeps the
    -- cursor integral and updates the surface; the next controller preset
    -- switches to another live show and repaints the information pane.
    local target = dragTarget(plan)
    local rect = assert(target.hitRect or target.dropRect, layout.kind .. " tuner control carries admitted geometry")
    local controlsPlacement = assert(findPane(liveStatus, "controls").placement, layout.kind .. " places controls")
    local cursorBefore = child.cursor
    -- Only a press within eight pixels of the cursor grabs it, so the
    -- drag starts on the cursor itself.
    local startX = cursorBefore.x
    local startY = cursorBefore.y
    local endX = rect.x + rect.width * 0.22
    local endY = rect.y + rect.height * 0.77
    local hostStartX, hostStartY = toHost(controlsPlacement, startX, startY)
    local hostEndX, hostEndY = toHost(controlsPlacement, endX, endY)
    shell:updateFixed({ { type = "pointer_down", pointerId = "touch:1", x = hostStartX, y = hostStartY } })
    shell:updateFixed({ { type = "pointer_move", pointerId = "touch:1", x = hostEndX, y = hostEndY } })
    shell:updateFixed({ { type = "pointer_up", pointerId = "touch:1", x = hostEndX, y = hostEndY } })
    local afterPointer = shell:status()
    local pointerChild = currentChild(afterPointer)
    local pointerCursor = assert(pointerChild.cursor, layout.kind .. " publishes the tuned cursor")
    Assert.isTrue(
      pointerCursor.x % 1 == 0 and pointerCursor.y % 1 == 0,
      layout.kind .. " keeps the tuned cursor integral"
    )
    Assert.equal(afterPointer.tab, "radio", layout.kind .. " drag stays on the radio card")
    Assert.isTrue(
      pointerCursor.x ~= cursorBefore.x or pointerCursor.y ~= cursorBefore.y,
      layout.kind .. " pointer drag moves the tuned cursor"
    )
    admittedRadioPlan(afterPointer, layout.kind)
    local pointerText = scope:own(FieldTextRenderer.new({ cacheFs = FieldUiFixture.cacheWithFontAndFrames() }))
    local pointerProxy = recordingTextRenderer(pointerText)
    local pointerDraw = drawShell(scope, shell, images, pointerProxy, layout.width, layout.height)
    Assert.isTrue(
      differingPixels(firstDraw, pointerDraw) > 0,
      layout.kind .. " pointer tuning updates the painted surface"
    )

    shell:updateFixed({ { type = "confirm" } })
    for _ = 1, 60 do
      shell:updateFixed({})
    end
    local retuned = shell:status()
    local retunedChild, retunedProgram = checkDisplayedBroadcast(retuned, layout.kind, true)
    Assert.equal(retunedChild.station, 1, layout.kind .. " the next preset switches to the talk station")
    Assert.equal(retunedProgram.show, "radio.talk", layout.kind .. " retuning opens the talk show")
    local retunedPlan = admittedRadioPlan(retuned, layout.kind)
    local retunedOps = collectSurfaceOps(retunedPlan)
    Assert.isTrue(#retunedOps.texts > 0, layout.kind .. " keeps readable broadcast text after retuning")
    local retunedText = scope:own(FieldTextRenderer.new({ cacheFs = FieldUiFixture.cacheWithFontAndFrames() }))
    local retunedProxy, retunedDrawn = recordingTextRenderer(retunedText)
    local retunedDraw = drawShell(scope, shell, images, retunedProxy, layout.width, layout.height)
    local retunedTextAll = table.concat(retunedDrawn, "\n")
    for _, op in ipairs(retunedOps.texts) do
      retunedTextAll = retunedTextAll .. "\n" .. textValue(op.value)
    end
    Assert.isTrue(
      retunedTextAll:find(assert(retunedProgram.title, "the talk show carries a title"), 1, true) ~= nil,
      layout.kind .. " renders the retuned broadcast title"
    )
    Assert.isTrue(
      differingPixels(pointerDraw, retunedDraw) > 0,
      layout.kind .. " changing the live broadcast updates the painted surface"
    )
    local statusBeforeReads = shell:status()
    local programBeforeReads = assert(currentChild(statusBeforeReads).program, "the shell publishes the program")
    local bodyBefore = table.concat(programBeforeReads.body, "\n")
    for _ = 1, 8 do
      local readStatus = shell:status()
      local readProgram = assert(currentChild(readStatus).program, "status reads keep the detached program")
      Assert.equal(
        table.concat(readProgram.body, "\n"),
        bodyBefore,
        layout.kind .. " status reads never advance the broadcast"
      )
      Assert.equal(readProgram.show, retunedProgram.show, layout.kind .. " status reads keep the active show")
    end
    shell:dispose()
  end
  pool:dispose()
end

return GraphicsSmoke.suite(T, { tags = { "pokegear" } })
