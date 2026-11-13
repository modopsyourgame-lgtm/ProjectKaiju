--!strict
local Lod = {}

function Lod.surfaceDistance(point: { number }, size: { number }): number
	local squared = 0
	for axis = 1, 3 do
		local outside = math.max(0, math.abs(point[axis]) - size[axis] / 2)
		squared += outside * outside
	end
	return math.sqrt(squared)
end

function Lod.largest(parts: { any }, cap: number): { [any]: boolean }
	local sorted = table.clone(parts)
	table.sort(sorted, function(a, b)
		return a.Volume > b.Volume or (a.Volume == b.Volume and a.Index < b.Index)
	end)
	local selected = {}
	for i = 1, math.min(cap, #sorted) do
		selected[sorted[i].Key] = true
	end
	return selected
end

-- Reserve a colored coarse model for every streamed vehicle before upgrading nearby ones.
function Lod.select(candidates: { any }, config: any): { [any]: string }
	local sorted = table.clone(candidates)
	table.sort(sorted, function(a, b)
		return a.Distance < b.Distance or (a.Distance == b.Distance and a.Index < b.Index)
	end)
	local selected, remaining = {}, config.MaxLiveParts
	for _, item in sorted do
		if item.CoarseParts <= remaining then
			selected[item.Key] = "Coarse"
			remaining -= item.CoarseParts
		end
	end
	for _, item in sorted do
		local range = if item.Active == "Detail" then config.ExitDistance else config.EnterDistance
		local extra = item.Parts - item.CoarseParts
		if selected[item.Key] and item.Distance <= range and extra <= remaining then
			selected[item.Key] = "Detail"
			remaining -= extra
		end
	end
	return selected
end

return Lod
