-- Players can carry props with the physics gun, gravity gun or use key.
local carried = {}

local function pickup(ply, ent)
	carried[ply] = ent
end

local function drop(ply, ent)
	carried[ply] = nil
end

hook.Add("OnPhysgunPickup", "infinite_detour", pickup)
hook.Add("PhysgunDrop", "infinte_detour", drop)
hook.Add("GravGunOnPickedUp", "infinite_detour", pickup)
hook.Add("GravGunOnDropped", "infinte_detour", drop)
hook.Add("OnPlayerPhysicsPickup", "infinite_detour", pickup)
hook.Add("OnPlayerPhysicsDrop", "infinte_detour", drop)
hook.Add("PlayerDisconnected", "infinite_release", drop)

local function move_ragdoll(ent, pos)
	for i = 0, ent:GetPhysicsObjectCount() - 1 do
		local body = ent:GetPhysicsObjectNum(i)
		local velocity = body:GetVelocity()
		local spin = body:GetAngleVelocity()
		local offset = body:InfMap_GetPos() - ent:InfMap_GetPos()

		body:InfMap_SetPos(pos + offset, true)
		body:SetVelocity(velocity)
		body:SetAngleVelocity(spin)
	end
end

-- Native Teleport moves the entire assembly in one step. SetPos can leave
-- wheels behind or interpolate a ragdoll's bones across the whole map.
local function teleport_assembly(point, ent, pos)
	point:SetKeyValue("target", "!activator")
	point:InfMap_SetPos(pos)
	point:SetAngles(ent:GetAngles())
	point:Spawn()
	point:Activate()
	point:Input("Teleport", ent, ent)
end

local function move_assembly(ent, pos, ragdoll)
	local count = ent:GetPhysicsObjectCount()
	if count <= 1 or ent:GetClass() == "prop_vehicle_airboat" then return false end

	-- The group restores the chassis. For ragdolls, body zero is the pelvis
	-- and has its own orientation and motion like every other bone.
	local bodies = {}
	for i = ragdoll and 0 or 1, count - 1 do
		local body = ent:GetPhysicsObjectNum(i)
		if IsValid(body) then
			bodies[body] = {velocity = body:GetVelocity(), spin = body:GetAngleVelocity()}
		end
	end

	local point = ents.Create("point_teleport")
	if not IsValid(point) then return false end
	local ok, err = pcall(teleport_assembly, point, ent, pos)
	if IsValid(point) then point:Remove() end
	if not ok then ErrorNoHalt(err) end
	if not IsValid(ent) then return true end
	if ent:InfMap_GetPos():DistToSqr(pos) > 0.01 then return false end

	for body, state in pairs(bodies) do
		if not IsValid(body) then continue end
		if body:GetVelocity() ~= state.velocity then body:SetVelocity(state.velocity) end
		if body:GetAngleVelocity() ~= state.spin then body:SetAngleVelocity(state.spin) end
	end
	return true
end

local source_bounds = 2^14 - 64
local function move_to_local_position(ent, pos)
	if ent:GetParent():IsValid() then return end

	-- Keep every part of a large contraption within Source's bounds.
	pos[1] = math.Clamp(pos[1], -source_bounds, source_bounds)
	pos[2] = math.Clamp(pos[2], -source_bounds, source_bounds)
	pos[3] = math.Clamp(pos[3], -source_bounds, source_bounds)

	local ragdoll = ent:IsRagdoll()
	if (ragdoll or ent:IsVehicle()) and move_assembly(ent, pos, ragdoll) then return end
	if ragdoll then move_ragdoll(ent, pos) end
	ent:InfMap_SetPos(pos)
end

