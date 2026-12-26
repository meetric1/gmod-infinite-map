-- Exercise Wiremod’s real extension preprocessor in Lua 5.4 with a mock E2 context.
local path = "lua/entities/gmod_wire_expression2/core/custom/"
local core = assert(arg[1], "Pass the path to a Wiremod checkout") .. "/lua/entities/gmod_wire_expression2/core/"
local function read(file)
    local f=assert(io.open(file))
    local contents=f:read("a")
    f:close()
    return contents
end
local cost,fn
function string:Split(sep)
    local items={}
    for item in self:gmatch("[^"..sep.."]+") do items[#items+1]=item end
    return items
end
WireLib={Trim=function(s) return s:match("^%s*(.-)%s*$") end}
E2Lib={RegisterExtension=function(name,enabled) assert(name=="InfMapCore" and enabled) end}
wire_expression_types={}
function __e2setcost(n) cost=n end
function __e2getcost() return cost end
function registerFunction(name,sig,ret,func,n)
    assert(name=="getInfMapHeight" and sig=="v" and ret=="n" and n==10)
    fn=func
end
dofile(core.."extpp.lua")
local pp=E2Lib.ExtPP
pp.Init()
pp.Pass1(read(core.."vector.lua"))
local raw=read(path.."infmap.lua")
pp.Pass1(raw)
local compiled=assert(pp.Pass2(raw,"infmap.lua"))
assert(load(compiled,"infmap.lua"))()
local self={throw=function(self,msg,fallback) assert(msg:find("height function")) if self.strict then error(msg) end return fallback end}
local function evaluate() return fn(self,{{10000,-20000,100}},{"v"}) end
InfMap={chunk_size=10000,height_function=function(x,y) assert(x==0.5 and y==-1) return -128 end}
assert(evaluate()==-128)
for i=1,2 do
    InfMap=i==1 and {chunk_size=10000} or nil
    self.strict=false assert(evaluate()==0)
    self.strict=true assert(not pcall(evaluate))
end
E2Helper={Descriptions={}}
dofile(path.."cl_infmap.lua")
assert(E2Helper.Descriptions["getInfMapHeight(v)"]:find("terrain"))
print("Wiremod ExtPP compile, registration, gm_infmap coordinates, custom & unsupported maps, client help passed")
