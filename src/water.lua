
local SIM_CELL_SIZE = 13
local SIM_SIZE = (vec(1024,512) / SIM_CELL_SIZE):ceil(1)

local WATER_COLOR = vectors.hexToRGB("#005A69")
local FOAM_COLOR = vectors.hexToRGB("#F4FFFF")

local GRAVITY = vec(0,1000)

local SUBSTEP_COUNT = 25
local PIC_FLIP = 0.95
local PARTICLE_COUNT = 2 -- this is actually a lie, this gets powered by 2
local OVERRELAX = 1.9
local COMPENSATE_DRIFT = true
local PARTICLE_RADIUS = 0.3 * SIM_CELL_SIZE
local DRIFT_STIFFNESS = 1.0
local REST_DENSITY = 0
local MAX_POINT_PUSH = 0

local DEBUG_ARROW_PARTICLES = false
local DEBUG_ARROW_CELLS = false

love.window.setMode(SIM_SIZE.x*SIM_CELL_SIZE,SIM_SIZE.y*SIM_CELL_SIZE)


local _DIST_CHECK_RADIUS = (PARTICLE_RADIUS * 2) ^ 2

local CELLS_OLD = {}
local CELLS = {}

---@type {pos: Vector2, vel: Vector2}[]
local PARTICLES = {}

for x = 1, SIM_SIZE.x, 1 do
	CELLS[x] = {}
	CELLS_OLD[x] = {}
	for y = 1, SIM_SIZE.y, 1 do
		CELLS[x][y] = {
			vel = vec(0,0),
			s = (x == 1 or x == SIM_SIZE.x or y == SIM_SIZE.y or y == 1) and 0 or 1,
		}
		CELLS_OLD[x][y] = {
			vel = vec(0,0)
		}
	end
end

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
			cell.vel:set(0,0)
			cell.wx = 0
			cell.wy = 0
			cell.f = 0
			cell.density = 0
			cell.p = {}
			cell.pc = 0
		end
	end
end

resetCells()


local function fill(ax,ay,bx,by)
	for x = ax, bx, 1 do
		for y = ay, by, 1 do
			local cell = CELLS[x][y]
			cell.type = 1
			for px = 0, PARTICLE_COUNT-1, 1 do
				for py = 0, PARTICLE_COUNT-1, 1 do
					PARTICLES[#PARTICLES+1] = {
						pos = vec(
							(x - (0.5 + px) / PARTICLE_COUNT) * SIM_CELL_SIZE,
							(y - (0.5 + py) / PARTICLE_COUNT) * SIM_CELL_SIZE
						),
						vel = vec(0,0)
					}
				end
			end
		end
	end
end

local function clampParticles()
	local minX = SIM_CELL_SIZE + PARTICLE_RADIUS
	local maxX = (SIM_SIZE.x-1) * SIM_CELL_SIZE - PARTICLE_RADIUS
	local minY = SIM_CELL_SIZE + PARTICLE_RADIUS
	local maxY = (SIM_SIZE.y-1) * SIM_CELL_SIZE - PARTICLE_RADIUS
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
	end
end

fill(4,4,40,SIM_SIZE.y-3)

local GRID_CANVAS = love.graphics.newCanvas(SIM_SIZE.x * SIM_CELL_SIZE, SIM_SIZE.y * SIM_CELL_SIZE)
love.graphics.setCanvas(GRID_CANVAS)
love.graphics.clear(0, 0, 0, 0)
for x = 1, SIM_SIZE.x, 1 do
	for y = 1, SIM_SIZE.y, 1 do
		local cell = CELLS[x][y]
		if cell.s == 1 then
			love.graphics.setColor(0.3,0.3,1,0.3)
		else
			love.graphics.setColor(0.5,0.5,0.5,0.4)
		end
		love.graphics.rectangle(
			"fill",
			(x-1)*SIM_CELL_SIZE+1,
			(y-1)*SIM_CELL_SIZE+1,
			SIM_CELL_SIZE-2,
			SIM_CELL_SIZE-2
		)
	end
end
love.graphics.setCanvas()

local CIRCLE_SCALE = 2
local CIRCLE_SIZE = math.ceil(PARTICLE_RADIUS * 2 * CIRCLE_SCALE) + 4
local CIRCLE_HALF = CIRCLE_SIZE * 0.5
local PARTICLE_TEX = love.graphics.newCanvas(CIRCLE_SIZE, CIRCLE_SIZE)
love.graphics.setCanvas(PARTICLE_TEX)
love.graphics.clear(0, 0, 0, 0)
love.graphics.setColor(1, 1, 1, 1)
love.graphics.circle("fill", CIRCLE_HALF, CIRCLE_HALF, PARTICLE_RADIUS * CIRCLE_SCALE)
love.graphics.setCanvas()
love.graphics.setColor(1, 1, 1, 1)

