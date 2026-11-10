--!nonstrict
-- 5b단계 detect-flight-logic: Logic/Detection(범위·배율 클램프·유지 시간·대상 해석·변경 감지·전송 간격·수신자). 계약: docs/stages/stage-5b.md §3.1·§9.2.
-- 설정은 시험이 직접 만든 표를 쓴다(Config 를 조정해도 규칙 시험이 깨지지 않게). 마지막 묶음만 실제 Config.Detection 을 쓴다.
return function(t)
	local expect = t.expect
	local Detection = t.load("shared/Logic/Detection")
	local Config = t.load("shared/Config/Detection")
	local Names = t.load("shared/Names")
	local TableUtil = t.load("shared/Util/TableUtil")

	local CFG = {
		SendInterval = 0.25,
		ResendInterval = 2,
		Linger = 3,
		ScaleMin = 0.1,
		ScaleMax = 1,
	}

	local function pos(x, y, z)
		return { x = x, y = y or 0, z = z or 0 }
	end
	local function source(x, range, y, z)
		return { Position = pos(x, y, z), Range = range }
	end
	local function subject(key, x, scale, y, z)
		return { Key = key, Position = pos(x, y, z), Scale = scale }
	end
	-- 한 번 갱신해서 다음 상태만 돌려준다
	local function step(state, now, sources, subjects, cfg)
		local nextState, result = Detection.step(cfg or CFG, state, now, sources, subjects)
		return nextState, result
	end

	t.describe(
		"대상 배율 scale(사양: 반사판 개조 차량은 감지 거리 배율이 적용된다)",
		function()
			t.test("숫자가 아니거나 유한하지 않으면 1(배율 없음)", function()
				for _, raw in { "x", true, {}, 0 / 0, math.huge, -math.huge } do
					expect(Detection.scale(CFG, raw)).toBe(1)
				end
				expect(Detection.scale(CFG, nil)).toBe(1)
			end)

			t.test(
				"[ScaleMin, ScaleMax] 로 자른다: 1 보다 큰 배율은 받지 않고 너무 작으면 하한",
				function()
					expect(Detection.scale(CFG, 0.5)).toBe(0.5)
					expect(Detection.scale(CFG, 1)).toBe(1)
					expect(Detection.scale(CFG, 5)).toBe(CFG.ScaleMax)
					expect(Detection.scale(CFG, 0.01)).toBe(CFG.ScaleMin)
					expect(Detection.scale(CFG, 0)).toBe(CFG.ScaleMin)
					expect(Detection.scale(CFG, -3)).toBe(CFG.ScaleMin)
				end
			)

			t.test(
				"설정 오류(ScaleMin/ScaleMax 가 숫자가 아니거나 ScaleMin > ScaleMax)는 error",
				function()
					expect(function()
						Detection.scale({ ScaleMin = 0.1 }, 0.5)
					end).toThrow("ScaleMin")
					expect(function()
						Detection.scale({ ScaleMin = 0 / 0, ScaleMax = 1 }, 0.5)
					end).toThrow("ScaleMin")
					expect(function()
						Detection.scale({ ScaleMin = 0.9, ScaleMax = 0.5 }, 0.5)
					end).toThrow("ScaleMin")
				end
			)
		end
	)

	t.describe("범위 안 판정 inRange(사양: 감지 범위 안에 인간이 들어오면)", function()
		t.test(
			"3차원 거리 <= Range 이면 걸린다(경계 포함, 3-4-5 직각삼각형으로 정확히 50)",
			function()
				local origin = source(0, 50)
				expect(Detection.inRange(CFG, origin, subject("a", 30, nil, 40))).toBe(true)
				expect(Detection.inRange(CFG, origin, subject("a", 30, nil, 40.001))).toBe(false)
				expect(Detection.inRange(CFG, origin, subject("a", 50))).toBe(true)
				expect(Detection.inRange(CFG, origin, subject("a", 50.001))).toBe(false)
			end
		)

		t.test(
			"높이(y)도 거리에 들어간다(공중의 대상은 수평으로 가까워도 멀 수 있다)",
			function()
				local origin = source(0, 50)
				expect(Detection.inRange(CFG, origin, subject("a", 0, nil, 50, 0))).toBe(true)
				expect(Detection.inRange(CFG, origin, subject("a", 0, nil, 51, 0))).toBe(false)
				expect(Detection.inRange(CFG, origin, subject("a", 30, nil, 40, 0))).toBe(true)
				expect(Detection.inRange(CFG, origin, subject("a", 30, nil, 41, 0))).toBe(false)
			end
		)

		t.test("배율 < 1 이면 가까워야 걸린다(경계 포함), 잘못된 배율은 1", function()
			local origin = source(0, 100)
			expect(Detection.inRange(CFG, origin, subject("a", 50, 0.5))).toBe(true)
			expect(Detection.inRange(CFG, origin, subject("a", 50.01, 0.5))).toBe(false)
			expect(Detection.inRange(CFG, origin, subject("a", 100, "x"))).toBe(true)
			expect(Detection.inRange(CFG, origin, subject("a", 100, 0 / 0))).toBe(true)
			-- 1 보다 큰 배율은 1 로 잘려서 감지 거리가 늘지 않는다
			expect(Detection.inRange(CFG, origin, subject("a", 100.01, 9))).toBe(false)
			-- 0 에 가까운 배율도 하한(ScaleMin)으로 잘린다 = 완전히 안 보이게 되지는 않는다
			expect(Detection.inRange(CFG, origin, subject("a", 100 * CFG.ScaleMin, 0.0001))).toBe(true)
		end)

		t.test("괴수의 Range 가 유한한 양수가 아니면 감지하지 않는다(오류 아님)", function()
			for _, range in { 0, -5, 0 / 0, math.huge, -math.huge, "100", true } do
				expect(Detection.inRange(CFG, source(0, range), subject("a", 0))).toBe(false)
			end
			expect(Detection.inRange(CFG, { Position = pos(0), Range = nil }, subject("a", 0))).toBe(false)
		end)

		t.test("위치 값이 유한하지 않으면 false", function()
			local origin = source(0, 100)
			expect(Detection.inRange(CFG, origin, subject("a", 0 / 0))).toBe(false)
			expect(Detection.inRange(CFG, origin, subject("a", 1, nil, math.huge))).toBe(false)
			expect(Detection.inRange(CFG, source(0 / 0, 100), subject("a", 0))).toBe(false)
			expect(Detection.inRange(CFG, source(0, 100, -math.huge), subject("a", 0))).toBe(false)
		end)
	end)

	t.describe("감지 갱신 step: 범위·같은 대상·여러 괴수", function()
		t.test("처음 상태는 비어 있고 Version 0, 보낸 적 없음", function()
			local state = Detection.newState()
			expect(state.Active).toEqual({})
			expect(state.LastSeen).toEqual({})
			expect(state.Version).toBe(0)
			expect(state.SentVersion).toBe(0)
			expect(state.SentAt).toBeNil()
		end)

		t.test(
			"범위 안에 든 인간은 감지 집합에 들어오고(Added·Changed·Version 1), 범위 밖은 안 든다",
			function()
				local state, result = step(
					Detection.newState(),
					10,
					{ source(0, 100) },
					{ subject("near", 60), subject("far", 101) }
				)
				expect(result.Active).toEqual({ "near" })
				expect(result.Added).toEqual({ "near" })
				expect(result.Removed).toEqual({})
				expect(result.Changed).toBe(true)
				expect(state.Version).toBe(1)
				expect(state.Active).toEqual({ "near" })
				expect(state.LastSeen.near).toBe(10)
				expect(state.LastSeen.far).toBeNil()
			end
		)

		t.test("Active·Added·Removed 는 사전순이다", function()
			local _, result = step(
				Detection.newState(),
				1,
				{ source(0, 100) },
				{ subject("c", 1), subject("a", 2), subject("b", 3) }
			)
			expect(result.Active).toEqual({ "a", "b", "c" })
			expect(result.Added).toEqual({ "a", "b", "c" })
		end)

		t.test(
			"차량 전체(같은 Key 의 여러 탑승자)는 한 대상이다: 한 명만 범위 안이어도 차량 하나가 감지된다",
			function()
				local subjects = { subject("V1", 500), subject("V1", 90), subject("V1", 700) }
				local state, result = step(Detection.newState(), 5, { source(0, 100) }, subjects)
				expect(result.Active).toEqual({ "V1" })
				expect(#state.Active).toBe(1)
				expect(state.LastSeen.V1).toBe(5)
			end
		)

		t.test(
			"여러 괴수가 공유한다: 어느 괴수든 범위 안이면 대상이다(괴수 하나가 멀어도)",
			function()
				local sources = { source(0, 100), source(1000, 100) }
				local _, result = step(Detection.newState(), 1, sources, { subject("p", 1030), subject("q", 500) })
				expect(result.Active).toEqual({ "p" })
			end
		)

		t.test("범위가 다른 괴수마다 자기 Range 로 잰다", function()
			local sources = { source(0, 10), source(1000, 200) }
			local _, result = step(Detection.newState(), 1, sources, { subject("a", 50), subject("b", 1150) })
			expect(result.Active).toEqual({ "b" })
		end)

		t.test("배율이 거리에 적용된다(반사판 차량은 같은 거리에서 안 걸린다)", function()
			local sources = { source(0, 100) }
			local _, plain = step(Detection.newState(), 1, sources, { subject("V1", 80) })
			local _, mirrored = step(Detection.newState(), 1, sources, { subject("V1", 80, 0.5) })
			local _, huge = step(Detection.newState(), 1, sources, { subject("V1", 150, 50) })
			expect(plain.Active).toEqual({ "V1" })
			expect(mirrored.Active).toEqual({})
			expect(huge.Active).toEqual({})
		end)

		t.test("괴수의 Range 가 무효인 값이면 그 괴수는 감지하지 않는다", function()
			local _, result = step(
				Detection.newState(),
				1,
				{ source(0, 0 / 0), source(0, nil), source(0, "99") },
				{ subject("a", 1) }
			)
			expect(result.Active).toEqual({})
		end)

		t.test("입력(state·sources·subjects)은 바뀌지 않는다", function()
			local state = Detection.newState()
			local sources = { source(0, 100) }
			local subjects = { subject("a", 1) }
			local first = step(state, 1, sources, subjects)
			expect(state).toEqual(Detection.newState())
			local snapshot = TableUtil.deepCopy(first)
			step(first, 2, sources, {})
			expect(first).toEqual(snapshot)
		end)
	end)

	t.describe(
		"유지 시간(사양: 어떤 괴수의 감지 범위에도 없게 되면 유지 시간 3초 뒤 사라진다)",
		function()
			local function seenThenLost()
				local state = step(Detection.newState(), 10, { source(0, 100) }, { subject("a", 50) })
				-- 10.5 초에 범위 밖으로(마지막으로 범위 안에 있던 시각 = 10)
				return state
			end

			t.test(
				"마지막으로 범위 안에 있던 시각 + Linger 가 되는 순간(>=) 사라지고 그 전에는 남는다",
				function()
					local state = seenThenLost()
					local outside = { subject("a", 500) }
					local keep, keepResult = step(state, 12.999, { source(0, 100) }, outside)
					expect(keep.Active).toEqual({ "a" })
					expect(keepResult.Changed).toBe(false)
					expect(keep.Version).toBe(1)
					local gone, goneResult = step(keep, 13, { source(0, 100) }, outside)
					expect(gone.Active).toEqual({})
					expect(goneResult.Removed).toEqual({ "a" })
					expect(goneResult.Changed).toBe(true)
					expect(gone.Version).toBe(2)
					expect(gone.LastSeen.a).toBeNil()
				end
			)

			t.test("유지 중에 다시 범위 안으로 들어오면 유지 시간이 새로 시작한다", function()
				local state = seenThenLost()
				state = step(state, 12.5, { source(0, 100) }, { subject("a", 500) })
				-- 처음 LastSeen(10)에서 정확히 Linger 가 지난 시각이지만 범위 안이므로 사라지지 않고 LastSeen = 13
				state = step(state, 13, { source(0, 100) }, { subject("a", 50) })
				expect(state.Active).toEqual({ "a" })
				state = step(state, 15.999, { source(0, 100) }, { subject("a", 500) })
				expect(state.Active).toEqual({ "a" })
				state = step(state, 16, { source(0, 100) }, { subject("a", 500) })
				expect(state.Active).toEqual({})
			end)

			t.test(
				"대상이 사라지면(죽음·퇴장·차량 파괴) 유지 시간 없이 즉시 빠진다",
				function()
					local state = seenThenLost()
					local gone, result = step(state, 10.1, { source(0, 100) }, {})
					expect(gone.Active).toEqual({})
					expect(result.Removed).toEqual({ "a" })
					-- 같은 Key 가 다시 나타나도 범위 밖이면 이미 지워졌으므로 감지되지 않는다
					local back = step(gone, 10.2, { source(0, 100) }, { subject("a", 500) })
					expect(back.Active).toEqual({})
				end
			)

			t.test(
				"괴수가 한 마리도 없어도 갱신은 진행된다(남은 대상은 유지 시간 뒤 빠진다)",
				function()
					local state = seenThenLost()
					state = step(state, 11, {}, { subject("a", 50) })
					expect(state.Active).toEqual({ "a" })
					state = step(state, 13, {}, { subject("a", 50) })
					expect(state.Active).toEqual({})
				end
			)

			t.test("한 번도 범위 안에 든 적 없는 대상은 LastSeen 에도 Active 에도 없다", function()
				local state = step(Detection.newState(), 1, { source(0, 10) }, { subject("far", 999) })
				expect(state.LastSeen).toEqual({})
				expect(state.Active).toEqual({})
				expect(state.Version).toBe(0)
			end)

			t.test("시계가 거꾸로 가도(now < LastSeen) 경과 0 으로 본다", function()
				local state = seenThenLost()
				state = step(state, 5, { source(0, 100) }, { subject("a", 500) })
				expect(state.Active).toEqual({ "a" })
			end)

			t.test("Linger 0 이면 범위 안인 동안만 보이고 벗어나면 바로 사라진다", function()
				local cfg = { Linger = 0, ScaleMin = 0.1, ScaleMax = 1 }
				local state = step(Detection.newState(), 1, { source(0, 100) }, { subject("a", 50) }, cfg)
				expect(state.Active).toEqual({ "a" })
				state = step(state, 1.01, { source(0, 100) }, { subject("a", 500) }, cfg)
				expect(state.Active).toEqual({})
			end)

			t.test("Linger 가 유한한 0 이상 숫자가 아니면 error", function()
				for _, bad in { -1, 0 / 0, math.huge, "3" } do
					expect(function()
						Detection.step({ Linger = bad, ScaleMin = 0.1, ScaleMax = 1 }, Detection.newState(), 1, {}, {})
					end).toThrow("Linger")
				end
				expect(function()
					Detection.step({ ScaleMin = 0.1, ScaleMax = 1 }, Detection.newState(), 1, {}, {})
				end).toThrow("Linger")
			end)
		end
	)

	t.describe("전송 시점 dueToSend·markSent", function()
		local function stateWith(active, version, sentVersion, sentAt)
			return { LastSeen = {}, Active = active, Version = version, SentVersion = sentVersion, SentAt = sentAt }
		end

		t.test("처음(보낸 적 없고 대상 없음)에는 보내지 않는다", function()
			expect(Detection.dueToSend(CFG, Detection.newState(), 100)).toBe(false)
			-- 들어왔다 나가서(Version 2) 보낸 적 없이 비어 있어도 알릴 것이 없다
			expect(Detection.dueToSend(CFG, stateWith({}, 2, 0, nil), 100)).toBe(false)
		end)

		t.test("바뀌었고 아직 안 보냈으면 바로 보낸다", function()
			expect(Detection.dueToSend(CFG, stateWith({ "a" }, 1, 0, nil), 0)).toBe(true)
		end)

		t.test("바뀐 뒤에는 SendInterval 이상 띄운다(경계 포함)", function()
			local state = stateWith({ "a", "b" }, 2, 1, 10)
			expect(Detection.dueToSend(CFG, state, 10.24)).toBe(false)
			expect(Detection.dueToSend(CFG, state, 10.25)).toBe(true)
		end)

		t.test("바뀌어서 대상이 모두 사라졌어도(빈 목록) 알린다", function()
			local state = stateWith({}, 3, 2, 10)
			expect(Detection.dueToSend(CFG, state, 10.25)).toBe(true)
		end)

		t.test(
			"바뀐 것이 없으면 대상이 있을 때만 ResendInterval 마다 다시 보낸다(경계 포함)",
			function()
				local state = stateWith({ "a" }, 4, 4, 10)
				expect(Detection.dueToSend(CFG, state, 10.25)).toBe(false)
				expect(Detection.dueToSend(CFG, state, 11.99)).toBe(false)
				expect(Detection.dueToSend(CFG, state, 12)).toBe(true)
				expect(Detection.dueToSend(CFG, stateWith({}, 4, 4, 10), 999)).toBe(false)
			end
		)

		t.test("markSent 는 SentVersion·SentAt 을 기록한 새 상태를 돌려준다(입력 불변)", function()
			local state = stateWith({ "a" }, 3, 1, 5)
			local sent = Detection.markSent(state, 20)
			expect(sent.SentVersion).toBe(3)
			expect(sent.SentAt).toBe(20)
			expect(sent.Active).toEqual({ "a" })
			expect(state.SentVersion).toBe(1)
			expect(state.SentAt).toBe(5)
			expect(Detection.dueToSend(CFG, sent, 20.1)).toBe(false)
			expect(Detection.dueToSend(CFG, sent, 22)).toBe(true)
		end)

		t.test("step 은 보낸 기록(SentVersion·SentAt)을 그대로 이어 간다", function()
			local state = Detection.markSent(stateWith({}, 0, 0, nil), 7)
			local after = step(state, 8, { source(0, 100) }, { subject("a", 1) })
			expect(after.SentAt).toBe(7)
			expect(after.SentVersion).toBe(0)
			expect(after.Version).toBe(1)
		end)
	end)

	t.describe("대상 해석 firstTagged(차량에 타고 있으면 차량 전체)", function()
		local car, hull, seatModel = {}, {}, {}

		t.test("좌석에서 바깥으로 올라가며 Tag.Vehicle 이 붙은 첫 Model 의 Id", function()
			local chain = {
				{ Id = seatModel, Tagged = false },
				{ Id = car, Tagged = true },
				{ Id = hull, Tagged = true },
			}
			expect(Detection.firstTagged(chain)).toBe(car)
		end)

		t.test(
			"태그가 없으면 nil(걸어 다니는 인간 = 캐릭터가 대상), chain 이 nil·빈 목록도 nil",
			function()
				expect(Detection.firstTagged({ { Id = seatModel, Tagged = false } })).toBeNil()
				expect(Detection.firstTagged({})).toBeNil()
				expect(Detection.firstTagged(nil)).toBeNil()
			end
		)

		t.test("Tagged 는 true 일 때만 태그로 본다", function()
			expect(Detection.firstTagged({ { Id = car, Tagged = "yes" } })).toBeNil()
		end)

		t.test("Names.Tag.Vehicle 이름이 예약되어 있다(6단계가 부여)", function()
			expect(Names.Tag.Vehicle).toBe("Vehicle")
		end)
	end)

	t.describe("전송 수신자 recipients(사양: 인간 화면에는 보이지 않는다)", function()
		local p1, p2, p3, p4 = {}, {}, {}, {}

		t.test("괴수 진영인 Id 만 입력 순서대로", function()
			local entries = {
				{ Id = p1, Faction = "Monster" },
				{ Id = p2, Faction = "Military" },
				{ Id = p3, Faction = "Monster" },
				{ Id = p4, Faction = "Civilian" },
			}
			local result = Detection.recipients(entries, "Monster")
			expect(#result).toBe(2)
			expect(result[1]).toBe(p1)
			expect(result[2]).toBe(p3)
		end)

		t.test("인간 진영·진영 없음(nil)은 절대 넣지 않는다", function()
			local entries = {
				{ Id = p1, Faction = "Military" },
				{ Id = p2, Faction = "Civilian" },
				{ Id = p3, Faction = nil },
			}
			expect(Detection.recipients(entries, "Monster")).toEqual({})
			expect(Detection.recipients({}, "Monster")).toEqual({})
		end)
	end)

	t.describe("실제 Config.Detection 과의 정합", function()
		t.test(
			"실제 값으로 step·scale 이 오류 없이 돌고, 사양 값(Linger 임시 3초·벽 너머)을 따른다",
			function()
				expect(Detection.scale(Config, 0.5)).toBe(0.5)
				expect(Detection.scale(Config, 10)).toBe(Config.ScaleMax)
				local state = step(Detection.newState(), 0, { source(0, 100) }, { subject("a", 50) }, Config)
				expect(state.Active).toEqual({ "a" })
				local lost = step(state, Config.Linger - 0.001, { source(0, 100) }, { subject("a", 999) }, Config)
				expect(lost.Active).toEqual({ "a" })
				lost = step(lost, Config.Linger, { source(0, 100) }, { subject("a", 999) }, Config)
				expect(lost.Active).toEqual({})
				expect(Config.Linger).toBe(3)
			end
		)

		t.test("실제 전송 간격으로 변경 후 바로·재전송 주기가 동작한다", function()
			local state = step(Detection.newState(), 0, { source(0, 100) }, { subject("a", 50) }, Config)
			expect(Detection.dueToSend(Config, state, 0)).toBe(true)
			state = Detection.markSent(state, 0)
			expect(Detection.dueToSend(Config, state, Config.ResendInterval - 0.001)).toBe(false)
			expect(Detection.dueToSend(Config, state, Config.ResendInterval)).toBe(true)
		end)
	end)
end
