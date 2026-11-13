--!strict
local Boarding = {}
export type Seat = { Role: string, Occupied: boolean }

function Boarding.choose(seats: { Seat }, role: string, current: number?): (number?, string)
	if role == "Driver" then
		for index, seat in seats do
			if seat.Role == "Driver" then
				return if seat.Occupied then nil else index, if seat.Occupied then "Occupied" else "Ok"
			end
		end
		return nil, "Invalid"
	end
	if role ~= "Passenger" then
		return nil, "Invalid"
	end
	local count = 0
	for _, seat in seats do
		if seat.Role ~= "Driver" then
			count += 1
		end
	end
	if count == 0 then
		return nil, "NoPassenger"
	end
	for offset = 1, #seats do
		local index = ((current or 0) + offset - 1) % #seats + 1
		if index ~= current and seats[index].Role ~= "Driver" and not seats[index].Occupied then
			return index, "Ok"
		end
	end
	return nil, "Full"
end

function Boarding.count(seats: { Seat }): (number, number, boolean)
	local total, free, driver = 0, 0, false
	for _, seat in seats do
		if seat.Role == "Driver" then
			driver = driver or seat.Occupied
		else
			total += 1
			if not seat.Occupied then
				free += 1
			end
		end
	end
	return total, free, driver
end

function Boarding.distance(point: { number }, size: { number }): number
	local squared = 0
	for axis = 1, 3 do
		local d = math.max(0, math.abs(point[axis]) - size[axis] / 2)
		squared += d * d
	end
	return math.sqrt(squared)
end
return Boarding
