love.graphics.setDefaultFilter("nearest", "nearest")

local remap = require("lib.remap")
local GNUI = require("lib.GNUI")
local screen = GNUI.getScreen()
local utils = require("lib.GNUI.utils")
love.keyboard.setKeyRepeat(true)

local GUI_SCALE = 2
local SIDEBAR_WIDTH = 350
--──── WATER CONFIG ────────────────────────────────────────────--

local SIM_AREA = vec(1024, 768)
local SIM_CELL_SIZE = 16
local SIM_SIZE = (SIM_AREA / SIM_CELL_SIZE):floor(1)

local WATER_COLOR = vectors.hexToRGB("#00695B")
local FOAM_COLOR = vectors.hexToRGB("#1DECEC")

local GRAVITY = vec(0, 1000)

local SUBSTEP_COUNT = 25
local PIC_FLIP = 0.95
local PARTICLE_COUNT = 2 -- this is actually a lie, this gets powered by 2
local OVERRELAX = 1.9
local COMPENSATE_DRIFT = true
local PARTICLE_RADIUS_RATIO = 0.3
local PARTICLE_RADIUS = PARTICLE_RADIUS_RATIO * SIM_CELL_SIZE
local DRIFT_STIFFNESS = 1.0
local REST_DENSITY = 0
local MAX_POINT_PUSH = 1
local SIM_PAUSED = false

local DEBUG_ARROW_PARTICLES = false
local DEBUG_ARROW_CELLS = false

local ACTIVE_TOOL = "move" -- "add" | "remove" | "move" | "grab" | "addWall" | "removeWall"
local TOOL_RADIUS = 48
local TOOL_STRENGTH = 12
local MOUSE_X, MOUSE_Y = 0, 0
local LAST_MOUSE_X, LAST_MOUSE_Y = 0, 0
local MOUSE_DOWN_IN_SIM = false
local TOOL_COLORS = {
	add = { 0.2, 0.9, 1.0 },
	remove = { 1.0, 0.35, 0.35 },
	move = { 0.4, 1.0, 0.5 },
	grab = { 1.0, 0.85, 0.3 },
	addWall = { 0.75, 0.75, 0.75 },
	removeWall = { 1.0, 0.6, 0.25 },
}

--──── END OF WATER CONFIG ────────────────────────────────────────────--

love.window.setMode(SIM_AREA.x + SIDEBAR_WIDTH, SIM_AREA.y)
love.keyboard.setKeyRepeat(true)

local _DIST_CHECK_RADIUS = (PARTICLE_RADIUS * 2) ^ 2

local CELLS_OLD = {}
local CELLS = {}

---@type {pos: Vector2, vel: Vector2}[]
local PARTICLES = {}

local GRID_CANVAS
local CIRCLE_SCALE = 2
local CIRCLE_SIZE
local CIRCLE_HALF
local PARTICLE_TEX
local PARTICLE_BATCH
local PARTICLE_BATCH_CAP = 0
local panel

local function snapShotCells()
	for x = 1, SIM_SIZE.x, 1 do
		for y = 1, SIM_SIZE.y, 1 do
			local cell = CELLS_OLD[x][y]
			cell.vel:set(CELLS[x][y].vel)
			cell.wx = 0
			cell.wy = 0
		end
	end
end

local function resetCells()
	for x = 1, SIM_SIZE.x, 1 do
		for y = 1, SIM_SIZE.y, 1 do
			local cell = CELLS[x][y]
			cell.vel:set(0, 0)
			cell.wx = 0
			cell.wy = 0
			cell.f = 0
			cell.density = 0
			cell.p = {}
			cell.pc = 0
		end
	end
end

local function rebuildGridCanvas()
	GRID_CANVAS = love.graphics.newCanvas(SIM_SIZE.x * SIM_CELL_SIZE, SIM_SIZE.y * SIM_CELL_SIZE)
	love.graphics.setCanvas(GRID_CANVAS)
	love.graphics.clear(0, 0, 0, 0)
	for x = 1, SIM_SIZE.x, 1 do
		for y = 1, SIM_SIZE.y, 1 do
			local cell = CELLS[x][y]
			if cell.s == 1 then
				love.graphics.setColor(0.3, 0.3, 1, 0.3)
			else
				love.graphics.setColor(0.5, 0.5, 0.5, 0.4)
			end
			love.graphics.rectangle(
				"fill",
				(x - 1) * SIM_CELL_SIZE + 1,
				(y - 1) * SIM_CELL_SIZE + 1,
				SIM_CELL_SIZE - 2,
				SIM_CELL_SIZE - 2
			)
		end
	end
	love.graphics.setCanvas()
	love.graphics.setColor(1, 1, 1, 1)
end

