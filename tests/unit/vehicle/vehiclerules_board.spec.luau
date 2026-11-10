--!nonstrict
-- 6a단계 vehicle-logic: Logic/VehicleRules 탑승 판정 canBoard(교차 탑승·괴수 불가·코드 순서·거리·잠금·운전석 예약). 계약: docs/stages/stage-6a.md §3.1·§9.2.
return function(t)
	local expect = t.expect
	local Rules = t.load("shared/Logic/VehicleRules")
	local Config = t.load("shared/Config/Vehicle")
	local TableUtil = t.load("shared/Util/TableUtil")

	local Board = Rules.BoardCode
	local BOARD = Config.Board

	local function input(extra)
		local base = {
			HasBody = true,
			Faction = "Military",
			Alive = true,
			SpawnHeld = false,
			VehicleAlive = true,
			Distance = 5,
			Role = "Driver",
			SeatOccupied = false,
			AlreadySeated = false,
			DriveLockedUntil = nil,
			ReseatLockedUntil = nil,
			Now = 100,
			PlayerUserId = 11,
			OwnerUserId = nil,
		}
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end

	-- 운전석 예약을 켠 설정(기본값은 꺼짐)
	local reservedConfig = TableUtil.deepCopy(Config)
	reservedConfig.Board.DriverOwnerOnly = true

	t.describe("군 차량에 민간인이 탈 수 있고, 민간 차량에 군인이 탈 수 있다", function()
		t.test(
			"군인·민간인 모두 운전석·승객석에 탈 수 있다(교차 탑승: 판정은 차량 진영을 보지 않는다)",
			function()
				for _, faction in { "Military", "Civilian" } do
					for _, role in { "Driver", "Passenger" } do
						expect(Rules.canBoard(Config, input({ Faction = faction, Role = role }))).toBe(Board.Ok)
					end
				end
			end
		)

		t.test("괴수는 탈 수 없다(진영 없음도 불가)", function()
			expect(Rules.canBoard(Config, input({ Faction = "Monster" }))).toBe(Board.WrongFaction)
			expect(Rules.canBoard(Config, input({ Faction = "<nil>" }))).toBe(Board.WrongFaction)
			expect(Rules.canBoard(Config, input({ Faction = "Alien" }))).toBe(Board.WrongFaction)
		end)
	end)

	t.describe("코드 하나씩", function()
		local cases = {
			{ "NoBody: 캐릭터·Humanoid 없음", { HasBody = false }, Board.NoBody },
			{ "NotAlive: 사망·부활 대기", { Alive = false }, Board.NotAlive },
			{ "SpawnHeld: 스폰 게이트가 닫힘", { SpawnHeld = true }, Board.SpawnHeld },
			{ "Destroyed: 파괴된 차량", { VehicleAlive = false }, Board.Destroyed },
			{ "AlreadySeated: 이미 다른 좌석에 앉아 있다", { AlreadySeated = true }, Board.AlreadySeated },
			{ "Locked: 재탑승 잠금(운전석)", { ReseatLockedUntil = 101 }, Board.Locked },
			{ "Locked: 재탑승 잠금(승객석도)", { ReseatLockedUntil = 101, Role = "Passenger" }, Board.Locked },
			{ "Locked: 운전 잠금은 운전석만", { DriveLockedUntil = 101 }, Board.Locked },
			{ "TooFar", { Distance = BOARD.MaxDistance + 1 }, Board.TooFar },
			{ "Occupied: 이미 누가 앉아 있다", { SeatOccupied = true }, Board.Occupied },
		}
		for _, case in cases do
			t.test(case[1], function()
				expect(Rules.canBoard(Config, input(case[2]))).toBe(case[3])
			end)
		end

		t.test("운전 잠금은 승객석을 막지 않는다", function()
			expect(Rules.canBoard(Config, input({ DriveLockedUntil = 101, Role = "Passenger" }))).toBe(Board.Ok)
		end)
	end)

	t.describe(
		"검사 순서: NoBody → WrongFaction → NotAlive → SpawnHeld → Destroyed → AlreadySeated → Locked → TooFar → Occupied → DriverReserved",
		function()
			local failures = {
				{ Board.NoBody, { HasBody = false } },
				{ Board.WrongFaction, { Faction = "Monster" } },
				{ Board.NotAlive, { Alive = false } },
				{ Board.SpawnHeld, { SpawnHeld = true } },
				{ Board.Destroyed, { VehicleAlive = false } },
				{ Board.AlreadySeated, { AlreadySeated = true } },
				{ Board.Locked, { ReseatLockedUntil = 500 } },
				{ Board.TooFar, { Distance = 9999 } },
				{ Board.Occupied, { SeatOccupied = true } },
				{ Board.DriverReserved, { OwnerUserId = 99 } },
			}
			for index, failure in failures do
				t.test(failure[1] .. " 는 그 뒤의 모든 실패보다 먼저 나온다", function()
					local data = input()
					for later = #failures, index, -1 do -- 뒤쪽 실패부터 덮어쓴다(같은 키는 앞쪽이 이긴다)
						for key, value in failures[later][2] do
							data[key] = value
						end
					end
					expect(Rules.canBoard(reservedConfig, data)).toBe(failure[1])
				end)
			end
		end
	)

	t.describe("거리·잠금 경계", function()
		t.test("거리 == MaxDistance 는 탑승, 넘으면 TooFar, 유한하지 않으면 TooFar", function()
			expect(Rules.canBoard(Config, input({ Distance = BOARD.MaxDistance }))).toBe(Board.Ok)
			expect(Rules.canBoard(Config, input({ Distance = BOARD.MaxDistance + 0.001 }))).toBe(Board.TooFar)
			expect(Rules.canBoard(Config, input({ Distance = 0 }))).toBe(Board.Ok)
			for _, bad in { 0 / 0, math.huge, -math.huge } do
				expect(Rules.canBoard(Config, input({ Distance = bad }))).toBe(Board.TooFar)
			end
		end)

		t.test("잠금은 Now < 만료 시각 동안만(정확히 만료 시각이면 풀린다)", function()
			expect(Rules.canBoard(Config, input({ Now = 100, ReseatLockedUntil = 100.001 }))).toBe(Board.Locked)
			expect(Rules.canBoard(Config, input({ Now = 100, ReseatLockedUntil = 100 }))).toBe(Board.Ok)
			expect(Rules.canBoard(Config, input({ Now = 100, DriveLockedUntil = 100.001 }))).toBe(Board.Locked)
			expect(Rules.canBoard(Config, input({ Now = 100, DriveLockedUntil = 100 }))).toBe(Board.Ok)
			expect(Rules.canBoard(Config, input({ Now = 100, ReseatLockedUntil = 50, DriveLockedUntil = 50 }))).toBe(
				Board.Ok
			)
		end)
	end)

	t.describe("운전석 소유자 우선(Board.DriverOwnerOnly)", function()
		t.test("꺼져 있으면(기본) 소유자가 아닌 사람도 운전석에 앉는다", function()
			expect(Rules.canBoard(Config, input({ OwnerUserId = 99 }))).toBe(Board.Ok)
		end)
		t.test(
			"켜면 소유자 있는 차량의 운전석은 소유자만(승객석·소유자 없는 차량은 예외)",
			function()
				expect(Rules.canBoard(reservedConfig, input({ OwnerUserId = 99 }))).toBe(Board.DriverReserved)
				expect(Rules.canBoard(reservedConfig, input({ OwnerUserId = 11 }))).toBe(Board.Ok)
				expect(Rules.canBoard(reservedConfig, input({ OwnerUserId = 99, Role = "Passenger" }))).toBe(Board.Ok)
				expect(Rules.canBoard(reservedConfig, input({ OwnerUserId = "<nil>" }))).toBe(Board.Ok)
			end
		)
	end)

	t.test("입력을 바꾸지 않는다 · 설정 오류(Board 표·MaxDistance 없음)는 error", function()
		local data = input({ ReseatLockedUntil = 3 })
		local snapshot = TableUtil.deepCopy(data)
		Rules.canBoard(Config, data)
		expect(data).toEqual(snapshot)
		expect(function()
			Rules.canBoard({}, input())
		end).toThrow("Board")
		local broken = TableUtil.deepCopy(Config)
		broken.Board.MaxDistance = nil
		expect(function()
			Rules.canBoard(broken, input())
		end).toThrow("MaxDistance")
	end)
end
