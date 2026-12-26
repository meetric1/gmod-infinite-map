-- OBJ geometry is shared so a client can build exactly the server's numbered batches.
local yield_quota = 3000
local render_limit, collision_limit = 65535, 7500
local materials_path = "materials/infmap/"
local tangent = {1, 1, 1, 1}
InfMap.parsed_collision_data = InfMap.parsed_collision_data or {}
InfMap.parsed_objects = InfMap.parsed_objects or {}

local function read_asset(name, ext)
	local path = "maps/" .. name .. "." .. ext
	return file.Read(path .. ".ain", "GAME") or file.Read(path, "GAME")
end

local function parse_materials(name, shaders)
	local materials, current = {}
	local text = read_asset(name, "mtl") or ""
	for line in text:gmatch("[^\r\n]+") do
		local cmd, value = line:match("^%s*(%S+)%s+([^#]-)%s*$")
		if cmd == "newmtl" then
			current = value
		elseif cmd == "map_Kd" and current then
			materials[current] = Material(materials_path .. value, "vertexlitgeneric mips smooth noclamp " .. (shaders or ""))
		elseif cmd == "bump" and materials[current] then
			local bump = Material(materials_path .. value, "mips smooth noclamp")
			materials[current]:SetTexture("$bumpmap", bump:GetTexture("$basetexture"))
		end
	end
	return materials
end

