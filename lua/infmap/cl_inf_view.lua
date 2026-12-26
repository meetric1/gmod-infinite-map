-- Source resets interpolation after a teleport. Only bridge short, continuous
-- steps across opposing faces of adjacent chunks, in the local player's view.
local function near_seam(pos)
	return math.max(math.abs(pos[1]), math.abs(pos[2]), math.abs(pos[3])) >= InfMap.chunk_size - 256
end

local function crossing_step(previous, pos, chunk)
	local delta = chunk - previous.chunk
	local edge = InfMap.chunk_size - 256
	for axis = 1, 3 do
		local step = delta[axis]
		if step ~= 0 then
			if math.abs(step) ~= 1 then return end
			if previous.pos[axis] * step < edge or pos[axis] * step > -edge then return end
		end
	end
	return pos - previous.pos + delta * (InfMap.chunk_size * 2)
end

local function local_view(ply)
	return ply == LocalPlayer() and ply == GetViewEntity() and ply:Alive()
end

-- The same frame may request the view more than once. Apply its correction
-- only to the original input, without advancing time again.
local function repeat_view(previous, eye, frame)
	if not previous or previous.frame ~= frame then return false end
	if previous.raw == eye then eye:Add(previous.eye - eye) end
	return true
end

local function walk_step(previous, ply, eye, dt)
	local tick = engine.TickInterval()
	local velocity = ply:GetVelocity()
	local direction, left = previous.direction, previous.left
	local step
	if ply.CHUNK_OFFSET ~= previous.chunk then
		step = crossing_step(previous, eye, ply.CHUNK_OFFSET)
		if not step then return end
		direction, left = velocity:GetNormalized(), tick * 4
	elseif direction then
		step = eye - previous.pos
	else
		return
	end

	-- Stop on a reversal, abrupt turn or teleport. Only remove excess forward
	-- travel, leaving aim, view bob and the player's predicted position alone.
	local speed = velocity:Length()
	if speed < 1 or direction:Dot(velocity) < 0.9 * speed then return end
	if step:Length() > speed * (dt + 2 * tick) + 2 then return end
	local ahead = step:Dot(direction) - dt * speed
	if ahead > 0 then
		eye:Add(direction * (-ahead * math.min(1, left / (2 * tick))))
	end
	if left > dt then return direction, left - dt end
end

local walking
hook.Add("CalcView", "infmap_seam_view", function(ply, eye)
	local chunk = ply.CHUNK_OFFSET
	if not chunk or not near_seam(eye) or not local_view(ply) or ply:InVehicle() then
		walking = nil
		return
	end
	local mode = ply:GetMoveType()
	if mode ~= MOVETYPE_WALK and mode ~= MOVETYPE_NOCLIP then
		walking = nil
		return
	end

	local frame, dt = FrameNumber(), FrameTime()
	if walking and (walking.ply ~= ply or walking.mode ~= mode) then walking = nil end
	if repeat_view(walking, eye, frame) then return end
	local raw = Vector(eye)
	local direction, left
	if walking and walking.frame + 1 == frame and dt > 0 and dt <= engine.TickInterval() * 3
		and (walking.direction or walking.chunk ~= chunk) then
		direction, left = walk_step(walking, ply, eye, dt)
	end
	local pos = Vector(eye)
	walking = {
		ply = ply, frame = frame, mode = mode, chunk = Vector(chunk), pos = pos,
		raw = raw, eye = pos, direction = direction, left = left
	}
end)

local function stock_view(car, ply)
	if not IsValid(car) or not local_view(ply) or ply:GetVehicle() ~= car then return false end
	if not car.CHUNK_OFFSET or car.CHUNK_OFFSET ~= ply.CHUNK_OFFSET or car:GetNoDraw() then return false end
	if not car.GetThirdPersonMode or car:GetThirdPersonMode() then return false end
	local class = car:GetClass()
	return class == "prop_vehicle_jeep" or class == "prop_vehicle_airboat"
end

-- A networked chassis can jump ahead by an entire interpolation interval and
-- hold still until the next samples catch up. Estimate that interval from the
-- last displayed speed and reject steps inconsistent with the direction.
local function vehicle_step(previous, pos, chunk, dt)
	local travel = crossing_step(previous, pos, chunk)
	local velocity = previous.velocity
	if not travel or not velocity then return end
	local distance, speed = travel:Length(), velocity:Length()
	if distance < 2 or distance > 128 or speed < 10 then return end
	if velocity:Dot(travel) < 0.95 * speed * distance then return end
	local interval = distance / speed
	if interval < 2 * dt or interval > 0.22 then return end
	return {direction = travel * (1 / distance), speed = speed, offset = -distance, left = 0.22, recovery = 0}
