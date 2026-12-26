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
local function surface(heightFunction, chunk, size)
    local cox, coy = chunk[1] * InfMap.chunk_size, chunk[2] * InfMap.chunk_size
    local resolution = InfMap.planet_resolution
    local triangles, previous = {}, nil
    for y = 0, resolution do
        local row = {}
        for x = 0, resolution do
            local px = (x / resolution * 2 - 1) * size
            local py = (y / resolution * 2 - 1) * size
            local pos = Vector(px, py, heightFunction(px + cox, py + coy, size))
            local inside = pos:LengthSqr() < size * size
            if not inside then pos = pos:GetNormalized() * size end
            row[x] = {pos = pos, inside = inside}

            if previous and x > 0 then
                local a, b, c, d = previous[x - 1], row[x - 1], previous[x], row[x]
                if a.inside or b.inside or c.inside or d.inside then
                    local n = #triangles
                    triangles[n+1], triangles[n+2], triangles[n+3] = a.pos, b.pos, c.pos
                    triangles[n+4], triangles[n+5], triangles[n+6] = c.pos, b.pos, d.pos
                end
            end
        end
        previous = row
    end
    return triangles
end

function ENT:BuildCollision(heightFunction, chunk, size)
    local triangles = surface(heightFunction, chunk, size)
    if #triangles == 0 then return end
    self:PhysicsDestroy()
    if self:PhysicsFromMesh(triangles) then return triangles end
end

local tree_mesh
local attemptedTreeLoad = false
local function loadTrees()
    if attemptedTreeLoad then return tree_mesh end
    attemptedTreeLoad = true
    local ok, meshes = pcall(util.GetModelMeshes, "models/infmap/tree_pine_large.mdl", 0)
    local triangles = ok and meshes and meshes[1] and meshes[1].triangles
    if not triangles or #triangles < 3 or #triangles > 65535 or #triangles % 3 ~= 0 then
        ErrorNoHalt("[InfMap] Tree model unavailable. Planet foliage disabled.\n")
        return
    end
    tree_mesh = Mesh()
    tree_mesh:BuildFromTriangles(triangles)
    return tree_mesh
end

function ENT:Initialize()
    self.InfMapBuildFailed = true
    local chunk, size = self.CHUNK_OFFSET, self:GetPlanetRadius()
    if not chunk or size <= 0 then return end
    self.InfMapAttempts = (self.InfMapAttempts or 0) + 1
    local triangles = self:BuildCollision(InfMap.planet_height_function, chunk, size)
    local phys = self:GetPhysicsObject()
    if not triangles or not IsValid(phys) then
        if CLIENT and self.InfMapAttempts == 3 then
            ErrorNoHalt("[InfMap] Planet physics failed at " .. InfMap.ezcoord(chunk) .. " after three attempts.\n")
        end
        return
    end
    self.InfMapBuildFailed = false
    self.InfMapAttempts = 0
    self:SetSolid(SOLID_VPHYSICS)
    self:SetMoveType(MOVETYPE_NONE)
    self:EnableCustomCollisions(true)
    self:DrawShadow(false)
    self:AddSolidFlags(FSOLID_FORCE_WORLD_ALIGNED)
    self:AddFlags(FL_STATICPROP)
    phys:EnableMotion(false)
    phys:SetMass(50000)
    phys:AddGameFlag(FVPHYSICS_CONSTRAINT_STATIC)
    phys:AddGameFlag(FVPHYSICS_NO_SELF_COLLISIONS)

    if CLIENT and not self.RENDER_MESH then
        local function height(x, y)
            return InfMap.planet_height_function(x, y, size)
        end
        self:GenerateMesh(height, chunk, size, triangles)
        if self:GetMaterial() == "infmap/flatgrass" and loadTrees() then
            self:GenerateTrees(height, chunk, size)
        end
    end
end

if SERVER then return end

local function smoothedNormal(heightFunction, vertexPos, size, cox, coy)
    local smoothedNormal = Vector()
    for cornery = 0, 1 do
        for cornerx = 0, 1 do
            // get 4 corners in a for loop ranging from -1 to 1
            local cornerx = (cornerx - 0.5) * 2
            local cornery = (cornery - 0.5) * 2

            // get the height of the 0x triangle
            local cornerWorldx = vertexPos[1]
            local cornerWorldy = vertexPos[2] + cornery * size
            local cornerHeight = heightFunction(cornerWorldx + cox, cornerWorldy + coy) * 2
            local middleXPosition = Vector(cornerWorldx, cornerWorldy, cornerHeight)

            // get the height of the 0y triangle
            local cornerWorldx = vertexPos[1] + cornerx * size
            local cornerWorldy = vertexPos[2]
            local cornerHeight = heightFunction(cornerWorldx + cox, cornerWorldy + coy) * 2
            local middleYPosition = Vector(cornerWorldx, cornerWorldy, cornerHeight)

            // we now have 3 points, construct a triangle from this and add the normal to the average normal
            local triNormal = (middleYPosition - vertexPos):Cross(middleXPosition - vertexPos) * cornerx * cornery
            smoothedNormal = smoothedNormal + triNormal
        end
    end

    return smoothedNormal
end

