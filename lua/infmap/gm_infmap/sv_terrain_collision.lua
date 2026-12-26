-- Terrain and planets occupy disjoint altitude ranges. Each solid belongs
-- to at most one cell. Both kinds of collider use the same lifetime rules.
InfMap.chunk_table = InfMap.chunk_table or {}
local cells, membership = {}, {}
local cleaning = false

local function isLive(ent)
	return IsValid(ent) and not ent:IsMarkedForDeletion()
end

local function isOccupant(ent)
	return isLive(ent) and ent.CHUNK_OFFSET and not InfMap.filter_entities(ent) and ent:IsSolid()
end

local function getCell(chunk)
	local key = InfMap.ezcoord(chunk)
	if cells[key] then return cells[key] end

	local radius, material = InfMap.planet_at(chunk)
	local altitude = math.abs(chunk[3]) * InfMap.chunk_size * 2
	if not radius and altitude > InfMap.terrain_amplitude + InfMap.source_bounds[3] then return end

	local cell = {
		key = key,
		chunk = Vector(chunk),
		members = {},
		cache = radius and InfMap.planet_chunk_table or InfMap.chunk_table,
		radius = radius,
		material = material
	}
	cells[key] = cell
	return cell
end

local function retireCell(cell)
	-- Remove() waits until the next tick. A new arrival must not reuse this collider.
	local collider = cell.cache[cell.key]
	cell.cache[cell.key] = nil
	cells[cell.key] = nil
	if isLive(collider) then SafeRemoveEntity(collider) end
end

local function retainIfOccupied(cell)
	for ent in pairs(cell.members) do
		if isOccupant(ent) and ent.CHUNK_OFFSET == cell.chunk then return true end
		cell.members[ent] = nil
		membership[ent] = nil
	end
	retireCell(cell)
	return false
end

local function leaveCell(ent)
	local cell = membership[ent]
	if not cell then return end
	membership[ent] = nil
	cell.members[ent] = nil
	retainIfOccupied(cell)
end

local function spawnCollider(cell, class)
	local ent = ents.Create(class)
	if isLive(ent) then InfMap.prop_update_chunk(ent, cell.chunk) end
	if not isLive(ent) then return end

	ent:SetModel("models/props_c17/FurnitureCouch002a.mdl")
	if cell.radius then
		ent:SetPlanetRadius(cell.radius)
		ent:SetMaterial(cell.material:GetName())
	end
	ent:Spawn()
	if isLive(ent) and not ent.InfMapBuildFailed then return ent end

	if IsValid(ent) then
		cell.empty = ent.InfMapEmptyTerrain
		SafeRemoveEntity(ent)
	end
end

local function stillOccupied(cell)
	return not cleaning and cells[cell.key] == cell and retainIfOccupied(cell)
end

local function ensureCollider(cell)
	if cell.empty or cell.retrying or isLive(cell.cache[cell.key]) then return end
	cell.cache[cell.key] = nil

	local class = cell.radius and "infmap_planet" or "infmap_terrain_collider"
	local collider = spawnCollider(cell, class)
	if collider then
		cell.failed = nil
		cell.cache[cell.key] = collider
		return
	end

	-- A clipped surface can be empty. Only retry an actual failure.
	if cell.empty or cell.failed then return end
	cell.failed, cell.retrying = true, true
	ErrorNoHalt("[InfMap] Could not create " .. class .. " at " .. cell.key .. ". Check the entity limit and mesh data.\n")
	timer.Simple(1, function()
		cell.retrying = false
		if stillOccupied(cell) then ensureCollider(cell) end
	end)
end

local function updateOccupancy(ent, chunk)
	if cleaning then return end
	if not chunk or not isOccupant(ent) then
		leaveCell(ent)
		return
	end

	local cell = membership[ent]
	if cell and cell.chunk == chunk then
		ensureCollider(cell)
		return
	end

	leaveCell(ent)
	cell = getCell(chunk)
	if not cell then return end
	cell.members[ent], membership[ent] = true, cell
	ensureCollider(cell)
end

hook.Add("InfMapEnsureCollision", "infmap_collision_ready", updateOccupancy)
hook.Add("PropUpdateChunk", "infmap_infgen_terrain", function(ent, chunk)
	if chunk and chunk[3] <= -100 then
		leaveCell(ent)
		SafeRemoveEntity(ent)
		return
	end
	updateOccupancy(ent, chunk)
end)

hook.Add("EntityRemoved", "infmap_infgen_terrain", function(ent)
	if cleaning then return end
	leaveCell(ent)
	if not ent.CHUNK_OFFSET then return end

	local key = InfMap.ezcoord(ent.CHUNK_OFFSET)
	local cell = cells[key]
	if not cell or cell.cache[key] ~= ent then return end

	-- An external removal must not leave a stationary occupant without a floor.
	cell.cache[key] = nil
	timer.Simple(0, function()
		if stillOccupied(cell) then ensureCollider(cell) end
	end)
end)

local spawnPlatform
local function ensureSpawnPlatform()
	if isLive(spawnPlatform) then return end

	local platform = ents.Create("prop_physics")
	if isLive(platform) then
		platform:InfMap_SetPos(Vector(0, 0, -10))
		platform:SetModel("models/hunter/blocks/cube8x8x025.mdl")
		platform:SetMaterial("models/gibs/metalgibs/metal_gibs")
		platform:Spawn()
		local phys = isLive(platform) and platform:GetPhysicsObject()
		if IsValid(phys) then
			phys:EnableMotion(false)
			constraint.Weld(platform, game.GetWorld(), 0, 0, 0)
			InfMap.prop_update_chunk(platform, Vector())
			spawnPlatform = platform
		else
			SafeRemoveEntity(platform)
		end
	end

	if not isLive(spawnPlatform) then
		ErrorNoHalt("[InfMap] Failed to create the spawn platform at 0,0,0. Check the model and entity limit.\n")
	end
end

local function rebuildOccupancy()
	cleaning = false
	ensureSpawnPlatform()
	for _, ent in ipairs(ents.GetAll()) do
		if ent.CHUNK_OFFSET then updateOccupancy(ent, ent.CHUNK_OFFSET) end
	end
end

hook.Add("PreCleanupMap", "infmap_collision_cleanup", function()
	cleaning = true
	for _, cell in pairs(cells) do retireCell(cell) end
	cells, membership = {}, {}
end)
hook.Add("InitPostEntity", "infmap_terrain_init", rebuildOccupancy)
hook.Add("PostCleanupMap", "infmap_cleanup", rebuildOccupancy)
