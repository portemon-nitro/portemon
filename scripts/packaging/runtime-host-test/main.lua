function love.load()
  assert(love.filesystem.createDirectory("runtime-host-tests"))
  love.event.quit(0)
end