end

local mins, maxs = Vector(-4, -4, -4), Vector(4, 4, 4)
local function align_vehicle_view(step, car, ply, eye, dt, motion)
	step.left = step.left - dt
	if step.left <= 0 then return end

	-- Source can overshoot on resuming, then correct over two samples.
	-- Only absorb backsteps within that spike and behind the raw chassis.
	local expected = step.speed * dt
	local tick = step.speed * engine.TickInterval()
	local moved = motion and motion:Dot(step.direction) or 0
	if motion and (moved > 128 or motion:LengthSqr() - moved * moved > 64) then return end
	if moved < -1 and (step.recovery <= 0 or moved < step.offset) then return end
	step.recovery = moved > expected + tick and 2 or step.recovery - 1

	-- Follow the incoming speed, allowing at most one tick of lead.
	-- Blend back to the engine's position over the final 50 milliseconds.
	local offset = step.offset + expected - moved
	if offset < -128 then return end
	step.offset = math.min(offset, 8, tick)
	local shift = step.direction * (step.offset * math.min(1, step.left / 0.05))
	local trace = util.TraceHull({
		start = eye, endpos = eye + shift,
		mins = mins, maxs = maxs, filter = {car, ply}
	})
	if not trace or trace.Hit or trace.StartSolid then return end
	eye:Add(shift)
	return step
end

local driving, drawing
local function draw_vehicle(self)
	if not drawing or drawing.car ~= self or drawing.frame ~= FrameNumber()
		or drawing.eye:DistToSqr(EyePos()) > 0.01 or not stock_view(self, drawing.ply) then
		self:DrawModel()
		return
	end

	-- Keep the cockpit fixed relative to the driver without changing the
	-- vehicle's position, bones or the camera used for the rest of the scene.
	cam.Start3D(drawing.raw)
	local ok, err = pcall(self.DrawModel, self)
	cam.End3D()
	if not ok then ErrorNoHalt(err) end
end

local function restore_vehicle()
	if not drawing then return end
	local car = drawing.car
	if IsValid(car) and car.RenderOverride == draw_vehicle then car.RenderOverride = nil end
	drawing = nil
end

hook.Add("CalcVehicleView", "infmap_vehicle_view", function(car, ply, view)
	local frame, dt = FrameNumber(), FrameTime()
	if drawing and drawing.frame ~= frame then restore_vehicle() end
	if not stock_view(car, ply) or (car.RenderOverride and car.RenderOverride ~= draw_vehicle) then
		driving = nil
		return
	end
	local pos, chunk = car:InfMap_GetPos(), car.CHUNK_OFFSET
	if not near_seam(pos) then
		driving = nil
		return
	end

	if driving and (driving.car ~= car or driving.ply ~= ply) then driving = nil end
	local eye = view.origin
	if repeat_view(driving, eye, frame) then return end
	local raw = Vector(eye)
	local velocity, motion, step
	if driving and driving.frame + 1 == frame and dt > 0 and dt <= 0.05 then
		if driving.chunk ~= chunk then
			step = vehicle_step(driving, pos, chunk, dt)
		else
			motion = pos - driving.pos
			velocity = motion * (1 / dt)
			step = driving.step
		end
		if step then step = align_vehicle_view(step, car, ply, eye, dt, motion) end
	end
	driving = {
		car = car, ply = ply, frame = frame, chunk = Vector(chunk), pos = Vector(pos),
		velocity = velocity, step = step, raw = raw, eye = Vector(eye)
	}
end)

hook.Add("RenderScene", "infmap_vehicle_view", function(eye)
	local frame = FrameNumber()
	if drawing and drawing.frame ~= frame then restore_vehicle() end
	if drawing or not driving or not driving.step or driving.frame ~= frame then return end
	if driving.eye:DistToSqr(eye) > 0.01 or not stock_view(driving.car, driving.ply) then return end
	if driving.car.RenderOverride then return end
	drawing = driving
	drawing.car.RenderOverride = draw_vehicle
end)
hook.Add("PostRender", "infmap_vehicle_view", restore_vehicle)
