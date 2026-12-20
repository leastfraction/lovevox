-- examples/skipjack_v13 : Skipjack ported to lovevox v1.3 (D0-D5). The game itself lives in game/.
-- It uses the repository's own sunvox.lua and sunvox/ instead of a vendored copy.
-- Run from the repository root:  love examples/skipjack_v13 [--check | --live-check]
local base = love.filesystem.getSourceBaseDirectory() or "."
local src = love.filesystem.getSource and love.filesystem.getSource() or "."
for _, r in ipairs({ base .. "/..", base .. "/../..", base .. "/../../..", base,
    src .. "/../..", src .. "/../../..", "../..", "../../.." }) do
  package.path = r .. "/?.lua;" .. r .. "/?/init.lua;" .. package.path
end
-- game modules live in game/: look there too (require "pixel" -> game/pixel.lua)
local loaders = package.loaders or package.searchers
table.insert(loaders, 2, function(name)
  local rel = name:gsub("%.", "/") .. ".lua"
  for _, prefix in ipairs({ "game/", "examples/skipjack_v13/game/" }) do
    if love.filesystem.getInfo(prefix .. rel) then return love.filesystem.load(prefix .. rel) end
  end
  return "\n\tno file 'game/" .. rel .. "'"
end)
local path = love.filesystem.getInfo("game/main.lua") and "game/main.lua" or "examples/skipjack_v13/game/main.lua"
return love.filesystem.load(path)(...)
