-- The canonical local interval is [-half_size, half_size) on each axis.
function InfMap.in_chunk(pos, size)
	local half_size = size or InfMap.chunk_size
	return pos[1] >= -half_size and pos[1] < half_size
		and pos[2] >= -half_size and pos[2] < half_size
		and pos[3] >= -half_size and pos[3] < half_size
end

function InfMap.localize_vector(pos, size)
	local half_size = size or InfMap.chunk_size
	local width = half_size * 2
	local floor = math.floor
	local x = floor((pos[1] + half_size) / width)
	local y = floor((pos[2] + half_size) / width)
	local z = floor((pos[3] + half_size) / width)

	-- Keep the residual in scalar precision. An intermediate Vector can
	-- round a position just below a seam into the next chunk.
	local wrapped = Vector(pos[1] - x * width, pos[2] - y * width, pos[3] - z * width)
	return wrapped, Vector(x, y, z)
end

function InfMap.unlocalize_vector(pos, chunk)
	return (chunk or Vector()) * InfMap.chunk_size * 2 + pos
end

function InfMap.intersect_box(min_a, max_a, min_b, max_b)
	local apart_x = max_b[1] < min_a[1] or min_b[1] > max_a[1]
	local apart_y = max_b[2] < min_a[2] or min_b[2] > max_a[2]
	local apart_z = max_b[3] < min_a[3] or min_b[3] > max_a[3]
	return not (apart_x or apart_y or apart_z)
end

-- Classes excluded from automatic chunk management.
InfMap.filter = InfMap.filter or {
	infmap_clone = true,
	infmap_obj_collider = true,
	physgun_beam = true,
	worldspawn = true,
	gmod_hands = true,
	info_particle_system = true,
	phys_spring = true,
	predicted_viewmodel = true,
	env_projectedtexture = true,
	keyframe_rope = true,
	hl2mp_ragdoll = true,
	env_skypaint = true,
	shadow_control = true,
	player_pickup = true,
	env_sun = true,
	info_player_start = true,
	scene_manager = true,
	ai_network = true,
	network = true,
	bodyque = true,
	gmod_gamerules = true,
	player_manager = true,
	soundent = true,
	env_flare = true,
	_firesmoke = true,
	func_brush = true,
	logic_auto = true,
	light_environment = true,
	env_laserdot = true,
	env_smokestack = true,
	env_rockettrail = true,
	rpg_missile = true,
	gmod_safespace_interior = true,
	env_fog_controller = true,
	sizehandler = true,
	crossbow_bolt = true,
}

InfMap.disable_pickup = InfMap.disable_pickup or {
	infmap_clone = true,
	infmap_obj_collider = true,
}

function InfMap.filter_entities(ent)
	if InfMap.filter[ent:GetClass()] then return true end
	if ent:EntIndex() == 0 then return true end
	if SERVER and ent:IsConstraint() then return true end
	return false
end

-- constraint.GetTable supports six endpoints. A pulley uses Ent1 and Ent4.
local endpoints = {"Ent1", "Ent2", "Ent3", "Ent4", "Ent5", "Ent6"}

