-- Constructs the app-owned Main Menu and transfers its renderer resources.

local SaveFs = require("libs.storage.src.SaveFs")
local GameSaveStore = require("libs.hgss.src.save.GameSaveStore")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local DisplayContext = require("libs.ui.src.DisplayContext")
local MainMenuRenderer = require("app.src.mainmenu.MainMenuRenderer")
local MainMenuState = require("app.src.mainmenu.MainMenuState")
local PokewalkerState = require("game.hgss.src.pokewalker.PokewalkerState")

---@class MainMenuCompositionOptions
---@field versionId string
---@field cacheFs table<string, unknown> selected epoch's installed generated view
---@field assetRuntime { decoded: table<string, unknown>, preparationQueue: table<string, unknown> } borrowed selected CPU runtime
---@field onResult fun(result: table<string, unknown>)
---@field width number?
---@field height number?
---@field pokewalkerAvailable boolean? caller-owned source reachability for the companion entry
---@field audio { playMenuCue: fun(kind: string) }? borrowed App-owned cue callback

local MainMenuComposition = {}

---@param options MainMenuCompositionOptions
---@return MainMenuState
function MainMenuComposition.new(options)
  assert(type(options) == "table", "Main Menu composition needs options")
  assert(type(options.versionId) == "string" and options.versionId ~= "", "Main Menu needs a selected version")
  assert(type(options.onResult) == "function", "Main Menu needs a result handler")
  local versionCacheFs = assert(options.cacheFs, "Main Menu needs the selected epoch's installed generated view")
  local assetRuntime = assert(options.assetRuntime, "Main Menu needs the selected CPU runtime")

  local displayContext = DisplayContext.new({})
  local saveStore = GameSaveStore.new(SaveFs.global())
  -- The companion entry is shown only against a real catalog: a caller
  -- source signal admits story-eligible saves, and a recoverable away
  -- companion admits the entry even when the source cannot depart.
  local pokewalkerAvailable = false
  do
    local ok, entries = pcall(function()
      return saveStore:listMetadata()
    end)
    if ok and type(entries) == "table" then
      for _, entry in ipairs(entries) do
        if entry.error == nil and type(entry.saveId) == "string" then
          local loadOk, record = pcall(function()
            return saveStore:load(entry.saveId)
          end)
          if loadOk and type(record) == "table" then
            -- A malformed walker bucket degrades this save's companion
            -- entry; it must never fault menu construction.
            local restoreOk, bucket = pcall(PokewalkerState.restore, record.pokewalker)
            local hasActive = restoreOk and type(bucket) == "table" and bucket:active() ~= nil or false
            if hasActive or (options.pokewalkerAvailable == true and PokewalkerState.storyEligible(record)) then
              pokewalkerAvailable = true
              break
            end
          end
        end
      end
    end
  end
  -- The menu stages its own standalone GPU image owner over the shared CPU
  -- runtime: the menu lifetime never overlaps field ownership, so no GPU pool
  -- is shared or handed off, while the decoded residency stays selected-owned.
  local imagePool = ImageAssetPool.new(versionCacheFs, {
    queue = assetRuntime.preparationQueue,
    decoded = assetRuntime.decoded,
  })
  local text = FieldTextRenderer.new({ cacheFs = versionCacheFs, imagePool = imagePool })
  local rendererOk, rendererOrError = pcall(MainMenuRenderer.new, {
    text = text,
    versionId = options.versionId,
    imagePool = imagePool,
    ownsImagePool = imagePool ~= nil,
  })
  if not rendererOk then
    pcall(function()
      text:release()
    end)
    if imagePool ~= nil then
      pcall(imagePool.dispose, imagePool)
    end
    error(rendererOrError, 0)
  end
  local renderer = assert(rendererOrError)

  local stateOk, stateOrError = pcall(MainMenuState.new, {
    saveStore = saveStore,
    readyVersions = { options.versionId },
    width = options.width,
    height = options.height,
    renderer = renderer,
    onResult = options.onResult,
    pokewalkerAvailable = pokewalkerAvailable,
    audio = options.audio,
    displayContext = displayContext,
  })
  if not stateOk then
    pcall(function()
      renderer:dispose()
    end)
    error(stateOrError, 0)
  end
  return assert(stateOrError)
end

return MainMenuComposition
