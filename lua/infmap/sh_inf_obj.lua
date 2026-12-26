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

-- Split only between triangles. The order of the resulting arrays also
-- determines the batch IDs that clients receive from the server.
local function append_triangle(batch, a, b, c)
	local n = #batch
	batch[n + 1], batch[n + 2], batch[n + 3] = a, b, c
end

local function cell_range(points, axis, half, width)
	local low, high = points[1][axis], points[1][axis]
	for i = 2, #points do
		local value = points[i][axis]
		low, high = math.min(low, value), math.max(high, value)
	end
	local first = math.floor((low + half) / width)
	local last = math.floor((high + half) / width)
	if first + 1 == first or last + 1 == last then error("invalid OBJ coordinate") end
	return first, last
end

local function write_polygon(data, chunk, width, points)
	local key = InfMap.ezcoord(chunk)
	local shift = chunk * width
	for i = 3, #points do
		local a, b, c = points[1], points[i - 1], points[i]
		if nondegenerate(a, b, c) then
			local batches = data[key] or {}
			data[key] = batches
			local batch = batches[#batches]
			if not batch or #batch + 3 > collision_limit then
				batch = {}
				batches[#batches + 1] = batch
			end
			append_triangle(batch, {pos = a - shift}, {pos = b - shift}, {pos = c - shift})
		end
	end
end

local function collision_writer(data)
	local half = InfMap.chunk_size
	local width, cell, visited = half * 2, {}, 0
	local function split(points, axis)
		if #points < 3 then return end
		if axis > 3 then
			visited = visited + 1
			if visited % yield_quota == 0 then coroutine.yield() end
			write_polygon(data, Vector(cell[1], cell[2], cell[3]), width, points)
			return
		end

		local first, last = cell_range(points, axis, half, width)
		for index = first, last do
			cell[axis] = index
			local polygon = points
			if index ~= first then polygon = clip(polygon, axis, index * width - half, 1) end
			if index ~= last then polygon = clip(polygon, axis, index * width + half, -1) end
			split(polygon, axis + 1)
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

-- Reject the entire face on a bad index, even if its first triangle was valid.
local function parse_face(text, positions, uvs, normals)
	local face = {}
	for token in text:gmatch("%S+") do
		local v = vertex(token, positions, uvs, normals)
		if not v then return end
		face[#face + 1] = v
	end
	if #face >= 3 then return face end
end

local function parse_geometry(text, translation, render_faces, collision)
	-- Indices are file-wide across o, g, usemtl and mtllib records.
	local positions, uvs, normals = {}, {}, {}
	local rotation = translation:GetAngles()
	local write_collision = collision and collision_writer(collision)
	local active, material = nil, ""

	local function add_attribute(cmd, values)
		local sx, sy, sz = values:match("^(%S+)%s*(%S*)%s*(%S*)")
		local x, y, z = number(sx), number(sy), number(sz)
		-- Reserve the index of an invalid record so later indices stay stable.
		if cmd == "vt" then
			uvs[#uvs + 1] = x and (y or sy == "") and Vector(x, y or 0) or false
		elseif cmd == "vn" then
			local normal = x and y and z and Vector(-x, z, y) or false
			if normal and render_faces then normal:Rotate(rotation) end
			normals[#normals + 1] = normal
		else
			positions[#positions + 1] = x and y and z and translation * Vector(-x, z, y) or false
		end
	end

	local function write_triangle(a, b, c)
		if not nondegenerate(a.pos, b.pos, c.pos) then return end
		if render_faces then
			if not active or #active + 3 > render_limit then
				active = {material = material}
				render_faces[#render_faces + 1] = active
			end
			append_triangle(active, a, b, c)
		end
		if write_collision then write_collision({a.pos, b.pos, c.pos}, 1) end
	end

	local line_number, rejected = 0, 0
	for raw in text:gmatch("[^\r\n]+") do
		line_number = line_number + 1
		local line = raw:gsub("#.*$", "")
		local cmd, rest = line:match("^%s*(%S+)%s*(.-)%s*$")
		if cmd == "v" or cmd == "vt" or cmd == "vn" then
			add_attribute(cmd, rest)
		elseif cmd == "usemtl" then
			material, active = rest, nil
		elseif cmd == "f" then
			local face = parse_face(rest, positions, uvs, normals)
			if face then
				-- Reverse the fan winding for the OBJ-to-Source axis conversion.
				for i = 3, #face do
					write_triangle(face[i - 1], face[1], face[i])
				end
			else
				rejected = rejected + 1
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

local function live_collider(ent)
	return IsValid(ent) and not ent:IsMarkedForDeletion()
end

local function initialize_collider(collider, id, chunk, verts)
	collider:SetModel("models/props_junk/CinderBlock01a.mdl")
	collider:SetBatchID(id)
	InfMap.prop_update_chunk(collider, chunk)
	collider:Spawn()
	if live_collider(collider) and collider:UpdateCollision(verts) then
		return collider
	end
	SafeRemoveEntity(collider)
end

-- Stop allocating when the entity limit is exhausted. A single bad mesh,
-- on the other hand, must not prevent the remaining batches from spawning.
local function fill_batches(batches, data, chunk)
	local failed
	for id, verts in ipairs(data) do
		if not live_collider(batches[id]) then
			batches[id] = nil
			local collider = ents.Create("infmap_obj_collider")
			if not IsValid(collider) then return id end
			local initialized = initialize_collider(collider, id, chunk, verts)
			if initialized then
				batches[id] = initialized
			else
				-- A spawn hook may already have supplied a replacement.
				failed = id
			end
		end
	end
	return failed
end

local function ensure_batches(key, chunk, retry)
	local data = InfMap.parsed_collision_data[key]
	if not data then return end
	local batches = InfMap.parsed_objects[key] or {}
	InfMap.parsed_objects[key] = batches

	local failed = fill_batches(batches, data, chunk)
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

local function install_collision(collision)
	clear_collision()
	InfMap.parsed_collision_data = collision
	if SERVER then
		hook.Add("PropUpdateChunk", "infmap_obj_spawn", update_membership)
		hook.Add("EntityRemoved", "infmap_obj_removed", removed)
		hook.Add("PostCleanupMap", "infmap_obj_cleanup", rebuild_occupied)
		rebuild_occupied()
	end
end

local function build_meshes(faces, materials, meshes)
	for _, batch in ipairs(faces) do
		local object = {mesh = Mesh(), material = materials[batch.material]}
		meshes[#meshes + 1] = object
		batch.material = nil
		object.mesh:BuildFromTriangles(batch)
		coroutine.yield()
	end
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
		if faces then build_meshes(faces, parse_materials(object_name, shaders), meshes) end

		-- Publish only after the last mesh has been built.
		if collision then install_collision(collision) end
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
		render.SetLocalModelLights(model_lights)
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