// ripped from terrain addon
function ENT:GenerateTrees(heightFunction, chunk, size)
    self.TreeMatrices = {}
    self.TreeColors = {}

    local randomIndex = 0
    local cox = chunk[1] * InfMap.chunk_size
    local coy = chunk[2] * InfMap.chunk_size
    local delimiter = GetGlobalBool("infmap_legacy_planets", false) and "" or ","
    local chunkIndex = cox .. delimiter .. coy
    local chunk_resolution = InfMap.planet_tree_resolution
    local tree_size = (self:GetPlanetRadius() / InfMap.chunk_size) * 2
    for y = 0, chunk_resolution - 1 do
        for x = 0, chunk_resolution - 1 do
            randomIndex = randomIndex + 1

            // generate seeded random position for tree
            local randseedx = util.SharedRandom("TerrainSeedX" .. chunkIndex, 0, 1, randomIndex)
            local randseedy = util.SharedRandom("TerrainSeedY" .. chunkIndex, 0, 1, randomIndex)
            local randPos = Vector(x + randseedx - chunk_resolution * 0.5, y + randseedy - chunk_resolution * 0.5) * (size / chunk_resolution) * 2

            // if too steep dont place tree
            if smoothedNormal(heightFunction, randPos, chunk_resolution * (size / chunk_resolution) * 0.1, cox, coy):GetNormalized()[3] < 0.8 then
                continue
            end

            local finalPos = Vector(randPos[1], randPos[2], heightFunction(randPos[1] + cox, randPos[2] + coy) - 40)

            // tree is not in planet, bail
            if finalPos:LengthSqr() > size * size - 2000 * 2000 then continue end

            local m = Matrix()
            m:SetTranslation(finalPos)
            m:SetAngles(Angle(0, randseedx * 3600, 0))//smoothedNormal:Angle() + Angle(90, 0, 0) Angle(0, randseedx * 3600, 0)
            m:SetScale(Vector(tree_size, tree_size, tree_size))
            table.insert(self.TreeMatrices, m)
            table.insert(self.TreeColors, Vector(1, 1, 1))
        end
    end
end

local default_mat = Material("models/wireframe")
local u, v = {0, 1, 0, 0, 1, 1}, {0, 0, 1, 1, 0, 1}

function ENT:GenerateMesh(heightFunction, chunk, size, triangles)
    local cox, coy = chunk[1] * InfMap.chunk_size, chunk[2] * InfMap.chunk_size
    local normals = {}
    local normalSize = size / InfMap.planet_resolution
    for _, point in ipairs(triangles) do
        if not normals[point] then
            normals[point] = smoothedNormal(heightFunction, point, normalSize, cox, coy):GetNormalized()
        end
    end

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
    self.RENDER_MESH = {Mesh = ground, Material = default_mat}
    self:SetRenderBounds(Vector(-size, -size, -size), Vector(size, size, size))
end

function ENT:Think()
    if not self.CHUNK_OFFSET or self:GetPlanetRadius() <= 0 or (self.InfMapAttempts or 0) >= 3 then return end
    if self.InfMapBuildFailed ~= false or not IsValid(self:GetPhysicsObject()) then self:Initialize() end
end

function ENT:OnRemove()
    if self.RENDER_MESH and IsValid(self.RENDER_MESH.Mesh) then
        self.RENDER_MESH.Mesh:Destroy()
        self.RENDER_MESH = nil
    end
end

local render_SetMaterial = render.SetMaterial
local render_SetModelLighting = render.SetModelLighting
local render_SetLocalModelLights = render.SetLocalModelLights
local cam_PushModelMatrix = cam.PushModelMatrix
local cam_PopModelMatrix = cam.PopModelMatrix
local tree_material = Material("infmap/arbre01")

function ENT:Draw()
    local ply = LocalPlayer()
    if not self.RENDER_MESH or not IsValid(ply) or self.CHUNK_OFFSET ~= ply.CHUNK_OFFSET then return end
    local radius = self:GetPlanetRadius()
    if EyePos():DistToSqr(self:InfMap_GetPos()) < radius * radius then
        self:DrawModel()
    end
end

// this MUST be optimized as much as possible, it is called multiple times every frame
function ENT:GetRenderMesh()
    if !self.RENDER_MESH then return end

    // No Trees?
    if !self.TreeMatrices then return self.RENDER_MESH end

    // get local vars
    local color = self.TreeColors
    local matrices = self.TreeMatrices
    local flashlightOn = LocalPlayer():FlashlightIsOn()

    // reset lighting
    render_SetLocalModelLights()
    render_SetModelLighting(1, 0.1, 0.1, 0.1)
    render_SetModelLighting(3, 0.1, 0.1, 0.1)
    render_SetModelLighting(5, 0.1, 0.1, 0.1)
    render_SetMaterial(tree_material)

    // render foliage
    local lastlight
    for i = 1, #matrices do
        // give the tree its shading
        local tree_color = color[i]
        if tree_color != lastlight then
            local color_shade = tree_color * 0.45
            render_SetModelLighting(0, color_shade[1], color_shade[2], color_shade[3])
            render_SetModelLighting(2, tree_color[1], tree_color[2], tree_color[3])
            render_SetModelLighting(4, tree_color[1], tree_color[2], tree_color[3])
            lastlight = tree_color
        end

        // push custom matrix generated earlier and render the tree
        cam_PushModelMatrix(matrices[i])
            tree_mesh:Draw()
            if flashlightOn then   // flashlight compatability
                render.PushFlashlightMode(true)
                tree_mesh:Draw()
                render.PopFlashlightMode()
            end
        cam_PopModelMatrix()
    end

    // render the chunk mesh itself
    return self.RENDER_MESH
end
