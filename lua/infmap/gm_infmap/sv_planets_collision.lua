-- Only planet centers have a surface. Occupancy and retirement are shared with terrain.
InfMap.planet_chunk_table = InfMap.planet_chunk_table or {}

function InfMap.planet_at(chunk)
	if chunk[3] < 200 or chunk[3] > 300 then return end
	local _, sector = InfMap.localize_vector(chunk, InfMap.planet_spacing / 2)
	local center, radius, kind = InfMap.planet_info(sector[1], sector[2])
	if chunk == center then
		return radius, InfMap.planet_data[kind].InsideMaterial
	end
end
