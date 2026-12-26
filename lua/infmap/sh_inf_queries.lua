// Both realms expose coordinates relative to an origin chunk. On the server
// that origin is zero. On the client it moves with the local player.
InfMap.FindInSphere = InfMap.FindInSphere or ents.FindInSphere
function ents.FindInSphere(pos, radius)
	local results = {}
	for _, ent in ipairs(ents.GetAll()) do
		// Transform the sphere into the prop's frame so its OBB is axis aligned.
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
	if !filter then return true end
	if IsEntity(filter) then return ent != filter end
	if !istable(filter) then return filter(ent) end

	local class = ent:GetClass()
	for _, value in ipairs(filter) do
		if value == ent or value == class then return whitelist == true end
	end
	return !whitelist
end

// Clip the swept box to one axis at a time. Each recursive call visits only
// cells overlapping the time interval remaining from its parent. A diagonal
// line therefore takes work proportional to its length, not its bounding volume.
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
		local a = origin + velocity * enter
		local b = origin + velocity * leave
		local first = math.floor((math.min(a, b) + mins[axis] + half) / width)
		local last = math.floor((math.max(a, b) + maxs[axis] + half) / width)
		// Non-finite coordinates cannot be advanced by a numeric for loop.
		if first != first or last != last or first + 1 == first or last + 1 == last then return false end
		local step = 1
		if velocity < 0 then first, last, step = last, first, -1 end

		for index = first, last, step do
			local lo, hi = enter, leave
			if velocity != 0 then
				local center = index * width - origin
				local near = (center - half - maxs[axis]) / velocity
				local far = (center + half - mins[axis]) / velocity
				if velocity < 0 then near, far = far, near end
				lo, hi = math.max(enter, near), math.min(leave, far)
			end
			// Intervals on this axis are in entry order, even for a reverse ray.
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

local function trace(config, trace_func, mins, maxs, entity)
	local start = config.start or vector_origin
	local finish = config.endpos or vector_origin
	local delta = {finish[1] - start[1], finish[2] - start[2], finish[3] - start[3]}
	local viewer = CLIENT and LocalPlayer()
	local base = viewer and viewer.CHUNK_OFFSET or vector_origin
	local data = {}
	for key, value in pairs(config) do data[key] = value end
	// Each native call needs its own result. Only publish the chosen one.
	data.output, data.whitelist = nil, nil
	local chunk
	data.filter = function(candidate)
		if !IsValid(candidate) then return false end
		if (candidate.CHUNK_OFFSET or base) != chunk then return false end
		local target = original_entity(candidate)
		if config.ignoreworld and InfMap.disable_pickup[target:GetClass()] then return false end
		return matches_filter(config.filter, config.whitelist, target)
	end

	// Keep partial positions in scalar precision until they are local. A long
	// trace can otherwise skip a narrow prop when its endpoint rounds off.
	local function local_point(t, shift)
		if t == 0 then return start - shift end
		if t == 1 then return finish - shift end
		return Vector(
			start[1] - shift[1] + delta[1] * t,
			start[2] - shift[2] + delta[2] * t,
			start[3] - shift[3] + delta[3] * t
		)
	end

	local best, miss
	local ok = visit_chunks(start, delta, mins or vector_origin, maxs or vector_origin, function(cell, enter, leave)
		chunk = base + cell
		local shift = cell * (2 * InfMap.chunk_size)
		data.start = local_point(enter, shift)
		data.endpos = local_point(leave, shift)
		local result = trace_func(data, entity)
		if !result then return false end
		if !result.Hit then
			miss = result
			return
		end

		local fraction = enter + (result.Fraction or 1) * (leave - enter)
		if best and fraction >= best.Fraction then return end
		best = result
		best.Fraction = fraction
		best.HitPos = result.HitPos + shift
		if enter > 0 then
			// Starting a later segment inside a solid is a hit at its seam.
			best.StartSolid, best.AllSolid, best.FractionLeftSolid = false, false, 0
		elseif best.FractionLeftSolid then
			best.FractionLeftSolid = best.FractionLeftSolid * leave
			if leave < 1 then best.AllSolid = false end
		end
		return fraction
	end)
	if !ok then return end

	local result = best or miss
	if !result then return end
	result.StartPos = Vector(start)
	if !best then
		result.Fraction, result.HitPos = 1, Vector(finish)
	elseif IsValid(result.Entity) then
		result.Entity = original_entity(result.Entity)
		if InfMap.disable_pickup[result.Entity:GetClass()] then
			result.InfMapCollider = result.Entity
			result.Entity = game.GetWorld()
			result.HitWorld, result.HitNonWorld = true, false
		end
	end

	if config.output then
		config.output.InfMapCollider = nil
		config.output.Entity = result.Entity
		for key, value in pairs(result) do config.output[key] = value end
		return config.output
	end
	return result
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
	// TraceEntity uses the unrotated collision model.
	return trace(data, InfMap.TraceEntity, ent:OBBMins(), ent:OBBMaxs(), ent)
end
