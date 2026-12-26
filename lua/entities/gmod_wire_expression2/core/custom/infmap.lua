if E2Lib == nil then return end

E2Lib.RegisterExtension("InfMapCore", true)

__e2setcost(10)
e2function number getInfMapHeight(vector pos)
	-- E2 can register before the current map has initialized its terrain.
	local map = InfMap
	if not map or not map.height_function or not map.chunk_size or map.chunk_size <= 0 then
		return self:throw("This map has no InfMap terrain height function", 0)
	end
	local stride = map.chunk_size * 2
	return map.height_function(pos[1] / stride, pos[2] / stride)
end