-- Sutherland-Hodgman clipping. Split one dimension at a time, then visit
-- only the cells touched by the surviving polygon in the next dimension.
local function clip(points, axis, plane, sign)
	local out, a = {}, points[#points]
	for _, b in ipairs(points) do
		local inside_a = (a[axis] - plane) * sign >= 0
		local inside_b = (b[axis] - plane) * sign >= 0
		if inside_a ~= inside_b then
			local cross = a + (b - a) * ((plane - a[axis]) / (b[axis] - a[axis]))
			cross[axis] = plane
			out[#out + 1] = cross
		end
		if inside_b then out[#out + 1] = b end
		a = b
	end
	return out
end

local function nondegenerate(a, b, c)
	return (b - a):Cross(c - a):LengthSqr() >= 0.0001
end

local function collision_writer(data)
	local half = InfMap.chunk_size
	local width, cell, visited = half * 2, {}, 0
	local function split(points, axis)
		if #points < 3 then return end
		if axis <= 3 then
			local low, high = points[1][axis], points[1][axis]
			for i = 2, #points do
				local v = points[i][axis]
				low, high = math.min(low, v), math.max(high, v)
			end
			local first = math.floor((low + half) / width)
			local last = math.floor((high + half) / width)
			if first + 1 == first or last + 1 == last then error("invalid OBJ coordinate") end
			for index = first, last do
				cell[axis] = index
				local polygon = points
				if index ~= first then polygon = clip(polygon, axis, index * width - half, 1) end
				if index ~= last then polygon = clip(polygon, axis, index * width + half, -1) end
				split(polygon, axis + 1)
			end
			return
		end

		visited = visited + 1
		if visited % yield_quota == 0 then coroutine.yield() end
		local chunk = Vector(cell[1], cell[2], cell[3])
		local key = InfMap.ezcoord(chunk)
		local shift = chunk * width
		for i = 3, #points do
			local a, b, c = points[1], points[i - 1], points[i]
			if nondegenerate(a, b, c) then
				local batches = data[key] or {{}}
				data[key] = batches
				local batch = batches[#batches]
				if #batch + 3 > collision_limit then
					batch = {}
					batches[#batches + 1] = batch
				end
				local n = #batch
				batch[n + 1] = {pos = a - shift}
				batch[n + 2] = {pos = b - shift}
				batch[n + 3] = {pos = c - shift}
			end
		end
	end
	return split
end

local function number(s)
	local n = tonumber(s)
	if n and math.abs(n) < math.huge then return n end
end

local function lookup(values, token)
	if not token:match("^[+-]?%d+$") then return nil end
	local index = number(token)
	if not index or index == 0 or index % 1 ~= 0 then return nil end
	if index < 0 then index = #values + 1 + index end
	return values[index]
end

local function vertex(token, positions, uvs, normals)
	if token:sub(-1) == "/" then return end
	local p, uv, normal = token:match("^([^/]+)/([^/]*)/([^/]*)$")
	if not p then p, uv = token:match("^([^/]+)/([^/]*)$") end
	local pos = lookup(positions, p or token)
	if not pos then return end
	local tex, direction
	if uv and uv ~= "" then
		tex = lookup(uvs, uv)
		if not tex then return end
	end
	if normal and normal ~= "" then
		direction = lookup(normals, normal)
		if not direction then return end
	end
	return {pos = pos, u = tex and tex[1], v = tex and -tex[2], normal = direction, userdata = tangent}
end

local function parse_geometry(text, translation, render_faces, collision)
	local positions, uvs, normals = {}, {}, {}
	local rotation = translation:GetAngles()
	local write = collision and collision_writer(collision)
	local active, material, line_number, rejected = nil, "", 0, 0
	-- OBJ indices are file-wide, including across o, g, usemtl and mtllib records.
	for raw in text:gmatch("[^\r\n]+") do
		line_number = line_number + 1
		local line = raw:gsub("#.*$", "")
		local cmd, rest = line:match("^%s*(%S+)%s*(.-)%s*$")
		if cmd == "v" or cmd == "vt" or cmd == "vn" then
			local sx, sy, sz = rest:match("^(%S+)%s*(%S*)%s*(%S*)")
			local x, y, z = number(sx), number(sy), number(sz)
			-- Invalid records still occupy an index, so later faces cannot silently shift.
			if cmd == "vt" then
				uvs[#uvs + 1] = x and (y or sy == "") and Vector(x, y or 0) or false
			elseif cmd == "vn" then
				local normal = x and y and z and Vector(-x, z, y) or false
				if normal and render_faces then normal:Rotate(rotation) end
				normals[#normals + 1] = normal
			else
				positions[#positions + 1] = x and y and z and translation * Vector(-x, z, y) or false
			end
		elseif cmd == "usemtl" then
			material, active = rest, nil
		elseif cmd == "f" then
			local face = {}
			for token in rest:gmatch("%S+") do
				local v = vertex(token, positions, uvs, normals)
				if not v then face = nil break end
				face[#face + 1] = v
			end
			if not face or #face < 3 then
				rejected = rejected + 1
			else
				for i = 3, #face do
					local a, b, c = face[i - 1], face[1], face[i]
					if nondegenerate(a.pos, b.pos, c.pos) then
						if render_faces then
							if not active or #active + 3 > render_limit then
								active = {material = material}
								render_faces[#render_faces + 1] = active
							end
							local n = #active
							active[n + 1], active[n + 2], active[n + 3] = a, b, c
						end
						if write then write({a.pos, b.pos, c.pos}, 1) end
					end
				end
			end
		end
		if line_number % yield_quota == 0 then coroutine.yield() end
	end
	if rejected > 0 then print("[InfMap] Skipped " .. rejected .. " invalid OBJ faces") end
end

local occupants, pending = {}, {}
local function remove_batches(key)
	local batches = InfMap.parsed_objects[key]
	if not batches then return end
	InfMap.parsed_objects[key] = nil
	pending[key] = nil
	for _, ent in pairs(batches) do SafeRemoveEntity(ent) end
end

local function ensure_batches(key, chunk, retry)
	local data = InfMap.parsed_collision_data[key]
	if not data then return end
	local batches = InfMap.parsed_objects[key] or {}
	InfMap.parsed_objects[key] = batches
	local failed
	for id, verts in ipairs(data) do
		local collider = batches[id]
		if not IsValid(collider) or collider:IsMarkedForDeletion() then
			batches[id] = nil
			collider = ents.Create("infmap_obj_collider")
			if not IsValid(collider) then
				failed = id
				break
			end
			collider:SetModel("models/props_junk/CinderBlock01a.mdl")
			collider:SetBatchID(id)
			InfMap.prop_update_chunk(collider, chunk)
			collider:Spawn()
			if IsValid(collider) and not collider:IsMarkedForDeletion() and collider:UpdateCollision(verts) then
				batches[id] = collider
			else
				SafeRemoveEntity(collider)
				failed = id
			end
		end
	end
	if not failed then return end
	if retry then
		ErrorNoHalt("[InfMap] Failed to create OBJ collider " .. failed .. " in " .. key .. "\n")
	elseif not pending[key] then
		pending[key] = batches
		timer.Simple(0.25, function()
			if pending[key] ~= batches then return end
			pending[key] = nil
			if occupants[key] and InfMap.parsed_objects[key] == batches then
				ensure_batches(key, chunk, true)
			end
		end)
	end
end

local function leave_chunk(ent, key)
	local members = occupants[key]
	if not members then return end
	members[ent] = nil
	if not next(members) then
		occupants[key] = nil
		remove_batches(key)
	end
end

local function update_membership(ent, chunk, old)
	if InfMap.filter_entities(ent) then return end
	local key = InfMap.ezcoord(chunk)
	if old and old ~= chunk then leave_chunk(ent, InfMap.ezcoord(old)) end
	if not InfMap.parsed_collision_data[key] then return end
	local members = occupants[key] or {}
	occupants[key] = members
	if members[ent] then return end
	members[ent] = true
	ensure_batches(key, chunk)
end

local function rebuild_occupied()
	for _, ent in ipairs(ents.GetAll()) do
		if IsValid(ent) and ent.CHUNK_OFFSET then update_membership(ent, ent.CHUNK_OFFSET) end
	end
end

local function removed(ent)
	local chunk = ent.CHUNK_OFFSET
	if not chunk then return end
	local key = InfMap.ezcoord(chunk)
	local batches = InfMap.parsed_objects[key]
	if batches and ent.GetBatchID and batches[ent:GetBatchID()] == ent then
		batches[ent:GetBatchID()] = nil
		-- A removed batch can be replaced without disturbing its neighbors.
		timer.Simple(0, function()
			if occupants[key] and InfMap.parsed_objects[key] == batches then ensure_batches(key, chunk) end
		end)
	else
		leave_chunk(ent, key)
	end
end

local function clear_collision()
	if SERVER then
		hook.Remove("PropUpdateChunk", "infmap_obj_spawn")
		hook.Remove("EntityRemoved", "infmap_obj_removed")
		hook.Remove("PostCleanupMap", "infmap_obj_cleanup")
		occupants = {}
		for key in pairs(InfMap.parsed_objects) do remove_batches(key) end
	end
	InfMap.parsed_collision_data = {}
end

local function destroy_meshes(objects)
	for _, object in ipairs(objects) do object.mesh:Destroy() end
end

local jobs = {}
function InfMap.clear_parsed_objects()
	for name, meshes in pairs(jobs) do
		hook.Remove("Think", name)
		destroy_meshes(meshes)
	end
	jobs = {}
	clear_collision()
	if CLIENT then destroy_meshes(InfMap.parsed_objects) end
	table.Empty(InfMap.parsed_objects)
end

-- Mode 1 draws an extra visual layer. Mode 2 builds only collision.
function InfMap.parse_obj(object_name, translation, client_only, shaders)
	if SERVER and client_only == 1 then return end
	local text = read_asset(object_name, "obj")
	if not text then
		print("[InfMap] Missing OBJ in maps/: " .. object_name)
		return
	end
	local name = "infmap_parse" .. object_name
	if jobs[name] then destroy_meshes(jobs[name]) end
	local meshes = {}
	jobs[name] = meshes
	local coro = coroutine.create(function()
		local faces = CLIENT and client_only ~= 2 and {} or nil
		local collision = client_only ~= 1 and {} or nil
		parse_geometry(text, translation, faces, collision)
		if faces then
			local materials = parse_materials(object_name, shaders)
			for _, batch in ipairs(faces) do
				local obj = {mesh = Mesh(), material = materials[batch.material]}
				meshes[#meshes + 1] = obj
				batch.material = nil
				obj.mesh:BuildFromTriangles(batch)
				coroutine.yield()
			end
		end
		if collision then
			clear_collision()
			InfMap.parsed_collision_data = collision
			if SERVER then
				hook.Add("PropUpdateChunk", "infmap_obj_spawn", update_membership)
				hook.Add("EntityRemoved", "infmap_obj_removed", removed)
				hook.Add("PostCleanupMap", "infmap_obj_cleanup", rebuild_occupied)
				rebuild_occupied()
			end
		end
		if faces then table.Add(InfMap.parsed_objects, meshes) end
	end)
	hook.Add("Think", name, function()
		local ok, err = coroutine.resume(coro)
		if not ok or coroutine.status(coro) == "dead" then
			hook.Remove("Think", name)
			jobs[name] = nil
			if not ok then
				destroy_meshes(meshes)
				ErrorNoHalt("[InfMap] " .. object_name .. ": " .. tostring(err) .. "\n")
			end
		end
	end)
end

if CLIENT then
	// render parsed objs
	local ambient = render.GetLightColor(Vector())
	local model_lights = {{
		type = MATERIAL_LIGHT_DIRECTIONAL,
		color = Vector(2, 2, 2),
		dir = Vector(1, 1, 1):GetNormalized(),
	}}
	local default_material = CreateMaterial("infmap_objdefault", "VertexLitGeneric", {
		["$basetexture"] = "dev/graygrid",
		["$model"] = 1,
		["$nocull"] = 1,
		["$alpha"] = 1
	})
	hook.Add("PostDrawOpaqueRenderables", "infmap_obj_render", function()
		if #InfMap.parsed_objects == 0 then return end
		local sun = util.GetSunInfo()
		if sun and sun.direction then
			model_lights[1].dir = -sun.direction
		end
		render.SetLocalModelLights(model_lights) // no lighting
		render.ResetModelLighting(ambient[1], ambient[2], ambient[3])

		cam.Start3D(InfMap.unlocalize_vector(EyePos(), LocalPlayer().CHUNK_OFFSET))
		for i = 1, #InfMap.parsed_objects do
			local object = InfMap.parsed_objects[i]
			render.SetMaterial(object.material or default_material)
			object.mesh:Draw()
		end
		cam.End3D()
	end)
end
