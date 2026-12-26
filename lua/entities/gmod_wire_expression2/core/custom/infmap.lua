if E2Lib == nil then return end

E2Lib.RegisterExtension("InfMapCore", true)

__e2setcost(10)
e2function number getInfMapHeight(vector pos)
	if not InfMap or not InfMap.height_function or not InfMap.chunk_size or InfMap.chunk_size <= 0 then
		return self:throw("This map has no InfMap terrain height function", 0)
	end
	local stride = InfMap.chunk_size * 2
	return InfMap.height_function(pos[1] / stride, pos[2] / stride)
end
