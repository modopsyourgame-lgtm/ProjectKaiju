--!nonstrict
-- 7b단계 deck-logic: Logic/VehicleUiState.summonCompute 추가(줄 상태 Oversized·DeckMoving, 스냅샷 BasePads·Deck). 계약: docs/stages/stage-7b.md §3.6·§9.2, 결정 D-191.
-- 사양 문장: "Oversized는 갑판 소환을 거부한다" · "정지한 항모 갑판에서만 항공기를 소환한다" — 소환 창이 그 사유를 줄 문구로 알려 준다. BasePads·Deck 가 없으면 7a 와 똑같다.
return function(t)
	local expect = t.expect
	local State = t.load("shared/Logic/VehicleUiState")
	local Registry = t.load("shared/Data/Vehicles")
	local Config = t.load("shared/Config/Vehicle")
	local Strings = t.load("shared/Config/Strings")
	local TableUtil = t.load("shared/Util/TableUtil")

	local V = Strings.Vehicle
	local UNLOCKED = { Mil_Tank_T1 = true, Mil_Fighter_T1 = true, Mil_Heli_T1 = true }

	local OversizedRegistry = TableUtil.deepCopy(Registry)
	OversizedRegistry.Info.Mil_Fighter_T1.Size = "Oversized"

	local function snapshot(pads, extra)
		local data = { Seq = 1, Pads = pads, CooldownEndsAt = 0 }
		for key, value in extra or {} do
			data[key] = if value == "<nil>" then nil else value
		end
		return data
	end

	local function compute(registry, snap, extra)
		local input = {
			Faction = "Military",
			MilitaryFaction = "Military",
			Phase = "Alive",
			AlivePhase = "Alive",
			Registry = registry,
			Cfg = Config,
			Strings = Strings,
			Unlocked = UNLOCKED,
			Snapshot = snap,
			Now = 100,
		}
		for key, value in extra or {} do
			input[key] = if value == "<nil>" then nil else value
		end
		return State.summonCompute(input)
	end
	local function rowOf(vm, vehicleId)
		for _, row in vm.Rows do
			if row.VehicleId == vehicleId then
				return row
			end
		end
		error("줄이 없다: " .. vehicleId)
	end
	local function statusOf(registry, snap, vehicleId, extra)
		return rowOf(compute(registry, snap, extra), vehicleId).Status
	end

	t.describe("Oversized 줄: 갑판 패드만 가까운 대형 기체", function()
		t.test("BasePads 는 NoPad 인데 Pads 가 NoPad 가 아니면 Oversized, 문구, 소환 불가", function()
			local snap = snapshot(
				{ Ground = "Ready", Air = "Ready", Ship = "Ready" },
				{ BasePads = { Air = "NoPad" }, Deck = "Ready" }
			)
			local row = rowOf(compute(OversizedRegistry, snap), "Mil_Fighter_T1")
			expect(row.Status).toBe("Oversized")
			expect(row.StatusText).toBe(V.StatusOversized)
			expect(row.CanSummon).toBe(false)
		end)

		t.test("같은 스냅샷에서 Normal 항공기(헬기)는 갑판 패드로 Ready", function()
			local snap = snapshot({ Air = "Ready" }, { BasePads = { Air = "NoPad" }, Deck = "Ready" })
			local row = rowOf(compute(OversizedRegistry, snap), "Mil_Heli_T1")
			expect(row.Status).toBe("Ready")
			expect(row.CanSummon).toBe(true)
			expect(statusOf(Registry, snap, "Mil_Fighter_T1")).toBe("Ready") -- Size 가 Normal 이면 BasePads 를 안 본다
		end)

		t.test("Oversized 도 기지 패드가 있으면 BasePads 값을 따른다(Ready·Busy)", function()
			expect(
				statusOf(
					OversizedRegistry,
					snapshot({ Air = "Ready" }, { BasePads = { Air = "Ready" } }),
					"Mil_Fighter_T1"
				)
			).toBe("Ready")
			expect(
				statusOf(
					OversizedRegistry,
					snapshot({ Air = "Ready" }, { BasePads = { Air = "Busy" } }),
					"Mil_Fighter_T1"
				)
			).toBe("Busy")
			expect(
				statusOf(
					OversizedRegistry,
					snapshot({ Air = "Busy" }, { BasePads = { Air = "Busy" } }),
					"Mil_Fighter_T1"
				)
			).toBe("Busy")
		end)

		t.test("Pads 도 NoPad 면 일반 NoPad(어느 쪽도 없다), 갑판이 움직이면 DeckMoving", function()
			local none = snapshot({ Air = "NoPad" }, { BasePads = { Air = "NoPad" }, Deck = "None" })
			expect(statusOf(OversizedRegistry, none, "Mil_Fighter_T1")).toBe("NoPad")
			local moving = snapshot({ Air = "NoPad" }, { BasePads = { Air = "NoPad" }, Deck = "Moving" })
			expect(statusOf(OversizedRegistry, moving, "Mil_Fighter_T1")).toBe("DeckMoving")
		end)

		t.test(
			"Pads[종류] 나 BasePads[종류] 가 없으면 7a 와 같다(Oversized 로 보지 않는다)",
			function()
				expect(statusOf(OversizedRegistry, snapshot({ Air = "Ready" }, { BasePads = {} }), "Mil_Fighter_T1")).toBe(
					"Ready"
				)
				expect(statusOf(OversizedRegistry, snapshot({}, { BasePads = { Air = "NoPad" } }), "Mil_Fighter_T1")).toBe(
					"Unknown"
				)
				expect(statusOf(OversizedRegistry, snapshot({ Air = "Ready" }, { BasePads = "bad" }), "Mil_Fighter_T1")).toBe(
					"Ready"
				)
			end
		)
	end)

	t.describe("DeckMoving 줄: 항모 갑판 패드가 범위 안인데 항모가 움직인다", function()
		local moving = snapshot(
			{ Ground = "Ready", Air = "NoPad", Ship = "Ready" },
			{ BasePads = { Air = "NoPad" }, Deck = "Moving" }
		)

		t.test(
			"패드 상태가 NoPad 이고 Deck == Moving 인 항공 줄(전투기·헬기)은 DeckMoving + 문구 + 소환 불가",
			function()
				for _, id in { "Mil_Fighter_T1", "Mil_Heli_T1" } do
					local row = rowOf(compute(Registry, moving), id)
					expect(row.Status).toBe("DeckMoving")
					expect(row.StatusText).toBe(V.StatusDeckMoving)
					expect(row.CanSummon).toBe(false)
				end
			end
		)

		t.test(
			"항공이 아닌 줄(지상 탱크)은 영향 없음, Deck 가 Moving 이 아니면 일반 NoPad 문구",
			function()
				expect(statusOf(Registry, moving, "Mil_Tank_T1")).toBe("Ready")
				for _, deck in { "None", "Ready" } do
					local snap = snapshot({ Air = "NoPad" }, { BasePads = { Air = "NoPad" }, Deck = deck })
					local row = rowOf(compute(Registry, snap), "Mil_Fighter_T1")
					expect(row.Status).toBe("NoPad")
					expect(row.StatusText).toBe(string.format(V.StatusNoPad, V.PadKinds.Air))
				end
			end
		)

		t.test(
			"패드 상태가 Ready·Busy 면 Deck 가 Moving 이어도 DeckMoving 이 아니다(기지 패드가 우선)",
			function()
				expect(
					statusOf(
						Registry,
						snapshot({ Air = "Ready" }, { BasePads = { Air = "Ready" }, Deck = "Moving" }),
						"Mil_Fighter_T1"
					)
				).toBe("Ready")
				expect(
					statusOf(
						Registry,
						snapshot({ Air = "Busy" }, { BasePads = { Air = "Busy" }, Deck = "Moving" }),
						"Mil_Fighter_T1"
					)
				).toBe("Busy")
			end
		)
	end)

	t.describe("앞 단계 상태가 우선(Disabled → Locked → Cooldown → 패드)", function()
		local snap = snapshot({ Air = "Ready" }, { BasePads = { Air = "NoPad" }, Deck = "Ready" })

		t.test("해금 안 됨·쿨다운은 Oversized 보다 먼저", function()
			expect(statusOf(OversizedRegistry, snap, "Mil_Fighter_T1", { Unlocked = {} })).toBe("Locked")
			local cooling = snapshot({ Air = "Ready" }, { BasePads = { Air = "NoPad" }, CooldownEndsAt = 130 })
			expect(statusOf(OversizedRegistry, cooling, "Mil_Fighter_T1")).toBe("Cooldown")
			local movingCooling = snapshot({ Air = "NoPad" }, { Deck = "Moving", CooldownEndsAt = 130 })
			expect(statusOf(Registry, movingCooling, "Mil_Fighter_T1")).toBe("Cooldown")
		end)
	end)

	t.describe("BasePads·Deck 가 없으면 7a 와 똑같다", function()
		t.test("모든 패드 상태에서 7a 줄 상태 그대로, 새 상태는 나오지 않는다", function()
			local expected = { Ready = "Ready", NoPad = "NoPad", Busy = "Busy" }
			for padStatus, status in expected do
				for _, registry in { Registry, OversizedRegistry } do
					local snap = snapshot({ Ground = padStatus, Air = padStatus, Ship = padStatus })
					expect(statusOf(registry, snap, "Mil_Fighter_T1")).toBe(status)
					expect(statusOf(registry, snap, "Mil_Tank_T1")).toBe(status)
				end
			end
			expect(statusOf(Registry, snapshot({}), "Mil_Fighter_T1")).toBe("Unknown")
			expect(statusOf(Registry, nil, "Mil_Fighter_T1")).toBe("Unknown")
		end)

		t.test(
			"Deck 만 있고 BasePads 가 없을 때: Oversized 는 아니지만 DeckMoving 은 나온다",
			function()
				local snap = snapshot({ Air = "NoPad" }, { Deck = "Moving" })
				expect(statusOf(OversizedRegistry, snap, "Mil_Fighter_T1")).toBe("DeckMoving")
				expect(statusOf(OversizedRegistry, snapshot({ Air = "Ready" }, { Deck = "Ready" }), "Mil_Fighter_T1")).toBe(
					"Ready"
				)
			end
		)

		t.test("입력(스냅샷·레지스트리)을 바꾸지 않는다", function()
			local snap = snapshot({ Air = "NoPad" }, { BasePads = { Air = "NoPad" }, Deck = "Moving" })
			local copy = TableUtil.deepCopy(snap)
			compute(OversizedRegistry, snap)
			expect(snap).toEqual(copy)
		end)
	end)

	t.describe("문자열 키: 새 상태가 쓰일 때만 필요하고 없으면 error", function()
		local function stringsWithout(key)
			local strings = TableUtil.deepCopy(Strings)
			strings.Vehicle[key] = nil
			return strings
		end
		local oversizedSnap = snapshot({ Air = "Ready" }, { BasePads = { Air = "NoPad" }, Deck = "Ready" })
		local movingSnap = snapshot({ Air = "NoPad" }, { BasePads = { Air = "NoPad" }, Deck = "Moving" })

		t.test(
			"StatusOversized 가 없으면 Oversized 줄을 만들 때 error, 쓰이지 않으면 문제없다",
			function()
				local strings = stringsWithout("StatusOversized")
				expect(function()
					compute(OversizedRegistry, oversizedSnap, { Strings = strings })
				end).toThrow("StatusOversized")
				expect(function()
					compute(Registry, oversizedSnap, { Strings = strings })
				end).never.toThrow()
			end
		)

		t.test(
			"StatusDeckMoving 이 없으면 DeckMoving 줄을 만들 때 error, 쓰이지 않으면 문제없다",
			function()
				local strings = stringsWithout("StatusDeckMoving")
				expect(function()
					compute(Registry, movingSnap, { Strings = strings })
				end).toThrow("StatusDeckMoving")
				expect(function()
					compute(Registry, snapshot({ Air = "Ready" }, { Deck = "Moving" }), { Strings = strings })
				end).never.toThrow()
			end
		)
	end)
end
