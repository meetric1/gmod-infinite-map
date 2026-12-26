// Use an explicit request from physics callbacks. Changing either side of
// ShouldCollide, including its offset, must wait until simulation has ended.
local deferred = {}
function InfMap.defer_chunk_update(ent, chunk)
	if deferred[ent] then
		deferred[ent] = Vector(chunk)
		return
	end
	deferred[ent] = Vector(chunk)
	timer.Simple(0, function()
		local pending = deferred[ent]
		deferred[ent] = nil
		if pending and IsValid(ent) then InfMap.prop_update_chunk(ent, pending) end
	end)
end

// VPhysics can keep an existing contact even after CollisionRulesChanged
// vetoes the pair. Teleport each touching body in place to release the old
// contact without moving the entity, its other bones or its constraints.
local function refresh_contacts(ent)
	if !ent:IsSolid() or ent:IsPlayer() or ent:IsNPC() or IsValid(ent:GetParent()) then return end
	if !ent:GetPhysicsObject():IsValid() or ent:GetMoveType() != MOVETYPE_VPHYSICS then return end
	for i = 0, ent:GetPhysicsObjectCount() - 1 do
		local body = ent:GetPhysicsObjectNum(i)
		if !body:IsValid() or !body:IsCollisionEnabled() or !next(body:GetFrictionSnapshot()) then continue end
		local velocity, spin = body:GetVelocity(), body:GetAngleVelocity()
		body:InfMap_SetPos(body:InfMap_GetPos(), true)
		if body:GetVelocity() != velocity then body:SetVelocity(velocity) end
		if body:GetAngleVelocity() != spin then body:SetAngleVelocity(spin) end
	end
end

function InfMap.set_chunk_collision(ent, chunk)
	if !IsValid(ent) or !chunk then return false end
	deferred[ent] = nil
	local enabled = ent:GetCustomCollisionCheck()
	local moved = ent.CHUNK_OFFSET and ent.CHUNK_OFFSET != chunk
	if !ent.CHUNK_OFFSET or moved or !enabled then
		ent.CHUNK_OFFSET = Vector(chunk)
		if !enabled then ent:SetCustomCollisionCheck(true) end
		ent:CollisionRulesChanged()
		if SERVER and moved then refresh_contacts(ent) end
	end
	return true
end

// Our scripted colliders own their data tables. A separate readiness bit
// distinguishes the origin from an offset that has not been received yet.
local function read_chunk(ent)
	if ent.InfMapChunkPending then return end
	ent.InfMapChunkPending = true
	timer.Simple(0, function()
		if !IsValid(ent) then return end
		ent.InfMapChunkPending = nil
		if !ent:GetInfMapChunkReady() then return end
		local chunk = ent:GetInfMapChunk()
		if ent.CHUNK_OFFSET != chunk then InfMap.prop_update_chunk(ent, chunk) end
	end)
end

function InfMap.setup_chunk_vars(ent)
	ent:NetworkVar("Vector", 0, "InfMapChunk")
	ent:NetworkVar("Bool", 0, "InfMapChunkReady")
	if CLIENT then
		// Notifications precede assignment and can be absent at spawn.
		ent:NetworkVarNotify("InfMapChunk", read_chunk)
		ent:NetworkVarNotify("InfMapChunkReady", read_chunk)
		read_chunk(ent)
	end
end

if SERVER then
	util.AddNetworkString("infmap_particle")

	local function publish_chunk(ent, chunk)
		if ent.SetInfMapChunkReady then
			ent:SetInfMapChunk(chunk)
			ent:SetInfMapChunkReady(true)
		else
			ent:SetNW2Vector("CHUNK_OFFSET", chunk)
		end
	end

	local function apply_chunk(ent, chunk)
		local prev_chunk = ent.CHUNK_OFFSET
		if !InfMap.set_chunk_collision(ent, chunk) then return false end
		if prev_chunk != chunk and ent.CHUNK_CLONES then
			InfMap.clear_chunk_clones(ent)
		end

		local ok, err = pcall(hook.Run, "PropUpdateChunk", ent, chunk, prev_chunk)
		if !ok then ErrorNoHalt(err) end
		return IsValid(ent) and !ent:IsMarkedForDeletion()
	end

	function InfMap.prop_update_chunk(ent, chunk)
		if !IsValid(ent) or !apply_chunk(ent, chunk) then return end

		// Some vehicles expose GetDriver before their engine object is ready.
		if ent.GetDriver then
			local ok, driver = pcall(ent.GetDriver, ent)
			if ok and IsValid(driver) and driver != ent then
				InfMap.prop_update_chunk(driver, chunk)
			end
		end

		if ent:IsEFlagSet(EFL_SERVER_ONLY) or ent:IsConstraint() then return end
		publish_chunk(ent, chunk)

		if ent:IsPlayer() or ent:IsNPC() then
			for _, weapon in ipairs(ent:GetWeapons()) do
				if IsValid(weapon) and apply_chunk(weapon, chunk) then
					publish_chunk(weapon, chunk)
				end
			end
		end

		if !IsValid(ent:GetParent()) then
			for _, child in ipairs(InfMap.get_all_parents(ent)) do
				if child != ent then InfMap.prop_update_chunk(child, chunk) end
			end
		end
	end
else
	hook.Add("EntityNetworkedVarChanged", "infmap_networkchanged", function(ent, name, oldval, newval)
		if name != "CHUNK_OFFSET" or !newval or ent.GetInfMapChunkReady then return end
		InfMap.prop_update_chunk(ent, newval)
	end)

	hook.Add("InitPostEntity", "infmap_initialize", function()
		local ply = LocalPlayer()
		local chunk = ply:GetNW2Vector("CHUNK_OFFSET", false)
		if chunk then InfMap.prop_update_chunk(ply, chunk) end
	end)
end
