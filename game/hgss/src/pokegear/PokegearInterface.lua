-- The gear companion's host placement and pointer contract: two semantic
-- panes (information above or left of controls), five fixed strip slots with
-- rounded-cell hit masks, and one shared render/input pair per display
-- configuration. Every resolver returns the same slot geometry for drawing
-- and hit testing through its plan content, and the active card's supplied
-- visuals and controls are resolved explicitly for the current skin rather
-- than scanning inactive sections. Holds no gameplay state; an outside
-- press is offered as dismissal only when the current view is explicitly
-- dismissible.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PokegearRenderer = require("libs.hgss.src.presentation.PokegearRenderer")
local RadioMenuSurface = require("game.hgss.src.pokegear.RadioMenuSurface")

---@class PokegearInterface
local PokegearInterface = {}

PokegearInterface.PANE_WIDTH = 256
PokegearInterface.PANE_HEIGHT = 192

local INFORMATION_NATIVE = { id = "information", width = 256, height = 192 }
local CONTROLS_NATIVE = { id = "controls", width = 256, height = 192 }

-- Five fixed strip slots in source order: centers x32/80/128/176/230 at
-- y176 with touch bands y160..192. Four positions select the setup, radio,
-- map, and phone cards; the last cancels the gear. Masked cards stay blank
-- in place without ever repacking the strip.
local SLOT_TABS = { "configure", "radio", "map", "phone", "cancel" }
local SLOT_BANDS = {
  { x0 = 8, x1 = 56 },
  { x0 = 56, x1 = 104 },
  { x0 = 104, x1 = 152 },
  { x0 = 152, x1 = 200 },
  { x0 = 206, x1 = 254 },
}
local STRIP_TOP = 160
local STRIP_BOTTOM = 192
local CORNER_RADIUS = 8

local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }
local CONTROLS_PROTECTED = { x = 0, y = 160, width = 256, height = 32 }
local INFORMATION_PROTECTED = { x = 8, y = 8, width = 240, height = 176 }

local SHELL_COMMAND_KINDS = { "gearSelectTab", "gearDismiss" }

-- One strip slot in source-local controls coordinates, paired with the card
-- it selects. Rectangle entry alone never selects: the rounded source cells
-- leave their rect corners transparent.
---@param band { x0: integer, x1: integer }
---@param x number
---@param y number
---@return boolean inside
local function inSlot(band, x, y)
  if y < STRIP_TOP or y >= STRIP_BOTTOM or x < band.x0 or x >= band.x1 then
    return false
  end
  local innerX0 = band.x0 + CORNER_RADIUS
  local innerX1 = band.x1 - CORNER_RADIUS
  local innerY0 = STRIP_TOP + CORNER_RADIUS
  local innerY1 = STRIP_BOTTOM - CORNER_RADIUS
  local nearestX = x < innerX0 and innerX0 or (x > innerX1 and innerX1 or x)
  local nearestY = y < innerY0 and innerY0 or (y > innerY1 and innerY1 or y)
  local dx = x - nearestX
  local dy = y - nearestY
  return dx * dx + dy * dy <= CORNER_RADIUS * CORNER_RADIUS
end

---@param slots { tab: string, rect: table<string, number> }[]
---@param x number
---@param y number
---@return string? tab
local function slotTabAt(slots, x, y)
  for index, band in ipairs(SLOT_BANDS) do
    if inSlot(band, x, y) then
      return slots[index].tab
    end
  end
  return nil
end

---@return { tab: string, rect: table<string, number> }[]
local function stripSlots()
  local slots = {}
  for index, band in ipairs(SLOT_BANDS) do
    slots[index] = {
      tab = SLOT_TABS[index],
      rect = { x = band.x0, y = STRIP_TOP, width = band.x1 - band.x0, height = STRIP_BOTTOM - STRIP_TOP },
    }
  end
  return slots
end

-- Legacy single-tree visual lookup used only by the non-rendering legacy
-- fixture shape. Presented composition resolves active roles strictly.
---@param node unknown
---@return string? path
local function firstImage(node)
  if type(node) ~= "table" then
    return nil
  end
  local record = node --[[@as table<string, unknown>]]
  if type(record.image) == "string" then
    return record.image --[[@as string]]
  end
  local frames = record.frames
  if type(frames) == "table" then
    local frameList = frames --[[@as table]]
    local first = frameList[1]
    if type(first) == "table" and type(first.image) == "string" then
      return first.image
    end
    return nil
  end
  local keys = {}
  for key in pairs(record) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  for _, key in ipairs(keys) do
    local found = firstImage(record[key])
    if found ~= nil then
      return found
    end
  end
  return nil
