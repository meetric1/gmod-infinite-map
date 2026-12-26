// physgun, gravgun, and use support
local ply_objs = {}
local function pickup(ply, ent) ply_objs[ply] = ent end	// kind of cursed.. key = player, value = prop
local function drop(ply, ent) ply_objs[ply] = nil end	
hook.Add("OnPhysgunPickup", "infinite_detour", pickup)
hook.Add("PhysgunDrop", "infinte_detour", drop)

hook.Add("GravGunOnPickedUp", "infinite_detour", pickup)
hook.Add("GravGunOnDropped", "infinte_detour", drop)

hook.Add("OnPlayerPhysicsPickup", "infinite_detour", pickup)
hook.Add("OnPlayerPhysicsDrop", "infinte_detour", drop)
hook.Add("PlayerDisconnected", "infinite_release", drop)

// setting position kills all velocity for some reason
local source_bounds = 2^14 - 64
local function unfucked_SetPos(ent, pos, filter)
	if ent:GetParent():IsValid() then return end	// parents are local, dont setpos.. lets hope the parent entity itself was also teleported
	
	// clamp position inside source bounds incase contraption is massive
	// helps things like simphys cars not fucking die
	pos[1] = math.Clamp(pos[1], -source_bounds, source_bounds)
	pos[2] = math.Clamp(pos[2], -source_bounds, source_bounds)
	pos[3] = math.Clamp(pos[3], -source_bounds, source_bounds)

	// ragdoll moment
	if ent:IsRagdoll() then
		for i = 0, ent:GetPhysicsObjectCount() - 1 do
			local phys = ent:GetPhysicsObjectNum(i)
			local vel = phys:GetVelocity()
			local ang_vel = phys:GetAngleVelocity()
			local diff = phys:InfMap_GetPos() - ent:InfMap_GetPos()
		
			phys:InfMap_SetPos(pos + diff, true)
			phys:SetVelocity(vel)
			phys:SetAngleVelocity(ang_vel)
		end
	end
	
	ent:InfMap_SetPos(pos)
end

local function unfucked_SetVelAng(ent, vel, ang)
	if !IsValid(ent) then return end
	local phys = ent:GetPhysicsObject()
	
	if phys:IsValid() then 
		if ang then phys:SetAngles(ang) end
		phys:SetVelocity(vel)
	else
		if ang then ent:SetAngles(ang) end
		ent:SetVelocity(vel)
	end
end

local function update_entity(ent, pos, chunk)
	if ent:IsPlayer() then
		// carried props are teleported to the next chunk
		local carry = ply_objs[ent]
		if IsValid(carry) then
			// teleport entire contraption
			InfMap.constrained_status(carry)	// initialize constrained data
			local ent_pos = ent:InfMap_GetPos()

			for _, constrained_ent in ipairs(carry.CONSTRAINED_DATA) do
				if !constrained_ent:IsValid() or InfMap.filter_entities(constrained_ent) then continue end
				if constrained_ent != carry then
					constrained_ent:ForcePlayerDrop()
				end

				local constrained_vel = constrained_ent:GetVelocity()
				local constrained_ang = constrained_ent:GetAngles()

				InfMap.prop_update_chunk(constrained_ent, chunk)
				unfucked_SetPos(constrained_ent, pos + (constrained_ent:InfMap_GetPos() - ent_pos))
				unfucked_SetVelAng(constrained_ent, constrained_vel, constrained_ang)
				
			end
			InfMap.reset_constrained_data(carry)
		end
	end

	InfMap.prop_update_chunk(ent, chunk)
	unfucked_SetPos(ent, pos)
end

// which entities should be checked per frame
local all_ents = {}
local background
timer.Create("infinite_chunkmove_update", 0.1, 0, function()
	background = ents.GetAll()
	local count = 0
	for _, ent in ipairs(background) do
		local invalid = !ent.CHUNK_OFFSET
		invalid = invalid or InfMap.filter_entities(ent)
		invalid = invalid or ent:GetVelocity() == vector_origin
		invalid = invalid or IsValid(ent:GetParent())
		invalid = invalid or ent:IsPlayer() and !ent:Alive()
		
		if !invalid then
			count = count + 1
			all_ents[count] = ent
		end

		// gravhull support
		local ship = ent.MyShip or ent.InShip
		if IsValid(ship) then
			InfMap.gravhull_ents[ent] = ship
		else
			InfMap.gravhull_ents[ent] = nil
		end
	end
	for i = #all_ents, count + 1, -1 do
		all_ents[i] = nil
	end
end)