local function rebuildParticleVisuals()
	PARTICLE_RADIUS = PARTICLE_RADIUS_RATIO * SIM_CELL_SIZE
	_DIST_CHECK_RADIUS = (PARTICLE_RADIUS * 2) ^ 2
	CIRCLE_SIZE = math.ceil(PARTICLE_RADIUS * 2 * CIRCLE_SCALE) + 4
	CIRCLE_HALF = CIRCLE_SIZE * 0.5
	PARTICLE_TEX = love.graphics.newCanvas(CIRCLE_SIZE, CIRCLE_SIZE)
	love.graphics.setCanvas(PARTICLE_TEX)
	love.graphics.clear(0, 0, 0, 0)
	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.circle("fill", CIRCLE_HALF, CIRCLE_HALF, PARTICLE_RADIUS * CIRCLE_SCALE)
	love.graphics.setCanvas()
	love.graphics.setColor(1, 1, 1, 1)
	PARTICLE_BATCH_CAP = math.max(#PARTICLES + 256, 256)
	PARTICLE_BATCH = love.graphics.newSpriteBatch(PARTICLE_TEX, PARTICLE_BATCH_CAP, "stream")
end

local function ensureParticleBatchCapacity()
	if #PARTICLES > PARTICLE_BATCH_CAP then
		PARTICLE_BATCH_CAP = math.max(PARTICLE_BATCH_CAP * 2, #PARTICLES + 256)
		PARTICLE_BATCH = love.graphics.newSpriteBatch(PARTICLE_TEX, PARTICLE_BATCH_CAP, "stream")
	end
end

local function initCells()
	CELLS = {}
	CELLS_OLD = {}
	for x = 1, SIM_SIZE.x, 1 do
		CELLS[x] = {}
		CELLS_OLD[x] = {}
		for y = 1, SIM_SIZE.y, 1 do
			CELLS[x][y] = {
				vel = vec(0, 0),
				s = (x == 1 or x == SIM_SIZE.x or y == SIM_SIZE.y or y == 1) and 0 or 1,
			}
			CELLS_OLD[x][y] = {
				vel = vec(0, 0),
			}
		end
	end
	resetCells()
	rebuildGridCanvas()
end

local function fill(ax, ay, bx, by)
	for x = ax, bx, 1 do
		for y = ay, by, 1 do
			local cell = CELLS[x][y]
			if cell.s == 1 then
				cell.type = 1
				for px = 0, PARTICLE_COUNT - 1, 1 do
					for py = 0, PARTICLE_COUNT - 1, 1 do
						PARTICLES[#PARTICLES + 1] = {
							pos = vec(
								(x - (0.5 + px) / PARTICLE_COUNT) * SIM_CELL_SIZE,
								(y - (0.5 + py) / PARTICLE_COUNT) * SIM_CELL_SIZE
							),
							vel = vec(0, 0),
						}
					end
				end
			end
		end
	end
end

local function clearSim()
	PARTICLES = {}
	REST_DENSITY = 0
	resetCells()
end

local function resetSim()
	PARTICLES = {}
	REST_DENSITY = 0
	resetCells()
	local maxX = math.max(4, math.min(SIM_SIZE.x - 2, math.floor(SIM_SIZE.x / 3)))
	local maxY = math.max(4, SIM_SIZE.y - 3)
	if SIM_SIZE.x >= 5 and SIM_SIZE.y >= 5 then
		fill(4, 4, maxX, maxY)
	end
	rebuildParticleVisuals()
end

local function rebuildSim()
	SIM_SIZE = (SIM_AREA / SIM_CELL_SIZE):floor(1)
	initCells()
	resetSim()
end

local function clampParticles()
	local minX = SIM_CELL_SIZE + PARTICLE_RADIUS
	local maxX = (SIM_SIZE.x - 1) * SIM_CELL_SIZE - PARTICLE_RADIUS
	local minY = SIM_CELL_SIZE + PARTICLE_RADIUS
	local maxY = (SIM_SIZE.y - 1) * SIM_CELL_SIZE - PARTICLE_RADIUS
	local invCellSize = 1 / SIM_CELL_SIZE
	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]

		if p.pos.x <= minX then
			p.pos.x = minX
			p.vel.x = math.max(p.vel.x, 0)
		end
		if p.pos.x >= maxX then
			p.pos.x = maxX
			p.vel.x = math.min(p.vel.x, 0)
		end

		if p.pos.y <= minY then
			p.pos.y = minY
			p.vel.y = math.max(p.vel.y, 0)
		end
		if p.pos.y >= maxY then
			p.pos.y = maxY
			p.vel.y = math.min(p.vel.y, 0)
		end

		-- Push out of internal solid wall cells
		local cx = math.clamp(math.floor(p.pos.x * invCellSize) + 1, 2, SIM_SIZE.x - 1)
		local cy = math.clamp(math.floor(p.pos.y * invCellSize) + 1, 2, SIM_SIZE.y - 1)
		if CELLS[cx][cy].s == 0 then
			local cellLeft = (cx - 1) * SIM_CELL_SIZE
			local cellRight = cx * SIM_CELL_SIZE
			local cellTop = (cy - 1) * SIM_CELL_SIZE
			local cellBottom = cy * SIM_CELL_SIZE

			local bestDist = math.huge
			local bestAxis = nil
			local bestPos = nil
			local bestSign = 0

			if cx > 2 and CELLS[cx - 1][cy].s == 1 then
				local d = p.pos.x - cellLeft
				if d < bestDist then
					bestDist, bestAxis, bestPos, bestSign = d, "x", cellLeft - PARTICLE_RADIUS, -1
				end
			end
			if cx < SIM_SIZE.x - 1 and CELLS[cx + 1][cy].s == 1 then
				local d = cellRight - p.pos.x
				if d < bestDist then
					bestDist, bestAxis, bestPos, bestSign = d, "x", cellRight + PARTICLE_RADIUS, 1
				end
			end
			if cy > 2 and CELLS[cx][cy - 1].s == 1 then
				local d = p.pos.y - cellTop
				if d < bestDist then
					bestDist, bestAxis, bestPos, bestSign = d, "y", cellTop - PARTICLE_RADIUS, -1
				end
			end
			if cy < SIM_SIZE.y - 1 and CELLS[cx][cy + 1].s == 1 then
				local d = cellBottom - p.pos.y
				if d < bestDist then
					bestDist, bestAxis, bestPos, bestSign = d, "y", cellBottom + PARTICLE_RADIUS, 1
				end
			end

			if bestAxis == "x" then
				p.pos.x = math.clamp(bestPos, minX, maxX)
				if bestSign < 0 then
					p.vel.x = math.min(p.vel.x, 0)
				else
					p.vel.x = math.max(p.vel.x, 0)
				end
			elseif bestAxis == "y" then
				p.pos.y = math.clamp(bestPos, minY, maxY)
				if bestSign < 0 then
					p.vel.y = math.min(p.vel.y, 0)
				else
					p.vel.y = math.max(p.vel.y, 0)
				end
			end
		end
	end
end

initCells()
resetSim()

local function drawArrow(x, y, dx, dy)
	local dir = vec(dx, dy)
	local U = 5 * math.min(dir:length() / 16, 1)
	local tx, ty = x + dx, y + dy
	local dx, dy = dir:normalize():unpack()
	love.graphics.line({ x, y, tx, ty })
	love.graphics.polygon("fill", {
		tx - dy * U,
		ty - dx * U,

		tx + dx * U * 2,
		ty + dy * U * 2,

		tx + dy * U,
		ty + dx * U,
	})
end

--────  GUI  ────────────────────────────────────────────────────────--
GNUI.setScale(GUI_SCALE)

local stepSimulation

panel = screen:parse({
	type = "box",
	style = "opaque",
	pos = vec(SIM_AREA.x / GUI_SCALE, 0),
	size = vec(SIDEBAR_WIDTH / GUI_SCALE, SIM_AREA.y / GUI_SCALE),
	sizing = "FIXED",
	layout = "VERTICAL",
	{
		{
			sizing = { "FILL", "FIT" },
			{
				{
					type = "button",
					text = "Water Simulation",
					sizing = { "FILL", "FIT" },
					wrapText = false,
				},
			},
		},
		
				{
					layout = "HORIZONTAL",
					sizing = { "FILL", "FIT" },
					{
						{
							type = "button",
							text = "Clear",
							sizing = { "FILL", "FIT" },
							wrapText = false,
							onPressed = function()
								clearSim()
							end,
						},
						{
							type = "button",
							text = "Reset",
							sizing = { "FILL", "FIT" },
							wrapText = false,
							onPressed = function()
								resetSim()
							end,
						},
						{
							type = "button",
							text = "Step",
							sizing = { "FILL", "FIT" },
							wrapText = false,
							onPressed = function()
								SIM_PAUSED = true
								if stepSimulation then
									stepSimulation(1 / 60)
								end
							end,
						},
						{
							type = "button",
							text = "▶", --▶⏸
							size = vec(12, 0),
							sizing = { "FIXED", "FIT" },
							wrapText = false,
							onPressed = function()
								SIM_PAUSED = false
							end,
						},
						{
							type = "button",
							text = "⏸", --▶⏸
							size = vec(12, 0),
							sizing = { "FIXED", "FIT" },
							wrapText = false,
							onPressed = function()
								SIM_PAUSED = true
							end,
						},
					},
				},
		{
			name = "settingsMenu",
			sizing = { "FILL", "FILL" },
			layout = "VERTICAL",
			padding = vec(10, 0, 5, 0),
		},
		{
			sizing = { "FILL", "FIT" },
			layout = "VERTICAL",
			--
			{
				{
					layout = "VERTICAL",
					sizing = { "FILL", "FIT" },
					{
						{
							padding = vec(10,0,0,0),
							textColor=vec(0.6,0.6,0.6),
							text = "This project is an implementation of FLIP/PIC fluid written in pure lua",
							sizing = { "FILL", "FIT" },
							wrapText = true,
							onPressed = function()
								clearSim()
							end,
						},
						{
							padding = vec(10,0,0,0),
							textColor=vec(0.6,0.6,0.6),
							text = "The link bellow is my reference for this entire project, using his amazing video as my guide, while avoiding checking his project's source code",
							sizing = { "FILL", "FIT" },
							wrapText = true,
							onPressed = function()
								clearSim()
							end,
						},
						{
							type="button",
							text = "Ten Minute Phsics - How to write a FLIP water",
							wrapText = true,
							sizing = { "FILL", "FIT" },
							onPressed = function()
								love.system.openURL("www.youtube.com/watch?v=XmzBREkK8kY")
							end,
						},
						{
							type="button",
							text = "Github Repository",
							wrapText = false,
							sizing = { "FILL", "FIT" },
							onPressed = function()
								love.system.openURL("https://github.com/GN68/FLIP-water")
							end,
						},
					},
				},
			},
		},
	},
})

local menu = panel:getChild("settingsMenu")

---@param name string
---@return GNUI.Box
local function newEntry(name)
	return menu:parse({
		sizing = { "FILL", "FIT" },
		layout = "HORIZONTAL",
		{
			sizing = { "FILL", "FILL" },
			text = name,
			wrapText = false,
			textAlignment = vec(-1, 0),
		},
	})
end

---@param name string
---@param opts {value: number, min: number, max: number, step: number, onChanged: fun(v: number)}
local function newSpinBox(name, opts)
	local entry = newEntry(name)
	entry:parse({
		type = "spinBox",
		size = vec(48, 0),
		sizing = { "FIXED", "FIT" },
		value = opts.value,
		min = opts.min,
		max = opts.max,
		step = opts.step,
		onChanged = opts.onChanged,
	})
end

---@param name string
---@param checked boolean
---@param onChanged fun(v: boolean)
local function newToggle(name, checked, onChanged)
	local entry = newEntry(name)
	entry:parse({
		type = "checkbox",
		style = "default",
		sizing = { "FIT", "FIT" },
		checked = checked,
		onChanged = onChanged,
	})
end

newSpinBox("Cell Size", {
	value = SIM_CELL_SIZE,
	min = 8,
	max = 32,
	step = 1,
	onChanged = function(v)
		v = math.floor(v + 0.5)
		if v ~= SIM_CELL_SIZE then
			SIM_CELL_SIZE = v
			rebuildSim()
		end
	end,
})

newSpinBox("Particles/Cell", {
	value = PARTICLE_COUNT,
	min = 1,
	max = 4,
	step = 1,
	onChanged = function(v)
		v = math.floor(v + 0.5)
		if v ~= PARTICLE_COUNT then
			PARTICLE_COUNT = v
			resetSim()
		end
	end,
})

newSpinBox("Radius Ratio", {
	value = PARTICLE_RADIUS_RATIO,
	min = 0.1,
	max = 0.5,
	step = 0.05,
	onChanged = function(v)
		PARTICLE_RADIUS_RATIO = v
		rebuildParticleVisuals()
	end,
})

newSpinBox("Gravity Y", {
	value = GRAVITY.y,
	min = -2000,
	max = 2000,
	step = 50,
	onChanged = function(v)
		GRAVITY.y = v
	end,
})

newSpinBox("Substeps", {
	value = SUBSTEP_COUNT,
	min = 1,
	max = 80,
	step = 1,
	onChanged = function(v)
		SUBSTEP_COUNT = math.floor(v + 0.5)
	end,
})

newSpinBox("PIC/FLIP", {
	value = PIC_FLIP,
	min = 0,
	max = 1,
	step = 0.05,
	onChanged = function(v)
		PIC_FLIP = v
	end,
})

newSpinBox("Overrelax", {
	value = OVERRELAX,
	min = 1.0,
	max = 1.99,
	step = 0.05,
	onChanged = function(v)
		OVERRELAX = v
	end,
})

newSpinBox("Drift Stiff", {
	value = DRIFT_STIFFNESS,
	min = 0,
	max = 5,
	step = 0.1,
	onChanged = function(v)
		DRIFT_STIFFNESS = v
	end,
})

newSpinBox("Max Push", {
	value = MAX_POINT_PUSH,
	min = 0,
	max = 20,
	step = 1,
	onChanged = function(v)
		MAX_POINT_PUSH = math.floor(v + 0.5)
	end,
})

newToggle("Compensate Drift", COMPENSATE_DRIFT, function(v)
	COMPENSATE_DRIFT = v
end)

newToggle("Particle Arrows", DEBUG_ARROW_PARTICLES, function(v)
	DEBUG_ARROW_PARTICLES = v
end)

newToggle("Cell Arrows", DEBUG_ARROW_CELLS, function(v)
	DEBUG_ARROW_CELLS = v
end)

-- Tool selector
local toolRadiusSpinBox
local toolButtons = {}

local function selectTool(toolId)
	ACTIVE_TOOL = toolId
	for id, btn in pairs(toolButtons) do
		btn:setStyleVariant(id == toolId and "white" or "default")
	end
end

menu:parse({
	sizing = { "FILL", "FIT" },
	text = "Tools",
	wrapText = false,
	textAlignment = vec(-1, 0),
})

local function newToolRow(aId, aLabel, bId, bLabel)
	local row = menu:parse({
		sizing = { "FILL", "FIT" },
		layout = "HORIZONTAL",
	})
	toolButtons[aId] = row:parse({
		type = "button",
		text = aLabel,
		sizing = { "FILL", "FIT" },
		wrapText = false,
		onPressed = function()
			selectTool(aId)
		end,
	})
	toolButtons[bId] = row:parse({
		type = "button",
		text = bLabel,
		sizing = { "FILL", "FIT" },
		wrapText = false,
		onPressed = function()
			selectTool(bId)
		end,
	})
end

newToolRow("add", "+Water", "remove", "-Water")
newToolRow("move", "Move", "grab", "Grab")
newToolRow("addWall", "+Wall", "removeWall", "-Wall")
selectTool(ACTIVE_TOOL)

do
	local entry = newEntry("Tool Radius")
	toolRadiusSpinBox = entry:parse({
		type = "spinBox",
		size = vec(48, 0),
		sizing = { "FIXED", "FIT" },
		value = TOOL_RADIUS,
		min = 12,
		max = 200,
		step = 8,
		onChanged = function(v)
			TOOL_RADIUS = v
		end,
	})
end

--────  END OF GUI  ────────────────────────────────────────────────────────--

local font = love.graphics.newFont("lib/GNUI/shared/theme/defaults/minecraft.ttf", 8)
font:setLineHeight(0.8)

local function isInSimArea(x, y)
	return x >= 0 and y >= 0 and x < SIM_SIZE.x * SIM_CELL_SIZE and y < SIM_SIZE.y * SIM_CELL_SIZE
end

function love.mousemoved(x, y)
	MOUSE_X, MOUSE_Y = x, y
	local ux, uy = x / GUI_SCALE, y / GUI_SCALE
	screen:setCursorPos(ux, uy)
end

function love.mousepressed(x, y, button, isTouch, presses)
	MOUSE_X, MOUSE_Y = x, y
	LAST_MOUSE_X, LAST_MOUSE_Y = x, y
	if button == 1 and isInSimArea(x, y) then
		MOUSE_DOWN_IN_SIM = true
	end
	local ux, uy = x / GUI_SCALE, y / GUI_SCALE
	screen:setCursorPos(ux, uy)
	screen:inputMouse(button - 1, 1)
end

function love.mousereleased(x, y, button)
	MOUSE_X, MOUSE_Y = x, y
	if button == 1 then
		MOUSE_DOWN_IN_SIM = false
	end
	local ux, uy = x / GUI_SCALE, y / GUI_SCALE
	screen:inputMouse(button - 1, 0)
end

function love.wheelmoved(x, y)
	if isInSimArea(MOUSE_X, MOUSE_Y) then
		TOOL_RADIUS = math.clamp(TOOL_RADIUS + y * 8, 12, 200)
		if toolRadiusSpinBox then
			toolRadiusSpinBox:setValueSilent(TOOL_RADIUS)
		end
	else
		screen:inputScroll(y, x)
	end
end

local function applyTool(dt)
	local dxMouse = MOUSE_X - LAST_MOUSE_X
	local dyMouse = MOUSE_Y - LAST_MOUSE_Y
	LAST_MOUSE_X, LAST_MOUSE_Y = MOUSE_X, MOUSE_Y

	if not MOUSE_DOWN_IN_SIM or not isInSimArea(MOUSE_X, MOUSE_Y) then
		return
	end

	local mx, my = MOUSE_X, MOUSE_Y
	local r = TOOL_RADIUS
	local rSq = r * r
	local invCellSize = 1 / SIM_CELL_SIZE

	if ACTIVE_TOOL == "add" then
		local spacing = PARTICLE_RADIUS * 2.1
		local spacingSq = spacing * spacing
		local minX = math.max(SIM_CELL_SIZE + PARTICLE_RADIUS, mx - r)
		local maxX = math.min((SIM_SIZE.x - 1) * SIM_CELL_SIZE - PARTICLE_RADIUS, mx + r)
		local minY = math.max(SIM_CELL_SIZE + PARTICLE_RADIUS, my - r)
		local maxY = math.min((SIM_SIZE.y - 1) * SIM_CELL_SIZE - PARTICLE_RADIUS, my + r)

		local added = false
		for gx = minX, maxX, spacing do
			for gy = minY, maxY, spacing do
				local ddx, ddy = gx - mx, gy - my
				if ddx * ddx + ddy * ddy <= rSq then
					local cx = math.floor(gx * invCellSize) + 1
					local cy = math.floor(gy * invCellSize) + 1
					if
						cx >= 2
						and cx <= SIM_SIZE.x - 1
						and cy >= 2
						and cy <= SIM_SIZE.y - 1
						and CELLS[cx][cy].s == 1
					then
						-- Avoid stacking on existing particles in the same cell
						local blocked = false
						local cellParticles = CELLS[cx][cy].p
						for i = 1, #cellParticles do
							local p = cellParticles[i]
							local px, py = p.pos.x - gx, p.pos.y - gy
							if px * px + py * py < spacingSq then
								blocked = true
								break
							end
						end
						if not blocked then
							local p = {
								pos = vec(gx, gy),
								vel = vec(0, 0),
							}
							PARTICLES[#PARTICLES + 1] = p
							CELLS[cx][cy].pc = CELLS[cx][cy].pc + 1
							CELLS[cx][cy].p[CELLS[cx][cy].pc] = p
							added = true
						end
					end
				end
			end
		end
		if added then
			ensureParticleBatchCapacity()
		end
	elseif ACTIVE_TOOL == "remove" then
		local i = 1
		while i <= #PARTICLES do
			local p = PARTICLES[i]
			local dx = p.pos.x - mx
			local dy = p.pos.y - my
			if dx * dx + dy * dy <= rSq then
				PARTICLES[i] = PARTICLES[#PARTICLES]
				PARTICLES[#PARTICLES] = nil
			else
				i = i + 1
			end
		end
	elseif ACTIVE_TOOL == "move" then
		local safeDt = math.max(dt, 1 / 240)
		local vx = dxMouse / safeDt
		local vy = dyMouse / safeDt
		for i = 1, #PARTICLES do
			local p = PARTICLES[i]
			local dx = p.pos.x - mx
			local dy = p.pos.y - my
			local distSq = dx * dx + dy * dy
			if distSq <= rSq then
				local falloff = 1 - math.sqrt(distSq) / r
				p.vel.x = p.vel.x + (vx - p.vel.x) * math.min(1, falloff * TOOL_STRENGTH * safeDt)
				p.vel.y = p.vel.y + (vy - p.vel.y) * math.min(1, falloff * TOOL_STRENGTH * safeDt)
			end
		end
	elseif ACTIVE_TOOL == "grab" then
		local safeDt = math.max(dt, 1 / 240)
		local pullStrength = 5
		local damping = math.max(0, 1 - 6 * safeDt)
		for i = 1, #PARTICLES do
			local p = PARTICLES[i]
			local dx = mx - p.pos.x
			local dy = my - p.pos.y
			local distSq = dx * dx + dy * dy
			if distSq <= rSq then
				p.vel.x = p.vel.x * damping + dx * pullStrength * safeDt * 10
				p.vel.y = p.vel.y * damping + dy * pullStrength * safeDt * 10
			end
		end
	elseif ACTIVE_TOOL == "addWall" or ACTIVE_TOOL == "removeWall" then
		local targetS = (ACTIVE_TOOL == "addWall") and 0 or 1
		local minCX = math.max(2, math.floor((mx - r) * invCellSize) + 1)
		local maxCX = math.min(SIM_SIZE.x - 1, math.floor((mx + r) * invCellSize) + 1)
		local minCY = math.max(2, math.floor((my - r) * invCellSize) + 1)
		local maxCY = math.min(SIM_SIZE.y - 1, math.floor((my + r) * invCellSize) + 1)
		local changed = false
		for cx = minCX, maxCX do
			local cellMidX = (cx - 0.5) * SIM_CELL_SIZE
			for cy = minCY, maxCY do
				local cellMidY = (cy - 0.5) * SIM_CELL_SIZE
				local dx = cellMidX - mx
				local dy = cellMidY - my
				if dx * dx + dy * dy <= rSq then
					if CELLS[cx][cy].s ~= targetS then
						CELLS[cx][cy].s = targetS
						CELLS[cx][cy].vel:set(0, 0)
						changed = true
					end
				end
			end
		end
		if changed then
			rebuildGridCanvas()
			if targetS == 0 then
				clampParticles()
			end
		end
	end
end

function love.keypressed(key, scancode, isrepeat)
	screen:inputKey(remap.char2id(key) or 0, isrepeat and 2 or 1)
end

function love.textinput(text)
	screen:inputChar(text)
end

function love.keyreleased(key, scancode)
	screen:inputKey(remap.char2id(key) or 0, 0)
end

local lwpos = vec(0, 0)
local lvel = vec(0, 0)
local t = 0

stepSimulation = function(dt)
	t = t + 1

	-- 0. unrelated to the water sim, just lets me shake the window!
	local wx, wy = love.window.getPosition()
	local wpos = vec(wx, wy)
	local vel = (lwpos - wpos) / dt
	local accel = (lvel - vel) / dt
	lvel = vel
	lwpos = wpos

	if t < 5 then
		accel = vec(0, 0)
	end

	local GRAVITY = GRAVITY - accel
	-- awi this is the one you probably wanna change to use your phone accelerometers

	--1. simulate particles
	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		p.pos = p.pos + p.vel * dt
		p.vel = p.vel + GRAVITY * dt
	end

	clampParticles()

	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px, py = p.pos.x, p.pos.y
		local nx, ny = px / SIM_CELL_SIZE, py / SIM_CELL_SIZE
		local cx, cy = math.floor(nx) + 1, math.floor(ny) + 1

		local cell = CELLS[cx][cy]
		cell.pc = cell.pc + 1
		cell.p[cell.pc] = p
	end

	clampParticles()

	if MAX_POINT_PUSH > 0 then
		for x = 2, SIM_SIZE.x - 1, 1 do
			for y = 2, SIM_SIZE.y - 1, 1 do
				for i, p in ipairs(CELLS[x][y].p) do
					local push_count = 0
					for ox = -1, 1, 1 do
						for oy = -1, 1, 1 do
							local ncell = CELLS[ox + x][oy + y]
							for i, np in ipairs(ncell.p) do
								if p ~= np then
									local dir = np.pos - p.pos
									local center = p.pos + dir * 0.5
									if dir.x ^ 2 + dir.y ^ 2 < _DIST_CHECK_RADIUS then
										local len = dir:length()
										if len ~= 0 then
											dir = dir / len * PARTICLE_RADIUS
											p.pos = center - dir
											np.pos = center + dir
											push_count = push_count + 1
											if push_count >= MAX_POINT_PUSH then
												goto continue
											end
										end
									end
								end
							end
						end
					end
					::continue::
				end
			end
		end
	end

	clampParticles()

	--2. velocity -> grid (also make copy if flip)

	resetCells()
	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px, py = p.pos.x, p.pos.y
		local nx, ny = px / SIM_CELL_SIZE, py / SIM_CELL_SIZE - 0.5
		local cx, cy = math.floor(nx) + 1, math.floor(ny) + 1
		local ox, oy = nx - cx + 1, ny - cy + 1

		-- do bilinear interp
		local cell = CELLS[cx][cy]
		local cellr = CELLS[cx + 1][cy]
		local cellb = CELLS[cx][cy + 1]
		local cellbr = CELLS[cx + 1][cy + 1]

		local w1 = (1 - ox) * (1 - oy)
		local w2 = ox * (1 - oy)
		local w3 = (1 - ox) * oy
		local w4 = ox * oy

		cell.wx = cell.wx + w1
		cellr.wx = cellr.wx + w2
		cellb.wx = cellb.wx + w3
		cellbr.wx = cellbr.wx + w4

		cell.vel.x = cell.vel.x + p.vel.x * w1
		cellr.vel.x = cellr.vel.x + p.vel.x * w2
		cellb.vel.x = cellb.vel.x + p.vel.x * w3
		cellbr.vel.x = cellbr.vel.x + p.vel.x * w4
	end

	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px, py = p.pos.x, p.pos.y
		local nx, ny = px / SIM_CELL_SIZE - 0.5, py / SIM_CELL_SIZE
		local cx, cy = math.floor(nx) + 1, math.floor(ny) + 1
		local ox, oy = nx - cx + 1, ny - cy + 1

		-- do bilinear interp
		local cell = CELLS[cx][cy]
		local cellr = CELLS[cx + 1][cy]
		local cellb = CELLS[cx][cy + 1]
		local cellbr = CELLS[cx + 1][cy + 1]

		local w1 = (1 - ox) * (1 - oy)
		local w2 = ox * (1 - oy)
		local w3 = (1 - ox) * oy
		local w4 = ox * oy

		cell.wy = cell.wy + w1
		cellr.wy = cellr.wy + w2
		cellb.wy = cellb.wy + w3
		cellbr.wy = cellbr.wy + w4

		cell.vel.y = cell.vel.y + p.vel.y * w1
		cellr.vel.y = cellr.vel.y + p.vel.y * w2
		cellb.vel.y = cellb.vel.y + p.vel.y * w3
		cellbr.vel.y = cellbr.vel.y + p.vel.y * w4
	end

	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px, py = p.pos.x, p.pos.y
		local nx, ny = px / SIM_CELL_SIZE, py / SIM_CELL_SIZE
		local cx, cy = math.floor(nx) + 1, math.floor(ny) + 1

		local cell = CELLS[cx][cy]
		if cell.s == 1 then
			cell.f = 1
		end
	end

	for x = 1, SIM_SIZE.x, 1 do
		for y = 1, SIM_SIZE.y, 1 do
			local cell = CELLS[x][y]
			if cell.wx > 0 then
				cell.vel.x = cell.vel.x / cell.wx
			end
			if cell.wy > 0 then
				cell.vel.y = cell.vel.y / cell.wy
			end
		end
	end

	-- compute particle density on cell centers (used for foam shading and drift compensation)
	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px, py = p.pos.x, p.pos.y
		local nx, ny = px / SIM_CELL_SIZE - 0.5, py / SIM_CELL_SIZE - 0.5
		local cx, cy = math.floor(nx) + 1, math.floor(ny) + 1
		local ox, oy = nx - cx + 1, ny - cy + 1

		local w1 = (1 - ox) * (1 - oy)
		local w2 = ox * (1 - oy)
		local w3 = (1 - ox) * oy
		local w4 = ox * oy

		CELLS[cx][cy].density = CELLS[cx][cy].density + w1
		CELLS[cx + 1][cy].density = CELLS[cx + 1][cy].density + w2
		CELLS[cx][cy + 1].density = CELLS[cx][cy + 1].density + w3
		CELLS[cx + 1][cy + 1].density = CELLS[cx + 1][cy + 1].density + w4
	end

	if REST_DENSITY == 0 then
		local sum = 0
		local fluidCount = 0
		for x = 2, SIM_SIZE.x - 1, 1 do
			for y = 2, SIM_SIZE.y - 1, 1 do
				local cell = CELLS[x][y]
				if cell.f == 1 then
					sum = sum + cell.density
					fluidCount = fluidCount + 1
				end
			end
		end
		if fluidCount > 0 then
			REST_DENSITY = sum / fluidCount
		end
	end

	--3. make grid vel incompressible
	for x = 2, SIM_SIZE.x - 1, 1 do
		for y = 2, SIM_SIZE.y - 1, 1 do
			local cell = CELLS[x][y]
			if cell.f == 1 then
				local cellr = CELLS[x + 1][y]
				local celll = CELLS[x - 1][y]
				local cellb = CELLS[x][y + 1]
				local cellt = CELLS[x][y - 1]

				if cellr.s == 0 then
					cellr.vel.x = math.min(cellr.vel.x, 0)
				end
				if celll.s == 0 then
					cell.vel.x = math.max(cell.vel.x, 0)
				end
				if cellb.s == 0 then
					cellb.vel.y = math.min(cellb.vel.y, 0)
				end
				if cellt.s == 0 then
					cell.vel.y = math.max(cell.vel.y, 0)
				end
			end
		end
	end

	snapShotCells()

	for i = 1, SUBSTEP_COUNT, 1 do
		for x = 2, SIM_SIZE.x - 1, 1 do
			for y = 2, SIM_SIZE.y - 1, 1 do
				local cell = CELLS[x][y]
				if cell.f == 1 then
					local cellr = CELLS[x + 1][y]
					local celll = CELLS[x - 1][y]
					local cellb = CELLS[x][y + 1]
					local cellt = CELLS[x][y - 1]

					-- divergence, I know im good with naming variables
					local d = (cellr.vel.x - cell.vel.x + cellb.vel.y - cell.vel.y) * OVERRELAX
					if COMPENSATE_DRIFT and REST_DENSITY > 0 then
						local compression = cell.density - REST_DENSITY
						if compression > 0 then
							d = d - DRIFT_STIFFNESS * compression
						end
					end
					local s = celll.s + cellr.s + cellb.s + cellt.s

					if s > 0 then
						cell.vel.x = cell.vel.x + (d * celll.s / s)
						cellr.vel.x = cellr.vel.x - (d * cellr.s / s)
						cell.vel.y = cell.vel.y + (d * cellt.s / s)
						cellb.vel.y = cellb.vel.y - (d * cellb.s / s)
					end
				end
			end
		end
	end

	--4. add change to particles
	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px, py = p.pos.x, p.pos.y
		local nx, ny = px / SIM_CELL_SIZE, py / SIM_CELL_SIZE - 0.5
		local cx, cy = math.floor(nx) + 1, math.floor(ny) + 1
		local ox, oy = nx - cx + 1, ny - cy + 1

		-- do bilinear interp
		local cell = CELLS[cx][cy]
		local cellr = CELLS[cx + 1][cy]
		local cellb = CELLS[cx][cy + 1]
		local cellbr = CELLS[cx + 1][cy + 1]
		local celll = CELLS[cx - 1][cy]
		local cellbl = CELLS[cx - 1][cy + 1]

		local ocell = CELLS_OLD[cx][cy]
		local ocellr = CELLS_OLD[cx + 1][cy]
		local ocellb = CELLS_OLD[cx][cy + 1]
		local ocellbr = CELLS_OLD[cx + 1][cy + 1]
		local ocelll = CELLS_OLD[cx - 1][cy]
		local ocellbl = CELLS_OLD[cx - 1][cy + 1]

		local w1 = (1 - ox) * (1 - oy)
		local w2 = ox * (1 - oy)
		local w3 = (1 - ox) * oy
		local w4 = ox * oy

		local velSum = 0
		local weightSum = 0
		local deltaSum = 0

		if celll.f == 1 or cell.f == 1 then
			velSum = velSum + cell.vel.x * w1
			weightSum = weightSum + w1
			deltaSum = deltaSum + (cell.vel.x - ocell.vel.x) * w1
		end
		if cellbl.f == 1 or cellb.f == 1 then
			velSum = velSum + cellb.vel.x * w3
			weightSum = weightSum + w3
			deltaSum = deltaSum + (cellb.vel.x - ocellb.vel.x) * w3
		end
		if cellr.f == 1 or cell.f == 1 then
			velSum = velSum + cellr.vel.x * w2
			weightSum = weightSum + w2
			deltaSum = deltaSum + (cellr.vel.x - ocellr.vel.x) * w2
		end
		if cellbr.f == 1 or cellb.f == 1 then
			velSum = velSum + cellbr.vel.x * w4
			weightSum = weightSum + w4
			deltaSum = deltaSum + (cellbr.vel.x - ocellbr.vel.x) * w4
		end

		if weightSum > 0 then
			local picVel = velSum / weightSum
			local flpVel = p.vel.x + (deltaSum / weightSum)
			p.vel.x = picVel * (1 - PIC_FLIP) + flpVel * PIC_FLIP
		end
	end

	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px, py = p.pos.x, p.pos.y
		local nx, ny = px / SIM_CELL_SIZE - 0.5, py / SIM_CELL_SIZE
		local cx, cy = math.floor(nx) + 1, math.floor(ny) + 1
		local ox, oy = nx - cx + 1, ny - cy + 1

		-- do bilinear interp
		local cell = CELLS[cx][cy]
		local cellr = CELLS[cx + 1][cy]
		local cellb = CELLS[cx][cy + 1]
		local cellbr = CELLS[cx + 1][cy + 1]
		local cellt = CELLS[cx][cy - 1]
		local celltr = CELLS[cx + 1][cy - 1]

		local ocell = CELLS_OLD[cx][cy]
		local ocellr = CELLS_OLD[cx + 1][cy]
		local ocellb = CELLS_OLD[cx][cy + 1]
		local ocellbr = CELLS_OLD[cx + 1][cy + 1]

		local w1 = (1 - ox) * (1 - oy)
		local w2 = ox * (1 - oy)
		local w3 = (1 - ox) * oy
		local w4 = ox * oy

		local velSum = 0
		local weightSum = 0
		local deltaSum = 0

		if cellt.f == 1 or cell.f == 1 then
			velSum = velSum + cell.vel.y * w1
			weightSum = weightSum + w1
			deltaSum = deltaSum + (cell.vel.y - ocell.vel.y) * w1
		end
		if cell.f == 1 or cellb.f == 1 then
			velSum = velSum + cellb.vel.y * w3
			weightSum = weightSum + w3
			deltaSum = deltaSum + (cellb.vel.y - ocellb.vel.y) * w3
		end
		if cellr.f == 1 or celltr.f == 1 then
			velSum = velSum + cellr.vel.y * w2
			weightSum = weightSum + w2
			deltaSum = deltaSum + (cellr.vel.y - ocellr.vel.y) * w2
		end
		if cellr.f == 1 or cellbr.f == 1 then
			velSum = velSum + cellbr.vel.y * w4
			weightSum = weightSum + w4
			deltaSum = deltaSum + (cellbr.vel.y - ocellbr.vel.y) * w4
		end
		if weightSum > 0 then
			local picVel = velSum / weightSum
			local flpVel = p.vel.y + (deltaSum / weightSum)
			p.vel.y = picVel * (1 - PIC_FLIP) + flpVel * PIC_FLIP
		end
	end
end

function love.update(dt)
	screen:setSize(utils.getScreenSize() / GUI_SCALE)
	applyTool(dt)
	if not SIM_PAUSED then
		stepSimulation(dt)
	end
end

function love.draw()
	local df = love.timer.getDelta()
	love.graphics.reset()
	love.graphics.draw(GRID_CANVAS, 0, 0)

	-- draw particles
	PARTICLE_BATCH:clear()
	local invCellSize = 1 / SIM_CELL_SIZE
	local invScale = 1 / CIRCLE_SCALE
	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px, py = p.pos.x, p.pos.y
		local cx = math.floor(px * invCellSize) + 1
		local cy = math.floor(py * invCellSize) + 1

		local d = REST_DENSITY > 0 and (CELLS[cx][cy].density / REST_DENSITY) or 1
		local t = math.clamp(d ^ 2, 0, 1)
		local r = math.lerp(FOAM_COLOR.x, WATER_COLOR.x, t)
		local g = math.lerp(FOAM_COLOR.y, WATER_COLOR.y, t)
		local b = math.lerp(FOAM_COLOR.z, WATER_COLOR.z, t)

		PARTICLE_BATCH:setColor(r, g, b, 1)
		PARTICLE_BATCH:add(px, py, 0, invScale, invScale, CIRCLE_HALF, CIRCLE_HALF)
	end
	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.draw(PARTICLE_BATCH)

	if DEBUG_ARROW_PARTICLES then
		love.graphics.setColor(1, 0.4, 0.4, 1)
		for i = 1, #PARTICLES, 1 do
			local p = PARTICLES[i]
			drawArrow(p.pos.x, p.pos.y, p.vel.x * df, p.vel.y * df)
		end
	end

	-- draw grid velocity arrows
	if DEBUG_ARROW_CELLS then
		love.graphics.setColor(0.3, 0.3, 1, 1)
		for x = 1, SIM_SIZE.x, 1 do
			for y = 1, SIM_SIZE.y, 1 do
				local cell = CELLS[x][y]
				local vel = cell.vel * df
				local cpos = vec((x - 1) * SIM_CELL_SIZE + 1, (y - 1) * SIM_CELL_SIZE + 1)
				local cmid = vec((x - 0.5) * SIM_CELL_SIZE + 1, (y - 0.5) * SIM_CELL_SIZE + 1)
				drawArrow(cpos.x, cmid.y, vel.x, 0)
				drawArrow(cmid.x, cpos.y, 0, vel.y)
			end
		end
	end

	-- draw tool cursor circle of influence
	if isInSimArea(MOUSE_X, MOUSE_Y) then
		local tc = TOOL_COLORS[ACTIVE_TOOL] or { 1, 1, 1 }
		love.graphics.setColor(tc[1], tc[2], tc[3], MOUSE_DOWN_IN_SIM and 0.15 or 0.06)
		love.graphics.circle("fill", MOUSE_X, MOUSE_Y, TOOL_RADIUS)
		love.graphics.setColor(tc[1], tc[2], tc[3], MOUSE_DOWN_IN_SIM and 0.95 or 0.6)
		love.graphics.setLineWidth(MOUSE_DOWN_IN_SIM and 2 or 1)
		love.graphics.circle("line", MOUSE_X, MOUSE_Y, TOOL_RADIUS)
		love.graphics.setLineWidth(1)
	end

	love.graphics.reset()
	love.graphics.push()
	love.graphics.setFont(font)
	love.graphics.scale(GUI_SCALE, GUI_SCALE)
	screen:flushUpdates()
	screen:draw()
	love.graphics.pop()

	love.graphics.reset()
	love.graphics.print("FPS: " .. love.timer.getFPS() .. " | Particle Count: " .. #PARTICLES)
end
