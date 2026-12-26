AddCSLuaFile()

ENT.Type = "anim"
ENT.PrintName = "InfMap planet"
ENT.Author = "Mee"
ENT.Spawnable = false

if not InfMap then return end

function ENT:SetupDataTables()
	InfMap.setup_chunk_vars(self)
	self:NetworkVar("Int", 0, "PlanetRadius")
end

-- Physics, ground rendering and foliage use the same radius-adjusted height.
local function surfaceTriangles(heightFunction, chunk, radius)
	local originX, originY = chunk[1] * InfMap.chunk_size, chunk[2] * InfMap.chunk_size
	local resolution = InfMap.planet_resolution
	local triangles, previous = {}, nil
	for y = 0, resolution do
		local row = {}
		for x = 0, resolution do
			local px = (x / resolution * 2 - 1) * radius
			local py = (y / resolution * 2 - 1) * radius
			local pos = Vector(px, py, heightFunction(px + originX, py + originY, radius))
			local inside = pos:LengthSqr() < radius * radius
			if not inside then pos = pos:GetNormalized() * radius end
			row[x] = {pos = pos, inside = inside}

			if previous and x > 0 then
				local a, b, c, d = previous[x - 1], row[x - 1], previous[x], row[x]
				if a.inside or b.inside or c.inside or d.inside then
					local n = #triangles
					triangles[n + 1], triangles[n + 2], triangles[n + 3] = a.pos, b.pos, c.pos
					triangles[n + 4], triangles[n + 5], triangles[n + 6] = c.pos, b.pos, d.pos
				end
			end
		end
		previous = row
	end
	return triangles
end

function ENT:BuildCollision(heightFunction, chunk, radius)
	local triangles = surfaceTriangles(heightFunction, chunk, radius)
	if #triangles == 0 then return end
	self:PhysicsDestroy()
	if self:PhysicsFromMesh(triangles) then return triangles end
end

local treeMesh
local attemptedTreeLoad = false
local function loadTrees()
	if attemptedTreeLoad then return treeMesh end
	attemptedTreeLoad = true
	local ok, meshes = pcall(util.GetModelMeshes, "models/infmap/tree_pine_large.mdl", 0)
	local triangles = ok and meshes and meshes[1] and meshes[1].triangles
	if not triangles or #triangles < 3 or #triangles > 65535 or #triangles % 3 ~= 0 then
		ErrorNoHalt("[InfMap] Tree model unavailable. Planet foliage disabled.\n")
		return
	end
	treeMesh = Mesh()
	treeMesh:BuildFromTriangles(triangles)
	return treeMesh
end

local function configurePlanet(planet, phys)
	planet:SetSolid(SOLID_VPHYSICS)
	planet:SetMoveType(MOVETYPE_VPHYSICS)
	if SERVER then planet:SetUnFreezable(true) end
	planet:EnableCustomCollisions(true)
	planet:DrawShadow(false)
	planet:AddSolidFlags(FSOLID_FORCE_WORLD_ALIGNED)
	planet:AddFlags(FL_STATICPROP)
	phys:EnableMotion(false)
	phys:SetMass(50000)
	phys:AddGameFlag(FVPHYSICS_CONSTRAINT_STATIC)
	phys:AddGameFlag(FVPHYSICS_NO_SELF_COLLISIONS)
	phys:AddGameFlag(FVPHYSICS_NO_PLAYER_PICKUP)
end

local maxAttempts = 3
function ENT:Initialize()
	self.InfMapBuildFailed = true
	local chunk, radius = self.CHUNK_OFFSET, self:GetPlanetRadius()
	if not chunk or radius <= 0 then return end
	self.InfMapAttempts = (self.InfMapAttempts or 0) + 1
	local triangles = self:BuildCollision(InfMap.planet_height_function, chunk, radius)
	local phys = self:GetPhysicsObject()
	if not triangles or not IsValid(phys) then
		if CLIENT and self.InfMapAttempts == maxAttempts then
			ErrorNoHalt("[InfMap] Planet physics failed at " .. InfMap.ezcoord(chunk) .. " after three attempts.\n")
		end
		return
	end
	self.InfMapBuildFailed = false
	self.InfMapAttempts = 0
	configurePlanet(self, phys)

	if CLIENT and not self.RENDER_MESH then
		local function height(x, y)
			return InfMap.planet_height_function(x, y, radius)
		end
		self:GenerateMesh(height, chunk, radius, triangles)
		if self:GetMaterial() == "infmap/flatgrass" and loadTrees() then
			self:GenerateTrees(height, chunk, radius)
		end
	end
end

if SERVER then return end

local function samplePoint(heightFunction, x, y, originX, originY)
	local height = heightFunction(x + originX, y + originY) * 2
	return Vector(x, y, height)
end

local function smoothedNormal(heightFunction, point, spacing, originX, originY)
	-- Sum the four neighboring face normals with consistent winding.
	local normal = Vector()
	for dy = -1, 1, 2 do
		for dx = -1, 1, 2 do
			local alongY = samplePoint(heightFunction, point[1], point[2] + dy * spacing, originX, originY)
			local alongX = samplePoint(heightFunction, point[1] + dx * spacing, point[2], originX, originY)
			local face = (alongX - point):Cross(alongY - point) * dx * dy
			normal = normal + face
		end
	end
	return normal
end

local function addTree(planet, position, rotation, scale)
	local matrix = Matrix()
	matrix:SetTranslation(position)
	matrix:SetAngles(Angle(0, rotation, 0))
	matrix:SetScale(Vector(scale, scale, scale))
	table.insert(planet.TreeMatrices, matrix)
	table.insert(planet.TreeColors, Vector(1, 1, 1))
