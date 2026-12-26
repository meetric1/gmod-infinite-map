// this file controls visual chunkloading and rendering
InfMap.megachunk_size = 10	// in chunks
InfMap.render_distance = 2	// ^
InfMap.render_max_height = 100	// ^
InfMap.filter.infmap_terrain_render = true // dont pass in chunks
InfMap.terrain_material = "infmap/flatgrass"

local function localChunk()
	local ply = LocalPlayer()
	if IsValid(ply) then return ply.CHUNK_OFFSET end
end

// chunkloading
local last_mega_chunk
local tileError = false
InfMap.client_chunks = InfMap.client_chunks or {}
hook.Add("PropUpdateChunk", "infmap_terrain_init", function(ent, chunk, old_chunk)
	if ent == LocalPlayer() and chunk and chunk[3] <= InfMap.render_max_height then
		local _, mega_chunk = InfMap.localize_vector(chunk, InfMap.megachunk_size) mega_chunk[3] = 0
		local chunk_scale = InfMap.chunk_size * 2
		local delta_chunk = mega_chunk - (last_mega_chunk or mega_chunk)
		local chunk_alloc = table.Copy(InfMap.client_chunks)
		local time = 0
		local failed = false
		for y = -InfMap.render_distance, InfMap.render_distance do
			InfMap.client_chunks[y] = InfMap.client_chunks[y] or {}
			for x = -InfMap.render_distance, InfMap.render_distance do
				// if the chunk the current xy chunk is going to go to is outside of the render distance remove it
				if math.abs(x - delta_chunk[1]) > InfMap.render_distance or math.abs(y - delta_chunk[2]) > InfMap.render_distance then
					SafeRemoveEntity(InfMap.client_chunks[y][x])
					InfMap.client_chunks[y][x] = nil
				end

				if chunk_alloc[y + delta_chunk[2]] and chunk_alloc[y + delta_chunk[2]][x + delta_chunk[1]] then
					InfMap.client_chunks[y][x] = chunk_alloc[y + delta_chunk[2]][x + delta_chunk[1]]
				else
					InfMap.client_chunks[y][x] = nil
				end
				// create chunk if it doesnt exist
				if not IsValid(InfMap.client_chunks[y][x]) then
					local location = Vector(x, y, 0) + mega_chunk
					local e = ents.CreateClientside("infmap_terrain_render")
					if IsValid(e) then e:Spawn() end
					if not IsValid(e) then
						if not tileError then
							ErrorNoHalt("[InfMap] Could not create terrain tile at " .. InfMap.ezcoord(location) .. ". Check the client entity limit.\n")
						end
						failed, tileError = true, true
						continue
					end
					e:SetAngles(Angle())
					e:SetMaterial(InfMap.terrain_material)
					e.CHUNK_OFFSET = location
					e:GenerateMesh(InfMap.height_function, location * InfMap.megachunk_size * 2, time)
					InfMap.client_chunks[y][x] = e
					time = time + 0.01
				end

				local e = InfMap.client_chunks[y][x]
				if !e.RENDER_MESH then continue end
				e.RENDER_MESH.Matrix:SetTranslation((e.CHUNK_OFFSET * InfMap.megachunk_size * 2 - chunk) * chunk_scale)
			end
		end

		tileError = failed
		last_mega_chunk = mega_chunk
	end
end)

// update renderbounds for these entities since they can appear outside of the source bounds
local chunksize = Vector(1, 1, 0) * InfMap.chunk_size * InfMap.megachunk_size * 2
local switch = false
hook.Add("RenderScene", "infmap_update_renderbounds", function(eyePos)
	local chunk = localChunk()
	if not chunk then return end
	local invalid = chunk[3] > InfMap.render_max_height
	if invalid and switch then return end
	switch = false
	for y = -InfMap.render_distance, InfMap.render_distance do
		if !InfMap.client_chunks[y] then continue end
		for x = -InfMap.render_distance, InfMap.render_distance do
			local chunk = InfMap.client_chunks[y][x]
			if !IsValid(chunk) or !chunk.RENDER_MESH then continue end

			// update render bounds when visible
			chunk:SetLocalRenderBounds(eyePos, chunksize)
			chunk:SetNoDraw(invalid)
			chunk:SetMaterial(InfMap.terrain_material)	//fixes materialurl addon for some reason
		end
	end
	if invalid then switch = true end
end)

// bigass plane
local size = 1000000000
local uvsize = 100000
local min = -100000
local big_plane = Mesh()
big_plane:BuildFromTriangles({
	{pos = Vector(size, size, min), normal = Vector(0, 0, 1), u = uvsize, v = 0, tangent = Vector(1, 0, 0), userdata = {1, 0, 0, -1}},
	{pos = Vector(size, -size, min), normal = Vector(0, 0, 1), u = uvsize, v = uvsize, tangent = Vector(1, 0, 0), userdata = {1, 0, 0, -1}},
	{pos = Vector(-size, -size, min), normal = Vector(0, 0, 1), u = 0, v = uvsize, tangent = Vector(1, 0, 0), userdata = {1, 0, 0, -1}},
	{pos = Vector(size, size, min), normal = Vector(0, 0, 1), u = uvsize, v = 0, tangent = Vector(1, 0, 0), userdata = {1, 0, 0, -1}},
	{pos = Vector(-size, -size, min), normal = Vector(0, 0, 1), u = 0, v = uvsize, tangent = Vector(1, 0, 0), userdata = {1, 0, 0, -1}},
	{pos = Vector(-size, size, min), normal = Vector(0, 0, 1), u = 0, v = 0, tangent = Vector(1, 0, 0), userdata = {1, 0, 0, -1}},
})

