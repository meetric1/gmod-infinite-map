-- Run from the repository root with Lua 5.4 using lua tests/review_checks.lua
-- Checks for the repairs to meetric1/gmod-infinite-map at 8dac2c7.
-- This is an external test script. Do not install it as a GMod addon.
-- FAIL means an expected invariant was violated. ERROR means a test itself failed.
-- The GLua adapter below is specific to the formatting of this checkout.
local files = {
    "autorun/!!inf_init", "entities/gmod_wire_expression2/core/custom/cl_infmap",
    "entities/infmap_clone", "entities/infmap_obj_collider", "entities/infmap_planet",
    "entities/infmap_terrain_collider", "entities/infmap_terrain_render",
    "infmap/cl_inf_chunks", "infmap/cl_inf_detours", "infmap/cl_inf_view", "infmap/sh_inf_chunks",
    "infmap/sh_inf_functions", "infmap/sh_inf_networking", "infmap/sh_inf_obj",
    "infmap/sh_inf_queries", "infmap/sh_inf_sound", "infmap/sv_inf_chunks", "infmap/sv_inf_detours",
    "infmap/gm_infmap/cl_planets_visual", "infmap/gm_infmap/cl_terrain_visual",
    "infmap/gm_infmap/sh_collider_functions", "infmap/gm_infmap/sh_terrain_water",
    "infmap/gm_infmap/sv_planets_collision", "infmap/gm_infmap/sv_terrain_collision", "simplex"
}
local code = {}
local function normalize(path)
    local lines, loops = {}, {}
    for line in io.lines(path) do
        local indent = line:match("^%s*")
        line = line:gsub("/%*.-%*/", ""):gsub("//.*$", ""):gsub("%-%-.*$", "")
        line = line:gsub("!=", "~="):gsub('([^"])!([%w_(])', "%1not %2")
        if line:match("^%s*for%s+.-%sdo%s*$") or line:match("^%s*while%s+.-%sdo%s*$") then
            loops[#loops+1] = {indent=indent, label="next_"..(#lines+1)}
        end
        local loop = loops[#loops]
        if loop and line:find("%f[%w]continue%f[%W]") then
            loop.used = true
            line = line:gsub("%f[%w]continue%f[%W]", "goto "..loop.label)
        end
        if loop and indent == loop.indent and line:match("^%s*end%s*$") then
            if loop.used then line = "::"..loop.label..":: "..line end
            loops[#loops] = nil
        end
        lines[#lines+1] = line
    end
    return table.concat(lines, "\n")
end
for _, name in ipairs(files) do
    local path = "lua/"..name..".lua"
    code[name] = normalize(path)
    assert(load(code[name], "@"..path, "t", {}))
end
print(("Parsed %d adapted Lua files. The Wiremod E2 definition needs its own preprocessor."):format(#files))

local n, failed, errors = 0, 0, 0
local function check(name, fn)
    n = n+1
    local ok, pass, message = pcall(fn)
    if not ok then
        errors = errors+1
        print("ERROR", name, pass)
    elseif pass then
        print("PASS ", name, message or "")
    else
        failed = failed+1
        print("FAIL ", name, message or "")
    end
end
local function noop() end
local function yes() return true end
local function no() return false end
local V = {}
V.__index = V
local function vec(x,y,z)
    if type(x)=="table" then return vec(x[1],x[2],x[3]) end
    return setmetatable({x or 0,y or 0,z or 0},V)
end
function V.__eq(a,b) return a[1]==b[1] and a[2]==b[2] and a[3]==b[3] end
function V.__add(a,b) return vec(a[1]+b[1],a[2]+b[2],a[3]+b[3]) end
function V.__sub(a,b) return vec(a[1]-b[1],a[2]-b[2],a[3]-b[3]) end
function V.__unm(a) return vec(-a[1],-a[2],-a[3]) end
function V.__mul(a,b)
    if type(a)=="number" then a,b=b,a end
    if type(b)=="number" then return vec(a[1]*b,a[2]*b,a[3]*b) end
    return vec(a[1]*b[1],a[2]*b[2],a[3]*b[3])
end
function V:Dot(b) return self[1]*b[1]+self[2]*b[2]+self[3]*b[3] end
function V:LengthSqr() return self:Dot(self) end
function V:Length() return self:LengthSqr()^0.5 end
function V:DistToSqr(b) return (self-b):LengthSqr() end
function V:GetNormalized() return self:Length()>0 and self*(1/self:Length()) or vec() end
function V:Cross(b)
    return vec(self[2]*b[3]-self[3]*b[2],self[3]*b[1]-self[1]*b[3],self[1]*b[2]-self[2]*b[1])
end
local function split(s,sep)
    local t, start = {},1
    while true do
        local a,b = s:find(sep,start,true)
        t[#t+1] = s:sub(start,a and a-1 or #s)
        if not a then return t end
        start = b+1
    end
end
local function empty(t) for k in pairs(t) do t[k]=nil end end
local function extend(t,u) for _,v in ipairs(u) do table.insert(t,v) end end
local function removeByValue(t,v) for k,x in pairs(t) do if x==v then t[k]=nil return end end end
local function loadModule(env, name)
    return assert(load(assert(code[name]), "@"..name, "t", env))()
end
local function realm(server)
    local hooks, metas, world, events = {},{},{},{}
    local e = {
        SERVER=server, CLIENT=not server, hooks=hooks, metas=metas, world=world,
        SND_CHANGE_VOL=1, SND_CHANGE_PITCH=2, SND_STOP=4, SND_STOP_LOOPING=32,
        CreateConVar=function() return {GetBool=no} end, SetGlobalBool=noop, GetGlobalBool=no,
        ErrorNoHalt=error,
        InfMap={chunk_size=10000,source_bounds=vec(16384,16384,16384)}, ENT={},
        Vector=vec, vector_origin=vec(), AddCSLuaFile=noop, Material=noop, Color=noop,
        IsValid=function(v) return type(v)=="table" and not v.invalid end,
        IsEntity=function(v) return type(v)=="table" and v.GetClass~=nil end,
        istable=function(v) return type(v)=="table" end,
        FindMetaTable=function(n) metas[n]=metas[n] or {} return metas[n] end,
        events=events,
        hook={Run=noop, Add=function(evt,k,f) hooks[k]=f events[evt]=events[evt] or {} events[evt][k]=f end,
              Remove=function(evt,k) hooks[k]=nil if events[evt] then events[evt][k]=nil end end},
        game={GetWorld=function() return world end}, gmsave={}, net={Receive=noop,WriteBool=noop,ReadBool=no},
        util={AddNetworkString=noop}, ents={GetAll=function() return {} end}, timer={Create=noop}, player={GetAll=function() return {} end},
        table=setmetatable({Empty=empty,Add=extend,RemoveByValue=removeByValue},{__index=table}),
        string=setmetatable({Split=split},{__index=string}), bit={band=function(a,b) return a&b end},
        unpack=table.unpack, print=noop, GetConVar=noop, CreateClientConVar=noop,
        math=setmetatable({Clamp=function(x,l,h) return math.max(l,math.min(x,h)) end,
                          Round=function(x) return math.floor(x+0.5) end},{__index=math})
    }
    setmetatable(e,{__index=_G})
    e.include=function(name) return loadModule(e,(name:gsub("%.lua$",""))) end
    e.LocalPlayer=function() return e.ply end
    local ent = e.FindMetaTable("Entity")
    function ent:GetCustomCollisionCheck() return self.custom or false end
    function ent:CollisionRulesChanged() self.notified=(self.notified or 0)+1 end
    function ent:GetPos() return self.pos end
    function ent:SetPos(p) self.pos=p end
    function ent:GetClass() return self.class or "prop_physics" end
    function ent:LocalToWorld(x) return self.pos+x end
    function ent:WorldToLocal(x) return x-self.pos end
    function ent:NearestPoint(x) return vec(math.max(9985,math.min(9995,x[1]))) end
    function ent:GetBonePosition() return nil end
    function ent:EntIndex() return self.index or 1 end
    function ent:IsSolid() return self.solid~=false end
    ent.IsConstraint, ent.IsPlayer, ent.IsWeapon, ent.IsPlayerHolding, ent.IsVehicle, ent.IsWorld = no,no,no,no,no,no
    ent.SetModel, ent.SetMaterial, ent.Spawn, ent.SetNW2Vector = noop,noop,noop,noop
    function ent:SetCustomCollisionCheck(value) self.custom=value end
    ent.IsEFlagSet, ent.IsNPC = no,no
    function ent:IsMarkedForDeletion() return self.marked or false end
    ent.IsValid, ent.GetModel, ent.GetBoneSurfaceProp = yes,yes,yes
    ent.GetParent=function() return {invalid=true, IsValid=no} end
    ent.GetPhysicsObject=function() return {IsValid=no} end
    ent.GetChildren=function() return {} end
    ent.BoundingRadius=function() return 12 end
    ent.WorldSpaceAABB=function(self) return self.pos-vec(10,10,10),self.pos+vec(10,10,10) end
    e.entity=function(pos,offset)
        return setmetatable({pos=pos or vec(),CHUNK_OFFSET=offset or vec()},{__index=ent})
    end
    e.ply = e.entity()
    e.FindMetaTable("PhysObj").CalculateForceOffset=function(_,_,p) return p end
    e.util.TraceLine=function(t)
        if e.beforeInit then return nil end
        local hit=t.filter(e.target)
        return {Hit=hit, Entity=hit and e.target or nil, HitWorld=false, HitNonWorld=hit,
                HitPos=t.endpos, StartPos=t.start, HitNormal=vec(0,0,1)}
    end
    loadModule(e,"infmap/sh_inf_functions")
    loadModule(e,server and "infmap/sv_inf_detours" or "infmap/cl_inf_detours")
    loadModule(e,"infmap/sh_inf_queries")
    return e
end
-- The benchmark and opacity check exercise the actual client hooks. Only the
-- engine calls are stubbed. Running one scanline at a time preserves the yields.
local function generationClient()
    local e = realm(false)
    local function object(fields)
        return setmetatable(fields or {}, {__index=function() return noop end})
    end
    e.render, e.cam, e.surface, e.mesh = object(), object(), object(), object()
    e.Mesh = function() return object() end
    e.Matrix, e.Material, e.CreateMaterial = e.Mesh, noop, noop
    e.GetRenderTarget = function() return {GetName=noop} end
    e.CurTime, e.Angle = os.clock, vec
    e.coroutine = setmetatable({wait=noop}, {__index=coroutine})
    loadModule(e, "infmap/gm_infmap/sh_collider_functions")
    loadModule(e, "infmap/gm_infmap/cl_terrain_visual")
    loadModule(e, "entities/infmap_terrain_render")
    return e
end

if arg[1] == "--benchmark" then
    local e = generationClient()
    local noise, cloud = e.InfMap.simplex, e.hooks.infmap_clouds
    local sample2, sample3 = noise.Noise2D, noise.Noise3D
    local count2, count3, draws, heights, vertices = 0, 0, 0, 0, 0
    noise.Noise2D = function(...) count2=count2+1 return sample2(...) end
    noise.Noise3D = function(...) count3=count3+1 return sample3(...) end
    e.surface.DrawRect = function() draws=draws+1 end
    e.mesh.AdvanceVertex = function() vertices=vertices+1 end
    local function height(x, y)
        heights = heights + 1
        return e.InfMap.height_function(x, y)
    end

    local start = os.clock()
    for frame=1,515 do cloud(false, false) end
    local clouds = os.clock() - start

    start = os.clock()
    local tiles = {}
    for y=-2,2 do
        for x=-2,2 do
            local tile = setmetatable({
                CHUNK_OFFSET=vec(x,y), SetRenderBoundsWS=noop, SetNoDraw=noop
            }, {__index=e.ENT})
            tile:GenerateMesh(height, vec(x*20,y*20), 0)
            tiles[#tiles+1] = tile
        end
    end
    for frame=1,40 do
        for _, tile in ipairs(tiles) do tile:Think() end
    end
    local terrain = os.clock() - start
    print(("Clouds %.3fs, %d 2D samples, %d 3D samples, %d draws"):format(clouds, count2, count3, draws))
    print(("Terrain %.3fs, %d heights, %d vertices"):format(terrain, heights, vertices))
    print(("Combined %.3fs"):format(clouds + terrain))
    assert(count2 == 262144 and count3 == 2621440 and draws == 1267209, "Cloud workload changed")
    assert(heights == 93025 and vertices == 540000, "Terrain workload changed")
    for _, tile in ipairs(tiles) do assert(tile.RENDER_MESH, "Incomplete tile") end
    return
end

local s, c = realm(true), realm(false)
local map = s.InfMap
check("Ordinary coordinate round trips",function()
    for x=-120003,120003,7 do
        local p=vec(x,-x,x*3)
        if map.unlocalize_vector(map.localize_vector(p)) ~= p then return false,x end
    end
    return true
end)
check("Canonical chunk contains its lower boundary",function()
    local p=map.localize_vector(vec(10000))
    return map.in_chunk(p),"wrapped x="..p[1]
end)
check("Round trip just below a seam with simulated float32 vectors",function()
    local function f32(x) return (string.unpack("f",string.pack("f",x))) end
    local F={}
    local function v(x,y,z) return setmetatable({f32(x or 0),f32(y or 0),f32(z or 0)},F) end
    function F.__add(a,b) return v(a[1]+b[1],a[2]+b[2],a[3]+b[3]) end
    function F.__sub(a,b) return v(a[1]-b[1],a[2]-b[2],a[3]-b[3]) end
    function F.__mul(a,b) return v(a[1]*b,a[2]*b,a[3]*b) end
    local e=realm(true)
    e.Vector=v
    local input=v(9999.9990234375)
    local p,chunk=e.InfMap.localize_vector(input)
    local result=e.InfMap.unlocalize_vector(p,chunk)
    return result[1]==input[1],("input %.10f, local %g, chunk %g"):format(input[1],p[1],chunk[1])
end)
check("NearestPoint stays on the target box",function()
    local x=s.entity(vec(9990)):NearestPoint(vec(10001))[1]
    return x==9995,"expected 9995, got "..x
end)
check("CalculateForceOffset uses the body's chunk",function()
    local phys=setmetatable({GetEntity=function() return s.entity(vec(9990)) end},{__index=s.metas.PhysObj})
    local point=phys:CalculateForceOffset(vec(0,1),vec(10001))
    return point[1]==10001,"expected 10001, got "..point[1]
end)
check("Missing bone returns nil",function()
    local ok,p=pcall(function() return s.entity():GetBonePosition(99999) end)
    return ok and p==nil,tostring(p)
end)
check("Client local/world transforms are inverses",function()
    local ent=c.entity(vec(5),vec(1))
    local x=ent:WorldToLocal(ent:LocalToWorld(vec(3)))[1]
    return x==3,"expected 3, got "..x
end)
check("Client tolerates an entity offset before its own player offset",function()
    local e=realm(false)
    loadModule(e,"infmap/sh_inf_networking")
    loadModule(e,"infmap/cl_inf_chunks")
    e.ply.CHUNK_OFFSET=nil
    local ok,err=pcall(e.InfMap.prop_update_chunk,e.entity(),vec(1))
    return ok,err
end)
for _,e in ipairs({s,c}) do
    local label=e.SERVER and "Server " or "Client "
    local function trace(filter,white)
        return e.util.TraceLine({start=vec(),endpos=vec(100),filter=filter,whitelist=white})
    end
    e.target=e.entity()
    check(label.."trace excludes a class",function() return not trace({"prop_physics"}).Hit end)
    check(label.."trace includes a whitelisted prop",function() return trace({e.target},true).Hit end)
    check(label.."trace preserves nil before initialization",function()
        e.beforeInit=true
        local ok,t=pcall(trace)
        e.beforeInit=false
        return ok and t==nil,tostring(t)
    end)
    check(label.."trace identifies the original prop",function()
        local parent=e.entity()
        e.target.class="infmap_clone"
        e.target.REFERENCE_DATA={parent=parent}
        e.target.GetReferenceParent=function() return parent end
        local t=trace()
        return t.Entity==parent,t.Entity==e.world and "got world" or "other"
    end)
    check(label.."world hit flags are consistent",function()
        e.target.class="infmap_obj_collider"
        local t=trace()
        return t.HitWorld and not t.HitNonWorld,"HitWorld="..tostring(t.HitWorld)..", HitNonWorld="..tostring(t.HitNonWorld)
    end)
end
check("Detached prop is eligible to wrap",function()
    local a,b=s.entity(vec(9990)),s.entity(vec(10020))
    a.index,b.index=1,2
    local constraints={{Ent1=a,Ent2=b}}
    s.constraint={GetTable=function() return constraints end}
    assert(not map.constrained_status(b))
    constraints={}
    return map.constrained_status(b),"lower-index neighbor detached"
end)
do
    local e=realm(true)
    local props,seen,tick={},{},0
    for i=1,132 do props[i]=e.entity() end
    props[1].BoundingRadius=function() seen[#seen+1]=tick return 12 end
    e.ents.GetAll=function() return props end
    loadModule(e,"infmap/sv_inf_chunks")
    for i=1,150 do tick=i e.hooks.infinite_ccc() end
    local interval=seen[2] and seen[2]-seen[1] or "over 149"
    print("INFO ", "Clone scan",interval.." Think calls between checks for 132 eligible props")
end
check("Non-solid prop loses its collision clone",function()
    local e=realm(true)
    local p=e.entity(vec(9995))
    e.ents.GetAll=function() return {p} end
    e.ents.Create=function() return {SetReferenceData=noop,Spawn=noop,IsMarkedForDeletion=no} end
    e.SafeRemoveEntity=function(v) v.invalid=true end
    loadModule(e,"infmap/sv_inf_chunks")
    e.hooks.infinite_ccc()
    local _,clone=next(p.CHUNK_CLONES)
    assert(e.IsValid(clone))
    p.solid=false
    for _=1,300 do e.hooks.infinite_ccc() end
    return not e.IsValid(clone),"300 subsequent Think calls"
end)
check("Pulley traversal is symmetric",function()
    local a,b=s.entity(),s.entity()
    s.constraint={GetTable=function() return {{Type="Pulley",Ent1=a,Ent4=b}} end}
    local n1,n2=#map.get_all_constrained(a),#map.get_all_constrained(b)
    return n1==2 and n2==2,("from Ent1 %d, from Ent4 %d"):format(n1,n2)
end)
local function terrainFixture()
    local e=realm(true)
    local player=e.entity()
    player.CHUNK_OFFSET=nil
    e.ents.GetAll=function() return {player} end
    e.ents.Create=function(class) local ent=e.entity() ent.class=class return ent end
    e.timer.Simple=function(_,f) e.deferred=f end
    e.SafeRemoveEntity=function(v) if e.IsValid(v) then v.marked=true end end
    e.hook.Run=function(evt,...)
        for _,f in pairs(e.events[evt] or {}) do f(...) end
    end
    e.ErrorNoHalt=error
    loadModule(e,"infmap/sh_inf_networking")
    loadModule(e,"infmap/sv_inf_chunks")
    loadModule(e,"infmap/gm_infmap/sh_collider_functions")
    loadModule(e,"infmap/gm_infmap/sv_planets_collision")
    loadModule(e,"infmap/gm_infmap/sv_terrain_collision")
    e.InfMap.filter.infmap_terrain_collider=true
    return e,player
end
check("Collider on spawn after pre-spawn SetPos",function()
    local e,p=terrainFixture()
    p.solid=false
    e.hooks.infinite_propreset(p)
    p:SetPos(vec(20000))
    p:Spawn()
    p.solid=true
    e.deferred()
    return e.IsValid(e.InfMap.chunk_table[e.InfMap.ezcoord(vec(1))]),"now solid in chunk 1"
end)
check("Collider survives same-tick exit and reentry",function()
    local e,p=terrainFixture()
    p:SetPos(vec(20000))
    local key=e.InfMap.ezcoord(vec(1))
    local old=assert(e.InfMap.chunk_table[key])
    p:SetPos(vec(40000))
    p:SetPos(vec(20000))
    if old.marked then old.invalid=true end
    return e.IsValid(e.InfMap.chunk_table[key]),"chunk 1 to 2 to 1"
end)
loadModule(s,"infmap/gm_infmap/sh_collider_functions")
loadModule(s,"entities/infmap_planet")
check("Small planet has collision triangles",function()
    local count
    local planet={PhysicsDestroy=noop,PhysicsFromMesh=function(_,vertices) count=#vertices end}
    s.ENT.BuildCollision(planet,map.planet_height_function,vec(-724,208,288),1125)
    return count>0,("radius 1125, got %d vertices"):format(count)
end)
check("Last defined planet type is selectable",function()
    local limit
    s.util.SharedRandom=function(key,lo,hi) if key:match("^Type") then limit=hi end return hi end
    local _,_,kind=map.planet_info(1,1)
    return kind==#map.planet_data,("maximum %d out of %d"):format(limit,#map.planet_data)
end)
check("Fractal noise scales input coordinates",function()
    local x,y
    map.simplex.FractalSum(function(a,b) x,y=a,b return 0 end,1,10,20)
    return x==20 and y==40,("expected (20,40), got (%g,%g)"):format(x,y)
end)
loadModule(c,"entities/infmap_terrain_render")
check("Terrain bounds are ordered and leave size unchanged",function()
    local size=vec(100,100)
    local obj={CHUNK_MIN=-100,CHUNK_MAX=300,RENDER_MESH={Matrix={GetTranslation=function() return vec(100) end}}}
    function obj:SetRenderBounds(a,b) self.lo,self.hi=a[3],b[3] end
    c.ENT.SetLocalRenderBounds(obj,vec(),size)
    return obj.lo<=obj.hi and size[3]==0,("min.z=%g max.z=%g size.z=%g"):format(obj.lo,obj.hi,size[3])
end)
check("Terrain bounds stay finite at the tile origin",function()
    local obj={CHUNK_MIN=-100,CHUNK_MAX=300,RENDER_MESH={Matrix={GetTranslation=function() return vec() end}}}
    function obj:SetRenderBounds(a,b) self.lo,self.hi=a[3],b[3] end
    c.ENT.SetLocalRenderBounds(obj,vec(),vec(100,100))
    return not obj.lo or (math.abs(obj.lo)<math.huge and math.abs(obj.hi)<math.huge),
        ("min.z=%s max.z=%s"):format(tostring(obj.lo),tostring(obj.hi))
end)
-- Exercise the shared animation decision. The Move and FinishMove hooks use the same predicate.
local function swimming(server,z,cz)
    local e=realm(server)
    e.Matrix=function() return {SetScale=noop} end
    e.Mesh=function() return {BuildFromTriangles=noop} end
    e.ACT_MP_SWIM=77
    loadModule(e,"infmap/gm_infmap/sh_terrain_water")
    e.ply.pos,e.ply.CHUNK_OFFSET=vec(0,0,z),vec(0,0,cz)
    e.ply.IsOnGround,e.ply.InVehicle=no,no
    return e.events.CalcMainActivity.infmap_water_swimming(e.ply)==77
end
for _,z in ipairs({{-6000,0},{-6000,1},{0,-1}}) do
    local worldZ=z[1]+20000*z[2]
    check("Swimming agrees at world z="..worldZ,function()
        local a,b=swimming(true,z[1],z[2]),swimming(false,z[1],z[2])
        return a==b and a==(worldZ < -5000),"server="..tostring(a)..", client="..tostring(b)
    end)
end
local function soundFixture()
    local e=realm(true)
    local listener,source=e.ply,e.entity(vec(20000))
    local sent={}
    e.player.GetAll=function() return {listener} end
    e.util.GetSurfaceIndex=function() return 1 end
    e.util.GetSurfaceData=function() return {scrapeRoughSound="rough",scrapeSmoothSound="smooth"} end
    e.sound={GetProperties=function(name) return {sound=name} end}
    e.net.Start=function(id) e.msg=id end
    e.net.WriteString,e.net.WriteEntity,e.net.WriteUInt,e.net.WriteFloat=noop,noop,noop,noop
    e.net.Send=function(_) sent[#sent+1]=e.msg end
    loadModule(e,"infmap/sh_inf_sound")
    e.hooks.infmap_sounddetour({Entity=source,OriginalSoundName="engine_loop.wav",SoundName="engine_loop.wav",
        Flags=0,Volume=1,Pitch=100,SoundLevel=75,DSP=0,Channel=1})
    assert(#sent==0)
    return e,listener,source,sent
end
check("Listener hears a queued loop on entering range",function()
    local e,listener,source,sent=soundFixture()
    source.pos=vec(300)
    e.hooks.infmap_soundstore()
    return sent[1]=="inf_ent_networksound"
end)
check("Stopping out of range cancels queued starts",function()
    local e,listener,source,sent=soundFixture()
    source:StopSound("engine_loop.wav")
    source.pos=vec(300)
    e.hooks.infmap_soundstore()
    return sent[#sent]~="inf_ent_networksound",table.concat(sent,", ")
end)
check("Disconnected player receives no queued messages",function()
    local e,listener,source,sent=soundFixture()
    listener.invalid=true
    e.player.GetAll=function() return {} end
    e.hooks.infmap_soundstore()
    return #sent==0,#sent.." attempted sends"
end)
local function parseOBJ(obj)
    local e=realm(true)
    local messages={}
    e.print=function(x) messages[#messages+1]=tostring(x) end
    e.file={Read=function() return obj end}
    local matrix=setmetatable({GetAngles=noop},{__mul=function(_,v) return v end})
    loadModule(e,"infmap/sh_inf_obj")
    e.InfMap.parse_obj("sample",matrix,2)
    for _=1,10 do
        if not e.hooks.infmap_parsesample then break end
        e.hooks.infmap_parsesample()
    end
    return e.InfMap.parsed_collision_data,table.concat(messages,", ")
end
local triangle="v 0 0 0\nv 100 0 0\nv 0 100 0\nf 1 2 3\n"
check("OBJ control triangle with a group",function()
    local data,msg=parseOBJ("g test\n"..triangle)
    return data["0,0,0"] and #data["0,0,0"][1]==3,msg
end)
check("OBJ triangle without a group",function()
    local data,msg=parseOBJ(triangle)
    return data["0,0,0"] and #data["0,0,0"][1]==3,msg
end)
check("OBJ triangle crosses a chunk with no vertex",function()
    local data=parseOBJ("g test\nv 15000 0 0\nv -15000 0 0\nv 15000 0 1000\nf 1 2 3\n")
    return data["0,0,0"]~=nil,"chunk -1 to +1 through 0"
end)
check("OBJ collision batches stay within 7500 vertices",function()
    local data=parseOBJ("g test\nv 0 0 0\nv 100 0 0\nv 0 100 0\n"..("f 1 2 3\n"):rep(2501))
    local size=#data["0,0,0"][1]
    return size<=7500,"first batch size="..size
end)
do
for _,server in ipairs({true,false}) do
  local e=realm(server)
  local tag=server and "Server " or "Client "
  local base = server and vec() or vec(4,-3,5)
  e.ply.CHUNK_OFFSET=base
  local targets={}
  local body=e.entity()
  local function target(localPos,chunk)
    local t=e.entity(localPos,base+chunk)
    targets[#targets+1]=t
    return t
  end
  local count=0
  local function cast(data,entity)
    count=count+1
    local best=math.huge
    local selected
    local mins=entity and entity:OBBMins() or data.mins or vec()
    local maxs=entity and entity:OBBMaxs() or data.maxs or vec()
    local d=data.endpos-data.start
    for _,ent in ipairs(targets) do
      if data.filter(ent) then
        local lo,hi=0,1
        for i=1,3 do
          local a=ent.pos[i]-data.start[i]-maxs[i]
          local b=ent.pos[i]-data.start[i]-mins[i]
          if d[i]==0 then
            if a>0 or b<0 then hi=-1 end
          else
            local t0,t1=a/d[i],b/d[i]
            lo=math.max(lo,math.min(t0,t1))
            hi=math.min(hi,math.max(t0,t1))
          end
        end
        if lo<=hi and lo<best then best,selected=lo,ent end
      end
    end
    local f=selected and best or 1
    return {Hit=selected~=nil,Entity=selected,HitPos=data.start+d*f,StartPos=data.start,Fraction=f,HitNormal=vec(),HitWorld=false,HitNonWorld=selected~=nil}
  end
  e.InfMap.TraceLine=cast
  e.InfMap.TraceHull=cast
  e.InfMap.TraceEntity=cast
  function body:OBBMins() return vec(-1,-5,-1) end
  function body:OBBMaxs() return vec(2,6,1) end
  check(tag.."crossing +X seam", function()
    targets={}
    local first=target(vec(-9990),vec(1))
    local second=target(vec(-9970),vec(1))
    local result={}
    local cast=e.util.TraceLine({start=vec(9990),endpos=vec(10050),output=result})
    return cast==result and result.Entity==first and math.abs(result.Fraction-1/3)<1e-6 and result.HitPos==vec(10010) and result.StartPos==vec(9990)
  end)
  check(tag.."crossing -X seam", function()
    targets={}
    local first=target(vec(9990),vec(-1))
    local result=e.util.TraceLine({start=vec(-9990),endpos=vec(-10050)})
    return result.Entity==first and math.abs(result.Fraction-1/3)<1e-6 and result.HitPos==vec(-10010)
  end)
  check(tag.."multiple seams and original fraction", function()
    targets={}
    local t=target(vec(2000),vec(3))
    local result=e.util.TraceLine({start=vec(-50000),endpos=vec(70000)})
    return result.Entity==t and result.HitPos==vec(62000) and math.abs(result.Fraction-112/120)<1e-6
  end)
  check(tag.."default vectors",function()
    targets={}
    local result=e.util.TraceLine({})
    return result.StartPos==vec() and result.HitPos==vec() and result.Fraction==1 and not result.Hit
  end)
  check(tag.."overlapping adjacent chunks with hull and entity", function()
    targets={}
    local t=target(vec(50,-9998),vec(0,1))
    local r=target(vec(90,9999),vec())
    local cfg={start=vec(0,9998),endpos=vec(100,9998)}
    local a=e.util.TraceEntity(cfg,body)
    cfg.mins,cfg.maxs=body:OBBMins(),body:OBBMaxs()
    local b=e.util.TraceHull(cfg)
    return a.Entity==t and b.Entity==t and a.Fraction==0.48 and b.Fraction==0.48
  end)
  check(tag.."filter callback and clone in adjacent chunk",function()
    targets={}
    local p=e.entity()
    local t=target(vec(-9990),vec(1))
    t.class="infmap_clone"
    t.GetReferenceParent=function() return p end
    local cfg={start=vec(9990),endpos=vec(10050),filter=function(e) return e==p end}
    local a=e.util.TraceLine(cfg)
    cfg.filter=p
    local b=e.util.TraceLine(cfg)
    cfg.filter={'prop_physics'} cfg.whitelist=true
    local c=e.util.TraceLine(cfg)
    return a.Entity==p and not b.Hit and c.Entity==p
  end)
  check(tag.."long diagonal miss stays linear",function()
    targets={} count=0
    local a=e.util.TraceLine({start=vec(),endpos=vec(2e6,2e6,2e6)})
    return not a.Hit and count<900 and a.HitPos==vec(2e6,2e6,2e6), count
  end)
  check(tag.."sphere catches rotated tip",function()
    local t=e.entity(vec(0,-9950,0),base+vec(0,1,0))
    function t:OBBMins() return vec(-100,-5,-5) end
    function t:OBBMaxs() return vec(100,5,5) end
    function t:InfMap_WorldToLocal(p) local d=p-self.pos return vec(d[2],-d[1],d[3]) end
    e.ents.GetAll=function() return {t} end
    e.util.IsBoxIntersectingSphere=function(lo,hi,p,r)
      local sum=0
      for i=1,3 do sum=sum+(p[i]-e.math.Clamp(p[i],lo[i],hi[i]))^2 end
      return sum<=r*r
    end
    return e.ents.FindInSphere(vec(0,9940,0),11)[1]==t and #e.ents.FindInSphere(vec(0,9940,0),9)==0
  end)
end

check("Stopped loop delivered out of range",function()
  local e,listener,source,sent=soundFixture()
  source.pos=vec(90)
  e.hooks.infmap_soundstore()
  source.pos=vec(20000)
  source:StopSound("engine_loop.wav")
  source.pos=vec(90)
  e.hooks.infmap_soundstore()
  return #sent==2 and sent[2]=="inf_ent_stopsound"
end)
check("Patch independence and emitter removal",function()
  local e,listener,source,sent=soundFixture()
  local names={}
  e.net.WriteString=function(n) names[#names+1]=n end
  local patch=e.FindMetaTable("CSoundPatch")
  patch.InfMap_Stop=noop
  e.InfMap.CreateSound=function() return setmetatable({ChangeVolume=noop},{__index=patch}) end
  local a=e.CreateSound(source,"A")
  local b=e.CreateSound(source,"B")
  local c=e.CreateSound(source,"C")
  a:Stop()
  b:Stop()
  e.hooks.infmap_sound_remove(source)
  c:Stop()
  return table.concat(names)=="AB",table.concat(names)
end)
check("Flag bits 256 / 512 and volume change", function()
  local e,listener,source,sent=soundFixture()
  source:StopSound("engine_loop.wav")
  local bits={}
  e.net.WriteUInt=function(v,n) bits[#bits+1]={v,n} end
  local function emit(flag)
     e.hooks.infmap_sounddetour({Entity=source,OriginalSoundName="engine.wav",SoundName="engine.wav",Flags=flag,Volume=1,Pitch=100,SoundLevel=75,DSP=0,Channel=1})
  end
  emit(1)
  source.pos=vec(30)
  e.hooks.infmap_soundstore()
  emit(256) emit(512)
  return #sent==2 and bits[4][1]==256 and bits[4][2]==16 and bits[9][1]==512 and bits[9][2]==16
end)
check("Joining and reconnecting during loop", function()
  local e,listener,source,sent=soundFixture()
  source.pos=vec(100)
  e.hooks.infmap_soundstore()
  e.hooks.infmap_soundstore()
  e.hooks.infmap_sound_disconnect(listener)
  listener.invalid=true
  local second=e.entity()
  e.player.GetAll=function() return {second} end
  e.hooks.infmap_soundstore()
  e.hooks.infmap_soundstore()
  source:StopSound("engine_loop.wav")
  return #sent==3 and sent[1]==sent[2] and sent[3]=="inf_ent_stopsound"
end)
end

do
for _,server in ipairs({true,false}) do
 check((server and "Server" or "Client").." autorun file discovery",function()
    local e=realm(server)
    local sent,loaded={},{}
    e.resource={AddWorkshop=noop} e.cam={} e.render={GetLightColor=function() return vec() end} e.CreateMaterial=noop
    e.game.GetMap=function() return "gm_infmap_test" end
    e.string.Explode=function(sep,s) return split(s,sep) end
    e.file={Find=function()
      local out={}
      for _,path in ipairs(files) do
        local name=path:match("^infmap/([^/]+)$")
        if name then out[#out+1]=name..".lua" end
      end
      table.sort(out)
      return out,{}
    end}
    e.math.pow=function(x,y) return x^y end
    e.AddCSLuaFile=function(path) if path then sent[path]=true end end
    e.include=function(path)
      loaded[#loaded+1]=path
      return loadModule(e,(path:gsub("%.lua$","")))
    end
    e.InfMap=nil
    loadModule(e,"autorun/!!inf_init")
    assert(not server or sent["infmap/sh_inf_queries.lua"])
    assert(e.InfMap.set_chunk_collision and e.InfMap.TraceLine and e.InfMap.prop_update_chunk)
    return true,table.concat(loaded," ")
 end)
end
check("Client player draw culling/dedup/zero-distance scale",function()
 local e=realm(false)
 e.CreateClientConVar=function() return {GetBool=no} end
 e.EyePos=function() return vec() end
 e.cam={Start3D=noop,End3D=noop}
 e.Angle=function() return 0 end
 e.render={}
 local remote=e.entity(vec(-10000),vec(1))
 local draws=0
 remote.IsPlayer,remote.GetNoDraw,remote.Alive,remote.RemoveEffects=yes,no,yes,noop
 remote.DrawModel=function() draws=draws+1 end
 remote.GetWeaponColor,remote.SetWeaponColor=function() return vec(1) end,noop
 remote.GetAngles=function() return 0 end
 remote.GetRenderBounds=function() return vec(-10,-10,-10),vec(10,10,10) end
 remote.SetRenderBoundsWS=function(_,a,b) assert(a[1]==9990 and b[1]==10010) end
 e.player.GetAll=function() return {e.ply,remote} end
 loadModule(e,"infmap/sh_inf_networking")
 loadModule(e,"infmap/cl_inf_chunks")
 e.InfMap.prop_update_chunk(remote,vec(1))
 e.InfMap.prop_update_chunk(remote,vec(1))
 assert(#e.InfMap.all_ents==1)
 e.events.RenderScene["!infinite_update_visbounds"](vec(10000))
 local pre=e.events.PreDrawOpaqueRenderables.infinite_player_render
 local post=e.events.PostDrawOpaqueRenderables.infinite_player_render
 pre() remote:RenderOverride() post()
 pre() post()
 assert(draws==2)
 e.InfMap.prop_update_chunk(remote,vec(101))
 pre() remote:RenderOverride() post()
 return draws==2,draws.." draws"
end)

check("Client sound protocol and removal",function()
  local e=realm(false)
  local callbacks={}
  local source=e.entity()
  local proxy=e.entity()
  local names={"thump.wav","thump.wav"}
  local values={{2,8},{75,16},{100,8},{768,16},{0,8}}
  local emitted,removed=0,0
  e.net.Receive=function(name,cb) callbacks[name]=cb end
  e.net.ReadEntity=function() return source end
  e.net.ReadString=function() return table.remove(names,1) end
  e.net.ReadUInt=function(bits) local entry=table.remove(values,1) assert(entry[2]==bits) return entry[1] end
  e.net.ReadFloat=function() return .5 end
  e.ents.CreateClientProp=function() return proxy end
  e.game.SinglePlayer=yes
  proxy.EmitSound=function(_,name,l,p,v,c,f,d) assert(f==768) emitted=emitted+1 end
  proxy.Remove=function() removed=removed+1 end
  loadModule(e,"infmap/sh_inf_sound")
  callbacks.inf_ent_networksound()
  e.hooks.infmap_sound_remove(source)
  e.hooks.infmap_soundmanager()
  return emitted==1 and removed==1
end)
end

do
-- Audio joins and transient full-update removals.
do
    check("Audio handshake follows InitPostEntity and local offset",function()
        local e,count=realm(false),0
        e.net.Start=function(id) assert(id=="inf_ent_soundready") end
        e.net.SendToServer=function() count=count+1 end
        e.ply.CHUNK_OFFSET=nil
        loadModule(e,"infmap/sh_inf_sound")
        assert(not e.hooks.infmap_sound_ready)
        e.events.InitPostEntity.infmap_sound_join()
        e.hooks.infmap_sound_ready()
        assert(count==0)
        e.ply.CHUNK_OFFSET=vec(2)
        e.hooks.infmap_sound_ready()
        return count==1 and not e.hooks.infmap_sound_ready
    end)
    check("Server waits for a new listener's snapshot and sends one loop",function()
        local e=realm(true)
        local clients,received={},{}
        local callbacks={}
        e.player.GetAll=function() return clients end
        e.net.Receive=function(id,cb) callbacks[id]=cb end
        e.net.Start,e.net.WriteEntity,e.net.WriteUInt,e.net.WriteString,e.net.WriteFloat=noop,noop,noop,noop,noop
        e.net.WriteBool=function(value) assert(value==true) end
        e.net.Send=function(ply) received[#received+1]=ply end
        e.util.GetSurfaceIndex=function() return -1 end
        loadModule(e,"infmap/sh_inf_sound")
        local first=e.ply
        first.IsBot=no
        clients[1]=first
        e.events.PlayerInitialSpawn.infmap_sound_join(first)
        local source=e.entity(vec(100))
        e.hooks.infmap_sounddetour({Entity=source,OriginalSoundName="engine_loop.wav",SoundName="engine_loop.wav",
            Flags=0,Volume=0,Pitch=100,SoundLevel=75,DSP=0,Channel=1})
        e.hooks.infmap_soundstore()
        assert(#received==0)
        callbacks.inf_ent_soundready(0,first)
        e.hooks.infmap_soundstore()
        e.hooks.infmap_sound_disconnect(first)
        local second=e.entity()
        second.IsBot=no
        clients[1]=second
        e.events.PlayerInitialSpawn.infmap_sound_join(second)
        e.hooks.infmap_soundstore()
        assert(#received==1 and received[1]==first)
        callbacks.inf_ent_soundready(0,second)
        e.hooks.infmap_soundstore()
        callbacks.inf_ent_soundready(0,second)
        e.hooks.infmap_soundstore()
        return #received==2 and received[2]==second
    end)
    local function transient(missingPhysics)
        local e=realm(false)
        local t={entity=e.entity(),proxy=e.entity(),clock=40,emitted=0,stopped=0,removed=0}
        local callbacks={}
        t.entity.index=16
        if missingPhysics then t.entity.GetBoneSurfaceProp=function() return 0 end end
        e.net.ReadBool=function() return missingPhysics==true end
        e.RealTime=function() return t.clock end
        e.Entity=function(index) assert(index==16) return t.entity end
        e.util.GetSurfaceIndex=function() return -1 end
        e.net.Receive=function(name,cb) callbacks[name]=cb end
        e.net.ReadEntity=function() return t.entity end
        e.net.ReadString=function() return "engine_loop.wav" end
        e.net.ReadUInt=function() return 0 end
        e.net.ReadFloat=function() return 0 end
        e.ents.CreateClientProp=function() return t.proxy end
        e.game.SinglePlayer=yes
        t.proxy.EmitSound=function() t.emitted=t.emitted+1 end
        t.proxy.StopSound=function() t.stopped=t.stopped+1 end
        t.proxy.Remove=function() t.proxy.invalid=true t.removed=t.removed+1 end
        loadModule(e,"infmap/sh_inf_sound")
        callbacks.inf_ent_networksound()
        e.hooks.infmap_sound_remove(t.entity,true)
        t.entity.invalid=true
        t.tick=e.hooks.infmap_soundmanager
        t.tick()
        assert(t.removed==0 and t.emitted==1)
        e.net.ReadUInt=function(bits) assert(bits==16) return 16 end
        t.stop=callbacks.inf_ent_stopsound
        t.rebind=function()
            t.entity=e.entity(vec(120))
            t.entity.index=16
            t.entity.StopSound=noop
        end
        return t
    end
    check("Server-managed loops retain a proxy without a client physics surface",function()
        local t=transient(true)
        t.rebind()
        t.tick()
        t.stop()
        return t.emitted==1 and t.stopped==1 and t.removed==0
    end)
    check("Full update preserves one audio proxy and routes the later stop",function()
        local t=transient()
        t.rebind()
        t.tick()
        t.stop()
        return t.removed==0 and t.emitted==1 and t.stopped==1 and t.proxy.pos==vec(120)
    end)
    check("Stop during a full update reaches the detached proxy",function()
        local t=transient()
        t.stop()
        t.rebind()
        t.tick()
        return t.stopped==1 and t.emitted==1
    end)
    check("A full update cannot retain a missing source forever",function()
        local t=transient()
        t.clock=t.clock+3
        t.tick()
        t.tick()
        return t.removed==1
    end)
    check("A reused index with a different model cannot inherit a loop",function()
        local t=transient()
        t.rebind()
        t.entity.GetModel=function() return "other.mdl" end
        t.tick()
        return t.removed==1
    end)
end
end

do
check("FractalSumAbs and Turbulence scale the coordinates",function()
    local calls,x,y=0
    local function sample(a,b) calls,x,y=calls+1,a,b return -1 end
    map.simplex.FractalSumAbs(sample,1,10,20)
    if calls~=2 or x~=20 or y~=40 then return false,"FractalSumAbs" end
    map.simplex.Turbulence(sample,map.simplex.DIR_X,1,10,20)
    return calls==4 and x==20 and y==40,"Turbulence"
end)
check("2D and 3D baseline plus a mixed-sign 4D sample",function()
    local s=map.simplex
    return math.abs(s.Noise2D(2.125,-1.75)+.28938934698430535)<1e-12
       and math.abs(s.Noise3D(2.125,-1.75,35.5)-.2020211828098398)<1e-12
       and math.abs(s.Noise4D(2.125,-1.75,35.5,4.75)+.08980638502918835)<1e-12
end)
check("4D simplex covers every rank ordering",function()
    -- Lexicographic permutations, independently computed by sorting skewed
    -- fractions and stepping through the five lattice corners with falloff 0.5.
    local want={
        .009056238853972,.008259841194877,.008366690348332,.015564272291448,-.003538523431907,.007657732178636,
        .001447184044820,.004862220048432,.001447184044820,.014393962813665,-.005458540637694,.011486911798577,
        .000597547447807,.008738595655785,-.000763667919606,.008915143451394,-.002871899734471,.001171307471025,
        .004707321647450,.005382008186307,-.001259355100179,.002467769856791,-.013451573678282,-.012105124880402
    }
    local points,i={-.1,.1,.31,.55},0
    for a=1,4 do for b=1,4 do for c=1,4 do
        if a~=b and b~=c and a~=c then
            local d=10-a-b-c
            i=i+1
            local actual=map.simplex.Noise4D(points[a],points[b],points[c],points[d])
            if not (math.abs(actual-want[i])<1e-12) then return false,"order "..a..b..c..d end
        end
    end end end
    return i==24,"24 permutations"
end)
end

do
local function env(isServer)
 local e=realm(isServer)
 local ent=e.metas.Entity
 function ent:GetCustomCollisionCheck() return self.hasCustom or false end
 function ent:SetCustomCollisionCheck(b) self.hasCustom=b end
 function ent:CollisionRulesChanged() self.notifications=(self.notifications or 0)+1 end
 function ent:SetNW2Vector(key, chunk) self.nw2=chunk end
 function ent:GetNW2Vector(key,default) return self.nw2 or default end
 function ent:GetVelocity() return self.velocity or vec() end
 function ent:SetVelocity(v) self.velocity=v end
 function ent:GetAngles() return self.angle or 0 end
 function ent:SetAngles(a) self.angle=a end
 function ent:NetworkVar(kind,slot,name)
    self["Set"..name]=function(v,x)
      if v.nv and v.nv[name] then v.nv[name](v,name,v[name],x) end
      v[name]=x
    end
    self["Get"..name]=function(v) return v[name] end
 end
 function ent:NetworkVarNotify(name,fn) self.nv=self.nv or {} self.nv[name]=fn end
 ent.ForcePlayerDrop,ent.IsRagdoll,ent.GetOwner=noop,no,noop
 e.cam={}
 e.time=0
 e.CurTime=function() return e.time end
 e.pending={}
 e.timer.Simple=function(t,f) e.pending[#e.pending+1]=f end
 e.timer.Create=function(name,_,_,f) e.timers[name]=f end
 e.timers={}
 e.flush=function()
   local q=e.pending
   e.pending={}
   for _,f in ipairs(q) do f() end
 end
 e.props={}
 e.ents.GetAll=function() return e.props end
 e.hook.Run=function(evt,...)
    for _,fn in pairs(e.events[evt] or {}) do fn(...) end
 end
 e.constraint={GetTable=function() return {} end}
 e.SafeRemoveEntity=function(v) if v then v.marked=true end end
 e.errors={}
 e.ErrorNoHalt=function(err) e.errors[#e.errors+1]=err end
 e.MOVETYPE_NOCLIP=9
 loadModule(e,"infmap/sh_inf_chunks")
 loadModule(e,"infmap/sh_inf_networking")
 loadModule(e,isServer and "infmap/sv_inf_chunks" or "infmap/cl_inf_chunks")
 if isServer then
    loadModule(e,"entities/infmap_clone")
    e.ents.Create=function(class)
      local clone=e.entity()
      clone.class=class
      clone.CHUNK_OFFSET=nil
      if class=='infmap_clone' then
       for k,v in pairs(e.ENT) do clone[k]=v end
       clone:SetupDataTables()
       function clone:SetSolid() self.solidPos,self.solidAng=self.pos,self.angle end
       clone.SetCollisionGroup,clone.SetMoveType,clone.EnableCustomCollisions=noop,noop,noop
       function clone:NextThink(t) self.nextThink=t end
       function clone:PhysicsFromMesh(mesh)
         if e.failMesh then return nil end
         self.phys={IsValid=yes,EnableMotion=noop}
         return true
       end
       function clone:GetPhysicsObject() return self.phys or {IsValid=no} end
       function clone:Spawn() self:Initialize() end
      end
      return clone
    end
 end
 return e
end
local function near(e)
 local p=e.entity(vec(9995))
 p.GetCollisionGroup=noop
 p.GetPhysicsObject=function() return {IsValid=yes,GetMesh=function() return {{},{},{}} end} end
 p.angle=0.7
 e.props={p}
 return p
end
for _,server in ipairs({true,false}) do
 local label=server and 'server' or 'client'
 check(label.." collision changes",function()
  local e=env(server)
  local p=e.entity()
  e.InfMap.prop_update_chunk(p,vec())
  e.InfMap.prop_update_chunk(p,vec())
  assert(p.notifications==1)
  p.GetMaterials=noop
  e.InfMap.prop_update_chunk(p,vec(1))
  assert(p.notifications==2 and e.hooks.infinite_shouldcollide(e.ply,p)==false)
  e.InfMap.prop_update_chunk(p,vec())
  return p.notifications==3 and e.hooks.infinite_shouldcollide(e.ply,p)==nil
 end)
 check(label.." deferred updates",function()
   local e=env(server)
   local p=e.entity()
   e.InfMap.defer_chunk_update(p,vec(3))
   e.InfMap.defer_chunk_update(p,vec(4))
   assert(p.CHUNK_OFFSET==vec() and p.notifications==nil)
   e.flush()
   assert(p.CHUNK_OFFSET==vec(4) and p.notifications==1)
   e.InfMap.defer_chunk_update(p,vec(5))
   e.InfMap.prop_update_chunk(p,vec(6))
   e.flush()
   return p.CHUNK_OFFSET==vec(6) and p.notifications==2
 end)
 check(label.." scripted collider update, origin and next chunk",function()
   local e=env(server)
   local p=e.entity()
   p.CHUNK_OFFSET=nil
   p.class='infmap_clone'
   e.InfMap.setup_chunk_vars(p)
   if server then
      e.InfMap.prop_update_chunk(p,vec())
      assert(p.InfMapChunkReady and p.InfMapChunk==vec() and p.nw2==nil)
      e.InfMap.prop_update_chunk(p,vec(1))
      return p.InfMapChunk==vec(1) and p.nw2==nil
   end
   p.InfMapChunkReady,p.InfMapChunk=true,vec()
   e.flush()
   assert(p.CHUNK_OFFSET==vec())
   p:SetInfMapChunk(vec(2))
   e.flush()
   e.hooks.infmap_networkchanged(p,"CHUNK_OFFSET",nil,vec(3))
   return p.CHUNK_OFFSET==vec(2)
 end)
end
check("player, weapon and child collision synchronization",function()
 local e=env(true)
 local p,w,q=e.entity(),e.entity(),e.entity()
 p.IsPlayer=yes
 p.GetWeapons=function() return {w} end
 p.GetChildren=function() return {q} end
 q.GetParent=function() return p end
 e.InfMap.prop_update_chunk(p,vec(1))
 return w.CHUNK_OFFSET==vec(1) and q.CHUNK_OFFSET==vec(1) and w.notifications==1 and p.notifications==1 and q.notifications==1
end)
check("late arrival of player offset",function()
 local e=env(false)
 e.ply.CHUNK_OFFSET=nil
 e.hooks.infmap_initialize()
 return not e.ply.CHUNK_OFFSET
end)
for _,nprops in ipairs({1,132,500}) do
 for _,moving in ipairs({true,false}) do
  check(("scan %d moving=%s"):format(nprops,moving),function()
   local e=env(true)
   local visits,tick={},0
   for k=1,nprops do e.props[k]=e.entity() end
   local p=e.props[1]
   if moving then p.velocity=vec(10) end
   p.BoundingRadius=function() visits[#visits+1]=tick return 12 end
   e.timers.infinite_chunkmove_update()
   for i=1,18 do
     tick=i
     e.hooks.infinite_ccc()
   end
   local gap=visits[2]-visits[1]
   return gap<=(moving and 1 or 8),"gap="..gap
  end)
 end
end
for _,x in ipairs({"nonsolid","small","parented","dead","noclip","hidden","interior","deleted"}) do
 check("clone cleanup "..x,function()
    local e=env(true)
    local p=near(e)
    e.hooks.infinite_ccc()
    local _,clone=next(p.CHUNK_CLONES)
    assert(clone.solidPos==vec(-10005) and clone.solidAng==0.7)
    p.angle=0.8
    p.pos=vec(9998)
    local sync,nSync=clone.SyncToParent,0
    clone.SyncToParent=function(self) nSync=nSync+1 return sync(self) end
    e.hooks.infinite_ccc()
    clone:Think()
    assert(nSync==1 and clone.pos==vec(-10002) and clone.angle==0.8)
    if x=="nonsolid" then p.solid=false
    elseif x=="small" then p.BoundingRadius=function() return 9 end
    elseif x=="parented" then p.GetParent=function() return e.ply end
    elseif x=="dead" or x=="noclip" then
      p.IsPlayer=yes
      p.GetMoveType=function() return x=="noclip" and e.MOVETYPE_NOCLIP or 0 end
      p.Alive=no
    elseif x=="hidden" then p.GetModel=noop
    elseif x=="interior" then p.pos=vec()
    elseif x=="deleted" then e.hooks.infinite_clone_cleanup(p) p.marked=true end
    e.hooks.infinite_ccc()
    return clone.marked and not p.CHUNK_CLONES
 end)
end
for _,reason in ipairs({"create","mesh","spawn exception"}) do
 check("clone failure "..reason,function()
   local e=env(true)
   local p=near(e)
   local create=e.ents.Create
   local calls=0
   e.ents.Create=function(class)
    calls=calls+1
    if reason=="create" then return nil end
    local c=create(class)
    if reason=="mesh" then e.failMesh=true else c.Spawn=function() error("injected spawn exception") end end
    return c
   end
   for tick=1,150 do
    e.time=tick/66
    e.hooks.infinite_ccc()
   end
   assert(calls==3 and #e.errors==1 and e.errors[1]:find("1,0,0"))
   e.ents.Create=create
   e.failMesh=false
   e.time=4
   e.hooks.infinite_ccc()
   return next(p.CHUNK_CLONES)~=nil
 end)
end
check("orphaned clone removed without dereference",function()
 local e=env(true)
 local clone=e.ents.Create('infmap_clone')
 clone:Think()
 return clone.marked
end)
check("terrain setup and same-tick return",function()
 local e=env(true)
 local p=e.entity()
 p.solid,p.CHUNK_OFFSET=false,nil
 e.InfMap.planet_at=noop
 e.InfMap.terrain_amplitude=10000
 e.InfMap.filter.infmap_terrain_collider=true
 loadModule(e,"infmap/gm_infmap/sv_terrain_collision")
 e.hooks.infinite_propreset(p)
 p:SetPos(vec(20000))
 p:Spawn()
 p.solid=true
 e.flush()
 local c=e.InfMap.chunk_table["1,0,0"]
 assert(c and not c.marked)
 p:SetPos(vec(0))
 p:SetPos(vec(20000))
 return c.marked and e.InfMap.chunk_table["1,0,0"] and not e.InfMap.chunk_table["1,0,0"].marked
end)
check("pulley lead wrap and detach beyond seam",function()
 local e=env(true)
 local a,b=e.entity(vec(9990)),e.entity(vec(10020))
 a.index,b.index=1,2
 a.velocity,b.velocity=vec(1),vec(1)
 local links={{Ent1=a,Ent4=b}}
 e.constraint.GetTable=function() return links end
 e.props={a,b}
 e.timers.infinite_chunkmove_update()
 e.hooks.infinite_chunkmove()
 assert(b.pos==vec(10020))
 links={}
 e.hooks.infinite_chunkmove()
 assert(b.pos==vec(-9980) and b.CHUNK_OFFSET==vec(1))
 a.pos,b.pos,b.CHUNK_OFFSET=vec(10000),vec(10020),vec()
 links={{Ent1=a,Ent4=b}}
 e.hooks.infinite_chunkmove()
 e.hooks.infinite_chunkmove()
 return a.pos==vec(-10000) and b.pos==vec(-9980) and a.CHUNK_OFFSET==vec(1) and b.CHUNK_OFFSET==vec(1)
end)
-- A normal vehicle SetPos can leave the wheels behind. The native teleport
-- moves every body together but can clear wheel velocity.
local function vehicleWrap(class,mode,direction)
    local e=env(true)
    e.MOVETYPE_VPHYSICS=6
    local origin,chunk=vec(direction*10005,800,-12),vec(direction)
    local car=e.entity(origin)
    local chassis=e.entity(origin)
    local wheels={}
    chassis.velocity,chassis.IsMoveable=vec(direction*620,8,1),yes
    chassis.IsCollisionEnabled=yes
    chassis.GetFrictionSnapshot=function() return {} end
    car.class,car.IsVehicle,car.angle=class,yes,0.74
    car.GetDriver=function() return e.ply end
    car.GetMoveType=function() return e.MOVETYPE_VPHYSICS end
    car.GetPhysicsObjectCount=function() return #wheels+1 end
    car.GetPhysicsObject=function() return chassis end
    car.GetPhysicsObjectNum=function(_,i) return i==0 and chassis or wheels[i] end
    car.GetVelocity=function() return chassis.velocity end
    car.GetWheelCount=function() error("wheel controller unavailable on a passenger seat") end
    e.ply.IsPlayer=yes
    e.ply.GetWeapons=function() return {} end
    for i=1,mode=="seat" and 0 or 4 do
        local offset=vec(i<=2 and 43 or -48,i%2==0 and 32 or -32,15+i)
        local wheel=e.entity(origin+offset)
        wheels[i]=wheel
        wheel.IsCollisionEnabled,wheel.GetFrictionSnapshot=yes,chassis.GetFrictionSnapshot
        wheel.velocity,wheel.spin=chassis.velocity+vec(0,0,i),vec(0,1970-i,0)
        wheel.offset,wheel.initialV,wheel.initialSpin=offset,wheel.velocity,wheel.spin
        wheel.velocityWrites,wheel.spinWrites=0,0
        function wheel:GetAngleVelocity() return self.spin end
        function wheel:SetAngleVelocity(v) self.spinWrites,self.spin=self.spinWrites+1,v end
        function wheel:SetVelocity(v) self.velocityWrites,self.velocity=self.velocityWrites+1,v end
        function wheel:InfMap_SetPos() error("wheel teleport must go through the vehicle") end
    end
    local attempts,direct,native,point=0,0,0
    function car:InfMap_SetPos(pos)
        direct=direct+1
        self.pos,chassis.pos,chassis.velocity=pos,pos,vec()
    end
    e.ents.Create=function(kind)
        assert(kind=="point_teleport")
        attempts=attempts+1
        if mode=="missing" then return {invalid=true,IsValid=no} end
        point=e.entity()
        function point:SetKeyValue(k,v) assert(k=="target" and v=="!activator") self.target=v end
        function point:Spawn() self.spawned=true end
        function point:Activate() self.active=self.spawned end
        function point:Remove() self.invalid=true end
        function point:Input(input,activator,caller)
            assert(input=="Teleport" and activator==car and caller==car)
            assert(self.active and self.target=="!activator" and self.angle==car.angle)
            native=native+1
            local delta=self.pos-car.pos
            car.pos,chassis.pos,chassis.velocity=self.pos,self.pos,vec()
            for _,wheel in ipairs(wheels) do
                wheel.pos=wheel.pos+delta
                if mode=="reset" then wheel.velocity=vec() end
                if mode=="spin" then wheel.spin=vec() end
            end
            return true
        end
        return point
    end
    e.props={car}
    e.timers.infinite_chunkmove_update()
    e.hooks.infinite_chunkmove()
    if car:GetPos()~=origin or car.CHUNK_OFFSET~=chunk or e.ply.CHUNK_OFFSET~=chunk
        or chassis.pos~=car.pos or car:GetVelocity()~=vec(direction*620,8,1) then return false,"chassis or driver" end
    if mode=="airboat" or mode=="seat" then return attempts==0 and direct==1 end
    if mode=="missing" then return attempts==1 and direct==1 and native==0 end
    if direct~=0 or attempts~=1 or native~=1 then return false,"expected one native teleport" end
    if e.IsValid(point) and not point.marked then return false,"leaked point_teleport" end
    for i,wheel in ipairs(wheels) do
        if wheel.pos~=car.pos+wheel.offset or wheel.velocity~=wheel.initialV
            or wheel.spin~=wheel.initialSpin then return false,"wheel "..i end
        if wheel.velocityWrites~=(mode=="reset" and 1 or 0) or wheel.spinWrites~=(mode=="spin" and 1 or 0)
            then return false,"unexpected velocity writes" end
    end
    return true
end
check("Jeep wrap restores lost wheel velocity and removes its teleport point",function()
    return vehicleWrap("prop_vehicle_jeep","reset",1)
end)
check("Negative Jeep wrap restores lost wheel spin only",function()
    return vehicleWrap("prop_vehicle_jeep","spin",-1)
end)
check("Jeep wrap preserves existing wheel motion without rewriting it",function()
    return vehicleWrap("prop_vehicle_jeep","unchanged",1)
end)
check("Jeep wrap falls back once when point_teleport cannot spawn",function()
    return vehicleWrap("prop_vehicle_jeep","missing",1)
end)
check("Airboat wrap bypasses native wheel handling despite its four virtual wheels",function()
    return vehicleWrap("prop_vehicle_airboat","airboat",1)
end)
check("Passenger pod wraps without using a wheel controller",function()
    return vehicleWrap("prop_vehicle_prisoner_pod","seat",-1)
end)

check("Native ragdoll wraps preserve every body's pose, velocity and spin",function()
    for _,sign in ipairs({1,-1}) do
        local e=env(true)
        e.MOVETYPE_VPHYSICS=6
        local origin=vec(sign*10004,80,90)
        local rag=e.entity(origin)
        rag.class,rag.IsRagdoll="prop_ragdoll",yes
        rag.GetMoveType=function() return e.MOVETYPE_VPHYSICS end
        local bodies={}
        for i=0,3 do
            local offset=vec(i*3,-i*4,i*8)
            local body=e.entity(origin+offset)
            body.IsMoveable,body.IsCollisionEnabled=yes,yes
            body.GetFrictionSnapshot=function() return {} end
            body.angle,body.velocity,body.spin=90+i,vec(sign*120,0,i),vec(3,4,i)
            body.initial={offset,body.angle,body.velocity,body.spin}
            function body:GetAngleVelocity() return self.spin end
            function body:SetAngleVelocity(v) self.spin=v end
            function body:InfMap_SetPos() error("body moved separately") end
            bodies[i]=body
        end
        rag.GetPhysicsObjectCount=function() return 4 end
        rag.GetPhysicsObject=function() return bodies[0] end
        rag.GetPhysicsObjectNum=function(_,i) return bodies[i] end
        rag.GetVelocity=function() return bodies[0].velocity end
        local point,calls=nil,0
        e.ents.Create=function(class)
            assert(class=="point_teleport")
            point=e.entity()
            point.SetKeyValue,point.Activate=noop,noop
            function point:Remove() self.invalid=true end
            function point:Input(name,target)
                assert(name=="Teleport" and target==rag)
                calls=calls+1
                for _,b in pairs(bodies) do
                    b.pos=b.pos+(self.pos-rag.pos)
                    b.velocity,b.spin=vec(),vec()
                end
                rag.pos=self.pos
            end
            return point
        end
        e.props={rag}
        e.timers.infinite_chunkmove_update()
        e.hooks.infinite_chunkmove()
        assert(calls==1 and not e.IsValid(point) and #e.errors==0)
        assert(rag.CHUNK_OFFSET==vec(sign) and rag:GetPos()==origin)
        for _,b in pairs(bodies) do
            local off,angle,v,spin=table.unpack(b.initial)
            assert(b.pos==rag.pos+off and b.angle==angle and b.velocity==v and b.spin==spin)
        end
    end
    return true
end)

do
    local function physgunFixture(direction)
        local e=env(true)
        local ply=e.ply
        e.IN_ATTACK,e.MOVETYPE_VPHYSICS=1,6
        e.world.invalid=true
        local weapon=e.entity()
        weapon.class="weapon_physgun"
        ply.pos,ply.CHUNK_OFFSET=vec(direction*9850),vec(3,-1,2)
        ply.IsPlayer,ply.Alive,ply.InVehicle=yes,yes,no
        ply.GetActiveWeapon=function() return weapon end
        ply.GetWeapons=function() return {} end
        ply.GetShootPos,ply.InfMap_GetShootPos=ply.GetPos,ply.InfMap_GetPos
        local home=ply.CHUNK_OFFSET+vec(direction)
        local function prop(x)
            local ent=e.entity(vec(x*direction),home)
            local phys={v=vec(12,-4,1),spin=vec(4,2,0),asleep=true,mobile=false}
            phys.IsValid,phys.IsCollisionEnabled=yes,yes
            phys.GetFrictionSnapshot=function() return {} end
            function phys:GetVelocity() return self.v end
            function phys:GetAngleVelocity() return self.spin end
            function phys:SetVelocity(v) self.v=v end
            function phys:SetAngleVelocity(v) self.spin=v end
            function phys:IsAsleep() return self.asleep end
            function phys:Sleep() self.asleep=true end
            function phys:IsMotionEnabled() return self.mobile end
            phys.IsMoveable,phys.SetAngles=phys.IsMotionEnabled,noop
            function ent:InfMap_SetPos(pos)
                self.pos=pos
                phys.v,phys.spin,phys.asleep=vec(),vec(),false
            end
            ent.GetMoveType=function() return e.MOVETYPE_VPHYSICS end
            ent.GetPhysicsObjectCount=function() return 1 end
            ent.GetPhysicsObject=function() return phys end
            ent.GetPhysicsObjectNum=ent.GetPhysicsObject
            ent.IsPlayerHolding=function() return ent.held end
            return ent
        end
        local target=prop(-9900)
        local other=prop(-9800)
        local links={{Ent1=target,Ent2=other}}
        e.constraint.GetTable=function(item) return item==ply and {} or links end
        e.target=target
        e.realTrace=e.util.TraceLine
        e.traceCount=0
        e.util.TraceLine=function(t)
            assert(t.filter==ply and t.start==ply:GetPos())
            assert((t.endpos[1]-t.start[1])*direction>0)
            e.traceCount=e.traceCount+1
            return {Hit=true,Entity=e.target}
        end
        e.permissionCalls=0
        e.hook.Add("PhysgunPickup","sandbox_policy",function()
            e.permissionCalls=e.permissionCalls+1
            return false
        end)
        local aim={Forward=function() return vec(direction) end}
        local mv={KeyDown=yes}
        local cmd={GetViewAngles=function() return aim end}
        function e.attack()
            e.hook.Run("SetupMove",ply,mv,cmd)
            assert(e.permissionCalls==0,"attempted to invoke pickup policy directly")
        end
        return e,target,other,links,mv,weapon
    end
    for _,direction in ipairs({-1,1}) do
        check("Physgun stages and releases an immobile welded pair, direction "..direction,function()
            local e,ent,other=physgunFixture(direction)
            local a,b,home=ent:GetPos(),other:GetPos(),ent.CHUNK_OFFSET
            e.attack()
            if ent.CHUNK_OFFSET~=e.ply.CHUNK_OFFSET or other.CHUNK_OFFSET~=e.ply.CHUNK_OFFSET then return false end
            if ent:GetPos()~=a or other:GetPos()~=b then return false end
            ent.held=true
            e.hook.Run("OnPhysgunPickup",e.ply,ent)
            e.flush()
            if ent.CHUNK_OFFSET~=e.ply.CHUNK_OFFSET then return false end
            ent.held=false
            e.hook.Run("PhysgunDrop",e.ply,ent)
            e.flush()
            return ent.CHUNK_OFFSET==home and other.CHUNK_OFFSET==home and ent:GetPos()==a and other:GetPos()==b
        end)
    end
    check("Physgun rolls back a denied pickup without waking or accelerating the pair",function()
        local e,ent,other=physgunFixture(1)
        local a,b,home=ent:GetPos(),other:GetPos(),ent.CHUNK_OFFSET
        e.attack()
        if ent.CHUNK_OFFSET~=e.ply.CHUNK_OFFSET then return false end
        e.flush()
        for _,item in ipairs({ent,other}) do
            local phys=item:GetPhysicsObject()
            if item.CHUNK_OFFSET~=home or not phys:IsAsleep() or phys:IsMotionEnabled() then return false end
            if phys:GetVelocity()~=vec(12,-4,1) or phys:GetAngleVelocity()~=vec(4,2,0) then return false end
        end
        return ent:GetPos()==a and other:GetPos()==b
    end)
    check("Physgun freeze rebases a prop pushed through the seam",function()
        local e,ent,other=physgunFixture(1)
        local home=ent.CHUNK_OFFSET
        ent.pos,ent.CHUNK_OFFSET=vec(10023),e.ply.CHUNK_OFFSET
        other.pos,other.CHUNK_OFFSET=vec(10067),e.ply.CHUNK_OFFSET
        e.hook.Run("OnPhysgunFreeze",e.ply:GetActiveWeapon(),ent:GetPhysicsObject(),ent,e.ply)
        e.flush()
        return ent.CHUNK_OFFSET==home and other.CHUNK_OFFSET==home and ent.pos==vec(-9977) and other.pos==vec(-9933)
    end)
    for _,reason in ipairs({"held","parent","world","outside bounds","collision helper"}) do
        check("Physgun stages no member when constrained to "..reason,function()
            local e,ent,other,links=physgunFixture(1)
            if reason=="held" then other.held=true
            elseif reason=="parent" then other.GetParent=function() return e.ply end
            elseif reason=="world" then links[2]={Ent1=other,Ent4=e.world}
            elseif reason=="outside bounds" then other.pos=vec(-3100)
            elseif reason=="collision helper" then other.class="infmap_clone" end
            e.attack()
            return e.traceCount==1 and ent.notifications==nil and other.notifications==nil
        end)
    end
    check("Physgun skips traces away from seams, without attack or with another weapon",function()
        local e,ent,_,_,mv,weapon=physgunFixture(1)
        mv.KeyDown=no
        e.attack()
        mv.KeyDown=yes
        weapon.class="weapon_pistol"
        e.attack()
        weapon.class="weapon_physgun"
        e.ply.pos=vec()
        e.attack()
        return e.traceCount==0 and ent.notifications==nil
    end)

    check("Held attack does not repeatedly move a denied target",function()
        local e,ent,_,_,mv=physgunFixture(1)
        local home=ent.CHUNK_OFFSET
        e.attack()
        e.flush()
        if ent.CHUNK_OFFSET~=home then return false end
        local attempts=ent.notifications
        for _=1,8 do e.attack() e.flush() end
        if ent.notifications~=attempts then return false end
        mv.KeyDown=no
        e.attack()
        mv.KeyDown=yes
        e.attack()
        return ent.CHUNK_OFFSET==e.ply.CHUNK_OFFSET
    end)
    check("Physgun can sweep onto a new prop while attack is held",function()
        local e,ent,_,_,mv=physgunFixture(1)
        e.target=nil
        e.attack()
        e.target=ent
        e.attack()
        ent.held=true
        e.hook.Run("OnPhysgunPickup",e.ply,ent)
        e.flush()
        return ent.CHUNK_OFFSET==e.ply.CHUNK_OFFSET
    end)
    check("Physgun on a straddling clone moves the original and disables the clone",function()
        local e,ent=physgunFixture(1)
        ent.pos=vec(-9993)
        local clone=e.entity(vec(10007),e.ply.CHUNK_OFFSET)
        clone.class="infmap_clone"
        clone.GetReferenceParent=function() return ent end
        clone.SetNotSolid=function(self,b) self.disabled=b end
        ent.CHUNK_CLONES={clone}
        e.target,e.util.TraceLine=clone,e.realTrace
        e.attack()
        return ent.CHUNK_OFFSET==e.ply.CHUNK_OFFSET and clone.disabled and clone.marked
    end)
    check("Physgun carries the staged group across the seam with the player",function()
        local e,ent,other=physgunFixture(1)
        local home,a,b=ent.CHUNK_OFFSET,ent:GetPos(),other:GetPos()
        e.attack()
        ent.held=true
        e.hook.Run("OnPhysgunPickup",e.ply,ent)
        e.flush()
        e.props={e.ply}
        e.ply.pos,e.ply.velocity=vec(10005),vec(100)
        e.timers.infinite_chunkmove_update()
        e.hooks.infinite_chunkmove()
        if e.ply.CHUNK_OFFSET~=home or ent.CHUNK_OFFSET~=home or other.CHUNK_OFFSET~=home then return false,
            ("chunks %s %s %s"):format(e.ply.CHUNK_OFFSET[1],ent.CHUNK_OFFSET[1],other.CHUNK_OFFSET[1]) end
        ent.held=false
        e.hook.Run("PhysgunDrop",e.ply,ent)
        e.flush()
        return ent:GetPos()==a and other:GetPos()==b,("world %s %s"):format(ent:GetPos()[1],other:GetPos()[1])
    end)
end

local function physicsFixture()
 local e=env(true)
 local item=e.entity()
 local bodies={}
 e.MOVETYPE_VPHYSICS=6
 item.GetMoveType=function() return e.MOVETYPE_VPHYSICS end
 item.GetPhysicsObject=function() return bodies[1] end
 item.GetPhysicsObjectCount=function() return #bodies end
 item.GetPhysicsObjectNum=function(_,i) return bodies[i+1] end
 local function body(x,collides,touches)
   local p={pos=vec(x,2,1),v=vec(10,5,3),spin=vec(-5,2,1),motion=collides,collides=collides,contacts=touches and {{}} or {},calls=0}
   function p:IsValid() return not self.invalid end
   function p:IsCollisionEnabled() return self.collides end
   function p:GetFrictionSnapshot() return self.contacts end
   function p:InfMap_GetPos() return self.pos end
   function p:InfMap_SetPos(pos,teleport)
     assert(pos==self.pos and teleport and self.collides and not self.invalid)
     self.v=vec()
     self.spin=vec()
     self.calls=self.calls+1
   end
   function p:GetVelocity() return self.v end
   function p:GetAngleVelocity() return self.spin end
   function p:SetVelocity(v) self.v=v end
   function p:SetAngleVelocity(v) self.spin=v end
   bodies[#bodies+1]=p
   return p
 end
 return e,item,body
end
check("touching single body preserves movement and disabled flags",function()
 local e,p,newBody=physicsFixture()
 local body=newBody(3,true,true)
 body.motion=false
 e.InfMap.prop_update_chunk(p,vec())
 assert(body.calls==0)
 e.InfMap.prop_update_chunk(p,vec(1))
 e.InfMap.prop_update_chunk(p,vec(1))
 return body.calls==1 and body.v==vec(10,5,3) and body.spin==vec(-5,2,1) and not body.motion and body.collides
end)
check("multi-body refresh uses each body's origin and skips invalid, disabled or isolated bodies",function()
 local e,p,newBody=physicsFixture()
 local first,second=newBody(1,true,true),newBody(2,true,true)
 local disabled,isolated,invalid=newBody(3,false,true),newBody(4,true,false),newBody(5,true,true)
 invalid.invalid=true
 e.InfMap.prop_update_chunk(p,vec(1))
 return first.calls==1 and second.calls==1 and disabled.calls==0 and isolated.calls==0 and invalid.calls==0 and not disabled.collides
end)
check("no contact reseat on player, NPC, parented or non-solid entities",function()
 local e,p,newBody=physicsFixture()
 local b=newBody(7,true,true)
 p.IsPlayer=yes
 p.GetWeapons=function() return {} end
 e.InfMap.prop_update_chunk(p,vec(1))
 p.IsPlayer,p.IsNPC=no,yes
 e.InfMap.prop_update_chunk(p,vec(2))
 p.IsNPC=no
 p.GetParent=function() return e.ply end
 e.InfMap.prop_update_chunk(p,vec(3))
 p.GetParent,p.solid=nil,false
 e.InfMap.prop_update_chunk(p,vec(4))
 return b.calls==0
end)
end

do
do
    local key="0,0,0"
    local vertices="v 0 0 0\nv 100 0 0\nv 0 100 0\n"
    local matrix=setmetatable({GetAngles=noop},{__mul=function(_,p) return p end})
    check("OBJ negative indices span groups and materials",function()
        local data=parseOBJ(" \tv 0 0 0 \r\nmtllib first.mtl\nv 100 0 0\ng g1\nusemtl m1\n"..
            "vt .25 .75\nvn 0 0 1\nmtllib second.mtl\no item\nv 0 100 0\n"..
            "\tf  -3/-1/-1 \t -2/-1/-1  -1/-1/-1  # valid\nf 1//1 2//1 3//1\n")
        return data[key] and #data[key][1]==6
    end)
    check("OBJ invalid faces are skipped without renumbering records",function()
        local data=parseOBJ(vertices.."v invalid 0 0\nv 2 0 0\nf 1 3 4\nf 1 3 5\nf 0 2 3\n"..
            "f 1 -8 3\nf 1 2 3 999\nf 1/9 2 3\nf 1//8 2 3\nf 1 2\nf 1.5 2 3\n")
        return data[key] and #data[key][1]==3
    end)
    check("OBJ rejects dangling slashes and nondecimal face indices",function()
        local data=parseOBJ(triangle.."vt 0 0\nf 1/ 2 3\nf 1// 2 3\nf 1/1/ 2 3\nf 1e0 2 3\nf 0x1 2 3\n")
        return data[key] and #data[key][1]==3
    end)
    check("OBJ clipping conserves area and keeps all vertices in their own cell",function()
        local data=parseOBJ("v 15000 0 -15000\nv -15000 0 -15000\nv 15000 0 15000\nf 1 2 3\n")
        local area,cells=0,0
        for _,batches in pairs(data) do
            cells=cells+1
            for _,batch in ipairs(batches) do
                for i=1,#batch,3 do
                    local a,b,c=batch[i].pos,batch[i+1].pos,batch[i+2].pos
                    for _,p in ipairs({a,b,c}) do
                        for axis=1,3 do if math.abs(p[axis])>10000.0001 then return false end end
                    end
                    area=area+(b-a):Cross(c-a):Length()/2
                end
            end
        end
        return cells==6 and math.abs(area-450000000)<1,("cells=%d area=%.3f"):format(cells,area)
    end)
    local function loadObj(e,text,mode)
        e.file={Read=function(path) if path:find(".obj",1,true) then return text end end}
        e.render={GetLightColor=vec}
        e.CreateMaterial=noop
        loadModule(e,"infmap/sh_inf_obj")
        e.InfMap.parse_obj("fixture",matrix,mode)
        for _=1,60 do
            if not e.hooks.infmap_parsefixture then return end
            e.hooks.infmap_parsefixture()
        end
        error("OBJ fixture did not finish")
    end
    check("OBJ render splits before the limit and releases both meshes",function()
        local e,built,destroyed=realm(false),{},0
        e.Mesh=function() return {
            BuildFromTriangles=function(_,v) built[#built+1]=#v end,
            Destroy=function() destroyed=destroyed+1 end
        } end
        loadObj(e,vertices..("f 1 2 3\n"):rep(21846),1)
        e.InfMap.clear_parsed_objects()
        return #built==2 and built[1]==65535 and built[2]==3 and destroyed==2,table.concat(built,",")
    end)

    local function meshFixture(server,kind)
        local e=realm(server)
        e.render,e.cam={},{}
        e.MOVETYPE_NONE,e.MOVETYPE_VPHYSICS,e.SOLID_VPHYSICS=0,6,6
        e.FVPHYSICS_CONSTRAINT_STATIC="constraint_static"
        e.FVPHYSICS_NO_SELF_COLLISIONS="no_self_collisions"
        e.FVPHYSICS_NO_PLAYER_PICKUP="no_player_pickup"
        e.time,e.queue,e.logs,e.created=0,{},{},{}
        e.CurTime=function() return e.time end
        e.ErrorNoHalt=function(msg) e.logs[#e.logs+1]=msg end
        e.timer.Simple=function(_,fn) e.queue[#e.queue+1]=fn end
        e.flush=function()
            local q=e.queue
            e.time,e.queue=e.time+5,{}
            for _,fn in ipairs(q) do fn() end
        end
        e.hook.Run=function(event,...)
            for _,fn in pairs(e.events[event] or {}) do fn(...) end
        end
        e.SafeRemoveEntity=function(v) if e.IsValid(v) then v.marked=true end end
        e.remove=function(v)
            v.marked=true
            e.hook.Run("EntityRemoved",v)
            v.invalid=true
        end
        loadModule(e,"infmap/sh_inf_networking")
        loadModule(e,"entities/"..kind)
        e.ents.Create=function(class)
            if e.failure=="create" then return nil end
            local v=e.entity()
            e.created[#e.created+1]=v
            v.class,v.CHUNK_OFFSET=class,nil
            for k,f in pairs(e.ENT) do v[k]=f end
            function v:NetworkVar(_,_,name)
                self["Get"..name]=function(x) return x[name] end
                self["Set"..name]=function(x,value) x[name]=value end
            end
            v.NetworkVarNotify=noop
            v:SetupDataTables()
            function v:SetSolid(solid) self.solidType=solid end
            function v:SetMoveType(mode) self.moveType=mode end
            function v:EnableCustomCollisions(b) self.customMesh=b end
            if server then function v:SetUnFreezable(b) self.unfreezable=b end end
            v.DrawShadow=noop
            v.SetRenderMode,v.AddSolidFlags,v.AddFlags=noop,noop,noop
            function v:SetNoDraw(b) self.hidden=b end
            function v:SetNotSolid(b) self.disabled=b end
            function v:Spawn() self:Initialize() if e.failure=="pending" then self.marked=true end end
            function v:PhysicsDestroy() self.geometry,self.body=nil,nil end
            function v:PhysicsFromMesh(verts)
                self.builds=(self.builds or 0)+1
                if e.failure=="mesh" then return nil end
                self.geometry=verts
                self.body={flags={},SetMass=noop}
                function self.body:EnableMotion(b) self.motion=b end
                function self.body:AddGameFlag(flag) self.flags[flag]=true end
                return true
            end
            function v:GetPhysicsObject()
                if e.failure=="body" then return {invalid=true} end
                return self.body
            end
            return v
        end
        return e
    end

    -- Source's wheel filter checks the entity move type. The mesh must still
    -- be immobile and the addon must veto contacts across chunk boundaries.
    for _,kind in ipairs({"infmap_terrain_collider","infmap_planet","infmap_obj_collider"}) do
        for _,server in ipairs({true,false}) do
            local label=server and "server" or "client"
            check(kind.." "..label.." uses frozen VPhysics and filters vehicle contacts",function()
                local e=meshFixture(server,kind)
                loadModule(e,"infmap/sh_inf_chunks")
                loadModule(e,"infmap/gm_infmap/sh_collider_functions")
                local mesh,jeep=e.ents.Create(kind),e.entity()
                jeep.class,jeep.IsVehicle="prop_vehicle_jeep",yes
                local chunk=vec(1)
                e.ply.CHUNK_OFFSET=chunk
                e.InfMap.set_chunk_collision(mesh,chunk)
                local verts={{pos=vec()},{pos=vec(100)},{pos=vec(0,100)}}
                if kind=="infmap_obj_collider" then
                    e.InfMap.parsed_collision_data={[e.InfMap.ezcoord(chunk)]={verts}}
                    mesh:SetBatchID(1)
                elseif kind=="infmap_planet" then
                    mesh:SetPlanetRadius(1125)
                    mesh.RENDER_MESH={} -- Only exercise the physics build.
                else
                    e.InfMap.height_function=function() return 0 end
                end
                mesh:Spawn()
                if server and kind=="infmap_obj_collider" then mesh:UpdateCollision(verts) end
                local body=mesh:GetPhysicsObject()
                if not body or #mesh.geometry<3 or mesh.disabled then return false,"missing mesh" end
                if mesh.moveType~=e.MOVETYPE_VPHYSICS or mesh.solidType~=e.SOLID_VPHYSICS
                    or not mesh.customMesh or body.motion~=false
                    or not body.flags[e.FVPHYSICS_NO_SELF_COLLISIONS]
                    or not body.flags[e.FVPHYSICS_CONSTRAINT_STATIC] then return false,"physics setup" end
                if (server and not mesh.unfreezable) or not body.flags[e.FVPHYSICS_NO_PLAYER_PICKUP]
                    or e.hooks.infinite_chunkclone_pickup(e.ply,mesh)~=false then return false,"pickup protection" end
                local collide=e.hooks.infinite_shouldcollide
                if not mesh:GetCustomCollisionCheck() or collide(jeep,mesh)~=false
                    or collide(mesh,jeep)~=false then return false,"adjacent chunk" end
                e.InfMap.set_chunk_collision(jeep,chunk)
                return collide(jeep,mesh)==nil and collide(mesh,jeep)==nil
            end)
        end
    end

    local function colliderFixture(server)
        local e=meshFixture(server,"infmap_obj_collider")
        if server then loadObj(e,vertices..("f 1 2 3\n"):rep(2501),2) else e.InfMap.parsed_collision_data={} end
        return e
    end
    check("OBJ repeat membership, partial batch removal and last-occupant cleanup",function()
        local e=colliderFixture(true)
        local a,b=e.entity(),e.entity()
        e.InfMap.prop_update_chunk(a,vec())
        local list=e.InfMap.parsed_objects[key]
        local first,second=list[1],list[2]
        if first.hidden or second.hidden or first:GetBatchID()~=1 or second:GetBatchID()~=2 then return false end
        if #first.geometry~=7500 or #second.geometry~=3 then return false end
        e.InfMap.prop_update_chunk(a,vec())
        if e.InfMap.parsed_objects[key]~=list or #e.created~=2 then return false end
        e.InfMap.prop_update_chunk(b,vec())
        e.remove(first)
        e.flush()
        if not list[1] or list[1]==first or list[1]:GetBatchID()~=1 or list[2]~=second then return false end
        e.InfMap.prop_update_chunk(a,vec(1))
        if e.InfMap.parsed_objects[key]~=list or list[1].marked then return false end
        e.remove(second)
        e.remove(b)
        e.flush()
        return not e.InfMap.parsed_objects[key] and list[1].marked and #e.created==3
    end)
    check("OBJ preserves a replacement created inside a chunk callback",function()
        local e=colliderFixture(true)
        local first,second=e.entity(),e.entity()
        local original
        e.hook.Add("PropUpdateChunk","other_addon",function(ent,chunk)
            if ent:GetClass()~="infmap_obj_collider" or original then return end
            original=ent
            e.InfMap.prop_update_chunk(second,chunk)
            ent.marked=true
        end)
        e.InfMap.prop_update_chunk(first,vec())
        local list=e.InfMap.parsed_objects[key]
        local replacement=list[1]
        e.flush()
        return original and original.marked and replacement and replacement~=original
            and list[1]==replacement and not replacement.marked and #e.created==3
    end)
    check("OBJ failed physics always leaves its body unused",function()
        local e=colliderFixture(false)
        local v=e.ents.Create("infmap_obj_collider")
        if v:UpdateCollision(nil) or v:UpdateCollision({{}, {}}) or v.builds then return false end
        for _,failure in ipairs({"mesh","body"}) do
            e.failure=failure
            if v:UpdateCollision({{},{},{}}) then return false end
        end
        return true
    end)
    check("OBJ suppresses builds on a collider removed during spawn",function()
        local e=colliderFixture(true)
        e.failure="pending"
        e.InfMap.prop_update_chunk(e.entity(),vec())
        for _,v in ipairs(e.created) do if v.builds then return false end end
        return not next(e.InfMap.parsed_objects[key] or {})
    end)
    for _,failure in ipairs({"create","mesh","body"}) do
        check("OBJ missing server batch recovers after transient "..failure.." failure",function()
            local e=colliderFixture(true)
            local occupant=e.entity()
            e.failure=failure
            e.InfMap.prop_update_chunk(occupant,vec())
            local initial=e.InfMap.parsed_objects[key] or {}
            if next(initial) or #e.queue==0 then return false end
            e.failure=nil
            e.flush()
            e.InfMap.prop_update_chunk(occupant,vec())
            local batches=e.InfMap.parsed_objects[key] or {}
            return batches[1] and batches[2] and not batches[1].marked and not batches[2].marked
        end)
    end
    check("OBJ permanent server failure logs once and stops retrying",function()
        local e=colliderFixture(true)
        e.failure="mesh"
        e.InfMap.prop_update_chunk(e.entity(),vec())
        for _=1,5 do e.flush() end
        return #e.logs==1 and #e.queue==0 and #e.created==4 and not next(e.InfMap.parsed_objects[key] or {})
    end)
    check("OBJ pending retry cancels after last occupant leaves",function()
        local e=colliderFixture(true)
        local p=e.entity()
        e.failure="mesh"
        e.InfMap.prop_update_chunk(p,vec())
        e.remove(p)
        e.failure=nil
        e.flush()
        return #e.created==2 and not e.InfMap.parsed_objects[key]
    end)
    check("OBJ client accepts late batch IDs, drops replaced geometry and toggles solidity",function()
        local e=colliderFixture(false)
        local v=e.ents.Create("infmap_obj_collider")
        v:Initialize()
        if not v.disabled then return false end
        v.CHUNK_OFFSET=vec()
        v:RefreshBatch()
        local batches={{{},{},{}},{{},{},{}}}
        e.InfMap.parsed_collision_data[key]=batches
        v:SetBatchID(2)
        v:RefreshBatch()
        if v.geometry~=batches[2] or v.disabled then return false end
        e.ply.CHUNK_OFFSET=vec(1)
        v:RefreshBatch()
        if not v.disabled then return false end
        e.InfMap.parsed_collision_data[key]=nil
        v:RefreshBatch()
        return not v.geometry and v.disabled
    end)
    check("OBJ permanent client failure logs once and keeps collision disabled",function()
        local e=colliderFixture(false)
        local v=e.ents.Create("infmap_obj_collider")
        v.CHUNK_OFFSET=vec()
        v:SetBatchID(1)
        e.InfMap.parsed_collision_data[key]={{{},{},{}}}
        e.failure="mesh"
        for _=1,5 do e.flush() v:RefreshBatch() end
        return v.disabled and #e.logs==1 and v.builds==2
    end)
    check("OBJ client retries a transient mesh failure with unchanged geometry",function()
        local e=colliderFixture(false)
        local v=e.ents.Create("infmap_obj_collider")
        v.CHUNK_OFFSET=vec()
        v:SetBatchID(1)
        e.InfMap.parsed_collision_data[key]={{{},{},{}}}
        e.failure="mesh"
        v:RefreshBatch()
        if not v.disabled or v.builds~=1 then return false end
        e.failure=nil
        e.flush()
        v:RefreshBatch()
        return not v.disabled and v.geometry==e.InfMap.parsed_collision_data[key][1]
    end)
end
end

check("Cloud opacity rounds down, merges equal spans and flushes the last pixel", function()
    local e = generationClient()
    -- Cancel the layer bias so each requested opacity comes from the detail sample.
    local values = {[0]=-2, 0, 0.75, 1, 1.75, 254.75, 255, 256, [511]=128.5}
    e.InfMap.simplex.Noise2D = function(x)
        return (values[math.floor(x*7+0.5)] or 0)/128 - 1
    end
    e.InfMap.simplex.Noise3D = function(_, _, z) return math.floor(z*50+0.5)*0.015 end
    local spans, alpha = {}, nil
    e.surface.SetDrawColor = function(_, _, _, a) alpha=a end
    e.surface.DrawRect = function(x, y, width, height)
        assert(y==0 and height==1)
        spans[#spans+1] = ("%d/%d/%d"):format(x, width, alpha)
    end
    e.hooks.infmap_clouds(false, false)
    -- Each entry encodes the starting X, span width and alpha of a draw call.
    local expected = "3/2/1 5/1/254 6/2/255 511/1/128"
    return table.concat(spans, " ") == string.rep(expected, 10, " ")
end)

check("Remote projections track changes and isolate saved bounds from callers",function()
    local e=realm(false)
    e.Angle=function() return 0 end
    e.CreateClientConVar=function() return {GetBool=no} end
    e.render={}
    loadModule(e,"infmap/cl_inf_chunks")
    local prop=e.entity(vec(-9400),vec(1))
    local eye=vec(7000)
    local angle, calls=0,0
    prop.GetAngles=function() return angle end
    prop.RenderOverride=noop
    prop.RENDER_BOUNDS={vec(-10),vec(10)}
    prop.GetRotatedAABB=function(_,a,b) return a*2,b*2 end
    e.InfMap.all_ents={prop}
    local render=e.events.RenderScene["!infinite_update_visbounds"]
    local function frame()
        local direction=e.InfMap.unlocalize_vector(prop.pos,prop.CHUNK_OFFSET-e.ply.CHUNK_OFFSET)-eye
        local scale=math.min(1,3192/math.max(direction:Length(),1))
        local center=eye+direction*scale
        local extent=angle==0 and 1 or 2
        local lo=center+prop.RENDER_BOUNDS[1]*extent*scale
        local hi=center+prop.RENDER_BOUNDS[2]*extent*scale
        local before=calls
        function prop:SetRenderBoundsWS(a,b)
            assert(a==lo and b==hi)
            calls=calls+1
            -- A render override may change either argument in place.
            a[1],b[2]=0,10
        end
        render(eye)
        assert(calls==before+1)
    end
    for i=1,5 do frame() end
    prop.RENDER_BOUNDS[1][2]=-15
    frame()
    prop.RENDER_BOUNDS[2][3]=23
    frame()
    eye[1]=6800
    frame() frame() frame()
    prop.pos[2]=800
    frame() frame() frame()
    angle=1
    frame()
    angle=0
    prop.CHUNK_OFFSET[1]=2
    frame()
    e.ply.CHUNK_OFFSET[1]=1
    frame()
    return true
end)

check("Underwater fire is extinguished even on sleeping props",function()
    local e=realm(true)
    loadModule(e,"infmap/gm_infmap/sh_terrain_water")
    local prop=e.entity()
    local extinguished=0
    prop.GetPhysicsObject=function() return {IsAsleep=yes} end
    prop.Extinguish=function() extinguished=extinguished+1 end
    e.ents.FindByClass=function() return {prop} end
    local tick=e.events.Think.infmap_water_buoyancy
    for _,burning in ipairs({false,true}) do
        prop.IsOnFire=burning and yes or no
        for _,height in ipairs({-4999,-5000,-5001}) do
            prop.pos[3]=height
            tick()
            assert(extinguished==((burning and height < -5000) and 1 or 0))
        end
    end
    return true
end)

do
    local function viewFixture()
        local e=realm(false)
        local p=e.ply
        e.frame,e.dt,e.mode=0,.01,2
        e.MOVETYPE_WALK,e.MOVETYPE_NOCLIP=2,8
        e.FrameNumber=function() return e.frame end
        e.FrameTime=function() return e.dt end
        e.engine={TickInterval=function() return .015 end}
        e.GetViewEntity=function() return e.external or p end
        e.EyePos=function() return e.eye end
        p.GetMoveType=function() return e.mode end
        p.GetVelocity=function() return e.velocity end
        p.InVehicle=function() return e.car~=nil end
        p.GetVehicle=function() return e.car end
        p.Alive=yes
        e.util.TraceHull=function() return {Hit=e.blocked} end
        e.cam={Start3D=function(pos) e.camera=pos end,End3D=function() e.camera=nil end}
        loadModule(e,"infmap/cl_inf_view")
        function e.view(x,chunk,duplicate)
            if not duplicate then e.frame=e.frame+1 end
            p.CHUNK_OFFSET=vec(chunk)
            local eye=vec(x)
            function eye:Add(v) for axis=1,3 do self[axis]=self[axis]+v[axis] end end
            if e.car then
                e.car.pos,e.car.CHUNK_OFFSET=vec(x),vec(chunk)
                assert(e.events.CalcVehicleView.infmap_vehicle_view(e.car,p,{origin=eye})==nil)
            else
                assert(e.events.CalcView.infmap_seam_view(p,eye)==nil)
            end
            e.eye=eye
            return eye[1]
        end
        return e
    end

    check("Walk and noclip bridge a seam once per frame and release on reversal",function()
        for _,sign in ipairs({1,-1}) do
            local e=viewFixture()
            e.mode=sign==1 and e.MOVETYPE_WALK or e.MOVETYPE_NOCLIP
            e.velocity=vec(sign*200)
            e.view(sign*9998,0)
            assert(e.view(-sign*9996,sign)==-sign*10000)
            assert(e.view(-sign*9996,sign,true)==-sign*10000)
            assert(e.view(-sign*9996,sign)==-sign*9998)
            e.velocity=-e.velocity
            assert(e.view(-sign*9999,sign)==-sign*9999)
        end
        return true
    end)

    check("View correction ignores teleports, frame gaps and external cameras",function()
        for _,cause in ipairs({"gap","external","mode","teleport","distance"}) do
            local e=viewFixture()
            e.velocity=vec(200)
            e.view(9998,0)
            if cause=="gap" then e.frame=e.frame+1 end
            if cause=="external" then e.external={} end
            if cause=="mode" then e.mode=e.MOVETYPE_NOCLIP end
            local x=cause=="distance" and -9900 or -9996
            assert(e.view(x,cause=="teleport" and 2 or 1)==x,cause)
        end
        return true
    end)

    local function carFixture()
        local e=viewFixture()
        local car=e.entity()
        e.car,car.class=car,"prop_vehicle_jeep"
        car.GetNoDraw,car.GetThirdPersonMode=no,no
        car.DrawModel=function() e.drawn=e.camera end
        e.view(9940,0)
        e.view(9944,0)
        return e,car,e.events.RenderScene.infmap_vehicle_view,e.events.PostRender.infmap_vehicle_view
    end

    check("First-person cockpit stays aligned and only its own override is cleared",function()
        local e,car,render,finish=carFixture()
        assert(e.view(-9992,1)==-10052 and e.view(-9992,1,true)==-10052)
        render(vec())
        assert(not car.RenderOverride)
        render(e.eye)
        car:RenderOverride()
        assert(e.drawn==vec(-9992) and not e.camera)
        finish()
        assert(not car.RenderOverride)
        e.view(-9992,1)
        render(e.eye)
        assert(car.RenderOverride)
        car.RenderOverride=noop
        finish()
        return car.RenderOverride==noop
    end)

    check("Vehicle view absorbs the interpolation restart and releases on a real reversal",function()
        local e=carFixture()
        -- At 400 units/s and 100 FPS the view should advance four units per frame.
        local prev=9944-20000
        for i=1,14 do
            local x=e.view(-9992,1)
            assert(math.abs(x-prev-4)<0.0001)
            prev=x
        end
        for _,raw in ipairs({-9962,-9969,-9971}) do
            local x=e.view(raw,1)
            assert(math.abs(x-prev-4)<0.0001)
            prev=x
        end
        return e.view(-9976,1)==-9976
    end)

    check("Vehicle view skips obstructed paths, third person, custom models and stale frames",function()
        for _,cause in ipairs({"blocked","third","override","other","stale","changed"}) do
            local e,car,render,finish=carFixture()
            if cause=="blocked" then e.blocked=true end
            if cause=="third" then car.GetThirdPersonMode=yes end
            if cause=="override" then car.RenderOverride=noop end
            if cause=="other" then car.class="prop_vehicle_prisoner_pod" end
            local pos=e.view(-9992,1)
            if cause=="stale" then e.frame=e.frame+1
            elseif cause=="changed" then e.car=e.entity()
            else assert(pos==-9992,cause) end
            render(e.eye)
            assert(car.RenderOverride==(cause=="override" and noop or nil),cause)
            finish()
        end
        return true
    end)
end

do
    local function airboatFixture()
        local e=realm(true)
        local chunk=vec(2,-1,0)
        local boat=e.entity(vec(3000,1500,-15),chunk)
        boat.class,boat.VehicleName="prop_vehicle_airboat","Airboat"
        boat.GetModel=function() return "models/airboat.mdl" end
        boat.GetPhysicsObject=function() return {IsMotionEnabled=yes} end
        e.InfMap.water_height=-5000
        e.InfMap.disable_pickup.infmap_terrain_collider=true
        e.ground=e.entity(vec(),chunk)
        e.ground.class="infmap_terrain_collider"
        e.InfMap.TraceLine=function(t)
            e.traced=true
            assert(not t.filter(boat) and t.filter(e.ground))
            return {Hit=true,Entity=e.ground,HitPos=vec(3000,1500,e.floor or -15),
                HitNormal=e.normal or vec(0,0,1),StartSolid=e.blocked}
        end
        local deferred
        e.timer.Simple=function(delay,fn) assert(delay==0) deferred=fn end
        local function spawn(after)
            local handlers=e.events.PlayerSpawnedVehicle or {}
            if handlers.infmap_airboat_clearance then handlers.infmap_airboat_clearance(e.ply,boat) end
            if after then after(boat) end
            if deferred then deferred() end
        end
        return e,boat,spawn
    end
    check("Stock airboat clears dry InfMap ground in a remote chunk",function()
        local e,boat,spawn=airboatFixture()
        spawn()
        return e.traced and boat:GetPos()==vec(43000,-18500,-10) and boat.CHUNK_OFFSET==vec(2,-1)
    end)
    check("Airboat clearance preserves water, non-ground hits and existing clearance",function()
        for _,case in ipairs({"water","underwater","prop","wall","blocked","raised"}) do
            local e,boat,spawn=airboatFixture()
            if case=="water" then boat.pos[3]=-5000 e.floor=-5000 end
            if case=="underwater" then boat.pos[3]=-5050 e.floor=-5050 end
            if case=="prop" then e.ground.class="prop_physics" end
            if case=="wall" then e.normal=vec(0,1,0) end
            if case=="blocked" then e.blocked=true end
            if case=="raised" then boat.pos[3]=-10 end
            local origin=boat:GetPos()
            spawn()
            assert(boat:GetPos()==origin,case)
        end
        return true
    end)
    check("Airboat clearance leaves other vehicles, pastes and changed placements alone",function()
        for _,case in ipairs({"jeep","custom","model","dupe","moved","removed","parent","held","frozen"}) do
            local e,boat,spawn=airboatFixture()
            if case=="jeep" then boat.class="prop_vehicle_jeep" end
            if case=="custom" then boat.VehicleName="Other" end
            if case=="model" then boat.GetModel=function() return "other.mdl" end end
            spawn(function(b)
                if case=="dupe" then b.PhysicsObjects={} end
                if case=="moved" then b.pos=vec(100) end
                if case=="removed" then b.invalid=true end
                if case=="parent" then b.GetParent=function() return e.ply end end
                if case=="held" then b.IsPlayerHolding=yes end
                if case=="frozen" then b.GetPhysicsObject=function() return {IsMotionEnabled=no} end end
            end)
            assert(not e.traced,case)
        end
        return true
    end)
end

do
    local function ragdollFixture()
        local e=realm(false)
        e.CreateClientConVar=function() return {GetBool=no} end
        e.EyePos=function() return vec(9840) end
        e.EyeAngles=function() return {Forward=function() return vec(1) end} end
        e.cam={Start3D=function(pos) e.camera=pos end, End3D=function() e.camera=nil end}
        e.render={}
        loadModule(e,"infmap/sh_inf_networking")
        loadModule(e,"infmap/cl_inf_chunks")
        local rag=e.entity(vec(-9700),vec(1))
        rag.class="prop_ragdoll"
        rag.GetNoDraw,rag.IsDormant=no,no
        rag.InfMap_WorldSpaceCenter=function(self) return self.pos end
        rag.GetRenderBounds,rag.SetRenderBoundsWS=error,error
        e.draws=0
        function rag:DrawModel()
            assert(e.camera==vec(-10160))
            e.draws=e.draws+1
        end
        return e,rag,e.events.PreDrawOpaqueRenderables.infinite_player_render,
            e.events.PostDrawOpaqueRenderables.infinite_player_render
    end

    check("Ragdolls draw once across seams with live poses and a 2D skybox",function()
        local e,rag,pre,post=ragdollFixture()
        e.InfMap.prop_update_chunk(rag,vec(1))
        for i=1,3 do
            rag.pos[1]=-9700+25*i
            e.events.RenderScene["!infinite_update_visbounds"](e.EyePos())
            pre()
            if i==2 then rag:RenderOverride() end
            post(false,true,false)
            assert(e.draws==i and not e.camera)
        end
        e.InfMap.prop_update_chunk(rag,vec())
        pre() post(false,true,false)
        return e.draws==3 and not rag.RenderOverride and not rag.RENDER_BOUNDS
    end)

    check("Ragdoll fallback respects render passes, visibility, overrides and removal",function()
        local e,rag,pre,post=ragdollFixture()
        local old=function(self) self:DrawModel() end
        rag.RenderOverride=old
        e.InfMap.prop_update_chunk(rag,vec(1))
        pre() post(true,false,false) post(false,true,true)
        rag.GetNoDraw=yes
        post()
        rag.GetNoDraw,rag.IsDormant=no,yes
        post()
        rag.IsDormant=no
        e.EyePos=function() return vec(10500) end
        post()
        assert(e.draws==0)
        e.EyePos=function() return vec(9840) end
        post()
        assert(e.draws==1)
        e.InfMap.prop_update_chunk(rag,vec(101))
        pre() post()
        e.InfMap.prop_update_chunk(rag,vec())
        assert(rag.RenderOverride==old)
        e.InfMap.prop_update_chunk(rag,vec(1))
        rag.invalid=true
        pre() post()
        return e.draws==1
    end)

    check("Failed ragdoll overrides release the camera and restore only their own callback",function()
        local e,rag,pre,post=ragdollFixture()
        local replace=false
        e.ErrorNoHalt=function(err) e.report=err end
        rag.RenderOverride=function(self)
            assert(not self.RenderOverride)
            if replace then self.RenderOverride=noop end
            error("test failure")
        end
        e.InfMap.prop_update_chunk(rag,vec(1))
        local wrapper=rag.RenderOverride
        pre() post()
        assert(e.report:find("test failure") and not e.camera and rag.RenderOverride==wrapper)
        replace,e.report=true,nil
        pre() post()
        return e.report:find("test failure") and not e.camera and rag.RenderOverride==noop
    end)
end

print(("%d checks, %d passed, %d failed, %d test errors"):format(n,n-failed-errors,failed,errors))
os.exit(errors>0 and 2 or failed>0 and 1 or 0)