end

function ENT:GenerateTrees(heightFunction, chunk, radius)
	self.TreeMatrices = {}
	self.TreeColors = {}

	local originX, originY = chunk[1] * InfMap.chunk_size, chunk[2] * InfMap.chunk_size
	local delimiter = GetGlobalBool("infmap_legacy_planets", false) and "" or ","
	local seed = originX .. delimiter .. originY
	local resolution = InfMap.planet_tree_resolution
	local scale = (self:GetPlanetRadius() / InfMap.chunk_size) * 2
	local spacing = radius / resolution
	local normalSpacing = resolution * spacing * 0.1
	local randomIndex = 0
	for y = 0, resolution - 1 do
		for x = 0, resolution - 1 do
			-- Every grid point consumes one index, including rejected placements.
			randomIndex = randomIndex + 1
			local dx = util.SharedRandom("TerrainSeedX" .. seed, 0, 1, randomIndex)
			local dy = util.SharedRandom("TerrainSeedY" .. seed, 0, 1, randomIndex)
			local point = Vector(x + dx - resolution * 0.5, y + dy - resolution * 0.5) * spacing * 2

			local normal = smoothedNormal(heightFunction, point, normalSpacing, originX, originY)
			if normal:GetNormalized()[3] < 0.8 then continue end
			local height = heightFunction(point[1] + originX, point[2] + originY)
			local position = Vector(point[1], point[2], height - 40)
			if position:LengthSqr() > radius * radius - 2000 * 2000 then continue end
			addTree(self, position, dx * 3600, scale)
		end
	end
end

local defaultMaterial = Material("models/wireframe")
local u, v = {0, 1, 0, 0, 1, 1}, {0, 0, 1, 1, 0, 1}

local function surfaceNormals(heightFunction, chunk, radius, triangles)
	local originX, originY = chunk[1] * InfMap.chunk_size, chunk[2] * InfMap.chunk_size
	local normals = {}
	local spacing = radius / InfMap.planet_resolution
	for _, point in ipairs(triangles) do
		if not normals[point] then
			normals[point] = smoothedNormal(heightFunction, point, spacing, originX, originY):GetNormalized()
		end
	end
	return normals
end

function ENT:GenerateMesh(heightFunction, chunk, radius, triangles)
	local normals = surfaceNormals(heightFunction, chunk, radius, triangles)
	local ground = Mesh()
	mesh.Begin(ground, MATERIAL_TRIANGLES, #triangles / 3)
	for i, point in ipairs(triangles) do
		local uv = (i - 1) % 6 + 1
		mesh.Position(point)
		mesh.TexCoord(0, u[uv] * InfMap.planet_uv_scale, v[uv] * InfMap.planet_uv_scale)
		mesh.Normal(normals[point])
		mesh.UserData(1, 1, 1, 1)
		mesh.AdvanceVertex()
	end
	mesh.End()
	self.RENDER_MESH = {Mesh = ground, Material = defaultMaterial}
	self:SetRenderBounds(Vector(-radius, -radius, -radius), Vector(radius, radius, radius))
end

function ENT:Think()
	if not self.CHUNK_OFFSET or self:GetPlanetRadius() <= 0 or (self.InfMapAttempts or 0) >= maxAttempts then return end
	if self.InfMapBuildFailed ~= false or not IsValid(self:GetPhysicsObject()) then self:Initialize() end
end

function ENT:OnRemove()
	if self.RENDER_MESH and IsValid(self.RENDER_MESH.Mesh) then
		self.RENDER_MESH.Mesh:Destroy()
		self.RENDER_MESH = nil
	end
end

local setMaterial = render.SetMaterial
local setLighting = render.SetModelLighting
local setModelLights = render.SetLocalModelLights
local pushMatrix = cam.PushModelMatrix
local popMatrix = cam.PopModelMatrix
local treeMaterial = Material("infmap/arbre01")

function ENT:Draw()
	local ply = LocalPlayer()
	if not self.RENDER_MESH or not IsValid(ply) or self.CHUNK_OFFSET ~= ply.CHUNK_OFFSET then return end
	local radius = self:GetPlanetRadius()
	if EyePos():DistToSqr(self:InfMap_GetPos()) < radius * radius then
		self:DrawModel()
	end
end

local function setTreeLighting(color)
	local shade = color * 0.45
	setLighting(0, shade[1], shade[2], shade[3])
	setLighting(2, color[1], color[2], color[3])
	setLighting(4, color[1], color[2], color[3])
end

local function drawTrees(colors, matrices)
	local flashlightOn = LocalPlayer():FlashlightIsOn()
	setModelLights()
	setLighting(1, 0.1, 0.1, 0.1)
	setLighting(3, 0.1, 0.1, 0.1)
	setLighting(5, 0.1, 0.1, 0.1)
	setMaterial(treeMaterial)

	local lastColor
	for i = 1, #matrices do
		local color = colors[i]
		if color ~= lastColor then
			setTreeLighting(color)
			lastColor = color
		end

		pushMatrix(matrices[i])
		treeMesh:Draw()
		if flashlightOn then
			render.PushFlashlightMode(true)
			treeMesh:Draw()
			render.PopFlashlightMode()
		end
		popMatrix()
	end
end

function ENT:GetRenderMesh()
	if not self.RENDER_MESH then return end
	if self.TreeMatrices then drawTrees(self.TreeColors, self.TreeMatrices) end
	return self.RENDER_MESH
end
