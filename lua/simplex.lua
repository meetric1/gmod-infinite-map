-----------------------------------------------
---Simplex Noise
-- Original Java Source: http://staffwww.itn.liu.se/~stegu/simplexnoise/simplexnoise.pdf
-- Original Author: https://raw.githubusercontent.com/weswigham/simplex/master/lua/src/simplex.lua
-----------------------------------------------

AddCSLuaFile()

local math = math
local floor, band = math.floor, bit.band
local ipairs = ipairs

local simplex = {}

simplex.DIR_X = 0
simplex.DIR_Y = 1
simplex.DIR_Z = 2
simplex.DIR_W = 3
simplex.internalCache = false


local Gradients3D = {{1,1,0},{-1,1,0},{1,-1,0},{-1,-1,0},
{1,0,1},{-1,0,1},{1,0,-1},{-1,0,-1},
{0,1,1},{0,-1,1},{0,1,-1},{0,-1,-1}}
local Gradients4D = {{0,1,1,1}, {0,1,1,-1}, {0,1,-1,1}, {0,1,-1,-1},
{0,-1,1,1}, {0,-1,1,-1}, {0,-1,-1,1}, {0,-1,-1,-1},
{1,0,1,1}, {1,0,1,-1}, {1,0,-1,1}, {1,0,-1,-1},
{-1,0,1,1}, {-1,0,1,-1}, {-1,0,-1,1}, {-1,0,-1,-1},
{1,1,0,1}, {1,1,0,-1}, {1,-1,0,1}, {1,-1,0,-1},
{-1,1,0,1}, {-1,1,0,-1}, {-1,-1,0,1}, {-1,-1,0,-1},
{1,1,1,0}, {1,1,-1,0}, {1,-1,1,0}, {1,-1,-1,0},
{-1,1,1,0}, {-1,1,-1,0}, {-1,-1,1,0}, {-1,-1,-1,0}}
local p = {151,160,137,91,90,15,
131,13,201,95,96,53,194,233,7,225,140,36,103,30,69,142,8,99,37,240,21,10,23,
190, 6,148,247,120,234,75,0,26,197,62,94,252,219,203,117,35,11,32,57,177,33,
88,237,149,56,87,174,20,125,136,171,168, 68,175,74,165,71,134,139,48,27,166,
77,146,158,231,83,111,229,122,60,211,133,230,220,105,92,41,55,46,245,40,244,
102,143,54, 65,25,63,161, 1,216,80,73,209,76,132,187,208, 89,18,169,200,196,
135,130,116,188,159,86,164,100,109,198,173,186, 3,64,52,217,226,250,124,123,
5,202,38,147,118,126,255,82,85,212,207,206,59,227,47,16,58,17,182,189,28,42,
223,183,170,213,119,248,152, 2,44,154,163, 70,221,153,101,155,167, 43,172,9,
129,22,39,253, 19,98,108,110,79,113,224,232,178,185, 112,104,218,246,97,228,
251,34,242,193,238,210,144,12,191,179,162,241, 81,51,145,235,249,14,239,107,
49,192,214, 31,181,199,106,157,184, 84,204,176,115,121,50,45,127, 4,150,254,
138,236,205,93,222,114,67,29,24,72,243,141,128,195,78,66,215,61,156,180}

-- The zero-based gradient hashes also index a doubled permutation table.
-- Duplicating the permutation lets each corner read index + 1 without wrapping.
local function zero_based(values)
	for i = 1, #values do
		values[i - 1] = values[i]
		values[i] = nil
	end
end

zero_based(Gradients3D)
zero_based(Gradients4D)

-- The last lookup in 2D and 3D selects one of the same twelve gradients.
-- Resolve it once for both halves of the permutation table.
local perm, gradient = {}, {}
for i = 1, #p do
	perm[i - 1] = p[i]
	perm[i + 255] = p[i]
	gradient[i - 1] = Gradients3D[p[i] % 12]
	gradient[i + 255] = gradient[i - 1]
end

-- The six pairwise comparisons in Noise4D select one of 24 valid rankings.
local sim = {
{0,1,2,3},{0,1,3,2},{0,0,0,0},{0,2,3,1},{0,0,0,0},{0,0,0,0},{0,0,0,0},{1,2,3,0},
{0,2,1,3},{0,0,0,0},{0,3,1,2},{0,3,2,1},{0,0,0,0},{0,0,0,0},{0,0,0,0},{1,3,2,0},
{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},
{1,2,0,3},{0,0,0,0},{1,3,0,2},{0,0,0,0},{0,0,0,0},{0,0,0,0},{2,3,0,1},{2,3,1,0},
{1,0,2,3},{1,0,3,2},{0,0,0,0},{0,0,0,0},{0,0,0,0},{2,0,3,1},{0,0,0,0},{2,1,3,0},
{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},{0,0,0,0},
{2,0,1,3},{0,0,0,0},{0,0,0,0},{0,0,0,0},{3,0,1,2},{3,0,2,1},{0,0,0,0},{3,1,2,0},
{2,1,0,3},{0,0,0,0},{0,0,0,0},{0,0,0,0},{3,1,0,2},{0,0,0,0},{3,2,0,1},{3,2,1,0}}

