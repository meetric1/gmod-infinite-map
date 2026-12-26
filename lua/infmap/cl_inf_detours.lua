local EntityMT = FindMetaTable("Entity")
local PhysObjMT = FindMetaTable("PhysObj")

-- Client coordinates use the viewer's chunk as their origin. Keep engine
-- coordinates until both offsets have been received.
local function relative_chunk(ent)
	local viewer = LocalPlayer()
	if not ent.CHUNK_OFFSET or not viewer.CHUNK_OFFSET then return end
	return ent.CHUNK_OFFSET - viewer.CHUNK_OFFSET
end

local clamp = math.Clamp
local function clamp_position(pos)
	local limit = InfMap.source_bounds[1]
	return Vector(
		clamp(pos[1], -limit, limit),
		clamp(pos[2], -limit, limit),
		clamp(pos[3], -limit, limit)
	)
end

EntityMT.InfMap_GetPos = EntityMT.InfMap_GetPos or EntityMT.GetPos
function EntityMT:GetPos()
	local chunk = relative_chunk(self)
	if not chunk then return self:InfMap_GetPos() end
	return InfMap.unlocalize_vector(self:InfMap_GetPos(), chunk)
end

EntityMT.InfMap_SetPos = EntityMT.InfMap_SetPos or EntityMT.SetPos
function EntityMT:SetPos(pos)
	return self:InfMap_SetPos(clamp_position(pos))
end

EntityMT.InfMap_LocalToWorld = EntityMT.InfMap_LocalToWorld or EntityMT.LocalToWorld
function EntityMT:LocalToWorld(pos)
	local chunk = relative_chunk(self)
	if not chunk then return self:InfMap_LocalToWorld(pos) end
	return InfMap.unlocalize_vector(self:InfMap_LocalToWorld(pos), chunk)
end

EntityMT.InfMap_WorldToLocal = EntityMT.InfMap_WorldToLocal or EntityMT.WorldToLocal
function EntityMT:WorldToLocal(pos)
	local chunk = relative_chunk(self)
	if not chunk then return self:InfMap_WorldToLocal(pos) end
	local offset = InfMap.unlocalize_vector(vector_origin, chunk)
	return self:InfMap_WorldToLocal(pos - offset)
end

EntityMT.InfMap_WorldSpaceCenter = EntityMT.InfMap_WorldSpaceCenter or EntityMT.WorldSpaceCenter
function EntityMT:WorldSpaceCenter()
	local chunk = relative_chunk(self)
	if not chunk then return self:InfMap_WorldSpaceCenter() end
	return InfMap.unlocalize_vector(self:InfMap_WorldSpaceCenter(), chunk)
end

EntityMT.InfMap_WorldSpaceAABB = EntityMT.InfMap_WorldSpaceAABB or EntityMT.WorldSpaceAABB
function EntityMT:WorldSpaceAABB()
	local mins, maxs = self:InfMap_WorldSpaceAABB()
	local chunk = relative_chunk(self)
	if not chunk then return mins, maxs end
	return InfMap.unlocalize_vector(mins, chunk), InfMap.unlocalize_vector(maxs, chunk)
end

EntityMT.InfMap_GetBonePosition = EntityMT.InfMap_GetBonePosition or EntityMT.GetBonePosition
function EntityMT:GetBonePosition(index)
	local pos, ang = self:InfMap_GetBonePosition(index)
	if not pos or not ang then return pos, ang end
	local chunk = relative_chunk(self)
	if not chunk then return pos, ang end
	return InfMap.unlocalize_vector(pos, chunk), ang
end

-- Remember bounds set by addons while the remote model is projected.
EntityMT.InfMap_SetRenderBounds = EntityMT.InfMap_SetRenderBounds or EntityMT.SetRenderBounds
function EntityMT:SetRenderBounds(mins, maxs, add)
	if self.RENDER_BOUNDS then
		self.RENDER_BOUNDS = {mins, maxs}
	end
	return self:InfMap_SetRenderBounds(mins, maxs, add)
end

PhysObjMT.InfMap_SetPos = PhysObjMT.InfMap_SetPos or PhysObjMT.SetPos
function PhysObjMT:SetPos(pos)
	return self:InfMap_SetPos(clamp_position(pos))
end

-- Engine tracers appear at the shooter's position in the local chunk.
hook.Add("EntityFireBullets", "infmap_detour", function(ent, data)
	if ent.CHUNK_OFFSET ~= LocalPlayer().CHUNK_OFFSET then
		data.Tracer = 0
		return true
	end
end)

net.Receive("infmap_particle", function()
	local name = net.ReadString()
	local pos = Vector(net.ReadFloat(), net.ReadFloat(), net.ReadFloat())
	local ang = net.ReadAngle()
	local ent = net.ReadEntity()
	ParticleEffect(name, pos, ang, ent)
end)
