--!nonstrict
-- FactionRules 스펙(순수 로직: 인원 상한·집계·선택 판정). 테스트 이름은 사양 문장을 그대로 옮겼다.
--   사양: "서버 최대 100명. 진영은 괴수/군대/민간인 3개."
--         "괴수 상한 10명(Config). 군대와 민간인은 나머지 인원을 반반 나눈다(각 상한 = (최대인원 - 괴수상한)/2)."
--         "접속 시 진영 선택 UI를 띄우고, 꽉 찬 진영은 비활성화한다. 진영은 언제든 바꿀 수 있다(상한 적용)."
-- 숫자(100, 45 등)는 이 스펙의 입력값(fixture)이다. 게임 설정값 자체는 stage1_consistency.spec 가 Config 와 대조한다.
return function(t)
	local FactionRules = t.load("shared/Logic/FactionRules")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Rng = t.load("shared/Util/Rng")

	-- 로직만 따로 검사하려고 Data/Factions 와 같은 모양의 레지스트리를 스펙 안에서 만든다.
	-- (실제 Data/Factions 와의 일치는 stage1_consistency.spec 가 검사한다)
	local function standardRegistry()
		return {
			List = { "Monster", "Military", "Civilian" },
			Info = {
				Monster = { Group = "Monster", SpawnPadAssetId = "SpawnPad_Monster" },
				Military = { Group = "Human", SpawnPadAssetId = "SpawnPad_Military" },
				Civilian = { Group = "Human", SpawnPadAssetId = "SpawnPad_Civilian" },
			},
		}
	end

	local function envOf(maxPlayers, monsterCap, registry)
		return {
			Registry = registry or standardRegistry(),
			Config = { MonsterCap = monsterCap },
			MaxPlayers = maxPlayers,
		}
	end

	-- 기본 상한(괴수 10 / 군대 45 / 민간인 45)과 같은 모양의 상한·인원 표를 만든다.
	local function standardCaps()
		return FactionRules.caps(envOf(100, 10))
	end

	local function countsOf(monster, military, civilian)
		return { Monster = monster, Military = military, Civilian = civilian }
	end

	t.describe("FactionRules 상수", function()
		t.test(
			"Code 와 Kind 상수는 키와 값이 같다(Config.Strings.SelectResult 키와 같은 문자열)",
			function()
				for key, value in FactionRules.Code do
					t.expect(value).toBe(key)
				end
				t.expect(FactionRules.Code.Ok).toBe("Ok")
				t.expect(FactionRules.Code.Invalid).toBe("Invalid")
				t.expect(FactionRules.Code.Same).toBe("Same")
				t.expect(FactionRules.Code.Full).toBe("Full")
				t.expect(FactionRules.Kind.Initial).toBe("Initial")
				t.expect(FactionRules.Kind.Switch).toBe("Switch")
			end
		)

		t.test("Group 상수는 Data/Factions 가 쓰는 Monster / Human 이다", function()
			t.expect(FactionRules.Group.Monster).toBe("Monster")
			t.expect(FactionRules.Group.Human).toBe("Human")
		end)
	end)

	t.describe("FactionRules.isFaction", function()
		t.test("isFaction 은 세 진영만 참이고 소문자·nil·숫자·테이블은 거짓", function()
			local registry = standardRegistry()
			t.expect(FactionRules.isFaction(registry, "Monster")).toBe(true)
			t.expect(FactionRules.isFaction(registry, "Military")).toBe(true)
			t.expect(FactionRules.isFaction(registry, "Civilian")).toBe(true)

			t.expect(FactionRules.isFaction(registry, "monster")).toBe(false)
			t.expect(FactionRules.isFaction(registry, "MILITARY")).toBe(false)
			t.expect(FactionRules.isFaction(registry, "")).toBe(false)
			t.expect(FactionRules.isFaction(registry, " Monster")).toBe(false)
			t.expect(FactionRules.isFaction(registry, "Ghost")).toBe(false)
			t.expect(FactionRules.isFaction(registry, nil)).toBe(false)
			t.expect(FactionRules.isFaction(registry, 1)).toBe(false)
			t.expect(FactionRules.isFaction(registry, true)).toBe(false)
			t.expect(FactionRules.isFaction(registry, {})).toBe(false)
			t.expect(FactionRules.isFaction(registry, { "Monster" })).toBe(false)
			t.expect(FactionRules.isFaction(registry, print)).toBe(false)
		end)

		t.test(
			"진영 판정의 기준은 registry.List 다(Info 에만 있는 값은 거짓, 레지스트리가 바뀌면 따라간다)",
			function()
				local registry = standardRegistry()
				registry.Info.Rebel = { Group = "Human", SpawnPadAssetId = "SpawnPad_Rebel" }
				t.expect(FactionRules.isFaction(registry, "Rebel")).toBe(false)

				table.insert(registry.List, "Rebel")
				t.expect(FactionRules.isFaction(registry, "Rebel")).toBe(true)
			end
		)

		t.test("isFaction 은 입력을 바꾸지 않는다(동결된 레지스트리 허용)", function()
			local registry = TableUtil.deepFreeze(standardRegistry())
			t.expect(FactionRules.isFaction(registry, "Military")).toBe(true)
			t.expect(FactionRules.isFaction(registry, "military")).toBe(false)
		end)
	end)

	t.describe("FactionRules.caps", function()
		t.test("최대 100명·괴수 상한 10이면 괴수 10, 군대 45, 민간인 45", function()
			t.expect(FactionRules.caps(envOf(100, 10))).toEqual({ Monster = 10, Military = 45, Civilian = 45 })
		end)

		t.test(
			"군대와 민간인 상한은 (최대인원-괴수상한)/2 이다(최대 60, 괴수 10 → 25)",
			function()
				local caps = FactionRules.caps(envOf(60, 10))
				t.expect(caps.Monster).toBe(10)
				t.expect(caps.Military).toBe(25)
				t.expect(caps.Civilian).toBe(25)
			end
		)

		t.test("나누어떨어지지 않으면 내림한다(최대 91, 괴수 10 → 40, D-010)", function()
			local caps = FactionRules.caps(envOf(91, 10))
			t.expect(caps.Monster).toBe(10)
			t.expect(caps.Military).toBe(40)
			t.expect(caps.Civilian).toBe(40)
		end)

		t.test(
			"괴수 상한이 최대 인원보다 크면 최대 인원으로 제한되고 인간 상한은 0",
			function()
				local caps = FactionRules.caps(envOf(100, 150))
				t.expect(caps).toEqual({ Monster = 100, Military = 0, Civilian = 0 })
			end
		)

		t.test("괴수 상한이 최대 인원과 같으면 인간 상한은 0 이다(경계값)", function()
			t.expect(FactionRules.caps(envOf(100, 100))).toEqual({ Monster = 100, Military = 0, Civilian = 0 })
		end)

		t.test(
			"괴수 상한이 최대 인원보다 1 작으면 인간은 0 이다(남은 1자리를 둘이 나눌 수 없어 내림)",
			function()
				t.expect(FactionRules.caps(envOf(100, 99))).toEqual({ Monster = 99, Military = 0, Civilian = 0 })
			end
		)

		t.test(
			"괴수 상한이 0 이면 괴수는 들어올 수 없고 인간이 최대 인원을 반반 나눈다",
			function()
				t.expect(FactionRules.caps(envOf(100, 0))).toEqual({ Monster = 0, Military = 50, Civilian = 50 })
			end
		)

		t.test("괴수 상한이 음수면 0 으로 제한한다", function()
			t.expect(FactionRules.caps(envOf(100, -5))).toEqual({ Monster = 0, Military = 50, Civilian = 50 })
		end)

		t.test("최대 인원이 0 이하이면 모든 상한이 0 이다(오류 없이)", function()
			t.expect(FactionRules.caps(envOf(0, 10))).toEqual({ Monster = 0, Military = 0, Civilian = 0 })
			t.expect(FactionRules.caps(envOf(-20, 10))).toEqual({ Monster = 0, Military = 0, Civilian = 0 })
		end)

		t.test(
			"인간 진영 수가 달라지면 그 수로 나눈다(인간 진영 3개, 최대 100, 괴수 10 → 30)",
			function()
				local registry = standardRegistry()
				registry.Info.Rebel = { Group = "Human", SpawnPadAssetId = "SpawnPad_Rebel" }
				table.insert(registry.List, "Rebel")
				local caps = FactionRules.caps(envOf(100, 10, registry))
				t.expect(caps).toEqual({ Monster = 10, Military = 30, Civilian = 30, Rebel = 30 })
			end
		)

		t.test(
			"인간 진영이 없으면 인간 상한을 만들지 않는다(0 으로 나누지 않는다)",
			function()
				local registry = {
					List = { "Monster" },
					Info = { Monster = { Group = "Monster", SpawnPadAssetId = "SpawnPad_Monster" } },
				}
				t.expect(FactionRules.caps(envOf(100, 10, registry))).toEqual({ Monster = 10 })
			end
		)

		t.test("결과 키는 registry.List 전부이고 그 밖의 키는 없다", function()
			local caps = FactionRules.caps(envOf(100, 10))
			local keys = {}
			for faction in caps do
				table.insert(keys, faction)
			end
			table.sort(keys)
			t.expect(keys).toEqual({ "Civilian", "Military", "Monster" })
		end)

		t.test(
			"어떤 최대 인원·괴수 상한에서도 상한 합계는 최대 인원을 넘지 않고 낭비는 1자리 이하다",
			function()
				for maxPlayers = 0, 130 do
					for _, monsterCap in { -5, 0, 1, 10, 50, 99, 129, 130, 200 } do
						local caps = FactionRules.caps(envOf(maxPlayers, monsterCap))
						local total = caps.Monster + caps.Military + caps.Civilian
						local label = string.format("최대 %d, 괴수 상한 %d", maxPlayers, monsterCap)
						if total > maxPlayers then
							error(label .. ": 상한 합계 " .. total .. " 가 최대 인원을 넘는다", 0)
						end
						if maxPlayers - total > 1 then
							error(
								label .. ": 상한 합계 " .. total .. " — 낭비되는 자리가 1 보다 많다",
								0
							)
						end
						if caps.Military ~= caps.Civilian then
							error(label .. ": 군대와 민간인 상한이 같지 않다", 0)
						end
						if caps.Military < 0 or caps.Monster < 0 then
							error(label .. ": 음수 상한", 0)
						end
					end
				end
			end
		)

		t.test(
			"입력(레지스트리·설정)을 바꾸지 않는다: 동결된 입력을 받고 새 테이블을 돌려준다",
			function()
				local env = TableUtil.deepFreeze(envOf(100, 10))
				local first = FactionRules.caps(env)
				local second = FactionRules.caps(env)
				t.expect(first).toEqual({ Monster = 10, Military = 45, Civilian = 45 })
				t.expect(table.isfrozen(first)).toBe(false)
				t.expect(first).never.toBe(second)
				first.Monster = 0
				t.expect(second.Monster).toBe(10)
			end
		)

		t.test("List 에 있는 진영이 Info 에 없으면 오류(내부 불변식 위반)", function()
			local registry = standardRegistry()
			registry.Info.Civilian = nil
			t.expect(function()
				FactionRules.caps(envOf(100, 10, registry))
			end).toThrow("Civilian")
		end)

		t.test("알 수 없는 Group 이면 오류(내부 불변식 위반)", function()
			local registry = standardRegistry()
			registry.Info.Military.Group = "Alien"
			t.expect(function()
				FactionRules.caps(envOf(100, 10, registry))
			end).toThrow("Alien")
		end)
	end)

	t.describe("FactionRules.emptyCounts / tally", function()
		t.test("emptyCounts 는 모든 진영이 0 이고 호출마다 새 테이블이다", function()
			local registry = standardRegistry()
			local first = FactionRules.emptyCounts(registry)
			t.expect(first).toEqual(countsOf(0, 0, 0))
			first.Monster = 7
			local second = FactionRules.emptyCounts(registry)
			t.expect(second.Monster).toBe(0)
			-- 두 번째 호출이 첫 번째 결과를 건드리지 않는다(테이블을 공유하지 않는다)
			t.expect(first.Monster).toBe(7)
			t.expect(first).never.toBe(second)
		end)

		t.test("tally 는 진영별 인원을 센다", function()
			local assignments = {
				alice = "Monster",
				bob = "Military",
				carol = "Military",
				dave = "Civilian",
				erin = "Civilian",
				frank = "Civilian",
			}
			t.expect(FactionRules.tally(standardRegistry(), assignments)).toEqual(countsOf(1, 2, 3))
		end)

		t.test("tally 결과 키는 항상 모든 진영이다(0 포함)", function()
			local registry = standardRegistry()
			t.expect(FactionRules.tally(registry, {})).toEqual(countsOf(0, 0, 0))
			t.expect(FactionRules.tally(registry, { a = "Civilian" })).toEqual(countsOf(0, 0, 1))
		end)

		t.test(
			"tally 는 레지스트리에 없는 값(소문자·숫자·불리언·테이블)을 무시한다",
			function()
				local assignments = {
					a = "monster",
					b = "Ghost",
					c = 5,
					d = true,
					e = {},
					f = "",
					g = "Military",
				}
				t.expect(FactionRules.tally(standardRegistry(), assignments)).toEqual(countsOf(0, 1, 0))
			end
		)

		t.test("tally 는 키가 플레이어 같은 임의 값이어도, 배열이어도 센다", function()
			local playerA, playerB = {}, {}
			local assignments = { [playerA] = "Monster", [playerB] = "Monster" }
			t.expect(FactionRules.tally(standardRegistry(), assignments)).toEqual(countsOf(2, 0, 0))
			t.expect(FactionRules.tally(standardRegistry(), { "Military", "Military", "Civilian" }))
				.toEqual(countsOf(0, 2, 1))
		end)

		t.test("tally 는 입력을 바꾸지 않는다(동결된 입력 허용)", function()
			local registry = TableUtil.deepFreeze(standardRegistry())
			local assignments = TableUtil.deepFreeze({ a = "Monster", b = "Civilian" })
			t.expect(FactionRules.tally(registry, assignments)).toEqual(countsOf(1, 0, 1))
		end)
	end)

	t.describe("FactionRules.summarize", function()
		t.test("summarize 는 Count == Cap 이면 Full", function()
			local summary = FactionRules.summarize(standardRegistry(), standardCaps(), countsOf(10, 45, 45))
			t.expect(summary.Monster).toEqual({ Count = 10, Cap = 10, Full = true })
			t.expect(summary.Military).toEqual({ Count = 45, Cap = 45, Full = true })
			t.expect(summary.Civilian).toEqual({ Count = 45, Cap = 45, Full = true })
		end)

		t.test("summarize 는 Count < Cap 이면 Full 이 아니다(마지막 한 자리 직전)", function()
			local summary = FactionRules.summarize(standardRegistry(), standardCaps(), countsOf(9, 44, 0))
			t.expect(summary.Monster).toEqual({ Count = 9, Cap = 10, Full = false })
			t.expect(summary.Military).toEqual({ Count = 44, Cap = 45, Full = false })
			t.expect(summary.Civilian).toEqual({ Count = 0, Cap = 45, Full = false })
		end)

		t.test("summarize 는 상한을 낮춰서 Count > Cap 이 되어도 Full 이다", function()
			local summary = FactionRules.summarize(standardRegistry(), { Monster = 5 }, { Monster = 8 })
			t.expect(summary.Monster).toEqual({ Count = 8, Cap = 5, Full = true })
		end)

		t.test(
			"summarize 는 counts/caps 에 항목이 없으면 0 으로 본다(상한 0 = 자리가 없으므로 Full)",
			function()
				local summary = FactionRules.summarize(standardRegistry(), { Monster = 10 }, {})
				t.expect(summary.Monster).toEqual({ Count = 0, Cap = 10, Full = false })
				t.expect(summary.Military).toEqual({ Count = 0, Cap = 0, Full = true })
				t.expect(summary.Civilian).toEqual({ Count = 0, Cap = 0, Full = true })
			end
		)

		t.test("summarize 의 키는 registry.List 전부이고 caps/counts 의 다른 키는 무시한다", function()
			local summary = FactionRules.summarize(
				standardRegistry(),
				{ Monster = 10, Military = 45, Civilian = 45, Ghost = 3 },
				{ Ghost = 3 }
			)
			t.expect(summary.Ghost).toBeNil()
			local count = 0
			for _ in summary do
				count += 1
			end
			t.expect(count).toBe(3)
		end)

		t.test("summarize 는 입력을 바꾸지 않는다(동결된 입력 허용)", function()
			local registry = TableUtil.deepFreeze(standardRegistry())
			local caps = TableUtil.deepFreeze(standardCaps())
			local counts = TableUtil.deepFreeze(countsOf(1, 2, 3))
			local summary = FactionRules.summarize(registry, caps, counts)
			t.expect(summary.Civilian).toEqual({ Count = 3, Cap = 45, Full = false })
		end)
	end)

	t.describe("FactionRules.canJoin", function()
		t.test("canJoin 은 자리가 남은 진영에 참이다(44/45)", function()
			t.expect(FactionRules.canJoin(standardCaps(), countsOf(0, 44, 0), "Military")).toBe(true)
		end)

		t.test("canJoin 은 가득 찬 진영에 거짓", function()
			local caps = standardCaps()
			t.expect(FactionRules.canJoin(caps, countsOf(10, 0, 0), "Monster")).toBe(false)
			t.expect(FactionRules.canJoin(caps, countsOf(0, 45, 0), "Military")).toBe(false)
			t.expect(FactionRules.canJoin(caps, countsOf(0, 0, 45), "Civilian")).toBe(false)
		end)

		t.test(
			"canJoin 은 상한을 넘은 진영에도 거짓이고, 다른 진영이 가득 찬 것은 영향이 없다",
			function()
				local caps = standardCaps()
				t.expect(FactionRules.canJoin(caps, countsOf(0, 46, 0), "Military")).toBe(false)
				t.expect(FactionRules.canJoin(caps, countsOf(10, 45, 0), "Civilian")).toBe(true)
			end
		)

		t.test("canJoin 은 인원 항목이 없는(nil) 진영을 0명으로 본다", function()
			t.expect(FactionRules.canJoin({ Military = 45 }, {}, "Military")).toBe(true)
		end)

		t.test(
			"canJoin 은 상한이 0 이면 거짓(괴수 상한 0 이면 괴수는 아무도 못 든다)",
			function()
				local caps = FactionRules.caps(envOf(100, 0))
				t.expect(FactionRules.canJoin(caps, countsOf(0, 0, 0), "Monster")).toBe(false)
				t.expect(FactionRules.canJoin(caps, countsOf(0, 0, 0), "Military")).toBe(true)
			end
		)

		t.test("canJoin 은 상한이 없는(알 수 없는) 진영이거나 nil 이면 거짓", function()
			local caps = standardCaps()
			t.expect(FactionRules.canJoin(caps, countsOf(0, 0, 0), "Ghost")).toBe(false)
			t.expect(FactionRules.canJoin(caps, countsOf(0, 0, 0), nil)).toBe(false)
			t.expect(FactionRules.canJoin({}, {}, "Military")).toBe(false)
		end)

		t.test("canJoin 은 입력을 바꾸지 않는다(동결된 입력 허용)", function()
			local caps = TableUtil.deepFreeze(standardCaps())
			local counts = TableUtil.deepFreeze(countsOf(0, 44, 0))
			t.expect(FactionRules.canJoin(caps, counts, "Military")).toBe(true)
		end)
	end)

	t.describe("FactionRules.decideSelection", function()
		t.test("최초 선택은 Kind=Initial", function()
			local decision =
				FactionRules.decideSelection(standardRegistry(), standardCaps(), countsOf(0, 0, 0), nil, "Military")
			t.expect(decision).toEqual({ Ok = true, Code = "Ok", Kind = "Initial" })
		end)

		t.test("다른 진영으로 전환하면 Ok(Kind=Switch)", function()
			local decision = FactionRules.decideSelection(
				standardRegistry(),
				standardCaps(),
				countsOf(0, 1, 0),
				"Military",
				"Civilian"
			)
			t.expect(decision).toEqual({ Ok = true, Code = "Ok", Kind = "Switch" })
		end)

		t.test("가득 찬 진영으로 전환하면 Full", function()
			local decision = FactionRules.decideSelection(
				standardRegistry(),
				standardCaps(),
				countsOf(0, 1, 45),
				"Military",
				"Civilian"
			)
			t.expect(decision).toEqual({ Ok = false, Code = "Full" })
		end)

		t.test("최초 선택에서도 가득 찬 진영이면 Full 이다(Kind 없음)", function()
			local decision =
				FactionRules.decideSelection(standardRegistry(), standardCaps(), countsOf(10, 0, 0), nil, "Monster")
			t.expect(decision.Ok).toBe(false)
			t.expect(decision.Code).toBe("Full")
			t.expect(decision.Kind).toBeNil()
		end)

		t.test("마지막 한 자리: 44/45 는 Ok, 45/45 는 Full", function()
			local registry, caps = standardRegistry(), standardCaps()
			local lastSeat = FactionRules.decideSelection(registry, caps, countsOf(0, 44, 0), nil, "Military")
			t.expect(lastSeat.Ok).toBe(true)
			t.expect(lastSeat.Code).toBe("Ok")

			local noSeat = FactionRules.decideSelection(registry, caps, countsOf(0, 45, 0), nil, "Military")
			t.expect(noSeat.Ok).toBe(false)
			t.expect(noSeat.Code).toBe("Full")
		end)

		t.test("같은 진영 재선택은 Same(자기 진영이 꽉 차도)", function()
			local registry, caps = standardRegistry(), standardCaps()
			-- 요청자 본인이 이미 45번째 자리를 차지하고 있어서 군대는 45/45 다
			local decision = FactionRules.decideSelection(registry, caps, countsOf(0, 45, 0), "Military", "Military")
			t.expect(decision).toEqual({ Ok = false, Code = "Same" })
			-- 자리가 남아 있어도 같은 진영이면 Same
			local relaxed = FactionRules.decideSelection(registry, caps, countsOf(0, 3, 0), "Military", "Military")
			t.expect(relaxed).toEqual({ Ok = false, Code = "Same" })
		end)

		t.test("알 수 없는 값은 Invalid", function()
			local registry, caps, counts = standardRegistry(), standardCaps(), countsOf(0, 0, 0)
			for _, bad in { "monster", "MILITARY", "", "Ghost", " Civilian", 1, true, {}, print } do
				local decision = FactionRules.decideSelection(registry, caps, counts, nil, bad)
				if decision.Ok ~= false or decision.Code ~= "Invalid" or decision.Kind ~= nil then
					error(string.format("요청값 %s 는 {Ok=false, Code=Invalid} 여야 한다", tostring(bad)), 0)
				end
			end
			t.expect(FactionRules.decideSelection(registry, caps, counts, nil, nil)).toEqual({
				Ok = false,
				Code = "Invalid",
			})
		end)

		t.test(
			"Invalid 는 Same·Full 보다 먼저 판정한다(nil 이 nil 과 같아도 Same 이 아니다)",
			function()
				local registry, caps = standardRegistry(), standardCaps()
				local bothNil = FactionRules.decideSelection(registry, caps, countsOf(0, 0, 0), nil, nil)
				t.expect(bothNil.Code).toBe("Invalid")
				-- 현재 진영도 알 수 없는 값이고 요청도 같은 값이면: Same 이 아니라 Invalid
				local bothUnknown = FactionRules.decideSelection(registry, caps, countsOf(0, 0, 0), "Ghost", "Ghost")
				t.expect(bothUnknown.Code).toBe("Invalid")
			end
		)

		t.test("상한이 0 인 진영은 선택할 수 없다(Full)", function()
			local registry = standardRegistry()
			local caps = FactionRules.caps(envOf(100, 0))
			local decision = FactionRules.decideSelection(registry, caps, countsOf(0, 0, 0), nil, "Monster")
			t.expect(decision).toEqual({ Ok = false, Code = "Full" })
		end)

		t.test(
			"counts 에 본인 자리가 들어 있어도 목표 진영이 다르면 결과에 영향이 없다",
			function()
				local registry, caps = standardRegistry(), standardCaps()
				-- 군대가 가득 차 있고 그 중 한 자리가 요청자 본인이어도, 민간인 자리가 있으면 전환할 수 있다
				local decision =
					FactionRules.decideSelection(registry, caps, countsOf(0, 45, 44), "Military", "Civilian")
				t.expect(decision).toEqual({ Ok = true, Code = "Ok", Kind = "Switch" })
			end
		)

		t.test("Ok 가 아닌 결과에는 Kind 가 없다", function()
			local registry, caps = standardRegistry(), standardCaps()
			t.expect(FactionRules.decideSelection(registry, caps, countsOf(0, 0, 0), nil, "x").Kind).toBeNil()
			t.expect(FactionRules.decideSelection(registry, caps, countsOf(0, 0, 0), "Military", "Military").Kind)
				.toBeNil()
			t.expect(FactionRules.decideSelection(registry, caps, countsOf(10, 0, 0), nil, "Monster").Kind).toBeNil()
		end)

		t.test("판정은 입력을 바꾸지 않는다(동결된 입력 허용)", function()
			local registry = TableUtil.deepFreeze(standardRegistry())
			local caps = TableUtil.deepFreeze(standardCaps())
			local counts = TableUtil.deepFreeze(countsOf(0, 1, 0))
			t.expect(FactionRules.decideSelection(registry, caps, counts, "Military", "Civilian").Ok).toBe(true)
			t.expect(FactionRules.decideSelection(registry, caps, counts, "Military", "Military").Code).toBe("Same")
			t.expect(FactionRules.decideSelection(registry, caps, counts, nil, "nope").Code).toBe("Invalid")
		end)
	end)

	t.describe("진영 인원 시나리오(서버가 확정을 직렬로 처리하는 흐름)", function()
		t.test(
			"군대가 가득 차면 다음 사람은 Full, 한 명이 전환해서 자리가 나면 들어갈 수 있다(D-011)",
			function()
				local registry = standardRegistry()
				local caps = standardCaps()
				local assignments = {}

				-- 1번부터 상한 번째 플레이어까지 차례로 군대를 최초 선택한다
				for player = 1, caps.Military do
					local seatCounts = FactionRules.tally(registry, assignments)
					local decision =
						FactionRules.decideSelection(registry, caps, seatCounts, assignments[player], "Military")
					t.expect(decision).toEqual({ Ok = true, Code = "Ok", Kind = "Initial" })
					assignments[player] = "Military"
				end

				local late = caps.Military + 1
				local fullCounts = FactionRules.tally(registry, assignments)
				t.expect(fullCounts.Military).toBe(caps.Military)
				t.expect(FactionRules.decideSelection(registry, caps, fullCounts, assignments[late], "Military").Code)
					.toBe("Full")

				-- 1번이 민간인으로 전환하면(새 진영 자리를 차지하고 옛 자리를 반납) 군대에 한 자리가 난다
				local switchDecision =
					FactionRules.decideSelection(registry, caps, fullCounts, assignments[1], "Civilian")
				t.expect(switchDecision).toEqual({ Ok = true, Code = "Ok", Kind = "Switch" })
				assignments[1] = "Civilian"

				local freedCounts = FactionRules.tally(registry, assignments)
				t.expect(freedCounts.Military).toBe(caps.Military - 1)
				t.expect(freedCounts.Civilian).toBe(1)
				local joined = FactionRules.decideSelection(registry, caps, freedCounts, assignments[late], "Military")
				t.expect(joined).toEqual({ Ok = true, Code = "Ok", Kind = "Initial" })
				assignments[late] = "Military"

				-- 이탈(assignments 에서 제거)하면 자리가 바로 반환된다
				assignments[2] = nil
				t.expect(FactionRules.tally(registry, assignments).Military).toBe(caps.Military - 1)
			end
		)

		t.test("괴수 상한: 상한만큼 들어오면 다음 괴수 요청은 Full 이다", function()
			local registry = standardRegistry()
			local caps = standardCaps()
			local assignments = {}
			for player = 1, caps.Monster do
				assignments[player] = "Monster"
			end
			local counts = FactionRules.tally(registry, assignments)
			local decision = FactionRules.decideSelection(registry, caps, counts, "Military", "Monster")
			t.expect(decision).toEqual({ Ok = false, Code = "Full" })
		end)

		t.test(
			"판정은 건네받은 집계만 본다: 낡은 집계로는 마지막 한 자리에 둘 다 Ok 이므로 서버는 확정마다 다시 세야 한다",
			function()
				local registry, caps = standardRegistry(), standardCaps()
				local assignments = {}
				for player = 1, caps.Military - 1 do
					assignments[player] = "Military"
				end
				local staleCounts = FactionRules.tally(registry, assignments) -- 군대 44/45

				-- 잘못된 사용: 한 번 센 집계로 두 요청을 모두 판정하면 마지막 한 자리를 두 사람이 받는다
				t.expect(FactionRules.decideSelection(registry, caps, staleCounts, nil, "Military").Ok).toBe(true)
				t.expect(FactionRules.decideSelection(registry, caps, staleCounts, nil, "Military").Ok).toBe(true)

				-- 올바른 사용: 첫 사람이 확정된 뒤 집계를 다시 세면 두 번째 사람은 Full
				assignments[caps.Military] = "Military"
				local freshCounts = FactionRules.tally(registry, assignments)
				t.expect(freshCounts.Military).toBe(caps.Military)
				t.expect(FactionRules.decideSelection(registry, caps, freshCounts, nil, "Military").Code).toBe("Full")
			end
		)

		t.test(
			"무작위 요청을 오래 반복해도 어떤 진영도 상한을 넘지 않고, 판정 결과가 규칙과 어긋나지 않는다",
			function()
				local registry = standardRegistry()
				local caps = standardCaps()
				local rng = Rng.new(20261109)
				local playerCount = 150 -- 상한 합계보다 많은 플레이어가 몰리게 해서 Full 경로도 지난다
				local assignments = {}
				local seen = { Ok = 0, Same = 0, Full = 0, Invalid = 0 }
				local candidates = { "Monster", "Military", "Civilian", "monster", "Ghost" }

				for step = 1, 4000 do
					local player = rng:int(1, playerCount)
					local requested = rng:pick(candidates)
					local current = assignments[player]
					local counts = FactionRules.tally(registry, assignments)
					local decision = FactionRules.decideSelection(registry, caps, counts, current, requested)
					seen[decision.Code] += 1

					local where = string.format(
						"step %d, 플레이어 %d, 현재 %s → 요청 %s",
						step,
						player,
						tostring(current),
						requested
					)
					if decision.Ok then
						if requested == current then
							error(where .. ": 같은 진영 재선택이 Ok", 0)
						end
						if counts[requested] >= caps[requested] then
							error(where .. ": 자리가 없는데 Ok", 0)
						end
						if decision.Kind ~= (current == nil and "Initial" or "Switch") then
							error(where .. ": Kind 가 틀렸다(" .. tostring(decision.Kind) .. ")", 0)
						end
						assignments[player] = requested
					elseif decision.Kind ~= nil then
						error(where .. ": Ok 가 아닌데 Kind 가 있다", 0)
					end

					local after = FactionRules.tally(registry, assignments)
					for _, faction in registry.List do
						if after[faction] > caps[faction] then
							error(where .. ": " .. faction .. " 인원이 상한을 넘었다", 0)
						end
					end
				end

				-- 네 가지 결과가 모두 한 번 이상 나와야 위 검사가 모든 경로를 지난 것이다
				for code, count in seen do
					if count == 0 then
						error("무작위 시나리오에서 한 번도 나오지 않은 결과 코드: " .. code, 0)
					end
				end
			end
		)
	end)
end
