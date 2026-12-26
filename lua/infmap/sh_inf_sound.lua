-- Cross-chunk audio by WFL. The server remembers looping samples for late
-- listeners. The client positions a proxy for each emitter in its own frame.
local function is_scrape(sample, name)
	if not sample or sample == "" then return false end
	local properties = sound.GetProperties(sample)
	if not properties then return false end
	local files = properties.sound
	if not istable(files) then files = {files} end
	for _, file in ipairs(files) do
		if type(file) == "string" and string.gsub(file, "%d+", "") == name then return true end
	end
	return false
end

local function can_track_loop(data)
	local ent = data.Entity
	if ent:IsVehicle() or string.find(string.lower(ent:GetClass()), "wheel", 1, true) then return false end
	local material = ent:GetBoneSurfaceProp(0)
	if not material or material == 0 then return false end
	local index = util.GetSurfaceIndex(material)
	if not index or index < 0 then return true end
	local surface = util.GetSurfaceData(index)
	if not surface then return true end
	local name = string.gsub(data.OriginalSoundName, "%d+", "")
	return not is_scrape(surface.scrapeRoughSound, name) and not is_scrape(surface.scrapeSmoothSound, name)
end

local function is_loop(data)
	-- Volume and pitch flags describe edits to a playing sound. Only the
	-- sample names tell us whether to track it as a loop.
	return string.find(string.lower(data.OriginalSoundName), "loop", 1, true) ~= nil
		or string.find(string.lower(data.SoundName or ""), "loop", 1, true) ~= nil
end

local function within_range(listener, emitter, range_sqr)
	if not IsValid(listener) or not IsValid(emitter) then return false end
	return listener:GetPos():DistToSqr(emitter:GetPos()) < InfMap.chunk_size * InfMap.chunk_size * range_sqr
end

