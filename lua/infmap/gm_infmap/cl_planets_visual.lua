local atmosphere = Material("infmap/atmosphere")

local function setPlanetLighting(render)
	-- Reset all six directions to keep the lighting consistent between draws.
	local ambient = render.GetAmbientLightColor() * 2
	render.SetLocalModelLights()
	render.SetModelLighting(1, ambient[1], ambient[2], ambient[3])
	render.SetModelLighting(3, ambient[1], ambient[2], ambient[3])
	render.SetModelLighting(5, 0, 0, 0)
	render.SetModelLighting(0, ambient[1], ambient[2], ambient[3])
	render.SetModelLighting(2, ambient[1], ambient[2], ambient[3])
	render.SetModelLighting(4, 2, 2, 2)
end

local function sphereResolution(distanceSquared)
	if distanceSquared < 4 then return 50 end
	if distanceSquared < 64 then return 10 end
	return 5
end

local function drawLayer(render, material, alpha, offset, radius, resolution)
	material:SetFloat("$alpha", alpha)
	render.SetMaterial(material)
	render.DrawSphere(InfMap.unlocalize_vector(Vector(), offset), radius, resolution, resolution)
end

local function drawPlanet(render, data, offset, radius, alpha)
	local distanceSquared = offset:LengthSqr()
	local resolution = sphereResolution(distanceSquared)
	drawLayer(render, data.OutsideMaterial, alpha, offset, radius, resolution)

	local clouds = data.Clouds
	if clouds then
		drawLayer(render, clouds[1], clouds[2], offset, radius * 1.025, resolution)
	end

	-- The atmosphere sphere faces inward and is only visible in the planet's chunk.
	if distanceSquared > 0 then return end
	local air = data.Atmosphere
	if air then
		atmosphere:SetVector("$color", air[1])
		drawLayer(render, atmosphere, air[2], offset, -radius, resolution)
	end
end

hook.Add("PostDrawOpaqueRenderables", "infmap_planet_render", function()
	local render = render
	local ply = LocalPlayer()
	local chunk = IsValid(ply) and ply.CHUNK_OFFSET
	if not chunk then return end

	local altitude = InfMap.unlocalize_vector(EyePos(), chunk)[3]
	local alpha = math.min(altitude / 20000 / 175, 1)
	if alpha < 0.1 then return end

	setPlanetLighting(render)
	local range = InfMap.planet_render_distance
	local _, sector = InfMap.localize_vector(chunk, InfMap.planet_spacing * 0.5)
	for dy = -range, range do
		for dx = -range, range do
			local center, radius, kind = InfMap.planet_info(dx + sector[1], dy + sector[2])
			local data = InfMap.planet_data[kind]
			if data then drawPlanet(render, data, center - chunk, radius, alpha) end
		end
	end
end)

local render = render
local sky = Material("infmap/sky")
hook.Add("PostDraw2DSkyBox", "infmap_space_skybox", function()
	local ply = LocalPlayer()
	if not IsValid(ply) or not ply.CHUNK_OFFSET then return end

	local eye = EyePos()
	local altitude = InfMap.unlocalize_vector(eye, ply.CHUNK_OFFSET)[3]
	local alpha = math.Clamp(altitude / (20000 * 175), 0, 1)
	render.OverrideDepthEnable(true, false)
	sky:SetFloat("$alpha", alpha)
	render.SetMaterial(sky)
	render.DrawSphere(eye, -180, 50, 50)
	render.OverrideDepthEnable(false, false)
end)