-- Keep the order of arithmetic fixed. The same samples drive rendering and
-- collision on both realms, including coordinates exactly on a cell boundary.
local F2, G2 = 0.5 * (math.sqrt(3.0) - 1.0), (3.0 - math.sqrt(3.0)) / 6.0
local F3, G3 = 1.0 / 3.0, 1.0 / 6.0
local F4, G4 = (math.sqrt(5.0) - 1.0) / 4.0, (5.0 - math.sqrt(5.0)) / 20.0

local G2x2, G3x2, G3x3 = 2.0 * G2, 2.0 * G3, 3.0 * G3

-- Each corner contributes a gradient dot product weighted by t^4. Keep
-- these scalar to avoid allocating a vector per corner during generation.
local function corner2(i, j, x, y)
	local t = 0.5 - x*x - y*y
	if t < 0 then return 0.0 end
	t = t * t
	local g = gradient[i + perm[j]]
	return t * t * (g[1]*x + g[2]*y)
end

local function corner3(i, j, k, x, y, z)
	local t = 0.5 - x*x - y*y - z*z
	if t < 0 then return 0.0 end
	t = t * t
	local g = gradient[i + perm[j + perm[k]]]
	return t * t * (g[1]*x + g[2]*y + g[3]*z)
end

local function corner4(index, x, y, z, w)
	local t = 0.5 - x*x - y*y - z*z - w*w
	if t < 0 then return 0.0 end
	t = t * t
	local g = Gradients4D[index]
	return t * t * (g[1]*x + g[2]*y + g[3]*z + g[4]*w)
end

local function cache_row(cache, key)
	if not cache[key] then cache[key] = {} end
	return cache[key]
end

local cache2, cache3, cache4 = {}, {}, {}

function simplex.Noise2D(x, y)
	local row = simplex.internalCache and cache_row(cache2, x)
	if row and row[y] then return row[y] end

	local s = (x + y) * F2
	local i, j = floor(x + s), floor(y + s)
	local t = (i + j) * G2
	local x0, y0 = x - (i - t), y - (j - t)

	-- Pick the middle corner of the triangle. Ties go to Y.
	local i1, j1 = 0, 1
	if x0 > y0 then i1, j1 = 1, 0 end
	local x1, y1 = x0 - i1 + G2, y0 - j1 + G2
	local x2, y2 = x0 - 1.0 + G2x2, y0 - 1.0 + G2x2

	local ii, jj = band(i, 255), band(j, 255)
	local n0 = corner2(ii, jj, x0, y0)
	local n1 = corner2(ii + i1, jj + j1, x1, y1)
	local n2 = corner2(ii + 1, jj + 1, x2, y2)
	local value = 70.0 * (n0 + n1 + n2)
	if row then row[y] = value end
	return value
end

function simplex.Noise3D(x, y, z)
	local row = simplex.internalCache and cache_row(cache_row(cache3, x), y)
	if row and row[z] then return row[z] end

	local s = (x + y + z) * F3
	local i, j, k = floor(x + s), floor(y + s), floor(z + s)
	local t = (i + j + k) * G3
	local x0, y0, z0 = x - (i - t), y - (j - t), z - (k - t)

	-- Select the two intermediate corners directly. This runs once per cloud
	-- sample, so avoid a helper call returning six offsets. Keep ties in XYZ order.
	local i1, j1, k1, i2, j2, k2
	if x0 >= y0 then
		if y0 >= z0 then
			i1, j1, k1, i2, j2, k2 = 1, 0, 0, 1, 1, 0 -- XYZ
		elseif x0 >= z0 then
			i1, j1, k1, i2, j2, k2 = 1, 0, 0, 1, 0, 1 -- XZY
		else
			i1, j1, k1, i2, j2, k2 = 0, 0, 1, 1, 0, 1 -- ZXY
		end
	elseif y0 < z0 then
		i1, j1, k1, i2, j2, k2 = 0, 0, 1, 0, 1, 1 -- ZYX
	elseif x0 < z0 then
		i1, j1, k1, i2, j2, k2 = 0, 1, 0, 0, 1, 1 -- YZX
	else
		i1, j1, k1, i2, j2, k2 = 0, 1, 0, 1, 1, 0 -- YXZ
	end

	local x1, y1, z1 = x0 - i1 + G3, y0 - j1 + G3, z0 - k1 + G3
	local x2, y2, z2 = x0 - i2 + G3x2, y0 - j2 + G3x2, z0 - k2 + G3x2
	local x3, y3, z3 = x0 - 1.0 + G3x3, y0 - 1.0 + G3x3, z0 - 1.0 + G3x3

	local ii, jj, kk = band(i, 255), band(j, 255), band(k, 255)
	local n0 = corner3(ii, jj, kk, x0, y0, z0)
	local n1 = corner3(ii + i1, jj + j1, kk + k1, x1, y1, z1)
	local n2 = corner3(ii + i2, jj + j2, kk + k2, x2, y2, z2)
	local n3 = corner3(ii + 1, jj + 1, kk + 1, x3, y3, z3)
	local value = 32.0 * (n0 + n1 + n2 + n3)
	if row then row[z] = value end
	return value
