local lldebugger
if arg[2] == "debug" then
	lldebugger = require("lldebugger")
	lldebugger.start()
end

for _, item in pairs(love.filesystem.getDirectoryItems("core")) do
	if item:find("%.lua$") then
		require("core." .. item:sub(1, -5))
	end
end

require("src.water")

local love_errorhandler = love.errorhandler

function love.errorhandler(msg)
	if lldebugger then
		error(msg, 2)
	else
		return love_errorhandler(msg)
	end
end