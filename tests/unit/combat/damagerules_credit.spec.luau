--!nonstrict
-- 4단계 순수 규칙 Logic/DamageRules 스펙 2/2(계약 docs/stages/stage-4.md §3.3): 킬 크레딧 창과 인간 자동 회복.
-- 사양 문장: "괴수: 인간을 처치하면 포인트" 의 "처치한 사람" = 죽기 전 KillCreditWindow 초 안에 마지막으로 의미 있는 피해를 준 플레이어 /
--           "인간 자동 회복(마지막 피격 후 RegenDelay 초 뒤 초당 RegenPerSecond)", 기본 Roblox 회복은 끄고 이 규칙만 쓴다.
return function(t)
	local expect = t.expect
	local DamageRules = t.load("shared/Logic/DamageRules")
	local Combat = t.load("shared/Config/Combat")

	local WINDOW = Combat.KillCreditWindow
	local MIN = Combat.MeaningfulDamageMin

	t.describe(
		"킬 크레딧: 피해자마다 마지막으로 의미 있는 피해를 준 플레이어 한 명",
		function()
			t.test(
				"의미 있는 피해(>= MeaningfulDamageMin)는 기록되고 book 을 제자리에서 바꾼다",
				function()
					local book = DamageRules.newCreditBook()
					expect(DamageRules.creditRecord(Combat, book, "V1", 7, MIN, 100, "Bullet")).toBe(true)
					expect(book["V1"]).toEqual({ AttackerId = 7, At = 100, Kind = "Bullet" })
				end
			)

			t.test(
				"의미 없는 피해(< MeaningfulDamageMin)는 기록하지 않고 기존 기록도 건드리지 않는다",
				function()
					local book = DamageRules.newCreditBook()
					DamageRules.creditRecord(Combat, book, "V1", 7, MIN, 100, "Bullet")
					expect(DamageRules.creditRecord(Combat, book, "V1", 8, MIN - 0.01, 101, "Melee")).toBe(false)
					expect(book["V1"]).toEqual({ AttackerId = 7, At = 100, Kind = "Bullet" })
					expect(DamageRules.creditRecord(Combat, book, "V2", 8, MIN - 0.01, 101, "Melee")).toBe(false)
					expect(book["V2"]).toBeNil()
				end
			)

			t.test(
				"0·음수·NaN 피해나 비정상 시각은 설정이 0 이어도 기록하지 않는다",
				function()
					local lenient = table.clone(Combat)
					lenient.MeaningfulDamageMin = 0
					local book = DamageRules.newCreditBook()
					for _, bad in { 0, -3, 0 / 0, math.huge } do
						expect(DamageRules.creditRecord(lenient, book, "V1", 7, bad, 100, "Bullet")).toBe(false)
					end
					expect(DamageRules.creditRecord(lenient, book, "V1", 7, 5, 0 / 0, "Bullet")).toBe(false)
					expect(next(book)).toBeNil()
				end
			)

			t.test("나중의 의미 있는 피해가 덮어쓴다(마지막 가해자 한 명)", function()
				local book = DamageRules.newCreditBook()
				DamageRules.creditRecord(Combat, book, "V1", 7, 20, 100, "Bullet")
				DamageRules.creditRecord(Combat, book, "V1", 8, 5, 103, "Melee")
				expect(DamageRules.creditResolve(Combat, book, "V1", 104)).toBe(8)
				expect(select(2, DamageRules.creditResolve(Combat, book, "V1", 104))).toBe("Melee")
			end)

			t.test("피해자마다 따로 기억한다", function()
				local book = DamageRules.newCreditBook()
				DamageRules.creditRecord(Combat, book, "V1", 7, 20, 100, "Bullet")
				DamageRules.creditRecord(Combat, book, "V2", 9, 20, 100, "Heavy")
				expect(DamageRules.creditResolve(Combat, book, "V1", 101)).toBe(7)
				expect(DamageRules.creditResolve(Combat, book, "V2", 101)).toBe(9)
			end)

			t.test("창 안(경계 포함)이면 귀속, 창을 넘으면 (nil, nil)", function()
				local book = DamageRules.newCreditBook()
				DamageRules.creditRecord(Combat, book, "V1", 7, 20, 100, "Bullet")
				local killer, kind = DamageRules.creditResolve(Combat, book, "V1", 100 + WINDOW)
				expect({ killer, kind }).toEqual({ 7, "Bullet" })
				local late, lateKind = DamageRules.creditResolve(Combat, book, "V1", 100 + WINDOW + 0.001)
				expect(late).toBeNil()
				expect(lateKind).toBeNil()
			end)

			t.test("기록이 없거나 now 가 비정상이면 (nil, nil)", function()
				local book = DamageRules.newCreditBook()
				expect(DamageRules.creditResolve(Combat, book, "V1", 1)).toBeNil()
				DamageRules.creditRecord(Combat, book, "V1", 7, 20, 100, "Bullet")
				expect(DamageRules.creditResolve(Combat, book, "V1", 0 / 0)).toBeNil()
			end)

			t.test("resolve 는 기록을 지우지 않고(caller 가 clear), creditClear 가 지운다", function()
				local book = DamageRules.newCreditBook()
				DamageRules.creditRecord(Combat, book, "V1", 7, 20, 100, "Bullet")
				DamageRules.creditResolve(Combat, book, "V1", 101)
				expect(book["V1"]).toBeType("table")
				DamageRules.creditClear(book, "V1")
				expect(book["V1"]).toBeNil()
				DamageRules.creditClear(book, "없는 키") -- 없어도 오류 없음
			end)

			t.test(
				"creditPrune: 창을 넘긴 기록만 지우고 지운 개수를 돌려준다(경계는 남긴다)",
				function()
					local book = DamageRules.newCreditBook()
					DamageRules.creditRecord(Combat, book, "Old1", 1, 5, 100, "Bullet")
					DamageRules.creditRecord(Combat, book, "Old2", 2, 5, 101, "Bullet")
					DamageRules.creditRecord(Combat, book, "Edge", 3, 5, 100 + WINDOW, "Bullet")
					DamageRules.creditRecord(Combat, book, "New", 4, 5, 100 + WINDOW + 5, "Bullet")
					local removed = DamageRules.creditPrune(Combat, book, 100 + 2 * WINDOW)
					expect(removed).toBe(2)
					expect(book["Old1"]).toBeNil()
					expect(book["Old2"]).toBeNil()
					expect(book["Edge"]).toBeType("table") -- now - At == WINDOW: 경계는 남긴다
					expect(book["New"]).toBeType("table")
				end
			)

			t.test(
				"creditPrune: 창 안의 기록은 남는다, now 가 비정상이면 아무것도 안 지운다",
				function()
					local book = DamageRules.newCreditBook()
					DamageRules.creditRecord(Combat, book, "Edge", 3, 5, 100, "Bullet")
					expect(DamageRules.creditPrune(Combat, book, 100 + WINDOW)).toBe(0)
					expect(book["Edge"]).toBeType("table")
					expect(DamageRules.creditPrune(Combat, book, 0 / 0)).toBe(0)
					expect(DamageRules.creditPrune(Combat, book, 100 + WINDOW + 1)).toBe(1)
				end
			)
		end
	)

	-- 회복 시험 설정: 6 초 지연, 초당 4(실제 Config 와 같은 값이지만 시험이 숫자를 직접 쓰도록 명시한다)
	local regen = table.clone(Combat)
	regen.RegenDelay = 6
	regen.RegenPerSecond = 4

	-- now 초마다 한 걸음씩 걸으며 체력을 따라간다. 반환 (체력, 상태, 걸음별 회복량 표)
	local function walk(state, health, maxHealth, fromTime, toTime, step)
		local gains = {}
		local time = fromTime
		while time <= toTime + 1e-9 do
			local gain
			state, gain = DamageRules.regenStep(regen, state, health, maxHealth, time)
			health += gain
			table.insert(gains, gain)
			time += step
		end
		return health, state, gains
	end

	t.describe(
		"인간 자동 회복: 마지막 피격 뒤 RegenDelay 초 지나야 시작, 초당 RegenPerSecond, 상한",
		function()
			t.test("newRegenState / regenNoteHit: 값(LastHealth·LastHitAt·LastTickAt)과 불변성", function()
				local state = DamageRules.newRegenState(80, 5)
				expect(state).toEqual({ LastHealth = 80, LastHitAt = -math.huge, LastTickAt = 5 })
				local hit = DamageRules.regenNoteHit(state, 9)
				expect(hit).toEqual({ LastHealth = 80, LastHitAt = 9, LastTickAt = 5 })
				expect(state.LastHitAt).toBe(-math.huge)
			end)

			t.test("피격 뒤 지연(6 초) 동안은 0, 그 뒤부터 초당 4 씩 회복한다", function()
				-- 체력 100 으로 시작 → t=10 에 40 을 맞는다(applyDamage 가 regenNoteHit 호출) → 1 초 걸음
				local state = DamageRules.newRegenState(100, 9)
				state = DamageRules.regenNoteHit(state, 10)
				local health, _, gains = walk(state, 60, 100, 10, 20, 1)
				-- t=10..16: 0 (t=16 은 지연이 막 끝난 순간이라 회복할 시간이 0)
				for index = 1, 7 do
					expect({ index, gains[index] }).toEqual({ index, 0 })
				end
				-- t=17..20: 초당 4
				expect({ gains[8], gains[9], gains[10], gains[11] }).toEqual({ 4, 4, 4, 4 })
				expect(health).toBe(60 + 16)
			end)

			t.test(
				"걸음 간격이 지연 도중에 끝나도 지연 이후 시간만큼만 회복한다(앞당겨 주지 않는다)",
				function()
					local state = DamageRules.regenNoteHit(DamageRules.newRegenState(100, 9), 10)
					local gain
					state, gain = DamageRules.regenStep(regen, state, 60, 100, 15) -- 아직 지연 중
					expect(gain).toBe(0)
					state, gain = DamageRules.regenStep(regen, state, 60, 100, 18) -- 지연은 16 에 끝남 → 2 초치
					expect(gain).toBe(8)
				end
			)

			t.test("상한: 최대 체력을 넘지 않고(남은 만큼만), 가득이면 0", function()
				local state = DamageRules.newRegenState(98, 0)
				local next1, gain = DamageRules.regenStep(regen, state, 98, 100, 100)
				expect(gain).toBe(2)
				expect(next1.LastHealth).toBe(100)
				local _, full = DamageRules.regenStep(regen, next1, 100, 100, 101)
				expect(full).toBe(0)
			end)

			t.test("오래 걸음을 건너뛰어도 한 번에 몰아주지 않고 최대 체력까지만", function()
				local state = DamageRules.regenNoteHit(DamageRules.newRegenState(100, 9), 10)
				local _, gain = DamageRules.regenStep(regen, state, 10, 100, 1000)
				expect(gain).toBe(90)
			end)

			t.test(
				"applyDamage 를 거치지 않은 피해(낙하·환경)도 마지막 피격으로 보고 지연을 다시 건다",
				function()
					local state = DamageRules.newRegenState(100, 0)
					-- t=20 에 70 으로 줄어 있다(기록된 피격 없음)
					local gain
					state, gain = DamageRules.regenStep(regen, state, 70, 100, 20)
					expect(gain).toBe(0)
					expect(state.LastHitAt).toBe(20)
					state, gain = DamageRules.regenStep(regen, state, 70, 100, 25)
					expect(gain).toBe(0)
					state, gain = DamageRules.regenStep(regen, state, 70, 100, 27)
					expect(gain).toBe(4) -- 지연은 26 에 끝났고 27 까지 1 초
				end
			)

			t.test("회복 중 또 맞으면(외부 피해 포함) 지연이 다시 시작된다", function()
				local state = DamageRules.newRegenState(100, 0)
				local health = 50
				state = select(1, DamageRules.regenStep(regen, state, health, 100, 1)) -- 외부 피해 감지(지연 시작 t=1)
				health, state = walk(state, health, 100, 8, 10, 1) -- 지연 후 회복 중
				expect(health).toBe(50 + 4 * 3 - 0)
				local hurt = health - 20 -- t=10 에 20 을 더 잃는다
				local gain
				state, gain = DamageRules.regenStep(regen, state, hurt, 100, 11)
				expect(gain).toBe(0)
				state, gain = DamageRules.regenStep(regen, state, hurt, 100, 16)
				expect(gain).toBe(0) -- 11 + 6 = 17 전
				state, gain = DamageRules.regenStep(regen, state, hurt, 100, 18)
				expect(gain).toBe(4) -- 17 부터 1 초
			end)

			t.test(
				"기록된 피격(regenNoteHit)이 있으면 다음 걸음이 같은 피해를 또 피격으로 세지 않는다(걸음 간격만큼 늦지 않는다)",
				function()
					local state = DamageRules.newRegenState(100, 10)
					state = DamageRules.regenNoteHit(state, 10.2) -- 걸음 사이(10 과 10.5)에 맞음
					local gain
					state, gain = DamageRules.regenStep(regen, state, 60, 100, 10.5) -- 체력이 줄어 있지만 이미 기록된 피격
					expect(gain).toBe(0)
					expect(state.LastHitAt).toBe(10.2)
					state, gain = DamageRules.regenStep(regen, state, 60, 100, 16.2)
					expect(gain).toBe(0) -- 지연이 막 끝남
					state, gain = DamageRules.regenStep(regen, state, 60, 100, 17.2)
					expect(gain).toBe(4)
				end
			)

			t.test(
				"체력이 0 이하(죽음)면 회복 0, 외부 회복(체력이 늘어남)은 피격이 아니다",
				function()
					local state = DamageRules.newRegenState(100, 0)
					local gain
					state, gain = DamageRules.regenStep(regen, state, 0, 100, 50)
					expect(gain).toBe(0)
					state, gain = DamageRules.regenStep(regen, state, -5, 100, 51)
					expect(gain).toBe(0)
					local healed = DamageRules.newRegenState(40, 0)
					local after
					after, gain = DamageRules.regenStep(regen, healed, 60, 100, 1)
					expect(after.LastHitAt).toBe(-math.huge)
					expect(gain).toBe(4)
				end
			)

			t.test("새 상태: LastHealth = health + 회복량, LastTickAt = now, 입력 상태는 불변", function()
				local state = DamageRules.newRegenState(100, 0)
				local after, gain = DamageRules.regenStep(regen, state, 90, 100, 30)
				expect(gain).toBe(0) -- 체력이 줄어든 걸음이라 피격으로 본다
				expect(after).toEqual({ LastHealth = 90, LastHitAt = 30, LastTickAt = 30 })
				local after2, gain2 = DamageRules.regenStep(regen, after, 90, 100, 37)
				expect(gain2).toBe(4)
				expect(after2).toEqual({ LastHealth = 94, LastHitAt = 30, LastTickAt = 37 })
				expect(state).toEqual({ LastHealth = 100, LastHitAt = -math.huge, LastTickAt = 0 })
			end)

			t.test("비정상 입력(NaN 체력·시각)은 상태 그대로, 회복 0", function()
				local state = DamageRules.newRegenState(100, 0)
				for _, args in { { 0 / 0, 100, 5 }, { 50, 0 / 0, 5 }, { 50, 100, 0 / 0 } } do
					local after, gain = DamageRules.regenStep(regen, state, args[1], args[2], args[3])
					expect(rawequal(after, state)).toBe(true)
					expect(gain).toBe(0)
				end
			end)

			t.test("시계가 거꾸로 가도 회복량은 음수가 되지 않는다", function()
				local state = DamageRules.newRegenState(50, 100)
				local _, gain = DamageRules.regenStep(regen, state, 50, 100, 90)
				expect(gain).toBe(0)
			end)

			t.test("실제 Config: 회복 속도·지연이 양수라 맞은 뒤 정말 회복된다", function()
				expect(Combat.RegenDelay > 0 and Combat.RegenPerSecond > 0).toBe(true)
				local state = DamageRules.regenNoteHit(DamageRules.newRegenState(100, 0), 1)
				local _, gain = DamageRules.regenStep(Combat, state, 50, 100, 1 + Combat.RegenDelay + 2)
				expect(gain).toBeNear(Combat.RegenPerSecond * 2, 1e-9)
			end)
		end
	)
end
