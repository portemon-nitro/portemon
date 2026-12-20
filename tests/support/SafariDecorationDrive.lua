-- Shared driver for the Safari object arrangement journeys: boots no
-- games itself. It translates the native button vocabulary into
-- production input edges, waits on the script-owned decoration host,
-- and locates real legal placement spots and placed-object facings
-- from the live field composition (terrain, collision, and the
-- script host's own placement facts) instead of guessing fixture
-- coordinates. Suites own their scenarios; this rig owns driving.

local Assert = require("tests.support.Assert")

local Drive = {}

---@param moduleName string
---@param missingMessage string
---@return table
function Drive.requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

-- Requires the script-integration owners together: the single
-- script-owned decoration host and its blocking task. The failure
-- names the missing behavior, never a module path.
---@return table host module, table task module
function Drive.requireScriptModules()
  local Host = Drive.requireFeature(
    "game.hgss.src.safari.SafariDecorationScriptHost",
    "the field script has no safari decoration host yet: opcode 717 cannot open the native arrangement screen or own its lifetime"
  )
  local Task = Drive.requireFeature(
    "libs.hgss.src.script.tasks.SafariDecorationTask",
    "the field script has no safari decoration task yet: opcode 717 cannot leave the field, wait on the editor, or publish its result"
  )
  return Host, Task
end

-- Binds the headless preparation lease: the acceptance runtime never
-- realizes GPU images or models, so the decoration commits a ready
-- bundle carrying a draw-trapped renderer port at the field
-- preparation seam. The trap stands in for the GPU-owned bundle
-- only; input, lifecycle, commits, and projection stay production.
---@param runtime table
---@return unknown bindingId, fun(): integer releases
function Drive.bindHeadlessDecoration(runtime)
  local releases = 0
  local bind = assert(
    runtime.bindSafariDecorationPreparation,
    "the field runtime binds the safari decoration preparation lease"
  )
  local binding = bind(runtime, function()
    return {
      prepare = function()
        local port = { headlessTrap = true }
        function port.draw()
          error("the headless decoration screen never draws through its renderer port", 0)
        end
        return { kind = "ready", assets = { renderer = port } }
      end,
      release = function()
        releases = releases + 1
      end,
    }
  end)
  return binding, function()
    return releases
  end
end

---@param game table
---@return table host
function Drive.hostOf(game)
  return assert(game.runtime.safariDecorationScriptHost, "the field runtime composes the decoration host")
end

---@param host table
---@return table view
function Drive.viewOf(host)
  local status = host:status()
  assert(status ~= nil and status.view ~= nil, "the open decoration screen publishes its view")
  return status.view
end

local DIRECTIONS = { up = "north", down = "south", left = "west", right = "east" }

---@param game table
---@param events table[]
function Drive.send(game, events)
  for _, event in ipairs(events) do
    if event.type == "confirm" then
      game.runtime:pressAction("acceptance")
      game:step()
      game.runtime:releaseAction("acceptance")
    elseif event.type == "cancel" then
      game.runtime:pressCancel("acceptance")
      game:step()
      game.runtime:releaseCancel("acceptance")
    elseif event.type == "navigate" then
      local direction = assert(DIRECTIONS[event.direction], "decoration navigation names up, down, left, or right")
      game.runtime:press(direction, "acceptance")
      game:step()
      game.runtime:release(direction, "acceptance")
    else
      game:step()
    end
  end
end

---@param game table
---@param budget integer?
---@return table host
function Drive.waitOpen(game, budget)
  local host = Drive.hostOf(game)
  for _ = 1, budget or 600 do
    if host:isActive() then
      return host
    end
    -- While the arrangement is still behind its native prompt, drive
    -- the prompt dialogue and its first choice like the journeys do.
    local snapshot = game:snapshot()
    local choice = game:contextChoiceStatus()
    if choice ~= nil and choice.state == "active" then
      Drive.send(game, { { type = "confirm" } })
    elseif snapshot.dialogue ~= nil and snapshot.dialogue.modal then
      Drive.send(game, { { type = "confirm" } })
    else
      game:step()
    end
  end
  local faults = {}
  for _, record in ipairs(game:recordsNamed("script.error")) do
    local payload = record.payload or {}
    faults[#faults + 1] = tostring(payload.scriptId) .. ": " .. tostring(payload.message)
  end
  error(
    "the arrangement screen never opened (faults: "
      .. (#faults > 0 and faults[1] or "none")
      .. "; runtime error: "
      .. tostring(game.runtime.errorText)
      .. ")",
    0
  )
end

---@param game table
---@param host table
---@param budget integer?
---@return table status
function Drive.waitReady(game, host, budget)
  for _ = 1, budget or 240 do
    local status = host:status()
    if status ~= nil and status.preparing == false and status.brightness == nil then
      return status
    end
    game:step()
  end
  error("the arrangement screen never becomes ready for input", 0)
end

---@param game table
---@param host table
---@param label string
---@param predicate fun(view: table): boolean
---@param budget integer?
---@return table view
function Drive.waitView(game, host, label, predicate, budget)
  for _ = 1, budget or 240 do
    if not host:isActive() then
      error("the arrangement screen closed before reaching " .. label, 0)
    end
    local view = Drive.viewOf(host)
    if predicate(view) then
      return view
    end
    game:step()
  end
  error("the arrangement screen never reaches " .. label, 0)
end

---@param game table
---@param host table
---@return table view
function Drive.waitSettled(game, host)
  return Drive.waitView(game, host, "a settled arrangement frame", function(view)
    local status = host:status()
    local fadingIn = status ~= nil and status.brightness ~= nil and view.exiting ~= true
    return view.animating == false
      and not (view.prompt ~= nil and view.prompt.pending == true)
      and not fadingIn
  end)
end

---@param game table
---@param host table
---@param direction string
---@return table view
local function navigate(game, host, direction)
  Drive.send(game, { { type = "navigate", direction = direction } })
  return Drive.waitSettled(game, host)
end

-- Walks the native two-column cursor (with its back row and page
-- turns) until the wanted unlocked index is selected.
---@param game table
---@param host table
---@param index integer zero-based place in the unlocked list
---@return table view
function Drive.focusObject(game, host, index)
  local view = Drive.waitSettled(game, host)
  local targetPage, targetPos = math.floor(index / 6), index % 6
  for _ = 1, 64 do
    view = Drive.waitSettled(game, host)
    if view.page == targetPage and view.cursorPos == targetPos then
      Assert.equal(view.selectedIndex, index, "the arrangement cursor reaches its object")
      return view
    end
    local column = view.cursorPos % 2
    if view.page < targetPage then
      navigate(game, host, "right")
    elseif view.page > targetPage then
      navigate(game, host, "left")
    elseif column < targetPos % 2 then
      navigate(game, host, "right")
    elseif column > targetPos % 2 then
      navigate(game, host, "left")
    elseif math.floor(view.cursorPos / 2) < math.floor(targetPos / 2) then
      navigate(game, host, "down")
    else
      navigate(game, host, "up")
    end
  end
  error("the arrangement cursor never reaches object index " .. index, 0)
end

---@param game table
---@param host table
---@param index integer
---@return table view
function Drive.chooseObject(game, host, index)
  Drive.focusObject(game, host, index)
  Drive.send(game, { { type = "confirm" } })
  return Drive.viewOf(host)
end

---@param game table
---@param host table
---@param answer string "yes" or "no"
function Drive.answerConfirmation(game, host, answer)
  local view = Drive.waitSettled(game, host)
  Assert.equal(view.stage, "confirmPlace", "the confirmation is showing")
  Assert.isTrue(answer == "yes" or answer == "no", "the confirmation answers yes or no")
  if answer == "no" then
    -- The shared prompt toggles on vertical navigation only.
    navigate(game, host, "down")
    view = Drive.waitSettled(game, host)
    Assert.isTrue(
      view.prompt ~= nil and view.prompt.selected == "no",
      "the refusal is selected before confirming"
    )
  end
  Drive.send(game, { { type = "confirm" } })
  if answer == "yes" then
    -- A confirmed placement is terminal: the script task consumes
    -- the result and closes the host in the same poll that
    -- observes it, so there is no settled modal view to wait for.
    -- Wait on the host's own terminal lifetime instead; callers
    -- still observe the restored field afterwards.
    for _ = 1, 600 do
      if not host:isActive() then
        return
      end
      game:step()
    end
    error("the confirmed placement never closed the arrangement screen", 0)
  end
  view = Drive.waitSettled(game, host)
  Assert.isTrue(view.stage ~= "confirmPlace", "declining closes the confirmation")
end

---@param game table
---@param host table
function Drive.leave(game, host)
  Drive.waitSettled(game, host)
  Drive.send(game, { { type = "cancel" } })
end

-- The faced cell's behavior and blocked state through the live map,
-- read exactly as the script host reads them.
---@param game table
---@param fieldX integer
---@param fieldZ integer
---@return integer? behavior, boolean blocked
local function cellFacts(game, fieldX, fieldZ)
  local runtime = game.runtime
  local map = runtime.runtimeMap or (runtime.session and runtime.session.currentMap)
  if map == nil then
    return nil, true
  end
  local ok, behavior = pcall(runtime.arrivalBehavior, runtime, map, { fieldX = fieldX, fieldZ = fieldZ })
  if not ok then
    return nil, true
  end
  local blocked = true
  local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
  local okLocal, localX, localZ = pcall(FieldCoordinates.fieldToLocal, map, fieldX, fieldZ)
  if okLocal and map.collision ~= nil then
    blocked = map.collision:isBlockedLocal(localX, localZ)
  end
  return behavior, blocked
end
Drive.cellFacts = cellFacts

local LAND_BEHAVIORS = { [0] = true, [33] = true, [164] = true }
local DELTAS = {
  north = { 0, -1 },
  south = { 0, 1 },
  east = { 1, 0 },
  west = { -1, 0 },
}

-- Finds a real standing cell and facing whose placement facts admit
-- the given size class (0..3), walking the live field to each
-- candidate. Returns the standing cell, facing, standing slot, the
-- resolved global anchor, its area-local cell, and the height fact.
---@param game table
---@param sizeClass integer
---@param occupied table<string, boolean>? standing "x,z" keys to skip
---@param standingSlot integer? restrict the search to this standing slot
---@return table spot
function Drive.findLegalSpot(game, sizeClass, occupied, standingSlot)
  local scriptHost = assert(game.runtime.safariScriptHost, "the field composes the safari script host")
  local rows = { 90, 50, 70 }
  local columns = { 44, 48, 50, 52, 56, 60, 40, 64, 36, 68 }
  local facings = { "north", "south", "east", "west" }
  for _, fieldZ in ipairs(rows) do
    for _, fieldX in ipairs(columns) do
      if occupied == nil or not occupied[fieldX .. "," .. fieldZ] then
        local moved = pcall(function()
          game:moveTo({ fieldX = fieldX, fieldZ = fieldZ })
        end)
        if moved then
          for _, facing in ipairs(facings) do
            game:face(facing)
            local facts = scriptHost:placementFacts()
            local delta = DELTAS[facing]
            local behavior, blocked = cellFacts(game, fieldX + delta[1], fieldZ + delta[2])
            local spots = facts.spots
            local spot = spots ~= nil and spots[sizeClass or 0] or nil
            local candidateSlot = math.floor((fieldX - 32) / 32) + math.floor((fieldZ - 32) / 32) * 3
            if
              (standingSlot == nil or candidateSlot == standingSlot)
              and facts.onSafariMap == true
              and facts.systemActive == true
              and facts.elevationMatches == true
              and facts.surfing == false
              and behavior ~= nil
              and LAND_BEHAVIORS[behavior] == true
              and blocked == false
              and (sizeClass == nil or (spot ~= nil and spot.valid == true))
            then
              local slotX = math.floor((spot.x - 32) / 32)
              local slotZ = math.floor((spot.z - 32) / 32)
              return {
                fieldX = fieldX,
                fieldZ = fieldZ,
                facing = facing,
                standingSlot = math.floor((fieldX - 32) / 32) + math.floor((fieldZ - 32) / 32) * 3,
                anchorGlobalX = spot.x,
                anchorGlobalZ = spot.z,
                anchorSlot = slotX + slotZ * 3,
                anchorLocalX = spot.x - 32 - slotX * 32,
                anchorLocalZ = spot.z - 32 - slotZ * 32,
                height = facts.height,
              }
            end
          end
        end
      end
    end
  end
  error("no live field cell admits a size-class " .. tostring(sizeClass) .. " placement", 0)
end

-- Finds a real standing cell facing any footprint cell of the first
-- stored record with the given object id, through the live script
-- host's facing query. Returns the standing cell and facing cell.
---@param game table
---@param objectId integer
---@return table found
function Drive.findFacing(game, objectId)
  local zone = game.runtime.safariZone
  local scriptHost = assert(game.runtime.safariScriptHost, "the field composes the safari script host")
  local personal = zone:personalSet()
  for slot, area in ipairs(personal.areas) do
    local slotX, slotZ = (slot - 1) % 3, math.floor((slot - 1) / 3)
    for _, record in ipairs(area.objects) do
      if record.id == objectId then
        local config = zone:objectConfig(objectId)
        for right = 0, config.width - 1 do
          for back = 0, config.height - 1 do
            local localX = record.x + right
            localZ = record.z - back
            local globalX = 32 + slotX * 32 + localX
            local globalZ = 32 + slotZ * 32 + localZ
            for facing, delta in pairs(DELTAS) do
              local standX, standZ = globalX - delta[1], globalZ - delta[2]
              local moved = pcall(function()
                game:moveTo({ fieldX = standX, fieldZ = standZ })
              end)
              if moved then
                game:face(facing)
                local facingId = scriptHost:facingObject()
                if facingId == objectId then
                  return {
                    fieldX = standX,
                    fieldZ = standZ,
                    facing = facing,
                    slot = slot - 1,
                    localX = localX,
                    localZ = localZ,
                    globalX = globalX,
                    globalZ = globalZ,
                    width = config.width,
                    height = config.height,
                    anchorLocalX = record.x,
                    anchorLocalZ = record.z,
                  }
                end
              end
            end
          end
        end
      end
    end
  end
  error("no reachable cell faces a stored object " .. tostring(objectId), 0)
end

return Drive