-- The engine physgun traces in local coordinates. Bring a remote prop and
-- its connected bodies into reach without changing their world positions.
local function can_shift_prop(ent, chunk)
	if not IsValid(ent) or ent:IsMarkedForDeletion() or ent.CHUNK_OFFSET ~= chunk then return false end
	if ent:IsPlayerHolding() or IsValid(ent:GetParent()) or ent:IsVehicle() then return false end
	if ent:IsPlayer() or ent:IsNPC() or ent:IsWeapon() or InfMap.filter_entities(ent) then return false end
	if InfMap.disable_pickup[ent:GetClass()] or ent:GetMoveType() ~= MOVETYPE_VPHYSICS then return false end
	if ent:GetPhysicsObjectCount() ~= 1 or not IsValid(ent:GetPhysicsObject()) then return false end

	-- The world is not a valid entity and is omitted by get_all_constrained.
	for _, link in pairs(constraint.GetTable(ent)) do
		for i = 1, 6 do
			if link["Ent" .. i] == game.GetWorld() then return false end
		end
	end
	return true
end

local function shift_prop(ent, chunk)
	local origin = ent.CHUNK_OFFSET
	if not origin or origin == chunk then return false end
	local delta = (origin - chunk) * (InfMap.chunk_size * 2)
	local group = InfMap.get_all_constrained(ent)
	local states = {}
	for _, member in ipairs(group) do
		if not can_shift_prop(member, origin) then return false end
		local pos = member:InfMap_GetPos() + delta
		if not InfMap.in_chunk(pos, source_bounds - member:BoundingRadius()) then return false end
		local phys = member:GetPhysicsObject()
		states[member] = {pos = pos, body = phys, velocity = phys:GetVelocity(),
			spin = phys:GetAngleVelocity(), asleep = phys:IsAsleep()}
	end

	for _, member in ipairs(group) do
		if not IsValid(member) then continue end
		-- Clones can remain in the trace until deferred removal completes.
		if member.CHUNK_CLONES then
			for _, clone in pairs(member.CHUNK_CLONES) do
				if IsValid(clone) then clone:SetNotSolid(true) end
			end
		end
		InfMap.prop_update_chunk(member, chunk)
		if IsValid(member) then move_to_local_position(member, states[member].pos) end
	end
	for _, state in pairs(states) do
		local phys = state.body
		if not IsValid(phys) then continue end
		if phys:GetVelocity() ~= state.velocity then phys:SetVelocity(state.velocity) end
		if phys:GetAngleVelocity() ~= state.spin then phys:SetAngleVelocity(state.spin) end
		if state.asleep and not phys:IsAsleep() then phys:Sleep() end
	end
	return true
end

local physgun_range = GetConVar("physgun_maxrange")
local aimed = {}
hook.Add("PlayerDisconnected", "infmap_physgun_cleanup", function(ply)
	aimed[ply] = nil
end)

hook.Add("SetupMove", "infmap_physgun_reach", function(ply, mv, cmd)
	if not mv:KeyDown(IN_ATTACK) then
		aimed[ply] = nil
		return
	end
	if not ply.CHUNK_OFFSET or IsValid(carried[ply]) then return end
	if not ply:Alive() or ply:InVehicle() then return end
	local weapon = ply:GetActiveWeapon()
	if not IsValid(weapon) or weapon:GetClass() ~= "weapon_physgun" then return end
	local range = math.min(physgun_range and physgun_range:GetFloat() or 4096, source_bounds * 2)
	if range <= 0 or InfMap.in_chunk(ply:InfMap_GetShootPos(), InfMap.chunk_size - range) then return end

	local start = ply:GetShootPos()
	local tr = util.TraceLine({start = start, endpos = start + cmd:GetViewAngles():Forward() * range,
		mask = MASK_SHOT, filter = ply})
	local ent = tr and tr.Entity
	-- Holding fire may sweep onto a new target. Only try each target once
	-- while the player keeps aiming at it, even when pickup is denied.
	if aimed[ply] == ent then return end
	aimed[ply] = ent
	if not IsValid(ent) or not ent.CHUNK_OFFSET or ent.CHUNK_OFFSET == ply.CHUNK_OFFSET then return end
	if ent.PhysgunDisabled or not ent:IsSolid() then return end
	local original, staged = ent.CHUNK_OFFSET, ply.CHUNK_OFFSET
	if not shift_prop(ent, staged) then return end

	-- Leave pickup and permissions to the engine. Undo misses and denials.
	timer.Simple(0, function()
		if not IsValid(ent) or ent.CHUNK_OFFSET ~= staged or carried[ply] == ent then return end
		if not ent:IsPlayerHolding() then shift_prop(ent, original) end
	end)
end)

