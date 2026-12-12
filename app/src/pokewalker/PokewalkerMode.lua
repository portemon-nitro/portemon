-- The standalone companion route: enumerates actionable saves across the
-- installed versions, skips the picker for a single save, resumes the
-- last selection from a shortcut, and composes the shared companion
-- screen over an offline session for the chosen save. Opening the route
-- writes nothing; only the session's own confirmed transfers publish.
-- A save is actionable only when its record loads, its script state is
-- quiescent (the offline session assumes a store-normalized record), and
-- the save is story-eligible or already has a companion away — the same
-- predicates the session itself enforces.

local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local MenuSurface = require("libs.ui.src.MenuSurface")
local HgssInputBindings = require("libs.hgss.src.ui.HgssInputBindings")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local GameVersion = require("romdump.src.source.GameVersion")
local MonCache = require("libs.assets.src.MonCache")
local MonCatalog = require("libs.mons.src.MonCatalog")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local PokewalkerComposition = require("game.hgss.src.pokewalker.PokewalkerComposition")
local PokewalkerSession = require("game.hgss.src.pokewalker.PokewalkerSession")
local PokewalkerState = require("game.hgss.src.pokewalker.PokewalkerState")
local ScriptSave = require("libs.script.src.ScriptSave")

---@class PokewalkerModeSaveEntry
---@field saveId string
---@field versionId string?
---@field playerName string?
---@field actionable boolean
---@field active boolean
---@field error string?

---@class PokewalkerModeStore
---@field listMetadata fun(self: PokewalkerModeStore): table[]
---@field load fun(self: PokewalkerModeStore, saveId: string): table<string, unknown>|nil, Errors.Error?
---@field save fun(self: PokewalkerModeStore, record: table<string, unknown>): boolean
---@field publishFirst fun(self: PokewalkerModeStore, record: table<string, unknown>): boolean
---@field reserve fun(self: PokewalkerModeStore): string

---@class PokewalkerModeOptions
---@field versionId string origin selected version
---@field cacheFs table<string, unknown> origin version's installed generated view
---@field assetRuntime table<string, unknown>? borrowed selected CPU runtime
---@field store PokewalkerModeStore the global save store facade
---@field stepSource PokewalkerStepSource? borrowed installation step source
---@field nativeWalker table<string, unknown>? borrowed native shortcut adapter
---@field origin string? "title"|"shortcut"
---@field lastSelectedSaveId string?
---@field provisionVersion fun(versionId: string): (table<string, unknown>?, table<string, unknown>?)?
---@field onSelection fun(saveId: string)?
---@field width number?
---@field height number?
---@field audio { playMenuCue: fun(kind: string) }? borrowed cue callback for the standalone screen
---@field onResult fun(result: table<string, unknown>)

---@class PokewalkerMode
---@field private _versionId string
---@field private _cacheFs table<string, unknown>
---@field private _assetRuntime table<string, unknown>?
---@field private _loadedVersionId string
---@field private _store PokewalkerModeStore
---@field private _stepSource PokewalkerStepSource?
---@field private _nativeWalker table<string, unknown>?
---@field private _origin string
---@field private _provisionVersion fun(versionId: string): (table<string, unknown>?, table<string, unknown>?)?
---@field private _onSelection fun(saveId: string)?
---@field private _width number
---@field private _height number
---@field private _onResult fun(result: table<string, unknown>)
---@field private _entries PokewalkerModeSaveEntry[]
---@field private _saveId string?
---@field private _sessionStarted boolean
---@field private _screen table<string, unknown>?
---@field private _session table<string, unknown>?
---@field private _error string?
---@field private _closed boolean
---@field private _resultSent boolean
---@field private _lastSelectedSaveId string?
---@field private _pickerFocus string?
---@field private _audio { playMenuCue: fun(kind: string) }?
---@field private _pickerPool table<string, unknown>?
---@field private _pickerText table<string, unknown>?
---@field private _pickerPlan MenuSurface.Plan?
local PokewalkerMode = {}
PokewalkerMode.__index = PokewalkerMode

---@param cacheFs table<string, unknown>
---@return table<string, unknown> the offline session context for one version
local function contextFor(cacheFs)
  local monRoot = MonCache.loadCatalog(cacheFs)
  local itemCatalog = ItemCatalog.new(ItemCache.loadCatalog(cacheFs))
  local catalog = MonCatalog.new(monRoot, itemCatalog)
  return {
    language = monRoot.version.language,
    charmap = FieldFontLoader.load(cacheFs).charmap,
    monCatalog = catalog,
    catalog = catalog,
  }
