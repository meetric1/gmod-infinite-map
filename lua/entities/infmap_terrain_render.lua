AddCSLuaFile()

ENT.Type = "anim"
--ENT.Base = ""

ENT.Category		= ""
ENT.PrintName		= ""
ENT.Author			= "Mee"
ENT.Purpose			= ""
ENT.Instructions	= ""
ENT.Spawnable		= false

if !InfMap or SERVER then return end

InfMap.uv_scale = InfMap.uv_scale or 100
local function add_quad(tab, p1, p2, p3, p4, n1, n2)
	local tablen = #tab

	// first tri
	tab[tablen + 1] = {p1, 0, 			    0,	  		 	 n1}
	tab[tablen + 2] = {p2, InfMap.uv_scale, 0,    			 n1}
	tab[tablen + 3] = {p3, 0,	  			InfMap.uv_scale, n1}

	// second tri
	tab[tablen + 4] = {p3, 0, 	    		InfMap.uv_scale, n2}
	tab[tablen + 5] = {p2, InfMap.uv_scale, 0,  		     n2}
	tab[tablen + 6] = {p4, InfMap.uv_scale, InfMap.uv_scale, n2}
end

function ENT:GenerateMesh(heightFunction, chunk, time)
	local half = InfMap.megachunk_size
	local resolution = InfMap.chunk_resolution
	local side = half * resolution * 2
	local step = InfMap.chunk_size * 2 / resolution
	local triangles = {}
	self.TRIANGLES = triangles
	self.CHUNK_MIN, self.CHUNK_MAX = math.huge, -math.huge

	self.COROUTINE = coroutine.create(function()
		coroutine.wait(time)
		if side * side * 6 > 65535 then error("Tile exceeds the vertex limit. Reduce chunk_resolution.") end

		-- Keep only two rows. Shared corners have the same sample on both sides of a seam.
		local previous
		for iy = 0, side do
			local row = {}
			local y = iy - half * resolution
			for ix = 0, side do
				local x = ix - half * resolution
				local height = heightFunction(chunk[1] + x / resolution, chunk[2] + y / resolution)
				row[ix] = Vector(x * step, y * step, height)
				self.CHUNK_MIN = math.min(self.CHUNK_MIN, height)
				self.CHUNK_MAX = math.max(self.CHUNK_MAX, height)
				if previous and ix > 0 then
					local a, b, c, d = previous[ix - 1], row[ix - 1], previous[ix], row[ix]
					local n1 = (c - a):Cross(b - a):GetNormalized()
					local n2 = (b - d):Cross(c - d):GetNormalized()
					add_quad(triangles, a, b, c, d, n1, n2)
				end
			end
			previous = row
			if iy > 0 and iy % resolution == 0 then coroutine.yield() end
		end
	end)
end

local default_mat = Material("models/wireframe")
function ENT:Think()
	local coro = self.COROUTINE
	if not coro then return end
	local ply = LocalPlayer()
	if not IsValid(ply) or not ply.CHUNK_OFFSET then return end
	if coroutine.status(coro) == "suspended" then
		local ok, reason = coroutine.resume(coro)
		if not ok then
			self.COROUTINE, self.TRIANGLES = nil, nil
			ErrorNoHalt("[InfMap] Terrain tile " .. InfMap.ezcoord(self.CHUNK_OFFSET) .. " failed: " .. tostring(reason) .. "\n")
		end
		return
	end

	local mat = Matrix()
	mat:SetTranslation((self.CHUNK_OFFSET * InfMap.megachunk_size * 2 - ply.CHUNK_OFFSET) * InfMap.chunk_size * 2)
	local result = Mesh()
	mesh.Begin(result, MATERIAL_TRIANGLES, #self.TRIANGLES / 3)
		for _, tri in ipairs(self.TRIANGLES) do
			mesh.Position(tri[1])
			mesh.TexCoord(0, tri[2], tri[3])
			mesh.Normal(tri[4])
			mesh.UserData(1, 1, 1, 1)
			mesh.AdvanceVertex()
		end
	mesh.End()
	self.RENDER_MESH = {Mesh = result, Material = default_mat, Matrix = mat}
	self.TRIANGLES, self.COROUTINE = nil, nil
	self:SetRenderBoundsWS(-InfMap.source_bounds, InfMap.source_bounds)
	self:SetNoDraw(ply.CHUNK_OFFSET[3] > InfMap.render_max_height)
end

-- Keep the projected bounds inside Source's map even when a tile is far away.
local sub_size = 100
function ENT:SetLocalRenderBounds(eyePos, size)
	local min = Vector(-size[1], -size[2], self.CHUNK_MIN)
	local max = Vector( size[1],  size[2], self.CHUNK_MAX)
	if max[3] - min[3] > 2^22 then return end
	local prop_dir = self.RENDER_MESH.Matrix:GetTranslation() - eyePos
	local scale = sub_size / math.max(sub_size, prop_dir:Length())
	local center = eyePos + prop_dir * scale
	self:SetRenderBounds(center + min * scale, center + max * scale)
end

function ENT:GetRenderMesh()
    if !self.RENDER_MESH then return end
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
