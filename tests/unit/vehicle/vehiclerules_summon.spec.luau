--!nonstrict
-- 6a단계 vehicle-logic: Logic/VehicleRules 소환 규칙(검증 순서·패드·플레이어당 1대·항모 예외·쿨다운·상한). 계약: docs/stages/stage-6a.md §3.1·§9.2.
return function(t)
	local expect = t.expect
	local Rules = t.load("shared/Logic/VehicleRules")
	local Registry = t.load("shared/Data/Vehicles")
	local Config = t.load("shared/Config/Vehicle")
	local TableUtil = t.load("shared/Util/TableUtil")

	local Code = Rules.Code
	local SUMMON = Config.Summon
	-- 7a: 함선 소환이 켜져서 'Disabled' 경로는 종류 스위치를 끈 설정 사본으로 확인한다(소환이 꺼진 종류가 이제 기본 설정에는 없다)
	local ShipsOff = TableUtil.deepCopy(Config)
	ShipsOff.Summon.EnabledClasses.Ship = false

	-- extra 에서 "<nil>" 은 그 키를 nil 로 지운다
	local function overlay(base, extra)
		for key, value in extra or {} do
			base[key] = if value == "<nil>" then nil else value
		end
		return base
	end

	local function input(extra)
		return overlay({
			VehicleId = "Mil_Tank_T1",
			Faction = "Military",
			Alive = true,
			Ready = true,
			Unlocked = true,
			Now = 1000,
			LastSummonAt = nil,
			PlayerPos = { x = 0, z = 0 },
			Pads = { { Id = "G1", Kind = "Ground", x = 20, z = 0, Yaw = 90 } },
			Vehicles = {},
			LiveCount = 0,
			ReplacedCount = 0,
		}, extra)
	end

	t.describe("소환은 서버에서만 확정: 검증 코드 하나씩", function()
		t.test("모든 조건을 갖추면 Ok 와 선택된 패드를 돌려준다", function()
			local code, pad = Rules.checkSummon(Config, Registry, input())
			expect(code).toBe(Code.Ok)
			expect(pad.Id).toBe("G1")
			expect(pad.Yaw).toBe(90)
		end)

		local cases = {
			{ "Invalid: 모르는 차량 ID", { VehicleId = "Nope" }, Code.Invalid },
			{ "Invalid: ID 가 nil", { VehicleId = "<nil>" }, Code.Invalid },
			{ "Invalid: ID 가 숫자", { VehicleId = 7 }, Code.Invalid },
			{ "Invalid: ID 가 표", { VehicleId = { "Mil_Tank_T1" } }, Code.Invalid },
			{
				"Disabled: 함선 종류를 끄면 항모는 소환 불가",
				{ VehicleId = "Mil_Carrier_T1" },
				Code.Disabled,
				ShipsOff,
			},
			{
				"Disabled: 함선 종류를 끄면 구축함도 불가",
				{ VehicleId = "Mil_Destroyer_T1" },
				Code.Disabled,
				ShipsOff,
			},
			{ "WrongFaction: 진영 없음", { Faction = "<nil>" }, Code.WrongFaction },
			{ "WrongFaction: 괴수", { Faction = "Monster" }, Code.WrongFaction },
			{ "WrongFaction: 민간인이 군 차량", { Faction = "Civilian" }, Code.WrongFaction },
			{
				"WrongFaction: 군인이 민간 차량(6a 는 소환 불가)",
				{ VehicleId = "Civ_Vehicle_1" },
				Code.WrongFaction,
			},
			{ "NotAlive", { Alive = false }, Code.NotAlive },
			{ "NotReady", { Ready = false }, Code.NotReady },
			{ "NotUnlocked: 해금하지 않은 차량", { Unlocked = false }, Code.NotUnlocked },
			{ "Cooldown", { LastSummonAt = 999 }, Code.Cooldown },
			{ "NoPad: 패드 목록이 비었다", { Pads = {} }, Code.NoPad },
			{ "NoPad: 플레이어 위치를 모른다", { PlayerPos = "<nil>" }, Code.NoPad },
			{ "PadBusy: 패드 위에 차량이 있다", { Vehicles = { { x = 20, z = 0 } } }, Code.PadBusy },
			{ "LimitReached", { LiveCount = SUMMON.MaxTotalVehicles }, Code.LimitReached },
		}
		for _, case in cases do
			t.test(case[1], function()
				local code, pad = Rules.checkSummon(case[4] or Config, Registry, input(case[2]))
				expect(code).toBe(case[3])
				expect(pad).toBeNil()
			end)
		end

		t.test("해금 확인은 입력의 Unlocked 만 본다(차량 ID 가 같아도 false 면 거절)", function()
			for _, unlocked in { false, nil } do
				expect(Rules.checkSummon(Config, Registry, input({ Unlocked = unlocked }))).toBe(Code.NotUnlocked)
			end
		end)
	end)

	t.describe(
		"검사 순서: Invalid → Disabled → WrongFaction → NotAlive → NotReady → NotUnlocked → Cooldown → NoPad → LimitReached",
		function()
			local failures = {
				{ Code.Invalid, { VehicleId = "Nope" } },
				{ Code.Disabled, { VehicleId = "Mil_Carrier_T1" } },
				{ Code.WrongFaction, { Faction = "Civilian" } },
				{ Code.NotAlive, { Alive = false } },
				{ Code.NotReady, { Ready = false } },
				{ Code.NotUnlocked, { Unlocked = false } },
				{ Code.Cooldown, { LastSummonAt = 1000 } },
				{ Code.NoPad, { Pads = {} } },
				{ Code.LimitReached, { LiveCount = SUMMON.MaxTotalVehicles } },
			}
			for index, failure in failures do
				t.test(failure[1] .. " 는 그 뒤의 모든 실패보다 먼저 나온다", function()
					local data = input()
					for later = #failures, index, -1 do -- 뒤쪽 실패부터 덮어써서 앞쪽(우선) 실패의 VehicleId 가 이긴다
						overlay(data, failures[later][2])
					end
					expect((Rules.checkSummon(ShipsOff, Registry, data))).toBe(failure[1])
				end)
			end

			t.test("PadBusy 는 LimitReached 보다 먼저 나온다", function()
				local data = input({ Vehicles = { { x = 20, z = 0 } }, LiveCount = SUMMON.MaxTotalVehicles })
				expect((Rules.checkSummon(Config, Registry, data))).toBe(Code.PadBusy)
			end)
		end
	)

	t.describe("쿨다운 경계", function()
		t.test(
			"마지막 성공 소환 뒤 Cooldown 초가 정확히 지나면 소환된다(미만이면 Cooldown)",
			function()
				local last = 500
				expect(
					(Rules.checkSummon(Config, Registry, input({ LastSummonAt = last, Now = last + SUMMON.Cooldown })))
				).toBe(Code.Ok)
				expect(
					(
						Rules.checkSummon(
							Config,
							Registry,
							input({ LastSummonAt = last, Now = last + SUMMON.Cooldown - 0.001 })
						)
					)
				).toBe(Code.Cooldown)
			end
		)

		t.test("cooldownLeft: 남은 시간(0 이상), 기록이 없으면 0", function()
			expect(Rules.cooldownLeft(Config, 100, nil)).toBe(0)
			expect(Rules.cooldownLeft(Config, 100, 100)).toBe(SUMMON.Cooldown)
			expect(Rules.cooldownLeft(Config, 100 + SUMMON.Cooldown / 2, 100)).toBeNear(SUMMON.Cooldown / 2, 1e-9)
			expect(Rules.cooldownLeft(Config, 100 + SUMMON.Cooldown, 100)).toBe(0)
			expect(Rules.cooldownLeft(Config, 100 + SUMMON.Cooldown * 5, 100)).toBe(0)
		end)
	end)

	t.describe("지상 차량은 기지에서 소환(패드 선택 pickPad)", function()
		local function pad(id, kind, x, z)
			return { Id = id, Kind = kind, x = x, z = z, Yaw = 0 }
		end
		local origin = { x = 0, z = 0 }

		t.test("종류가 맞는 패드만 후보다(항공 패드는 지상 차량에 쓰지 않는다)", function()
			local status = Rules.pickPad(Config, "Ground", { pad("A1", "Air", 5, 0) }, origin, {})
			expect(status).toBe("NoPad")
			local ok, chosen = Rules.pickPad(
				Config,
				"Ground",
				{ pad("A1", "Air", 5, 0), pad("G1", "Ground", 30, 0) },
				origin,
				{}
			)
			expect(ok).toBe("Ready")
			expect(chosen.Id).toBe("G1")
		end)

		t.test(
			"범위 경계: 수평 거리 == Range 는 후보, 넘으면 NoPad(높이는 보지 않는다)",
			function()
				expect((Rules.pickPad(Config, "Ground", { pad("G1", "Ground", SUMMON.Range, 0) }, origin, {}))).toBe(
					"Ready"
				)
				expect((Rules.pickPad(Config, "Ground", { pad("G1", "Ground", SUMMON.Range + 0.01, 0) }, origin, {}))).toBe(
					"NoPad"
				)
				-- 대각선도 수평 유클리드 거리
				local d = SUMMON.Range / math.sqrt(2)
				expect((Rules.pickPad(Config, "Ground", { pad("G1", "Ground", d, d) }, origin, {}))).toBe("Ready")
				expect((Rules.pickPad(Config, "Ground", { pad("G1", "Ground", d + 0.1, d + 0.1) }, origin, {}))).toBe(
					"NoPad"
				)
			end
		)

		t.test("플레이어에 가장 가까운 자유 패드를 고른다(입력 순서와 무관)", function()
			local pads = { pad("far", "Ground", 60, 0), pad("near", "Ground", 10, 5), pad("mid", "Ground", 30, 0) }
			local _, chosen = Rules.pickPad(Config, "Ground", pads, origin, {})
			expect(chosen.Id).toBe("near")
			local reversed = { pads[3], pads[2], pads[1] }
			local _, again = Rules.pickPad(Config, "Ground", reversed, origin, {})
			expect(again.Id).toBe("near")
		end)

		t.test("거리가 같으면 Id 사전순으로 고른다", function()
			local pads = { pad("B", "Ground", 10, 0), pad("A", "Ground", -10, 0), pad("C", "Ground", 0, 10) }
			local _, chosen = Rules.pickPad(Config, "Ground", pads, origin, {})
			expect(chosen.Id).toBe("A")
		end)

		t.test(
			"점유 경계: 차량이 패드 중심에서 PadOccupyRadius 이내(포함)면 사용 중, 밖이면 자유",
			function()
				local pads = { pad("G1", "Ground", 20, 0) }
				local atEdge = { { x = 20 + SUMMON.PadOccupyRadius, z = 0 } }
				local outside = { { x = 20 + SUMMON.PadOccupyRadius + 0.01, z = 0 } }
				expect((Rules.pickPad(Config, "Ground", pads, origin, atEdge))).toBe("Busy")
				expect((Rules.pickPad(Config, "Ground", pads, origin, outside))).toBe("Ready")
			end
		)

		t.test(
			"가장 가까운 패드가 사용 중이면 다음으로 가까운 자유 패드, 모두 사용 중이면 Busy",
			function()
				local pads = { pad("near", "Ground", 10, 0), pad("far", "Ground", 40, 0) }
				local _, chosen = Rules.pickPad(Config, "Ground", pads, origin, { { x = 10, z = 0 } })
				expect(chosen.Id).toBe("far")
				local status, none =
					Rules.pickPad(Config, "Ground", pads, origin, { { x = 10, z = 0 }, { x = 40, z = 3 } })
				expect(status).toBe("Busy")
				expect(none).toBeNil()
			end
		)

		t.test("범위 밖의 사용 중 패드는 Busy 가 아니라 NoPad 로 센다", function()
			local pads = { pad("out", "Ground", SUMMON.Range + 50, 0) }
			expect((Rules.pickPad(Config, "Ground", pads, origin, { { x = SUMMON.Range + 50, z = 0 } }))).toBe("NoPad")
		end)

		t.test("플레이어 위치가 없거나 유한하지 않으면 NoPad", function()
			local pads = { pad("G1", "Ground", 1, 1) }
			expect((Rules.pickPad(Config, "Ground", pads, nil, {}))).toBe("NoPad")
			expect((Rules.pickPad(Config, "Ground", pads, { x = 0 / 0, z = 0 }, {}))).toBe("NoPad")
			expect((Rules.pickPad(Config, "Ground", pads, { x = math.huge, z = 0 }, {}))).toBe("NoPad")
		end)

		t.test("Config 에 Range·PadOccupyRadius 가 없으면 설정 오류", function()
			local broken = TableUtil.deepCopy(Config)
			broken.Summon.Range = nil
			expect(function()
				Rules.pickPad(broken, "Ground", {}, origin, {})
			end).toThrow("Range")
		end)
	end)

	t.describe("서버 전체 차량 상한(대체 몫을 뺀 뒤 비교)", function()
		local max = SUMMON.MaxTotalVehicles
		t.test("LiveCount - ReplacedCount 가 상한 미만이면 Ok, 이상이면 LimitReached", function()
			expect((Rules.checkSummon(Config, Registry, input({ LiveCount = max - 1 })))).toBe(Code.Ok)
			expect((Rules.checkSummon(Config, Registry, input({ LiveCount = max })))).toBe(Code.LimitReached)
			expect((Rules.checkSummon(Config, Registry, input({ LiveCount = max + 5 })))).toBe(Code.LimitReached)
		end)
		t.test(
			"이전 차량을 대체하는 몫은 센 차량에서 뺀다(꽉 찬 서버에서도 내 차를 바꿀 수 있다)",
			function()
				expect((Rules.checkSummon(Config, Registry, input({ LiveCount = max, ReplacedCount = 1 })))).toBe(
					Code.Ok
				)
				expect((Rules.checkSummon(Config, Registry, input({ LiveCount = max + 1, ReplacedCount = 1 })))).toBe(
					Code.LimitReached
				)
			end
		)
	end)

	t.describe(
		"소환 규칙: 플레이어마다 가장 최근에 소환한 차량 1대만 남는다(planResummon)",
		function()
			-- 시험용 레지스트리: 일반 A·B, 항모 C·D(서로 다른 ID)
			local function info(keep)
				return {
					Class = "Ground",
					Faction = "Military",
					SummonPadKind = "Ground",
					KeepOnResummon = keep,
					Seats = { Driver = "SeatDriver", Passengers = {} },
					Sort = 1,
				}
			end
			local registry = {
				List = { "A", "B", "C", "D" },
				Classes = {},
				PadKinds = {},
				Info = { A = info(false), B = info(false), C = info(true), D = info(true) },
			}
			local function owned(...)
				local list = {}
				for index, id in { ... } do
					table.insert(list, { Key = "k" .. index, VehicleId = id })
				end
				return list
			end

			t.test(
				"일반 차량을 새로 소환하면 이전 일반 차량은 전부 디스폰 대상(종류가 달라도, 입력 순서 그대로)",
				function()
					expect(Rules.planResummon(registry, owned("A", "B"), "A")).toEqual({ "k1", "k2" })
					expect(Rules.planResummon(registry, owned("B"), "A")).toEqual({ "k1" })
				end
			)

			t.test("예외로 항공모함은 이 규칙으로 사라지지 않는다", function()
				expect(Rules.planResummon(registry, owned("C", "A", "D"), "B")).toEqual({ "k2" })
				expect(Rules.planResummon(registry, owned("C"), "A")).toEqual({})
			end)

			t.test(
				"새 항모를 소환하면 이전 항모만 교체된다(같은 ID 의 항모만, 일반 차량·다른 항모는 그대로)",
				function()
					expect(Rules.planResummon(registry, owned("C", "A", "D", "C"), "C")).toEqual({ "k1", "k4" })
					expect(Rules.planResummon(registry, owned("A", "B"), "C")).toEqual({})
					expect(Rules.planResummon(registry, owned("D"), "C")).toEqual({})
				end
			)

			t.test(
				"소유 차량이 없으면 빈 목록(맵 기본 차량은 소유 목록에 없어 규칙과 무관하다)",
				function()
					expect(Rules.planResummon(registry, {}, "A")).toEqual({})
					expect(Rules.planResummon(registry, {}, "C")).toEqual({})
				end
			)

			t.test(
				"모르는 새 차량 ID 는 아무것도 디스폰하지 않고, 모르는 소유 항목은 건드리지 않는다",
				function()
					expect(Rules.planResummon(registry, owned("A", "B"), "Nope")).toEqual({})
					expect(Rules.planResummon(registry, owned("Ghost", "A"), "B")).toEqual({ "k2" })
				end
			)

			t.test(
				"진짜 레지스트리: 전차 소환은 이전 미사일 발사기를 없애고, 항모는 남긴다",
				function()
					local list = {
						{ Key = "launcher", VehicleId = "Mil_MissileLauncher_T1" },
						{ Key = "carrier", VehicleId = "Mil_Carrier_T1" },
					}
					expect(Rules.planResummon(Registry, list, "Mil_Tank_T1")).toEqual({ "launcher" })
					expect(Rules.planResummon(Registry, list, "Mil_Carrier_T1")).toEqual({ "carrier" })
				end
			)

			t.test("입력 목록은 바뀌지 않는다", function()
				local list = owned("A", "C", "B")
				local snapshot = TableUtil.deepCopy(list)
				Rules.planResummon(registry, list, "A")
				expect(list).toEqual(snapshot)
			end)
		end
	)

	t.test("checkSummon 은 입력을 바꾸지 않고 같은 입력에 같은 결과(결정적)", function()
		local data = input({ Vehicles = { { x = 1, z = 2 } }, LastSummonAt = 3 })
		local snapshot = TableUtil.deepCopy(data)
		local first = { Rules.checkSummon(Config, Registry, data) }
		local second = { Rules.checkSummon(Config, Registry, data) }
		expect(data).toEqual(snapshot)
		expect(first).toEqual(second)
	end)

	t.test("Config 에 Summon 표나 MaxTotalVehicles 가 없으면 설정 오류", function()
		expect(function()
			Rules.checkSummon({}, Registry, input())
		end).toThrow("Summon")
		local broken = TableUtil.deepCopy(Config)
		broken.Summon.MaxTotalVehicles = nil
		expect(function()
			Rules.checkSummon(broken, Registry, input())
		end).toThrow("MaxTotalVehicles")
	end)
end
