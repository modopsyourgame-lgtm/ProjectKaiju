--!nonstrict
-- 10a 시험 지원 FarmWorld 의 세계와 무관한 부분 스펙: 기본 건물(집 셋 + CityMid)의 모양·간격(집 곁에 선 사람에게 다른 집이 MaxDistance 밖)·지면 법선(slopeNormal)·
-- 가짜 난수 열(sequence)·상품이 뽑히는 난수(randomFor, FarmLoot.roll 규칙)·클라이언트 스냅샷·결과 페이로드 모양·리모트 이름과 Names 일치.
-- 서버·클라이언트 파밍 시뮬레이션 스펙이 이 기준값으로 기대값을 계산하므로 가짜가 실제 계획·계약 모양과 따로 맞는지 확인한다.
-- (계약: docs/stages/stage-10a.md §3.6·§6·§9. 세계에 설치되는 부분은 serviceworld_farm·clientworld_farm 스펙.)
-- 이 스펙은 FarmService·Farm* 순수 모듈 구현에 기대지 않는다.
return function(t)
	local FarmWorld = require("../../support/FarmWorld")
	local DestructionWorld = require("../../support/DestructionWorld")
	local MapWorld = require("../../support/MapWorld")
	local expect = t.expect
	local Vector3 = MapWorld.Vector3

	local Names = t.load("shared/Names")
	local MapCfg = t.load("shared/Config/Map")
	local FarmCfg = t.load("shared/Config/Farm")
	local MapKinds = t.load("shared/Data/MapKinds")
	local Config = { Map = MapCfg }

	local BUILDING_KEYS =
		{ "Center", "EstParts", "FloorHeight", "Floors", "Height", "Id", "Kind", "Size", "Yaw", "Zone" }

	local function keysOf(record)
		local keys = {}
		for key in record do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	local function distance(a, b)
		return math.sqrt((a.Center.x - b.Center.x) ^ 2 + (a.Center.z - b.Center.z) ^ 2)
	end

	t.describe("기본 건물: 집 셋 + CityMid (3a CityLayout.Building 모양)", function()
		local buildings = FarmWorld.defaultBuildings(Config)

		t.test(
			"집(House) 셋 + 지점이 아닌 CityMid 하나, 종류는 Data/MapKinds 에 있고 Id 는 FarmWorld.IDS 와 같다",
			function()
				expect(#buildings).toBe(4)
				local kinds = {}
				for _, building in buildings do
					kinds[building.Kind] = (kinds[building.Kind] or 0) + 1
					expect(MapKinds.BuildingKinds[building.Kind]).never.toBeNil()
				end
				expect(kinds.House).toBe(3)
				expect(kinds.CityMid).toBe(1)
				expect(FarmCfg.Site.Kind).toBe("House") -- 집만 지점이 된다는 시험의 전제
				expect(buildings[1].Id).toBe(FarmWorld.IDS.A)
				expect(buildings[2].Id).toBe(FarmWorld.IDS.B)
				expect(buildings[3].Id).toBe(FarmWorld.IDS.C)
				expect(buildings[4].Id).toBe(FarmWorld.IDS.Mid)
			end
		)

		t.test(
			"집 Id 는 사전순이 곧 A < B < C 이다(FarmSite.sitesFromPlan 의 Id 순서 시험 기준)",
			function()
				expect(FarmWorld.IDS.A < FarmWorld.IDS.B).toBe(true)
				expect(FarmWorld.IDS.B < FarmWorld.IDS.C).toBe(true)
			end
		)

		t.test(
			"레코드 필드는 CityLayout.Building 과 같고 얼려 있으며 집은 13x15·2층·Towns.HouseFloorHeight 이다",
			function()
				for _, building in buildings do
					expect(keysOf(building)).toEqual(BUILDING_KEYS)
					expect(table.isfrozen(building)).toBe(true)
					expect(table.isfrozen(building.Center)).toBe(true)
				end
				local house = buildings[1]
				expect(house.Size.w).toBe(13)
				expect(house.Size.d).toBe(15)
				expect(house.Floors).toBe(2)
				expect(house.FloorHeight).toBe(MapCfg.Towns.HouseFloorHeight)
				expect(house.Height).toBe(2 * MapCfg.Towns.HouseFloorHeight)
			end
		)

		t.test(
			"집끼리는 멀다: 한 집 곁(NEAR_OFFSET)에 선 사람에게 다른 집은 Site.MaxDistance 밖이다",
			function()
				local offsetX, offsetZ = FarmWorld.NEAR_OFFSET[1], FarmWorld.NEAR_OFFSET[2]
				for first = 1, 3 do
					for second = 1, 3 do
						if first ~= second then
							local a, b = buildings[first], buildings[second]
							local standX, standZ = a.Center.x + offsetX, a.Center.z + offsetZ
							local reach = math.sqrt((standX - b.Center.x) ^ 2 + (standZ - b.Center.z) ^ 2)
							expect(reach).toBeGreaterThan(FarmCfg.Site.MaxDistance)
						end
					end
				end
			end
		)

		t.test(
			"곁에 서면(NEAR_OFFSET) 그 집은 Site.MaxDistance 와 PromptActivationDistance 안이다",
			function()
				local near = math.sqrt(FarmWorld.NEAR_OFFSET[1] ^ 2 + FarmWorld.NEAR_OFFSET[2] ^ 2)
				expect(near).toBeLessThanOrEqual(FarmCfg.Site.MaxDistance)
				expect(near).toBeLessThanOrEqual(FarmCfg.Site.PromptActivationDistance)
			end
		)

		t.test("시험 기지(8단계·6a 기본 기지) 중심에서 150 이상 떨어진 자리다", function()
			local BaseWorld = require("../../support/BaseWorld")
			local VehicleWorld = require("../../support/VehicleWorld")
			for _, building in buildings do
				for _, base in BaseWorld.defaultBases() do
					expect(distance(building, base)).toBeGreaterThan(150)
				end
				for _, base in VehicleWorld.defaultBases() do
					expect(distance(building, { Center = { x = base.Center.x, z = base.Center.z } })).toBeGreaterThan(
						150
					)
				end
			end
		end)

		t.test("Id 는 서로 다르고 Zone 은 같다(프록시 폴더 하나)", function()
			local ids = {}
			for _, building in buildings do
				expect(ids[building.Id]).toBeNil()
				ids[building.Id] = true
				expect(building.Zone).toBe(buildings[1].Zone)
			end
		end)

		t.test(
			"기본 건물 Id 는 9a 기본 건물 Id 와 겹치지 않는다(같은 세계에서 섞어 써도 된다)",
			function()
				for _, id in DestructionWorld.IDS do
					for _, farmId in FarmWorld.IDS do
						expect(farmId ~= id).toBe(true)
					end
				end
			end
		)
	end)

	t.describe("slopeNormal: x 방향으로 기운 단위 법선", function()
		t.test("0 도는 위(0, 1, 0), 45 도는 Y = cos 45, 길이는 항상 1", function()
			local flat = FarmWorld.slopeNormal(0)
			expect(flat.X).toBeNear(0, 1e-9)
			expect(flat.Y).toBeNear(1, 1e-9)
			local tilted = FarmWorld.slopeNormal(45)
			expect(tilted.Y).toBeNear(math.cos(math.rad(45)), 1e-9)
			expect(tilted.X).toBeNear(math.sin(math.rad(45)), 1e-9)
			for _, degrees in { -30, 10, 37, 89, 120 } do
				local normal = FarmWorld.slopeNormal(degrees)
				expect(normal.Magnitude).toBeNear(1, 1e-9)
			end
		end)

		t.test(
			"Config 의 MinNormalY 경계를 만드는 각도: 그보다 완만하면 통과, 가파르면 거절 쪽 값이 나온다",
			function()
				local limit = math.deg(math.acos(FarmCfg.Summon.MinNormalY))
				expect(FarmWorld.slopeNormal(limit - 1).Y).toBeGreaterThan(FarmCfg.Summon.MinNormalY)
				expect(FarmWorld.slopeNormal(limit + 1).Y).toBeLessThan(FarmCfg.Summon.MinNormalY)
			end
		)

		t.test("유한하지 않은 각도는 오류", function()
			expect(function()
				FarmWorld.slopeNormal(0 / 0)
			end).toThrow("각도")
			expect(function()
				FarmWorld.slopeNormal(math.huge)
			end).toThrow("각도")
			expect(function()
				FarmWorld.slopeNormal("45")
			end).toThrow("각도")
		end)
	end)

	t.describe("sequence: 가짜 난수 열", function()
		t.test("부를 때마다 다음 값을 주고 횟수를 센다", function()
			local rand, calls = FarmWorld.sequence({ 0.25, 0, 0.999 })
			expect(calls()).toBe(0)
			expect(rand()).toBe(0.25)
			expect(rand()).toBe(0)
			expect(calls()).toBe(2)
			expect(rand()).toBe(0.999)
			expect(calls()).toBe(3)
		end)

		t.test("다 쓴 뒤에 부르면 시험 오류(조용히 같은 값을 되풀이하지 않는다)", function()
			local rand = FarmWorld.sequence({ 0.5 })
			rand()
			expect(function()
				rand()
			end).toThrow("다 썼다")
		end)

		t.test("[0, 1) 밖·숫자가 아닌 값은 만들 때 오류(경계: 1 은 밖, 0 은 안)", function()
			expect(function()
				FarmWorld.sequence({ 0.5, 1 })
			end).toThrow("2 번째")
			expect(function()
				FarmWorld.sequence({ -0.001 })
			end).toThrow("1 번째")
			expect(function()
				FarmWorld.sequence({ 0 / 0 })
			end).toThrow("1 번째")
			expect(function()
				FarmWorld.sequence({ "0.5" })
			end).toThrow("1 번째")
			expect(function()
				FarmWorld.sequence(nil)
			end).toThrow("목록")
			expect(FarmWorld.sequence({ 0 })()).toBe(0)
		end)

		t.test("넘긴 표를 나중에 바꿔도 열은 그대로다(사본)", function()
			local source = { 0.1, 0.2 }
			local rand = FarmWorld.sequence(source)
			source[1] = 0.9
			expect(rand()).toBe(0.1)
		end)
	end)

	t.describe(
		"randomFor: 상품이 뽑히는 난수(FarmLoot.roll 규칙 — 앞에서부터 누적, 칸의 한가운데)",
		function()
			local entries = { { Id = "A", Weight = 1 }, { Id = "B", Weight = 3 }, { Id = "C", Weight = 6 } }

			t.test(
				"가중치 합 10 에서 A 는 [0, 0.1), B 는 [0.1, 0.4), C 는 [0.4, 1) 의 한가운데",
				function()
					expect(FarmWorld.randomFor(entries, "A")).toBeNear(0.05, 1e-12)
					expect(FarmWorld.randomFor(entries, "B")).toBeNear(0.25, 1e-12)
					expect(FarmWorld.randomFor(entries, "C")).toBeNear(0.7, 1e-12)
				end
			)

			t.test(
				"돌려준 난수 × 합 이 그 항목의 누적 칸 안이다(경계 정확히 위가 아니다)",
				function()
					local total = 10
					local lower = { A = 0, B = 1, C = 4 }
					local upper = { A = 1, B = 4, C = 10 }
					for _, entry in entries do
						local target = FarmWorld.randomFor(entries, entry.Id) * total
						expect(target).toBeGreaterThan(lower[entry.Id])
						expect(target).toBeLessThan(upper[entry.Id])
					end
				end
			)

			t.test(
				"제외된 항목은 칸이 없고 나머지 칸이 합을 다시 나눈다(합 9: A [0, 1/9), C [4/9, 1))",
				function()
					expect(FarmWorld.randomFor(entries, "A", { B = true })).toBeNear(0.5 / 7, 1e-12)
					expect(FarmWorld.randomFor(entries, "C", { B = true })).toBeNear((1 + 3.0) / 7, 1e-12)
					expect(FarmWorld.randomFor(entries, "C", { A = true, B = true })).toBeNear(0.5, 1e-12)
				end
			)

			t.test("굴림에 없거나 제외된 상품은 오류", function()
				expect(function()
					FarmWorld.randomFor(entries, "Z")
				end).toThrow("제외")
				expect(function()
					FarmWorld.randomFor(entries, "B", { B = true })
				end).toThrow("제외")
			end)

			t.test("결과는 항상 [0, 1) 이다(마지막 칸도 1 에 닿지 않는다)", function()
				for _, entry in entries do
					local value = FarmWorld.randomFor(entries, entry.Id)
					expect(value).toBeGreaterThanOrEqual(0)
					expect(value).toBeLessThan(1)
				end
			end)
		end
	)

	t.describe("클라이언트 페이로드 도우미", function()
		t.test(
			"snapshot: Farm.GetState 계약 모양(Seq·Vehicles·Mods·CooldownEndsAt·CurrentVehicleId), 기본 Seq 1·빈 표·쿨다운 0",
			function()
				local snapshot = FarmWorld.snapshot()
				expect(snapshot).toEqual({ Seq = 1, Vehicles = {}, Mods = {}, CooldownEndsAt = 0 })
				expect(snapshot.CurrentVehicleId).toBeNil()
				local full = FarmWorld.snapshot({
					Seq = 7,
					Vehicles = { Civ_Vehicle_1 = 2 },
					Mods = { Mod_Health = 1 },
					CooldownEndsAt = 5050,
					CurrentVehicleId = "Civ_Vehicle_1",
				})
				expect(full.Seq).toBe(7)
				expect(full.Vehicles).toEqual({ Civ_Vehicle_1 = 2 })
				expect(full.Mods).toEqual({ Mod_Health = 1 })
				expect(full.CooldownEndsAt).toBe(5050)
				expect(full.CurrentVehicleId).toBe("Civ_Vehicle_1")
			end
		)

		t.test("snapshot: 넘긴 표를 복사한다(나중에 바꿔도 스냅샷은 그대로)", function()
			local vehicles = { Civ_Vehicle_1 = 1 }
			local snapshot = FarmWorld.snapshot({ Vehicles = vehicles })
			vehicles.Civ_Vehicle_1 = 3
			expect(snapshot.Vehicles.Civ_Vehicle_1).toBe(1)
		end)

		t.test("resultPayload: { Kind, ItemId?, Code } — 기본 Weapon·Ok, Kind 는 Names.FarmResult 값", function()
			local payload = FarmWorld.resultPayload()
			expect(payload.Kind).toBe(Names.FarmResult.Weapon)
			expect(payload.Code).toBe("Ok")
			expect(payload.ItemId).toBeNil()
			local rejected = FarmWorld.resultPayload({ Kind = Names.FarmResult.Rejected, Code = "TooFar" })
			expect(rejected.Kind).toBe("Rejected")
			expect(rejected.Code).toBe("TooFar")
			expect(FarmWorld.resultPayload({ ItemId = "Mod_Health" }).ItemId).toBe("Mod_Health")
		end)
	end)

	t.describe("상수 일치", function()
		t.test("리모트 이름은 Names.Remote 와 같고 프롬프트 이름은 계약(FarmPrompt)이다", function()
			expect(FarmWorld.REMOTE_GET_STATE).toBe(Names.Remote.FarmGetState)
			expect(FarmWorld.REMOTE_STATE).toBe(Names.Remote.FarmState)
			expect(FarmWorld.REMOTE_RESULT).toBe(Names.Remote.FarmResult)
			expect(FarmWorld.PROMPT_NAME).toBe("FarmPrompt")
		end)

		t.test("NEAR_OFFSET 은 얼려 있고 두 수(x, z)다", function()
			expect(table.isfrozen(FarmWorld.NEAR_OFFSET)).toBe(true)
			expect(#FarmWorld.NEAR_OFFSET).toBe(2)
			expect(Vector3.new(FarmWorld.NEAR_OFFSET[1], 0, FarmWorld.NEAR_OFFSET[2]).Magnitude).toBeGreaterThan(0)
		end)
	end)
end
