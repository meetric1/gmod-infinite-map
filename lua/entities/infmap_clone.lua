AddCSLuaFile()

ENT.Type = "anim"
ENT.Category = "Other"
ENT.PrintName = "Clone"
ENT.Author = "Mee"
ENT.Purpose = ""
ENT.Instructions = ""
ENT.Spawnable = false

if not InfMap then return end

function ENT:SetupDataTables()
	self:NetworkVar("Entity", 0, "ReferenceParent")
	InfMap.setup_chunk_vars(self)
end

function ENT:SyncToParent()
	local data = self.REFERENCE_DATA
	if not data or not IsValid(data.parent) then
		SafeRemoveEntity(self)
		return
	end

	local pos = data.parent:InfMap_GetPos() - data.translation
	local angle = data.parent:GetAngles()
	if self:InfMap_GetPos() ~= pos then self:InfMap_SetPos(pos) end
	if self:GetAngles() ~= angle then self:SetAngles(angle) end
end

function ENT:SetReferenceData(ent, chunk)
	self:SetReferenceParent(ent)
	self.REFERENCE_DATA = {
		parent = ent,
		chunk = chunk,
		chunk_offset = ent.CHUNK_OFFSET + chunk,
		translation = chunk * (InfMap.chunk_size * 2)
	}
	-- Position the clone at the seam before it becomes solid.
	self:SyncToParent()
end

local function parent_mesh(parent)
	local phys = parent:GetPhysicsObject()
	return phys:IsValid() and phys:GetMesh()
end

local function freeze_clone(clone)
	local phys = clone:GetPhysicsObject()
	if not phys:IsValid() then return false end
	phys:EnableMotion(false)
	return true
end

function ENT:InitializePhysics(mesh)
	if not mesh or #mesh < 3 or #mesh % 3 ~= 0 then return false end
	self:EnableCustomCollisions(true)
	if not self:PhysicsFromMesh(mesh) then return false end
	return freeze_clone(self)
end

local function initialize_client(clone, parent)
	clone:SetNoDraw(true)
	if not IsValid(parent) then return end
	local mesh = parent_mesh(parent)
	if clone:InitializePhysics(mesh) then return end

	-- A parent outside this client's simulation may have no physics mesh.
	clone:PhysicsInit(SOLID_VPHYSICS)
	freeze_clone(clone)
end

function ENT:Initialize()
	local parent = self:GetReferenceParent()
	if CLIENT then
		initialize_client(self, parent)
		return
	end

	if not self.REFERENCE_DATA or not IsValid(parent) then
		SafeRemoveEntity(self)
		return
	end

	local mesh = parent_mesh(parent)
	self:SetModel(parent:GetModel())
	self:SetCollisionGroup(parent:GetCollisionGroup())
	InfMap.prop_update_chunk(self, self.REFERENCE_DATA.chunk_offset)
	self:SetSolid(SOLID_VPHYSICS)
	self:SetMoveType(MOVETYPE_VPHYSICS)
	if not self:InitializePhysics(mesh) then SafeRemoveEntity(self) end
end

local function sync_client_physics(clone)
	local phys = clone:GetPhysicsObject()
	if phys:IsValid() then
		phys:InfMap_SetPos(clone:InfMap_GetPos())
		phys:SetAngles(clone:GetAngles())
	elseif not clone.NextPhysicsRetry or CurTime() >= clone.NextPhysicsRetry then
		clone.NextPhysicsRetry = CurTime() + 1
		clone:Initialize()
	end
end

function ENT:Think()
	if CLIENT then
		sync_client_physics(self)
		return
	end

	-- The server overlap scan synchronizes transforms. Only clean up
	-- orphaned clones here.
	local data = self.REFERENCE_DATA
	if not data then
		SafeRemoveEntity(self)
		return
	end
	local parent = data.parent
	if not IsValid(parent) or not parent.CHUNK_OFFSET or data.chunk_offset ~= parent.CHUNK_OFFSET + data.chunk then
		SafeRemoveEntity(self)
	end
end
