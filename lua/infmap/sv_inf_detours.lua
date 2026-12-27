local EntityMT = FindMetaTable("Entity")
local VehicleMT = FindMetaTable("Vehicle")
local PhysObjMT = FindMetaTable("PhysObj")
local PlayerMT = FindMetaTable("Player")
local NextBotMT = FindMetaTable("NextBot")
local CLuaLocomotionMT = FindMetaTable("CLuaLocomotion")
local CTakeDamageInfoMT = FindMetaTable("CTakeDamageInfo")

-- Positions passed to Source must be in the receiving entity's chunk.
local function engine_position(pos, chunk)
	return -InfMap.unlocalize_vector(-pos, chunk)
end

local function update_chunk(ent, chunk)
	if chunk ~= ent.CHUNK_OFFSET then
		InfMap.prop_update_chunk(ent, chunk)
	end
end

local function set_entity_position(ent, pos)
	local local_pos, chunk = InfMap.localize_vector(pos)
	update_chunk(ent, chunk)
	return ent:InfMap_SetPos(local_pos)
end

-- Entities
EntityMT.InfMap_GetPos = EntityMT.InfMap_GetPos or EntityMT.GetPos
function EntityMT:GetPos()
	return InfMap.unlocalize_vector(self:InfMap_GetPos(), self.CHUNK_OFFSET)
end

EntityMT.InfMap_WorldSpaceCenter = EntityMT.InfMap_WorldSpaceCenter or EntityMT.WorldSpaceCenter
function EntityMT:WorldSpaceCenter()
	return InfMap.unlocalize_vector(self:InfMap_WorldSpaceCenter(), self.CHUNK_OFFSET)
end

EntityMT.InfMap_WorldSpaceAABB = EntityMT.InfMap_WorldSpaceAABB or EntityMT.WorldSpaceAABB
function EntityMT:WorldSpaceAABB()
	local mins, maxs = self:InfMap_WorldSpaceAABB()
	return InfMap.unlocalize_vector(mins, self.CHUNK_OFFSET), InfMap.unlocalize_vector(maxs, self.CHUNK_OFFSET)
end

EntityMT.InfMap_SetPos = EntityMT.InfMap_SetPos or EntityMT.SetPos
function EntityMT:SetPos(pos)
	return set_entity_position(self, pos)
end

EntityMT.InfMap_LocalToWorld = EntityMT.InfMap_LocalToWorld or EntityMT.LocalToWorld
function EntityMT:LocalToWorld(pos)
	return InfMap.unlocalize_vector(self:InfMap_LocalToWorld(pos), self.CHUNK_OFFSET)
end

EntityMT.InfMap_WorldToLocal = EntityMT.InfMap_WorldToLocal or EntityMT.WorldToLocal
function EntityMT:WorldToLocal(pos)
	return self:InfMap_WorldToLocal(engine_position(pos, self.CHUNK_OFFSET))
end

EntityMT.InfMap_EyePos = EntityMT.InfMap_EyePos or EntityMT.EyePos
function EntityMT:EyePos()
	return InfMap.unlocalize_vector(self:InfMap_EyePos(), self.CHUNK_OFFSET)
end

EntityMT.InfMap_NearestPoint = EntityMT.InfMap_NearestPoint or EntityMT.NearestPoint
function EntityMT:NearestPoint(pos)
	local offset = InfMap.unlocalize_vector(vector_origin, self.CHUNK_OFFSET)
	return self:InfMap_NearestPoint(pos - offset) + offset
end

EntityMT.InfMap_GetAttachment = EntityMT.InfMap_GetAttachment or EntityMT.GetAttachment
function EntityMT:GetAttachment(num)
	local data = self:InfMap_GetAttachment(num)
	if not data or not data.Pos then return data end
	data.Pos = InfMap.unlocalize_vector(data.Pos, self.CHUNK_OFFSET)
	return data
end

EntityMT.InfMap_GetBonePosition = EntityMT.InfMap_GetBonePosition or EntityMT.GetBonePosition
function EntityMT:GetBonePosition(index)
	local pos, ang = self:InfMap_GetBonePosition(index)
	if not pos then return pos, ang end
	return InfMap.unlocalize_vector(pos, self.CHUNK_OFFSET), ang
end

-- Remember constraint endpoints because SetEntity has no matching getter.
EntityMT.InfMap_SetEntity = EntityMT.InfMap_SetEntity or EntityMT.SetEntity
function EntityMT:SetEntity(key, ent)
	self.SET_ENTITIES = self.SET_ENTITIES or {}
	self.SET_ENTITIES[key] = ent
	self:InfMap_SetEntity(key, ent)
