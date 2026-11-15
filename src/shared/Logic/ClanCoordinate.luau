--!strict
local Coordinate = {}
local function finite(v: any): boolean
	return type(v) == "number" and v == v and math.abs(v) < math.huge
end
function Coordinate.valid(cfg: any, scale: number, x: any, y: any, z: any): boolean
	return finite(x)
		and finite(y)
		and finite(z)
		and x % 1 == 0
		and y % 1 == 0
		and z % 1 == 0
		and x >= 0
		and z >= 0
		and x < scale
		and z < scale
		and y >= cfg.MinY
		and y <= cfg.MaxY
end
function Coordinate.canShare(clan: string?, alive: boolean, distance: number, maximum: number): boolean
	return clan ~= nil and alive and finite(distance) and distance <= maximum
end
return Coordinate
