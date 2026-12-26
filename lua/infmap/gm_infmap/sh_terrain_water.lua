local gravityConVar = GetConVar("sv_gravity")

InfMap.water_height = -5000
InfMap.water_material = "infmap/water_warp"

local function inWater(pos)
	return pos[3] < InfMap.water_height
end

-- GetPos is camera-relative on clients. Prediction and the server need the same height.
local function playerInWater(ply)
	return ply.CHUNK_OFFSET and inWater(InfMap.unlocalize_vector(ply:InfMap_GetPos(), ply.CHUNK_OFFSET))
end

local wasUnderwater = false
hook.Add("RenderScreenspaceEffects", "infmap_water_pp", function()
	local ply = LocalPlayer()
	if not IsValid(ply) or not ply.CHUNK_OFFSET then return end
	local underwater = inWater(InfMap.unlocalize_vector(EyePos(), ply.CHUNK_OFFSET))
	if underwater then
		DrawMaterialOverlay(InfMap.water_material, 0.1)
		DrawMaterialOverlay("effects/water_warp01", 0.1)
	end

	if underwater == wasUnderwater then return end
	wasUnderwater = underwater
	LocalPlayer():EmitSound("Physics.WaterSplash")
	LocalPlayer():SetDSP(underwater and 14 or 0, true)
end)

-- Swimming movement adapted from Kodya's GWater. Apply half of the gravity correction
-- in each movement hook so prediction and the server integrate it in the same order.
local function compensateGravity(ply, velocity)
	local multiplier = ply:GetGravity() == 0 and 1 or ply:GetGravity()
	local gravity = multiplier * gravityConVar:GetFloat() * 0.5
	velocity.z = velocity.z + FrameTime() * gravity
end

local function swimAcceleration(ply, move)
	local angles = move:GetMoveAngles()
	local input = angles:Forward() * move:GetForwardSpeed()
		+ angles:Right() * move:GetSideSpeed()
		+ angles:Up() * move:GetUpSpeed()
	local direction = input:GetNormalized()
	local speed = math.min(input:Length(), ply:GetMaxSpeed())
	local acceleration = direction * speed * 2
	if bit.band(move:GetButtons(), IN_JUMP) ~= 0 then
		acceleration.z = acceleration.z + ply:GetMaxSpeed()
	end
	return acceleration
end

hook.Add("CalcMainActivity", "infmap_water_swimming", function(ply)
	if not playerInWater(ply) or ply:IsOnGround() or ply:InVehicle() then return end
	return ACT_MP_SWIM, -1
end)

hook.Add("Move", "infmap_water_swimming", function(ply, move)
	if not playerInWater(ply) then return end
	local velocity = move:GetVelocity()
	velocity = velocity + swimAcceleration(ply, move) * FrameTime()
	velocity = velocity * (1 - FrameTime() * 2)
	compensateGravity(ply, velocity)
	move:SetVelocity(velocity * 0.99)
end)

hook.Add("FinishMove", "infmap_water_swimming", function(ply, move)
	if not playerInWater(ply) then return end
	local velocity = move:GetVelocity()
	compensateGravity(ply, velocity)
	move:SetVelocity(velocity)
end)

if CLIENT then
	local function waterMatrix(scale)
		local matrix = Matrix()
		matrix:SetScale(Vector(scale, scale, 1))
		return matrix
	end

	local nearWater = waterMatrix(100000)
	local farWater = waterMatrix(1000000)

	local function corner(x, y)
		return {pos = Vector(x, y, 0), u = x > 0 and 1000 or 0, v = y < 0 and 1000 or 0}
	end

	-- Both windings keep the near plane visible from below.
	local waterMesh = Mesh()
	waterMesh:BuildFromTriangles({
		corner(-1, -1), corner(1, 1), corner(1, -1),
		corner(-1, -1), corner(-1, 1), corner(1, 1),
		corner(-1, -1), corner(1, -1), corner(1, 1),
		corner(-1, -1), corner(1, 1), corner(-1, 1),
	})

	local function drawWater(matrix)
		cam.PushModelMatrix(matrix)
		waterMesh:Draw()
		cam.PopModelMatrix()
	end

	local water = Material(InfMap.water_material)
	hook.Add("PreDrawTranslucentRenderables", "infmap_water_draw", function(_, sky)
		local ply = LocalPlayer()
		if sky or not IsValid(ply) or not ply.CHUNK_OFFSET then return end
		local verticalChunk = Vector(0, 0, ply.CHUNK_OFFSET[3])
		if verticalChunk[3] > InfMap.render_max_height then return end

		local depthBias = math.max(verticalChunk[3] - 20, 0) * 900
		local surface = Vector(0, 0, InfMap.water_height - depthBias)
		nearWater:SetTranslation(InfMap.unlocalize_vector(surface, -verticalChunk))
		farWater:SetTranslation(InfMap.unlocalize_vector(surface * 1.1, -verticalChunk))
		render.SetMaterial(water)
		drawWater(nearWater)
		if InfMap.unlocalize_vector(EyePos(), ply.CHUNK_OFFSET)[3] < surface[3] then return end
		drawWater(farWater)
	end)
	return
