--!strict
local Kaiju = {}

function Kaiju.studs(size: any, dimensions: any): number
	return size.Meters * dimensions.ReferenceHeightStuds / dimensions.ReferenceHeightMeters
end

function Kaiju.tuned(base: any, tier: number, multiplier: number): any
	local result = table.clone(base)
	if tier == 2 then
		for _, key in { "Distance", "Range", "Radius", "Duration" } do
			if result[key] then
				result[key] *= multiplier
			end
		end
	end
	return result
end

function Kaiju.canActivate(active: boolean, endsAt: number?, now: number): boolean
	return not active and (endsAt == nil or endsAt <= now)
end

return Kaiju
