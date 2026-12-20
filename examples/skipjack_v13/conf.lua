function love.conf(t)
  local chunk = love.filesystem.load("game/conf.lua")
  chunk(t)
  t.identity = "skipjack-v13"
end
