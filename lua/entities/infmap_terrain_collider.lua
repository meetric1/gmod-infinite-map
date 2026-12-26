AddCSLuaFile()

ENT.Type = "anim"
ENT.Category = ""
ENT.PrintName = ""
ENT.Author = "Mee"
ENT.Purpose = ""
ENT.Instructions = ""
ENT.Spawnable = false

if not InfMap then return end

function ENT:SetupDataTables()
	InfMap.setup_chunk_vars(self)
end

local bounds = InfMap.source_bounds[1]

local function appendQuad(triangles, topRight, topLeft, bottomRight, bottomLeft)
	table.Add(triangles, {
		{pos = topRight}, {pos = topLeft}, {pos = bottomRight},
		{pos = topLeft}, {pos = bottomRight}, {pos = bottomLeft}
	})
end

-- Each quadrant samples one chunk of the height field. Construct the local
-- vectors before applying the offset to preserve Source's float rounding.
local function appendQuadrant(triangles, heightFunction, x, y, dx, dy, zOffset)
	local resolution = InfMap.chunk_resolution
	local originX, originY = x + dx, y + dy
	local half = InfMap.chunk_size
	local offset = Vector(dx * half * 2 + half, dy * half * 2 + half, -zOffset)
	for row = 0, resolution - 1 do
		local v0, v1 = row / resolution, (row + 1) / resolution
		local bottom = -half + v0 * half * 2
		local top = -half + v1 * half * 2
		for column = 0, resolution - 1 do
			local u0, u1 = column / resolution, (column + 1) / resolution
			local left = -half + u0 * half * 2
			local right = -half + u1 * half * 2
			local topRight = Vector(right, top, heightFunction(originX + u1, originY + v1)) + offset
			local topLeft = Vector(left, top, heightFunction(originX + u0, originY + v1)) + offset
			local bottomRight = Vector(right, bottom, heightFunction(originX + u1, originY + v0)) + offset
			local bottomLeft = Vector(left, bottom, heightFunction(originX + u0, originY + v0)) + offset
			appendQuad(triangles, topRight, topLeft, bottomRight, bottomLeft)
		end
	end
end

function ENT:BuildCollision(heightFunction)
	local chunk = self.CHUNK_OFFSET
	local x, y = chunk[1], chunk[2]
	local zOffset = chunk[3] * InfMap.chunk_size * 2
	local triangles = {}
	for dy = -1, 0 do
		for dx = -1, 0 do
			appendQuadrant(triangles, heightFunction, x, y, dx, dy, zOffset)
		end
	end

	triangles = InfMap.split_convex(triangles, Vector(0, 0, bounds), Vector(0, 0, -1))
	triangles = InfMap.split_convex(triangles, Vector(0, 0, -bounds), Vector(0, 0, 1))
	self.InfMapEmptyTerrain = #triangles == 0
	if self.InfMapEmptyTerrain then return false end

	self:PhysicsDestroy()
	return self:PhysicsFromMesh(triangles)
end

local function configureTerrain(ent, phys)
	ent:SetSolid(SOLID_VPHYSICS)
	-- Vehicle wheels need VPhysics ground even when the body is frozen.
	ent:SetMoveType(MOVETYPE_VPHYSICS)
	if SERVER then ent:SetUnFreezable(true) end
	ent:EnableCustomCollisions(true)
	ent:DrawShadow(false)
	ent:SetRenderMode(RENDERMODE_NONE) -- Invisible terrain must still be networked.
	ent:AddSolidFlags(FSOLID_FORCE_WORLD_ALIGNED)
	ent:AddFlags(FL_STATICPROP)
	phys:EnableMotion(false)
	phys:SetMass(50000)
	phys:AddGameFlag(FVPHYSICS_CONSTRAINT_STATIC)
	phys:AddGameFlag(FVPHYSICS_NO_SELF_COLLISIONS)
	phys:AddGameFlag(FVPHYSICS_NO_PLAYER_PICKUP)
end

local maxAttempts = 3
function ENT:Initialize()
	self.InfMapBuildFailed = true
	if not self.CHUNK_OFFSET then return end
	self.InfMapAttempts = (self.InfMapAttempts or 0) + 1
	local built = self:BuildCollision(InfMap.height_function)
	local phys = self:GetPhysicsObject()
	if not built or not IsValid(phys) then
		if CLIENT and self.InfMapAttempts == maxAttempts then
			ErrorNoHalt("[InfMap] Terrain physics failed at " .. InfMap.ezcoord(self.CHUNK_OFFSET) .. " after three attempts.\n")
		end
		return
	end
	self.InfMapBuildFailed = false
	self.InfMapAttempts = 0
	configureTerrain(self, phys)
end

if SERVER then return end

function ENT:Think()
	if not self.CHUNK_OFFSET or (self.InfMapAttempts or 0) >= maxAttempts then return end
	if self.InfMapBuildFailed ~= false or not IsValid(self:GetPhysicsObject()) then self:Initialize() end
end
