--!nonstrict
-- SpawnFlow(스폰 상태 기계) 스펙. 시간(now)과 설정은 숫자로 넣어서 결정적으로 검사한다. 계약: docs/stages/stage-1.md §3.4
return function(t)
	local SpawnFlow = t.load("shared/Logic/SpawnFlow")
	local RespawnTimer = t.load("shared/Logic/RespawnTimer")
	local FactionConfig = t.load("shared/Config/Faction")
	local Factions = t.load("shared/Data/Factions")

	-- 설정 키마다 값을 다르게 둔다: 서로 다른 키를 섞어 쓰면 기대값이 어긋나서 바로 드러난다.
	local CFG = { RespawnCooldown = 15, SwitchDelay = 6, FirstSpawnDelay = 4, SpawnRetryDelay = 2 }

	-- 상태 테이블 확인에 쓰는 단계 순서(결정적인 테스트 이름/메시지를 위해 배열로 둔다)
	local PHASES = { "Unselected", "Joining", "Spawning", "Alive", "Dead", "Switching" }

	local function override(base, changes)
		local copy = table.clone(base)
		for key, value in changes do
			copy[key] = value
		end
		return copy
	end

	-- onFactionChanged 는 (State, Effects) 두 값을 돌려준다. State 만 필요할 때 쓴다.
	local function changed(cfg, state, faction, now)
		local newState = SpawnFlow.onFactionChanged(cfg, state, faction, now)
		return newState
	end

	-- 상태 만들기 도우미. 모두 실제 전이 함수로 만든다(테이블을 손으로 짜지 않는다).
	-- 최초 선택 직후(Joining). now = 선택한 시각
	local function joining(faction, now, cfg)
		return changed(cfg or CFG, SpawnFlow.new(), faction, now)
	end

	-- 대기가 끝나서 스폰이 시작된 상태(Spawning)
	local function spawning(faction, now, cfg)
		local state = joining(faction, now, cfg)
		return SpawnFlow.beginSpawn(state, state.SpawnAt)
	end

	-- 캐릭터가 만들어진 상태(Alive). Gen 은 spawning 때의 Gen 그대로다.
	local function alive(faction, now, cfg)
		local state = spawning(faction, now, cfg)
		return SpawnFlow.completeSpawn(state, state.Gen)
	end

	-- 죽은 상태(Dead). deathTime = 사망 시각
	local function dead(faction, deathTime, cfg)
		local living = alive(faction, 0, cfg)
		return SpawnFlow.onDeath(cfg or CFG, living, living.Gen, deathTime)
	end

	-- 모든 단계의 대표 상태 { [단계 이름] = State }. now 는 상태를 만든 시각(사망 시각)이다.
	local function everyPhase(faction, now)
		local other = faction == "Military" and "Civilian" or "Military"
		return {
			Unselected = SpawnFlow.new(),
			Joining = joining(faction, now),
			Spawning = spawning(faction, now),
			Alive = alive(faction, now),
			Dead = dead(faction, now),
			-- 다른 진영에서 이 진영으로 전환한 직후
			Switching = changed(CFG, alive(other, now), faction, now),
		}
	end

	t.describe("테스트 도우미", function()
		t.test("단계별 대표 상태의 Phase 가 이름과 같다", function()
			local states = everyPhase("Military", 100)
			for _, name in PHASES do
				t.expect(states[name].Phase).toBe(name)
			end
		end)

		t.test("Phase 상수는 6개 단계이고 값은 키와 같은 문자열이다", function()
			local count = 0
			for key, value in SpawnFlow.Phase do
				t.expect(value).toBe(key)
				count += 1
			end
			t.expect(count).toBe(#PHASES)
			for _, name in PHASES do
				t.expect(SpawnFlow.Phase[name]).toBe(name)
			end
		end)
	end)

	t.describe("SpawnFlow.new", function()
		t.test("접속 직후는 Unselected(진영 없음, SpawnAt 0, Gen 0)", function()
			local state = SpawnFlow.new()
			t.expect(state.Faction).toBeNil()
			t.expect(state).toEqual({ Phase = "Unselected", SpawnAt = 0, Gen = 0 })
		end)

		t.test("대기 중이 아니고 어떤 시각에도 스폰을 시작할 수 없다", function()
			local state = SpawnFlow.new()
			t.expect(SpawnFlow.isWaiting(state)).toBe(false)
			t.expect(SpawnFlow.isReady(state, 1e9)).toBe(false)
			t.expect(SpawnFlow.beginSpawn(state, 1e9)).toBeNil()
		end)

		t.test("호출할 때마다 새 테이블을 돌려준다", function()
			t.expect(rawequal(SpawnFlow.new(), SpawnFlow.new())).toBe(false)
		end)
	end)

	t.describe("최초 선택", function()
		t.test("최초 선택은 대기 없이 즉시 스폰(Joining, SpawnAt = now)", function()
			-- 실제 Config.Faction 으로: 사양이 "최초 선택은 즉시 스폰"이라서 FirstSpawnDelay 는 0 이다.
			local state, effects = SpawnFlow.onFactionChanged(FactionConfig, SpawnFlow.new(), "Military", 1000)
			t.expect(state).toEqual({ Faction = "Military", Phase = "Joining", SpawnAt = 1000, Gen = 1 })
			t.expect(effects).toEqual({ RemoveCharacter = false })
			t.expect(SpawnFlow.isWaiting(state)).toBe(true)
			t.expect(SpawnFlow.isReady(state, 1000)).toBe(true)
			local begun = SpawnFlow.beginSpawn(state, 1000)
			t.expect(begun).never.toBeNil()
			t.expect(begun.Phase).toBe("Spawning")
		end)

		t.test("최초 선택의 대기 시간은 FirstSpawnDelay 키를 쓴다", function()
			local state = changed(CFG, SpawnFlow.new(), "Civilian", 1000)
			t.expect(state.SpawnAt).toBe(1000 + CFG.FirstSpawnDelay)
			t.expect(SpawnFlow.isReady(state, 1000 + CFG.FirstSpawnDelay - 0.001)).toBe(false)
			t.expect(SpawnFlow.isReady(state, 1000 + CFG.FirstSpawnDelay)).toBe(true)
		end)

		t.test("최초 선택은 캐릭터 제거 효과가 없다(아직 캐릭터가 없다)", function()
			local _, effects = SpawnFlow.onFactionChanged(CFG, SpawnFlow.new(), "Monster", 5)
			t.expect(effects.RemoveCharacter).toBe(false)
		end)

		t.test("최초 선택은 진영마다 같은 규칙이다(괴수·군대·민간인)", function()
			for _, faction in Factions.List do
				local state, effects = SpawnFlow.onFactionChanged(CFG, SpawnFlow.new(), faction, 200)
				t.expect(state).toEqual({
					Faction = faction,
					Phase = "Joining",
					SpawnAt = 200 + CFG.FirstSpawnDelay,
					Gen = 1,
				})
				t.expect(effects.RemoveCharacter).toBe(false)
			end
		end)

		t.test("Joining 이 끝나면 Spawning 으로 넘어가 같은 진영으로 스폰한다", function()
			local state = joining("Monster", 300)
			local begun = SpawnFlow.beginSpawn(state, state.SpawnAt)
			t.expect(begun).toEqual({ Faction = "Monster", Phase = "Spawning", SpawnAt = 0, Gen = state.Gen + 1 })
		end)
	end)

	t.describe("진영 전환", function()
		t.test("전환하면 SwitchDelay 뒤에 스폰(Switching)", function()
			local living = alive("Military", 1000)
			local state, effects = SpawnFlow.onFactionChanged(CFG, living, "Civilian", 2000)
			t.expect(state).toEqual({
				Faction = "Civilian",
				Phase = "Switching",
				SpawnAt = 2000 + CFG.SwitchDelay,
				Gen = living.Gen + 1,
			})
			t.expect(effects).toEqual({ RemoveCharacter = true })
			t.expect(SpawnFlow.isWaiting(state)).toBe(true)
			t.expect(SpawnFlow.isReady(state, 2000 + CFG.SwitchDelay - 0.001)).toBe(false)
			t.expect(SpawnFlow.isReady(state, 2000 + CFG.SwitchDelay)).toBe(true)
		end)

		t.test("전환 대기가 끝나면 새 진영으로 스폰을 시작한다", function()
			local state = changed(CFG, alive("Military", 0), "Civilian", 2000)
			t.expect(SpawnFlow.beginSpawn(state, state.SpawnAt - 0.5)).toBeNil()
			local begun = SpawnFlow.beginSpawn(state, state.SpawnAt)
			t.expect(begun.Phase).toBe("Spawning")
			t.expect(begun.Faction).toBe("Civilian")
			t.expect(SpawnFlow.completeSpawn(begun, begun.Gen).Phase).toBe("Alive")
		end)

		t.test("전환 시 현재 캐릭터 제거 효과(어느 단계에서 전환해도)", function()
			local states = everyPhase("Military", 100)
			for _, name in PHASES do
				if name ~= "Unselected" then
					local state, effects = SpawnFlow.onFactionChanged(CFG, states[name], "Civilian", 200)
					t.expect(effects).toEqual({ RemoveCharacter = true })
					t.expect(state.Phase).toBe("Switching")
					t.expect(state.Faction).toBe("Civilian")
					t.expect(state.Gen).toBe(states[name].Gen + 1)
				end
			end
		end)

		t.test(
			"전환은 선택 즉시 새 진영 자리를 차지한다(대기 중에도 Faction 은 새 진영)",
			function()
				local state = changed(CFG, alive("Monster", 0), "Military", 50)
				t.expect(state.Faction).toBe("Military")
				t.expect(SpawnFlow.isWaiting(state)).toBe(true)
			end
		)

		t.test("부활 쿨타임과 전환 대기는 서로 다른 키(값을 다르게 설정해 검증)", function()
			-- 쿨타임이 더 긴 설정: 사망 100 → 115, 전환 200 → 206
			local longCooldown = override(CFG, { RespawnCooldown = 15, SwitchDelay = 6 })
			t.expect(dead("Military", 100, longCooldown).SpawnAt).toBe(115)
			t.expect(changed(longCooldown, alive("Military", 0, longCooldown), "Civilian", 200).SpawnAt).toBe(206)
			-- 전환 대기가 더 긴 설정: 사망 100 → 103, 전환 200 → 240
			local longSwitch = override(CFG, { RespawnCooldown = 3, SwitchDelay = 40 })
			t.expect(dead("Military", 100, longSwitch).SpawnAt).toBe(103)
			t.expect(changed(longSwitch, alive("Military", 0, longSwitch), "Civilian", 200).SpawnAt).toBe(240)
		end)

		t.test("사망 중 전환하면 둘 중 늦은 시각(D-012)", function()
			local died = dead("Military", 100) -- SpawnAt = 100 + 15 = 115
			t.expect(died.SpawnAt).toBe(115)
			-- 지금(102) + SwitchDelay(6) = 108 < 115 → 남은 부활 시각 115 가 이긴다
			t.expect(changed(CFG, died, "Civilian", 102).SpawnAt).toBe(115)
			-- 전환 대기가 더 길면(102 + 30 = 132 > 115) 전환 대기가 이긴다
			t.expect(changed(override(CFG, { SwitchDelay = 30 }), died, "Civilian", 102).SpawnAt).toBe(132)
			-- 같은 시각(102 + 13 = 115)이면 그 값
			t.expect(changed(override(CFG, { SwitchDelay = 13 }), died, "Civilian", 102).SpawnAt).toBe(115)
		end)

		t.test(
			"SwitchDelay 가 0 이어도 사망 중 전환으로 부활 쿨타임을 줄일 수 없다(D-012 악용 방지)",
			function()
				local noDelay = override(CFG, { SwitchDelay = 0 })
				local died = dead("Military", 100, noDelay)
				t.expect(changed(noDelay, died, "Civilian", 102).SpawnAt).toBe(died.SpawnAt)
				-- 살아 있을 때는 대기가 0 이므로 바로 스폰
				t.expect(changed(noDelay, alive("Military", 0, noDelay), "Civilian", 102).SpawnAt).toBe(102)
			end
		)

		t.test("생성 실패로 재시도 대기(Dead) 중인 전환도 늦은 시각을 쓴다", function()
			local running = spawning("Military", 0)
			local failed = SpawnFlow.failSpawn(CFG, running, running.Gen, 100)
			t.expect(failed.SpawnAt).toBe(100 + CFG.SpawnRetryDelay) -- 102
			t.expect(changed(CFG, failed, "Civilian", 101).SpawnAt).toBe(101 + CFG.SwitchDelay) -- 107 > 102
			t.expect(changed(override(CFG, { SwitchDelay = 0 }), failed, "Civilian", 101).SpawnAt).toBe(102)
		end)

		-- 사망 중 전환한 뒤 대기 중(Switching)에 또 전환하는 연쇄(D-012). 전환 대기가 부활 쿨타임보다 짧거나 0 인 설정에서
		-- 하한이 버려지면 전환 두 번으로 쿨타임을 줄일 수 있다(CFG 는 SwitchDelay 6 < RespawnCooldown 15 라서 그 설정이다).
		t.test(
			"사망 중 연속으로 전환해도 사망으로 정해진 부활 시각이 하한으로 남는다(SwitchDelay < RespawnCooldown)",
			function()
				-- CFG: 부활 쿨타임 15, 전환 대기 6. 사망 100 → 부활 시각 115
				local died = dead("Military", 100)
				t.expect(died.SpawnAt).toBe(115)
				-- 첫 전환(101): 101 + 6 = 107 < 115 → 115 유지
				local first = changed(CFG, died, "Civilian", 101)
				t.expect(first.Phase).toBe("Switching")
				t.expect(first.SpawnAt).toBe(115)
				-- 대기 중 재전환(102): 102 + 6 = 108 < 115. 하한이 버려지면 여기서 108 이 되어 7초 만에 부활한다
				local second, effects = SpawnFlow.onFactionChanged(CFG, first, "Military", 102)
				t.expect(second.Phase).toBe("Switching")
				t.expect(second.Faction).toBe("Military")
				t.expect(second.SpawnAt).toBe(115)
				t.expect(second.Gen).toBe(first.Gen + 1)
				t.expect(effects).toEqual({ RemoveCharacter = true })
				-- 몇 번을 더 바꿔도 같다
				local third = changed(CFG, second, "Monster", 103)
				local fourth = changed(CFG, third, "Civilian", 104)
				t.expect(third.SpawnAt).toBe(115)
				t.expect(fourth.SpawnAt).toBe(115)
				-- 부활 시각 전에는 스폰할 수 없고, 부활 시각에는 시작된다
				t.expect(SpawnFlow.isReady(fourth, 108)).toBe(false)
				t.expect(SpawnFlow.beginSpawn(fourth, 114.999)).toBeNil()
				t.expect(SpawnFlow.beginSpawn(fourth, 115).Phase).toBe("Spawning")
			end
		)

		t.test(
			"SwitchDelay 가 0 이어도 연속 전환으로 부활 쿨타임을 줄일 수 없다(D-012 악용 방지)",
			function()
				local noDelay = override(CFG, { SwitchDelay = 0 })
				local died = dead("Military", 100, noDelay) -- 부활 시각 115
				local first = changed(noDelay, died, "Civilian", 102)
				local second = changed(noDelay, first, "Military", 103) -- 하한이 버려지면 103 이 되어 12초 일찍 부활한다
				t.expect(first.SpawnAt).toBe(115)
				t.expect(second.SpawnAt).toBe(115)
				t.expect(SpawnFlow.isReady(second, 103)).toBe(false)
				t.expect(SpawnFlow.isReady(second, 114.999)).toBe(false)
				t.expect(SpawnFlow.isReady(second, 115)).toBe(true)
			end
		)

		t.test(
			"연속 전환의 스폰 시각은 처음 부활 시각과 마지막 전환 + SwitchDelay 중 늦은 쪽이다(더하지 않는다)",
			function()
				local died = dead("Military", 100) -- 부활 시각 115, SwitchDelay 6
				local first = changed(CFG, died, "Civilian", 101)
				t.expect(first.SpawnAt).toBe(115)
				-- 113 + 6 = 119 > 115: 전환 대기가 이긴다
				local second = changed(CFG, first, "Military", 113)
				t.expect(second.SpawnAt).toBe(119)
				-- 하한(115)을 넘긴 뒤에는 평소처럼 마지막 전환 + SwitchDelay
				local third = changed(CFG, second, "Monster", 114)
				t.expect(third.SpawnAt).toBe(120)
				-- 전환 대기가 처음부터 하한을 넘는 설정이면 마지막 전환 + SwitchDelay 가 이긴다
				local longSwitch = override(CFG, { SwitchDelay = 30 })
				local slow = changed(longSwitch, changed(longSwitch, died, "Civilian", 101), "Military", 102)
				t.expect(slow.SpawnAt).toBe(102 + 30)
			end
		)

		t.test(
			"생성 실패 재시도 대기(Dead)에서 이어진 연속 전환도 재시도 시각 아래로 내려가지 않는다",
			function()
				local running = spawning("Military", 0)
				local failed = SpawnFlow.failSpawn(CFG, running, running.Gen, 100) -- 재시도 시각 102
				local noDelay = override(CFG, { SwitchDelay = 0 })
				local first = changed(noDelay, failed, "Civilian", 100.5)
				local second = changed(noDelay, first, "Military", 101)
				t.expect(first.SpawnAt).toBe(100 + CFG.SpawnRetryDelay)
				t.expect(second.SpawnAt).toBe(100 + CFG.SpawnRetryDelay)
				t.expect(SpawnFlow.isReady(second, 101.999)).toBe(false)
			end
		)

		t.test(
			"부활 시각이 지나 스폰이 시작되면 하한은 남지 않는다(이후 전환은 지금 + SwitchDelay)",
			function()
				local died = dead("Military", 100) -- 부활 시각 115
				local switching = changed(CFG, died, "Civilian", 101)
				local begun = SpawnFlow.beginSpawn(switching, 115)
				-- 스폰 중 전환
				t.expect(changed(CFG, begun, "Military", 116).SpawnAt).toBe(116 + CFG.SwitchDelay)
				-- 스폰이 끝난 뒤 전환, 그 대기 중의 재전환: 이전 사망의 시각이 되살아나지 않는다
				local living = SpawnFlow.completeSpawn(begun, begun.Gen)
				local again = changed(CFG, living, "Military", 117)
				t.expect(again.SpawnAt).toBe(117 + CFG.SwitchDelay)
				t.expect(changed(CFG, again, "Monster", 118).SpawnAt).toBe(118 + CFG.SwitchDelay)
			end
		)

		t.test(
			"전수 탐색: SwitchDelay 와 전환 시각이 어떤 조합이어도 연속 전환은 부활 시각을 앞당기지 못한다",
			function()
				-- 부활 쿨타임 15 고정. 전환 대기는 0·쿨타임보다 짧음·같음·김을 모두 본다. 전환 시각은 사망(100) 직후부터 쿨타임이 지난 뒤까지.
				local deathTime = 100
				local lastTime = deathTime + 40
				for _, switchDelay in { 0, 1, 5, 6, 14, 15, 16, 30 } do
					local cfg = override(CFG, { RespawnCooldown = 15, SwitchDelay = switchDelay })
					local died = dead("Military", deathTime, cfg)
					local living = alive("Military", 0, cfg)
					for firstAt = deathTime, lastTime do
						for secondAt = firstAt, lastTime do
							-- 사망 → 전환 → 재전환: 처음 부활 시각과 마지막 전환 + SwitchDelay 중 늦은 쪽
							local second = changed(cfg, changed(cfg, died, "Civilian", firstAt), "Military", secondAt)
							local expected = math.max(died.SpawnAt, secondAt + switchDelay)
							if second.SpawnAt ~= expected then
								error(
									string.format(
										"사망 후 전환: SwitchDelay %d, 전환 %d → %d 에서 SpawnAt %s (기대 %s)",
										switchDelay,
										firstAt,
										secondAt,
										tostring(second.SpawnAt),
										tostring(expected)
									),
									0
								)
							end
							-- 살아서 전환했다면 사망으로 정해진 시각이 없다: 마지막 전환 + SwitchDelay 그대로(하한이 새어 들어가면 안 된다)
							local aliveSecond =
								changed(cfg, changed(cfg, living, "Civilian", firstAt), "Military", secondAt)
							if aliveSecond.SpawnAt ~= secondAt + switchDelay then
								error(
									string.format(
										"살아서 전환: SwitchDelay %d, 전환 %d → %d 에서 SpawnAt %s (기대 %s)",
										switchDelay,
										firstAt,
										secondAt,
										tostring(aliveSecond.SpawnAt),
										tostring(secondAt + switchDelay)
									),
									0
								)
							end
						end
					end
				end
			end
		)

		t.test(
			"사망과 무관한 단계(Joining/Spawning/Alive, 살아서 전환한 Switching)에서 전환하면 항상 지금 + SwitchDelay",
			function()
				-- everyPhase 의 Switching 은 다른 진영에서 살아 있다가 전환한 것이다. Dead 에서 이어진 Switching 은 위의 연쇄 시험이 다룬다.
				local states = everyPhase("Military", 100)
				for _, name in { "Joining", "Spawning", "Alive", "Switching" } do
					t.expect(changed(CFG, states[name], "Civilian", 500).SpawnAt).toBe(500 + CFG.SwitchDelay)
				end
			end
		)

		t.test("살아서 전환한 뒤 대기 중에 다시 전환하면 대기가 새로 시작된다", function()
			local first = changed(CFG, alive("Monster", 0), "Military", 100) -- SpawnAt 106
			local second, effects = SpawnFlow.onFactionChanged(CFG, first, "Civilian", 103)
			t.expect(second.Phase).toBe("Switching")
			t.expect(second.Faction).toBe("Civilian")
			t.expect(second.SpawnAt).toBe(103 + CFG.SwitchDelay)
			t.expect(second.Gen).toBe(first.Gen + 1)
			t.expect(effects.RemoveCharacter).toBe(true)
		end)

		t.test("같은 진영 재선택은 상태를 바꾸지 않는다", function()
			local states = everyPhase("Military", 100)
			for _, name in PHASES do
				if name ~= "Unselected" then
					local before = table.clone(states[name])
					local state, effects = SpawnFlow.onFactionChanged(CFG, states[name], "Military", 999)
					t.expect(rawequal(state, states[name])).toBe(true)
					t.expect(state).toEqual(before)
					t.expect(effects).toEqual({ RemoveCharacter = false })
				end
			end
		end)
	end)

	t.describe("이탈", function()
		t.test("이탈하면 Unselected 와 캐릭터 제거", function()
			local states = everyPhase("Military", 100)
			for _, name in PHASES do
				if name ~= "Unselected" then
					local state, effects = SpawnFlow.onFactionChanged(CFG, states[name], nil, 200)
					t.expect(state.Faction).toBeNil()
					t.expect(state).toEqual({ Phase = "Unselected", SpawnAt = 0, Gen = states[name].Gen + 1 })
					t.expect(effects).toEqual({ RemoveCharacter = true })
				end
			end
		end)

		t.test("진영이 없는 상태에서의 이탈은 아무 일도 아니다", function()
			local fresh = SpawnFlow.new()
			local state, effects = SpawnFlow.onFactionChanged(CFG, fresh, nil, 10)
			t.expect(rawequal(state, fresh)).toBe(true)
			t.expect(effects).toEqual({ RemoveCharacter = false })
		end)

		t.test("이탈한 뒤에는 어떤 시각에도 스폰이 시작되지 않는다", function()
			local state = changed(CFG, dead("Military", 100), nil, 101)
			t.expect(SpawnFlow.isWaiting(state)).toBe(false)
			t.expect(SpawnFlow.isReady(state, 1e9)).toBe(false)
			t.expect(SpawnFlow.beginSpawn(state, 1e9)).toBeNil()
		end)

		t.test("이탈 후 다시 선택하면 최초 선택(Joining)으로 시작한다", function()
			local left = changed(CFG, alive("Military", 0), nil, 100)
			local state, effects = SpawnFlow.onFactionChanged(CFG, left, "Civilian", 110)
			t.expect(state).toEqual({
				Faction = "Civilian",
				Phase = "Joining",
				SpawnAt = 110 + CFG.FirstSpawnDelay,
				Gen = left.Gen + 1,
			})
			t.expect(effects.RemoveCharacter).toBe(false)
		end)

		t.test("스폰 중 이탈하면 진행 중이던 completeSpawn 이 nil 이다", function()
			local running = spawning("Military", 0)
			local left = changed(CFG, running, nil, 5)
			t.expect(SpawnFlow.completeSpawn(left, running.Gen)).toBeNil()
			t.expect(SpawnFlow.completeSpawn(left, left.Gen)).toBeNil()
			t.expect(SpawnFlow.failSpawn(CFG, left, running.Gen, 5)).toBeNil()
		end)
	end)

	t.describe("사망과 부활", function()
		t.test("사망 후 Dead, SpawnAt = now + RespawnCooldown(괴수·인간 같음)", function()
			-- 실제 Config.Faction 으로: 사양은 괴수와 인간 모두 같은 부활 쿨타임이다.
			for _, faction in Factions.List do
				local living = alive(faction, 0, FactionConfig)
				local state = SpawnFlow.onDeath(FactionConfig, living, living.Gen, 1000)
				t.expect(state).toEqual({
					Faction = faction,
					Phase = "Dead",
					SpawnAt = 1000 + FactionConfig.RespawnCooldown,
					Gen = living.Gen + 1,
				})
			end
		end)

		t.test("사망해도 진영은 유지된다(페널티 없음)", function()
			for _, faction in Factions.List do
				local state = dead(faction, 100)
				t.expect(state.Faction).toBe(faction)
				-- 부활 후에도 같은 진영
				local respawned = SpawnFlow.beginSpawn(state, state.SpawnAt)
				t.expect(respawned.Faction).toBe(faction)
				t.expect(SpawnFlow.completeSpawn(respawned, respawned.Gen).Faction).toBe(faction)
			end
		end)

		t.test(
			"사망은 State 하나만 돌려준다(캐릭터는 다음 스폰 때까지 그대로 둔다)",
			function()
				-- 전환·이탈과 달리 제거 효과(Effects)가 없다. 다음 스폰이 시작될 때 LoadCharacter 가 캐릭터를 교체한다.
				local living = alive("Military", 0)
				local results = { SpawnFlow.onDeath(CFG, living, living.Gen, 10) }
				t.expect(#results).toBe(1)
				t.expect(results[1].Phase).toBe("Dead")
			end
		)

		t.test("부활 경계: SpawnAt 직전까지 대기, SpawnAt 에 준비됨", function()
			local state = dead("Military", 100) -- SpawnAt = 115
			t.expect(SpawnFlow.isReady(state, 114.999)).toBe(false)
			t.expect(SpawnFlow.beginSpawn(state, 114.999)).toBeNil()
			t.expect(SpawnFlow.isReady(state, 115)).toBe(true)
			t.expect(SpawnFlow.beginSpawn(state, 115).Phase).toBe("Spawning")
			t.expect(SpawnFlow.isReady(state, 10000)).toBe(true)
		end)

		t.test("서버 시각처럼 큰 소수 시각에서도 경계가 정확하다", function()
			local deathTime = 1731172800.123
			local state = dead("Civilian", deathTime)
			t.expect(state.SpawnAt).toBe(deathTime + CFG.RespawnCooldown)
			t.expect(SpawnFlow.isReady(state, deathTime + CFG.RespawnCooldown - 0.001)).toBe(false)
			t.expect(SpawnFlow.isReady(state, deathTime + CFG.RespawnCooldown)).toBe(true)
		end)

		t.test("죽은 뒤의 상태는 대기 중이고 살아 있을 때는 대기 중이 아니다", function()
			t.expect(SpawnFlow.isWaiting(dead("Military", 0))).toBe(true)
			t.expect(SpawnFlow.isWaiting(alive("Military", 0))).toBe(false)
			t.expect(SpawnFlow.isReady(alive("Military", 0), 1e9)).toBe(false)
		end)

		t.test("Alive 가 아닐 때 온 사망 알림은 무시한다", function()
			local states = everyPhase("Military", 100)
			for _, name in PHASES do
				if name ~= "Alive" then
					t.expect(SpawnFlow.onDeath(CFG, states[name], states[name].Gen, 300)).toBeNil()
				end
			end
		end)

		t.test("같은 죽음이 두 번 알려져도 한 번만 처리한다(Died 와 AncestryChanged)", function()
			local living = alive("Military", 0)
			local first = SpawnFlow.onDeath(CFG, living, living.Gen, 50)
			t.expect(first).never.toBeNil()
			t.expect(SpawnFlow.onDeath(CFG, first, living.Gen, 51)).toBeNil()
		end)

		t.test(
			"캐릭터 생성에 실패하면 SpawnRetryDelay 뒤에 재시도한다(부활 쿨타임이 아니다)",
			function()
				local running = spawning("Military", 0)
				local failed = SpawnFlow.failSpawn(CFG, running, running.Gen, 100)
				t.expect(failed).toEqual({
					Faction = "Military",
					Phase = "Dead",
					SpawnAt = 100 + CFG.SpawnRetryDelay,
					Gen = running.Gen + 1,
				})
				t.expect(CFG.SpawnRetryDelay).never.toBe(CFG.RespawnCooldown)
				t.expect(SpawnFlow.isReady(failed, 100 + CFG.SpawnRetryDelay - 0.001)).toBe(false)
				local retry = SpawnFlow.beginSpawn(failed, 100 + CFG.SpawnRetryDelay)
				t.expect(retry.Phase).toBe("Spawning")
				t.expect(retry.Faction).toBe("Military")
				t.expect(retry.Gen).toBe(failed.Gen + 1)
			end
		)

		t.test("failSpawn 은 Spawning 이 아니면 nil 이다", function()
			local states = everyPhase("Military", 100)
			for _, name in PHASES do
				if name ~= "Spawning" then
					t.expect(SpawnFlow.failSpawn(CFG, states[name], states[name].Gen, 300)).toBeNil()
				end
			end
		end)

		t.test("선택부터 부활까지 한 바퀴: 선택 → 스폰 → 사망 → 15초 후 부활", function()
			-- 실제 Config.Faction 으로 사양 문장 전체를 따라간다.
			local state, effects = SpawnFlow.onFactionChanged(FactionConfig, SpawnFlow.new(), "Civilian", 100)
			t.expect(effects.RemoveCharacter).toBe(false)
			state = SpawnFlow.beginSpawn(state, 100) -- 최초 선택은 대기 없음
			local gen = state.Gen
			state = SpawnFlow.completeSpawn(state, gen)
			t.expect(state.Phase).toBe("Alive")
			state = SpawnFlow.onDeath(FactionConfig, state, gen, 200)
			t.expect(state.Phase).toBe("Dead")
			t.expect(SpawnFlow.beginSpawn(state, 200 + FactionConfig.RespawnCooldown - 1)).toBeNil()
			state = SpawnFlow.beginSpawn(state, 200 + FactionConfig.RespawnCooldown)
			t.expect(state.Phase).toBe("Spawning")
			state = SpawnFlow.completeSpawn(state, state.Gen)
			t.expect(state.Phase).toBe("Alive")
			t.expect(state.Faction).toBe("Civilian")
		end)
	end)

	t.describe("스폰 시작과 완료", function()
		t.test("준비되지 않으면 beginSpawn 은 nil", function()
			local states = everyPhase("Military", 100)
			-- 대기 단계지만 시각이 이른 경우
			for _, name in { "Joining", "Dead", "Switching" } do
				local state = states[name]
				t.expect(SpawnFlow.beginSpawn(state, state.SpawnAt - 0.001)).toBeNil()
			end
			-- 대기 단계가 아니면 시각이 늦어도 nil
			for _, name in { "Unselected", "Spawning", "Alive" } do
				t.expect(SpawnFlow.beginSpawn(states[name], 1e9)).toBeNil()
			end
		end)

		t.test("beginSpawn 은 한 번만 성공한다(결과 상태에서는 다시 시작할 수 없다)", function()
			local state = joining("Military", 100)
			local begun = SpawnFlow.beginSpawn(state, state.SpawnAt)
			t.expect(begun).never.toBeNil()
			t.expect(SpawnFlow.beginSpawn(begun, state.SpawnAt)).toBeNil()
			t.expect(SpawnFlow.beginSpawn(begun, 1e9)).toBeNil()
		end)

		t.test("beginSpawn 은 SpawnAt 을 0 으로 하고 Gen 을 올린다", function()
			local state = dead("Military", 100)
			local begun = SpawnFlow.beginSpawn(state, state.SpawnAt)
			t.expect(begun.SpawnAt).toBe(0)
			t.expect(begun.Gen).toBe(state.Gen + 1)
			t.expect(begun.Phase).toBe("Spawning")
		end)

		t.test("completeSpawn 은 Spawning 이고 Gen 이 같을 때만 Alive(Gen 그대로)", function()
			local running = spawning("Military", 0)
			local state = SpawnFlow.completeSpawn(running, running.Gen)
			t.expect(state).toEqual({ Faction = "Military", Phase = "Alive", SpawnAt = 0, Gen = running.Gen })
		end)

		t.test("completeSpawn 은 Spawning 이 아닌 단계에서는 nil", function()
			local states = everyPhase("Military", 100)
			for _, name in PHASES do
				if name ~= "Spawning" then
					t.expect(SpawnFlow.completeSpawn(states[name], states[name].Gen)).toBeNil()
				end
			end
		end)

		t.test("completeSpawn 이 끝난 뒤 같은 Gen 으로 사망이 처리된다", function()
			local running = spawning("Military", 0)
			local gen = running.Gen
			local living = SpawnFlow.completeSpawn(running, gen)
			local state = SpawnFlow.onDeath(CFG, living, gen, 40)
			t.expect(state.Phase).toBe("Dead")
		end)

		t.test("같은 completeSpawn 이 두 번 도착해도 한 번만 처리한다", function()
			local running = spawning("Military", 0)
			local living = SpawnFlow.completeSpawn(running, running.Gen)
			t.expect(SpawnFlow.completeSpawn(living, running.Gen)).toBeNil()
		end)
	end)

	t.describe("경쟁 상태(낡은 사건 무시)", function()
		t.test("낡은 Gen 의 completeSpawn/onDeath/failSpawn 은 무시(nil)", function()
			local running = spawning("Military", 0)
			local living = SpawnFlow.completeSpawn(running, running.Gen)
			-- Spawning 에서 낡은 Gen
			t.expect(SpawnFlow.completeSpawn(running, running.Gen - 1)).toBeNil()
			t.expect(SpawnFlow.completeSpawn(running, running.Gen + 1)).toBeNil()
			t.expect(SpawnFlow.failSpawn(CFG, running, running.Gen - 1, 10)).toBeNil()
			t.expect(SpawnFlow.failSpawn(CFG, running, running.Gen + 1, 10)).toBeNil()
			-- Alive 에서 낡은 Gen
			t.expect(SpawnFlow.onDeath(CFG, living, living.Gen - 1, 10)).toBeNil()
			t.expect(SpawnFlow.onDeath(CFG, living, living.Gen + 1, 10)).toBeNil()
		end)

		t.test("스폰 중 진영을 바꾸면 completeSpawn 이 nil", function()
			local running = spawning("Military", 0)
			local switched = changed(CFG, running, "Civilian", 5)
			t.expect(SpawnFlow.completeSpawn(switched, running.Gen)).toBeNil()
			t.expect(SpawnFlow.completeSpawn(switched, switched.Gen)).toBeNil()
			t.expect(switched.Phase).toBe("Switching")
		end)

		t.test("낡은 failSpawn 이 새 스폰을 망치지 않는다", function()
			local first = spawning("Military", 0)
			local staleGen = first.Gen
			local switched = changed(CFG, first, "Civilian", 10)
			local second = SpawnFlow.beginSpawn(switched, switched.SpawnAt)
			t.expect(SpawnFlow.failSpawn(CFG, second, staleGen, 99)).toBeNil()
			t.expect(SpawnFlow.completeSpawn(second, staleGen)).toBeNil()
			t.expect(SpawnFlow.completeSpawn(second, second.Gen).Phase).toBe("Alive")
		end)

		t.test(
			"전환으로 제거된 캐릭터의 Died 는 무시하고 새 캐릭터의 Died 는 처리한다",
			function()
				local living = alive("Military", 0)
				local oldGen = living.Gen
				local switched = changed(CFG, living, "Civilian", 50)
				-- 제거(Destroy)된 캐릭터에서 오는 Died/AncestryChanged
				t.expect(SpawnFlow.onDeath(CFG, switched, oldGen, 50)).toBeNil()
				-- 새 진영으로 스폰이 끝난 뒤에 도착한 옛 캐릭터의 늦은 알림도 무시
				local begun = SpawnFlow.beginSpawn(switched, switched.SpawnAt)
				local newLiving = SpawnFlow.completeSpawn(begun, begun.Gen)
				t.expect(SpawnFlow.onDeath(CFG, newLiving, oldGen, 99)).toBeNil()
				t.expect(SpawnFlow.onDeath(CFG, newLiving, begun.Gen, 99).Phase).toBe("Dead")
			end
		)

		t.test("부활 뒤에 이전 캐릭터의 사망 알림이 늦게 와도 무시한다", function()
			local living = alive("Military", 0)
			local firstGen = living.Gen
			local died = SpawnFlow.onDeath(CFG, living, firstGen, 20)
			local begun = SpawnFlow.beginSpawn(died, died.SpawnAt)
			local reborn = SpawnFlow.completeSpawn(begun, begun.Gen)
			t.expect(SpawnFlow.onDeath(CFG, reborn, firstGen, 40)).toBeNil()
			t.expect(SpawnFlow.onDeath(CFG, reborn, begun.Gen, 40).Phase).toBe("Dead")
		end)

		t.test("Gen 이 숫자가 아니거나 없으면 무시한다", function()
			local running = spawning("Military", 0)
			local living = SpawnFlow.completeSpawn(running, running.Gen)
			t.expect(SpawnFlow.completeSpawn(running, nil)).toBeNil()
			t.expect(SpawnFlow.completeSpawn(running, "2")).toBeNil()
			t.expect(SpawnFlow.failSpawn(CFG, running, nil, 1)).toBeNil()
			t.expect(SpawnFlow.onDeath(CFG, living, nil, 1)).toBeNil()
			t.expect(SpawnFlow.onDeath(CFG, living, "2", 1)).toBeNil()
		end)

		t.test(
			"Gen 은 상태가 바뀔 때마다 오른다(선택·스폰 시작·사망·전환·이탈·실패)",
			function()
				local gens = {}
				local function record(state)
					table.insert(gens, state.Gen)
					return state
				end
				local state = record(SpawnFlow.new())
				state = record(changed(CFG, state, "Military", 0)) -- 선택
				state = record(SpawnFlow.beginSpawn(state, 100)) -- 스폰 시작
				state = record(SpawnFlow.failSpawn(CFG, state, state.Gen, 100)) -- 실패
				state = record(SpawnFlow.beginSpawn(state, 200)) -- 재시도
				state = record(SpawnFlow.completeSpawn(state, state.Gen)) -- 완료(Gen 유지)
				state = record(SpawnFlow.onDeath(CFG, state, state.Gen, 300)) -- 사망
				state = record(changed(CFG, state, "Civilian", 301)) -- 전환
				state = record(changed(CFG, state, nil, 302)) -- 이탈
				-- 완료만 같은 값(직전 Gen 유지), 나머지는 정확히 1 씩 증가
				t.expect(gens).toEqual({ 0, 1, 2, 3, 4, 4, 5, 6, 7 })
			end
		)
	end)

	t.describe("불변성", function()
		t.test("입력 상태를 변경하지 않는다(freeze 한 입력 허용)", function()
			local cfg = table.freeze(table.clone(CFG))
			local states = everyPhase("Military", 100)
			for _, name in PHASES do
				local state = table.freeze(table.clone(states[name]))
				local before = table.clone(state)
				-- freeze 된 테이블에 쓰기를 시도하면 오류가 나므로, 오류 없이 끝나면 입력을 바꾸지 않은 것이다.
				SpawnFlow.onFactionChanged(cfg, state, "Civilian", 50)
				SpawnFlow.onFactionChanged(cfg, state, state.Faction, 50)
				SpawnFlow.onFactionChanged(cfg, state, nil, 50)
				SpawnFlow.isWaiting(state)
				SpawnFlow.isReady(state, 1e9)
				SpawnFlow.beginSpawn(state, 1e9)
				SpawnFlow.completeSpawn(state, state.Gen)
				SpawnFlow.failSpawn(cfg, state, state.Gen, 50)
				SpawnFlow.onDeath(cfg, state, state.Gen, 50)
				t.expect(state).toEqual(before)
			end
		end)

		t.test("상태를 바꾸는 호출은 입력과 다른 새 테이블을 돌려준다", function()
			local states = everyPhase("Military", 100)
			local living = states.Alive
			t.expect(rawequal(changed(CFG, living, "Civilian", 1), living)).toBe(false)
			t.expect(rawequal(changed(CFG, living, nil, 1), living)).toBe(false)
			t.expect(rawequal(SpawnFlow.onDeath(CFG, living, living.Gen, 1), living)).toBe(false)
			t.expect(rawequal(SpawnFlow.beginSpawn(states.Dead, 1e9), states.Dead)).toBe(false)
			t.expect(rawequal(SpawnFlow.completeSpawn(states.Spawning, states.Spawning.Gen), states.Spawning))
				.toBe(false)
		end)

		t.test("같은 입력은 항상 같은 결과를 돌려준다(숨은 상태 없음)", function()
			local living = alive("Military", 0)
			local a, effectsA = SpawnFlow.onFactionChanged(CFG, living, "Civilian", 77)
			local b, effectsB = SpawnFlow.onFactionChanged(CFG, living, "Civilian", 77)
			t.expect(a).toEqual(b)
			t.expect(effectsA).toEqual(effectsB)
			t.expect(rawequal(effectsA, effectsB)).toBe(false) -- 효과 표는 호출마다 새로 만든다
		end)

		t.test(
			"한 플레이어의 상태 변화가 다른 플레이어 상태에 영향을 주지 않는다",
			function()
				local one = alive("Military", 0)
				local two = alive("Military", 0)
				local oneBefore = table.clone(one)
				changed(CFG, two, "Civilian", 10)
				SpawnFlow.onDeath(CFG, two, two.Gen, 10)
				t.expect(one).toEqual(oneBefore)
			end
		)
	end)

	t.describe("RespawnTimer 와 일치", function()
		t.test("RespawnTimer.isReady 와 SpawnFlow.isReady 가 같은 판정", function()
			local states = {
				Dead = dead("Military", 100),
				Joining = joining("Civilian", 100),
				Switching = changed(CFG, alive("Military", 0), "Civilian", 100),
			}
			for name, state in states do
				local deadline = state.SpawnAt
				local times = {
					deadline - 100,
					deadline - 1,
					deadline - 1e-6,
					deadline - 1e-9,
					deadline,
					deadline + 1e-9,
					deadline + 1,
					deadline + 1e6,
				}
				for _, now in times do
					local expected = RespawnTimer.isReady(deadline, now)
					if SpawnFlow.isReady(state, now) ~= expected then
						error(
							string.format(
								"%s: now=%s deadline=%s 에서 판정이 다르다",
								name,
								tostring(now),
								tostring(deadline)
							),
							0
						)
					end
				end
			end
		end)

		t.test("SpawnAt 은 RespawnTimer.deadline 과 같은 값(시작 시각 + 대기 시간)", function()
			local living = alive("Military", 0)
			-- 사망: RespawnCooldown
			t.expect(SpawnFlow.onDeath(CFG, living, living.Gen, 123.5).SpawnAt)
				.toBe(RespawnTimer.deadline(123.5, CFG.RespawnCooldown))
			-- 전환: SwitchDelay
			t.expect(changed(CFG, living, "Civilian", 123.5).SpawnAt)
				.toBe(RespawnTimer.deadline(123.5, CFG.SwitchDelay))
			-- 최초 선택: FirstSpawnDelay
			t.expect(joining("Civilian", 123.5).SpawnAt).toBe(RespawnTimer.deadline(123.5, CFG.FirstSpawnDelay))
			-- 생성 실패: SpawnRetryDelay
			local running = spawning("Military", 0)
			t.expect(SpawnFlow.failSpawn(CFG, running, running.Gen, 123.5).SpawnAt)
				.toBe(RespawnTimer.deadline(123.5, CFG.SpawnRetryDelay))
		end)

		t.test("남은 시간이 0 이 되는 시각에 스폰이 시작된다(경계 포함)", function()
			local state = dead("Military", 100)
			t.expect(RespawnTimer.remaining(state.SpawnAt, state.SpawnAt)).toBe(0)
			t.expect(SpawnFlow.isReady(state, state.SpawnAt)).toBe(RespawnTimer.isReady(state.SpawnAt, state.SpawnAt))
			t.expect(SpawnFlow.isReady(state, state.SpawnAt)).toBe(true)
		end)
	end)

	----------------------------------------------------------------------
	-- 무작위 사건열: 어떤 순서로, 낡은 Gen 이 섞여 사건이 와도 상태 기계의 불변식이 깨지지 않는다.
	-- (서비스는 yield 때문에 사건이 뒤섞여 오는 것을 전제로 하므로, 손으로 짠 시나리오가 놓치는 조합을 본다.)
	----------------------------------------------------------------------
	t.describe("SpawnFlow 불변식(무작위 사건열)", function()
		local Rng = t.load("shared/Util/Rng")
		local FACTIONS = Factions.List
		local WAITING = { Joining = true, Switching = true, Dead = true }

		-- 상태가 항상 지켜야 하는 규칙. 어긴 곳을 메시지로 알려 준다.
		local function checkInvariants(state, label)
			local phase = state.Phase
			if not table.find(PHASES, phase) then
				error(label .. ": 알 수 없는 단계 " .. tostring(phase), 0)
			end
			if (state.Faction == nil) ~= (phase == "Unselected") then
				error(
					string.format(
						"%s: Faction(%s) 와 단계(%s)가 어긋난다",
						label,
						tostring(state.Faction),
						phase
					),
					0
				)
			end
			if state.Faction ~= nil and not table.find(FACTIONS, state.Faction) then
				error(label .. ": 알 수 없는 진영 " .. tostring(state.Faction), 0)
			end
			if not WAITING[phase] and state.SpawnAt ~= 0 then
				error(
					string.format(
						"%s: 대기 단계가 아닌데(%s) SpawnAt = %s",
						label,
						phase,
						tostring(state.SpawnAt)
					),
					0
				)
			end
			if state.Gen < 0 or math.floor(state.Gen) ~= state.Gen then
				error(label .. ": Gen 이 0 이상 정수가 아니다 " .. tostring(state.Gen), 0)
			end
			if SpawnFlow.isWaiting(state) ~= (WAITING[phase] == true) then
				error(label .. ": isWaiting 이 단계와 어긋난다", 0)
			end
		end

		local function freezeState(state)
			return table.freeze(table.clone(state))
		end

		t.test(
			"무작위 사건열에서도 불변식이 유지되고, 입력 상태는 절대 바뀌지 않는다",
			function()
				for seed = 1, 40 do
					local rng = Rng.new(seed)
					local state = SpawnFlow.new()
					local now = 1000
					local knownGens = { state.Gen } -- 지금까지 본 Gen(일부는 낡은 값으로 일부러 다시 쓴다)
					for step = 1, 300 do
						local label = string.format("시드 %d 단계 %d", seed, step)
						now += rng:range(0, 20)
						local before = freezeState(state)
						local gen = if rng:chance(0.6) then state.Gen else rng:pick(knownGens)
						local kind = rng:int(1, 6)
						local result
						if kind == 1 then
							local faction = if rng:chance(0.15) then nil else rng:pick(FACTIONS)
							result = SpawnFlow.onFactionChanged(CFG, before, faction, now)
						elseif kind == 2 then
							result = SpawnFlow.beginSpawn(before, now)
						elseif kind == 3 then
							result = SpawnFlow.completeSpawn(before, gen)
						elseif kind == 4 then
							result = SpawnFlow.failSpawn(CFG, before, gen, now)
						elseif kind == 5 then
							result = SpawnFlow.onDeath(CFG, before, gen, now)
						else
							-- 시간만 흐른다(준비 여부 판정은 상태를 바꾸지 않는다)
							SpawnFlow.isReady(before, now)
						end
						if result ~= nil then
							checkInvariants(result, label)
							-- Gen 은 줄어들지 않는다. completeSpawn(Alive 로 확정)과 변화 없는 진영 알림만 같은 Gen 이다.
							if result.Gen < before.Gen then
								error(label .. ": Gen 이 줄었다", 0)
							end
							-- 사건이 낡았거나 맞지 않으면 nil 이고(상태 불변), 받아들여졌을 때만 새 상태를 쓴다.
							if kind == 3 and (before.Phase ~= "Spawning" or before.Gen ~= gen) then
								error(label .. ": 낡은 completeSpawn 이 받아들여졌다", 0)
							end
							if kind == 4 and (before.Phase ~= "Spawning" or before.Gen ~= gen) then
								error(label .. ": 낡은 failSpawn 이 받아들여졌다", 0)
							end
							if kind == 5 and (before.Phase ~= "Alive" or before.Gen ~= gen) then
								error(label .. ": 낡은 onDeath 가 받아들여졌다", 0)
							end
							if kind == 2 and not SpawnFlow.isReady(before, now) then
								error(label .. ": 준비되지 않았는데 beginSpawn 이 성공했다", 0)
							end
							if kind == 2 and SpawnFlow.beginSpawn(result, now) ~= nil then
								error(label .. ": beginSpawn 이 같은 대기에서 두 번 성공했다", 0)
							end
							state = result
							table.insert(knownGens, state.Gen)
						elseif kind == 2 then
							-- beginSpawn 이 nil 이면 정말 준비되지 않았을 때뿐이다
							if SpawnFlow.isReady(before, now) then
								error(label .. ": 준비됐는데 beginSpawn 이 nil 이다", 0)
							end
						elseif kind == 3 and before.Phase == "Spawning" and before.Gen == gen then
							error(label .. ": 유효한 completeSpawn 이 거절됐다", 0)
						elseif kind == 5 and before.Phase == "Alive" and before.Gen == gen then
							error(label .. ": 유효한 onDeath 가 거절됐다", 0)
						end
					end
				end
			end
		)

		t.test(
			"사망·생성 실패로 정해진 스폰 가능 시각은 연속 전환을 포함한 어떤 사건열에서도 앞당겨지지 않는다(D-012)",
			function()
				-- 전환 대기가 쿨타임보다 짧은 설정(0, 6)부터 같거나 긴 설정(15, 30)까지 모두 돌린다. 위의 첫 시험은 CFG(SwitchDelay 6) 하나뿐이라
				-- 전환 대기가 다른 설정에서 하한이 버려지는 문제를 놓친다.
				local chainedSwitches = 0 -- Dead 에서 이어진 대기 중에 다시 전환한 횟수(시험이 그 상황을 실제로 지났는지 확인하는 용도)
				for _, switchDelay in { 0, 6, 15, 30 } do
					local cfg = override(CFG, { SwitchDelay = switchDelay })
					for seed = 1, 40 do
						local rng = Rng.new(5000 + seed)
						local state = changed(cfg, SpawnFlow.new(), rng:pick(FACTIONS), 0)
						local now = 0
						local notBefore = nil -- 사망·생성 실패로 정해졌고 아직 지나지 않은 스폰 가능 시각(없으면 nil)
						for step = 1, 300 do
							local label = string.format("SwitchDelay %d 시드 %d 단계 %d", switchDelay, seed, step)
							-- 짧은 간격이 많아야 대기 중에 연속 전환이 자주 일어난다
							now += if rng:chance(0.7) then rng:range(0, 3) else rng:range(0, 30)
							local before = state
							local roll = rng:int(1, 100)
							local kind, result
							if roll <= 45 then
								kind = "faction"
								local faction = if rng:chance(0.08) then nil else rng:pick(FACTIONS)
								result = SpawnFlow.onFactionChanged(cfg, before, faction, now)
							elseif roll <= 70 then
								kind = "begin"
								result = SpawnFlow.beginSpawn(before, now)
							elseif roll <= 82 then
								kind = "complete"
								result = SpawnFlow.completeSpawn(before, before.Gen)
							elseif roll <= 90 then
								kind = "fail"
								result = SpawnFlow.failSpawn(cfg, before, before.Gen, now)
							else
								kind = "death"
								result = SpawnFlow.onDeath(cfg, before, before.Gen, now)
							end
							if result ~= nil then
								-- 스폰은 사망·생성 실패로 정해진 시각 이후에만 시작된다(전환을 몇 번 거쳤든)
								if kind == "begin" and notBefore ~= nil and now < notBefore then
									error(
										string.format(
											"%s: 정해진 시각 %s 전(now = %s)에 스폰이 시작됐다",
											label,
											tostring(notBefore),
											tostring(now)
										),
										0
									)
								end
								-- 하한 갱신: 사망·생성 실패가 새 하한을 만들고, Dead 에서 이어진 Switching 은 그 하한을 이어받는다.
								-- 살아서(또는 Joining 에서) 전환한 Switching 과 그 밖의 단계에는 하한이 없다.
								if result.Phase == "Dead" then
									notBefore = result.SpawnAt
								elseif result.Phase == "Switching" then
									if before.Phase == "Dead" then
										notBefore = before.SpawnAt
									elseif before.Phase ~= "Switching" then
										notBefore = nil
									elseif notBefore ~= nil and result ~= before then
										chainedSwitches += 1
									end
								else
									notBefore = nil
								end
								-- 대기 중인 스폰 가능 시각이 하한 아래로 내려가면 안 된다
								if
									notBefore ~= nil
									and (result.Phase == "Dead" or result.Phase == "Switching")
									and result.SpawnAt < notBefore
								then
									error(
										string.format(
											"%s: 스폰 가능 시각이 %s 로 줄었다(하한 %s, %s → %s)",
											label,
											tostring(result.SpawnAt),
											tostring(notBefore),
											before.Phase,
											result.Phase
										),
										0
									)
								end
								state = result
							end
						end
					end
				end
				t.expect(chainedSwitches).toBeGreaterThan(0)
			end
		)

		t.test(
			"사망 페널티가 없다: 어떤 사건열에서도 사망·부활은 진영을 바꾸지 않는다",
			function()
				for seed = 1, 20 do
					local rng = Rng.new(1000 + seed)
					local faction = rng:pick(FACTIONS)
					local state = changed(CFG, SpawnFlow.new(), faction, 0)
					local now = 0
					for _ = 1, 100 do
						now += CFG.RespawnCooldown + 1
						state = SpawnFlow.beginSpawn(state, now) or state
						state = SpawnFlow.completeSpawn(state, state.Gen) or state
						state = SpawnFlow.onDeath(CFG, state, state.Gen, now) or state
						if state.Faction ~= faction then
							error(
								string.format(
									"시드 %d: 사망/부활이 진영을 바꿨다(%s → %s)",
									seed,
									faction,
									tostring(state.Faction)
								),
								0
							)
						end
					end
					t.expect(state.Faction).toBe(faction)
				end
			end
		)
	end)
end