end

---@param node unknown
---@param skin integer
---@return table<string, unknown>?
local function firstVisual(node, skin)
  if type(node) ~= "table" then
    return nil
  end
  local record = node --[[@as table<string, unknown>]]
  if type(record.image) == "string" then
    return record
  end
  local entry = record[skin]
  if
    type(entry) == "table" and type((entry --[[@as table<string, unknown>]]).image) == "string"
  then
    return entry --[[@as table<string, unknown>]]
  end
  local frames = record.frames
  if type(frames) == "table" then
    local first = (frames --[[@as table]])[1]
    if
      type(first) == "table" and type((first --[[@as table<string, unknown>]]).image) == "string"
    then
      return first --[[@as table<string, unknown>]]
    end
  end
  local keys = {}
  for key in pairs(record) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  for _, key in ipairs(keys) do
    local found = firstVisual(record[key], skin)
    if found ~= nil then
      return found
    end
  end
  return nil
end

-- Legacy visual path resolution: a direct visual record, the current skin
-- entry, or the deterministic first visual of a legacy single-skin section.
---@param node unknown
---@param skin integer
---@param what string
---@return string path
local function skinPath(node, skin, what)
  assert(type(node) == "table", "the companion render needs its " .. what .. " visuals")
  local record = node --[[@as table<string, unknown>]]
  if type(record.image) == "string" then
    return record.image --[[@as string]]
  end
  for _, key in ipairs({ skin, 0 }) do
    local entry = record[key]
    if type(entry) == "table" and type(entry.image) == "string" then
      return entry.image --[[@as string]]
    end
  end
  local fallback = firstImage(record)
  assert(fallback ~= nil, "the companion render needs its " .. what .. " visuals")
  return assert(fallback, "the companion render needs its " .. what .. " visuals")
end

-- Strict active-skin role resolution for presented composition: the
-- declared role for exactly the active skin must exist; an absent role
-- fails during preparation with its role and skin instead of substituting
-- another section, another skin, or a generic fallback.
---@param node unknown
---@param skin integer
---@param what string
---@return table<string, unknown> visual
local function strictVisual(node, skin, what)
  assert(type(node) == "table", "the companion render needs its " .. what .. " visuals for skin " .. tostring(skin))
  local record = node --[[@as table<string, unknown>]]
  if type(record.image) == "string" then
    return record
  end
  local entry = record[skin]
  assert(
    type(entry) == "table" and type((entry --[[@as table<string, unknown>]]).image) == "string",
    "the companion render needs its " .. what .. " visual for skin " .. tostring(skin)
  )
  return entry --[[@as table<string, unknown>]]
end

---@param visual table<string, unknown>
---@param what string
---@return MenuVisualRecord
local function menuVisual(visual, what)
  local width = visual.width
  local height = visual.height
  assert(type(width) == "number" and width > 0, "the radio " .. what .. " visual needs its width")
  assert(type(height) == "number" and height > 0, "the radio " .. what .. " visual needs its height")
  return MenuVisual.visual({
    image = assert(visual.image, "the radio " .. what .. " visual names its image"),
    width = width,
    height = height,
    offsetX = 0,
    offsetY = 0,
  })
end

---@param assets table<string, unknown>
---@param skin integer
---@param strict boolean
---@param what string
---@return table<string, unknown>? visual
---@return string? path
local function resolveRole(assets, skin, strict, what)
  assert(type(assets.shell) == "table", "the companion render needs its shell visuals")
  local shell = assets.shell --[[@as table<string, unknown>]]
  if what == "shell foreground" then
    if strict then
      local visual = strictVisual(shell.foreground or shell, skin, what)
      return visual, visual.image --[[@as string]]
    end
    local path = skinPath(shell.foreground or shell, skin, what)
    return nil, path
  elseif what == "shell information" then
    if strict then
      local visual = strictVisual(shell.information or shell, skin, what)
      return visual, visual.image --[[@as string]]
    end
    local path = skinPath(shell.information or shell, skin, what)
    return nil, path
  end
  error("unknown companion role " .. tostring(what), 0)
end

