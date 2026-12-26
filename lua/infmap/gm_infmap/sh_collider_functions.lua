InfMap.simplex = include("simplex.lua")
InfMap.chunk_resolution = 3

InfMap.filter["infmap_terrain_collider"] = true
InfMap.filter["infmap_planet"] = true
InfMap.disable_pickup["infmap_terrain_collider"] = true
InfMap.disable_pickup["infmap_planet"] = true

InfMap.planet_render_distance = 3
InfMap.planet_spacing = 50
InfMap.planet_uv_scale = 40
InfMap.planet_resolution = 20
InfMap.planet_tree_resolution = 32
InfMap.planet_data = {
	[1] = { -- mercury
		OutsideMaterial = Material("infmap_planets/mercury"),
		InsideMaterial = Material("infmap_planets/mercury_inside"),
	},
	[2] = { -- venus
		OutsideMaterial = Material("infmap_planets/venus"),
		InsideMaterial = Material("infmap_planets/venus_inside"),
		Atmosphere = {
			Vector(0.9, 0.75, 0.4),
			0.25
		},
		Clouds = {
			Material("infmap_planets/venus_clouds"),
			1
		},
	},
	[3] = { -- earth
		OutsideMaterial = Material("infmap_planets/earth"),
		InsideMaterial = Material("infmap/flatgrass"),
		Atmosphere = {
			Vector(0.66, 0.86, 0.95),
			0.25
		},
		Clouds = {
			Material("infmap_planets/earth_clouds"),
			1
		},
	},
	[4] = { -- mars
		OutsideMaterial = Material("infmap_planets/mars"),
		InsideMaterial = Material("infmap_planets/mars_inside"),
		Atmosphere = {
			Vector(0.9, 0.65, 0.55),
			0.5
		},
	},
	[5] = { -- jupiter
		OutsideMaterial = Material("infmap_planets/jupiter"),
		InsideMaterial = Material("infmap_planets/jupiter_inside"),
		Atmosphere = {
			Vector(0.9, 0.9, 0.8),
			0.6
		},
	},
	[6] = { -- saturn
		OutsideMaterial = Material("infmap_planets/saturn"),
		InsideMaterial = Material("infmap_planets/saturn_inside"),
		Atmosphere = {
			Vector(0.9, 0.85, 0.7),
			0.6
		},
	},
	[7] = { -- uranus
		OutsideMaterial = Material("infmap_planets/uranus"),
		InsideMaterial = Material("infmap_planets/uranus_inside"),
		Atmosphere = {
			Vector(0.5, 0.65, 0.7),
			0.8
		},
	},
	[8] = { -- neptune
		OutsideMaterial = Material("infmap_planets/neptune"),
		InsideMaterial = Material("infmap_planets/neptune_inside"),
		Atmosphere = {
			Vector(0.2, 0.25, 0.5),
			0.8
		},
	},
	[9] = { -- moon
		OutsideMaterial = Material("infmap_planets/moon"),
		InsideMaterial = Material("infmap_planets/moon_inside"),
	},
}

InfMap.terrain_amplitude = 75000
local noise2d = InfMap.simplex.Noise2D

function InfMap.height_function(x, y)
	-- Flat strips cross at the starting area.
	if (x > -0.5 and x < 0.5) or (y > -0.5 and y < 0.5) then return -15 end

	x = x - 3
	local height = noise2d(x / 25, y / 25 + 100000) * InfMap.terrain_amplitude
	local attenuation = math.max((noise2d(x / 100, y / 100) * 15) ^ 3, 1)
	return height / attenuation
end

function InfMap.planet_height_function(x, y, radius)
	-- Keep the central grid point inside even the smallest planet.
	local amplitude = radius and math.min(radius * 0.5, 2000) or 2000
	local height = noise2d(x / 15000, y / 15000) * amplitude
	return height / math.max(noise2d(x / 9000, y / 9000) * 10, 1)
end

-- Latch the setting for the whole map so a console change cannot move existing planets.
local legacyPlanets = false
if SERVER then
	local legacy = CreateConVar("infmap_legacy_planets", "0", FCVAR_ARCHIVE,
		"Use the original planet positions, radii and types on the next map load.", 0, 1)
	legacyPlanets = legacy:GetBool()
	SetGlobalBool("infmap_legacy_planets", legacyPlanets)
end

local function planetType(seed, legacy)
	local count = #InfMap.planet_data
	if legacy then
		-- Existing worlds use rounded values with the last entry excluded.
		return math.Round(util.SharedRandom("Type" .. seed, 1, count - 1))
	end
	local index = 1 + math.floor(util.SharedRandom("Type" .. seed, 0, count))
	return math.min(count, index)
end

function InfMap.planet_info(x, y)
	local legacy = legacyPlanets or (CLIENT and GetGlobalBool("infmap_legacy_planets", false))
	local seed = x .. (legacy and "" or ",") .. y
	local limit = InfMap.planet_spacing / 2 - 1
	local dx = math.floor(util.SharedRandom("X" .. seed, -limit, limit))
	local dy = math.floor(util.SharedRandom("Y" .. seed, -limit, limit))
	local dz = math.floor(util.SharedRandom("Z" .. seed, 0, 100))

	local center = Vector(x * InfMap.planet_spacing + dx, y * InfMap.planet_spacing + dy, dz + 200)
	local radius = math.floor(util.SharedRandom("Radius" .. seed, InfMap.chunk_size / 10, InfMap.chunk_size))
	local kind = planetType(seed, legacy)
	return center, radius, kind
end

if CLIENT then return end

hook.Add("InitPostEntity", "infmap_physenv_setup", function()
	local maxSpeed = 270079 -- Mach 20 in Hammer units
	physenv.SetPerformanceSettings({MaxVelocity = maxSpeed, MaxAngularVelocity = maxSpeed})
	RunConsoleCommand("sv_maxvelocity", tostring(maxSpeed))
end)