end

---@return PokewalkerModeSaveEntry[]
function PokewalkerMode:_enumerate()
  local entries = {}
  local ok, metadata = pcall(function()
    return self._store:listMetadata()
  end)
  if not ok or type(metadata) ~= "table" then
    return entries
  end
  for _, entry in ipairs(metadata) do
    local saveId = entry.saveId
    if type(saveId) == "string" and saveId ~= "" then
      local item = {
        saveId = saveId,
        versionId = type(entry.versionId) == "string" and entry.versionId or nil,
        actionable = false,
        active = false,
      }
      local profile = type(entry.playerData) == "table" and entry.playerData.profile or nil
      if type(profile) == "table" and type(profile.name) == "string" then
        item.playerName = profile.name
      end
      if entry.error ~= nil then
        item.error = "Save data unavailable"
      elseif item.versionId == nil or GameVersion.VERSIONS[item.versionId] == nil then
        item.error = "Save version unavailable"
      else
        local loadOk, record = pcall(function()
          return self._store:load(saveId)
        end)
        if not loadOk or type(record) ~= "table" then
          item.error = "Save data unavailable"
        else
          local shaped = record --[[@as table<string, unknown>]]
          if type(shaped.versionId) == "string" then
            item.versionId = shaped.versionId
          end
          local restoreOk, bucket = pcall(PokewalkerState.restore, shaped.pokewalker)
          if not restoreOk or type(bucket) ~= "table" or type(bucket.active) ~= "function" then
            item.error = "Save data unavailable"
          else
            item.active = bucket:active() ~= nil
            if not ScriptSave.isQuiescent(shaped.scripts) then
              item.error = "Save at a stable point before using the companion"
            elseif PokewalkerState.storyEligible(shaped) or item.active then
              item.actionable = true
            else
              item.error = "Not yet eligible for the companion"
            end
          end
        end
      end
      entries[#entries + 1] = item
    end
  end
  return entries
end

---@return PokewalkerModeSaveEntry[]
function PokewalkerMode:_actionable()
  local actionable = {}
  for _, entry in ipairs(self._entries) do
    if entry.actionable then
      actionable[#actionable + 1] = entry
    end
  end
  return actionable
end

---@param saveId string
---@return PokewalkerModeSaveEntry?
function PokewalkerMode:_entryFor(saveId)
  for _, entry in ipairs(self._entries) do
    if entry.saveId == saveId and entry.actionable then
      return entry
    end
  end
  return nil
end

---@param entry PokewalkerModeSaveEntry
---@return boolean opened
function PokewalkerMode:_openEntry(entry)
  local versionId = assert(entry.versionId, "an actionable save names its version")
  local cacheFs, assetRuntime = self._cacheFs, self._assetRuntime
  if versionId ~= self._versionId and self._provisionVersion ~= nil then
    local ok, providedCache, providedRuntime = pcall(self._provisionVersion, versionId)
    if ok and providedCache ~= nil then
      cacheFs, assetRuntime = providedCache, providedRuntime
    end
  end
  -- A matching provisioned cache wins when supplied; otherwise the
  -- available cache serves the save, whose own version identity above
  -- stays the routing identity for the opened session.
  local ok, sessionOrError = pcall(function()
    return PokewalkerSession.openOffline({
      store = self._store --[[@as PokewalkerSaveStore]],
      saveId = entry.saveId,
      context = contextFor(cacheFs),
      stepSource = assert(self._stepSource, "the standalone route requires the step source"),
      courses = PokewalkerCache.loadCatalog(cacheFs).courses,
    })
  end)
  if not ok then
    self._error = tostring(sessionOrError)
    return false
  end
  self:_closeScreen()
  self._session = sessionOrError --[[@as table<string, unknown>]]
  self._loadedVersionId = versionId
  self._saveId = entry.saveId
  self._lastSelectedSaveId = entry.saveId
  self._error = nil
  self._screen = PokewalkerComposition.open({
    versionId = versionId,
    cacheFs = cacheFs,
    assetRuntime = assetRuntime,
    session = sessionOrError,
    stepSource = self._stepSource,
    nativeWalker = self._nativeWalker,
    origin = self._origin,
    width = self._width,
    height = self._height,
    audio = self._audio,
    onResult = function(result)
      if result.kind == "main_menu" then
        self:close()
      end
    end,
  })
  if self._onSelection ~= nil then
    self._onSelection(entry.saveId)
  end
  return true
end

function PokewalkerMode:_closeScreen()
  if self._screen ~= nil then
    local screen = self._screen --[[@as table<string, unknown>]]
    if type(screen.dispose) == "function" then
      screen:dispose()
    end
    self._screen = nil
  end
  if self._session ~= nil then
    local session = self._session --[[@as table<string, unknown>]]
    if type(session.close) == "function" then
      session:close()
    end
    self._session = nil
  end
end

---@param opts PokewalkerModeOptions
---@return PokewalkerMode
function PokewalkerMode.new(opts)
  assert(type(opts) == "table", "the companion route requires options")
  assert(type(opts.versionId) == "string" and opts.versionId ~= "", "the companion route needs its origin version")
  assert(opts.cacheFs ~= nil, "the companion route needs the selected generated view")
  assert(
    type(opts.store) == "table" and type(opts.store.listMetadata) == "function",
    "the companion route needs the save store"
  )
  assert(type(opts.onResult) == "function", "the companion route needs its result handler")
  local self = setmetatable({
    _versionId = opts.versionId,
    _cacheFs = opts.cacheFs,
    _assetRuntime = opts.assetRuntime,
    _loadedVersionId = opts.versionId,
    _store = opts.store,
    _stepSource = opts.stepSource,
    _nativeWalker = opts.nativeWalker,
    _origin = opts.origin or "title",
    _provisionVersion = opts.provisionVersion,
    _onSelection = opts.onSelection,
    _width = opts.width or 640,
    _height = opts.height or 480,
    _onResult = opts.onResult,
    _audio = opts.audio,
    _pickerPool = nil,
    _pickerText = nil,
    _pickerPlan = nil,
    _entries = {},
    _saveId = nil,
    _sessionStarted = false,
    _screen = nil,
    _session = nil,
    _error = nil,
    _closed = false,
    _resultSent = false,
    _lastSelectedSaveId = opts.lastSelectedSaveId,
  }, PokewalkerMode)
  self._entries = self:_enumerate()
  -- Picker focus is Mode state: it starts on the last-selected
  -- actionable save (else the first actionable, else the first save)
  -- and every navigation below moves this stored identity, never a
  -- detached view copy.
  do
    local focused = nil
    if self._lastSelectedSaveId ~= nil and self:_entryFor(self._lastSelectedSaveId) ~= nil then
      focused = self._lastSelectedSaveId
    end
    if focused == nil then
      local actionableNow = self:_actionable()
      focused = actionableNow[1] ~= nil and actionableNow[1].saveId or nil
    end
    if focused == nil and self._entries[1] ~= nil then
      focused = self._entries[1].saveId
    end
    self._pickerFocus = focused
  end
  local actionable = self:_actionable()
  if #actionable == 1 then
    self:_openEntry(actionable[1])
  elseif #actionable > 1 and self._origin == "shortcut" and self._lastSelectedSaveId ~= nil then
    local entry = self:_entryFor(self._lastSelectedSaveId)
    if entry ~= nil then
      self:_openEntry(entry)
    end
  end
  return self
end

---@return table<string, unknown> the published route view
function PokewalkerMode:view()
  if self._screen ~= nil then
    local screen = self._screen --[[@as table<string, unknown>]]
    local status = screen:status()
    status.saveId = self._saveId
    status.versionId = self._loadedVersionId
    status.picker = nil
    status.lastSelectedSaveId = self._lastSelectedSaveId
    return status
  end
  local picker = {}
  for _, entry in ipairs(self._entries) do
    picker[#picker + 1] = {
      saveId = entry.saveId,
      versionId = entry.versionId,
      playerName = entry.playerName,
      actionable = entry.actionable,
      active = entry.active,
      error = entry.error,
      focused = entry.saveId == (self._pickerFocus or self._lastSelectedSaveId) or nil,
    }
  end
  return {
    saveId = self._saveId,
    versionId = self._loadedVersionId,
    picker = picker,
    error = self._error,
    lastSelectedSaveId = self._lastSelectedSaveId,
    origin = self._origin,
  }
end

---@return table<string, unknown>
function PokewalkerMode:status()
  return self:view()
end

---@param saveId string
function PokewalkerMode:select(saveId)
  if self._closed then
    return
  end
  local entry = self:_entryFor(saveId)
  if entry == nil then
    self._error = "That save cannot use the companion"
    return
  end
  self:_openEntry(entry)
end

---@return string?
function PokewalkerMode:selectedSaveId()
  return self._saveId
end

-- The state-protocol surface the App drives: fixed ticks and drawn
-- frames forward to the composed screen; the picker forwards keyboard
-- selection through the same semantic actions.
---@param events table<string, unknown>[]
function PokewalkerMode:updateFixed(events)
  if self._screen ~= nil then
    self._screen:updateFixed(events)
  end
end

---@param dt number?
function PokewalkerMode:update(dt)
  local _ = dt
  if self._screen ~= nil then
    self._screen:updateFixed({})
  end
end

-- The picker is drawn from one admitted MenuSurface plan: row rects
-- are the hit authority for pointer selection and the paint authority
-- for the drawn rows. Focus identity stays Mode state (see new()).
---@return MenuSurface.Plan? the picker plan while no screen is open
function PokewalkerMode:pickerPlan()
  if self._screen ~= nil or self._closed then
    return nil
  end
  local children = {}
  local rowH = 36
  local top = 56
  local fullRect = { x = 0, y = 0, width = self._width, height = self._height }
  children[#children + 1] = MenuSurface.fill({
    layer = "rows",
    rect = fullRect,
    color = { r = 0.85, g = 0.88, b = 0.82, a = 1 },
  })
  children[#children + 1] = MenuSurface.text({
    layer = "rows",
    value = "CHOOSE A SAVE",
    role = "ui",
    placement = {
      mode = "box",
      box = {
        x = 16,
        y = 16,
        width = self._width - 32,
        height = 24,
        alignment = "left",
        textX = 0,
        textY = 0,
      },
      alignment = "left",
    },
  })
  for index, entry in ipairs(self._entries) do
    local rect = { x = 16, y = top + (index - 1) * (rowH + 4), width = math.max(1, self._width - 32), height = rowH }
    local focused = entry.saveId == (self._pickerFocus or self._lastSelectedSaveId)
    local face = focused and { r = 0.95, g = 0.9, b = 0.6, a = 1 } or { r = 0.92, g = 0.94, b = 0.9, a = 1 }
    local label = entry.playerName or entry.saveId
    if entry.versionId ~= nil then
      label = label .. " - " .. entry.versionId
    end
    if not entry.actionable then
      label = label .. " - " .. tostring(entry.error or "Unavailable")
    elseif entry.active then
      label = label .. " - companion away"
    end
    children[#children + 1] = MenuSurface.control({
      id = "save:" .. entry.saveId,
      layer = "rows",
      rect = rect,
      action = { kind = "select_mon", box = 0, slot = 0, saveId = entry.saveId },
      focusable = true,
      children = {
        MenuSurface.fill({ layer = "rows", rect = rect, color = face }),
        MenuSurface.text({
          layer = "rows",
          value = label,
          role = "ui",
          placement = {
            mode = "box",
            box = {
              x = rect.x + 6,
              y = rect.y + 8,
              width = rect.width - 12,
              height = 20,
              alignment = "left",
              textX = 0,
              textY = 0,
            },
            alignment = "left",
          },
        }),
      },
    })
  end
  if self._error ~= nil then
    children[#children + 1] = MenuSurface.text({
      layer = "rows",
      value = self._error,
      role = "ui",
      placement = {
        mode = "box",
        box = {
          x = 16,
          y = top + #self._entries * (rowH + 4) + 4,
          width = self._width - 32,
          height = 20,
          alignment = "left",
          textX = 0,
          textY = 0,
        },
        alignment = "left",
      },
    })
  end
  self._pickerPlan = MenuSurface.build({ "rows" }, MenuSurface.group({ children = children }), {
    textRoles = { ui = true },
  })
  return self._pickerPlan
