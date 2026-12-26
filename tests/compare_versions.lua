-- Run with Lua 5.4 from the addon root. The argument is the baseline checkout.
local baseline = assert(arg[1], "Pass a baseline checkout directory")
local function module(root, name, env)
    local path = root .. "/lua/" .. name .. ".lua"
    local file = assert(io.open(path))
    local source = file:read("a")
    file:close()
    if name == "autorun/!!inf_init" then
        -- The pre-refactor loader uses these two GLua extensions.
        source = source:gsub("//[^\n]*", ""):gsub("!=", "~=")
    end
    return assert(load(source, "@" .. path, "t", setmetatable(env, {__index = _G})))()
end

-- Record the actual calls, including their order. Mixed case, unrelated map
-- folders and a file without a realm prefix exercise the dispatch rules.
local function loader(root, server, map)
    local calls = {}
    local function record(kind)
        return function(path)
            calls[#calls + 1] = kind .. " " .. (path or "")
        end
    end
    local function find(path, realm)
        assert(realm == "LUA")
        record("find")(path)
        if path == "infmap/*" then
            return {"cl_ui.lua", "sh_base.lua", "SV_game.lua", "extra.lua"},
                   {"other_map", "GM_infmap", "gm_infmap_custom"}
        end
        return {"CL_map.lua", "sv_map.lua", "sh_map.lua"}, {}
    end
    local env = {
        CLIENT = not server, SERVER = server,
        game = {GetMap = function() return map end},
        string = setmetatable({Explode = function(separator, text)
            assert(separator == "_")
            local parts = {}
            for part in (text .. "_"):gmatch("(.-)_") do parts[#parts + 1] = part end
            return parts
        end}, {__index = string}),
        math = setmetatable({pow = function(x, y) return x^y end}, {__index = math}),
        file = {Find = find}, resource = {AddWorkshop = record("workshop")},
        AddCSLuaFile = record("send"), include = record("include"),
        Vector = function() return 1 end
    }
    module(root, "autorun/!!inf_init", env)
    if env.InfMap then
        assert(env.InfMap.chunk_size == 10000 and env.InfMap.source_bounds == 16384)
    end
    return table.concat(calls, "\n")
end

for _, server in ipairs({true, false}) do
    for _, map in ipairs({"gm_infmap", "gm_InfMap_custom", "gm_flatgrass", "gm__infmap"}) do
        assert(loader(baseline, server, map) == loader(".", server, map),
            "Loader order changed on " .. map .. (server and " (server)" or " (client)"))
    end
end
print("PASS  Loader dispatch in both realms on four map names")

local function simplex(root)
    return module(root, "simplex", {
        AddCSLuaFile = function() end,
        bit = {band = function(a, b) return a & b end},
        unpack = table.unpack
    })
end

local previous, current = simplex(baseline), simplex(".")
local function identical(label, a, b)
    -- Include signed zero in the comparison.
    assert(string.pack("d", a) == string.pack("d", b),
        ("%s changed from %.17g to %.17g"):format(label, a, b))
end

local comparisons = 0
local function compare(name, ...)
    identical(name, previous[name](...), current[name](...))
    comparisons = comparisons + 1
end

local function sample(x, y, z, w)
    compare("Noise2D", x, y)
    compare("Noise3D", x, y, z)
    compare("Noise4D", x, y, z, w)
    local sigma = 0.125 + math.abs(w)
    compare("GBlur1D", x, sigma)
    compare("GBlur2D", x, y, sigma)
end

math.randomseed(302)
for _ = 1, 10000 do
    sample(math.random()*50 - 25, math.random()*50 - 25,
           math.random()*50 - 25, math.random()*50 - 25)
end

for _, enabled in ipairs({false, true, true, false}) do
    previous.internalCache, current.internalCache = enabled, enabled
    for _, x in ipairs({-10000, -256, -1, 0, 0.5, 255, 9999.9990234375, 10000}) do
        sample(x, x, x, x)
        sample(x, -x, 0, 1)
    end
end
print(("PASS  %d exact noise and Gaussian comparisons"):format(comparisons))

-- Cover low-byte wraparound in the doubled gradient table. Sample both
-- sides of each lattice cell, including ties between two of the three axes.
local start = comparisons
local g2, g3 = (3 - math.sqrt(3)) / 6, 1 / 6
for i = 0, 255 do
    for j = 0, 255 do
        local a, b = (i + j) * g2, (i + j + 2) * g2
        compare("Noise2D", i - a + 0.07, j - a + 0.11)
        compare("Noise2D", i + 1 - b - 0.07, j + 1 - b - 0.11)
        a, b = (i + j) * g3, (i + j + 3) * g3
        compare("Noise3D", i - a + 0.125, j - a + 0.125, -a + 0.25)
        compare("Noise3D", i + 1 - b - 0.25, j + 1 - b - 0.125, 1 - b - 0.125)
    end
end
print(("PASS  %d exact lattice comparisons"):format(comparisons - start))

local function fractal(lib, name, direction, iterations)
    local calls = {}
    local function observe(...)
        calls[#calls + 1] = string.pack("dddd", ...)
        return lib.Noise4D(...)
    end
    local args = {iterations, -1.125, 0.0625, 2.25, -3.5}
    if direction then table.insert(args, 1, direction) end
    local value = lib[name](observe, table.unpack(args))
    return value, table.concat(calls)
end

for _, name in ipairs({"FractalSum", "FractalSumAbs", "Turbulence"}) do
    for _, direction in ipairs(name == "Turbulence" and {0, 1, 2, 3} or {false}) do
        for _, iterations in ipairs({0, 1, 3, 8}) do
            local a, before = fractal(previous, name, direction, iterations)
            local b, after = fractal(current, name, direction, iterations)
            identical(name, a, b)
            assert(before == after, name .. " changed its sample coordinates or call order")
        end
    end
end
print("PASS  Fractal values and callback sequences")
