--!strict
local Upright = {}

function Upright.consensus(vectors: { { number } }, partCount: number, cfg: any): { number }?
	local minimum = math.min(cfg.MinMatches, partCount)
	if #vectors < minimum then
		return nil
	end
	local best, bestCount = nil, 0
	for _, candidate in vectors do
		local count = 0
		for _, other in vectors do
			local dot = candidate[1] * other[1] + candidate[2] * other[2] + candidate[3] * other[3]
			if dot >= cfg.UpDotTolerance then
				count += 1
			end
		end
		if count > bestCount then
			best, bestCount = candidate, count
		end
	end
	return if bestCount >= minimum and bestCount / #vectors >= cfg.ConsensusFraction then best else nil
end

function Upright.sameScale(a: { number }, b: { number }, cfg: any): boolean
	local scale = nil
	for axis = 1, 3 do
		if b[axis] <= 0 or a[axis] <= 0 then
			return false
		end
		local ratio = a[axis] / b[axis]
		if scale and math.abs(ratio / scale - 1) > cfg.ScaleTolerance then
			return false
		end
		scale = ratio
	end
	return true
end

return Upright