end

function PokewalkerMode:_ensurePickerText()
  if self._pickerText ~= nil or self._pickerPool ~= nil then
    return
  end
  local runtime = self._assetRuntime
  if runtime == nil or type(runtime.preparationQueue) ~= "table" or type(runtime.decoded) ~= "table" then
    return
  end
  local okPool, pool = pcall(ImageAssetPool.new, self._cacheFs, {
    queue = runtime.preparationQueue,
    decoded = runtime.decoded,
  })
  if not okPool then
    return
  end
  self._pickerPool = pool
  local okText, text = pcall(FieldTextRenderer.new, { cacheFs = self._cacheFs, imagePool = pool })
  if okText then
    self._pickerText = text
  end
end

function PokewalkerMode:draw()
  if self._screen ~= nil then
    self._screen:draw(nil, nil)
    return
  end
  if self._closed then
    return
  end
  local graphics = type(_G.love) == "table" and _G.love.graphics or nil
  if graphics == nil or type(graphics.rectangle) ~= "function" then
    return
  end
  self:_ensurePickerText()
  local plan = self:pickerPlan()
  if plan == nil then
    return
  end
  local text = self._pickerText
  MenuSurface.draw(plan, {
    fill = function(op)
      local tint = op.color
      graphics.setColor(tint.r, tint.g, tint.b, tint.a)
      graphics.rectangle("fill", op.rect.x, op.rect.y, op.rect.width, op.rect.height)
    end,
    text = function(op)
      if text == nil or type(text.drawText) ~= "function" then
        return
      end
      local box = type(op.placement) == "table" and op.placement.box or nil
      if type(box) == "table" then
        pcall(function()
          text:drawText(op.value, math.floor(box.x), math.floor(box.y))
        end)
      end
    end,
  })
  if type(graphics.setColor) == "function" then
    graphics.setColor(1, 1, 1, 1)
  end
