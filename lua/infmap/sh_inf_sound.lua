// sound in source is what it is. This is an attempt to improve it.
// emitting from ent position does not work across chunks, so we must use client ents instead when needed.
// the logic is as follows:
// sounds are sorted into two types, looping and non-looping.
// non-looping sounds are played instantly if the player is in range - if not, discard.
// looping sounds are sorted into two types, valid and non-valid (scraping physics sounds)
// if valid, then looping sounds are stored by the server and distributed when needed.
// CSoundPatches are bound directly to client props as their behaviour is already controlled by their respective entities.

// Made with love by WFL
 
local function is_scrape(sample, name)
	if !sample or sample == "" then return false end
	local properties = sound.GetProperties(sample)
	if !properties then return false end
	local files = properties.sound
	if !istable(files) then files = {files} end
	for _, file in ipairs(files) do
		if type(file) == "string" and string.gsub(file, "%d+", "") == name then return true end
	end
	return false
end

local function IsValidLoop(data)
	local ent = data.Entity
	if ent:IsVehicle() or string.find(string.lower(ent:GetClass()), "wheel", 1, true) then return false end
	local material = ent:GetBoneSurfaceProp(0)
	if !material or material == 0 then return false end
	local index = util.GetSurfaceIndex(material)
	if !index or index < 0 then return true end
	local surface = util.GetSurfaceData(index)
	if !surface then return true end
	local name = string.gsub(data.OriginalSoundName, "%d+", "")
	return !is_scrape(surface.scrapeRoughSound, name) and !is_scrape(surface.scrapeSmoothSound, name)
end

local function IsLoop(data)
	// SND_CHANGE_VOL and SND_CHANGE_PITCH describe edits to a playing
	// sound. Neither bit declares that its underlying sample loops.
	return string.find(string.lower(data.OriginalSoundName), "loop", 1, true) != nil
		or string.find(string.lower(data.SoundName or ""), "loop", 1, true) != nil
end

local function CheckDistance(ent1, ent2, num)
	if !IsValid(ent1) or !IsValid(ent2) then return false end
	return ent1:GetPos():DistToSqr(ent2:GetPos()) < InfMap.chunk_size * InfMap.chunk_size * num
end