// gravhull prop chunk updater
InfMap.gravhull_ents = {}
hook.Add("Think", "infinite_gravhull_update", function()
	for ent, ship in pairs(InfMap.gravhull_ents) do
		if !IsValid(ent) or !IsValid(ship) then
			InfMap.gravhull_ents[ent] = nil
			continue
		end
		if ship.CHUNK_OFFSET != ent.CHUNK_OFFSET then
			InfMap.prop_update_chunk(ent, ship.CHUNK_OFFSET)
		end
	end
end)

// object wrapping, if in next chunk, put in next chunk and do localization math
hook.Add("Think", "infinite_chunkmove", function()
	local groups = {}
	for _, main_ent in ipairs(all_ents) do
		if !IsValid(main_ent) then continue end
		if !main_ent.CHUNK_OFFSET then continue end
		local main_ent_pos = main_ent:InfMap_GetPos()
		if !InfMap.in_chunk(main_ent_pos) then
			if !InfMap.constrained_status(main_ent, groups) or main_ent:IsPlayerHolding() then
				InfMap.reset_constrained_data(main_ent)
				continue
			end

			local pos, offset = InfMap.localize_vector(main_ent_pos)
			local final_chunk_offset = main_ent.CHUNK_OFFSET + offset

			local constrained_vel = {}
			local constrained_ang = {}
			// Snapshot the whole group once, including the lead entity.
			local members = main_ent.CONSTRAINED_DATA
			for v, constrained_ent in ipairs(members) do
				if !IsValid(constrained_ent) then continue end
				constrained_vel[v] = constrained_ent:GetVelocity()
				constrained_ang[v] = constrained_ent:GetAngles()
			end

			for _, constrained_ent in ipairs(members) do
				if main_ent == constrained_ent then continue end
				if !constrained_ent:IsValid() or InfMap.filter_entities(constrained_ent) then continue end
				constrained_ent:ForcePlayerDrop()
				local delta_pos = pos + (constrained_ent:InfMap_GetPos() - main_ent_pos)
				update_entity(constrained_ent, delta_pos, final_chunk_offset)
			end

			// update main ent
			update_entity(main_ent, pos, final_chunk_offset)

			// set vel+ang after teleport on constrained props
			for v, constrained_ent in ipairs(members) do
				unfucked_SetVelAng(constrained_ent,constrained_vel[v],constrained_ang[v])
			end
			InfMap.reset_constrained_data(main_ent)
		end
	end
end)

// Reuse the 26 adjacent chunk bounds for every parent in this map.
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
	if !ent.CHUNK_CLONES then return end
	for _, clone in pairs(ent.CHUNK_CLONES) do
		SafeRemoveEntity(clone)
	end
	ent.CHUNK_CLONES = nil
	ent.InfMapCloneRetry = nil
end

hook.Add("EntityRemoved", "infinite_clone_cleanup", function(ent)
	if active[ent] then InfMap.clear_chunk_clones(ent) end
end)

local function clone_radius(ent)
	if !ent.CHUNK_OFFSET or ent:IsMarkedForDeletion() or InfMap.filter_entities(ent) then return end
	if !ent:IsSolid() or !ent:GetModel() or IsValid(ent:GetParent()) then return end
	if ent:IsPlayer() and (ent:GetMoveType() == MOVETYPE_NOCLIP or !ent:Alive()) then return end
	local radius = ent:BoundingRadius()
	if radius >= 10 then return radius end
end

local function spawn_clone(ent, offset)
	local clone = ents.Create("infmap_clone")
	if !IsValid(clone) then return nil, "ents.Create failed" end
	local ok, err = pcall(function()
		clone:SetReferenceData(ent, offset)
		clone:Spawn()
	end)
	if ok and IsValid(clone) and !clone:IsMarkedForDeletion() then return clone end
	SafeRemoveEntity(clone)
	return nil, err or "physics initialization failed"