if SERVER then
	util.AddNetworkString("inf_ent_networksound")
	util.AddNetworkString("inf_ent_stopsound")
	util.AddNetworkString("inf_ent_soundready")

	-- player.GetAll() includes listeners before net.ReadEntity can resolve
	-- their emitter. Wait for their first snapshot and local chunk offset.
	local loading = {}
	hook.Add("PlayerInitialSpawn", "infmap_sound_join", function(ply)
		if not ply:IsBot() then loading[ply] = true end
	end)
	net.Receive("inf_ent_soundready", function(_, ply)
		loading[ply] = nil
	end)

	local EntityMT = FindMetaTable("Entity")
	local SoundMT = FindMetaTable("CSoundPatch")
	local loops = {}
	local patches = setmetatable({}, {__mode = "k"})

	local function send_start(ply, data, tracked)
		net.Start("inf_ent_networksound")
		net.WriteEntity(data.Entity)
		net.WriteString(data.OriginalSoundName)
		net.WriteString(data.SoundName or data.OriginalSoundName)
		net.WriteUInt(data.Channel, 8)
		net.WriteUInt(data.SoundLevel, 16)
		net.WriteUInt(data.Pitch, 8)
		net.WriteUInt(data.Flags or 0, 16)
		net.WriteUInt(data.DSP, 8)
		net.WriteFloat(data.Volume)
		-- Server-managed loops use a persistent proxy even when the client
		-- lacks physics surface data for the emitter.
		net.WriteBool(tracked)
		net.Send(ply)
	end

	local function send_stop(ply, ent, name)
		net.Start("inf_ent_stopsound")
		net.WriteEntity(ent)
		net.WriteString(name)
		-- A full update can temporarily invalidate the client entity.
		net.WriteUInt(ent:EntIndex(), 16)
		net.Send(ply)
	end

	local function stop_sound(ent, name)
		local sounds = loops[ent]
		local loop = sounds and sounds[name]
		if loop then
			-- Cancel pending starts even when no listener is nearby.
			sounds[name] = nil
			if not next(sounds) then loops[ent] = nil end
		end
		if not IsValid(ent) then return end
		-- Patches and one-shots may still be playing outside the start range.
		for _, ply in ipairs(player.GetAll()) do
			if not loading[ply] and IsValid(ply) and (not loop or loop.heard[ply]) then
				send_stop(ply, ent, name)
			end
		end
	end

	-- Store a complete start for listeners who have yet to hear the loop.
	local function update_loop(sounds, data, flags, change)
		local name = data.OriginalSoundName
		local loop = sounds and sounds[name]
		if change then
			if not loop then return end
			if bit.band(flags, SND_CHANGE_VOL) ~= 0 then loop.data.Volume = data.Volume end
			if bit.band(flags, SND_CHANGE_PITCH) ~= 0 then loop.data.Pitch = data.Pitch end
		elseif is_loop(data) and can_track_loop(data) then
			sounds = sounds or {}
			loops[data.Entity] = sounds
			loop = {data = data, heard = loop and loop.heard or {}}
			sounds[name] = loop
		end
		return loop
	end

	local function dispatch_sound(data)
		local ent, name = data.Entity, data.OriginalSoundName
		local flags = data.Flags or 0
		local sounds = loops[ent]
		if bit.band(flags, SND_STOP_LOOPING) ~= 0 then
			for key in pairs(sounds or {}) do stop_sound(ent, key) end
			return
		end
		if bit.band(flags, SND_STOP) ~= 0 then return stop_sound(ent, name) end

		local change = bit.band(flags, SND_CHANGE_VOL + SND_CHANGE_PITCH) ~= 0
		local loop = update_loop(sounds, data, flags, change)
		for _, ply in ipairs(player.GetAll()) do
			if loading[ply] or not within_range(ply, ent, 1) then continue end
			if loop and change and not loop.heard[ply] then
				send_start(ply, loop.data, true)
			else
				send_start(ply, data, loop ~= nil)
			end
			if loop then loop.heard[ply] = true end
		end
	end

	local function find_world_emitter(data)
		local nearest_sqr = 128 * 128
		for _, candidate in ipairs(ents.GetAll()) do
			local distance_sqr = candidate:InfMap_GetPos():DistToSqr(data.Pos)
			if distance_sqr < nearest_sqr and not InfMap.filter_entities(candidate) then
				nearest_sqr = distance_sqr
				data.Entity = candidate
			end
		end
	end

	hook.Add("EntityEmitSound", "infmap_sounddetour", function(data)
		if not data.Entity or not data.OriginalSoundName then return end
		if data.Entity:IsWorld() and data.Pos then find_world_emitter(data) end
		if not IsValid(data.Entity) then return end
		dispatch_sound(data)
		return false
	end)

	local function send_pending_starts(ent, sounds, players)
		for _, loop in pairs(sounds) do
			for _, ply in ipairs(players) do
				if not loading[ply] and not loop.heard[ply] and within_range(ply, ent, 1) then
					send_start(ply, loop.data, true)
					loop.heard[ply] = true
				end
			end
		end
	end

	hook.Add("Think", "infmap_soundstore", function()
		if not next(loops) then return end
		local players = player.GetAll()
		for ent, sounds in pairs(loops) do
			if not IsValid(ent) then
				loops[ent] = nil
			else
				send_pending_starts(ent, sounds, players)
			end
		end
	end)

	hook.Add("PlayerDisconnected", "infmap_sound_disconnect", function(ply)
		loading[ply] = nil
		for _, sounds in pairs(loops) do
			for _, loop in pairs(sounds) do loop.heard[ply] = nil end
		end
	end)

	hook.Add("EntityRemoved", "infmap_sound_remove", function(ent)
		loops[ent] = nil
		for patch, data in pairs(patches) do
			if data.ent == ent then patches[patch] = nil end
		end
	end)

	EntityMT.InfMap_StopSound = EntityMT.InfMap_StopSound or EntityMT.StopSound
	function EntityMT:StopSound(name)
		stop_sound(self, name)
	end

	InfMap.CreateSound = InfMap.CreateSound or CreateSound
	function CreateSound(ent, name, filter)
		local patch = InfMap.CreateSound(ent, name, filter)
		if not patch then return end
		patches[patch] = {ent = ent, name = name}
		patch:ChangeVolume(0, 0)
		return patch
	end

	SoundMT.InfMap_Stop = SoundMT.InfMap_Stop or SoundMT.Stop
	function SoundMT:Stop()
		local data = patches[self]
		if data then
			patches[self] = nil
			stop_sound(data.ent, data.name)
		end
		return self:InfMap_Stop()
	end
