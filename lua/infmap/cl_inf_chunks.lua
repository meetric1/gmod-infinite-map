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
local listed, ragdolls = {}, {}
local function queue_bounds(ent)
	if listed[ent] or ragdolls[ent] then return end
	listed[ent] = true
	InfMap.all_ents[#InfMap.all_ents + 1] = ent
end

local function has_visible_override(ent)
	local override = ent.RenderOverride
	return override and override ~= skip_draw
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

local zero_angle = Angle and Angle()
local projections = setmetatable({}, {__mode = "k"})
local last_eye, last_distance, view_id = nil, nil, 0

local function snapshot(previous, value)
	if not previous or not previous.Set then return Vector(value) end
	previous:Set(value)
	return previous
end

-- Keep storage across view changes, but only reuse results for the same view.
local function stationary_view(eye_pos, max_distance)
	if last_eye ~= eye_pos or last_distance ~= max_distance then
		last_eye, last_distance = snapshot(last_eye, eye_pos), max_distance
		view_id = view_id + 1
		return
	end
	return view_id
end

-- A moving prop only needs its position snapshot until it stops.
local function stationary_projection(ent, position)
	local entry = projections[ent]
	if not entry then
		projections[ent] = {position = Vector(position)}
	elseif entry.position ~= position then
		entry.position = snapshot(entry.position, position)
		entry.view = nil
	else
		return entry
	end
end

-- Source culls boxes outside its map. Project each remote box toward the
-- camera, preserving its angular size while keeping it inside the map.
local function update_bounds(ent, eye_pos, viewer_chunk, max_distance, view)
	if not IsValid(ent) or not has_visible_override(ent) then return end
	local chunk = ent.CHUNK_OFFSET
	if not chunk then return end
	local relative_chunk = chunk - viewer_chunk
	if relative_chunk == vector_origin then return end
	local distance_sqr = relative_chunk:LengthSqr()
	if distance_sqr > max_draw_distance_sqr then return end

	local position = InfMap.unlocalize_vector(ent:InfMap_GetPos(), relative_chunk)
	local bounds = ent.RENDER_BOUNDS
	if not bounds then
		local mins, maxs = ent:GetRenderBounds()
		bounds = {mins, maxs}
		ent.RENDER_BOUNDS = bounds
	end

	local point = distance_sqr > point_bounds_distance_sqr
	local mins, maxs = bounds[1], bounds[2]
	local entry
	if not point then
		if ent:GetAngles() ~= zero_angle then
			-- GetRotatedAABB can return zero vectors for an unrotated entity.
			mins, maxs = ent:GetRotatedAABB(mins, maxs)
		elseif view then
			entry = stationary_projection(ent, position)
			if entry and entry.view == view and entry.mins == mins and entry.maxs == maxs then
				-- Addons may retain or mutate the arguments of SetRenderBoundsWS.
				ent:SetRenderBoundsWS(Vector(entry.lo), Vector(entry.hi))
				return
			end
		end
	end

	local direction = position - eye_pos
	local scale = math.min(1, max_distance / math.max(direction:Length(), 1))
	local center = eye_pos + direction * scale
	if point then
		ent:SetRenderBoundsWS(center, center)
		return
	end

	local lo, hi = center + mins * scale, center + maxs * scale
	if entry then
		entry.view = view
		entry.mins, entry.maxs = snapshot(entry.mins, mins), snapshot(entry.maxs, maxs)
		entry.lo, entry.hi = snapshot(entry.lo, lo), snapshot(entry.hi, hi)
	end
	ent:SetRenderBoundsWS(lo, hi)
end

hook.Add("RenderScene", "!infinite_update_visbounds", function(eye_pos, eye_angles)
	local max_distance = (InfMap.source_bounds[1] - InfMap.chunk_size) * 0.5
	local viewer_chunk = LocalPlayer().CHUNK_OFFSET
	if not viewer_chunk then return end
	local view = stationary_view(eye_pos, max_distance)
	for _, ent in ipairs(InfMap.all_ents) do
		update_bounds(ent, eye_pos, viewer_chunk, max_distance, view)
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

-- Source can cull players and ragdolls at their engine positions. Only
-- draw them here if the engine skipped them this pass.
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

-- A ragdoll derives its render bounds from the current pose and ignores
-- SetRenderBoundsWS. Leave those bounds alone and use its translated view.
local function draw_remote_ragdolls(viewer_chunk)
	for ent, override in pairs(ragdolls) do
		if not IsValid(ent) or ent.RenderOverride ~= override then
			ragdolls[ent] = nil
			continue
		end
		if drawn[ent] or ent:GetNoDraw() or ent:IsDormant() then continue end
		if not ent.CHUNK_OFFSET or ent.CHUNK_OFFSET == viewer_chunk then continue end
		if (ent:WorldSpaceCenter() - EyePos()):Dot(EyeAngles():Forward()) < -ent:BoundingRadius() then continue end

		-- Outside an engine draw, DrawModel dispatches RenderOverride again.
		-- Suppress that recursion only while running our own fallback.
		ent.RenderOverride = nil
		local ok, err = pcall(override, ent)
		if IsValid(ent) and ragdolls[ent] == override and not ent.RenderOverride then
			ent.RenderOverride = override
		end
		if not ok then ErrorNoHalt(err) end
	end
end

hook.Add("PreDrawOpaqueRenderables", "infinite_player_render", function()
	table.Empty(drawn)
end)

hook.Add("PostPlayerDraw", "infinite_player_render", function(ply)
	drawn[ply] = true
end)

hook.Add("PostDrawOpaqueRenderables", "infinite_player_render", function(depth, sky, sky3d)
	-- On maps with a 2D skybox, sky can also be true for the main pass.
	if depth or sky3d then return end
	local viewer_chunk = LocalPlayer().CHUNK_OFFSET
	if not viewer_chunk then return end
	draw_remote_players(viewer_chunk)
	draw_remote_ragdolls(viewer_chunk)
	if debug_enabled:GetBool() then draw_debug_bounds(viewer_chunk) end
end)

local function restore_rendering(ent)
	ragdolls[ent] = nil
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

local function box_override(ent, offset, track_draw)
	local draw_box, set_material = render.DrawBox, render.SetMaterial
	local material
	return function(self)
		if track_draw then drawn[self] = true end
		if not material then
			local name = ent:GetMaterials()[1] or ent:GetMaterial()
			if not name or #name == 0 then return end
			material = Material(name)
		end
		set_material(material)
		draw_box(self:InfMap_GetPos() + offset, self:GetAngles(), self:OBBMins(), self:OBBMaxs())
	end
end

local function model_override(offset, track_draw, has_override)
	local start_3d, end_3d, eye_pos = cam.Start3D, cam.End3D, EyePos
	if not track_draw and not has_override then
		return function(self)
			start_3d(eye_pos() - offset)
			self:DrawModel()
			end_3d()
		end
	end
	return function(self)
		if track_draw then drawn[self] = true end
		local draw = has_override and self.OldRenderOverride or self.DrawModel
		start_3d(eye_pos() - offset)
		local ok, err = pcall(draw, self)
		end_3d()
		if not ok then ErrorNoHalt(err) end
	end
end

local function set_remote_rendering(ent, relative_chunk)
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
	local class = ent:GetClass()
	local is_ragdoll = class == "prop_ragdoll" or class == "prop_ragdoll_attached"
	if distance_sqr > max_draw_distance_sqr then
		ent.RenderOverride = skip_draw
	elseif distance_sqr > box_draw_distance_sqr and not is_player then
		if ent:BoundingRadius() < 10 or ent:IsWeapon() then
			ent.RenderOverride = skip_draw
		else
			ent.RenderOverride = box_override(ent, offset, is_ragdoll)
		end
	else
		ent.RenderOverride = model_override(offset, is_player or is_ragdoll, ent.ValidRenderOverride)
	end

	if is_ragdoll then
		ragdolls[ent] = ent.RenderOverride ~= skip_draw and ent.RenderOverride or nil
	else
		queue_bounds(ent)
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