local render = render
local default_mat = Material(InfMap.terrain_material)
local plane_matrix = Matrix()
hook.Add("PostDraw2DSkyBox", "infmap_terrain_skybox", function()	//draw bigass plane
	local chunk = localChunk()
	if not chunk then return end
	render.OverrideDepthEnable(true, false)	// dont write to z buffer, this is in "skybox"
	render.SetMaterial(default_mat)
	render.ResetModelLighting(2, 2, 2)
	render.SetLocalModelLights()

	local offset = Vector(chunk)
	offset[1] = offset[1] % 1000
	offset[2] = offset[2] % 1000

	default_mat:SetFloat("$alpha", 1)	// make it visible
	plane_matrix:SetTranslation(InfMap.unlocalize_vector(Vector(), -offset))
	cam.PushModelMatrix(plane_matrix)
	big_plane:Draw()
	cam.PopModelMatrix()
	render.OverrideDepthEnable(false, false)
end)

InfMap.cloud_rts = {}
InfMap.cloud_mats = {}

-- Generate one scanline per frame. Transparent spans are already clear.
local cloud_layers = 10
local function drawCloudRow(y, layer, detail)
	local start, alpha = 0, 0
	for x = 0, 512 do
		local value = 0
		if x < 512 then
			local density = InfMap.simplex.Noise3D(x / 30, y / 30, layer / 50) - layer * 0.015
			value = math.Clamp(math.floor(density * 1024 + detail[x]), 0, 255)
		end
		if value ~= alpha then
			if alpha > 0 then
				surface.SetDrawColor(255, 255, 255, alpha)
				surface.DrawRect(start, y, x - start, 1)
			end
			start, alpha = x, value
		end
	end
end

local cloud_coro = coroutine.create(function()
	for i = 1, cloud_layers do
		InfMap.cloud_rts[i] = GetRenderTarget("infmap_clouds" .. i, 512, 512)
		InfMap.cloud_mats[i] = CreateMaterial("infmap_clouds" .. i, "UnlitGeneric", {
			["$basetexture"] = InfMap.cloud_rts[i]:GetName(),
			["$model"] = "1",
			["$nocull"] = "1",
			["$translucent"] = "1",
		})
		render.ClearRenderTarget(InfMap.cloud_rts[i], Color(127, 127, 127, 0))	// make gray so clouds have nice gray sides
	end

	local detail = {}
	for y = 0, 511 do
		for x = 0, 511 do
			detail[x] = (InfMap.simplex.Noise2D(x / 7, y / 7) + 1) * 128
		end
		for i = 1, cloud_layers do
			render.PushRenderTarget(InfMap.cloud_rts[i])
			cam.Start2D()
			local ok, reason = pcall(drawCloudRow, y, i, detail)
			cam.End2D()
			render.PopRenderTarget()
			if not ok then error("layer " .. i .. ", row " .. y .. ": " .. tostring(reason)) end
		end

		coroutine.yield()
	end
end)

hook.Add("PreDrawTranslucentRenderables", "infmap_clouds", function(_, sky)
	local chunk = localChunk()
	if sky or not chunk or not cloud_coro then return end
	local offset = Vector(chunk)
	offset[1] = ((offset[1] + 250 + CurTime() * 0.1) % 500) - 250
	offset[2] = ((offset[2] + 250 + CurTime() * 0.1) % 500) - 250
	offset[3] = offset[3] - 10

	if coroutine.status(cloud_coro) == "suspended" then
		local ok, reason = coroutine.resume(cloud_coro)
		if not ok then
			cloud_coro = nil
			ErrorNoHalt("[InfMap] Cloud generation failed. Clouds disabled: " .. tostring(reason) .. "\n")
			return
		end
	end

	// render cloud planes
	if offset[3] > 1 then
		for i = 1, cloud_layers do	// overlay 10 planes to give amazing 3d look
			render.SetMaterial(InfMap.cloud_mats[i])
			render.DrawQuadEasy(InfMap.unlocalize_vector(Vector(0, 0, (i - 1) * 10000), -offset), Vector(0, 0, 1), 20000000, 20000000)
		end
	else
		for i = cloud_layers, 1, -1 do	// do same thing but render in reverse since we are under clouds
			render.SetMaterial(InfMap.cloud_mats[i])
			render.DrawQuadEasy(InfMap.unlocalize_vector(Vector(0, 0, (i - 1) * 10000), -offset), Vector(0, 0, 1), 20000000, 20000000)
		end
	end
end)

hook.Add("SetupWorldFog", "!infmap_fog", function()	// The Fog Is Coming
	local chunk = localChunk()
	if not chunk then return end
	local co = chunk[3]
	render.FogStart(500000)
	render.FogMaxDensity(0.5 + (co / 400))	// magic numbers that look good
	render.FogColor(153, 178, 204)
	//render.FogColor(180, 190, 200)
	render.FogEnd(1000000 + math.max((co - 14) * 1000000, 0))
	render.FogMode(MATERIAL_FOG_LINEAR)

	//render.FogStart(50000000)
	//render.FogMaxDensity(0.9)	// magic numbers that look good
	//render.FogColor(153, 178, 204)
	//render.FogEnd(500000000)
	//render.FogMode(MATERIAL_FOG_LINEAR)
	return true
end)
