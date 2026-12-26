-- Terrain and planets occupy disjoint altitude ranges. Track each solid once.
InfMap.chunk_table = InfMap.chunk_table or {}
local cells, membership = {}, {}
local cleaning = false

local function live(ent)
	return IsValid(ent) and not ent:IsMarkedForDeletion()
end

local function occupant(ent)
	return live(ent) and ent.CHUNK_OFFSET and not InfMap.filter_entities(ent) and ent:IsSolid()
end

local function retire(cell)
	local collider = cell.cache[cell.key]
	cell.cache[cell.key] = nil -- Remove() is deferred until next tick.
	cells[cell.key] = nil
	if live(collider) then SafeRemoveEntity(collider) end
end

local function occupied(cell)
	for ent in pairs(cell.members) do
		if occupant(ent) and ent.CHUNK_OFFSET == cell.chunk then return true end
		cell.members[ent] = nil
		membership[ent] = nil
	end
	retire(cell)
	return false
end

local function leave(ent)
	local cell = membership[ent]
	if not cell then return end
	membership[ent] = nil
	cell.members[ent] = nil
	occupied(cell)
end

local function ensure(cell)
	local key = cell.key
	if cell.empty or cell.retrying or live(cell.cache[key]) then return end
	cell.cache[key] = nil

	local class = cell.radius and "infmap_planet" or "infmap_terrain_collider"
	local ent = ents.Create(class)
	if live(ent) then InfMap.prop_update_chunk(ent, cell.chunk) end
	if live(ent) then
		ent:SetModel("models/props_c17/FurnitureCouch002a.mdl")
		if cell.radius then
			ent:SetPlanetRadius(cell.radius)
			ent:SetMaterial(cell.material:GetName())
		end
		ent:Spawn()
		if live(ent) and not ent.InfMapBuildFailed then
			cell.failed = nil
			cell.cache[key] = ent
			return
		end
		if IsValid(ent) then
			cell.empty = ent.InfMapEmptyTerrain
			SafeRemoveEntity(ent)
			if cell.empty then return end
		end
	end

	-- Retry a transient entity limit once, without logging on every occupant update.
	if cell.failed then return end
	cell.failed, cell.retrying = true, true
	ErrorNoHalt("[InfMap] Could not create " .. class .. " at " .. key .. ". Check the entity limit and mesh data.\n")
	timer.Simple(1, function()
		cell.retrying = false
		if not cleaning and cells[key] == cell and occupied(cell) then ensure(cell) end
	end)
end

local function update(ent, chunk)
	if cleaning then return end
	local cell = membership[ent]
	if not chunk or not occupant(ent) then
		leave(ent)
		return
	end
	if cell and cell.chunk == chunk then
		ensure(cell)
		return
	end
	leave(ent)
	local key = InfMap.ezcoord(chunk)
	cell = cells[key]
	if not cell then
		local radius, material = InfMap.planet_at(chunk)
		local z = math.abs(chunk[3]) * InfMap.chunk_size * 2
		if not radius and z > InfMap.terrain_amplitude + InfMap.source_bounds[3] then return end
		cell = {
			key = key, chunk = Vector(chunk), members = {},
			cache = radius and InfMap.planet_chunk_table or InfMap.chunk_table,
			radius = radius, material = material
		}
		cells[key] = cell
	end
	cell.members[ent], membership[ent] = true, cell
	ensure(cell)
end

hook.Add("InfMapEnsureCollision", "infmap_collision_ready", update)
hook.Add("PropUpdateChunk", "infmap_infgen_terrain", function(ent, chunk)
	if chunk and chunk[3] <= -100 then
		leave(ent)
		SafeRemoveEntity(ent)
		return
	end
	update(ent, chunk)
end)

hook.Add("EntityRemoved", "infmap_infgen_terrain", function(ent)
	if cleaning then return end
	leave(ent)
	if not ent.CHUNK_OFFSET then return end
	local key = InfMap.ezcoord(ent.CHUNK_OFFSET)
	local cell = cells[key]
	if not cell or cell.cache[key] ~= ent then return end
	cell.cache[key] = nil
	-- An external removal must not leave a stationary occupant without a floor.
	timer.Simple(0, function()
		if not cleaning and cells[key] == cell and occupied(cell) then ensure(cell) end
	end)
end)

local spawnPlatform
local function resetAll()
	cleaning = false
	if not live(spawnPlatform) then
		local e = ents.Create("prop_physics")
		if live(e) then
			e:InfMap_SetPos(Vector(0, 0, -10))
			e:SetModel("models/hunter/blocks/cube8x8x025.mdl")
			e:SetMaterial("models/gibs/metalgibs/metal_gibs")
			e:Spawn()
			local phys = live(e) and e:GetPhysicsObject()
			if IsValid(phys) then
				phys:EnableMotion(false)
				constraint.Weld(e, game.GetWorld(), 0, 0, 0)
				InfMap.prop_update_chunk(e, Vector())
				spawnPlatform = e
			else
				SafeRemoveEntity(e)
			end
		end
		if not live(spawnPlatform) then
			ErrorNoHalt("[InfMap] Failed to create the spawn platform at 0,0,0. Check the model and entity limit.\n")
		end
	end
	for _, ent in ipairs(ents.GetAll()) do
		if ent.CHUNK_OFFSET then update(ent, ent.CHUNK_OFFSET) end
	end
end

hook.Add("PreCleanupMap", "infmap_collision_cleanup", function()
	cleaning = true
	for _, cell in pairs(cells) do retire(cell) end
	cells, membership = {}, {}
end)
hook.Add("InitPostEntity", "infmap_terrain_init", resetAll)
hook.Add("PostCleanupMap", "infmap_cleanup", resetAll)
