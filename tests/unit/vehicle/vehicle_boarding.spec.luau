--!nonstrict
return function(t)
	local board = t.load("shared/Logic/VehicleBoarding")
	t.test("운전석은 하나이며 승객석은 사수석을 포함하고 빈자리부터 순회한다", function()
		local seats = {
			{ Role = "Driver", Occupied = true },
			{ Role = "Passenger", Occupied = false },
			{ Role = "Gunner", Occupied = true },
			{ Role = "Passenger", Occupied = false },
		}
		t.expect({ board.count(seats) }).toEqual({ 3, 2, true })
		t.expect({ board.choose(seats, "Driver") }).toEqual({ nil, "Occupied" })
		t.expect(board.choose(seats, "Passenger")).toBe(2)
		t.expect(board.choose(seats, "Passenger", 2)).toBe(4)
		t.expect(board.choose(seats, "Passenger", 4)).toBe(2)
		seats[2].Occupied = true
		seats[4].Occupied = true
		t.expect({ board.choose(seats, "Passenger") }).toEqual({ nil, "Full" })
		t.expect({ board.choose({ seats[1] }, "Passenger") }).toEqual({ nil, "NoPassenger" })
	end)
	t.test("큰 함선의 끝에서도 중심이나 좌석 대신 차체 표면까지의 거리를 잰다", function()
		t.expect(board.distance({ 0, 0, -510 }, { 30, 20, 1000 })).toBe(10)
		t.expect(board.distance({ 18, 14, 0 }, { 30, 20, 1000 })).toBe(5)
	end)
end
