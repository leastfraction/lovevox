function love.conf(t)
  local prev = love.conf
  local chunk = assert(love.filesystem.load("game/conf.lua"))
  chunk()
  if love.conf and love.conf ~= prev then love.conf(t) end
  t.identity = "skipjack-v13"
end
