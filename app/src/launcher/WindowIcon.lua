-- Applies the shared product master as the host window/task-switcher icon.
-- Source checkouts read the master from disk; fused release shells already
-- carry their own native icons and ship no branding art, so a missing master
-- leaves the host icon untouched instead of failing the boot.

local LauncherAssets = require("app.src.launcher.LauncherAssets")

local WINDOW_ICON_PATH = "assets/branding/icon.png"

local WindowIcon = {}

WindowIcon.PATH = WINDOW_ICON_PATH

---@return boolean applied
function WindowIcon.apply()
  local data = LauncherAssets.read(WINDOW_ICON_PATH)
  if data == nil then
    return false
  end
  local decodedOk, imageData = pcall(love.image.newImageData, data)
  data:release()
  if not decodedOk or imageData == nil then
    return false
  end
  local iconOk = pcall(love.window.setIcon, imageData)
  imageData:release()
  return iconOk
end

return WindowIcon