end

local constraint_keys = {"attachpoint", "springaxis", "slideaxis", "hingeaxis", "axis", "position2"}

local function localize_constraint_key(ent, key)
	local value = ent:GetKeyValues()[key]
	if not value then return end
	local pos = InfMap.unlocalize_vector(Vector(value), -ent.CHUNK_OFFSET)
	ent:SetKeyValue(key, tostring(pos))
end

local function has_constraint_points(ent)
	return ent:IsConstraint() or ent:GetClass() == "phys_spring" or ent:GetClass() == "keyframe_rope"
end

EntityMT.InfMap_Spawn = EntityMT.InfMap_Spawn or EntityMT.Spawn
function EntityMT:Spawn()
	if IsValid(self) and has_constraint_points(self) then
		for _, key in ipairs(constraint_keys) do
			localize_constraint_key(self, key)
		end
		if self.SET_ENTITIES and self.SET_ENTITIES.EndEntity == game.GetWorld() then
			localize_constraint_key(self, "EndOffset")
		end
		self:SetPos(self:InfMap_GetPos())
	end
	return self:InfMap_Spawn()
end

-- Physics objects
PhysObjMT.InfMap_GetPos = PhysObjMT.InfMap_GetPos or PhysObjMT.GetPos
function PhysObjMT:GetPos()
	return InfMap.unlocalize_vector(self:InfMap_GetPos(), self:GetEntity().CHUNK_OFFSET)
end

PhysObjMT.InfMap_SetPos = PhysObjMT.InfMap_SetPos or PhysObjMT.SetPos
function PhysObjMT:SetPos(pos, teleport)
	local local_pos, chunk = InfMap.localize_vector(pos)
	update_chunk(self:GetEntity(), chunk)
	return self:InfMap_SetPos(local_pos, teleport)
end

PhysObjMT.InfMap_ApplyForceOffset = PhysObjMT.InfMap_ApplyForceOffset or PhysObjMT.ApplyForceOffset
function PhysObjMT:ApplyForceOffset(impulse, pos)
	return self:InfMap_ApplyForceOffset(impulse, engine_position(pos, self:GetEntity().CHUNK_OFFSET))
end

PhysObjMT.InfMap_LocalToWorld = PhysObjMT.InfMap_LocalToWorld or PhysObjMT.LocalToWorld
function PhysObjMT:LocalToWorld(pos)
	return InfMap.unlocalize_vector(self:InfMap_LocalToWorld(pos), self:GetEntity().CHUNK_OFFSET)
end

PhysObjMT.InfMap_CalculateVelocityOffset = PhysObjMT.InfMap_CalculateVelocityOffset or PhysObjMT.CalculateVelocityOffset
function PhysObjMT:CalculateVelocityOffset(impulse, pos)
	return self:InfMap_CalculateVelocityOffset(impulse, engine_position(pos, self:GetEntity().CHUNK_OFFSET))
end

PhysObjMT.InfMap_WorldToLocal = PhysObjMT.InfMap_WorldToLocal or PhysObjMT.WorldToLocal
function PhysObjMT:WorldToLocal(pos)
	local offset = InfMap.unlocalize_vector(Vector(), self:GetEntity().CHUNK_OFFSET)
	return self:InfMap_WorldToLocal(pos - offset)
end

PhysObjMT.InfMap_GetVelocityAtPoint = PhysObjMT.InfMap_GetVelocityAtPoint or PhysObjMT.GetVelocityAtPoint
function PhysObjMT:GetVelocityAtPoint(pos)
	return self:InfMap_GetVelocityAtPoint(engine_position(pos, self:GetEntity().CHUNK_OFFSET))
end

PhysObjMT.InfMap_CalculateForceOffset = PhysObjMT.InfMap_CalculateForceOffset or PhysObjMT.CalculateForceOffset
function PhysObjMT:CalculateForceOffset(impulse, pos)
	local offset = InfMap.unlocalize_vector(vector_origin, self:GetEntity().CHUNK_OFFSET)
	return self:InfMap_CalculateForceOffset(impulse, pos - offset)
end