-- Frozen and stationary drops will not be handled by the mover scan.
local function release_prop(ply, ent)
	if not IsValid(ent) or not ent.CHUNK_OFFSET then return end
	timer.Simple(0, function()
		if not IsValid(ent) or not ent.CHUNK_OFFSET or ent:IsPlayerHolding() then return end
		local pos = ent:InfMap_GetPos()
		if InfMap.in_chunk(pos) then return end
		local _, offset = InfMap.localize_vector(pos)
		shift_prop(ent, ent.CHUNK_OFFSET + offset)
	end)
end

hook.Add("PhysgunDrop", "infmap_physgun_release", release_prop)
hook.Add("OnPhysgunFreeze", "infmap_physgun_release", function(_, _, ent, ply)
	release_prop(ply, ent)
end)

local function restore_motion(ent, velocity, angles)
	-- Ragdoll bodies already have their individual motion and pose.
	if not IsValid(ent) or ent:IsRagdoll() then return end
	local phys = ent:GetPhysicsObject()
	local target = phys:IsValid() and phys or ent
	if angles then target:SetAngles(angles) end
	target:SetVelocity(velocity)
end

local function move_carried_group(ply, pos, chunk)
	local held = carried[ply]
	if not IsValid(held) then return end
	InfMap.constrained_status(held)
	local player_pos = ply:InfMap_GetPos()

	for _, member in ipairs(held.CONSTRAINED_DATA) do
		if not member:IsValid() or InfMap.filter_entities(member) then continue end
		if member ~= held then member:ForcePlayerDrop() end

		local velocity = member:GetVelocity()
		local angles = member:GetAngles()
		InfMap.prop_update_chunk(member, chunk)
		move_to_local_position(member, pos + (member:InfMap_GetPos() - player_pos))
		restore_motion(member, velocity, angles)
	end
	InfMap.reset_constrained_data(held)
end

local function move_entity(ent, pos, chunk)
	if ent:IsPlayer() then move_carried_group(ent, pos, chunk) end
	InfMap.prop_update_chunk(ent, chunk)
	move_to_local_position(ent, pos)
end

local function is_mover(ent)
	if not ent.CHUNK_OFFSET or InfMap.filter_entities(ent) then return false end
	if ent:GetVelocity() == vector_origin or IsValid(ent:GetParent()) then return false end
	return not (ent:IsPlayer() and not ent:Alive())
end

-- Movers and the background clone scan share one snapshot of all entities.
local movers = {}
local snapshot
timer.Create("infinite_chunkmove_update", 0.1, 0, function()
	snapshot = ents.GetAll()
	local count = 0
	for _, ent in ipairs(snapshot) do
		if is_mover(ent) then
			count = count + 1
			movers[count] = ent
		end

		local ship = ent.MyShip or ent.InShip
		if IsValid(ship) then
			InfMap.gravhull_ents[ent] = ship
		else
			InfMap.gravhull_ents[ent] = nil
		end
	end
	for i = #movers, count + 1, -1 do
		movers[i] = nil
	end
end)

InfMap.gravhull_ents = {}
hook.Add("Think", "infinite_gravhull_update", function()
	for ent, ship in pairs(InfMap.gravhull_ents) do
		if not IsValid(ent) or not IsValid(ship) then
			InfMap.gravhull_ents[ent] = nil
			continue
		end
		if ship.CHUNK_OFFSET ~= ent.CHUNK_OFFSET then
			InfMap.prop_update_chunk(ent, ship.CHUNK_OFFSET)
		end
	end
end)

local function snapshot_motion(members)
	local velocities, angles = {}, {}
	for i, member in ipairs(members) do
		if not IsValid(member) then continue end
		velocities[i] = member:GetVelocity()
		angles[i] = member:GetAngles()
	end
	return velocities, angles
end

