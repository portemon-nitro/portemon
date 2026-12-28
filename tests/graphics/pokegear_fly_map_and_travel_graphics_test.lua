-- The standalone Fly and Town map presentation in pixels: the world layer
-- through the same transform as the gear card, flypoint indicators in their
-- source availability states, the Fly/Quit menu frame at its tile position,
-- the Fly banner and info frame in the information pane, and the Town map's
-- shifted banner. Every plane is a solid host-boundary fake on a genuine
-- validated manifest path, so no commercial bytes are copied and a wrong
-- plane is a colour mismatch.

local Assert = require("tests.support.Assert")
local StubLease = require("tests.support.StubLease")
local Fixture = require("tests.support.PokegearMapFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")

local T = {}

---@param node table
---@param out table<string, table>
local function collectVisuals(node, out)
  if type(node) ~= "table" then
    return
  end
  if type(node.image) == "string" then
    out[node.image] = node
    return
  end
  for _, child in pairs(node) do
    collectVisuals(child, out)
  end
end

---@param path string
---@return number red
---@return number green
---@return number blue
local function colorOf(path)
  local hash = 11
  for index = 1, #path do
    hash = (hash * 31 + path:byte(index)) % 9973
  end
  return (hash % 13) / 14 + 0.05, (math.floor(hash / 13) % 13) / 14 + 0.05, (math.floor(hash / 169) % 13) / 14 + 0.05
end

---@param path string
---@return string
local function keyOf(path)
  local red, green, blue = colorOf(path)
  return string.format("%.2f/%.2f/%.2f/1", red, green, blue)
end

---@param scope table
---@param record table
---@return table resources
local function renderResources(scope, record)
  local visuals = {}
  collectVisuals(record, visuals)
  local images = {}
  for path, visual in pairs(visuals) do
    local data = scope:own(love.image.newImageData(visual.width, visual.height))
    local red, green, blue = colorOf(path)
    local chrome = path:find("fly%-foreground") ~= nil
    data:mapPixel(function(x, y)
      if chrome and x >= 8 and x < 248 and y >= 8 and y < 160 then
        return 0, 0, 0, 0
      end
      return red, green, blue, 1
    end)
    images[path] = StubLease.over(scope:own(love.graphics.newImage(data)))
  end
  return { graphics = love.graphics, images = images }
end

---@param mode string
---@return table selector, table record
local function openFly(mode)
  local FlyMapController = require("game.hgss.src.pokegear.FlyMapController")
  local record = Fixture.record()
  local selector = FlyMapController.new({
    mode = mode,
    operationId = "op-" .. mode,
    context = Fixture.context(),
    destinations = { "test.fly.violet", "test.fly.new-bark" },
    assets = record,
    facts = Fixture.facts(),
    messages = Fixture.messages(),
  })
  return selector, record
end

---@param scope table
---@param resources table
---@param selector table
---@param pane string
---@return table imageData
local function draw(scope, resources, selector, pane)
  local status = selector:status()
  local plan = status.presentation
  local canvas = scope:own(love.graphics.newCanvas(256, 192))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  love.graphics.setColor(1, 1, 1, 1)
  if pane == "lower" then
    plan.render(resources, status, plan)
  else
    plan.renderInformation(resources, status, plan)
  end
  love.graphics.setCanvas()
  return scope:own(canvas:newImageData())
end

---@param data table
---@param x integer
---@param y integer
---@return string
local function pixelKey(data, x, y)
  local red, green, blue, alpha = data:getPixel(x, y)
  return string.format("%.2f/%.2f/%.2f/%.0f", red, green, blue, alpha)
end

