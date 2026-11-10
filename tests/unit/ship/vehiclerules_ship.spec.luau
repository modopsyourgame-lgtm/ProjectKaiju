--!nonstrict
-- 7a단계 ship-logic: Logic/VehicleRules 추가(rangeFor·pickPad 종류별 범위·deckExitCandidates). 계약: docs/stages/stage-7a.md §3.5·§9.2, 결정 D-172·D-179·D-183.
-- 사양 문장: "지상 차량과 항공기는 기지에서, 함선은 해군기지 앞바다에서 소환한다" — 함선 소환 지점은 앞바다라 Ship 만 범위가 크다. 하차는 갑판 위 좌석 곁(물에 빠지지 않게).
return function(t)
	local expect = t.expect
	local Rules = t.load("shared/Logic/VehicleRules")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Config = t.load("shared/Config/Vehicle")
	local Ship = t.load("shared/Config/Ship")

	local SUMMON = Config.Summon
	local SHIP_RANGE = SUMMON.RangeByKind.Ship
	local ORIGIN = { x = 0, z = 0 }

	local function pad(id, kind, x, z)
		return { Id = id, Kind = kind, x = x, z = z, Yaw = 0 }
	end

	local function cfgWith(summon)
		return { Summon = summon }
	end

	t.describe("rangeFor: 종류별 범위, 없으면 기본 Range", function()
		t.test("RangeByKind 에 있는 종류(Ship)는 그 값, 없는 종류(Ground·Air)는 Range", function()
			expect(Rules.rangeFor(Config, "Ship")).toBe(SHIP_RANGE)
			expect(Rules.rangeFor(Config, "Ground")).toBe(SUMMON.Range)
			expect(Rules.rangeFor(Config, "Air")).toBe(SUMMON.Range)
			expect(Rules.rangeFor(Config, "Unknown")).toBe(SUMMON.Range)
			expect(SHIP_RANGE).toBeGreaterThan(SUMMON.Range) -- 함선 지점은 앞바다
		end)

		t.test("RangeByKind 자체가 없거나 값이 유한한 숫자가 아니면 기본 Range", function()
			for _, byKind in
				{ "<nil>", {}, { Ship = "far" }, { Ship = 0 / 0 }, { Ship = math.huge }, { Ship = true }, "text" }
			do
				local summon = { Range = 90, RangeByKind = if byKind == "<nil>" then nil else byKind }
				expect(Rules.rangeFor(cfgWith(summon), "Ship")).toBe(90)
			end
		end)

		t.test(
			"종류별 값은 0 이나 음수여도 유한한 숫자면 그대로(범위 0 = 겹쳐야 닿음)",
			function()
				expect(Rules.rangeFor(cfgWith({ Range = 90, RangeByKind = { Ship = 0 } }), "Ship")).toBe(0)
				expect(Rules.rangeFor(cfgWith({ Range = 90, RangeByKind = { Ship = -5 } }), "Ship")).toBe(-5)
			end
		)

		t.test(
			"종류별 값이 있으면 기본 Range 가 없어도 된다, 둘 다 없으면 설정 오류(error)",
			function()
				expect(Rules.rangeFor(cfgWith({ RangeByKind = { Ship = 100 } }), "Ship")).toBe(100)
				expect(function()
					Rules.rangeFor(cfgWith({ RangeByKind = { Ship = 100 } }), "Ground")
				end).toThrow("Range")
				expect(function()
					Rules.rangeFor(cfgWith({ Range = "x" }), "Ship")
				end).toThrow("Range")
				expect(function()
					Rules.rangeFor({}, "Ship")
				end).toThrow("Summon")
			end
		)

		t.test("입력(cfg)을 바꾸지 않는다", function()
			local copy = TableUtil.deepCopy(Config)
			Rules.rangeFor(Config, "Ship")
			expect(Config).toEqual(copy)
		end)
	end)

	t.describe(
		"pickPad 는 rangeFor 의 범위를 쓴다(Ship 에만 큰 범위, 다른 종류에는 영향 없음)",
		function()
			t.test(
				"함선 지점은 기본 Range 를 넘어도 RangeByKind.Ship 이내면 Ready, 경계 포함·초과는 NoPad",
				function()
					local far = SUMMON.Range + 40
					local status, chosen = Rules.pickPad(Config, "Ship", { pad("S1", "Ship", far, 0) }, ORIGIN, {})
					expect(status).toBe(Rules.PadStatus.Ready)
					expect(chosen.Id).toBe("S1")
					expect((Rules.pickPad(Config, "Ship", { pad("S1", "Ship", SHIP_RANGE, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.Ready
					)
					expect((Rules.pickPad(Config, "Ship", { pad("S1", "Ship", SHIP_RANGE + 0.01, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.NoPad
					)
				end
			)

			t.test("같은 거리(기본 Range 초과)의 지상·항공 패드는 여전히 NoPad", function()
				local far = SUMMON.Range + 40
				for _, kind in { "Ground", "Air" } do
					expect((Rules.pickPad(Config, kind, { pad("P1", kind, far, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.NoPad
					)
					expect((Rules.pickPad(Config, kind, { pad("P1", kind, SUMMON.Range, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.Ready
					)
					expect((Rules.pickPad(Config, kind, { pad("P1", kind, SUMMON.Range + 0.01, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.NoPad
					)
				end
			end)

			t.test(
				"종류 필터는 그대로: 먼 함선 지점은 지상 소환에, 가까운 지상 패드는 함선 소환에 쓰이지 않는다",
				function()
					expect((Rules.pickPad(Config, "Ground", { pad("S1", "Ship", 10, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.NoPad
					)
					expect((Rules.pickPad(Config, "Ship", { pad("G1", "Ground", 10, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.NoPad
					)
				end
			)

			t.test(
				"함선 지점 선택: 가장 가까운 자유 지점·같은 거리면 Id 사전순·점유 지점은 건너뜀·모두 점유면 Busy",
				function()
					local pads = { pad("S3", "Ship", 150, 0), pad("S1", "Ship", 150, 0), pad("S2", "Ship", 190, 0) }
					local _, chosen = Rules.pickPad(Config, "Ship", pads, ORIGIN, {})
					expect(chosen.Id).toBe("S1")
					local _, second = Rules.pickPad(Config, "Ship", pads, ORIGIN, { { x = 150, z = 0 } })
					expect(second.Id).toBe("S2")
					local status, none =
						Rules.pickPad(Config, "Ship", pads, ORIGIN, { { x = 150, z = 0 }, { x = 190, z = 0 } })
					expect(status).toBe(Rules.PadStatus.Busy)
					expect(none).toBeNil()
				end
			)

			t.test(
				"선체 상자 Hull: 중심이 멀어도 선체가 지점에 걸친 함선은 사용 중(경계 포함), 방향을 따라 옆 지점은 막지 않는다",
				function()
					-- 항모(폭 40·길이 200): 길이 방향이 월드 X(Yaw 270 → 로컬 X 축 = 월드 Z). 중심 (90, 0), 지점 S1 = (150, 0)
					local carrier = { x = 90, z = 0, Hull = { HalfX = 20, HalfZ = 100, AxisX = 0, AxisZ = 1 } }
					local s1 = { pad("S1", "Ship", 150, 0) }
					expect((Rules.pickPad(Config, "Ship", s1, ORIGIN, { carrier }))).toBe(Rules.PadStatus.Busy)
					-- Hull 이 없으면 6a 와 같다(중심 거리 60 > PadOccupyRadius → 자유)
					expect((Rules.pickPad(Config, "Ship", s1, ORIGIN, { { x = 90, z = 0 } }))).toBe(
						Rules.PadStatus.Ready
					)
					-- 길이 끝 경계: 선체 끝(x = 190)에서 PadOccupyRadius 만큼 떨어진 지점까지 사용 중, 조금 더 멀면 자유
					local function carrierAt(x)
						return { x = x, z = 0, Hull = carrier.Hull }
					end
					local pad0 = { pad("S1", "Ship", 0, 0) }
					expect((Rules.pickPad(Config, "Ship", pad0, ORIGIN, { carrierAt(100 + 14) }))).toBe(
						Rules.PadStatus.Busy
					)
					expect((Rules.pickPad(Config, "Ship", pad0, ORIGIN, { carrierAt(100 + 14 + 0.01) }))).toBe(
						Rules.PadStatus.Ready
					)
					-- 폭 쪽: 옆 지점(Z 간격 90)은 반폭 20 + 14 < 90 이라 자유(나란한 함선 지점이 서로 막지 않는다)
					local side = { pad("S2", "Ship", 90, 90) }
					expect((Rules.pickPad(Config, "Ship", side, ORIGIN, { carrierAt(90) }))).toBe(Rules.PadStatus.Ready)
					-- 같은 선체를 90도 돌리면(길이가 Z 방향) 옆 지점이 걸린다 — 방향이 판정에 쓰인다
					local turned = { x = 90, z = 0, Hull = { HalfX = 20, HalfZ = 100, AxisX = 1, AxisZ = 0 } }
					expect((Rules.pickPad(Config, "Ship", side, ORIGIN, { turned }))).toBe(Rules.PadStatus.Busy)
					-- 다른 지점 S2 는 영향을 안 받으면 자유로 남는다
					local both = { pad("S1", "Ship", 150, 0), pad("S2", "Ship", 150, 100) }
					local _, chosen = Rules.pickPad(Config, "Ship", both, ORIGIN, { carrier })
					expect(chosen.Id).toBe("S2")
				end
			)

			t.test(
				"Hull 이 유효하지 않으면 무시한다(중심 거리 규칙만), 축 길이가 0 이면 대각선 반 원으로 보수적으로 본다",
				function()
					local pads = { pad("S1", "Ship", 100, 0) }
					local outside = 100 + SUMMON.PadOccupyRadius + 5
					for _, hull in
						{
							"big",
							{ HalfX = "a", HalfZ = 10, AxisX = 1, AxisZ = 0 },
							{ HalfX = 0 / 0, HalfZ = 10, AxisX = 1, AxisZ = 0 },
							{ HalfX = math.huge, HalfZ = 10, AxisX = 1, AxisZ = 0 },
							{ HalfX = -5, HalfZ = 10, AxisX = 1, AxisZ = 0 },
							{ HalfX = 5, HalfZ = -10, AxisX = 1, AxisZ = 0 },
						}
					do
						expect((Rules.pickPad(Config, "Ship", pads, ORIGIN, { { x = outside, z = 0, Hull = hull } }))).toBe(
							Rules.PadStatus.Ready
						)
						expect(
							(
								Rules.pickPad(
									Config,
									"Ship",
									pads,
									ORIGIN,
									{ { x = 100 + SUMMON.PadOccupyRadius, z = 0, Hull = hull } }
								)
							)
						).toBe(Rules.PadStatus.Busy)
					end
					-- 방향 불명(축 0·NaN): 반 크기 (20, 100) → 대각선 반 ≈ 101.98, 그 + 14 이내면 사용 중
					local reach = math.sqrt(20 * 20 + 100 * 100) + SUMMON.PadOccupyRadius
					for _, axis in { { 0, 0 }, { 0 / 0, 1 }, { math.huge, 0 } } do
						local hull = { HalfX = 20, HalfZ = 100, AxisX = axis[1], AxisZ = axis[2] }
						expect(
							(
								Rules.pickPad(
									Config,
									"Ship",
									pads,
									ORIGIN,
									{ { x = 100 - reach + 0.01, z = 0, Hull = hull } }
								)
							)
						).toBe(Rules.PadStatus.Busy)
						expect(
							(
								Rules.pickPad(
									Config,
									"Ship",
									pads,
									ORIGIN,
									{ { x = 100 - reach - 0.01, z = 0, Hull = hull } }
								)
							)
						).toBe(Rules.PadStatus.Ready)
					end
				end
			)

			t.test("checkSummon 도 Hull 로 점유를 본다(PadBusy)", function()
				local registry = {
					List = { "Mil_Destroyer_T1" },
					Classes = { "Ship" },
					PadKinds = { "Ship" },
					Info = {
						Mil_Destroyer_T1 = {
							Class = "Ship",
							Faction = "Military",
							SummonPadKind = "Ship",
							KeepOnResummon = false,
							Seats = { Driver = "DriverSeat", Passengers = {} },
							Sort = 1,
						},
					},
				}
				local cfg = {
					Summon = {
						EnabledClasses = { Ship = true },
						SummonFactions = { Military = true },
						Cooldown = 0,
						Range = 90,
						RangeByKind = { Ship = 220 },
						PadOccupyRadius = 14,
						MaxTotalVehicles = 10,
					},
				}
				local function input(vehicles)
					return {
						VehicleId = "Mil_Destroyer_T1",
						Faction = "Military",
						Alive = true,
						Ready = true,
						Unlocked = true,
						Now = 100,
						PlayerPos = ORIGIN,
						Pads = { pad("S1", "Ship", 150, 0) },
						Vehicles = vehicles,
						LiveCount = 0,
						ReplacedCount = 0,
					}
				end
				expect((Rules.checkSummon(cfg, registry, input({ { x = 90, z = 0 } })))).toBe(Rules.Code.Ok)
				expect(
					(
						Rules.checkSummon(
							cfg,
							registry,
							input({ { x = 90, z = 0, Hull = { HalfX = 20, HalfZ = 100, AxisX = 0, AxisZ = 1 } } })
						)
					)
				).toBe(Rules.Code.PadBusy)
			end)

			t.test(
				"설정 사본에서 Ship 범위를 줄이면 그 값으로 판정한다(하드코딩 없음)",
				function()
					local copy = TableUtil.deepCopy(Config)
					copy.Summon.RangeByKind.Ship = 100
					expect((Rules.pickPad(copy, "Ship", { pad("S1", "Ship", 100, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.Ready
					)
					expect((Rules.pickPad(copy, "Ship", { pad("S1", "Ship", 100.5, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.NoPad
					)
					copy.Summon.RangeByKind = nil
					expect((Rules.pickPad(copy, "Ship", { pad("S1", "Ship", 100, 0) }, ORIGIN, {}))).toBe(
						Rules.PadStatus.NoPad
					)
				end
			)

			t.test("플레이어 위치가 없거나 비유한이면 NoPad(6a 와 같다)", function()
				expect((Rules.pickPad(Config, "Ship", { pad("S1", "Ship", 0, 0) }, nil, {}))).toBe(
					Rules.PadStatus.NoPad
				)
				expect((Rules.pickPad(Config, "Ship", { pad("S1", "Ship", 0, 0) }, { x = 0 / 0, z = 0 }, {}))).toBe(
					Rules.PadStatus.NoPad
				)
			end)
		end
	)

	t.describe("deckExitCandidates: 좌석 곁 갑판 위 하차 후보", function()
		local EXIT = Ship.Exit
		local SEAT = { x = 10, y = 20, z = 30 }

		t.test(
			"이름 순서 = Candidates, 높이 = 좌석 y + Lift, 수평 = 좌석 ± SideOffset(앞 = -Z 이면 오른쪽 = +X)",
			function()
				local result = Rules.deckExitCandidates(EXIT, SEAT, { x = 0, z = -1 })
				expect(#result).toBe(#EXIT.Candidates)
				for index, name in EXIT.Candidates do
					expect(result[index].Name).toBe(name)
					expect(result[index].Position.y).toBeNear(SEAT.y + EXIT.Lift, 1e-9)
				end
				local byName = {}
				for _, candidate in result do
					byName[candidate.Name] = candidate.Position
				end
				expect(byName.Right.x).toBeNear(SEAT.x + EXIT.SideOffset, 1e-9)
				expect(byName.Right.z).toBeNear(SEAT.z, 1e-9)
				expect(byName.Left.x).toBeNear(SEAT.x - EXIT.SideOffset, 1e-9)
				expect(byName.Left.z).toBeNear(SEAT.z, 1e-9)
				expect(byName.Front.x).toBeNear(SEAT.x, 1e-9)
				expect(byName.Front.z).toBeNear(SEAT.z - EXIT.SideOffset, 1e-9) -- 앞 = -Z
				expect(byName.Back.z).toBeNear(SEAT.z + EXIT.SideOffset, 1e-9)
			end
		)

		t.test("차량이 회전하면 후보도 함께 돈다(forward = +X 이면 오른쪽 = +Z)", function()
			local byName = {}
			for _, candidate in Rules.deckExitCandidates(EXIT, SEAT, { x = 1, z = 0 }) do
				byName[candidate.Name] = candidate.Position
			end
			expect(byName.Front.x).toBeNear(SEAT.x + EXIT.SideOffset, 1e-9)
			expect(byName.Right.z).toBeNear(SEAT.z + EXIT.SideOffset, 1e-9)
			expect(byName.Left.z).toBeNear(SEAT.z - EXIT.SideOffset, 1e-9)
			expect(byName.Back.x).toBeNear(SEAT.x - EXIT.SideOffset, 1e-9)
		end)

		t.test(
			"forward 가 단위가 아니면 정규화, 길이 0·비유한이면 기본 앞 방향 (0, -1)",
			function()
				local unit = Rules.deckExitCandidates(EXIT, SEAT, { x = 0, z = -1 })
				for _, forward in
					{ { x = 0, z = -7 }, { x = 0, z = 0 }, { x = 0 / 0, z = 1 }, { x = math.huge, z = 0 } }
				do
					expect(Rules.deckExitCandidates(EXIT, SEAT, forward)).toEqual(unit)
				end
				local diagonal = Rules.deckExitCandidates(EXIT, SEAT, { x = 3, z = 4 })
				local right = diagonal[1].Position
				expect(math.sqrt((right.x - SEAT.x) ^ 2 + (right.z - SEAT.z) ^ 2)).toBeNear(EXIT.SideOffset, 1e-9)
			end
		)

		t.test(
			"후보 이름은 설정 순서를 따르고(바꿔도 반영), 모르는 이름·없는 표·숫자 아닌 값은 error",
			function()
				local reversed = { Candidates = { "Front", "Back" }, SideOffset = 2, Lift = 1 }
				local result = Rules.deckExitCandidates(reversed, SEAT, { x = 0, z = -1 })
				expect(#result).toBe(2)
				expect(result[1].Name).toBe("Front")
				expect(result[2].Name).toBe("Back")
				expect(result[1].Position.y).toBe(SEAT.y + 1)
				expect(function()
					Rules.deckExitCandidates(
						{ Candidates = { "Right", "Top" }, SideOffset = 2, Lift = 1 },
						SEAT,
						{ x = 0, z = -1 }
					)
				end).toThrow("Top")
				expect(function()
					Rules.deckExitCandidates({ SideOffset = 2, Lift = 1 }, SEAT, { x = 0, z = -1 })
				end).toThrow("Candidates")
				expect(function()
					Rules.deckExitCandidates(
						{ Candidates = { "Right" }, SideOffset = "x", Lift = 1 },
						SEAT,
						{ x = 0, z = -1 }
					)
				end).toThrow("SideOffset")
				expect(function()
					Rules.deckExitCandidates(
						{ Candidates = { "Right" }, SideOffset = 2, Lift = 0 / 0 },
						SEAT,
						{ x = 0, z = -1 }
					)
				end).toThrow("Lift")
				expect(function()
					Rules.deckExitCandidates(nil, SEAT, { x = 0, z = -1 })
				end).toThrow("Candidates")
			end
		)

		t.test(
			"입력(cfg·좌석·forward)을 바꾸지 않고 새 표를 돌려준다, 같은 입력은 같은 결과",
			function()
				local seat = table.clone(SEAT)
				local forward = { x = 0.6, z = -0.8 }
				local before = TableUtil.deepCopy({ EXIT, seat, forward })
				local first = Rules.deckExitCandidates(EXIT, seat, forward)
				expect(TableUtil.deepCopy({ EXIT, seat, forward })).toEqual(before)
				expect(Rules.deckExitCandidates(EXIT, seat, forward)).toEqual(first)
				first[1].Position.x = 12345
				expect(Rules.deckExitCandidates(EXIT, seat, forward)[1].Position.x).never.toBe(12345)
			end
		)

		t.test(
			"지상 차량용 exitCandidates 는 그대로다(좌석 기준이 아니라 차체 기준, Top 후보 지원)",
			function()
				local result = Rules.exitCandidates(
					Config,
					{ x = 0, y = 5, z = 0 },
					{ x = 0, z = -1 },
					{ w = 3, h = 2, l = 5 }
				)
				expect(result[1].Name).toBe("Right")
				expect(result[1].Position.x).toBeNear(3 + Config.Exit.Clearance, 1e-9)
			end
		)
	end)
end
