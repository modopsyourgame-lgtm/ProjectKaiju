--!nonstrict
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3
local Geometry = {}

function Geometry.bounds(parts, rotation)
	local low, high = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
	local edges = {}
	for _, part in parts do
		local frame = rotation * part.CFrame
		local half = part.Size * 0.5
		local position = frame.Position
		local right, up, back = frame.RightVector, frame.UpVector, -frame.LookVector
		local center = { position.X, position.Y, position.Z }
		local extent = {
			math.abs(right.X) * half.X + math.abs(up.X) * half.Y + math.abs(back.X) * half.Z,
			math.abs(right.Y) * half.X + math.abs(up.Y) * half.Y + math.abs(back.Y) * half.Z,
			math.abs(right.Z) * half.X + math.abs(up.Z) * half.Y + math.abs(back.Z) * half.Z,
		}
		for axis = 1, 3 do
			local a, b = center[axis] - extent[axis], center[axis] + extent[axis]
			if a < low[axis] then
				low[axis] = a
				edges[axis] = part
			end
			if b > high[axis] then
				high[axis] = b
				edges[axis + 3] = part
			end
		end
	end
	return Vector3.new(table.unpack(low)), Vector3.new(table.unpack(high)), edges
end

function Geometry.parts(model)
	local parts = {}
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			table.insert(parts, descendant)
		end
	end
	return parts
end

local function appearanceKey(part)
	local color = part.Color
	return table.concat({ part.Material.Name, color.R, color.G, color.B, part.Transparency, part.Reflectance }, ":")
end

function Geometry.prune(parts, limit, config)
	if #parts <= limit then
		return 0
	end
	local low, high, edges = Geometry.bounds(parts, roblox.CFrame.identity)
	local size = high - low
	local maxExtent = math.max(size.X, size.Y, size.Z) * config.MaxRelativeExtent
	local maxVolume = size.X * size.Y * size.Z * config.MaxVolumeRatio
	local counts, candidates = {}, {}
	for index, part in parts do
		local key = appearanceKey(part)
		counts[key] = (counts[key] or 0) + 1
		local dimensions = part.Size
		local volume = dimensions.X * dimensions.Y * dimensions.Z
		if
			volume <= maxVolume
			and math.max(dimensions.X, dimensions.Y, dimensions.Z) <= maxExtent
			and table.find(edges, part) == nil
			and part.Name ~= "Window"
		then
			table.insert(candidates, { Part = part, Key = key, Volume = volume, Index = index })
		end
	end
	table.sort(candidates, function(a, b)
		return a.Volume < b.Volume or (a.Volume == b.Volume and a.Index < b.Index)
	end)
	local remove = {}
	for _, candidate in candidates do
		if counts[candidate.Key] > 1 then
			counts[candidate.Key] -= 1
			table.insert(remove, candidate.Part)
			if #parts - #remove == limit then
				for _, part in remove do
					part:Destroy()
				end
				return #remove
			end
		end
	end
	return nil, #parts - #remove
end

return Geometry
