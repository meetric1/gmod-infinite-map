AddCSLuaFile()

ENT.Type = "anim"
ENT.Category = ""
ENT.PrintName = ""
ENT.Author = "Mee"
ENT.Purpose = ""
ENT.Instructions = ""
ENT.Spawnable = false

if not InfMap or SERVER then return end

InfMap.uv_scale = InfMap.uv_scale or 100

local function appendQuad(triangles, a, b, c, d)
	local first = (c - a):Cross(b - a):GetNormalized()
	local second = (b - d):Cross(c - d):GetNormalized()
	local n, uv = #triangles, InfMap.uv_scale
	triangles[n + 1] = {a, 0,  0,  first}
	triangles[n + 2] = {b, uv, 0,  first}
	triangles[n + 3] = {c, 0,  uv, first}
	triangles[n + 4] = {c, 0,  uv, second}
	triangles[n + 5] = {b, uv, 0,  second}
	triangles[n + 6] = {d, uv, uv, second}
end

function ENT:GenerateMesh(heightFunction, chunk, delay)
	local resolution = InfMap.chunk_resolution
	local halfSide = InfMap.megachunk_size * resolution
	local side = halfSide * 2
	local step = InfMap.chunk_size * 2 / resolution
	local triangles = {}
	self.TRIANGLES = triangles
	self.CHUNK_MIN, self.CHUNK_MAX = math.huge, -math.huge

	self.COROUTINE = coroutine.create(function()
		coroutine.wait(delay)
		if side * side * 6 > 65535 then error("Tile exceeds the vertex limit. Reduce chunk_resolution.") end

		-- Keep only two rows. Shared corners have the same sample on both sides of a seam.
		local previous
		for iy = 0, side do
			local row = {}
			local y = iy - halfSide
			local sampleY, localY = y / resolution, y * step
			for ix = 0, side do
				local x = ix - halfSide
				local height = heightFunction(chunk[1] + x / resolution, chunk[2] + sampleY)
				row[ix] = Vector(x * step, localY, height)
				self.CHUNK_MIN = math.min(self.CHUNK_MIN, height)
				self.CHUNK_MAX = math.max(self.CHUNK_MAX, height)
				if previous and ix > 0 then
					appendQuad(triangles, previous[ix - 1], row[ix - 1], previous[ix], row[ix])
				end
			end
			previous = row
			if iy > 0 and iy % resolution == 0 then coroutine.yield() end
		end
	end)
end

local defaultMaterial = Material("models/wireframe")
local function buildRenderMesh(tile, playerChunk)
	local matrix = Matrix()
	local offset = tile.CHUNK_OFFSET * InfMap.megachunk_size * 2 - playerChunk
	matrix:SetTranslation(offset * InfMap.chunk_size * 2)

	local result = Mesh()
	mesh.Begin(result, MATERIAL_TRIANGLES, #tile.TRIANGLES / 3)
	local position, texCoord, normal = mesh.Position, mesh.TexCoord, mesh.Normal
	local userData, advanceVertex = mesh.UserData, mesh.AdvanceVertex
	for _, vertex in ipairs(tile.TRIANGLES) do
		position(vertex[1])
		texCoord(0, vertex[2], vertex[3])
		normal(vertex[4])
		userData(1, 1, 1, 1)
		advanceVertex()
	end
	mesh.End()
	return {Mesh = result, Material = defaultMaterial, Matrix = matrix}
end

function ENT:Think()
	local generator = self.COROUTINE
	if not generator then return end
	local ply = LocalPlayer()
	if not IsValid(ply) or not ply.CHUNK_OFFSET then return end

	if coroutine.status(generator) == "suspended" then
		local ok, reason = coroutine.resume(generator)
		if not ok then
			self.COROUTINE, self.TRIANGLES = nil, nil
			ErrorNoHalt("[InfMap] Terrain tile " .. InfMap.ezcoord(self.CHUNK_OFFSET) .. " failed: " .. tostring(reason) .. "\n")
		end
		return
	end

	-- Upload on the tick after the last row was generated.
	self.RENDER_MESH = buildRenderMesh(self, ply.CHUNK_OFFSET)
	self.TRIANGLES, self.COROUTINE = nil, nil
	self:SetRenderBoundsWS(-InfMap.source_bounds, InfMap.source_bounds)
	self:SetNoDraw(ply.CHUNK_OFFSET[3] > InfMap.render_max_height)
end

-- Keep the projected bounds inside Source's map even when a tile is far away.
local projectionDistance = 100
function ENT:SetLocalRenderBounds(eyePos, size)
	local mins = Vector(-size[1], -size[2], self.CHUNK_MIN)
	local maxs = Vector(size[1], size[2], self.CHUNK_MAX)
	if maxs[3] - mins[3] > 2^22 then return end

	local offset = self.RENDER_MESH.Matrix:GetTranslation() - eyePos
	local scale = projectionDistance / math.max(projectionDistance, offset:Length())
	local center = eyePos + offset * scale
	self:SetRenderBounds(center + mins * scale, center + maxs * scale)
end

function ENT:GetRenderMesh()
	if not self.RENDER_MESH then return end
	return self.RENDER_MESH
end

function ENT:Initialize()
	self:SetModel("models/Combine_Helicopter/helicopter_bomb01.mdl")
	self:SetSolid(SOLID_NONE)
	self:SetMoveType(MOVETYPE_NONE)
	self:SetRenderMode(RENDERMODE_NORMAL)
	self:SetNoDraw(true)
	self:DrawShadow(false)
end

function ENT:OnRemove()
	if SERVER then return end
	self.COROUTINE = nil
	self.TRIANGLES = nil
	if self.RENDER_MESH and IsValid(self.RENDER_MESH.Mesh) then
		self.RENDER_MESH.Mesh:Destroy()
	end
end