end

hook.Add("PlayerFootstep", "infmap_water_footsteps", function(ply, pos, foot, sound, volume, rf)
	if not playerInWater(ply) then return end
	local step = foot == 0 and "Water.StepLeft" or "Water.StepRight"
	ply:EmitSound(step, nil, nil, volume, CHAN_BODY)
	return true
end)

hook.Add("GetFallDamage", "infmap_water_falldmg", function(ply, speed)
	-- The player's origin can still be above the surface at impact.
	local trace = util.TraceHull({
		start = ply:GetPos(),
		endpos = ply:GetPos() + ply:GetVelocity(),
		maxs = ply:OBBMaxs(),
		mins = ply:OBBMins(),
		filter = ply
	})
	if trace and trace.Hit and inWater(trace.HitPos) then return 0 end
end)

if not SERVER then return end

local IsValid = IsValid
local buoyantMaterials = {
	floating_metal_barrel = true,
	wood = true,
	wood_crate = true,
	wood_furniture = true,
	rubbertire = true,
	wood_solid = true,
	plastic = true,
	watermelon = true,
	default = true,
	cardboard = true,
	paper = true,
	popcan = true,
	plastic_barrel = true,
}

local corners = {}
local function sampleCorners(prop, airboat)
	local mins, maxs = prop:OBBMins(), prop:OBBMaxs()
	if airboat then
		mins = mins * 0.5
		maxs = maxs * 0.5
		mins[3], maxs[3] = 0, 0
	end

	-- Damping is applied after each submerged corner, so preserve this order.
	corners[1] = Vector(mins[1], mins[2], mins[3])
	corners[2] = Vector(mins[1], mins[2], maxs[3])
	corners[3] = Vector(mins[1], maxs[2], mins[3])
	corners[4] = Vector(maxs[1], mins[2], mins[3])
	corners[5] = Vector(mins[1], maxs[2], maxs[3])
	corners[6] = Vector(maxs[1], maxs[2], mins[3])
	corners[7] = Vector(maxs[1], mins[2], maxs[3])
	corners[8] = Vector(maxs[1], maxs[2], maxs[3])
end

local function atRest(phys)
	return phys:GetVelocity():LengthSqr() < 1 and phys:GetAngleVelocity():LengthSqr() < 1
end

local function applyBuoyancy(prop, phys, waterHeight, airboat)
	sampleCorners(prop, airboat)
	local submerged = false
	local canSleep = atRest(phys) and not prop:IsPlayerHolding()
	local lift = airboat and 0.75 or 0.2
	local limit = airboat and 2 or 3
	local drag = airboat and -0.001 or -0.003

	for _, corner in ipairs(corners) do
		local point = prop:LocalToWorld(corner)
		if inWater(point) then
			local force = phys:GetMass() * math.min((waterHeight - point[3]) * lift, limit)
			phys:ApplyForceOffset(Vector(0, 0, force), point)
			phys:ApplyForceCenter(phys:GetMass() * phys:GetVelocity() * drag)
			phys:AddAngleVelocity(phys:GetAngleVelocity() * -0.01)
			submerged = true
		end
	end

	if submerged and canSleep and atRest(phys) then phys:Sleep() end
end

hook.Add("Think", "infmap_water_buoyancy", function()
	local waterHeight = InfMap.water_height
	for _, prop in ipairs(ents.FindByClass("prop_*")) do
		local phys = prop:GetPhysicsObject()
		if prop:IsOnFire() and inWater(prop:GetPos()) then prop:Extinguish() end
		if not IsValid(phys) or phys:IsAsleep() then continue end

		local airboat = prop:GetClass() == "prop_vehicle_airboat"
		if not buoyantMaterials[phys:GetMaterial()] and not airboat then continue end

		-- A long object can be partly submerged when its local Z extent is tiny.
		local worldMin = prop:WorldSpaceAABB()
		if worldMin[3] > waterHeight + 1 then continue end
		applyBuoyancy(prop, phys, waterHeight, airboat)
	end
end)
