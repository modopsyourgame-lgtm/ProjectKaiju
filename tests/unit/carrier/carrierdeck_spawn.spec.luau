--!nonstrict
-- 7b단계 deck-logic: Logic/CarrierDeck 갑판 부활 지점(월드 좌표·점유·순환 선택)과 이륙 활주 거리. 계약: docs/stages/stage-7b.md §3.1·§3.5·§9.2, 결정 D-193·D-194.
-- 사양 문장: "모든 군인이 항모 갑판을 스폰 지점으로 골라 …" — 부활 지점은 항모의 현재 위치·방향을 따라가고, 다른 사람이 서 있는 지점은 피한다. 이륙 활주 거리는 설정 사실과 맞아야 한다("전투기를 소환할 수 있다").
return function(t)
	local expect = t.expect
	local Deck = t.load("shared/Logic/CarrierDeck")
	local TableUtil = t.load("shared/Util/TableUtil")
	local CarrierCfg = t.load("shared/Config/Carrier")
	local AircraftCfg = t.load("shared/Config/Aircraft")
	local VehicleData = t.load("shared/Data/Vehicles")
	local AssetsVehicles = t.load("shared/Assets/Vehicles")

	local CFG = {
		Deck = {
			MaxSummonSpeed = 5,
			SummonRange = 90,
			MaxVerticalGap = 7,
			PadThickness = 0.4,
			TakeoffMarginRatio = 1.5,
		},
		Spawn = { HeightOffset = 5, OccupyRadius = 6, OccupyVerticalGap = 8 },
	}
	local DECK = {
		TopY = 7,
		Pads = {},
		Spawns = {
			{ Id = "DeckSpawn1", Offset = { -14, 7, 66 }, Yaw = 0 },
			{ Id = "DeckSpawn2", Offset = { 0, 7, 66 }, Yaw = 90 },
			{ Id = "DeckSpawn3", Offset = { 14, 7, 73 }, Yaw = 0 },
		},
	}
	local ORIGIN = { x = 100, y = 3, z = 200 }
	local function carrier(yaw, position)
		return { Id = "C3", Position = position or ORIGIN, Yaw = yaw, Speed = 0 }
	end

	t.describe("worldSpawns: 갑판 부활 지점의 월드 위치·방위", function()
		t.test(
			"yaw 0: 평행 이동, 높이 = 항모 y + TopY + HeightOffset, 방위 = 항모 yaw + 지점 yaw(도→라디안)",
			function()
				local spawns = Deck.worldSpawns(CFG, DECK, carrier(0))
				expect(#spawns).toBe(3)
				expect(spawns[1].Id).toBe("C3/DeckSpawn1")
				expect(spawns[1].Position.x).toBeNear(100 - 14, 1e-9)
				expect(spawns[1].Position.z).toBeNear(200 + 66, 1e-9)
				expect(spawns[1].Position.y).toBeNear(3 + 7 + 5, 1e-9)
				expect(spawns[1].Yaw).toBeNear(0, 1e-9)
				expect(spawns[2].Yaw).toBeNear(math.pi / 2, 1e-9)
				expect(spawns[3].Position.z).toBeNear(200 + 73, 1e-9)
			end
		)

		t.test("yaw 90도와 180도에서 로컬 오프셋이 회전하고 방위가 더해진다", function()
			local quarter = Deck.worldSpawns(CFG, DECK, carrier(math.pi / 2))
			expect(quarter[1].Position.x).toBeNear(100 + 66, 1e-6) -- (x, z) → (+z, -x)
			expect(quarter[1].Position.z).toBeNear(200 + 14, 1e-6)
			expect(quarter[2].Yaw).toBeNear(math.pi, 1e-9)
			local half = Deck.worldSpawns(CFG, DECK, carrier(math.pi))
			expect(half[1].Position.x).toBeNear(100 + 14, 1e-6)
			expect(half[1].Position.z).toBeNear(200 - 66, 1e-6)
		end)

		t.test(
			"선택 순서(deck.Spawns 순서)를 그대로 유지하고 항모 위치가 유한하지 않으면 빈 목록",
			function()
				local spawns = Deck.worldSpawns(CFG, DECK, carrier(0.5))
				expect(spawns[1].Id).toBe("C3/DeckSpawn1")
				expect(spawns[2].Id).toBe("C3/DeckSpawn2")
				expect(spawns[3].Id).toBe("C3/DeckSpawn3")
				expect(#Deck.worldSpawns(CFG, DECK, carrier(0 / 0))).toBe(0)
				expect(#Deck.worldSpawns(CFG, DECK, carrier(0, { x = math.huge, y = 0, z = 0 }))).toBe(0)
			end
		)

		t.test("입력 불변 + 설정 오류는 error", function()
			local cfgCopy, deckCopy = TableUtil.deepCopy(CFG), TableUtil.deepCopy(DECK)
			Deck.worldSpawns(CFG, DECK, carrier(1))
			expect(CFG).toEqual(cfgCopy)
			expect(DECK).toEqual(deckCopy)
			expect(function()
				Deck.worldSpawns({ Spawn = {} }, DECK, carrier(0))
			end).toThrow("HeightOffset")
			expect(function()
				Deck.worldSpawns(CFG, { TopY = 7, Pads = {} }, carrier(0))
			end).toThrow("Spawns")
		end)
	end)

	t.describe("occupiedSpawns: 다른 캐릭터가 서 있는 지점(반경·높이 경계 포함)", function()
		local spawns = Deck.worldSpawns(CFG, DECK, carrier(0))
		local first = spawns[1].Position

		local function at(dx, dy, dz)
			return { x = first.x + dx, y = first.y + dy, z = first.z + dz }
		end

		t.test("같은 길이·순서로 지점마다 하나, 아무도 없으면 모두 false", function()
			expect(Deck.occupiedSpawns(CFG, spawns, {})).toEqual({ false, false, false })
			expect(Deck.occupiedSpawns(CFG, {}, { at(0, 0, 0) })).toEqual({})
		end)

		t.test("수평 거리 <= OccupyRadius 이면 사용 중(경계 포함), 넘으면 비어 있다", function()
			expect(Deck.occupiedSpawns(CFG, spawns, { at(6, 0, 0) })[1]).toBe(true)
			expect(Deck.occupiedSpawns(CFG, spawns, { at(0, 0, -6) })[1]).toBe(true)
			expect(Deck.occupiedSpawns(CFG, spawns, { at(6.001, 0, 0) })[1]).toBe(false)
			expect(Deck.occupiedSpawns(CFG, spawns, { at(4.3, 0, 4.3) })[1]).toBe(false) -- 대각선 거리 약 6.08
			expect(Deck.occupiedSpawns(CFG, spawns, { at(4.2, 0, 4.2) })[1]).toBe(true) -- 약 5.94
		end)

		t.test(
			"높이 차 <= OccupyVerticalGap 이어야 한다(경계 포함, 갑판 아래 바다의 사람은 세지 않는다)",
			function()
				expect(Deck.occupiedSpawns(CFG, spawns, { at(0, 8, 0) })[1]).toBe(true)
				expect(Deck.occupiedSpawns(CFG, spawns, { at(0, -8, 0) })[1]).toBe(true)
				expect(Deck.occupiedSpawns(CFG, spawns, { at(0, 8.001, 0) })[1]).toBe(false)
				expect(Deck.occupiedSpawns(CFG, spawns, { at(0, -20, 0) })[1]).toBe(false)
			end
		)

		t.test("지점마다 따로 판정하고 유한하지 않은 위치는 무시한다", function()
			local near2 = spawns[2].Position
			local result = Deck.occupiedSpawns(CFG, spawns, {
				{ x = near2.x, y = near2.y, z = near2.z },
				{ x = 0 / 0, y = 0, z = 0 },
				{ x = first.x, y = math.huge, z = first.z },
			})
			expect(result).toEqual({ false, true, false })
		end)

		t.test("설정 키가 없으면 error", function()
			expect(function()
				Deck.occupiedSpawns({ Spawn = { OccupyRadius = 6 } }, spawns, {})
			end).toThrow("OccupyVerticalGap")
		end)
	end)

	t.describe("pickSpawnIndex: 순환 + 비어 있는 지점 우선", function()
		local cases = {
			-- { 이름, count, cursor, occupied, 기대 index, 기대 nextCursor }
			{ "cursor 0 → 1 번, 다음은 1", 3, 0, nil, 1, 1 },
			{ "cursor 1 → 2 번", 3, 1, nil, 2, 2 },
			{ "cursor 2 → 3 번, 다음은 한 바퀴 돌아 0", 3, 2, nil, 3, 0 },
			{ "cursor 가 nil 이면 0", 3, nil, nil, 1, 1 },
			{ "cursor 가 count 이상이면 나머지로 돈다", 3, 7, nil, 2, 2 },
			{ "사용 중인 첫 칸을 건너뛴다", 3, 0, { true, false, false }, 2, 2 },
			{ "빈 칸을 찾아 끝에서 처음으로 돈다", 3, 2, { false, true, true }, 1, 1 },
			{ "빈 칸이 하나뿐이면 그 칸", 4, 1, { true, true, false, true }, 3, 3 },
			{ "모두 사용 중이면 순환 차례의 칸을 그대로", 3, 1, { true, true, true }, 2, 2 },
			{ "occupied 가 짧으면 없는 칸은 비어 있다", 3, 1, { false, true }, 3, 0 },
			{ "음수·소수·비유한 cursor 는 0 으로 본다", 3, -1, nil, 1, 1 },
			{ "소수 cursor", 3, 1.5, nil, 1, 1 },
			{ "NaN cursor", 3, 0 / 0, nil, 1, 1 },
			{ "무한 cursor", 3, math.huge, nil, 1, 1 },
			{ "칸이 하나", 1, 0, nil, 1, 0 },
		}
		for _, case in cases do
			t.test(case[1], function()
				local index, nextCursor = Deck.pickSpawnIndex(case[2], case[3], case[4])
				expect(index).toBe(case[5])
				expect(nextCursor).toBe(case[6])
			end)
		end

		t.test("count 가 양의 정수가 아니면 (nil, 0)", function()
			for _, bad in { 0, -2, 2.5, 0 / 0, math.huge } do
				local index, nextCursor = Deck.pickSpawnIndex(bad, 0, nil)
				expect(index).toBeNil()
				expect(nextCursor).toBe(0)
			end
		end)

		t.test(
			"연속으로 부르면 모든 지점을 한 번씩 돌고, 돌려준 index 는 항상 1~count",
			function()
				local cursor, seen = 0, {}
				for _ = 1, 6 do
					local index
					index, cursor = Deck.pickSpawnIndex(6, cursor, nil)
					seen[index] = (seen[index] or 0) + 1
					expect(index >= 1 and index <= 6).toBe(true)
				end
				for index = 1, 6 do
					expect(seen[index]).toBe(1)
				end
			end
		)
	end)

	t.describe("takeoffRun·runToBow: 이륙 활주 거리는 설정 사실과 일치한다", function()
		t.test("FixedWing = TakeoffSpeed^2 / (2 x Acceleration), Rotary = 0(stats 불필요)", function()
			expect(Deck.takeoffRun("FixedWing", { TakeoffSpeed = 80, Acceleration = 40 })).toBeNear(80, 1e-9)
			expect(Deck.takeoffRun("FixedWing", { TakeoffSpeed = 0, Acceleration = 10 })).toBe(0)
			expect(Deck.takeoffRun("Rotary", { TakeoffSpeed = 80, Acceleration = 40 })).toBe(0)
			expect(Deck.takeoffRun("Rotary", nil)).toBe(0)
		end)

		t.test("모르는 기종·비정상 stats 는 설정 오류(error)", function()
			expect(function()
				Deck.takeoffRun("Glider", { TakeoffSpeed = 80, Acceleration = 40 })
			end).toThrow("FlightModel")
			for _, stats in
				{
					{ TakeoffSpeed = 80, Acceleration = 0 },
					{ TakeoffSpeed = 80, Acceleration = -1 },
					{ TakeoffSpeed = 80 },
					{ Acceleration = 40 },
					{ TakeoffSpeed = 0 / 0, Acceleration = 40 },
					{ TakeoffSpeed = -5, Acceleration = 40 },
				}
			do
				expect(function()
					Deck.takeoffRun("FixedWing", stats)
				end).toThrow("TakeoffSpeed")
			end
			expect(function()
				Deck.takeoffRun("FixedWing", nil)
			end).toThrow("TakeoffSpeed")
		end)

		t.test(
			"runToBow = 패드 로컬 z + 선체 반길이(선수 쪽으로 활주), 비정상 입력은 error",
			function()
				local pad = { Id = "P", Offset = { 0, 7, 45 }, Yaw = 0 }
				expect(Deck.runToBow(DECK, 100, pad)).toBe(145)
				expect(Deck.runToBow(DECK, 100, { Id = "P", Offset = { 0, 7, -20 }, Yaw = 0 })).toBe(80)
				expect(function()
					Deck.runToBow(DECK, 0 / 0, pad)
				end).toThrow("hullHalfLength")
				expect(function()
					Deck.runToBow(DECK, 100, { Id = "P", Offset = { 0, 7 }, Yaw = 0 })
				end).toThrow("Offset")
			end
		)

		t.test(
			"실제 데이터: 모든 고정익의 활주 필요 거리 x TakeoffMarginRatio <= 모든 갑판 패드의 선수까지 거리",
			function()
				local deck = VehicleData.Info.Mil_Carrier_T1.Deck
				local halfLength = AssetsVehicles.Mil_Carrier_T1.Size[3] / 2
				local checked = 0
				for _, id in VehicleData.List do
					local info = VehicleData.Info[id]
					if info.Class == "Air" then
						local run = Deck.takeoffRun(info.FlightModel, AircraftCfg.Stats[id])
						if info.FlightModel == "Rotary" then
							expect(run).toBe(0)
						end
						for _, pad in deck.Pads do
							expect(run * CarrierCfg.Deck.TakeoffMarginRatio <= Deck.runToBow(deck, halfLength, pad)).toBe(
								true
							)
						end
						checked += 1
					end
				end
				expect(checked >= 2).toBe(true)
			end
		)
	end)
end
