-- The terrain manager tracks occupancy for both kinds of surface.
InfMap.planet_chunk_table = InfMap.planet_chunk_table or {}

function InfMap.planet_at(chunk)
	local altitude = chunk[3]
	if altitude < 200 or altitude > 300 then return end

	local _, sector = InfMap.localize_vector(chunk, InfMap.planet_spacing / 2)
	local center, radius, kind = InfMap.planet_info(sector[1], sector[2])
	if chunk ~= center then return end
	return radius, InfMap.planet_data[kind].InsideMaterial
end
