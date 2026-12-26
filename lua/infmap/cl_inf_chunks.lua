-- The spawn effect interferes with per-entity render overrides.
hook.Add("InitPostEntity", "inf_init", function()
	LocalPlayer():ConCommand("cl_drawspawneffect 0")
end)

-- Squared distances in chunks.
local point_bounds_distance_sqr = 16
local box_draw_distance_sqr = 100
local max_draw_distance_sqr = 100 * 100
local function skip_draw() end

-- Queue new arrivals immediately and periodically drop stale entries.
InfMap.all_ents = {}
local listed = {}
local function queue_bounds(ent)
	if listed[ent] then return end
	listed[ent] = true
	InfMap.all_ents[#InfMap.all_ents + 1] = ent
end

local function has_visible_override(ent)
	return ent.RenderOverride and ent.RenderOverride ~= skip_draw
end

local function rebuild_bounds_queue()
	InfMap.all_ents, listed = {}, {}
	local viewer_chunk = LocalPlayer().CHUNK_OFFSET
	if not viewer_chunk then return end

	for _, ent in ipairs(ents.GetAll()) do
		if not ent.CHUNK_OFFSET or ent.CHUNK_OFFSET == viewer_chunk then continue end
		if not has_visible_override(ent) then continue end
		if ent:GetNoDraw() or InfMap.filter_entities(ent) then continue end
		if (ent.CHUNK_OFFSET - viewer_chunk):LengthSqr() <= max_draw_distance_sqr then
			queue_bounds(ent)
		end
	end
end
timer.Create("infinite_chunkmove_update", 0.5, 0, rebuild_bounds_queue)

local function rotated_bounds(ent)
	local mins, maxs = ent.RENDER_BOUNDS[1], ent.RENDER_BOUNDS[2]
	-- GetRotatedAABB can return two zero vectors for an unrotated entity.
	if ent:GetAngles() == Angle() then return mins, maxs end
	return ent:GetRotatedAABB(mins, maxs)
end

-- Source culls boxes outside its map. Project each remote box toward the
-- camera, preserving its angular size while keeping it inside the map.
local function update_bounds(ent, eye_pos, viewer_chunk, max_distance)
	if not IsValid(ent) or not has_visible_override(ent) or not ent.CHUNK_OFFSET then return end
	local relative_chunk = ent.CHUNK_OFFSET - viewer_chunk
	if relative_chunk == vector_origin then return end
	local distance_sqr = relative_chunk:LengthSqr()
	if distance_sqr > max_draw_distance_sqr then return end

	local direction = InfMap.unlocalize_vector(ent:InfMap_GetPos(), relative_chunk) - eye_pos
	local scale = math.min(1, max_distance / math.max(direction:Length(), 1))
	local center = eye_pos + direction * scale
	if not ent.RENDER_BOUNDS then
		local mins, maxs = ent:GetRenderBounds()
		ent.RENDER_BOUNDS = {mins, maxs}
	end

	if distance_sqr > point_bounds_distance_sqr then
		ent:SetRenderBoundsWS(center, center)
	else
		local mins, maxs = rotated_bounds(ent)
		ent:SetRenderBoundsWS(center + mins * scale, center + maxs * scale)
	end
end

hook.Add("RenderScene", "!infinite_update_visbounds", function(eye_pos, eye_angles)
	local max_distance = (InfMap.source_bounds[1] - InfMap.chunk_size) * 0.5
	local viewer_chunk = LocalPlayer().CHUNK_OFFSET
	if not viewer_chunk then return end
	for _, ent in ipairs(InfMap.all_ents) do
		update_bounds(ent, eye_pos, viewer_chunk, max_distance)
	end
end)

local debug_enabled = CreateClientConVar("infmap_debug", "0", true, false)
local source_bounds = InfMap.source_bounds
local black = Color(0, 0, 0, 0)
local red = Color(255, 0, 0, 255)
local blue = Color(0, 0, 255, 255)

local function draw_debug_bounds(viewer_chunk)
	local half = Vector(1, 1, 1) * InfMap.chunk_size
	local offset = viewer_chunk * InfMap.chunk_size * 2
	render.DrawWireframeSphere(Vector(), 10, 10, 10, red, true)
	render.DrawWireframeBox(Vector(), Angle(), -half, half, black, true)
	render.DrawWireframeBox(Vector(), Angle(), -half - offset, half - offset, black, true)
	render.DrawWireframeBox(Vector(), Angle(), -source_bounds - offset, source_bounds - offset, blue, true)
end

-- A remote player can be culled at their engine position. Draw them here
-- only if the engine skipped them this pass.
local drawn = {}
local function draw_remote_players(viewer_chunk)
	for _, ply in ipairs(player.GetAll()) do
		if ply == LocalPlayer() or not ply:Alive() or ply:GetNoDraw() then continue end
		if not ply.CHUNK_OFFSET or ply.CHUNK_OFFSET == viewer_chunk then continue end
		ply:RemoveEffects(EF_DIMLIGHT)
		if drawn[ply] or ply.ValidRenderOverride == nil or not ply.RenderOverride then continue end
		if (ply.CHUNK_OFFSET - viewer_chunk):LengthSqr() > max_draw_distance_sqr then continue end
		ply:RenderOverride()
	end
end

hook.Add("PreDrawOpaqueRenderables", "infinite_player_render", function()
	table.Empty(drawn)
end)

hook.Add("PostPlayerDraw", "infinite_player_render", function(ply)
	drawn[ply] = true
end)

hook.Add("PostDrawOpaqueRenderables", "infinite_player_render", function(depth, sky)
	if depth or sky then return end
	local viewer_chunk = LocalPlayer().CHUNK_OFFSET
	if not viewer_chunk then return end
	draw_remote_players(viewer_chunk)
	if debug_enabled:GetBool() then draw_debug_bounds(viewer_chunk) end
end)

local function restore_rendering(ent)
	-- nil means we never replaced the override. false means there was none.
	if ent.ValidRenderOverride ~= nil then
		ent.RenderOverride = ent.OldRenderOverride
	end
	ent.OldRenderOverride = nil
	ent.ValidRenderOverride = nil

	local bounds = ent.RENDER_BOUNDS
	if bounds and bounds[1] and bounds[2] then
		ent:SetRenderBounds(bounds[1], bounds[2])
	end
	ent.RENDER_BOUNDS = nil

	if ent.ORIGINAL_PHYSGUN_COLOR then
		ent:SetWeaponColor(ent.ORIGINAL_PHYSGUN_COLOR)
		ent.ORIGINAL_PHYSGUN_COLOR = nil
	end
end

local function box_override(ent, offset)
	local draw_box, set_material = render.DrawBox, render.SetMaterial
	local material
	return function(self)
		if not material then
			local name = ent:GetMaterials()[1] or ent:GetMaterial()
			if not name or #name == 0 then return end
			material = Material(name)
		end
		set_material(material)
		draw_box(self:InfMap_GetPos() + offset, self:GetAngles(), self:OBBMins(), self:OBBMaxs())
	end
end

local function model_override(offset, is_player, has_override)
	local start_3d, end_3d, eye_pos = cam.Start3D, cam.End3D, EyePos
	return function(self)
		if is_player then drawn[self] = true end
		start_3d(eye_pos() - offset)
		if has_override then
			self:OldRenderOverride()
		else
			self:DrawModel()
		end
		end_3d()
	end
end

local function set_remote_rendering(ent, relative_chunk)
	queue_bounds(ent)
	if ent:IsPlayer() then
		-- Hide the physgun glow and beam across chunks.
		ent.ORIGINAL_PHYSGUN_COLOR = ent.ORIGINAL_PHYSGUN_COLOR or ent:GetWeaponColor()
		ent:SetWeaponColor(Vector(-math.huge, -math.huge, -math.huge))
	end

	local offset = Vector(1, 1, 1) * (relative_chunk * InfMap.chunk_size * 2)
	if ent.ValidRenderOverride == nil then
		ent.OldRenderOverride = ent.RenderOverride
		ent.ValidRenderOverride = ent.RenderOverride and true or false
	end

	local distance_sqr = relative_chunk:LengthSqr()
	local is_player = ent:IsPlayer()
	if distance_sqr > max_draw_distance_sqr then
		ent.RenderOverride = skip_draw
	elseif distance_sqr > box_draw_distance_sqr and not is_player then
		if ent:BoundingRadius() < 10 or ent:IsWeapon() then
			ent.RenderOverride = skip_draw
		else
			ent.RenderOverride = box_override(ent, offset)
		end
	else
		ent.RenderOverride = model_override(offset, is_player, ent.ValidRenderOverride)
	end
end

-- A viewer chunk change invalidates every relative offset.
local function refresh_view(viewer)
	for _, ent in ipairs(ents.GetAll()) do
		local mins, maxs = ent:GetModelRenderBounds()
		if not mins or not maxs then continue end
		if ent == viewer or InfMap.filter_entities(ent) then continue end
		if ent.CHUNK_OFFSET then InfMap.prop_update_chunk(ent, ent.CHUNK_OFFSET) end
	end
end

function InfMap.prop_update_chunk(ent, chunk)
	local previous = ent.CHUNK_OFFSET
	if not InfMap.set_chunk_collision(ent, chunk) then return end

	local ok, err = pcall(hook.Run, "PropUpdateChunk", ent, chunk, previous)
	if not ok then ErrorNoHalt(err) end

	if ent == LocalPlayer() then
		refresh_view(ent)
		return
	end

	for _, child in ipairs(ent:GetChildren()) do
		if child:EntIndex() == -1 then InfMap.prop_update_chunk(child, chunk) end
	end

	-- Entity offsets may arrive before the local player's initial snapshot.
	local viewer = LocalPlayer()
	if not IsValid(viewer) or not viewer.CHUNK_OFFSET or InfMap.filter_entities(ent) then return end
	local relative_chunk = chunk - viewer.CHUNK_OFFSET
	if relative_chunk == Vector() then
		restore_rendering(ent)
	else
		set_remote_rendering(ent, relative_chunk)
	end
end
