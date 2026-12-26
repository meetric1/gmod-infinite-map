-- The server exposes world coordinates. The client's origin moves with the
-- local player. Entity detours already account for that difference.
-- Box and cone queries by LiddulBOFH.
InfMap.FindInBox = InfMap.FindInBox or ents.FindInBox
function ents.FindInBox(mins, maxs)
	local results = {}
	for _, ent in ipairs(ents.GetAll()) do
		if ent:WorldSpaceCenter():WithinAABox(mins, maxs) then
			results[#results + 1] = ent
		end
	end
	return results
end

InfMap.FindInCone = InfMap.FindInCone or ents.FindInCone
function ents.FindInCone(pos, normal, radius, angle_cos)
	local extent = Vector(radius, radius, radius)
	local candidates = ents.FindInBox(pos - extent, pos + extent)
	local results = {}
	for _, ent in ipairs(candidates) do
		local direction = (ent:GetPos() - pos):GetNormalized()
		if normal:Dot(direction) >= angle_cos then
			results[#results + 1] = ent
		end
	end
	return results
end

InfMap.FindInSphere = InfMap.FindInSphere or ents.FindInSphere
function ents.FindInSphere(pos, radius)
	local results = {}
	for _, ent in ipairs(ents.GetAll()) do
		-- Transform the sphere into the prop's frame so its OBB is axis aligned.
		if util.IsBoxIntersectingSphere(ent:OBBMins(), ent:OBBMaxs(), ent:WorldToLocal(pos), radius) then
			results[#results + 1] = ent
		end
	end
	return results
end

local function original_entity(ent)
	if ent:GetClass() == "infmap_clone" and ent.GetReferenceParent then
		local parent = ent:GetReferenceParent()
		if IsValid(parent) then return parent end
	end
	return ent
end

local function matches_filter(filter, whitelist, ent)
	if not filter then return true end
	if IsEntity(filter) then return ent ~= filter end
	if not istable(filter) then return filter(ent) end

	local class = ent:GetClass()
	for _, value in ipairs(filter) do
		if value == ent or value == class then return whitelist == true end
	end
	return not whitelist
end

-- Project the sweep onto one axis and enumerate chunks in entry order.
local function chunk_range(origin, velocity, mins, maxs, half, width, enter, leave)
	local a = origin + velocity * enter
	local b = origin + velocity * leave
	local first = math.floor((math.min(a, b) + mins + half) / width)
	local last = math.floor((math.max(a, b) + maxs + half) / width)
	-- A numeric loop cannot advance at non-finite or excessively large indices.
	if first ~= first or last ~= last or first + 1 == first or last + 1 == last then return end
	if velocity < 0 then return last, first, -1 end
	return first, last, 1
end

local function clip_interval(center, velocity, mins, maxs, half, enter, leave)
	if velocity == 0 then return enter, leave end
	local near = (center - half - maxs) / velocity
	local far = (center + half - mins) / velocity
	if velocity < 0 then near, far = far, near end
	return math.max(enter, near), math.min(leave, far)
end

-- Each axis visits only cells overlapping the interval left by its parent.
-- This keeps the cost of a diagonal line proportional to its length.
local function visit_chunks(start, delta, mins, maxs, visit)
	local half = InfMap.chunk_size
	local width = half * 2
	local cell = {}
	local cutoff = math.huge

	local function walk(axis, enter, leave)
		if axis == 4 then
			local fraction = visit(Vector(cell[1], cell[2], cell[3]), enter, leave)
			if fraction == false then return false end
			if fraction then cutoff = fraction end
			return true
		end

		local origin, velocity = start[axis], delta[axis]
		local first, last, step = chunk_range(origin, velocity, mins[axis], maxs[axis], half, width, enter, leave)
		if not first then return false end
		for index = first, last, step do
			local center = index * width - origin
			local lo, hi = clip_interval(center, velocity, mins[axis], maxs[axis], half, enter, leave)
			if lo >= cutoff then break end
			if lo <= hi then
				cell[axis] = index
				if walk(axis + 1, lo, hi) == false then return false end
			end
		end
		return true
	end

	return walk(1, 0, 1)
end

-- Preserve scalar precision until the point is local to avoid rounding a
-- long trace past a narrow prop.
local function local_point(start, finish, delta, t, shift)
	if t == 0 then return start - shift end
	if t == 1 then return finish - shift end
	return Vector(
		start[1] - shift[1] + delta[1] * t,
		start[2] - shift[2] + delta[2] * t,
		start[3] - shift[3] + delta[3] * t
	)
end

local function translate_hit(hit, fraction, shift, enter, leave)
	hit.Fraction = fraction
	hit.HitPos = hit.HitPos + shift
	if enter > 0 then
		-- A later segment starting inside a solid hits at its seam.
		hit.StartSolid, hit.AllSolid, hit.FractionLeftSolid = false, false, 0
	elseif hit.FractionLeftSolid then
		hit.FractionLeftSolid = hit.FractionLeftSolid * leave
		if leave < 1 then hit.AllSolid = false end
	end
end

local function publish_result(best, miss, start, finish, output)
	local result = best or miss
	if not result then return end
	result.StartPos = Vector(start)
	if not best then
		result.Fraction, result.HitPos = 1, Vector(finish)
	elseif IsValid(result.Entity) then
		result.Entity = original_entity(result.Entity)
		if InfMap.disable_pickup[result.Entity:GetClass()] then
			result.InfMapCollider = result.Entity
			result.Entity = game.GetWorld()
			result.HitWorld, result.HitNonWorld = true, false
		end
	end

	if not output then return result end
	output.InfMapCollider = nil
	output.Entity = result.Entity
	for key, value in pairs(result) do output[key] = value end
	return output
end

local function trace(config, trace_func, mins, maxs, entity)
	local start = config.start or vector_origin
	local finish = config.endpos or vector_origin
	local delta = {finish[1] - start[1], finish[2] - start[2], finish[3] - start[3]}
	local viewer = CLIENT and LocalPlayer()
	local base = viewer and viewer.CHUNK_OFFSET or vector_origin
	local chunk

	-- Share input parameters across segments, keeping each native result separate.
	local data = {}
	for key, value in pairs(config) do data[key] = value end
	data.output, data.whitelist = nil, nil
	data.filter = function(candidate)
		if not IsValid(candidate) then return false end
		if (candidate.CHUNK_OFFSET or base) ~= chunk then return false end
		local target = original_entity(candidate)
		if config.ignoreworld and InfMap.disable_pickup[target:GetClass()] then return false end
		return matches_filter(config.filter, config.whitelist, target)
	end

	local best, miss
	local function trace_segment(cell, enter, leave)
		chunk = base + cell
		local shift = cell * (2 * InfMap.chunk_size)
		data.start = local_point(start, finish, delta, enter, shift)
		data.endpos = local_point(start, finish, delta, leave, shift)
		local result = trace_func(data, entity)
		if not result then return false end
		if not result.Hit then
			miss = result
			return
		end

		local fraction = enter + (result.Fraction or 1) * (leave - enter)
		if best and fraction >= best.Fraction then return end
		best = result
		translate_hit(best, fraction, shift, enter, leave)
		return fraction
	end

	if not visit_chunks(start, delta, mins or vector_origin, maxs or vector_origin, trace_segment) then return end
	return publish_result(best, miss, start, finish, config.output)
end

InfMap.TraceLine = InfMap.TraceLine or util.TraceLine
function util.TraceLine(data)
	return trace(data, InfMap.TraceLine)
end

InfMap.TraceHull = InfMap.TraceHull or util.TraceHull
function util.TraceHull(data)
	return trace(data, InfMap.TraceHull, data.mins, data.maxs)
end

InfMap.TraceEntity = InfMap.TraceEntity or util.TraceEntity
function util.TraceEntity(data, ent)
	-- TraceEntity uses the unrotated collision model.
	return trace(data, InfMap.TraceEntity, ent:OBBMins(), ent:OBBMaxs(), ent)
end