local function wrap_group(leader, origin)
	local pos, offset = InfMap.localize_vector(origin)
	local chunk = leader.CHUNK_OFFSET + offset
	local members = leader.CONSTRAINED_DATA
	local velocities, angles = snapshot_motion(members)

	-- Move the leader last so all relative positions use the same origin.
	for _, member in ipairs(members) do
		if leader == member then continue end
		if not member:IsValid() or InfMap.filter_entities(member) then continue end
		member:ForcePlayerDrop()
		local destination = pos + (member:InfMap_GetPos() - origin)
		move_entity(member, destination, chunk)
	end
	move_entity(leader, pos, chunk)

	-- Teleports can reset velocity. Restore the whole group after moving it.
	for i, member in ipairs(members) do
		restore_motion(member, velocities[i], angles[i])
	end
end

hook.Add("Think", "infinite_chunkmove", function()
	local groups = {}
	for _, ent in ipairs(movers) do
		if not IsValid(ent) or not ent.CHUNK_OFFSET then continue end
		local origin = ent:InfMap_GetPos()
		if InfMap.in_chunk(origin) then continue end

		if InfMap.constrained_status(ent, groups) and not ent:IsPlayerHolding() then
			wrap_group(ent, origin)
		end
		InfMap.reset_constrained_data(ent)
	end
end)

-- Reuse the 26 adjacent chunk bounds for every parent in this map.
local neighbors, neighbor_size = {}, nil

local function prepare_neighbors(size)
	if size == neighbor_size then return end
	neighbor_size = size
	local extent = Vector(size, size, size)
	local index = 0
	for z = -1, 1 do
		for y = -1, 1 do
			for x = -1, 1 do
				if x == 0 and y == 0 and z == 0 then continue end
				index = index + 1
				local offset = Vector(x, y, z)
				local center = offset * (2 * size)
				neighbors[index] = {offset = offset, mins = center - extent, maxs = center + extent}
			end
		end
	end
end

local active, checked = {}, {}

function InfMap.clear_chunk_clones(ent)
	active[ent] = nil
	if not ent.CHUNK_CLONES then return end
	for _, clone in pairs(ent.CHUNK_CLONES) do
		SafeRemoveEntity(clone)
	end
	ent.CHUNK_CLONES = nil
	ent.InfMapCloneRetry = nil
end

hook.Add("EntityRemoved", "infinite_clone_cleanup", function(ent)
	if active[ent] then InfMap.clear_chunk_clones(ent) end
end)

local function needs_clones(ent)
	if not ent.CHUNK_OFFSET or ent:IsMarkedForDeletion() or InfMap.filter_entities(ent) then return end
	if not ent:IsSolid() or not ent:GetModel() then return end

	-- Only check parent and player state for bodies that could reach a seam.
	local radius = ent:BoundingRadius()
	if not (radius >= 10) or InfMap.in_chunk(ent:InfMap_GetPos(), InfMap.chunk_size - radius) then return end
	if IsValid(ent:GetParent()) then return end
	if ent:IsPlayer() and (ent:GetMoveType() == MOVETYPE_NOCLIP or not ent:Alive()) then return end
	return true
end

local function spawn_clone(ent, offset)
	local clone = ents.Create("infmap_clone")
	if not IsValid(clone) then return nil, "ents.Create failed" end
	local ok, err = pcall(function()
		clone:SetReferenceData(ent, offset)
		clone:Spawn()
	end)
	if ok and IsValid(clone) and not clone:IsMarkedForDeletion() then return clone end
	SafeRemoveEntity(clone)
	return nil, err or "physics initialization failed"
end

-- Retry failures per parent and report only the first failed attempt.
local function create_missing_clone(ent, clones, index, offset)
	if ent.InfMapCloneRetry and CurTime() < ent.InfMapCloneRetry then return end
	local clone, err = spawn_clone(ent, offset)
	clones[index] = clone
	if clone then
		ent.InfMapCloneRetry = nil
		return
	end

	if not ent.InfMapCloneRetry then
		ErrorNoHalt("[InfMap] Cannot clone " .. tostring(ent)
			.. " in chunk " .. InfMap.ezcoord(ent.CHUNK_OFFSET + offset)
			.. " (" .. tostring(err) .. ")\n")
	end
	ent.InfMapCloneRetry = CurTime() + 1
