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
	self:SetMoveType(MOVETYPE_VPHYSICS)
	if SERVER then self:SetUnFreezable(true) end
	phys:EnableMotion(false)
	phys:SetMass(50000)
	phys:AddGameFlag(FVPHYSICS_CONSTRAINT_STATIC)
	phys:AddGameFlag(FVPHYSICS_NO_SELF_COLLISIONS)
	phys:AddGameFlag(FVPHYSICS_NO_PLAYER_PICKUP)
	return true
end

if SERVER then return end

function ENT:Draw() end

local max_attempts = 2

local function load_batch(ent, chunk, verts)
	if ent.LoadedBatch ~= verts then
		ent.LoadedBatch = verts
		ent.BatchReady = false
		ent.BatchAttempts = 0
		if not verts then ent:PhysicsDestroy() end
	end
	if not verts or ent.BatchReady or ent.BatchAttempts >= max_attempts then return end

	ent.BatchAttempts = ent.BatchAttempts + 1
	ent.BatchReady = ent:UpdateCollision(verts)
	if not ent.BatchReady and ent.BatchAttempts == max_attempts then
		ErrorNoHalt("[InfMap] Failed client OBJ batch " .. ent:GetBatchID() .. " in " .. InfMap.ezcoord(chunk) .. "\n")
	end
end

-- The networked chunk, batch ID and local geometry can arrive in any order.
function ENT:RefreshBatch()
	local chunk = self.CHUNK_OFFSET
	local batches = chunk and InfMap.parsed_collision_data[InfMap.ezcoord(chunk)]
	load_batch(self, chunk, batches and batches[self:GetBatchID()])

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
	if ent ~= LocalPlayer() or old == chunk then return end
	for _, collider in ipairs(ents.FindByClass("infmap_obj_collider")) do
		if collider.RefreshBatch then collider:RefreshBatch() end
	end
end)