-- Changing terrain physics materials can desynchronize QPhysics and VPhysics.
PhysObjMT.InfMap_SetMaterial = PhysObjMT.InfMap_SetMaterial or PhysObjMT.SetMaterial
function PhysObjMT:SetMaterial(mat)
	local ent = self:GetEntity()
	if IsValid(ent) and not InfMap.disable_pickup[ent:GetClass()] then
		return self:InfMap_SetMaterial(mat)
	end
end

-- Vehicles inherit the other position methods from Entity.
VehicleMT.InfMap_SetPos = VehicleMT.InfMap_SetPos or VehicleMT.SetPos
function VehicleMT:SetPos(pos)
	return set_entity_position(self, pos)
end

CTakeDamageInfoMT.InfMap_GetDamagePosition = CTakeDamageInfoMT.InfMap_GetDamagePosition or CTakeDamageInfoMT.GetDamagePosition
function CTakeDamageInfoMT:GetDamagePosition()
	local inflictor = self:GetInflictor()
	if not IsValid(inflictor) then inflictor = game.GetWorld() end
	return InfMap.unlocalize_vector(self:InfMap_GetDamagePosition(), inflictor.CHUNK_OFFSET)
end

PlayerMT.InfMap_GetShootPos = PlayerMT.InfMap_GetShootPos or PlayerMT.GetShootPos
function PlayerMT:GetShootPos()
	return InfMap.unlocalize_vector(self:InfMap_GetShootPos(), self.CHUNK_OFFSET)
end

-- NextBots
NextBotMT.InfMap_GetRangeSquaredTo = NextBotMT.InfMap_GetRangeSquaredTo or NextBotMT.GetRangeSquaredTo
function NextBotMT:GetRangeSquaredTo(target)
	if isentity(target) then target = target:GetPos() end
	return self:GetPos():DistToSqr(target)
end

NextBotMT.InfMap_GetRangeTo = NextBotMT.InfMap_GetRangeTo or NextBotMT.GetRangeTo
function NextBotMT:GetRangeTo(target)
	return math.sqrt(self:GetRangeSquaredTo(target))
end

local function local_goal(bot, goal)
	local direction = (goal - bot:GetPos()):GetNormalized()
	local pos = InfMap.localize_vector(bot:GetPos() + direction)
	return pos
end

CLuaLocomotionMT.InfMap_Approach = CLuaLocomotionMT.InfMap_Approach or CLuaLocomotionMT.Approach
function CLuaLocomotionMT:Approach(goal, goalweight)
	local pos = local_goal(self:GetNextBot(), goal)
	return CLuaLocomotionMT.InfMap_Approach(self, pos, goalweight)
end

CLuaLocomotionMT.InfMap_FaceTowards = CLuaLocomotionMT.InfMap_FaceTowards or CLuaLocomotionMT.FaceTowards
function CLuaLocomotionMT:FaceTowards(goal)
	local pos = local_goal(self:GetNextBot(), goal)
	return CLuaLocomotionMT.InfMap_FaceTowards(self, pos)
end

function util.IsInWorld(pos)
	return true
end

-- Native blast damage expects an engine position.
InfMap.BlastDamage = InfMap.BlastDamage or util.BlastDamage
function util.BlastDamage(inflictor, attacker, damage_origin, ...)
	local local_pos = InfMap.localize_vector(damage_origin)
	return InfMap.BlastDamage(inflictor, attacker, local_pos, ...)
end

InfMap.ShouldSaveEntity = InfMap.ShouldSaveEntity or gmsave.ShouldSaveEntity
function gmsave.ShouldSaveEntity(ent, data)
	return InfMap.ShouldSaveEntity(ent, data) and not InfMap.disable_pickup[data.classname]
end

local function send_particle(ply, name, pos, ang, parent)
	local local_pos = InfMap.unlocalize_vector(pos, -ply.CHUNK_OFFSET)
	net.Start("infmap_particle", true)
	net.WriteString(name)
	-- Packed vectors cannot cover the full coordinate range.
	net.WriteFloat(local_pos[1])
	net.WriteFloat(local_pos[2])
	net.WriteFloat(local_pos[3])
	net.WriteAngle(ang)
	net.WriteEntity(parent)
	net.Send(ply)
end

InfMap.ParticleEffect = InfMap.ParticleEffect or ParticleEffect
function ParticleEffect(name, pos, ang, parent)
	-- Cache the particle before sending each viewer their local coordinates.
	InfMap.ParticleEffect(name, Vector(0, 0, -math.huge), ang, parent)
	timer.Simple(0, function()
		for _, ply in ipairs(player.GetAll()) do
			send_particle(ply, name, pos, ang, parent)
		end
	end)