-- The shell OBJ set behind the clock strip and the strip corners: the
-- per-skin frames when the compiled family carries them, otherwise the
-- legacy skin-zero frames. Missing sequences stay nil so panes without
-- compiled cursor art keep their historical behavior.
---@param assets table<string, unknown>
---@param skin integer
---@return table<string, unknown>?
local function shellCursorSequences(assets, skin)
  local sequences = assets.sequences
  if type(sequences) ~= "table" then
    return nil
  end
  local maps = (sequences --[[@as table<string, unknown>]])["shell.cursor.skins"]
  if type(maps) == "table" then
    local perSkin = (maps --[[@as table<string, unknown>]])[skin]
    if type(perSkin) == "table" then
      return perSkin --[[@as table<string, unknown>]]
    end
  end
  return sequences --[[@as table<string, unknown>]]
end

---@param assets table<string, unknown>
---@param skin integer
---@return table<integer, table[]>? frames top-left, bottom-left, top-right, bottom-right
local function cursorCorners(assets, skin)
  local sequences = shellCursorSequences(assets, skin)
  if sequences == nil then
    return nil
  end
  local corners = {}
  for corner = 1, 4 do
    local clip = (sequences --[[@as table<string, unknown>]])["shell.cursor." .. (corner + 4)]
    local frames = type(clip) == "table" and (clip --[[@as table<string, unknown>]]).frames or nil
    if type(frames) ~= "table" or #frames == 0 then
      return nil
    end
    corners[corner] = frames
  end
  return corners
end

---@param assets table<string, unknown>
---@param skin integer
---@return table<string, table[]>?
local function clockSprites(assets, skin)
  local sequences = shellCursorSequences(assets, skin)
  if sequences == nil then
    return nil
  end
  local sprites = {}
  for name, sequenceId in pairs({ digits = 1, colon = 2, weekday = 3, signal = 4 }) do
    local clip = (sequences --[[@as table<string, unknown>]])["shell.cursor." .. sequenceId]
    if type(clip) ~= "table" or type(clip.frames) ~= "table" then
      return nil
    end
    sprites[name] = clip.frames
  end
  return sprites
end