else
	local direct_sounds = {}
	local proxies = {}
	local restoring = {}

	hook.Add("InitPostEntity", "infmap_sound_join", function()
		hook.Add("Think", "infmap_sound_ready", function()
			if not IsValid(LocalPlayer()) or not LocalPlayer().CHUNK_OFFSET then return end
			hook.Remove("Think", "infmap_sound_ready")
			net.Start("inf_ent_soundready")
			net.SendToServer()
		end)
	end)

	-- Full updates drop and recreate networked entities. Retain the proxy
	-- briefly and rebind it without replaying the start message.
	local function discard_pending(index)
		local old = restoring[index]
		if old and IsValid(old.proxy) then old.proxy:Remove() end
		restoring[index] = nil
	end

	local function restore_source(ent)
		local index = ent:EntIndex()
		local old = restoring[index]
		if not old then return end
		if ent:GetClass() ~= old.class or ent:GetModel() ~= old.model then
			discard_pending(index)
			return
		end
		direct_sounds[ent], proxies[ent] = old.sounds, old.proxy
		restoring[index] = nil
	end

	local function get_proxy(ent)
		restore_source(ent)
		local proxy = proxies[ent]
		if IsValid(proxy) then return proxy end
		proxy = ents.CreateClientProp()
		if not IsValid(proxy) then return end
		proxy.Position = ent:GetPos()
		proxy:InfMap_SetPos(proxy.Position)
		proxy:Spawn()
		proxies[ent] = proxy
		return proxy
	end

	local function remove_source(ent, full_update)
		local proxy = proxies[ent]
		local sounds = direct_sounds[ent]
		direct_sounds[ent], proxies[ent] = nil, nil
		if full_update and (sounds or IsValid(proxy)) and ent:EntIndex() > 0 then
			local index = ent:EntIndex()
			discard_pending(index)
			restoring[index] = {
				class = ent:GetClass(), model = ent:GetModel(),
				proxy = proxy, sounds = sounds, until_time = RealTime() + 2
			}
			return
		end
		if IsValid(proxy) then proxy:Remove() end
	end
	hook.Add("EntityRemoved", "infmap_sound_remove", remove_source)

	local function is_player_sound(data)
		local footsteps = string.find(string.lower(data.OriginalSoundName), "footsteps")
		local weapon = string.find(string.lower(data.SoundName), "weapon")
		return footsteps or weapon
			or data.OriginalSoundName == "Airboat.FireGunRevDown"
			or data.OriginalSoundName == "Weapon_Crowbar.Melee_Hit"
	end

	-- These samples may use the local player when the source is missing.
	local local_sounds = {
		["Weapon_Crossbow.BoltElectrify"] = true,
		["Weapon_PhysCannon.TooHeavy"] = true,
		["weapons/physcannon/hold_loop.wav"] = true,
		["Weapon_PhysCannon.Pickup"] = true,
		["Weapon_PhysCannon.Drop"] = true,
		["Weapon_PhysCannon.OpenClaws"] = true,
		["Weapon_PhysCannon.CloseClaws"] = true,
		["Player.FallDamage"] = true,
		["Player.Death"] = true,
		["Grenade.Blip"] = true,
		["HL2Player.FlashlightOn"] = true,
		["HL2Player.FlashlightOff"] = true
	}

	local function read_start()
		local data = {}
		data.Entity = net.ReadEntity()
		data.OriginalSoundName = net.ReadString()
		data.SoundName = net.ReadString()
		data.Channel = net.ReadUInt(8)
		data.SoundLevel = net.ReadUInt(16)
		data.Pitch = net.ReadUInt(8)
		data.Flags = net.ReadUInt(16)
		data.DSP = net.ReadUInt(8)
		data.Volume = net.ReadFloat()
		local tracked = net.ReadBool()
		return data, tracked
	end

	local function playback_entity(data, tracked)
		local ent, name = data.Entity, data.OriginalSoundName
		if not IsValid(ent) and local_sounds[name] then
			ent = LocalPlayer()
			data.Entity = ent
		end
		if not IsValid(ent) then return end

		-- Let physics-driven loops follow their source directly.
		if not tracked and is_loop(data) and not can_track_loop(data) and ent:GetParent() ~= LocalPlayer() then
			direct_sounds[ent] = direct_sounds[ent] or {}
			direct_sounds[ent][name] = true
			return ent
		end

		-- Suppress duplicate sounds already played by the local client.
		if not game.SinglePlayer() and ent == LocalPlayer() and is_player_sound(data) and not local_sounds[name] then
			return
		end
		return get_proxy(ent)
	end

	net.Receive("inf_ent_networksound", function()
		local data, tracked = read_start()
		local emitter = playback_entity(data, tracked)
		if not emitter then return end
		emitter:EmitSound(data.OriginalSoundName, data.SoundLevel, data.Pitch, data.Volume, data.Channel, data.Flags, data.DSP)
	end)

	local function stop_pending(index, name)
		local old = restoring[index]
		if not old then return end
		if old.sounds then old.sounds[name] = nil end
		if IsValid(old.proxy) then old.proxy:StopSound(name) end
	end

	net.Receive("inf_ent_stopsound", function()
		local ent = net.ReadEntity()
		local name = net.ReadString()
		local index = net.ReadUInt(16)
		if not IsValid(ent) then
			stop_pending(index, name)
			return
		end
		restore_source(ent)
		local sounds = direct_sounds[ent]
		if sounds then
			sounds[name] = nil
			if not next(sounds) then direct_sounds[ent] = nil end
		end
		if IsValid(ent) then ent:StopSound(name) end
		if IsValid(proxies[ent]) then proxies[ent]:StopSound(name) end
	end)

	local function restore_pending_sources()
		for index, old in pairs(restoring) do
			local ent = Entity(index)
			if RealTime() >= old.until_time then
				discard_pending(index)
			elseif IsValid(ent) and ent.CHUNK_OFFSET then
				restore_source(ent)
			end
		end
	end

	local function update_direct_sounds()
		for ent, sounds in pairs(direct_sounds) do
			if not IsValid(ent) then
				remove_source(ent)
			elseif not within_range(LocalPlayer(), ent, 1) then
				for name in pairs(sounds) do ent:StopSound(name) end
				direct_sounds[ent] = nil
			end
		end
	end

	local function update_proxy(ent, proxy)
		if not IsValid(proxy) or not IsValid(ent) then
			remove_source(ent)
			return
		end
		if not (within_range(LocalPlayer(), proxy, 4) or within_range(LocalPlayer(), ent, 4)) then return end
		if proxy.Position == ent:GetPos() then return end

		local pos = ent:GetPos()
		for axis = 1, 3 do
			pos[axis] = math.Clamp(pos[axis], -100000, 100000)
		end
		proxy:InfMap_SetPos(pos)
		proxy.Position = pos
	end

	hook.Add("Think", "infmap_soundmanager", function()
		restore_pending_sources()
		update_direct_sounds()
		for ent, proxy in pairs(proxies) do
			update_proxy(ent, proxy)
		end
	end)

	InfMap.CreateSound = InfMap.CreateSound or CreateSound
	function CreateSound(ent, soundname, filter)
		local proxy = get_proxy(ent)
		return InfMap.CreateSound(proxy or ent, soundname, filter)
	end
end
