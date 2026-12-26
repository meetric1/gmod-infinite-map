AddCSLuaFile()

ENT.Type = "anim"
--ENT.Base = "base_gmodentity"

ENT.Category		= "Other"
ENT.PrintName		= "Clone"
ENT.Author			= "Mee"
ENT.Purpose			= ""
ENT.Instructions	= ""
ENT.Spawnable		= false

if !InfMap then return end

function ENT:SetupDataTables()
	self:NetworkVar("Entity", 0, "ReferenceParent")
	InfMap.setup_chunk_vars(self)
end

function ENT:SyncToParent()
	local data = self.REFERENCE_DATA
	if !data or !IsValid(data.parent) then
		SafeRemoveEntity(self)
		return
	end
	local pos = data.parent:InfMap_GetPos() - data.translation
	local angle = data.parent:GetAngles()
	if self:InfMap_GetPos() != pos then self:InfMap_SetPos(pos) end
	if self:GetAngles() != angle then self:SetAngles(angle) end
end

function ENT:SetReferenceData(ent, chunk)
	self:SetReferenceParent(ent)
	self.REFERENCE_DATA = {
		parent = ent,
		chunk = chunk,
		chunk_offset = ent.CHUNK_OFFSET + chunk,
		translation = chunk * (InfMap.chunk_size * 2)
	}
	// Spawn at the seam. A solid clone must never spend its first tick at zero.
	self:SyncToParent()
end

function ENT:InitializePhysics(mesh)
	if !mesh or #mesh < 3 or #mesh % 3 != 0 then return false end
	self:EnableCustomCollisions(true)
	if !self:PhysicsFromMesh(mesh) then return false end
	local phys = self:GetPhysicsObject()
	if !phys:IsValid() then return false end
	phys:EnableMotion(false)
	return true
end

function ENT:Initialize()
	local parent = self:GetReferenceParent()
	if CLIENT then
		self:SetNoDraw(true)
		if !IsValid(parent) then return end
		local phys = parent:GetPhysicsObject()
		local mesh = phys:IsValid() and phys:GetMesh()
		if !self:InitializePhysics(mesh) then
			// The parent can be outside this client's physics simulation.
			self:PhysicsInit(SOLID_VPHYSICS)
			local fallback = self:GetPhysicsObject()
			if fallback:IsValid() then fallback:EnableMotion(false) end
		end
		return
	end

	if !self.REFERENCE_DATA or !IsValid(parent) then
		SafeRemoveEntity(self)
		return
	end
	local phys = parent:GetPhysicsObject()
	local mesh = phys:IsValid() and phys:GetMesh()
	self:SetModel(parent:GetModel())
	self:SetCollisionGroup(parent:GetCollisionGroup())
	InfMap.prop_update_chunk(self, self.REFERENCE_DATA.chunk_offset)
	self:SetSolid(SOLID_VPHYSICS)
	self:SetMoveType(MOVETYPE_VPHYSICS)
	if !self:InitializePhysics(mesh) then SafeRemoveEntity(self) end
end

function ENT:Think()
	if CLIENT then
		local phys = self:GetPhysicsObject()
		if phys:IsValid() then
			phys:InfMap_SetPos(self:InfMap_GetPos())
			phys:SetAngles(self:GetAngles())
		elseif !self.NextPhysicsRetry or CurTime() >= self.NextPhysicsRetry then
			self.NextPhysicsRetry = CurTime() + 1
			self:Initialize()
		end
		return
	end

	// The active clone scan synchronizes transforms in the same pass as
	// overlap checks. Entity Think only has to clean up orphaned clones.
	local data = self.REFERENCE_DATA
	if !data then
		SafeRemoveEntity(self)
		return
	end
	local parent = data.parent
	if !IsValid(parent) or !parent.CHUNK_OFFSET or data.chunk_offset != parent.CHUNK_OFFSET + data.chunk then
		SafeRemoveEntity(self)
		return
	end

end