---@param paths table<integer, string>
---@param seen table<string, boolean>
---@param path unknown
local function appendImagePath(paths, seen, path)
  if type(path) == "string" and path ~= "" and seen[path] ~= true then
    seen[path] = true
    paths[#paths + 1] = path
  end
end

---@param paths table<integer, string>
---@param seen table<string, boolean>
---@param node unknown
local function appendNodeImagePaths(paths, seen, node)
  if type(node) ~= "table" then
    return
  end
  if type(node.image) == "string" then
    appendImagePath(paths, seen, node.image)
    return
  end
  for _, child in pairs(node) do
    appendNodeImagePaths(paths, seen, child)
  end
end

---@param paths table<integer, string>
---@param seen table<string, boolean>
---@param tab string
---@param content table<string, unknown>
---@param childView table<string, unknown>?
local function appendCardPresentationPaths(paths, seen, tab, content, childView)
  if tab == "map" then
    local mode = type(childView) == "table" and childView.mode or nil
    if mode == "marking" then
      appendImagePath(paths, seen, content.markingBackdrop)
      appendImagePath(paths, seen, content.markingPanel)
    else
      appendImagePath(paths, seen, content.foreground)
      appendImagePath(paths, seen, content.world)
      appendImagePath(paths, seen, content.upper)
      appendImagePath(paths, seen, content.previews)
    end
    appendNodeImagePaths(paths, seen, content.sprites)
    return
  end
  local call = type(childView) == "table" and childView.call or nil
  local dimmed = type(call) == "table" and call.dim == true
  if dimmed then
    local choiceMenu = type(childView) == "table" and childView.callMenu or nil
    if type(choiceMenu) == "table" then
      appendImagePath(paths, seen, content.foregroundDimChoice)
    else
      appendImagePath(paths, seen, content.foregroundDim)
    end
    appendImagePath(paths, seen, content.dimShellForeground)
    appendNodeImagePaths(paths, seen, content.spritesDim)
  else
    appendImagePath(paths, seen, content.foreground)
    appendNodeImagePaths(paths, seen, content.sprites)
  end
  appendImagePath(paths, seen, content.upper)
  local hasMenu = type(childView) == "table"
    and (type(childView.callMenu) == "table" or type(childView.contextMenu) == "table")
  if hasMenu then
    appendImagePath(paths, seen, content.menuTiles)
  end
end

---@param frames unknown
---@param paths table<integer, string>
---@param seen table<string, boolean>
local function appendFrames(frames, paths, seen)
  if type(frames) ~= "table" then
    return
  end
  for _, frame in ipairs(frames) do
    if type(frame) == "table" then
      appendImagePath(paths, seen, frame.image)
    end
  end
end

-- Resolves one supplied visual record to its strict active-skin entry.
---@param section unknown
---@param skin integer
---@param what string
---@return table<string, unknown> visual
local function activeVisual(section, skin, what)
  return strictVisual(section, skin, what)
end

-- Builds the active shell/child visual role set and explicit finite image
-- path closure for the current view. Presentation composition resolves
-- strict active roles; legacy direct fixture calls keep their older
-- single-tree compatibility lookup.
---@param assets table<string, unknown>
---@param skin integer
---@param view table<string, unknown>?
---@return table<string, unknown> content
local function shellContent(assets, skin, view)
  view = view or {}
  local strict = view.strictAssets == true
  local tab = view.tab
  local child = view.child
  assert(type(assets) == "table", "companion resolution borrows its asset family")
  assert(type(assets.shell) == "table", "the companion render needs its shell visuals")
  local paths = {}
  local seen = {}
  local _, shellForeground = resolveRole(assets, skin, strict, "shell foreground")
  local _, shellInformation = resolveRole(assets, skin, strict, "shell information")
  appendImagePath(paths, seen, shellForeground)
  appendImagePath(paths, seen, shellInformation)

  local corners = cursorCorners(assets, skin)
  local sprites = clockSprites(assets, skin)
  if corners ~= nil then
    for _, frames in ipairs(corners) do
      appendFrames(frames, paths, seen)
    end
  end
  if sprites ~= nil then
    appendFrames(sprites.digits, paths, seen)
    appendFrames(sprites.colon, paths, seen)
    appendFrames(sprites.weekday, paths, seen)
    appendFrames(sprites.signal, paths, seen)
  end

  local content = {
    slots = stripSlots(),
    shellForeground = shellForeground,
    shellInformation = shellInformation,
    cursorCorners = corners,
    clockSprites = sprites,
  }

  local menuTiles = nil
  local menuPalette = nil
  if tab == "configure" or not strict then
    local configure = assets.configure
    assert(type(configure) == "table", "the companion render needs its setup visuals")
    local setupSection = configure.foreground or configure.panel
    local setupForeground
    local setupPatch
    if strict then
      local fg = activeVisual(setupSection, skin, "setup foreground")
      local patch = configure.patch ~= nil and activeVisual(configure.patch, skin, "setup patch") or nil
      setupForeground = fg.image --[[@as string]]
      setupPatch = patch ~= nil and patch.image --[[@as string]] or nil
    else
      setupForeground = setupSection ~= nil and skinPath(setupSection, skin, "setup") or nil
      setupPatch = configure.patch ~= nil and skinPath(configure.patch, skin, "setup patch") or nil
    end
    local setupSprites = configure.sprites
    if strict then
      assert(type(setupSprites) == "table", "the companion render needs its setup sprite set")
    end
    appendImagePath(paths, seen, setupForeground)
    appendImagePath(paths, seen, setupPatch)
    if type(setupSprites) == "table" then
      local group = setupSprites.configure
      if strict then
        assert(type(group) == "table", "the companion render needs its setup cursor sprites")
      end
      if type(group) == "table" then
        for sequence = 1, 4 do
          local clip = group[sequence]
          if strict then
            assert(
              type(clip) == "table" and type((clip --[[@as table<string, unknown>]]).frames) == "table",
              "the companion render needs its setup cursor sequence " .. sequence
            )
          end
          if type(clip) == "table" then
            appendFrames((clip --[[@as table<string, unknown>]]).frames, paths, seen)
          end
        end
      end
    end
    content.configureForeground = setupForeground
    content.configurePatch = setupPatch
    content.configureSprites = setupSprites
    local flySection = assets.fly
    local menuOpen = type(child) == "table"
      and type(child.view) == "table"
      and (child.view --[[@as table<string, unknown>]]).menu ~= nil
    if type(flySection) == "table" then
      local tiles = (flySection --[[@as table<string, unknown>]]).menuTiles
      local tilePath = type(tiles) == "table" and (tiles --[[@as table<string, unknown>]]).image or nil
      if type(tilePath) == "string" then
        menuTiles = tilePath
      end
      if
        type((flySection --[[@as table<string, unknown>]]).menuPalette) == "table"
      then
        menuPalette = (flySection --[[@as table<string, unknown>]]).menuPalette
      end
    end
    if menuOpen then
      if strict then
        assert(type(menuTiles) == "string", "the companion render needs its setup menu tile strip")
      end
      appendImagePath(paths, seen, menuTiles)
    end
    content.menuTiles = menuTiles
    content.menuPalette = menuPalette
  end

  local radioVisuals = nil
  if tab == "radio" then
    local radio = assets.radio
    assert(type(radio) == "table", "the companion render needs its radio visuals")
    local mainVisual, secondVisual, upperVisual
    if strict then
      mainVisual = activeVisual(radio.main, skin, "radio main")
      secondVisual = activeVisual(radio.second, skin, "radio second")
      upperVisual = activeVisual(radio.upper, skin, "radio upper")
    else
      local fallback = firstVisual(radio.main or radio, skin)
        or firstVisual(radio.second or radio, skin)
        or firstVisual(radio.upper or radio, skin)
        or firstVisual(radio, skin)
      assert(fallback ~= nil, "the companion render needs its radio visuals")
      mainVisual = firstVisual(radio.main, skin) or fallback
      secondVisual = firstVisual(radio.second, skin) or fallback
      upperVisual = firstVisual(radio.upper, skin) or fallback
    end
    radioVisuals = {
      main = menuVisual(mainVisual, "main"),
      second = menuVisual(secondVisual, "second"),
      upper = menuVisual(upperVisual, "upper"),
      sprites = radio.sprites,
    }
    -- The radio text roles resolve against the compiled per-skin
    -- palette banks: the title window prints from the MAIN bank, the
    -- host and script windows from the SUB bank, all in colors
    -- (1,2,0). Presented composition requires them; fixture shapes
    -- without a palette keep the renderer's plain-text fallback.
    local radioPaletteRecord = type(radio.textPalette) == "table" and radio.textPalette[skin] or nil
    if strict then
      assert(
        type(radioPaletteRecord) == "table"
          and type(radioPaletteRecord.title) == "table"
          and type(radioPaletteRecord.window) == "table",
        "the radio text windows need their compiled palette banks"
      )
    end
    if type(radioPaletteRecord) == "table" then
      content.radioTextPalettes = {
        radioTitle = radioPaletteRecord.title,
        radioHost = radioPaletteRecord.window,
        radioBody = radioPaletteRecord.window,
      }
    end
    appendImagePath(paths, seen, radioVisuals.main.image)
    appendImagePath(paths, seen, radioVisuals.second.image)
    appendImagePath(paths, seen, radioVisuals.upper.image)
    if type(radio.sprites) == "table" then
      local group = radio.sprites.radio
      if type(group) == "table" then
        for sequence = 1, 5 do
          local clip = group[sequence]
          if type(clip) == "table" then
            appendFrames((clip --[[@as table<string, unknown>]]).frames, paths, seen)
          end
        end
      end
    end
  elseif view.previousTab == "radio" then
    -- Switching away from the radio slides its retained information
    -- plane out under the new card; lease that one plane so the
    -- departing layer stays drawable for the transition.
    local radio = assets.radio
    assert(type(radio) == "table", "the companion render needs its radio visuals")
    local upperVisual = activeVisual(radio.upper, skin, "radio upper")
    appendImagePath(paths, seen, upperVisual.image)
  end

  if (tab == "map" or tab == "phone") and type(child) == "table" then
    local presentation = child.presentation --[[@as table<string, unknown>?]]
    local childContent = type(presentation) == "table" and presentation.content or nil
    if strict then
      assert(type(presentation) == "table", "the active " .. tab .. " card publishes its presentation")
      assert(type(childContent) == "table", "the active " .. tab .. " presentation carries its content")
      local childView = type(child.view) == "table" and child.view --[[@as table<string, unknown>]] or nil
      if tab == "phone" then
        assert(type(childContent.upper) == "string", "the companion render needs its phone upper visual")
        local call = type(childView) == "table" and childView.call or nil
        if type(call) == "table" and call.dim == true then
          if type(childView.callMenu) == "table" then
            assert(
              type(childContent.foregroundDimChoice) == "string",
              "the companion render needs its phone choice-dimmed visual"
            )
          else
            assert(type(childContent.foregroundDim) == "string", "the companion render needs its phone dimmed visual")
          end
          assert(
            type(childContent.dimShellForeground) == "string",
            "the companion render needs its phone dimmed shell visual"
          )
          assert(type(childContent.spritesDim) == "table", "the companion render needs its dimmed phone sprites")
        else
          assert(type(childContent.foreground) == "string", "the companion render needs its phone foreground visual")
          assert(type(childContent.sprites) == "table", "the companion render needs its phone sprites")
        end
        if
          type(childView) == "table" and (type(childView.callMenu) == "table" or type(childView.contextMenu) == "table")
        then
          assert(type(childContent.menuTiles) == "string", "the companion render needs its phone list-menu tiles")
        end
      else
        local mode = type(childView) == "table" and childView.mode or nil
        if mode == "marking" then
          assert(type(childContent.markingPanel) == "string", "the companion render needs its map marking panel")
          assert(type(childContent.markingBackdrop) == "string", "the companion render needs its map marking backdrop")
        else
          assert(type(childContent.foreground) == "string", "the companion render needs its map foreground visual")
          assert(type(childContent.world) == "string", "the companion render needs its map world visual")
          assert(type(childContent.upper) == "string", "the companion render needs its map upper visual")
          assert(type(childContent.previews) == "string", "the companion render needs its map previews visual")
        end
        assert(type(childContent.sprites) == "table", "the companion render needs its map sprites")
      end
    end
    if type(childContent) == "table" then
      appendCardPresentationPaths(
        paths,
        seen,
        tab --[[@as string]],
        childContent --[[@as table<string, unknown>]],
        type(child.view) == "table" and child.view --[[@as table<string, unknown>]] or nil
      )
    end
  end

  content.imagePaths = paths

  -- One admitted menu plan carries the fixed strip targets and the active
  -- radio leaf controls for the current view. The same command set is
  -- bound into the shell interaction and admitted into plan construction.
  local blockedStrip = type(child) == "table"
    and (
      child.stripHidden == true
      or (
        tab == "phone"
        and (child.busy == true or (type(view.callPointers) == "table" and next(view.callPointers) ~= nil))
      )
    )
  local slots = content.slots --[[@as table<integer, unknown>]]
  local stripNodes = {}
  for index, band in ipairs(SLOT_BANDS) do
    local slotTab = slots[index].tab --[[@as string]]
    local action = slotTab == "cancel" and { kind = "gearDismiss" } or { kind = "gearSelectTab", tab = slotTab }
    stripNodes[#stripNodes + 1] = MenuSurface.control({
      id = "strip:" .. slotTab,
      identity = "strip:" .. slotTab,
      layer = "radioControls",
      rect = { x = band.x0, y = STRIP_TOP, width = band.x1 - band.x0, height = STRIP_BOTTOM - STRIP_TOP },
      hitRect = { x = band.x0, y = STRIP_TOP, width = band.x1 - band.x0, height = STRIP_BOTTOM - STRIP_TOP },
      touchable = not blockedStrip,
      focusable = not blockedStrip,
      action = action,
    })
  end

  local radioControls = tab == "radio"
    and type(child) == "table"
    and not (
      child.busy == true
      or view.busy == true
      or child.locked == true
      or view.locked == true
      or (
        type(view.cards) == "table" and (view.cards --[[@as table<string, unknown>]]).radio == false
      )
    )
  local stageKinds = {}
  for _, kind in ipairs(SHELL_COMMAND_KINDS) do
    stageKinds[#stageKinds + 1] = kind
  end
  if radioControls then
    for _, kind in ipairs(RadioMenuSurface.kinds()) do
      stageKinds[#stageKinds + 1] = kind
    end
  end
  local stageCommands = nil
  local allCommands = view.menuCommands
  if type(allCommands) == "table" then
    stageCommands = {}
    for _, kind in ipairs(stageKinds) do
      stageCommands[kind] = assert(
        (allCommands --[[@as table<string, unknown>]])[kind],
        "the gear shell command set is missing " .. tostring(kind)
      )
    end
  end
  local menuSurface = RadioMenuSurface.build(view, {
    visuals = radioVisuals,
    commands = stageCommands,
    extraNodes = stripNodes,
  })
  local focusId = nil
  if radioControls and tab == "radio" and view.entered == true then
    focusId = "radio:preset"
  elseif not blockedStrip and view.entered ~= true and type(view.focus) == "string" then
    focusId = "strip:" .. view.focus --[[@as string]]
  end
  content.menuSurface = menuSurface
  content.menuKinds = stageKinds
  content.menuFocusId = focusId
  return content
end

-- The controls-pane input edge: outside presses dismiss only dismissible
-- views; cards that hide the strip or own live call touches receive raw
-- pointer events untouched; transparent strip corners and gaps never arm a
-- target; and every other pointer/keyboard event proceeds unchanged to the
-- shell's one admitted interaction plan. Release activation is never
-- decided here.
---@param event table<string, unknown> session-inverted logical input
---@param view table<string, unknown> the shell snapshot behind this resolution
---@param plan ApplicationPlan
---@return table<string, unknown>? the shell event, or nil when consumed
local function mapControlsInput(event, view, plan)
  if event.type == "pointer_down" and event.outside == true then
    if view.dismissible == true then
      return { type = "dismiss" }
    end
    return nil
  end
  if type(event.x) ~= "number" or type(event.y) ~= "number" then
    return event
  end
  local child = view.child
  if
    type(child) == "table" and (child --[[@as table<string, unknown>]]).stripHidden == true
  then
    return event
  end
  if view.tab == "phone" then
    local callPointers = view.callPointers
    if
      type(callPointers) == "table"
      and event.pointerId ~= nil
      and callPointers[event.pointerId] == true
      and (event.type == "pointer_down" or event.type == "pointer_move" or event.type == "pointer_up")
    then
      return event
    end
    local busy = type(child) == "table" and (child --[[@as table<string, unknown>]]).busy == true
    if busy and (event.type == "pointer_down" or event.type == "pointer_move" or event.type == "pointer_up") then
      return event
    end
  end
  local content = assert(plan.content, "the companion plan carries its slot geometry")
  assert(type(content) == "table" and type(content.slots) == "table", "the companion plan carries its slots")
  local slots = content.slots --[[@as table]]
  if event.type == "pointer_down" then
    if view.entered ~= true then
      if event.y >= STRIP_TOP and event.y < STRIP_BOTTOM then
        return slotTabAt(slots, event.x, event.y) ~= nil and event or nil
      end
      -- Content touches pass through: the shell leaves its switch zone
      -- silently and the card receives the touch, like the source.
      return event
    end
    if event.y >= STRIP_TOP and event.y < STRIP_BOTTOM then
      return slotTabAt(slots, event.x, event.y) ~= nil and event or nil
    end
  end
  return event
end

---@param resources table<string, unknown> borrowed host collaborators
---@param view table<string, unknown> the shell snapshot
---@param plan ApplicationPlan
local function renderGear(resources, view, plan)
  PokegearRenderer.draw(resources, view, plan)
end

---@param placement table<string, unknown>
---@return table<string, unknown>
local function copyPlacement(placement)
  assert(type(placement) == "table", "pair plans carry resolved placements")
  return placement
end

-- One matched two-pane plan over helper-fitted placements: information is
-- never interactive, controls always is.
---@param geometry ApplicationLayout.Geometry
---@param inputKey string
---@param assets table<string, unknown>
---@param skin integer
---@param view table<string, unknown>
---@return ApplicationPlan
local function pairPlan(geometry, inputKey, assets, skin, view)
  local information = copyPlacement(assert(geometry.placements[INFORMATION_NATIVE.id], "a pair places information"))
  local controls = copyPlacement(assert(geometry.placements[CONTROLS_NATIVE.id], "a pair places controls"))
  return {
    panes = {
      { id = INFORMATION_NATIVE.id, placement = information, interactive = false },
      { id = CONTROLS_NATIVE.id, placement = controls, interactive = true },
    },
    frames = geometry.frames or {},
    content = shellContent(assets, skin, view),
    inputKey = inputKey,
    render = renderGear,
    mapInput = mapControlsInput,
  }
end

---@param assets table<string, unknown>
---@param skin integer
---@param inputKey string
---@param view table<string, unknown>
---@return ApplicationPlan a valid inactive plan: no panes, no targets, dismissal still deliverable
local function inactivePlan(assets, skin, inputKey, view)
  return {
    panes = {},
    frames = {},
    content = shellContent(assets, skin, view),
    inputKey = inputKey,
    render = renderGear,
    mapInput = mapControlsInput,
  }
end

---@param view table<string, unknown>
---@return table<string, unknown> assets
---@return integer skin
local function resolveInputs(view)
  local assets = assert(view.assets, "companion resolution needs its borrowed asset family")
  assert(type(assets) == "table", "companion resolution borrows its asset family")
  local skin = view.skin
  assert(type(skin) == "number" and skin % 1 == 0 and skin >= 0 and skin <= 5, "companion resolution needs its skin")
  return assets, --[[@as table<string, unknown>]]
    skin
end

-- One-display fractional fallback: the complete pair envelope drawn with
-- fractional downscale and zero crop, so every control stays reachable
-- below unit scale. Origins stay exact so the pointer inverse matches the
-- drawn target.
---@param context ApplicationLayout.Context
---@param horizontal boolean
---@param inputKey string
---@param assets table<string, unknown>
---@param skin integer
---@param view table<string, unknown>
---@return ApplicationPlan
local function fractionalPair(context, horizontal, inputKey, assets, skin, view)
  local primary = assert(context.primary, "fractional pair resolution requires its primary surface")
  local usable = ApplicationLayout.usableBounds(primary.surface)
  if usable == nil then
    return inactivePlan(assets, skin, inputKey, view)
  end
  local envelopeWidth = horizontal and 512 or 256
  local envelopeHeight = horizontal and 192 or 384
  local scale = math.min(usable.width / envelopeWidth, usable.height / envelopeHeight)
  assert(scale > 0, "fractional pair resolution requires drawable space")
  local originX = usable.x + (usable.width - envelopeWidth * scale) / 2
  local originY = usable.y + (usable.height - envelopeHeight * scale) / 2
  local infoRect, controlsRect
  if horizontal then
    infoRect = { x = 0, y = 0, width = 256, height = 192 }
    controlsRect = { x = 256, y = 0, width = 256, height = 192 }
  else
    infoRect = { x = 0, y = 0, width = 256, height = 192 }
    controlsRect = { x = 0, y = 192, width = 256, height = 192 }
  end
  local function placement(rect)
    return {
      frame = {
        x = originX + rect.x * scale,
        y = originY + rect.y * scale,
        width = rect.width * scale,
        height = rect.height * scale,
      },
      origin = { x = originX + rect.x * scale, y = originY + rect.y * scale },
      scale = scale,
      logicalWidth = rect.width,
      logicalHeight = rect.height,
    }
  end
  return {
    panes = {
      { id = INFORMATION_NATIVE.id, placement = placement(infoRect), interactive = false },
      { id = CONTROLS_NATIVE.id, placement = placement(controlsRect), interactive = true },
    },
    frames = {},
    content = shellContent(assets, skin, view),
    inputKey = inputKey,
    render = renderGear,
    mapInput = mapControlsInput,
  }
end

-- Physical dual: information fullscreen on the world surface, controls
-- fullscreen on the auxiliary surface, with zero overdraw so the edge
-- strip survives.
---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan
function PokegearInterface.dualDisplay(context, view)
  local assets, skin = resolveInputs(view)
  local geometry = ApplicationLayout.nativeDual(context, INFORMATION_NATIVE, CONTROLS_NATIVE, {
    upper = { maxOverdraw = ZERO_CROP, protectedRect = INFORMATION_PROTECTED },
    lower = { maxOverdraw = ZERO_CROP, protectedRect = CONTROLS_PROTECTED },
  })
  local information = geometry.placements[INFORMATION_NATIVE.id]
  local controls = geometry.placements[CONTROLS_NATIVE.id]
  if information == nil or controls == nil then
    return inactivePlan(assets, skin, "pokegear-dual-inactive", view)
  end
  return pairPlan(geometry, "pokegear-dual", assets, skin, view)
end

-- Wide single display: information left of controls at one shared integer
-- scale with no synthetic gap, fractionally downscaled only below 1x.
---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan
function PokegearInterface.wide(context, view)
  local assets, skin = resolveInputs(view)
  local geometry = ApplicationLayout.sideBySide(context, INFORMATION_NATIVE, CONTROLS_NATIVE, {})
  if geometry == nil then
    return fractionalPair(context, true, "pokegear-wide", assets, skin, view)
  end
  return pairPlan(geometry, "pokegear-wide", assets, skin, view)
end

-- Tall single display: information above controls, same fitting rules.
---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan
function PokegearInterface.tall(context, view)
  local assets, skin = resolveInputs(view)
  local geometry = ApplicationLayout.stacked(context, INFORMATION_NATIVE, CONTROLS_NATIVE, {})
  if geometry == nil then
    return fractionalPair(context, false, "pokegear-tall", assets, skin, view)
  end
  return pairPlan(geometry, "pokegear-tall", assets, skin, view)
end

-- Near-native single display: the stacked pair, a deliberate local
-- exception to single-pane near-native defaults, because phone speech and
-- radio text live on the other source surface.
---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan
function PokegearInterface.nativeLike(context, view)
  local assets, skin = resolveInputs(view)
  local geometry = ApplicationLayout.stacked(context, INFORMATION_NATIVE, CONTROLS_NATIVE, {})
  if geometry == nil then
    return fractionalPair(context, false, "pokegear-native", assets, skin, view)
  end
  return pairPlan(geometry, "pokegear-native", assets, skin, view)
end

-- The bound default resolver set: one function per display configuration.
---@return table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan>
function PokegearInterface.defaults()
  return {
    dualDisplay = PokegearInterface.dualDisplay,
    nativeLike = PokegearInterface.nativeLike,
    wide = PokegearInterface.wide,
    tall = PokegearInterface.tall,
  }
end

return PokegearInterface