function InfMap.get_all_constrained(main_ent)
	if not IsValid(main_ent) then return {} end
	local seen, members = {[main_ent] = true}, {main_ent}
	local index = 1
	while index <= #members do
		for _, link in pairs(constraint.GetTable(members[index])) do
			for _, key in ipairs(endpoints) do
				local other = link[key]
				if not seen[other] and IsValid(other) then
					seen[other] = true
					members[#members + 1] = other
				end
			end
		end
		index = index + 1
	end
	return members
end

-- Adapted from StarfallEx. Visit parents before non-player children.
function InfMap.get_all_parents(main_ent)
	local seen, members = {}, {}
	local function visit(ent)
		if seen[ent] then return end
		seen[ent] = true
		if not ent:IsValid() then return end

		members[#members + 1] = ent
		local parent = ent:GetParent()
		if parent then visit(parent) end
		for _, child in pairs(ent:GetChildren()) do
			if not child:IsPlayer() then visit(child) end
		end
	end

	visit(main_ent)
	return members
end

local function excluded_leader(ent)
	local phys = ent:GetPhysicsObject()
	local frozen = phys:IsValid() and not phys:IsMoveable()
	return InfMap.filter_entities(ent)
		or (not ent:IsSolid() and ent:GetNoDraw())
		or ent:GetParent():IsValid()
		or frozen
		or (ent:IsWeapon() and ent:GetOwner():IsValid())
end

-- A held member takes priority. Break ties by entity index.
local function build_group(ent, cache)
	local group = {members = InfMap.get_all_constrained(ent)}
	for _, member in ipairs(group.members) do
		if cache then cache[member] = group end
		local held = member:IsPlayerHolding()
		if not held and excluded_leader(member) then continue end

		local leader = group.leader
		if not leader or (held and not group.held)
			or (held == group.held and member:EntIndex() < leader:EntIndex()) then
			group.leader, group.held = member, held
		end
	end
	return group
end

-- The wrap pass owns the optional cache. A detached or thawed prop must
-- see the current constraints even when it is already beyond the seam.
function InfMap.constrained_status(ent, cache)
	local group = (cache and cache[ent]) or build_group(ent, cache)
	ent.CONSTRAINED_MAIN = group.leader == ent
	ent.CONSTRAINED_DATA = group.members
	return ent.CONSTRAINED_MAIN
end

function InfMap.reset_constrained_data(ent)
	ent.CONSTRAINED_DATA = nil
	ent.CONSTRAINED_MAIN = nil
end

function InfMap.ezcoord(chunk)
	return chunk[1] .. "," .. chunk[2] .. "," .. chunk[3]
end

-- Keep the original winding and diagonal for each clipped triangle.
-- Edge names give the ray direction, from the kept vertex to the discarded one.
local function clip_partial_triangle(a, b, c, keep_a, keep_b, keep_c, cut)
	if keep_a and keep_b then
		local ac, bc = cut(a, c), cut(b, c)
		return {a, b, ac, bc, ac, b}
	elseif keep_a and keep_c then
		local ab, cb = cut(a, b), cut(c, b)
		return {ab, c, a, c, ab, cb}
	elseif keep_b and keep_c then
		local ba, ca = cut(b, a), cut(c, a)
		return {b, c, ba, ca, ba, c}
	elseif keep_a then
		local ab, ac = cut(a, b), cut(a, c)
		return {a, ab, ac}
	elseif keep_b then
		local ba, bc = cut(b, a), cut(b, c)
		return {bc, ba, b}
	else
		local ca, cb = cut(c, a), cut(c, b)
		return {c, ca, cb}
	end
end

-- Accept raw vectors or mesh vertices with a pos field.
function InfMap.split_convex(tris, plane_pos, plane_dir)
	if not tris then return {} end
	local normal = plane_dir:GetNormalized()
	local result = {}
	local intersect = util.IntersectRayWithPlane
	local insert = table.insert
	local function cut(inside, outside)
		return intersect(inside, outside - inside, plane_pos, normal) or outside
	end

	for i = 1, #tris, 3 do
		local a, b, c = tris[i], tris[i + 1], tris[i + 2]
		if a.pos then
			a, b, c = a.pos, b.pos, c.pos
		end

		local keep_a = (a - plane_pos):Dot(normal) > 0
		local keep_b = (b - plane_pos):Dot(normal) > 0
		local keep_c = (c - plane_pos):Dot(normal) > 0

		if keep_a and keep_b and keep_c then
			insert(result, a)
			insert(result, b)
			insert(result, c)
		elseif keep_a or keep_b or keep_c then
			table.Add(result, clip_partial_triangle(a, b, c, keep_a, keep_b, keep_c, cut))
		end
	end
	return result
end
