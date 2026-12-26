-- Physics callbacks must defer offset changes until simulation has ended.
-- Keep the latest request and schedule only one callback per entity.
local deferred = {}

function InfMap.defer_chunk_update(ent, chunk)
	local queued = deferred[ent]
	deferred[ent] = Vector(chunk)
	if queued then return end

	timer.Simple(0, function()
		local pending = deferred[ent]
		deferred[ent] = nil
		if pending and IsValid(ent) then InfMap.prop_update_chunk(ent, pending) end
	end)
end

-- VPhysics can retain a contact after CollisionRulesChanged vetoes the pair.
-- Teleport only the touching body in place and restore any lost velocity.
local function refresh_body(body)
	if not body:IsValid() or not body:IsCollisionEnabled() then return end
	if not next(body:GetFrictionSnapshot()) then return end

	local velocity, spin = body:GetVelocity(), body:GetAngleVelocity()
	body:InfMap_SetPos(body:InfMap_GetPos(), true)
	if body:GetVelocity() ~= velocity then body:SetVelocity(velocity) end
	if body:GetAngleVelocity() ~= spin then body:SetAngleVelocity(spin) end
end

local function refresh_contacts(ent)
	if not ent:IsSolid() or ent:IsPlayer() or ent:IsNPC() or IsValid(ent:GetParent()) then return end
	if not ent:GetPhysicsObject():IsValid() or ent:GetMoveType() ~= MOVETYPE_VPHYSICS then return end
	for i = 0, ent:GetPhysicsObjectCount() - 1 do
		refresh_body(ent:GetPhysicsObjectNum(i))
	end
end

function InfMap.set_chunk_collision(ent, chunk)
	if not IsValid(ent) or not chunk then return false end
	deferred[ent] = nil
	local enabled = ent:GetCustomCollisionCheck()
	local moved = ent.CHUNK_OFFSET and ent.CHUNK_OFFSET ~= chunk
	if not ent.CHUNK_OFFSET or moved or not enabled then
		ent.CHUNK_OFFSET = Vector(chunk)
		if not enabled then ent:SetCustomCollisionCheck(true) end
		ent:CollisionRulesChanged()
		if SERVER and moved then refresh_contacts(ent) end
	end
	return true
end

-- Read the scripted collider's data after network variable assignment.
local function queue_chunk_read(ent)
	if ent.InfMapChunkPending then return end
	ent.InfMapChunkPending = true
	timer.Simple(0, function()
		if not IsValid(ent) then return end
		ent.InfMapChunkPending = nil
		if not ent:GetInfMapChunkReady() then return end
		local chunk = ent:GetInfMapChunk()
		if ent.CHUNK_OFFSET ~= chunk then InfMap.prop_update_chunk(ent, chunk) end
	end)
end

function InfMap.setup_chunk_vars(ent)
	-- The readiness bit distinguishes the origin from a missing offset.
	ent:NetworkVar("Vector", 0, "InfMapChunk")
	ent:NetworkVar("Bool", 0, "InfMapChunkReady")
	if CLIENT then
		ent:NetworkVarNotify("InfMapChunk", queue_chunk_read)
		ent:NetworkVarNotify("InfMapChunkReady", queue_chunk_read)
		queue_chunk_read(ent) -- Notifications can be absent at spawn.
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
		local previous = ent.CHUNK_OFFSET
		if not InfMap.set_chunk_collision(ent, chunk) then return false end
		if previous ~= chunk and ent.CHUNK_CLONES then
			InfMap.clear_chunk_clones(ent)
		end

		-- Callbacks and publication also run when the offset is unchanged.
		local ok, err = pcall(hook.Run, "PropUpdateChunk", ent, chunk, previous)
		if not ok then ErrorNoHalt(err) end
		return IsValid(ent) and not ent:IsMarkedForDeletion()
	end

	local function update_driver(ent, chunk)
		-- Some vehicles expose GetDriver before their engine object is ready.
		if not ent.GetDriver then return end
		local ok, driver = pcall(ent.GetDriver, ent)
		if ok and IsValid(driver) and driver ~= ent then
			InfMap.prop_update_chunk(driver, chunk)
		end
	end

	local function update_weapons(ent, chunk)
		for _, weapon in ipairs(ent:GetWeapons()) do
			if IsValid(weapon) and apply_chunk(weapon, chunk) then
				publish_chunk(weapon, chunk)
			end
		end
	end

	local function update_children(ent, chunk)
		for _, child in ipairs(InfMap.get_all_parents(ent)) do
			if child ~= ent then InfMap.prop_update_chunk(child, chunk) end
		end
	end

	function InfMap.prop_update_chunk(ent, chunk)
		if not IsValid(ent) or not apply_chunk(ent, chunk) then return end
		update_driver(ent, chunk)

		if ent:IsEFlagSet(EFL_SERVER_ONLY) or ent:IsConstraint() then return end
		publish_chunk(ent, chunk)
		if ent:IsPlayer() or ent:IsNPC() then update_weapons(ent, chunk) end
		if not IsValid(ent:GetParent()) then update_children(ent, chunk) end
	end
else
	hook.Add("EntityNetworkedVarChanged", "infmap_networkchanged", function(ent, name, oldval, newval)
		if name ~= "CHUNK_OFFSET" or not newval or ent.GetInfMapChunkReady then return end
		InfMap.prop_update_chunk(ent, newval)
	end)

	hook.Add("InitPostEntity", "infmap_initialize", function()
		local ply = LocalPlayer()
		local chunk = ply:GetNW2Vector("CHUNK_OFFSET", false)
		if chunk then InfMap.prop_update_chunk(ply, chunk) end
	end)
end