function T.the_lower_pane_draws_indicators_player_and_the_menu(scope)
  local selector, record = openFly("fly")
  local resources = renderResources(scope, record)
  local view = selector:status().view
  Assert.equal(view.world.xOffset, -24, "the fly layer carries its scroll bias")
  Assert.isTrue(#view.indicators >= 1, "visited flypoints publish indicators")
  local data = draw(scope, resources, selector, "lower")
  Assert.equal(
    pixelKey(data, 2, 2),
    keyOf("assets/generated/pokegear/fly-foreground.g4im"),
    "the chrome frame draws over the world"
  )
  selector:updateFixed({ { type = "confirm" } })
  local menu = selector:status().view.menu
  Assert.notNil(menu, "A on a flypoint opens the Fly/Quit menu")
  assert(menu ~= nil, "menu checked above")
  Assert.equal(menu.cursor, 0, "the menu starts on Fly")
  Assert.equal(selector:status().view.prompt, "Fly to Landmark 41?", "the prompt names the destination")
  selector:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(selector:status().view.menu.cursor, 1, "the menu cursor moves to Quit")
end

function T.the_town_map_shifts_its_banner_and_never_opens_the_menu(scope)
  local town = openFly("townMap")
  town:updateFixed({ { type = "confirm" } })
  Assert.isNil(town:status().view.menu, "the view-only map opens no menu")
  Assert.isNil(town:status().view.prompt, "the view-only map has no prompt bar")
  Assert.equal(town:status().view.closeLabel, "Close", "the Close label prints in both entries")
end

-- The information and prompt text sits in the source window frames: the
-- region, landmark, and flavor rows of the upper pane, the prompt and the
-- centred Close label of the lower bar, and the Town map's slid banner.
-- Pixel positions come from the Fly entry's window templates (region
-- window row 8 with its 2,4 text offset, landmark window row 11, flavor
-- window row 14, lower bar row 21) and the Town map's 81-pixel slide.
function T.info_pane_text_matches_the_source_window_layout(scope)
  local selector, record = openFly("fly")
  local resources = renderResources(scope, record)
  local calls = {}
  resources.textRenderer = {
    drawTextWithPalette = function(_, line, x, y)
      calls[#calls + 1] = { line = line, x = x, y = y }
    end,
    textWidth = function()
      return 24
    end,
  }
  local status = selector:status()
  local plan = status.presentation
  local canvas = scope:own(love.graphics.newCanvas(256, 192))
  love.graphics.setCanvas(canvas)
  plan.render(resources, status, plan)
  plan.renderInformation(resources, status, plan)
  love.graphics.setCanvas()
  local at = {}
  for _, call in ipairs(calls) do
    at[call.line .. "@" .. call.x .. "," .. call.y] = true
  end
  local function said(line, x, y, why)
    Assert.isTrue(at[line .. "@" .. x .. "," .. y] == true, why)
  end
  said("Choose your destination.", 8, 168, "the prompt sits in the lower bar")
  said("Close", 212, 168, "the Close label centres in its tile")
  said("Johto", 10, 68, "the region name sits in the upper window")
  said("Landmark 41", 24, 88, "the landmark name sits under the region")
  said("Flavor 6", 8, 112, "the flavor text fills the lower window")
  said("second line", 8, 128, "the flavor text wraps to its second row")

  local town = openFly("townMap")
  local townStatus = town:status()
  local townPlan = townStatus.presentation
  for index = #calls, 1, -1 do
    calls[index] = nil
  end
  love.graphics.setCanvas(canvas)
  townPlan.renderInformation(resources, townStatus, townPlan)
  love.graphics.setCanvas()
  at = {}
  for _, call in ipairs(calls) do
    at[call.line .. "@" .. call.x .. "," .. call.y] = true
  end
  said("Johto", 10, -13, "the Town map slides the region name off screen")
  said("Landmark 41", 24, 8, "the Town map shows the landmark at the top")
  Assert.isNil(at["Flavor 6@8,112"], "the Town map prints no flavor text")
end

-- The scripted Fly map draws as a scaled and centralized framed app instead
-- of a 1x top-left blit: the wide canvas stays clear outside the published
-- panes while the map and information panes land on their placements.
function T.the_scripted_fly_map_draws_scaled_and_centralized_in_its_frame(scope)
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
  local PokegearScriptHost = require("game.hgss.src.pokegear.PokegearScriptHost")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local record = Fixture.record()
  local state = PokegearState.new({ seed = 4242 }, { catalog = assert(record.catalog) })
  local host = PokegearScriptHost.new({
    state = state,
    catalog = record.catalog,
    messages = {},
    world = { player = { x = 1, y = 2 } },
    assets = record,
    regionMapOwners = function()
      return Fixture.messages(), Fixture.facts()
    end,
    measureDisplay = function()
      return {
        width = 800,
        height = 450,
        topology = ScreenTopology.oneDisplay({
          id = "main",
          rect = { x = 0, y = 0, width = 800, height = 450 },
          touch = true,
          role = "world",
        }),
        pixelRatio = 1,
        signature = "fly-graphics-test:800x450",
      }
    end,
  })
  local handle = host:open({
    mode = "fly",
    parentOwner = "script:test",
    selection = { slot = 0, mapContext = Fixture.context(), destinations = {} },
  })
  host:step(handle, {})
  local status = assert(host:status(), "the open map publishes its status")
  local plan = assert(status.presentation, "the framed status publishes its plan")
  Assert.isTrue(#plan.panes == 2, "the framed plan carries both panes")
  local resources = renderResources(scope, record)
  local canvas = scope:own(love.graphics.newCanvas(800, 450))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  love.graphics.setColor(1, 1, 1, 1)
  ApplicationPresentation.draw(love.graphics, resources, status, plan)
  love.graphics.setCanvas()
  local data = scope:own(canvas:newImageData())
  local function alphaAt(x, y)
    local _, _, _, alpha = data:getPixel(x, y)
    return alpha
  end
  Assert.equal(alphaAt(2, 2), 0, "the wide canvas stays clear outside the panes")
  local mapFrame, infoFrame = nil, nil
  for _, pane in ipairs(plan.panes) do
    if pane.id == "map" then
      mapFrame = pane.placement.frame
    elseif pane.id == "information" then
      infoFrame = pane.placement.frame
    end
  end
  assert(mapFrame ~= nil and infoFrame ~= nil, "panes checked above")
  Assert.equal(
    pixelKey(data, math.floor(mapFrame.x) + 2, math.floor(mapFrame.y) + 2),
    keyOf(assert(record.fly.foreground).image),
    "the map chrome lands on its scaled placement"
  )
  Assert.equal(
    pixelKey(data, math.floor(infoFrame.x) + 2, math.floor(infoFrame.y) + 2),
    keyOf(assert(record.fly.top).image),
    "the information banner lands on its scaled placement"
  )
  data:release()
  host:close(handle)
  host:dispose()
end

local suite = GraphicsSmoke.suite(T, { tags = { "pokegear" } })
return suite