local PARTICLE_BATCH = love.graphics.newSpriteBatch(PARTICLE_TEX, math.max(#PARTICLES, 1), "stream")

local function drawArrow(x,y,dx,dy)
	local dir = vec(dx,dy)
	local U = 5 * math.min(dir:length()/16,1)
	local tx,ty = x+dx,y+dy
	local dx,dy = dir:normalize():unpack()
	love.graphics.line({x,y,tx,ty})
	love.graphics.polygon("fill",{
		tx-dy*U,
		ty-dx*U,
		
		tx+dx*U*2,
		ty+dy*U*2,
		
		tx+dy*U,
		ty+dx*U,
	})
end


local lwpos = vec(0,0)
local lvel = vec(0,0)
local t = 0
function love.update(dt)
	t = t + 1
	
	-- 0. unrelated to the water sim, just lets me shake the window!
	local wx,wy = love.window.getPosition()
	local wpos = vec(wx,wy)
	local vel = (lwpos - wpos) / dt
	local accel = (lvel - vel) / dt
	lvel = vel
	lwpos = wpos
	
	if t < 5 then
		accel = vec(0,0)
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
		local px,py = p.pos.x,p.pos.y
		local nx,ny = px/SIM_CELL_SIZE,py/SIM_CELL_SIZE
		local cx,cy = math.floor(nx)+1,math.floor(ny)+1
		
		local cell = CELLS[cx][cy]
		cell.pc = cell.pc + 1
		cell.p[cell.pc] = p
	end
	
	clampParticles()
	
	local push_count = 0
	for x = 2, SIM_SIZE.x-1, 1 do
		for y = 2, SIM_SIZE.y-1, 1 do
			for i, p in ipairs(CELLS[x][y].p) do
				
				for ox = -1, 1, 1 do
					for oy = -1, 1, 1 do
						local ncell = CELLS[ox+x][oy+y]
						for i, np in ipairs(ncell.p) do
							
							if p ~= np then
								local dir = np.pos - p.pos
								local center = p.pos + dir * 0.5
								if dir.x^2 + dir.y^2 < _DIST_CHECK_RADIUS then
									local len = dir:length()
									if len ~= 0 then
										dir = dir / len * PARTICLE_RADIUS
										p.pos = center - dir
										np.pos = center + dir
										push_count = push_count + 1
										if MAX_POINT_PUSH > push_count then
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
	
	clampParticles()
	
	--2. velocity -> grid (also make copy if flip)
	
	resetCells()
	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px,py = p.pos.x,p.pos.y
		local nx,ny = px/SIM_CELL_SIZE,py/SIM_CELL_SIZE-0.5
		local cx,cy = math.floor(nx)+1,math.floor(ny)+1
		local ox,oy = nx-cx+1,ny-cy+1
		
		-- do bilinear interp 
		local cell = CELLS[cx][cy]
		local cellr = CELLS[cx+1][cy]
		local cellb = CELLS[cx][cy+1]
		local cellbr = CELLS[cx+1][cy+1]
		
		local w1 = (1-ox) * (1-oy)
		local w2 = (ox) * (1-oy)
		local w3 = (1-ox) * (oy)
		local w4 = (ox) * (oy)
		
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
		local px,py = p.pos.x,p.pos.y
		local nx,ny = px/SIM_CELL_SIZE-0.5,py/SIM_CELL_SIZE
		local cx,cy = math.floor(nx)+1,math.floor(ny)+1
		local ox,oy = nx-cx+1,ny-cy+1
		
		-- do bilinear interp 
		local cell = CELLS[cx][cy]
		local cellr = CELLS[cx+1][cy]
		local cellb = CELLS[cx][cy+1]
		local cellbr = CELLS[cx+1][cy+1]
		
		local w1 = (1-ox) * (1-oy)
		local w2 = (ox) * (1-oy)
		local w3 = (1-ox) * (oy)
		local w4 = (ox) * (oy)
		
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
		local px,py = p.pos.x,p.pos.y
		local nx,ny = px/SIM_CELL_SIZE,py/SIM_CELL_SIZE
		local cx,cy = math.floor(nx)+1,math.floor(ny)+1
		
		local cell = CELLS[cx][cy]
		cell.f = 1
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
	
	
	-- compute particle density on cell centers for drift compensation
	if COMPENSATE_DRIFT then
		for i = 1, #PARTICLES, 1 do
			local p = PARTICLES[i]
			local px,py = p.pos.x,p.pos.y
			local nx,ny = px/SIM_CELL_SIZE-0.5,py/SIM_CELL_SIZE-0.5
			local cx,cy = math.floor(nx)+1,math.floor(ny)+1
			local ox,oy = nx-cx+1,ny-cy+1
			
			local w1 = (1-ox) * (1-oy)
			local w2 = (ox) * (1-oy)
			local w3 = (1-ox) * (oy)
			local w4 = (ox) * (oy)
			
			CELLS[cx][cy].density = CELLS[cx][cy].density + w1
			CELLS[cx+1][cy].density = CELLS[cx+1][cy].density + w2
			CELLS[cx][cy+1].density = CELLS[cx][cy+1].density + w3
			CELLS[cx+1][cy+1].density = CELLS[cx+1][cy+1].density + w4
		end
		
		if REST_DENSITY == 0 then
			local sum = 0
			local fluidCount = 0
			for x = 2, SIM_SIZE.x-1, 1 do
				for y = 2, SIM_SIZE.y-1, 1 do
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
	end
	
	--3. make grid vel incompressible
	for x = 2, SIM_SIZE.x-1, 1 do
		for y = 2, SIM_SIZE.y-1, 1 do
			local cell = CELLS[x][y]
			if cell.f == 1 then
				local cellr = CELLS[x+1][y]
				local celll = CELLS[x-1][y]
				local cellb = CELLS[x][y+1]
				local cellt = CELLS[x][y-1]
				
				if cellr.s == 0 then cellr.vel.x = math.min(cellr.vel.x,0) end
				if celll.s == 0 then cell.vel.x = math.max(cell.vel.x,0) end
				if cellb.s == 0 then cellb.vel.y = math.min(cellb.vel.y,0) end
				if cellt.s == 0 then cell.vel.y = math.max(cell.vel.y,0) end
			end
		end
	end
	
	snapShotCells()
	
	for i = 1, SUBSTEP_COUNT, 1 do
		for x = 2, SIM_SIZE.x-1, 1 do
			for y = 2, SIM_SIZE.y-1, 1 do
				local cell = CELLS[x][y]
				if cell.f == 1 then
					local cellr = CELLS[x+1][y]
					local celll = CELLS[x-1][y]
					local cellb = CELLS[x][y+1]
					local cellt = CELLS[x][y-1]
					
					-- divergence, I know im good with naming variables
					local d = (cellr.vel.x - cell.vel.x + cellb.vel.y - cell.vel.y) * OVERRELAX
					if REST_DENSITY > 0 then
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
		local px,py = p.pos.x,p.pos.y
		local nx,ny = px/SIM_CELL_SIZE,py/SIM_CELL_SIZE-0.5
		local cx,cy = math.floor(nx)+1,math.floor(ny)+1
		local ox,oy = nx-cx+1,ny-cy+1
		
		-- do bilinear interp 
		local cell = CELLS[cx][cy]
		local cellr = CELLS[cx+1][cy]
		local cellb = CELLS[cx][cy+1]
		local cellbr = CELLS[cx+1][cy+1]
		local celll = CELLS[cx-1][cy]
		local cellbl = CELLS[cx-1][cy+1]
		
		local ocell = CELLS_OLD[cx][cy]
		local ocellr = CELLS_OLD[cx+1][cy]
		local ocellb = CELLS_OLD[cx][cy+1]
		local ocellbr = CELLS_OLD[cx+1][cy+1]
		local ocelll = CELLS_OLD[cx-1][cy]
		local ocellbl = CELLS_OLD[cx-1][cy+1]
		
		local w1 = (1-ox) * (1-oy)
		local w2 = (ox) * (1-oy)
		local w3 = (1-ox) * (oy)
		local w4 = (ox) * (oy)
		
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
			p.vel.x = picVel * (1-PIC_FLIP) + flpVel * PIC_FLIP
		end
	end
	
	for i = 1, #PARTICLES, 1 do
		local p = PARTICLES[i]
		local px,py = p.pos.x,p.pos.y
		local nx,ny = px/SIM_CELL_SIZE-0.5,py/SIM_CELL_SIZE
		local cx,cy = math.floor(nx)+1,math.floor(ny)+1
		local ox,oy = nx-cx+1,ny-cy+1
		
		-- do bilinear interp 
		local cell = CELLS[cx][cy]
		local cellr = CELLS[cx+1][cy]
		local cellb = CELLS[cx][cy+1]
		local cellbr = CELLS[cx+1][cy+1]
		local cellt = CELLS[cx][cy-1]
		local celltr = CELLS[cx+1][cy-1]
		
		local ocell = CELLS_OLD[cx][cy]
		local ocellr = CELLS_OLD[cx+1][cy]
		local ocellb = CELLS_OLD[cx][cy+1]
		local ocellbr = CELLS_OLD[cx+1][cy+1]
		
		local w1 = (1-ox) * (1-oy)
		local w2 = (ox) * (1-oy)
		local w3 = (1-ox) * (oy)
		local w4 = (ox) * (oy)
		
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
			p.vel.y = picVel * (1-PIC_FLIP) + flpVel * PIC_FLIP
		end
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
		local t = math.clamp(d^2, 0, 1)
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
		love.graphics.setColor(0.3,0.3,1,1)
		for x = 1, SIM_SIZE.x, 1 do
			for y = 1, SIM_SIZE.y, 1 do
				local cell = CELLS[x][y]
				local vel = cell.vel * df
				local cpos = vec((x-1)*SIM_CELL_SIZE+1,(y-1)*SIM_CELL_SIZE+1)
				local cmid = vec((x-0.5)*SIM_CELL_SIZE+1,(y-0.5)*SIM_CELL_SIZE+1)
				drawArrow(cpos.x,cmid.y,vel.x,0)
				drawArrow(cmid.x,cpos.y,0,vel.y)
			end
		end
	end
	
	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.print("FPS: "..love.timer.getFPS() .. " | Particle Count: "..#PARTICLES)
end