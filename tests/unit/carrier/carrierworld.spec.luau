--!nonstrict
-- 7b 시험 지원 CarrierWorld 의 세계와 무관한 부분 스펙: 갑판 기준 구현(로컬 오프셋 → 월드, yaw 0·90·180·270·임의)·CarrierDeck 와의 일치·리모트 이름·시험 편의 값 ↔ Config·옵션 변환 도우미·Oversized 패치 값.
-- 갑판 서버·클라이언트 시험(vehicleservice_deck_*·spawnchoiceservice_sim·client_spawnchoice_*)이 이 기준값으로 기대값을 계산하므로 기준 구현이 CarrierDeck 의 규칙과 따로 맞는지 확인한다.
-- (계약: docs/stages/stage-7b.md §9.1. 세계에 설치되는 부분은 serviceworld_carrier·clientworld_carrier 스펙.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local CarrierWorld = require("../../support/CarrierWorld")
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local Names = t.load("shared/Names")
	local CarrierCfg = t.load("shared/Config/Carrier")
	local VehicleData = t.load("shared/Data/Vehicles")
	local CarrierDeck = t.load("shared/Logic/CarrierDeck")

	local CARRIER = "Mil_Carrier_T1"
	local DECK = VehicleData.Info[CARRIER].Deck
	local POSITION = Vector3.new(100, 50, -30)

	local function near(a, b)
		expect(a).toBeNear(b, 1e-9)
	end

	t.describe("기준 구현: 로컬 오프셋 → 월드(CFrame.Angles(0, yaw, 0) 회전)", function()
		-- 손으로 계산한 값: 오프셋 (ox, oz) 를 yaw 만큼 돌린 수평 변위 (dx, dz)
		local CASES = {
			{
				name = "yaw 0",
				yaw = 0,
				rotate = function(ox, oz)
					return ox, oz
				end,
			},
			{
				name = "yaw 90 도",
				yaw = math.rad(90),
				rotate = function(ox, oz)
					return oz, -ox
				end,
			},
			{
				name = "yaw 180 도",
				yaw = math.rad(180),
				rotate = function(ox, oz)
					return -ox, -oz
				end,
			},
			{
				name = "yaw -90 도(= 270)",
				yaw = math.rad(-90),
				rotate = function(ox, oz)
					return -oz, ox
				end,
			},
		}

		for _, case in CASES do
			t.test(
				"패드 둘의 월드 x·z·Y — " .. case.name .. "·항모 위치 평행 이동 포함",
				function()
					for index, pad in DECK.Pads do
						local dx, dz = case.rotate(pad.Offset[1], pad.Offset[3])
						local world = CarrierWorld.padWorld(CarrierCfg, DECK, POSITION, case.yaw, index)
						near(world.x, POSITION.X + dx)
						near(world.z, POSITION.Z + dz)
						near(world.Y, POSITION.Y + DECK.TopY + CarrierCfg.Deck.PadThickness)
						expect(world.Id).toBe(pad.Id)
						expect(world.Index).toBe(index)
						near(world.Position.X, world.x)
						near(world.Position.Y, world.Y)
						near(world.Position.Z, world.z)
					end
				end
			)

			t.test(
				"부활 지점 여섯의 월드 위치(루트 높이 = 항모 Y + TopY + HeightOffset) — "
					.. case.name,
				function()
					for index, spawn in DECK.Spawns do
						local dx, dz = case.rotate(spawn.Offset[1], spawn.Offset[3])
						local world = CarrierWorld.spawnWorld(CarrierCfg, DECK, POSITION, case.yaw, index)
						near(world.Position.X, POSITION.X + dx)
						near(world.Position.Z, POSITION.Z + dz)
						near(world.Position.Y, POSITION.Y + DECK.TopY + CarrierCfg.Spawn.HeightOffset)
						expect(world.Id).toBe(spawn.Id)
						near(world.Yaw, case.yaw + math.rad(spawn.Yaw))
					end
				end
			)
		end

		t.test(
			"엔진 CFrame 과 같다: CFrame.new(위치) * CFrame.Angles(0, yaw, 0) 으로 오프셋을 옮긴 점",
			function()
				for _, yaw in { 0, 0.7, -1.3, 2.9, math.rad(270) } do
					local frame = CFrame.new(POSITION) * CFrame.Angles(0, yaw, 0)
					for index, pad in DECK.Pads do
						local point = frame:PointToWorldSpace(Vector3.new(pad.Offset[1], 0, pad.Offset[3]))
						local world = CarrierWorld.padWorld(CarrierCfg, DECK, POSITION, yaw, index)
						near(world.x, point.X)
						near(world.z, point.Z)
					end
				end
			end
		)

		t.test("패드 방향(도) = 항모 방위 + 패드 Yaw, 0 이상 360 미만으로 정규화한다", function()
			local deck = { TopY = DECK.TopY, Pads = { { Id = "P", Offset = { 0, 7, 0 }, Yaw = 30 } }, Spawns = {} }
			near(CarrierWorld.padWorld(CarrierCfg, deck, POSITION, 0, 1).Yaw, 30)
			near(CarrierWorld.padWorld(CarrierCfg, deck, POSITION, math.rad(90), 1).Yaw, 120)
			near(CarrierWorld.padWorld(CarrierCfg, deck, POSITION, math.rad(-90), 1).Yaw, 300) -- -90 + 30 = -60 → 300
			near(CarrierWorld.padWorld(CarrierCfg, deck, POSITION, math.rad(350), 1).Yaw, 20) -- 380 → 20
		end)

		t.test("없는 번호는 오류다", function()
			expect(function()
				CarrierWorld.padWorld(CarrierCfg, DECK, POSITION, 0, #DECK.Pads + 1)
			end).toThrow("갑판 패드")
			expect(function()
				CarrierWorld.padWorld(CarrierCfg, DECK, POSITION, 0, 0)
			end).toThrow("갑판 패드")
			expect(function()
				CarrierWorld.spawnWorld(CarrierCfg, DECK, POSITION, 0, #DECK.Spawns + 1)
			end).toThrow("부활 지점")
		end)

		t.test("yawOf(CFrame) 는 CFrame.Angles(0, a, 0) 의 a 와 같다(-π 초과 π 이하)", function()
			for _, angle in { 0, 0.4, 1.5, math.rad(179), math.rad(-179), math.rad(-90) } do
				near(CarrierWorld.yawOf(CFrame.Angles(0, angle, 0)), angle)
			end
			near(CarrierWorld.yawOf(CFrame.Angles(0, math.rad(270), 0)), math.rad(-90)) -- 270 도 = -90 도
		end)
	end)

	t.describe("기준 구현 ↔ 순수 모듈 CarrierDeck(deck-logic 구현과 같은 값)", function()
		t.test("패드·부활 지점의 월드 좌표·높이·방향이 일치한다", function()
			local carrier =
				{ Id = "C7", Position = { x = POSITION.X, y = POSITION.Y, z = POSITION.Z }, Yaw = 0, Speed = 0 }
			for _, yaw in { 0, 0.7, -1.3, math.rad(-90), 3 } do
				carrier.Yaw = yaw
				local pads = CarrierDeck.worldPads(CarrierCfg, DECK, carrier)
				expect(#pads).toBe(#DECK.Pads)
				for index, pad in pads do
					local ref = CarrierWorld.padWorld(CarrierCfg, DECK, POSITION, yaw, index)
					near(pad.x, ref.x)
					near(pad.z, ref.z)
					near(pad.Y, ref.Y)
					near((pad.Yaw - ref.Yaw + 180) % 360, 180) -- 같은 방향(360 도 차이는 같은 것)
				end
				local spawns = CarrierDeck.worldSpawns(CarrierCfg, DECK, carrier)
				expect(#spawns).toBe(#DECK.Spawns)
				for index, spawn in spawns do
					local ref = CarrierWorld.spawnWorld(CarrierCfg, DECK, POSITION, yaw, index)
					near(spawn.Position.x, ref.Position.X)
					near(spawn.Position.y, ref.Position.Y)
					near(spawn.Position.z, ref.Position.Z)
					near(spawn.Yaw, ref.Yaw)
				end
			end
		end)

		t.test("yawOf 는 CarrierDeck.yawOf(LookVector) 와 같다", function()
			for _, angle in { 0, 0.4, 1.5, math.rad(179), math.rad(-179), math.rad(-90) } do
				local look = CFrame.Angles(0, angle, 0).LookVector
				near(CarrierWorld.yawOf(CFrame.Angles(0, angle, 0)), CarrierDeck.yawOf(look.X, look.Z))
			end
		end)
	end)

	t.describe("시험 편의 값·리모트 이름", function()
		t.test("리모트 이름은 Names.Remote 와 같다(계약 고정값)", function()
			expect(Names.Remote.SpawnGetChoices).toBe("Spawn.GetChoices")
			expect(Names.Remote.SpawnSetChoice).toBe("Spawn.SetChoice")
			expect(Names.Remote.SpawnChoiceChanged).toBe("Spawn.ChoiceChanged")
		end)

		t.test(
			"서 있는 높이(갑판 윗면 + STAND_RISE)는 패드와의 높이 차 한도 안이고 지면 위다",
			function()
				expect(CarrierWorld.STAND_RISE).toBeGreaterThan(CarrierCfg.Deck.PadThickness)
				local gap = CarrierWorld.STAND_RISE - CarrierCfg.Deck.PadThickness -- 루트와 패드 윗면의 높이 차
				expect(gap).toBeLessThanOrEqual(CarrierCfg.Deck.MaxVerticalGap)
			end
		)

		t.test("항모 ID 는 Data/Vehicles 의 갑판 있는 항모다", function()
			expect(CarrierWorld.CARRIER_ID).toBe(CARRIER)
			expect(VehicleData.Info[CARRIER].Deck).never.toBeNil()
		end)

		t.test("RAISE 표지는 얼어 있다", function()
			expect(table.isfrozen(CarrierWorld.RAISE)).toBe(true)
		end)
	end)

	t.describe("옵션 도우미", function()
		t.test("commonOptions 는 차량 옵션·가짜 서비스·사망 방식 등만 복사한다", function()
			local vehicle = { bases = {} }
			local out = CarrierWorld.commonOptions({
				vehicle = vehicle,
				fakes = { "ShopService" },
				diedMode = "deferred",
				fakeRelation = true,
				skipDefaultVehicles = false,
				randomSequence = { 0.5 },
				unrelated = 1,
			})
			expect(out.vehicle).toBe(vehicle)
			expect(out.fakes).toEqual({ "ShopService" })
			expect(out.diedMode).toBe("deferred")
			expect(out.fakeRelation).toBe(true)
			expect(out.skipDefaultVehicles).toBe(false)
			expect(out.randomSequence).toEqual({ 0.5 })
			expect(out.unrelated).toBeNil()
			expect(next(CarrierWorld.commonOptions({}))).toBeNil()
		end)

		t.test("choiceEntry 의 기본값(IsMine false·DeckUsable true·OwnerName 없음)과 덮어쓰기", function()
			expect(CarrierWorld.choiceEntry()).toEqual({ Id = "C1", IsMine = false, DeckUsable = true })
			expect(CarrierWorld.choiceEntry({ Id = "C9", OwnerName = "Kim", IsMine = true, DeckUsable = false })).toEqual({
				Id = "C9",
				OwnerName = "Kim",
				IsMine = true,
				DeckUsable = false,
			})
		end)
	end)

	t.describe("Oversized 패치 값(opts.patches)", function()
		t.test("Data/Vehicles 경로 키 하나에 함수가 있다", function()
			local patches = CarrierWorld.oversizedAircraft("Mil_Fighter_T1")
			expect(patches["Shared/Data/Vehicles"]).toBeType("function")
			expect(ServiceWorld.oversizedAircraft).toBe(CarrierWorld.oversizedAircraft)
		end)

		t.test("함수는 지정한 ID(문자열 하나 또는 목록)만 Oversized 로 바꾼다", function()
			local module = { Info = { A = { Size = "Normal" }, B = { Size = "Normal" }, C = { Size = "Normal" } } }
			CarrierWorld.oversizedAircraft("A")["Shared/Data/Vehicles"](module)
			expect(module.Info.A.Size).toBe("Oversized")
			expect(module.Info.B.Size).toBe("Normal")
			CarrierWorld.oversizedAircraft({ "B", "C" })["Shared/Data/Vehicles"](module)
			expect(module.Info.B.Size).toBe("Oversized")
			expect(module.Info.C.Size).toBe("Oversized")
		end)

		t.test("없는 ID·빈 목록은 오류다(오타가 조용히 지나가지 않는다)", function()
			expect(function()
				CarrierWorld.oversizedAircraft("Nope")["Shared/Data/Vehicles"]({ Info = {} })
			end).toThrow("Nope")
			expect(function()
				CarrierWorld.oversizedAircraft({})
			end).toThrow("항공기 ID")
		end)
	end)
end
