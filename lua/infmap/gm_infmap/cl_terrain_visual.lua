-- A tile spans two megachunk half-widths. The visible grid is centered on the player.
InfMap.megachunk_size = 10
InfMap.render_distance = 2
InfMap.render_max_height = 100
InfMap.filter.infmap_terrain_render = true
InfMap.terrain_material = "infmap/flatgrass"

local function localChunk()
	local ply = LocalPlayer()
	if IsValid(ply) then return ply.CHUNK_OFFSET end
end

local lastCenter
local tileError = false
InfMap.client_chunks = InfMap.client_chunks or {}

local function createTile(location, delay)
	local tile = ents.CreateClientside("infmap_terrain_render")
	if IsValid(tile) then tile:Spawn() end
	if not IsValid(tile) then
		if not tileError then
			ErrorNoHalt("[InfMap] Could not create terrain tile at " .. InfMap.ezcoord(location) .. ". Check the client entity limit.\n")
		end
		tileError = true
		return
	end

	tile:SetAngles(Angle())
	tile:SetMaterial(InfMap.terrain_material)
	tile.CHUNK_OFFSET = location
	tile:GenerateMesh(InfMap.height_function, location * InfMap.megachunk_size * 2, delay)
	return tile
end

local function outsideGrid(x, y)
	return math.abs(x) > InfMap.render_distance or math.abs(y) > InfMap.render_distance
end

hook.Add("PropUpdateChunk", "infmap_terrain_init", function(ent, chunk, oldChunk)
	if ent ~= LocalPlayer() or not chunk or chunk[3] > InfMap.render_max_height then return end

	local _, center = InfMap.localize_vector(chunk, InfMap.megachunk_size)
	center[3] = 0
	local stride = InfMap.chunk_size * 2
	local delta = center - (lastCenter or center)
	local previous = table.Copy(InfMap.client_chunks)
	local delay, failed = 0, false

	for y = -InfMap.render_distance, InfMap.render_distance do
		local row = InfMap.client_chunks[y] or {}
		InfMap.client_chunks[y] = row
		local oldRow = previous[y + delta[2]]
		for x = -InfMap.render_distance, InfMap.render_distance do
			-- Discard old tiles leaving the window, then look up the tile now in this slot.
			if outsideGrid(x - delta[1], y - delta[2]) then
				SafeRemoveEntity(row[x])
				row[x] = nil
			end
			row[x] = oldRow and oldRow[x + delta[1]] or nil
			local tile = row[x]
			if not IsValid(tile) then
				tile = createTile(Vector(x, y, 0) + center, delay)
				if not tile then
					failed = true
					continue
				end
				row[x] = tile
				delay = delay + 0.01
			end

			if tile.RENDER_MESH then
				local offset = tile.CHUNK_OFFSET * InfMap.megachunk_size * 2 - chunk
				tile.RENDER_MESH.Matrix:SetTranslation(offset * stride)
			end
		end
	end
	tileError = failed
	lastCenter = center
end)

local tileSize = Vector(1, 1, 0) * InfMap.chunk_size * InfMap.megachunk_size * 2
local tilesHidden = false
hook.Add("RenderScene", "infmap_update_renderbounds", function(eyePos)
	local chunk = localChunk()
	if not chunk then return end

	local hide = chunk[3] > InfMap.render_max_height
	if hide and tilesHidden then return end
	tilesHidden = false
	for y = -InfMap.render_distance, InfMap.render_distance do
		local row = InfMap.client_chunks[y]
		if not row then continue end
		for x = -InfMap.render_distance, InfMap.render_distance do
			local tile = row[x]
			if not IsValid(tile) or not tile.RENDER_MESH then continue end
			tile:SetLocalRenderBounds(eyePos, tileSize)
			tile:SetNoDraw(hide)
			tile:SetMaterial(InfMap.terrain_material) -- Preserve MaterialURL compatibility.
		end
	end
	tilesHidden = hide
end)

-- Extend the ground into the skybox beyond the detailed tiles.
local function horizonVertex(x, y)
	local extent, uv = 1000000000, 100000
	return {
		pos = Vector(x * extent, y * extent, -100000),
		normal = Vector(0, 0, 1),
		u = x > 0 and uv or 0,
		v = y < 0 and uv or 0,
		tangent = Vector(1, 0, 0),
		userdata = {1, 0, 0, -1}
	}
end

local horizon = Mesh()
horizon:BuildFromTriangles({
	horizonVertex(1, 1), horizonVertex(1, -1), horizonVertex(-1, -1),
	horizonVertex(1, 1), horizonVertex(-1, -1), horizonVertex(-1, 1),
})