end

local function update_clones(ent)
	if checked[ent] then return end
	checked[ent] = true
	if !IsValid(ent) then
		active[ent] = nil
		return
	end

	local radius = clone_radius(ent)
	if !radius or InfMap.in_chunk(ent:InfMap_GetPos(), InfMap.chunk_size - radius) then
		if ent.CHUNK_CLONES then InfMap.clear_chunk_clones(ent) end
		return
	end

	prepare_neighbors(InfMap.chunk_size)
	local mins, maxs = ent:InfMap_WorldSpaceAABB()
	local clones = ent.CHUNK_CLONES or {}
	for i, cell in ipairs(neighbors) do
		local clone = clones[i]
		if !InfMap.intersect_box(mins, maxs, cell.mins, cell.maxs) then
			if clone then
				SafeRemoveEntity(clone)
				clones[i] = nil
			end
		elseif !IsValid(clone) or clone:IsMarkedForDeletion() then
			if ent.InfMapCloneRetry and CurTime() < ent.InfMapCloneRetry then continue end
			local created, err = spawn_clone(ent, cell.offset)
			clones[i] = created
			if !created then
				if !ent.InfMapCloneRetry then
					ErrorNoHalt("[InfMap] Cannot clone " .. tostring(ent) .. " in chunk " .. InfMap.ezcoord(ent.CHUNK_OFFSET + cell.offset) .. " (" .. tostring(err) .. ")\n")
				end
				ent.InfMapCloneRetry = CurTime() + 1
			else
				ent.InfMapCloneRetry = nil
			end
		else
			clone:SyncToParent()
		end
	end

	if next(clones) or ent.InfMapCloneRetry then
		ent.CHUNK_CLONES = clones
		active[ent] = true
	else
		ent.CHUNK_CLONES = nil
		active[ent] = nil
	end
end

// Check movers and existing clones every server frame. Spread the other
// entities over at most eight frames, sharing the movement scan's snapshot.
local cursor = 1
hook.Add("Think", "infinite_ccc", function()
	table.Empty(checked)
	for ent in pairs(active) do
		update_clones(ent)
	end
	for _, ent in ipairs(all_ents) do
		update_clones(ent)
	end
	background = background or ents.GetAll()
	local count = #background
	if cursor > count then cursor = 1 end
	local last = math.min(count, cursor + math.max(32, math.ceil(count / 8)) - 1)
	for index = cursor, last do
		update_clones(background[index])
	end
	cursor = last + 1
end)

// when players spawn reset them to 0,0,0 chunk
hook.Add("PlayerSpawn", "infmap_plyreset", function(ply, trans)
	InfMap.prop_update_chunk(ply, Vector())
end)

// if player enters seat from another chunk set them to that chunk
local function vehicle_edit(ply, veh)
	local co1 = ply.CHUNK_OFFSET
	local co2 = veh.CHUNK_OFFSET
	if co1 and co2 and co1 != co2 then
		InfMap.prop_update_chunk(ply, co2)
	end
end
hook.Add("PlayerEnteredVehicle", "infmap_seatreset", vehicle_edit)
hook.Add("PlayerLeaveVehicle", "infmap_seatreset", vehicle_edit)

// when entities are spawned, put them in designated chunks
local ent_unfilter = {
	rpg_missile = true,
	crossbow_bolt = true,
}
hook.Add("OnEntityCreated", "infinite_propreset", function(ent)
	timer.Simple(0, function()
		if !IsValid(ent) or ent:IsMarkedForDeletion() then return end
		if InfMap.filter_entities(ent) and !ent_unfilter[ent:GetClass()] then return end
		if !ent.CHUNK_OFFSET then
			local owner = ent:GetOwner()
			if !IsValid(owner) then owner = ent:GetParent() end
			InfMap.prop_update_chunk(ent, IsValid(owner) and owner.CHUNK_OFFSET or Vector())
		end
		// SetPos may have assigned an offset before Spawn made the entity solid.
		if IsValid(ent) and ent.CHUNK_OFFSET and !ent:IsMarkedForDeletion() then
			hook.Run("InfMapEnsureCollision", ent, ent.CHUNK_OFFSET)
		end
	end)
end)