end

---@param key string
function PokewalkerMode:keypressed(key)
  if self._closed then
    return
  end
  if HgssInputBindings.isCancelKey(key) then
    if self._screen ~= nil then
      self._screen:updateFixed({ { type = "cancel" } })
    else
      self:close()
    end
    return
  end
  if self._screen ~= nil then
    if key == "up" or key == "down" or key == "left" or key == "right" then
      self._screen:updateFixed({ { type = "navigate", direction = key } })
    elseif HgssInputBindings.isActionKey(key) then
      self._screen:updateFixed({ { type = "confirm" } })
    end
    return
  end
  -- Picker keyboard: up/down move the stored picker focus, confirm
  -- selects the focused actionable entry or explains why not.
  if key == "up" or key == "down" then
    if #self._entries > 0 then
      local index = 1
      for position, entry in ipairs(self._entries) do
        if entry.saveId == self._pickerFocus then
          index = position
          break
        end
      end
      if key == "down" then
        index = math.min(#self._entries, index + 1)
      else
        index = math.max(1, index - 1)
      end
      self._pickerFocus = self._entries[index].saveId
      self._error = nil
    end
  elseif HgssInputBindings.isActionKey(key) then
    local target = self._pickerFocus
    if target ~= nil then
      for _, entry in ipairs(self._entries) do
        if entry.saveId == target then
          if entry.actionable then
            self:select(entry.saveId)
          else
            self._error = entry.error or "That save cannot use the companion"
          end
          return
        end
      end
    end
  end
end

---@param x number
---@param y number
---@param button number
function PokewalkerMode:mousepressed(x, y, button)
  if button ~= 1 then
    return
  end
  if self._screen ~= nil then
    self._screen:updateFixed({ { type = "pointer_down", pointerId = "mouse:1", x = x, y = y } })
    return
  end
  if self._closed then
    return
  end
  local plan = self:pickerPlan()
  if plan == nil then
    return
  end
  local target = MenuSurface.hitTest(plan, x, y)
  if target == nil then
    return
  end
  local action = target.action
  if type(action) == "table" and type(action.saveId) == "string" then
    self._pickerFocus = action.saveId
    local entry = self:_entryFor(action.saveId)
    if entry ~= nil then
      self:select(action.saveId)
    else
      for _, candidate in ipairs(self._entries) do
        if candidate.saveId == action.saveId then
          self._error = candidate.error or "That save cannot use the companion"
        end
      end
    end
  end
end

-- The matching release ends the contact the published host plan
-- captures on press; without it no later press can map.
---@param x number
---@param y number
---@param button number
function PokewalkerMode:mousereleased(x, y, button)
  if button ~= 1 or self._screen == nil then
    return
  end
  self._screen:updateFixed({ { type = "pointer_up", pointerId = "mouse:1", x = x, y = y } })
end

---@param width number
---@param height number
function PokewalkerMode:resize(width, height)
  self._width, self._height = width, height
  if self._screen ~= nil and type(self._screen.resize) == "function" then
    self._screen:resize(width, height)
  end
end

function PokewalkerMode:_releasePickerText()
  if self._pickerText ~= nil and type(self._pickerText.release) == "function" then
    pcall(function()
      self._pickerText:release()
    end)
  end
  self._pickerText = nil
  if self._pickerPool ~= nil and type(self._pickerPool.dispose) == "function" then
    pcall(function()
      self._pickerPool:dispose()
    end)
  end
  self._pickerPool = nil
end

function PokewalkerMode:close()
  if self._closed then
    return
  end
  self._closed = true
  self:_releasePickerText()
  self:_closeScreen()
  if not self._resultSent then
    self._resultSent = true
    self._onResult({ kind = "main_menu" })
  end
end

function PokewalkerMode:dispose()
  if self._closed then
    return
  end
  self._closed = true
  self:_releasePickerText()
  self:_closeScreen()
end

return PokewalkerMode