end

local function sync_neighbors(ent)
	prepare_neighbors(InfMap.chunk_size)
	local mins, maxs = ent:InfMap_WorldSpaceAABB()
	local clones = ent.CHUNK_CLONES or {}
	for i, cell in ipairs(neighbors) do
		local clone = clones[i]
		if not InfMap.intersect_box(mins, maxs, cell.mins, cell.maxs) then
			if clone then
				SafeRemoveEntity(clone)
				clones[i] = nil
			end
		elseif not IsValid(clone) or clone:IsMarkedForDeletion() then
			create_missing_clone(ent, clones, i, cell.offset)
		else
			clone:SyncToParent()
		end
	end
	return clones
end

local function update_clones(ent, priority)
	if checked[ent] then return end
	-- The snapshot lists each entity once. Only earlier passes can overlap it.
	if priority then checked[ent] = true end
	if not IsValid(ent) then
		active[ent] = nil
		return
	end

	if not needs_clones(ent) then
		if ent.CHUNK_CLONES then InfMap.clear_chunk_clones(ent) end
		return
	end

	local clones = sync_neighbors(ent)
	if next(clones) or ent.InfMapCloneRetry then
		ent.CHUNK_CLONES = clones
		active[ent] = true
	else
		ent.CHUNK_CLONES = nil
		active[ent] = nil
	end
end

-- Spread the background scan over at most eight server frames.
local cursor = 1
local function scan_background()
	snapshot = snapshot or ents.GetAll()
	local count = #snapshot
	if cursor > count then cursor = 1 end
	local batch_size = math.max(32, math.ceil(count / 8))
	local last = math.min(count, cursor + batch_size - 1)
	for index = cursor, last do
		update_clones(snapshot[index])
	end
	cursor = last + 1
end

hook.Add("Think", "infinite_ccc", function()
	table.Empty(checked)
	for ent in pairs(active) do
		update_clones(ent, true)
	end
	for _, ent in ipairs(movers) do
		update_clones(ent, true)
	end
	scan_background()
end)

hook.Add("PlayerSpawn", "infmap_plyreset", function(ply, trans)
	InfMap.prop_update_chunk(ply, Vector())
end)

local function sync_vehicle_chunk(ply, vehicle)
	local player_chunk = ply.CHUNK_OFFSET
	local vehicle_chunk = vehicle.CHUNK_OFFSET
	if player_chunk and vehicle_chunk and player_chunk ~= vehicle_chunk then
		InfMap.prop_update_chunk(ply, vehicle_chunk)
	end
end

hook.Add("PlayerEnteredVehicle", "infmap_seatreset", sync_vehicle_chunk)
hook.Add("PlayerLeaveVehicle", "infmap_seatreset", sync_vehicle_chunk)

-- These projectiles need an initial offset even though movement skips them.
local spawn_exceptions = {
	rpg_missile = true,
	crossbow_bolt = true,
}

local function initialize_chunk(ent)
	if not IsValid(ent) or ent:IsMarkedForDeletion() then return end
	if InfMap.filter_entities(ent) and not spawn_exceptions[ent:GetClass()] then return end
	if not ent.CHUNK_OFFSET then
		local owner = ent:GetOwner()
		if not IsValid(owner) then owner = ent:GetParent() end
		InfMap.prop_update_chunk(ent, IsValid(owner) and owner.CHUNK_OFFSET or Vector())
	end

	-- SetPos may have assigned an offset before Spawn made the entity solid.
	if IsValid(ent) and ent.CHUNK_OFFSET and not ent:IsMarkedForDeletion() then
		hook.Run("InfMapEnsureCollision", ent, ent.CHUNK_OFFSET)
	end
end

hook.Add("OnEntityCreated", "infinite_propreset", function(ent)
	timer.Simple(0, function()
		initialize_chunk(ent)
	end)
end)