end

local function rank_index(x, y, z, w)
	return 1 + (x > y and 32 or 0) + (x > z and 16 or 0) + (y > z and 8 or 0)
		+ (x > w and 4 or 0) + (y > w and 2 or 0) + (z > w and 1 or 0)
end

local function corner_offsets(rank, threshold)
	return rank[1] >= threshold and 1 or 0, rank[2] >= threshold and 1 or 0,
		rank[3] >= threshold and 1 or 0, rank[4] >= threshold and 1 or 0
end

local function gradient4(i, j, k, l)
	return perm[i + perm[j + perm[k + perm[l]]]] % 32
end

function simplex.Noise4D(x, y, z, w)
	local row = simplex.internalCache and cache_row(cache_row(cache_row(cache4, x), y), z)
	if row and row[w] then return row[w] end

	local s = (x + y + z + w) * F4
	local i, j = floor(x + s), floor(y + s)
	local k, l = floor(z + s), floor(w + s)
	local t = (i + j + k + l) * G4
	local x0, y0 = x - (i - t), y - (j - t)
	local z0, w0 = z - (k - t), w - (l - t)

	-- Each successive corner takes one more step along the ranked axes.
	local rank = sim[rank_index(x0, y0, z0, w0)]
	local i1, j1, k1, l1 = corner_offsets(rank, 3)
	local i2, j2, k2, l2 = corner_offsets(rank, 2)
	local i3, j3, k3, l3 = corner_offsets(rank, 1)
	local x1, y1, z1, w1 = x0 - i1 + G4, y0 - j1 + G4, z0 - k1 + G4, w0 - l1 + G4
	local x2, y2, z2, w2 = x0 - i2 + 2.0*G4, y0 - j2 + 2.0*G4, z0 - k2 + 2.0*G4, w0 - l2 + 2.0*G4
	local x3, y3, z3, w3 = x0 - i3 + 3.0*G4, y0 - j3 + 3.0*G4, z0 - k3 + 3.0*G4, w0 - l3 + 3.0*G4
	local x4, y4, z4, w4 = x0 - 1.0 + 4.0*G4, y0 - 1.0 + 4.0*G4, z0 - 1.0 + 4.0*G4, w0 - 1.0 + 4.0*G4

	local ii, jj, kk, ll = band(i, 255), band(j, 255), band(k, 255), band(l, 255)
	local n0 = corner4(gradient4(ii, jj, kk, ll), x0, y0, z0, w0)
	local n1 = corner4(gradient4(ii+i1, jj+j1, kk+k1, ll+l1), x1, y1, z1, w1)
	local n2 = corner4(gradient4(ii+i2, jj+j2, kk+k2, ll+l2), x2, y2, z2, w2)
	local n3 = corner4(gradient4(ii+i3, jj+j3, kk+k3, ll+l3), x3, y3, z3, w3)
	local n4 = corner4(gradient4(ii+1, jj+1, kk+1, ll+1), x4, y4, z4, w4)
	local value = 27.0 * (n0 + n1 + n2 + n3 + n4)
	if row then row[w] = value end
	return value
end

local e = 2.71828182845904523536
local blur1, blur2 = {}, {}

function simplex.GBlur2D(x, y, stdDev)
	local row = simplex.internalCache and cache_row(cache_row(blur2, x), y)
	if row and row[stdDev] then return row[stdDev] end
	local power = ((x^2 + y^2) / (2 * stdDev^2)) * -1
	local value = (1 / (2 * math.pi * stdDev^2)) * (e^power)
	if row then row[stdDev] = value end
	return value
end

function simplex.GBlur1D(x, stdDev)
	local row = simplex.internalCache and cache_row(blur1, x)
	if row and row[stdDev] then return row[stdDev] end
	local power = (x^2 / (2 * stdDev^2)) * -1
	local value = (1 / (math.sqrt(2 * math.pi) * stdDev)) * (e^power)
	if row then row[stdDev] = value end
	return value
end

-- All three fractal helpers use the same sequence of scaled coordinates.
local function fractal(sample, iterations, absolute, ...)
	local value = sample(...)
	if absolute then value = math.abs(value) end

	local coordinates, scaled = {...}, {}
	local power = 2^iterations
	for i = 1, iterations do
		local scale = power / i
		for index, coordinate in ipairs(coordinates) do
			scaled[index] = coordinate * scale
		end
		local contribution = sample(unpack(scaled))
		if absolute then contribution = math.abs(contribution) end
		value = value + (i / power) * contribution
	end
	return value
end

function simplex.FractalSum(func, iter, ...)
	return fractal(func, iter, false, ...)
end

function simplex.FractalSumAbs(func, iter, ...)
	return fractal(func, iter, true, ...)
end

function simplex.Turbulence(func, direction, iter, ...)
	local value = fractal(func, iter, true, ...)
	local coordinates = {...}
	return math.sin(coordinates[direction + 1] + value)
end

return simplex
