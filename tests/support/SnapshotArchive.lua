-- Test helper: recursive removal inside the LÖVE save directory.

local SnapshotArchive = {}

---@param path string
function SnapshotArchive.removeTree(path)
  local info = love.filesystem.getInfo(path)
  if info == nil then
    return
  end
  if info.type == "directory" then
    for _, item in ipairs(love.filesystem.getDirectoryItems(path)) do
      SnapshotArchive.removeTree(path .. "/" .. item)
    end
  end
  love.filesystem.remove(path)
end

return SnapshotArchive
