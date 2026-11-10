--!nonstrict
-- 10a단계 FarmSummon(민간 차량 소환 규칙·배치) 스펙. 계약: docs/stages/stage-10a.md §3.4.
-- 사양: "포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다." "소환 규칙: 플레이어마다 가장 최근에 소환한 차량 1대만 남는다." "서버 권한: 소환은 서버에서만 확정한다."
-- 설정 표는 이 파일 안의 고정값이다(Config 조정에 흔들리지 않게). 실제 Config 는 맨 아래에서만 확인한다.
return function(t)
	local expect = t.expect
	local FarmSummon = t.load("shared/Logic/FarmSummon")
	local VehicleRules = t.load("shared/Logic/VehicleRules")
	local Registry = t.load("shared/Data/Vehicles")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local RealFarm = t.load("shared/Config/Farm")
	local AssetsVehicles = t.load("shared/Assets/Vehicles")

	local CFG = {
		Summon = {
			Cooldown = 10,
			MaxTotalVehicles = 5,
			EnabledClasses = { Ground = true, Air = false, Ship = false },
			SummonFactions = { Monster = false, Military = true, Civilian = true },
		},
	}
	local FARM = {
		Candidates = { { Forward = 14, Right = 0 }, { Forward = 14, Right = 10 }, { Forward = 6, Right = -16 } },
		MaxStepUp = 5,
		MaxStepDown = 8,
		MinNormalY = 0.8,
		BoxClearance = 1,
		BoxLift = 1.5,
		BoxExtraHeight = 2,
	}

	local function input(extra)
		local base = {
			VehicleId = "Civ_Vehicle_1",
			Faction = "Civilian",
			Alive = true,
			Ready = true,
			Unlocked = true,
			HasFarmRight = false,
			Now = 1000,
			LastSummonAt = nil,
			LiveCount = 0,
			ReplacedCount = 0,
		}
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end
	local function codeOf(extra)
		return (FarmSummon.check(CFG, Registry, input(extra)))
	end

	t.describe(
		"check: 검사 순서 Invalid → Disabled → WrongFaction → NotAlive → NotReady → NotUnlocked → Cooldown → LimitReached → Ok",
		function()
			t.test("해금한 민간 차량은 Ok 이고 Source 는 Unlocked", function()
				local code, source = FarmSummon.check(CFG, Registry, input())
				expect(code).toBe("Ok")
				expect(source).toBe("Unlocked")
			end)

			t.test(
				"모든 조건이 어긋난 입력에서 하나씩 고치면 계약 순서대로 코드가 나온다",
				function()
					local bad = input({
						VehicleId = 5,
						Faction = "Military",
						Alive = false,
						Ready = false,
						Unlocked = false,
						HasFarmRight = false,
						LastSummonAt = 999,
						LiveCount = 9,
					})
					local steps = {
						{
							"Invalid",
							function()
								bad.VehicleId = "Civ_Vehicle_2"
								CFG.Summon.EnabledClasses.Ground = false
							end,
						},
						{
							"Disabled",
							function()
								CFG.Summon.EnabledClasses.Ground = true
							end,
						},
						{
							"WrongFaction",
							function()
								bad.Faction = "Civilian"
							end,
						},
						{
							"NotAlive",
							function()
								bad.Alive = true
							end,
						},
						{
							"NotReady",
							function()
								bad.Ready = true
							end,
						},
						{
							"NotUnlocked",
							function()
								bad.HasFarmRight = true
							end,
						},
						{
							"Cooldown",
							function()
								bad.LastSummonAt = nil
							end,
						},
						{
							"LimitReached",
							function()
								bad.LiveCount = 0
							end,
						},
						{ "Ok", function() end },
					}
					for _, step in steps do
						expect((FarmSummon.check(CFG, Registry, bad))).toBe(step[1])
						step[2]()
					end
					CFG.Summon.EnabledClasses.Ground = true
				end
			)

			t.test("Invalid: 문자열이 아니거나 registry 에 없는 ID", function()
				for _, bad in { 5, true, "Nope", "" } do
					expect(codeOf({ VehicleId = bad })).toBe("Invalid")
				end
				expect(codeOf({ VehicleId = "<nil>" })).toBe("Invalid")
			end)

			t.test("Disabled: 소환이 꺼진 종류는 진영·해금과 무관하게 거절", function()
				CFG.Summon.EnabledClasses.Ground = false
				expect(codeOf({})).toBe("Disabled")
				CFG.Summon.EnabledClasses.Ground = true
				expect(codeOf({ VehicleId = "Mil_Fighter_T1", Faction = "Military" })).toBe("Disabled")
			end)

			t.test(
				"WrongFaction: 민간인이 군 차량, 군인이 민간 차량, 괴수·nil, 허용 표가 꺼진 진영",
				function()
					expect(codeOf({ VehicleId = "Mil_Tank_T1" })).toBe("WrongFaction")
					expect(codeOf({ Faction = "Military" })).toBe("WrongFaction")
					expect(codeOf({ Faction = "Monster" })).toBe("WrongFaction")
					expect(codeOf({ Faction = "<nil>" })).toBe("WrongFaction")
					CFG.Summon.SummonFactions.Civilian = false
					expect(codeOf({})).toBe("WrongFaction")
					CFG.Summon.SummonFactions.Civilian = true
				end
			)

			t.test("NotAlive·NotReady 는 정확히 true 여야 통과", function()
				expect(codeOf({ Alive = false })).toBe("NotAlive")
				expect(codeOf({ Alive = "<nil>" })).toBe("NotAlive")
				expect(codeOf({ Ready = false })).toBe("NotReady")
				expect(codeOf({ Ready = "<nil>" })).toBe("NotReady")
			end)

			t.test("NotUnlocked: 해금도 파밍 권리도 없을 때만 거절(권리만 있어도 Ok)", function()
				expect(codeOf({ Unlocked = false })).toBe("NotUnlocked")
				expect(codeOf({ Unlocked = false, HasFarmRight = true })).toBe("Ok")
			end)

			t.test(
				"Source: 해금이 있으면 항상 Unlocked(파밍 권리를 아낀다), 해금이 없고 권리가 있으면 Farmed",
				function()
					local _, both = FarmSummon.check(CFG, Registry, input({ Unlocked = true, HasFarmRight = true }))
					expect(both).toBe("Unlocked")
					local _, farmed = FarmSummon.check(CFG, Registry, input({ Unlocked = false, HasFarmRight = true }))
					expect(farmed).toBe("Farmed")
					local code, none = FarmSummon.check(CFG, Registry, input({ Unlocked = false }))
					expect(code).toBe("NotUnlocked")
					expect(none).toBeNil()
				end
			)

			t.test(
				"Cooldown: 정확히 Cooldown 초가 지나면 통과(경계 포함), 직전까지 거절",
				function()
					expect(codeOf({ LastSummonAt = 991 })).toBe("Cooldown")
					expect(codeOf({ LastSummonAt = 990 })).toBe("Ok")
				end
			)

			t.test(
				"LimitReached: 대체될 이전 차량 몫을 뺀 뒤 상한과 비교(상한 미만은 Ok)",
				function()
					expect(codeOf({ LiveCount = 4 })).toBe("Ok")
					expect(codeOf({ LiveCount = 5 })).toBe("LimitReached")
					expect(codeOf({ LiveCount = 5, ReplacedCount = 1 })).toBe("Ok")
					expect(codeOf({ LiveCount = 6, ReplacedCount = 1 })).toBe("LimitReached")
				end
			)

			t.test(
				"코드 값은 VehicleRules.Code 와 같은 문자열 + NoSpace, 실패하면 Source 는 nil",
				function()
					for name, value in VehicleRules.Code do
						if FarmSummon.Code[name] ~= nil then
							expect(FarmSummon.Code[name]).toBe(value)
						end
					end
					for _, name in
						{
							"Ok",
							"Invalid",
							"Disabled",
							"WrongFaction",
							"NotAlive",
							"NotReady",
							"NotUnlocked",
							"Cooldown",
							"LimitReached",
							"Failed",
						}
					do
						expect(FarmSummon.Code[name]).toBe(VehicleRules.Code[name])
					end
					expect(FarmSummon.Code.NoSpace).toBe("NoSpace")
					local _, source = FarmSummon.check(CFG, Registry, input({ Alive = false }))
					expect(source).toBeNil()
				end
			)

			t.test("설정 오류(Summon 표·Cooldown 누락)는 error", function()
				expect(function()
					FarmSummon.check({}, Registry, input())
				end).toThrow("Summon")
				expect(function()
					FarmSummon.check({ Summon = { MaxTotalVehicles = 1 } }, Registry, input())
				end).toThrow("Cooldown")
			end)
		end
	)

	t.describe("yawDegrees·candidates: 플레이어 앞 후보 위치", function()
		local function near(a, b)
			return math.abs(a - b) < 1e-6
		end

		t.test(
			"yawDegrees = deg(atan2(-lookX, -lookZ)): -Z 정면은 0, +X 쪽은 -90, +Z 는 180, -X 쪽은 90",
			function()
				expect(FarmSummon.yawDegrees(0, -1)).toBe(0)
				expect(FarmSummon.yawDegrees(1, 0)).toBeNear(-90, 1e-9)
				expect(math.abs(FarmSummon.yawDegrees(0, 1))).toBeNear(180, 1e-9)
				expect(FarmSummon.yawDegrees(-1, 0)).toBeNear(90, 1e-9)
				expect(FarmSummon.yawDegrees(0, -7)).toBe(0) -- 길이는 상관없다
			end
		)

		t.test("yawDegrees: 길이 0·비유한이면 0", function()
			expect(FarmSummon.yawDegrees(0, 0)).toBe(0)
			expect(FarmSummon.yawDegrees(0 / 0, 1)).toBe(0)
			expect(FarmSummon.yawDegrees(1, math.huge)).toBe(0)
		end)

		t.test(
			"시선이 -Z 이면 Forward 는 -Z 쪽, Right 는 +X 쪽이다(순서 = farm.Candidates, Index 1 부터)",
			function()
				local list = FarmSummon.candidates(FARM, { x = 100, y = 5, z = 200 }, { x = 0, z = -1 })
				expect(#list).toBe(3)
				expect(list[1].Index).toBe(1)
				expect(near(list[1].x, 100) and near(list[1].z, 186)).toBe(true)
				expect(near(list[2].x, 110) and near(list[2].z, 186)).toBe(true) -- Right = +10 → +X
				expect(near(list[3].x, 84) and near(list[3].z, 194)).toBe(true) -- Forward 6, Right -16
				expect(list[3].Index).toBe(3)
				for _, candidate in list do
					expect(candidate.Yaw).toBe(0)
				end
			end
		)

		t.test("시선을 돌리면 오른쪽 = (-f.z, f.x) 로 같이 돈다(+X 를 보면 Right 는 +Z)", function()
			local list = FarmSummon.candidates(FARM, { x = 0, y = 0, z = 0 }, { x = 1, z = 0 })
			expect(near(list[1].x, 14) and near(list[1].z, 0)).toBe(true)
			expect(near(list[2].x, 14) and near(list[2].z, 10)).toBe(true)
			expect(near(list[1].Yaw, -90)).toBe(true)
			expect(near(list[3].Yaw, -90)).toBe(true)
		end)

		t.test("시선은 정규화된다(길이가 달라도 같은 후보)", function()
			local a = FarmSummon.candidates(FARM, { x = 0, y = 0, z = 0 }, { x = 3, z = 4 })
			local b = FarmSummon.candidates(FARM, { x = 0, y = 0, z = 0 }, { x = 0.3, z = 0.4 })
			for index = 1, #a do
				expect(near(a[index].x, b[index].x) and near(a[index].z, b[index].z)).toBe(true)
			end
			expect(near(a[1].x, 8.4) and near(a[1].z, 11.2)).toBe(true)
		end)

		t.test("시선이 길이 0·비유한이면 Roblox 기본 정면(0, -1)", function()
			for _, look in { { x = 0, z = 0 }, { x = 0 / 0, z = 1 }, { x = math.huge, z = 0 } } do
				local list = FarmSummon.candidates(FARM, { x = 1, y = 0, z = 1 }, look)
				expect(near(list[1].x, 1) and near(list[1].z, -13)).toBe(true)
				expect(list[1].Yaw).toBe(0)
			end
		end)

		t.test("설정 오류(Candidates 없음·Forward 비유한)는 error", function()
			expect(function()
				FarmSummon.candidates({}, { x = 0, y = 0, z = 0 }, { x = 0, z = -1 })
			end).toThrow("Candidates")
			expect(function()
				FarmSummon.candidates(
					{ Candidates = { { Forward = 0 / 0, Right = 0 } } },
					{ x = 0, y = 0, z = 0 },
					{ x = 0, z = -1 }
				)
			end).toThrow("Forward")
		end)
	end)

	t.describe("probeBox: 점검 상자", function()
		t.test("Size = 몸체 + 수평 양쪽 여유 / 높이 여유, Lift = BoxLift", function()
			local probe = FarmSummon.probeBox(FARM, { x = 6, y = 3, z = 10 })
			expect(probe.Size).toEqual({ x = 8, y = 5, z = 12 })
			expect(probe.Lift).toBe(1.5)
			-- Assets/Vehicles[ID].Size 는 { x, y, z } 배열이다 — 같은 결과
			expect(FarmSummon.probeBox(FARM, { 6, 3, 10 }).Size).toEqual({ x = 8, y = 5, z = 12 })
		end)
	end)

	t.describe(
		"evaluate: 지면 판정 NoGround → Water → Steep → StepUp → StepDown → Blocked → Ok",
		function()
			local function probe(extra)
				local base =
					{ OriginFootY = 10, HitGround = true, GroundY = 10, NormalY = 1, IsWater = false, Overlaps = 0 }
				for key, value in extra or {} do
					base[key] = if value == "<nil>" then nil else value
				end
				return base
			end
			local function verdict(extra)
				local ok, code = FarmSummon.evaluate(FARM, probe(extra))
				return (if ok then "OK:" else "NO:") .. code
			end

			t.test("평평하고 빈 땅은 (true, Ok)", function()
				local ok, code = FarmSummon.evaluate(FARM, probe())
				expect(ok).toBe(true)
				expect(code).toBe("Ok")
			end)

			t.test(
				"모든 조건이 어긋난 입력에서 하나씩 고치면 계약 순서대로 코드가 나온다",
				function()
					local bad = probe({ HitGround = false, IsWater = true, NormalY = 0.1, GroundY = 30, Overlaps = 3 })
					local steps = {
						{
							"NoGround",
							function()
								bad.HitGround = true
							end,
						},
						{
							"Water",
							function()
								bad.IsWater = false
							end,
						},
						{
							"Steep",
							function()
								bad.NormalY = 1
							end,
						},
						{
							"StepUp",
							function()
								bad.GroundY = -30
							end,
						},
						{
							"StepDown",
							function()
								bad.GroundY = 10
							end,
						},
						{
							"Blocked",
							function()
								bad.Overlaps = 0
							end,
						},
						{ "Ok", function() end },
					}
					for _, step in steps do
						local ok, code = FarmSummon.evaluate(FARM, bad)
						expect(code).toBe(step[1])
						expect(ok).toBe(step[1] == "Ok")
						step[2]()
					end
				end
			)

			t.test("NoGround: 맞은 곳이 없거나 GroundY·NormalY 가 비유한", function()
				expect(verdict({ HitGround = false })).toBe("NO:NoGround")
				expect(verdict({ GroundY = "<nil>" })).toBe("NO:NoGround")
				expect(verdict({ NormalY = "<nil>" })).toBe("NO:NoGround")
				expect(verdict({ GroundY = 0 / 0 })).toBe("NO:NoGround")
				expect(verdict({ NormalY = math.huge })).toBe("NO:NoGround")
			end)

			t.test(
				"경계 값은 통과, 조금이라도 넘으면 거절(경사·오르막·내리막·겹침)",
				function()
					expect(verdict({ NormalY = 0.8 })).toBe("OK:Ok")
					expect(verdict({ NormalY = 0.79 })).toBe("NO:Steep")
					expect(verdict({ GroundY = 15 })).toBe("OK:Ok") -- MaxStepUp 5
					expect(verdict({ GroundY = 15.01 })).toBe("NO:StepUp")
					expect(verdict({ GroundY = 2 })).toBe("OK:Ok") -- MaxStepDown 8
					expect(verdict({ GroundY = 1.99 })).toBe("NO:StepDown")
					expect(verdict({ Overlaps = 0 })).toBe("OK:Ok")
					expect(verdict({ Overlaps = 1 })).toBe("NO:Blocked")
				end
			)

			t.test("Overlaps 를 아직 모르면 0 으로 넘겨 앞 단계만 판정할 수 있다", function()
				expect(verdict({ Overlaps = 0, IsWater = true })).toBe("NO:Water")
			end)

			t.test("설정 값(MinNormalY 등) 누락은 error", function()
				expect(function()
					FarmSummon.evaluate({}, probe())
				end).toThrow("MinNormalY")
			end)
		end
	)

	t.describe("실제 Config 와 맞물린다", function()
		t.test("실제 Config.Vehicle 의 민간 소환 허용으로 민간 차량 2종이 Ok(해금 시)", function()
			for _, id in { "Civ_Vehicle_1", "Civ_Vehicle_2" } do
				local code, source = FarmSummon.check(VehicleConfig, Registry, input({ VehicleId = id, Now = 1e6 }))
				expect(code).toBe("Ok")
				expect(source).toBe("Unlocked")
			end
		end)

		t.test(
			"실제 Config.Farm.Summon 으로 후보·점검 상자가 만들어진다(Assets 차량 몸체 크기 사용)",
			function()
				local list = FarmSummon.candidates(RealFarm.Summon, { x = 0, y = 0, z = 0 }, { x = 0, z = -1 })
				expect(#list).toBe(#RealFarm.Summon.Candidates)
				local body = AssetsVehicles.Civ_Vehicle_1.Size
				local probe = FarmSummon.probeBox(RealFarm.Summon, body)
				expect(probe.Size.x).toBeGreaterThan(body[1])
				expect(probe.Lift).toBe(RealFarm.Summon.BoxLift)
			end
		)
	end)
end