local render = render
local horizonMaterial = Material(InfMap.terrain_material)
local horizonMatrix = Matrix()
hook.Add("PostDraw2DSkyBox", "infmap_terrain_skybox", function()
	local chunk = localChunk()
	if not chunk then return end
	render.OverrideDepthEnable(true, false)
	render.SetMaterial(horizonMaterial)
	render.ResetModelLighting(2, 2, 2)
	render.SetLocalModelLights()

	local offset = Vector(chunk)
	offset[1] = offset[1] % 1000
	offset[2] = offset[2] % 1000
	horizonMaterial:SetFloat("$alpha", 1)
	horizonMatrix:SetTranslation(InfMap.unlocalize_vector(Vector(), -offset))
	cam.PushModelMatrix(horizonMatrix)
	horizon:Draw()
	cam.PopModelMatrix()
	render.OverrideDepthEnable(false, false)
end)

InfMap.cloud_rts = {}
InfMap.cloud_mats = {}
local cloudLayers, cloudSize = 10, 512

local function createCloudLayer(index)
	local name = "infmap_clouds" .. index
	local target = GetRenderTarget(name, cloudSize, cloudSize)
	InfMap.cloud_rts[index] = target
	InfMap.cloud_mats[index] = CreateMaterial(name, "UnlitGeneric", {
		["$basetexture"] = target:GetName(),
		["$model"] = "1",
		["$nocull"] = "1",
		["$translucent"] = "1",
	})
	render.ClearRenderTarget(target, Color(127, 127, 127, 0))
end

-- Submit equal-alpha spans together. The final transparent sample flushes the row.
local function drawCloudRow(y, layer, detail)
	local noise, floor = InfMap.simplex.Noise3D, math.floor
	local sampleY, sampleZ, bias = y / 30, layer / 50, layer * 0.015
	local setColor, drawRect = surface.SetDrawColor, surface.DrawRect
	local start, alpha = 0, 0
	for x = 0, cloudSize do
		local value = 0
		if x < cloudSize then
			local density = noise(x / 30, sampleY, sampleZ) - bias
			local opacity = density * 1024 + detail[x]
			-- Only partially transparent samples need rounding.
			if opacity >= 255 then
				value = 255
			elseif opacity > 0 then
				value = floor(opacity)
			end
		end
		if value ~= alpha then
			if alpha > 0 then
				setColor(255, 255, 255, alpha)
				drawRect(start, y, x - start, 1)
			end
			start, alpha = x, value
		end
	end
end

local function renderCloudRow(y, layer, detail)
	render.PushRenderTarget(InfMap.cloud_rts[layer])
	cam.Start2D()
	local ok, reason = pcall(drawCloudRow, y, layer, detail)
	cam.End2D()
	render.PopRenderTarget()
	if not ok then error("layer " .. layer .. ", row " .. y .. ": " .. tostring(reason)) end
end

local function generateClouds()
	for layer = 1, cloudLayers do createCloudLayer(layer) end

	-- Share the 2D detail between layers and yield once per scanline.
	local detail = {}
	for y = 0, cloudSize - 1 do
		local noise, sampleY = InfMap.simplex.Noise2D, y / 7
		for x = 0, cloudSize - 1 do
			detail[x] = (noise(x / 7, sampleY) + 1) * 128
		end
		for layer = 1, cloudLayers do
			renderCloudRow(y, layer, detail)
		end
		coroutine.yield()
	end
end

local function drawCloudLayers(offset)
	-- Draw back to front, reversing the layer order below the clouds.
	local first, last, step = 1, cloudLayers, 1
	if not (offset[3] > 1) then first, last, step = cloudLayers, 1, -1 end
	for layer = first, last, step do
		render.SetMaterial(InfMap.cloud_mats[layer])
		local center = InfMap.unlocalize_vector(Vector(0, 0, (layer - 1) * 10000), -offset)
		render.DrawQuadEasy(center, Vector(0, 0, 1), 20000000, 20000000)
	end
end

local cloudGenerator = coroutine.create(generateClouds)
hook.Add("PreDrawTranslucentRenderables", "infmap_clouds", function(_, sky)
	local chunk = localChunk()
	if sky or not chunk or not cloudGenerator then return end

	local offset = Vector(chunk)
	offset[1] = ((offset[1] + 250 + CurTime() * 0.1) % 500) - 250
	offset[2] = ((offset[2] + 250 + CurTime() * 0.1) % 500) - 250
	offset[3] = offset[3] - 10

	if coroutine.status(cloudGenerator) == "suspended" then
		local ok, reason = coroutine.resume(cloudGenerator)
		if not ok then
			cloudGenerator = nil
			ErrorNoHalt("[InfMap] Cloud generation failed. Clouds disabled: " .. tostring(reason) .. "\n")
			return
		end
	end
	drawCloudLayers(offset)
end)

hook.Add("SetupWorldFog", "!infmap_fog", function()
	local chunk = localChunk()
	if not chunk then return end
	local altitude = chunk[3]
	render.FogStart(500000)
	render.FogMaxDensity(0.5 + (altitude / 400))
	render.FogColor(153, 178, 204)
	render.FogEnd(1000000 + math.max((altitude - 14) * 1000000, 0))
	render.FogMode(MATERIAL_FOG_LINEAR)
	return true
end)
