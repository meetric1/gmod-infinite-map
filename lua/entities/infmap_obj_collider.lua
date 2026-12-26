AddCSLuaFile()

ENT.Type = "anim"
ENT.Category = "Other"
ENT.PrintName = "OBJ collider"
ENT.Spawnable = false

if not InfMap then return end

function ENT:SetupDataTables()
	InfMap.setup_chunk_vars(self)
	self:NetworkVar("Int", 0, "BatchID")
end

function ENT:Initialize()
	self:SetSolid(SOLID_VPHYSICS)
	self:SetMoveType(MOVETYPE_NONE)
	self:EnableCustomCollisions(true)
	self:DrawShadow(false)
	-- SetNoDraw on the server would also prevent replication.
	self:SetRenderMode(RENDERMODE_NONE)
	self:AddSolidFlags(FSOLID_FORCE_WORLD_ALIGNED)
	self:AddFlags(FL_STATICPROP)
	if CLIENT then self:RefreshBatch() end
end

function ENT:UpdateCollision(verts)
	if not verts or #verts < 3 then return false end
	self:PhysicsDestroy()
	if not self:PhysicsFromMesh(verts) then return false end
	local phys = self:GetPhysicsObject()
	if not IsValid(phys) then return false end
	phys:EnableMotion(false)
	phys:SetMass(50000)
	phys:AddGameFlag(FVPHYSICS_CONSTRAINT_STATIC)
	phys:AddGameFlag(FVPHYSICS_NO_SELF_COLLISIONS)
	return true
end

if SERVER then return end

function ENT:Draw() end

-- A late join can receive any of the chunk, batch number and local geometry first.
function ENT:RefreshBatch()
	local chunk = self.CHUNK_OFFSET
	local batches = chunk and InfMap.parsed_collision_data[InfMap.ezcoord(chunk)]
	local verts = batches and batches[self:GetBatchID()]
	if self.LoadedBatch ~= verts then
		self.LoadedBatch = verts
		self.BatchReady = false
		self.BatchAttempts = 0
		if not verts then self:PhysicsDestroy() end
	end
	if verts and not self.BatchReady and self.BatchAttempts < 2 then
		self.BatchAttempts = self.BatchAttempts + 1
		self.BatchReady = self:UpdateCollision(verts)
		if not self.BatchReady and self.BatchAttempts == 2 then
			ErrorNoHalt("[InfMap] Failed client OBJ batch " .. self:GetBatchID() .. " in " .. InfMap.ezcoord(chunk) .. "\n")
		end
	end
	local player = LocalPlayer()
	local disabled = not self.BatchReady or not IsValid(player) or player.CHUNK_OFFSET ~= chunk
	if self.BatchDisabled ~= disabled then
		self:SetNotSolid(disabled)
		self.BatchDisabled = disabled
	end
end

function ENT:Think()
	self:RefreshBatch()
	self:SetNextClientThink(CurTime() + (self.BatchReady and 1 or 0.2))
	return true
end

hook.Add("PropUpdateChunk", "infmap_obj_client", function(ent, chunk, old)
	if ent == LocalPlayer() and old ~= chunk then
		for _, collider in ipairs(ents.FindByClass("infmap_obj_collider")) do
			if collider.RefreshBatch then collider:RefreshBatch() end
		end
	end
end)
