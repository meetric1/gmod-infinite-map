-- Only maps whose second name component is "infmap" use these detours.
local map_name = string.lower(game.GetMap())
if string.Explode("_", map_name)[2] ~= "infmap" then return end

AddCSLuaFile()

InfMap = InfMap or {}
InfMap.chunk_size = 10000
InfMap.source_bounds = Vector(1, 1, 1) * math.pow(2, 14)

local function send_to_clients(path, prefix)
	if prefix ~= "sv" then AddCSLuaFile(path) end
end

local function load_in_realm(path, prefix)
	if (CLIENT and prefix ~= "sv") or (SERVER and prefix ~= "cl") then
		include(path)
	end
end

-- The server distributes map files first. Both realms must finish loading
-- the shared base before including any map-specific code.
local function visit_folder(dir, visit, map_first)
	local files, folders = file.Find(dir .. "*", "LUA")

	local function visit_map()
		for _, folder in ipairs(folders or {}) do
			if string.lower(folder) == map_name then
				visit_folder(dir .. folder .. "/", visit, map_first)
			end
		end
	end

	if map_first then visit_map() end
	for _, name in ipairs(files or {}) do
		visit(dir .. name, string.lower(string.sub(name, 1, 2)))
	end
	if not map_first then visit_map() end
end

if SERVER then
	resource.AddWorkshop("2905327911")
	visit_folder("infmap/", send_to_clients, true)
end

visit_folder("infmap/", load_in_realm, false)
