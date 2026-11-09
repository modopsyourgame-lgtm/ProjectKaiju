--!nonstrict
-- Logic/SaveScheduler 의 스펙. 계약: docs/stages/stage-2a.md §3.5, §9.2 (저장 합치기), D-030·D-038.
return function(t)
	local expect = t.expect
	local Scheduler = t.load("shared/Logic/SaveScheduler")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Rng = t.load("shared/Util/Rng")
	local cfg = t.load("shared/Config/Data")

	local T0 = 1000 -- 시험용 시작 시각(초)
	local EPS = 1e-6

	-- 이미 한 번 쓴 상태(LastWriteAt = start, 변경 없음)에서 시작하는 도우미
	local function written(start)
		local state = Scheduler.new(cfg, T0, 0)
		Scheduler.onWriteStarted(cfg, state, start)
		Scheduler.onWriteFinished(cfg, state, start, true)
		return state
	end

	t.describe("new", function()
		t.test(
			"첫 주기 저장 시각은 now + AutoSaveInterval × (0.5 + 0.5 × random) 로 흩뜨린다",
			function()
				expect(Scheduler.new(cfg, T0, 0).NextAutoSaveAt).toBeNear(T0 + cfg.AutoSaveInterval * 0.5, EPS)
				expect(Scheduler.new(cfg, T0, 0.5).NextAutoSaveAt).toBeNear(T0 + cfg.AutoSaveInterval * 0.75, EPS)
				expect(Scheduler.new(cfg, T0, 0.999999).NextAutoSaveAt).toBeLessThan(T0 + cfg.AutoSaveInterval)
			end
		)

		t.test(
			"처음에는 변경·우선 요청·쓰기 중·재시도 제한이 없고 첫 저장은 간격 제한이 없다",
			function()
				local state = Scheduler.new(cfg, T0, 0)
				expect(state.Dirty).toBe(false)
				expect(state.PriorityRequestedAt).toBeNil()
				expect(state.Writing).toBe(false)
				expect(state.RetryAfter).toBe(0)
				expect(state.LastWriteAt).toBe(-math.huge)
			end
		)
	end)

	t.describe("주기 저장(잠금 갱신 겸용)", function()
		t.test("변경이 없어도 AutoSaveInterval 마다 잠금을 갱신한다", function()
			local state = Scheduler.new(cfg, T0, 1) -- 첫 주기: T0 + AutoSaveInterval
			local due = T0 + cfg.AutoSaveInterval
			local before = Scheduler.decide(cfg, state, due - EPS)
			expect(before.Action).toBe("None")
			expect(before.WaitUntil).toBeNear(due, EPS)
			expect(Scheduler.decide(cfg, state, due)).toEqual({ Action = "Save", Reason = "Auto" })
			-- 쓰기를 시작하면 다음 주기는 쓰기 시작 시각 + AutoSaveInterval
			Scheduler.onWriteStarted(cfg, state, due + 2)
			Scheduler.onWriteFinished(cfg, state, due + 3, true)
			expect(state.NextAutoSaveAt).toBe(due + 2 + cfg.AutoSaveInterval)
			expect(Scheduler.decide(cfg, state, due + 2 + cfg.AutoSaveInterval - EPS).Action).toBe("None")
			expect(Scheduler.decide(cfg, state, due + 2 + cfg.AutoSaveInterval).Action).toBe("Save")
		end)

		t.test(
			"10분을 1초 틱으로 돌리면 주기마다 정확히 한 번 쓰고 우선 요청은 없다",
			function()
				local state = Scheduler.new(cfg, T0, 1)
				local starts = {}
				for second = 1, 600 do
					local now = T0 + second
					if Scheduler.decide(cfg, state, now).Action == "Save" then
						Scheduler.onWriteStarted(cfg, state, now)
						Scheduler.onWriteFinished(cfg, state, now, true)
						table.insert(starts, now)
					end
				end
				expect(#starts).toBe(math.floor(600 / cfg.AutoSaveInterval))
				for i = 2, #starts do
					expect(starts[i] - starts[i - 1]).toBe(cfg.AutoSaveInterval)
				end
			end
		)
	end)

	t.describe("우선 저장 합치기", function()
		t.test("우선 저장은 PriorityCoalesceDelay 동안 합쳐서 한 번만 쓴다", function()
			local state = written(T0 + 100)
			local base = T0 + 110 -- 마지막 쓰기(T0+100) 뒤, 아직 주기(T0+160) 전
			Scheduler.requestPriority(state, base)
			Scheduler.requestPriority(state, base + 1) -- 합쳐진다: 첫 요청 시각을 유지
			Scheduler.requestPriority(state, base + 1.4)
			expect(state.PriorityRequestedAt).toBe(base)
			local early = Scheduler.decide(cfg, state, base + cfg.PriorityCoalesceDelay - EPS)
			expect(early.Action).toBe("None")
			expect(early.WaitUntil).toBeNear(base + cfg.PriorityCoalesceDelay, EPS)
			expect(Scheduler.decide(cfg, state, base + cfg.PriorityCoalesceDelay)).toEqual({
				Action = "Save",
				Reason = "Priority",
			})
			Scheduler.onWriteStarted(cfg, state, base + cfg.PriorityCoalesceDelay)
			expect(state.PriorityRequestedAt).toBeNil()
			expect(state.Dirty).toBe(false)
			Scheduler.onWriteFinished(cfg, state, base + 2, true)
			expect(Scheduler.decide(cfg, state, base + 3).Action).toBe("None") -- 같은 요청들로 두 번 쓰지 않는다
		end)

		t.test("Dirty 가 아니면(변경이 없으면) 우선 저장은 필요 없다", function()
			local state = written(T0 + 100) -- 다음 주기는 T0 + 160
			state.PriorityRequestedAt = T0 + 101
			state.Dirty = false
			expect(Scheduler.decide(cfg, state, T0 + 120).Action).toBe("None")
			Scheduler.markDirty(state) -- 변경이 생기면 이미 대기 중이던 우선 요청이 살아난다
			expect(Scheduler.decide(cfg, state, T0 + 120).Reason).toBe("Priority")
			local plain = written(T0 + 100)
			Scheduler.markDirty(plain) -- 변경만으로는 우선 저장이 아니다(주기 저장을 기다린다)
			expect(Scheduler.decide(cfg, plain, T0 + 130).Action).toBe("None")
		end)

		t.test("주기 저장과 우선 저장이 함께 도래하면 Priority", function()
			local state = Scheduler.new(cfg, T0, 0)
			Scheduler.requestPriority(state, state.NextAutoSaveAt - cfg.PriorityCoalesceDelay)
			expect(Scheduler.decide(cfg, state, state.NextAutoSaveAt).Reason).toBe("Priority")
			local autoOnly = Scheduler.new(cfg, T0, 0)
			expect(Scheduler.decide(cfg, autoOnly, autoOnly.NextAutoSaveAt).Reason).toBe("Auto")
		end)

		t.test("첫 저장은 간격 제한이 없다(LastWriteAt = -무한대)", function()
			local state = Scheduler.new(cfg, T0, 1)
			Scheduler.requestPriority(state, T0)
			expect(Scheduler.decide(cfg, state, T0 + cfg.PriorityCoalesceDelay).Action).toBe("Save")
		end)
	end)

	t.describe("같은 키 쓰기 간격", function()
		t.test("어떤 저장도 MinWriteInterval 보다 자주 쓰지 않는다(우선·주기 모두)", function()
			local state = written(T0 + 100)
			Scheduler.requestPriority(state, T0 + 100.5) -- 합치기 창은 T0+102 에 끝나지만
			local limit = T0 + 100 + cfg.MinWriteInterval
			expect(Scheduler.decide(cfg, state, T0 + 103).Action).toBe("None")
			local waiting = Scheduler.decide(cfg, state, limit - EPS)
			expect(waiting.Action).toBe("None")
			expect(waiting.WaitUntil).toBeNear(limit, EPS)
			expect(Scheduler.decide(cfg, state, limit)).toEqual({ Action = "Save", Reason = "Priority" })
			-- 주기 저장도 같다: 주기가 도래했어도 마지막 쓰기 + MinWriteInterval 전에는 시작하지 않는다
			local auto = Scheduler.new(cfg, T0, 0)
			Scheduler.onWriteStarted(cfg, auto, auto.NextAutoSaveAt - 1)
			Scheduler.onWriteFinished(cfg, auto, auto.NextAutoSaveAt, true)
			auto.NextAutoSaveAt = auto.LastWriteAt + 1 -- 주기가 곧 도래하게 일부러 당긴다
			expect(Scheduler.decide(cfg, auto, auto.LastWriteAt + cfg.MinWriteInterval - EPS).Action).toBe("None")
			expect(Scheduler.decide(cfg, auto, auto.LastWriteAt + cfg.MinWriteInterval).Reason).toBe("Auto")
		end)
	end)

	t.describe("쓰는 중", function()
		t.test(
			"쓰는 중에는 새 저장을 시작하지 않고, 쓰는 동안의 요청은 끝난 뒤에 반영된다",
			function()
				local state = written(T0 + 100)
				Scheduler.requestPriority(state, T0 + 200)
				Scheduler.onWriteStarted(cfg, state, T0 + 200 + cfg.PriorityCoalesceDelay)
				expect(state.Writing).toBe(true)
				Scheduler.requestPriority(state, T0 + 202) -- 쓰는 동안 들어온 우선 요청·변경
				Scheduler.markDirty(state)
				local busy = Scheduler.decide(cfg, state, T0 + 300) -- 한참 지나도 시작하지 않는다
				expect(busy).toEqual({ Action = "None" })
				Scheduler.onWriteFinished(cfg, state, T0 + 203, true)
				expect(state.Writing).toBe(false)
				expect(state.Dirty).toBe(true) -- 성공해도 쓰는 동안의 변경은 남는다
				expect(state.PriorityRequestedAt).toBe(T0 + 202)
				local started = T0 + 200 + cfg.PriorityCoalesceDelay
				expect(Scheduler.decide(cfg, state, started + cfg.MinWriteInterval).Reason).toBe("Priority")
			end
		)

		t.test("decide 는 상태를 바꾸지 않는다", function()
			local state = written(T0 + 100)
			Scheduler.requestPriority(state, T0 + 200)
			local snapshot = TableUtil.deepCopy(state)
			for _, now in { T0 + 100, T0 + 201, T0 + 300, T0 + 10000 } do
				Scheduler.decide(cfg, state, now)
			end
			expect(state).toEqual(snapshot)
		end)
	end)

	t.describe("실패", function()
		t.test(
			"실패하면 Dirty 가 되돌아오고 LastWriteAt 은 그대로이며 RetryAfter 이후에 다시 시작한다",
			function()
				local state = written(T0 + 100)
				Scheduler.onWriteStarted(cfg, state, T0 + 200)
				expect(state.Dirty).toBe(false)
				Scheduler.onWriteFinished(cfg, state, T0 + 210, false)
				expect(state.Dirty).toBe(true)
				expect(state.Writing).toBe(false)
				expect(state.LastWriteAt).toBe(T0 + 200)
				expect(state.RetryAfter).toBe(T0 + 210 + cfg.RetryBaseDelay)
				local waiting = Scheduler.decide(cfg, state, T0 + 210 + cfg.RetryBaseDelay - EPS)
				expect(waiting.Action).toBe("None")
				expect(waiting.WaitUntil).toBeNear(T0 + 210 + cfg.RetryBaseDelay, EPS)
				-- 다음 주기(NextAutoSaveAt)를 기다리지 않고 RetryAfter 에 다시 시작한다
				expect(state.NextAutoSaveAt).toBeGreaterThan(T0 + 250)
				expect(Scheduler.decide(cfg, state, T0 + 210 + cfg.RetryBaseDelay).Action).toBe("Save")
			end
		)

		t.test(
			"실패 직후 RetryAfter 전에는 쓰는 동안 들어온 우선 요청도 시작하지 않는다",
			function()
				local state = written(T0 + 100)
				Scheduler.onWriteStarted(cfg, state, T0 + 200)
				Scheduler.requestPriority(state, T0 + 203) -- 합치기 창은 T0+204.5 에 끝난다
				Scheduler.onWriteFinished(cfg, state, T0 + 210, false) -- 쓰기가 길어져 실패: 간격 제한(T0+206)보다 RetryAfter(T0+211)가 늦다
				expect(Scheduler.decide(cfg, state, T0 + 210.5).Action).toBe("None")
				expect(Scheduler.decide(cfg, state, T0 + 210 + cfg.RetryBaseDelay).Reason).toBe("Priority")
			end
		)

		t.test("재시도 시작도 MinWriteInterval 을 지키고, 성공하면 RetryAfter 가 풀린다", function()
			local state = written(T0 + 100)
			Scheduler.onWriteStarted(cfg, state, T0 + 200)
			Scheduler.onWriteFinished(cfg, state, T0 + 200.1, false)
			local waiting = Scheduler.decide(cfg, state, T0 + 201)
			expect(waiting.WaitUntil).toBeNear(T0 + 200 + cfg.MinWriteInterval, EPS)
			Scheduler.onWriteStarted(cfg, state, T0 + 200 + cfg.MinWriteInterval)
			Scheduler.onWriteFinished(cfg, state, T0 + 207, true)
			expect(state.RetryAfter).toBe(0)
			expect(state.Dirty).toBe(false)
			expect(Scheduler.decide(cfg, state, T0 + 208).Action).toBe("None") -- 더 이상 재시도하지 않는다
		end)
	end)

	t.describe("무작위 시뮬레이션", function()
		t.test(
			"600초 동안 요청·변경·실패가 섞여도 쓰기 시작은 MinWriteInterval 이상 떨어지고 우선 요청은 제때 처리된다",
			function()
				for seed = 1, 5 do
					local rng = Rng.new(seed)
					local state = Scheduler.new(cfg, T0, rng:float())
					local tick = 0.25
					local starts, finishAt, pendingSince = {}, nil, {}
					local lastStart = nil
					for step = 1, 600 / tick do
						local now = T0 + step * tick
						if finishAt ~= nil and now >= finishAt then
							Scheduler.onWriteFinished(cfg, state, now, rng:chance(0.8))
							finishAt = nil
						end
						if rng:chance(0.03) then
							Scheduler.requestPriority(state, now)
							table.insert(pendingSince, now)
						elseif rng:chance(0.05) then
							Scheduler.markDirty(state)
						end
						if Scheduler.decide(cfg, state, now).Action == "Save" then
							if lastStart ~= nil then
								expect(now - lastStart).toBeGreaterThanOrEqual(cfg.MinWriteInterval)
							end
							lastStart = now
							table.insert(starts, now)
							Scheduler.onWriteStarted(cfg, state, now)
							finishAt = now + rng:range(0, 2)
							pendingSince = {} -- 이 쓰기가 지금까지의 요청을 모두 담는다
						end
						-- 처리되지 않은 우선 요청이 합치기 창 + 간격 + 쓰기 시간 + 실패 재시도를 넘겨 쌓이지 않는다
						for _, since in pendingSince do
							expect(now - since).toBeLessThan(
								cfg.PriorityCoalesceDelay + 2 * cfg.MinWriteInterval + 2 * cfg.RetryBaseDelay + 2 + tick
							)
						end
					end
					expect(#starts).toBeGreaterThan(5)
				end
			end
		)
	end)
end