if SERVER then
	util.AddNetworkString("inf_ent_networksound")
	util.AddNetworkString("inf_ent_stopsound")
	util.AddNetworkString("inf_ent_soundready")

	// A player can enter player.GetAll() while net.ReadEntity still resolves
	// the emitter to NULL on their client. Keep loops pending until its first
	// entity snapshot and local chunk offset have arrived.
	local loading = {}
	hook.Add("PlayerInitialSpawn", "infmap_sound_join", function(ply)
		if !ply:IsBot() then loading[ply] = true end
	end)
	net.Receive("inf_ent_soundready", function(_, ply)
		loading[ply] = nil
	end)

	local EntityMT = FindMetaTable("Entity")
	local SoundMT = FindMetaTable("CSoundPatch")
	// A loop owns one start message and the listeners that already heard it.
	// Everyone else is pending, including late joins and reconnects.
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
		// The client may have no physics surface for the same emitter.
		// Keep managed loops on a persistent proxy in every realm.
		net.WriteBool(tracked)
		net.Send(ply)
	end

	local function stop_sound(ent, name)
		local sounds = loops[ent]
		local loop = sounds and sounds[name]
		if loop then
			// Cancel queued starts before checking the listener's distance.
			sounds[name] = nil
			if !next(sounds) then loops[ent] = nil end
		end
		if !IsValid(ent) then return end
		// One-shot sounds and patches may not have a loop record. They can
		// still be playing on a listener that has moved out of range.
		for _, ply in ipairs(player.GetAll()) do
			if !loading[ply] and IsValid(ply) and (!loop or loop.heard[ply]) then
				net.Start("inf_ent_stopsound")
				net.WriteEntity(ent)
				net.WriteString(name)
				// A client in a full update may temporarily have no entity.
				net.WriteUInt(ent:EntIndex(), 16)
				net.Send(ply)
			end
		end
	end

	local function SendToPlayers(data)
		local ent, name = data.Entity, data.OriginalSoundName
		local flags = data.Flags or 0
		local sounds = loops[ent]
		if bit.band(flags, SND_STOP_LOOPING) != 0 then
			for key in pairs(sounds or {}) do stop_sound(ent, key) end
			return
		end
		if bit.band(flags, SND_STOP) != 0 then return stop_sound(ent, name) end

		local loop = sounds and sounds[name]
		local change = bit.band(flags, SND_CHANGE_VOL + SND_CHANGE_PITCH) != 0
		if change then
			if loop then
				// A pending listener needs a start with the latest parameters.
				if bit.band(flags, SND_CHANGE_VOL) != 0 then loop.data.Volume = data.Volume end
				if bit.band(flags, SND_CHANGE_PITCH) != 0 then loop.data.Pitch = data.Pitch end
			end
		elseif IsLoop(data) and IsValidLoop(data) then
			sounds = sounds or {}
			loops[ent] = sounds
			loop = {data = data, heard = loop and loop.heard or {}}
			sounds[name] = loop
		end

		for _, ply in ipairs(player.GetAll()) do
			if !loading[ply] and CheckDistance(ply, ent, 1) then
				if loop and change and !loop.heard[ply] then
					send_start(ply, loop.data, true)
				else
					send_start(ply, data, loop != nil)
				end
				if loop then loop.heard[ply] = true end
			end
		end
	end

	hook.Add("EntityEmitSound", "infmap_sounddetour", function(data)
		if !data.Entity or !data.OriginalSoundName then return end
		if data.Entity:IsWorld() and data.Pos then
			local distance = 128 * 128
			for _, candidate in ipairs(ents.GetAll()) do
				local d = candidate:InfMap_GetPos():DistToSqr(data.Pos)
				if d < distance and !InfMap.filter_entities(candidate) then
					distance = d
					data.Entity = candidate
				end
			end
		end
		if !IsValid(data.Entity) then return end
		SendToPlayers(data)
		return false
	end)

	hook.Add("Think", "infmap_soundstore", function()
		if !next(loops) then return end
		local players = player.GetAll()
		for ent, sounds in pairs(loops) do
			if !IsValid(ent) then
				loops[ent] = nil
			else
				for _, loop in pairs(sounds) do
					for _, ply in ipairs(players) do
						if !loading[ply] and !loop.heard[ply] and CheckDistance(ply, ent, 1) then
							send_start(ply, loop.data, true)
							loop.heard[ply] = true
						end
					end
				end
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
		if !patch then return end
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

	local inf_sounds = {}
	local inf_csounds = {}
	local restoring = {}

	hook.Add("InitPostEntity", "infmap_sound_join", function()
		hook.Add("Think", "infmap_sound_ready", function()
			if !IsValid(LocalPlayer()) or !LocalPlayer().CHUNK_OFFSET then return end
			hook.Remove("Think", "infmap_sound_ready")
			net.Start("inf_ent_soundready")
			net.SendToServer()
		end)
	end)

	// Source drops and recreates networked entities during a full update.
	// Keep the client-only audio proxy alive during the gap, then rebind it
	// without emitting a second start. Never retain a missing source forever.
	local function discard_pending(index)
		local old = restoring[index]
		if old and IsValid(old.proxy) then old.proxy:Remove() end
		restoring[index] = nil
	end
	local function restore_source(ent)
		local index = ent:EntIndex()
		local old = restoring[index]
		if !old then return end
		if ent:GetClass() != old.class or ent:GetModel() != old.model then
			discard_pending(index)
			return
		end
		inf_sounds[ent], inf_csounds[ent] = old.sounds, old.proxy
		restoring[index] = nil
	end

	local function sound_object(ent)
		restore_source(ent)
		local proxy = inf_csounds[ent]
		if IsValid(proxy) then return proxy end
		proxy = ents.CreateClientProp()
		if !IsValid(proxy) then return end
		proxy.Position = ent:GetPos()
		proxy:InfMap_SetPos(proxy.Position)
		proxy:Spawn()
		inf_csounds[ent] = proxy
		return proxy
	end

	local function remove_source(ent, full_update)
		local proxy = inf_csounds[ent]
		local sounds = inf_sounds[ent]
		inf_sounds[ent], inf_csounds[ent] = nil, nil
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
								
	local function IsPlayerSound(data)
		local a,b = string.find(string.lower(data.OriginalSoundName),"footsteps")
		local c,d = string.find(string.lower(data.SoundName),"weapon")
		return (a and b) or (c and d) or data.OriginalSoundName == "Airboat.FireGunRevDown" or data.OriginalSoundName == "Weapon_Crowbar.Melee_Hit"
	end
    
    local valid_sounds = {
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

	//receive sounds from server, either plays on client ent or ent itself (for awkward looping sounds)
	net.Receive( "inf_ent_networksound", function()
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

		if !IsValid(data.Entity) and valid_sounds[data.OriginalSoundName] then data.Entity = LocalPlayer() end
		if IsValid(data.Entity) then
			if !tracked and IsLoop(data) and !IsValidLoop(data) and data.Entity:GetParent() ~= LocalPlayer() then
				inf_sounds[data.Entity] = inf_sounds[data.Entity] or {}
				inf_sounds[data.Entity][data.OriginalSoundName] = true
				data.Entity:EmitSound(data.OriginalSoundName,data.SoundLevel,data.Pitch,data.Volume,data.Channel,data.Flags,data.DSP) //play sound directly on entity
			else
				if game.SinglePlayer() or !(data.Entity == LocalPlayer() and IsPlayerSound(data)) or valid_sounds[data.OriginalSoundName] then //exception for players, sounds seem to duplicate for them
					local proxy = sound_object(data.Entity)
					if !proxy then return end
					proxy:EmitSound(data.OriginalSoundName,data.SoundLevel,data.Pitch,data.Volume,data.Channel,data.Flags,data.DSP)
				end
			end
		end
	end)

	//stop sound
	net.Receive( "inf_ent_stopsound", function()
		local data = {}
		data.Entity = net.ReadEntity()
		data.OriginalSoundName = net.ReadString()
		local index = net.ReadUInt(16)
		if !IsValid(data.Entity) then
			local old = restoring[index]
			if old then
				if old.sounds then old.sounds[data.OriginalSoundName] = nil end
				if IsValid(old.proxy) then old.proxy:StopSound(data.OriginalSoundName) end
			end
			return
		end
		restore_source(data.Entity)
		local sounds = inf_sounds[data.Entity]
		if sounds then
			sounds[data.OriginalSoundName] = nil
			if !next(sounds) then inf_sounds[data.Entity] = nil end
		end
		if IsValid(data.Entity) then data.Entity:StopSound(data.OriginalSoundName) end //stop sound on ent
		if IsValid(inf_csounds[data.Entity]) then inf_csounds[data.Entity]:StopSound(data.OriginalSoundName) end //stop sound on client ent
	end)

	//sound manager to stop/start sounds depending on distance
	hook.Add( "Think", "infmap_soundmanager", function()
		for index, old in pairs(restoring) do
			local ent = Entity(index)
			if RealTime() >= old.until_time then
				discard_pending(index)
			elseif IsValid(ent) and ent.CHUNK_OFFSET then
				restore_source(ent)
			end
		end
		for ent, sounds in pairs(inf_sounds) do
			if !IsValid(ent) then
				remove_source(ent)
			elseif !CheckDistance(LocalPlayer(), ent, 1) then
				for name in pairs(sounds) do ent:StopSound(name) end
				inf_sounds[ent] = nil
			end
		end
		for k, v in pairs(inf_csounds) do
			if !IsValid(v) or !IsValid(k) then
				remove_source(k)
				continue
			end
			if (CheckDistance(LocalPlayer(), v, 4) or CheckDistance(LocalPlayer(), k, 4)) and v.Position ~= k:GetPos() then //if within chunk_size and moving, update pos
				local pos = k:GetPos()
				pos[1] = math.Clamp(pos[1],-100000,100000) //clamp client prop pos to avoid out of bounds errors
				pos[2] = math.Clamp(pos[2],-100000,100000)
				pos[3] = math.Clamp(pos[3],-100000,100000)
				v:InfMap_SetPos( pos )
				v.Position = pos
			end
		end
	end)

	//csound clientside detour, sets csound to client prop for seamless chunk sounds
	InfMap.CreateSound = InfMap.CreateSound or CreateSound
	function CreateSound(ent, soundname, filter)
		local proxy = sound_object(ent)
		return InfMap.CreateSound(proxy or ent, soundname, filter)
	end

end
