--!nonstrict
-- 7b단계 deck-logic: Logic/VehicleRules 추가(갑판 항공 패드 후보·Moving·높이 차·자기 선체 점유 제외·Size 규칙 Oversized·deckStatus). 계약: docs/stages/stage-7b.md §3.3·§9.2, 결정 D-189~D-191.
-- 사양 문장: "모든 군인이 항모 갑판을 스폰 지점으로 골라 항공 유닛(전투기, 헬기)을 소환할 수 있다. 항공기 데이터의 Size 필드 중 Oversized는 갑판 소환을 거부한다." · "갑판 필드가 없는 입력은 7a 와 똑같이 동작한다(동작 보존)".
return function(t)
	local expect = t.expect
	local Rules = t.load("shared/Logic/VehicleRules")
	local Registry = t.load("shared/Data/Vehicles")
	local Config = t.load("shared/Config/Vehicle")
	local TableUtil = t.load("shared/Util/TableUtil")

	local Code, Status = Rules.Code, Rules.PadStatus
	local AIR_RANGE = Rules.rangeFor(Config, "Air")

	-- Size = Oversized 로 주입한 레지스트리 사본(전투기만)
	local OversizedRegistry = TableUtil.deepCopy(Registry)
	OversizedRegistry.Info.Mil_Fighter_T1.Size = "Oversized"

	local function basePad(id, x, z)
		return { Id = id, Kind = "Air", x = x, z = z, Yaw = 0 }
	end
	local function deckPad(extra)
		local pad = {
			Id = "C1/DeckPad1",
			Kind = "Air",
			x = 0,
			z = 0,
			Yaw = 0,
			Y = 7.4,
			Deck = true,
			Carrier = "C1",
			Moving = false,
			Range = 90,
			MaxVerticalGap = 7,
		}
		for key, value in extra or {} do
			pad[key] = if value == "<nil>" then nil else value
		end
		return pad
	end
	local function player(x, z, y)
		return { x = x, z = z, y = y }
	end
	local function pick(pads, playerPos, vehicles, opts)
		return Rules.pickPad(Config, "Air", pads, playerPos, vehicles or {}, opts)
	end

	local function summonInput(vehicleId, pads, playerPos, extra)
		local data = {
			VehicleId = vehicleId,
			Faction = "Military",
			Alive = true,
			Ready = true,
			Unlocked = true,
			Now = 1000,
			LastSummonAt = nil,
			PlayerPos = playerPos,
			Pads = pads,
			Vehicles = {},
			LiveCount = 0,
			ReplacedCount = 0,
		}
		for key, value in extra or {} do
			data[key] = if value == "<nil>" then nil else value
		end
		return data
	end

	----------------------------------------------------------------------
	t.describe("갑판 필드가 없는 입력은 7a 와 똑같다(동작 보존)", function()
		local pads =
			{ basePad("A2", 30, 0), basePad("A1", -30, 0), { Id = "G1", Kind = "Ground", x = 5, z = 0, Yaw = 0 } }
		-- 7a 기대값(손으로 구한 값): 가장 가까운 자유 패드, 같은 거리면 Id 사전순, 점유면 Busy, 범위 밖이면 NoPad
		local cases = {
			{ "가장 가까운 패드", player(20, 0), {}, Status.Ready, "A2" },
			{ "같은 거리면 Id 사전순", player(0, 0), {}, Status.Ready, "A1" },
			{ "가까운 패드가 점유면 다음 패드", player(20, 0), { { x = 30, z = 0 } }, Status.Ready, "A1" },
			{ "모두 점유면 Busy", player(0, 0), { { x = 30, z = 0 }, { x = -30, z = 0 } }, Status.Busy, nil },
			{ "범위 밖이면 NoPad", player(0, 500), {}, Status.NoPad, nil },
			{ "범위 경계(Range)는 후보", player(AIR_RANGE - 30, 0), {}, Status.Ready, "A2" },
			{
				"플레이어 높이 y 는 갑판 아닌 패드에 영향이 없다",
				player(20, 0, 9999),
				{},
				Status.Ready,
				"A2",
			},
		}
		for _, case in cases do
			t.test(case[1], function()
				for _, opts in { "<none>", {}, { ExcludeDeck = false }, { ExcludeDeck = true } } do
					local status, pad = pick(pads, case[2], case[3], if opts == "<none>" then nil else opts)
					expect(status).toBe(case[4])
					expect(if pad ~= nil then pad.Id else nil).toBe(case[5])
				end
			end)
		end

		t.test(
			"패드 점유 판정은 점의 Id 필드와 무관(갑판 패드가 아니면 Carrier 없음)",
			function()
				local status = pick({ basePad("A1", 0, 0) }, player(0, 0), { { x = 0, z = 0, Id = "C1" } })
				expect(status).toBe(Status.Busy)
			end
		)

		t.test(
			"checkSummon: Normal 항공기·Size 없는 지상 차량은 7a 와 같은 코드(Ok·NoPad·PadBusy)",
			function()
				local ok, okPad = Rules.checkSummon(
					Config,
					Registry,
					summonInput("Mil_Fighter_T1", { basePad("A1", 20, 0) }, player(0, 0))
				)
				expect(ok).toBe(Code.Ok)
				expect(okPad.Id).toBe("A1")
				expect((Rules.checkSummon(Config, Registry, summonInput("Mil_Fighter_T1", {}, player(0, 0))))).toBe(
					Code.NoPad
				)
				expect(
					(
						Rules.checkSummon(
							Config,
							Registry,
							summonInput(
								"Mil_Fighter_T1",
								{ basePad("A1", 0, 0) },
								player(0, 0),
								{ Vehicles = { { x = 0, z = 0 } } }
							)
						)
					)
				).toBe(Code.PadBusy)
				expect(
					(
						Rules.checkSummon(
							Config,
							Registry,
							summonInput(
								"Mil_Tank_T1",
								{ { Id = "G", Kind = "Ground", x = 5, z = 0, Yaw = 0 } },
								player(0, 0)
							)
						)
					)
				).toBe(Code.Ok)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("pickPad: 갑판 패드 후보 조건(Moving·범위·높이 차)", function()
		t.test("정지한 갑판 패드가 범위 안·높이 차 이내면 Ready, 패드 그대로", function()
			local status, pad = pick({ deckPad() }, player(10, 0, 10.4))
			expect(status).toBe(Status.Ready)
			expect(pad.Id).toBe("C1/DeckPad1")
			expect(pad.Deck).toBe(true)
		end)

		t.test("Moving 인 갑판 패드는 후보가 아니다(NoPad)", function()
			expect((pick({ deckPad({ Moving = true }) }, player(10, 0, 10.4)))).toBe(Status.NoPad)
		end)

		t.test("범위는 pad.Range(경계 포함), Range 가 없으면 rangeFor", function()
			expect((pick({ deckPad() }, player(90, 0, 10.4)))).toBe(Status.Ready)
			expect((pick({ deckPad() }, player(90.001, 0, 10.4)))).toBe(Status.NoPad)
			expect((pick({ deckPad({ Range = 40 }) }, player(40, 0, 10.4)))).toBe(Status.Ready)
			expect((pick({ deckPad({ Range = 40 }) }, player(41, 0, 10.4)))).toBe(Status.NoPad)
			expect((pick({ deckPad({ Range = "<nil>" }) }, player(AIR_RANGE, 0, 10.4)))).toBe(Status.Ready)
			expect((pick({ deckPad({ Range = "<nil>" }) }, player(AIR_RANGE + 1, 0, 10.4)))).toBe(Status.NoPad)
		end)

		t.test(
			"높이 차 <= MaxVerticalGap(경계 포함): 서 있으면 후보, 바다에서 헤엄치거나 허공이면 후보가 아니다",
			function()
				expect((pick({ deckPad() }, player(0, 0, 7.4 + 7)))).toBe(Status.Ready)
				expect((pick({ deckPad() }, player(0, 0, 7.4 - 7)))).toBe(Status.Ready)
				expect((pick({ deckPad() }, player(0, 0, 7.4 + 7.01)))).toBe(Status.NoPad)
				expect((pick({ deckPad() }, player(0, 0, 7.4 - 7.01)))).toBe(Status.NoPad)
				expect((pick({ deckPad() }, player(0, 0, -100)))).toBe(Status.NoPad)
			end
		)

		t.test(
			"높이 검사는 pad.Y·플레이어 y·MaxVerticalGap 이 모두 있을 때만(하나라도 없으면 생략)",
			function()
				expect((pick({ deckPad() }, player(0, 0, nil)))).toBe(Status.Ready)
				expect((pick({ deckPad({ Y = "<nil>" }) }, player(0, 0, -100)))).toBe(Status.Ready)
				expect((pick({ deckPad({ MaxVerticalGap = "<nil>" }) }, player(0, 0, -100)))).toBe(Status.Ready)
				expect((pick({ deckPad({ Y = 0 / 0 }) }, player(0, 0, -100)))).toBe(Status.Ready)
			end
		)

		t.test(
			"가까운 갑판 패드가 정지가 아니면 정지한 다른 갑판 패드(다른 항모)를 고른다",
			function()
				local pads = {
					deckPad({ Id = "C1/DeckPad1", Carrier = "C1", Moving = true, x = 0 }),
					deckPad({ Id = "C2/DeckPad1", Carrier = "C2", x = 60 }),
				}
				local status, pad = pick(pads, player(5, 0, 7.4))
				expect(status).toBe(Status.Ready)
				expect(pad.Id).toBe("C2/DeckPad1")
			end
		)
	end)

	t.describe("pickPad: ExcludeDeck 와 기지 패드", function()
		local both = { deckPad({ x = 0 }), basePad("A1", 70, 0) }

		t.test(
			"opts 가 없으면 가장 가까운 패드(갑판 포함), ExcludeDeck 면 갑판 패드는 후보가 아니다",
			function()
				local _, nearest = pick(both, player(5, 0, 7.4))
				expect(nearest.Id).toBe("C1/DeckPad1")
				local _, baseOnly = pick(both, player(5, 0, 7.4), nil, { ExcludeDeck = true })
				expect(baseOnly.Id).toBe("A1")
				expect((pick({ deckPad() }, player(5, 0, 7.4), nil, { ExcludeDeck = true }))).toBe(Status.NoPad)
			end
		)

		t.test(
			"ExcludeDeck 에서 기지 패드가 모두 사용 중이면 Busy(갑판으로 넘어가지 않는다)",
			function()
				local status = pick(both, player(5, 0, 7.4), { { x = 70, z = 0 } }, { ExcludeDeck = true })
				expect(status).toBe(Status.Busy)
			end
		)
	end)

	t.describe("pickPad: 점유 판정 — 자기 선체는 막지 않는다", function()
		t.test("pad.Carrier 와 같은 Id 의 항모 점은 점유가 아니다(패드 위여도)", function()
			local status, pad = pick({ deckPad() }, player(5, 0, 7.4), { { x = 0, z = 0, Id = "C1" } })
			expect(status).toBe(Status.Ready)
			expect(pad.Id).toBe("C1/DeckPad1")
		end)

		t.test("선체 상자(Hull)가 패드를 덮어도 자기 항모면 점유가 아니다", function()
			local hull = { HalfX = 20, HalfZ = 100, AxisX = 1, AxisZ = 0 }
			expect((pick({ deckPad() }, player(5, 0, 7.4), { { x = 0, z = 50, Id = "C1", Hull = hull } }))).toBe(
				Status.Ready
			)
		end)

		t.test("다른 항모·Id 없는 차량·다른 차량은 그대로 점유(Busy)", function()
			for _, vehicle in
				{
					{ x = 0, z = 0, Id = "C2" },
					{ x = 0, z = 0 },
					{ x = 0, z = 50, Id = "C2", Hull = { HalfX = 20, HalfZ = 100, AxisX = 1, AxisZ = 0 } },
					{ x = 3, z = 0, Id = "C1x" },
				}
			do
				expect((pick({ deckPad() }, player(5, 0, 7.4), { vehicle }))).toBe(Status.Busy)
			end
		end)

		t.test(
			"자기 선체는 건너뛰어도 같은 갑판 위의 다른 차량(주기된 항공기)은 점유다",
			function()
				local vehicles = { { x = 0, z = 0, Id = "C1" }, { x = 2, z = 0 } }
				expect((pick({ deckPad() }, player(5, 0, 7.4), vehicles))).toBe(Status.Busy)
			end
		)
	end)

	----------------------------------------------------------------------
	t.describe("Size 규칙: Oversized 는 갑판 소환을 거부한다", function()
		local function check(registry, vehicleId, pads, playerPos, extra)
			return Rules.checkSummon(Config, registry, summonInput(vehicleId, pads, playerPos, extra))
		end

		t.test("갑판 패드만 범위 안이면 Oversized 코드(패드 없음)", function()
			local code, pad = check(OversizedRegistry, "Mil_Fighter_T1", { deckPad() }, player(5, 0, 7.4))
			expect(code).toBe(Code.Oversized)
			expect(pad).toBeNil()
		end)

		t.test("같은 위치에서 Normal 전투기·헬기는 갑판 패드로 성공한다", function()
			for _, id in { "Mil_Fighter_T1", "Mil_Heli_T1" } do
				local code, pad = check(Registry, id, { deckPad() }, player(5, 0, 7.4))
				expect(code).toBe(Code.Ok)
				expect(pad.Deck).toBe(true)
			end
		end)

		t.test("기지 패드가 범위 안이면 기지 패드로 성공(갑판이 더 가까워도)", function()
			local code, pad =
				check(OversizedRegistry, "Mil_Fighter_T1", { deckPad(), basePad("A1", 70, 0) }, player(5, 0, 7.4))
			expect(code).toBe(Code.Ok)
			expect(pad.Id).toBe("A1")
		end)

		t.test("기지 패드가 범위 안인데 모두 사용 중이면 PadBusy(Oversized 아님)", function()
			local code = check(
				OversizedRegistry,
				"Mil_Fighter_T1",
				{ deckPad(), basePad("A1", 70, 0) },
				player(5, 0, 7.4),
				{ Vehicles = { { x = 70, z = 0 } } }
			)
			expect(code).toBe(Code.PadBusy)
		end)

		t.test(
			"갑판 패드도 후보가 아니면(Moving·범위 밖·높이 차) NoPad — 갑판이 '범위 안'이 아니므로 Oversized 가 아니다",
			function()
				expect((check(OversizedRegistry, "Mil_Fighter_T1", { deckPad({ Moving = true }) }, player(5, 0, 7.4)))).toBe(
					Code.NoPad
				)
				expect((check(OversizedRegistry, "Mil_Fighter_T1", { deckPad() }, player(500, 0, 7.4)))).toBe(
					Code.NoPad
				)
				expect((check(OversizedRegistry, "Mil_Fighter_T1", { deckPad() }, player(5, 0, -50)))).toBe(Code.NoPad)
				expect((check(OversizedRegistry, "Mil_Fighter_T1", {}, player(5, 0, 7.4)))).toBe(Code.NoPad)
			end
		)

		t.test(
			"갑판 패드가 점유 중이어도 Oversized(갑판 패드는 Oversized 가 못 쓰는 곳이므로 '범위 안'만 본다)",
			function()
				local code = check(
					OversizedRegistry,
					"Mil_Fighter_T1",
					{ deckPad() },
					player(5, 0, 7.4),
					{ Vehicles = { { x = 0, z = 0 } } }
				)
				expect(code).toBe(Code.Oversized)
			end
		)

		t.test("Oversized 는 8번째 자리: 쿨다운·진영·해금보다 뒤, LimitReached 보다 앞", function()
			local pads, pos = { deckPad() }, player(5, 0, 7.4)
			expect((check(OversizedRegistry, "Mil_Fighter_T1", pads, pos, { LastSummonAt = 1000 }))).toBe(Code.Cooldown)
			expect((check(OversizedRegistry, "Mil_Fighter_T1", pads, pos, { Unlocked = false }))).toBe(Code.NotUnlocked)
			expect((check(OversizedRegistry, "Mil_Fighter_T1", pads, pos, { Faction = "Civilian" }))).toBe(
				Code.WrongFaction
			)
			expect(
				(check(OversizedRegistry, "Mil_Fighter_T1", pads, pos, { LiveCount = Config.Summon.MaxTotalVehicles }))
			).toBe(Code.Oversized)
			expect((check(Registry, "Mil_Fighter_T1", pads, pos, { LiveCount = Config.Summon.MaxTotalVehicles }))).toBe(
				Code.LimitReached
			)
		end)

		t.test("Size 가 없는 차량(지상·함선)과 Normal 은 갑판 패드를 후보에 둔다", function()
			expect(Registry.Info.Mil_Tank_T1.Size).toBeNil()
			expect(Registry.Info.Mil_Heli_T1.Size).toBe("Normal")
			expect((check(OversizedRegistry, "Mil_Heli_T1", { deckPad() }, player(5, 0, 7.4)))).toBe(Code.Ok)
			-- 지상 차량은 종류 Ground 패드만 본다 — 갑판 항공 패드는 상관없다
			expect((check(Registry, "Mil_Tank_T1", { deckPad() }, player(5, 0, 7.4)))).toBe(Code.NoPad)
		end)
	end)

	----------------------------------------------------------------------
	t.describe("deckStatus: 소환 창의 갑판 상태", function()
		local function status(pads, playerPos)
			return Rules.deckStatus(Config, pads, playerPos)
		end

		t.test("범위 안 갑판 패드가 없으면 None(패드가 없거나 먼 경우)", function()
			expect(status({}, player(0, 0, 7.4))).toBe("None")
			expect(status({ deckPad() }, player(500, 0, 7.4))).toBe("None")
			expect(status({ basePad("A1", 0, 0) }, player(0, 0, 7.4))).toBe("None")
		end)

		t.test("범위 안 갑판 패드가 모두 Moving 이면 Moving, 하나라도 정지면 Ready", function()
			expect(status({ deckPad({ Moving = true }) }, player(5, 0, 7.4))).toBe("Moving")
			expect(status({ deckPad() }, player(5, 0, 7.4))).toBe("Ready")
			local mixed = { deckPad({ Id = "C1/P1", Moving = true }), deckPad({ Id = "C2/P1", Carrier = "C2" }) }
			expect(status(mixed, player(5, 0, 7.4))).toBe("Ready")
		end)

		t.test("범위(수평 경계 포함)·높이 차 밖의 갑판 패드는 세지 않는다", function()
			expect(status({ deckPad() }, player(90, 0, 7.4))).toBe("Ready")
			expect(status({ deckPad() }, player(90.001, 0, 7.4))).toBe("None")
			expect(status({ deckPad({ Moving = true }) }, player(90.001, 0, 7.4))).toBe("None")
			expect(status({ deckPad() }, player(0, 0, 7.4 + 7))).toBe("Ready")
			expect(status({ deckPad() }, player(0, 0, 7.4 + 7.01))).toBe("None")
			expect(status({ deckPad() }, player(0, 0, nil))).toBe("Ready") -- 높이를 모르면 높이 검사 생략
		end)

		t.test(
			"Range 가 없는 갑판 패드는 Air 기본 범위, 기지 패드·Air 가 아닌 패드는 보지 않는다",
			function()
				expect(status({ deckPad({ Range = "<nil>" }) }, player(AIR_RANGE, 0, 7.4))).toBe("Ready")
				expect(status({ deckPad({ Range = "<nil>" }) }, player(AIR_RANGE + 1, 0, 7.4))).toBe("None")
				expect(status({ deckPad({ Kind = "Ground" }) }, player(0, 0, 7.4))).toBe("None")
			end
		)

		t.test("점유(PadBusy)는 보지 않는다 — 정지한 갑판 패드는 Ready", function()
			expect(status({ deckPad() }, player(0, 0, 7.4))).toBe("Ready")
		end)

		t.test("플레이어 위치가 nil·비유한이면 None, 입력은 바뀌지 않는다", function()
			local pads = { deckPad() }
			local copy = TableUtil.deepCopy(pads)
			expect(status(pads, nil)).toBe("None")
			expect(status(pads, { x = 0 / 0, z = 0, y = 7.4 })).toBe("None")
			expect(status(pads, { x = 0, z = math.huge, y = 7.4 })).toBe("None")
			expect(pads).toEqual(copy)
		end)

		t.test("설정 오류(Summon 표 없음)는 error", function()
			expect(function()
				Rules.deckStatus({}, { deckPad() }, player(0, 0, 7.4))
			end).toThrow("Summon")
		end)
	end)
end