end

-- Allow positions beyond the default Wiremod and Starfall limits.
hook.Add("Initialize", "infmap_wire_detour", function()
	if WireLib then
		function WireLib.clampPos(pos)
			return Vector(pos)
		end
	end

	if SF then
		function SF.clampPos(pos)
			return pos
		end
	end
end)

-- A freshly spawned weapon may have no chunk during its first tick.
local function can_pickup(ply, ent)
	local player_chunk, item_chunk = ply.CHUNK_OFFSET, ent.CHUNK_OFFSET
	if (player_chunk and item_chunk and player_chunk ~= item_chunk) or InfMap.disable_pickup[ent:GetClass()] then
		return false
	end
end

hook.Add("PlayerCanPickupWeapon", "infmap_entdetour", can_pickup)
hook.Add("PlayerCanPickupItem", "infmap_entdetour", can_pickup)
hook.Add("GravGunPickupAllowed", "infmap_entdetour", can_pickup)

-- Give a new prop one unit of clearance only when it touches the InfMap
-- surface the player aimed at. Trace results remain geometrically exact.
hook.Add("PlayerSpawnedProp", "infmap_spawn_clearance", function(ply, model, prop)
	if not IsValid(ply) or not IsValid(prop) then return end
	local start = ply:GetShootPos()
	local trace = util.TraceLine({
		start = start,
		endpos = start + ply:EyeAngles():Forward() * 2048,
		filter = {ply, prop, ply:GetVehicle()}
	})
	if not trace or not trace.InfMapCollider then return end
	if prop:NearestPoint(trace.HitPos):DistToSqr(trace.HitPos) <= 1 then
		prop:SetPos(prop:GetPos() + trace.HitNormal)
	end
end)

-- Sandbox puts the stock airboat's origin on the hit point. Its hull extends
-- several units below that point and can catch inside a terrain triangle.
local function clear_airboat(ply, boat, origin)
	if not IsValid(boat) or boat.PhysicsObjects or IsValid(boat:GetParent()) then return end
	if boat:GetPos() ~= origin or boat:IsPlayerHolding() then return end
	local phys = boat:GetPhysicsObject()
	if not IsValid(phys) or not phys:IsMotionEnabled() then return end

	local lift = Vector(0, 0, 5)
	local ground = util.TraceLine({
		start = origin + lift,
		endpos = origin - Vector(0, 0, 1),
		filter = {boat, ply}
	})
	if not ground or not ground.InfMapCollider or ground.StartSolid then return end
	if ground.HitNormal[3] > 0.5 and ground.HitPos:DistToSqr(origin) <= 1 then
		boat:SetPos(origin + lift)
	end
end

hook.Add("PlayerSpawnedVehicle", "infmap_airboat_clearance", function(ply, boat)
	if not IsValid(boat) or boat:GetClass() ~= "prop_vehicle_airboat" then return end
	if boat.VehicleName ~= "Airboat" or boat:GetModel() ~= "models/airboat.mdl" then return end
	local origin = boat:GetPos()
	if InfMap.water_height and origin[3] <= InfMap.water_height then return end
	-- The duplicator assigns PhysicsObjects after this hook returns.
	timer.Simple(0, function() clear_airboat(ply, boat, origin) end)
end)

hook.Add("PreRegisterSWEP", "infmap_toolgundetour", function(SWEP, class)
	if class ~= "gmod_tool" then return end
	SWEP.InfMap_DoShootEffect = SWEP.InfMap_DoShootEffect or SWEP.DoShootEffect
	function SWEP:DoShootEffect(hitpos, ...)
		local offset = InfMap.unlocalize_vector(Vector(), self:GetOwner().CHUNK_OFFSET)
		SWEP.InfMap_DoShootEffect(self, hitpos - offset, ...)
	end
end)

hook.Add("EntityTakeDamage", "infmap_explodedetour", function(ent, damage)
	if not (damage:IsExplosionDamage() or damage:IsDamageType(DMG_BURN)) then return end
	local source_chunk = damage:GetInflictor().CHUNK_OFFSET
	local target_chunk = ent.CHUNK_OFFSET
	if source_chunk and target_chunk and source_chunk ~= target_chunk then
		return true
	end
end)

hook.Add("EntityFireBullets", "infmap_bulletdetour", function(ent, bullet)
	local pos, chunk = InfMap.localize_vector(bullet.Src)
	if chunk ~= Vector() then
		bullet.Src = pos
		return true
	end
end)
