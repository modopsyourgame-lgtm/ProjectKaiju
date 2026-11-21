--!nonstrict
-- D-400 공중 표적 고정 순수 규칙(Logic/AirLock) 시험 + 변이 시험. 사용자 요청(2026-11-21 3단계): "조준 원뿔 안에 적 항공기 또는 항공형 괴수가 Config 시간 동안 머물면 고정된다. 거리·원뿔 각·고정 시간은 Config."
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local AirLock = t.load("shared/Logic/AirLock")
	local Config = t.load("shared/Config/AirLock")

	-- 설정 사본: 시험이 값을 바꿔도 다른 시험에 영향이 없게
	local function config(overrides)
		local copy = table.clone(Config)
		for key, value in overrides or {} do
			copy[key] = value
		end
		return copy
	end

	local ORIGIN = { x = 0, y = 100, z = 0 }
	local FORWARD = { x = 0, y = 0, z = -1 }

	-- 기수 방향(-Z)에서 yawDegrees 만큼 옆(+X 쪽)으로 벗어난 distance 앞의 점
	local function ahead(distance, yawDegrees, climbDegrees)
		local yaw, climb = math.rad(yawDegrees or 0), math.rad(climbDegrees or 0)
		return {
			x = ORIGIN.x + math.sin(yaw) * math.cos(climb) * distance,
			y = ORIGIN.y + math.sin(climb) * distance,
			z = ORIGIN.z - math.cos(yaw) * math.cos(climb) * distance,
		}
	end

	local function candidate(id, distance, yaw, climb)
		return { Id = id, Position = ahead(distance, yaw, climb) }
	end

	local function input(now, candidates, selected, origin, forward)
		return {
			Now = now,
			Selected = if selected == nil then true else selected,
			Origin = origin or ORIGIN,
			Forward = forward or FORWARD,
			Candidates = candidates,
		}
	end

	t.describe("geometry·eligible: 기수와 이루는 각·거리", function()
		t.test("정면 0도·옆 90도·뒤 180도와 거리", function()
			local angle, distance = AirLock.geometry(ORIGIN, FORWARD, ahead(500, 0))
			expect(angle).toBeNear(0, 1e-6)
			expect(distance).toBeNear(500, 1e-6)
			expect((AirLock.geometry(ORIGIN, FORWARD, ahead(300, 90)))).toBeNear(90, 1e-6)
			expect((AirLock.geometry(ORIGIN, FORWARD, { x = 0, y = 100, z = 400 }))).toBeNear(180, 1e-6)
			expect((AirLock.geometry(ORIGIN, FORWARD, ahead(300, 5, 5)))).toBeNear(
				math.deg(math.acos(math.cos(math.rad(5)) * math.cos(math.rad(5)))),
				1e-6
			)
		end)

		t.test("비정상 입력(NaN·무한대·같은 점·길이 0 방향)은 nil", function()
			expect((AirLock.geometry(ORIGIN, FORWARD, ORIGIN))).toBeNil()
			expect((AirLock.geometry(ORIGIN, { x = 0, y = 0, z = 0 }, ahead(100, 0)))).toBeNil()
			expect((AirLock.geometry(ORIGIN, FORWARD, { x = 0 / 0, y = 0, z = 0 }))).toBeNil()
			expect((AirLock.geometry(ORIGIN, FORWARD, { x = math.huge, y = 0, z = 0 }))).toBeNil()
			expect((AirLock.geometry(nil, FORWARD, ahead(100, 0)))).toBeNil()
		end)

		t.test(
			"원뿔·거리 경계는 포함: 정확히 ConeHalfAngle·Range 는 후보, 조금만 넘으면 아니다",
			function()
				-- 정확한 경계(부동소수 오차 없이 나눠 떨어지는 기하): 기수에서 90도 옆으로 거리 100
				local exact = config({ ConeHalfAngle = 90, Range = 100 })
				expect(
					AirLock.eligible(
						exact,
						ORIGIN,
						FORWARD,
						{ Id = "a", Position = { x = 100, y = 100, z = 0 } },
						false
					)
				).toBe(true)
				expect(
					AirLock.eligible(
						exact,
						ORIGIN,
						FORWARD,
						{ Id = "a", Position = { x = 100.01, y = 100, z = 0 } },
						false
					)
				).toBe(false)
				local cfg = config()
				expect(
					AirLock.eligible(
						cfg,
						ORIGIN,
						FORWARD,
						candidate("a", cfg.Range - 0.001, cfg.ConeHalfAngle - 0.001),
						false
					)
				).toBe(true)
				expect(AirLock.eligible(cfg, ORIGIN, FORWARD, candidate("a", cfg.Range + 1, 0), false)).toBe(false)
				expect(AirLock.eligible(cfg, ORIGIN, FORWARD, candidate("a", 500, cfg.ConeHalfAngle + 0.5), false)).toBe(
					false
				)
				expect(AirLock.eligible(cfg, ORIGIN, FORWARD, candidate("a", 500, cfg.ConeHalfAngle - 0.5), false)).toBe(
					true
				)
			end
		)

		t.test("keep 한계는 더 넓다: 고정 후보 밖이어도 유지 한계 안이면 true", function()
			local cfg = config()
			local wide = candidate("a", cfg.Range + 100, cfg.ConeHalfAngle + 3)
			expect(AirLock.eligible(cfg, ORIGIN, FORWARD, wide, false)).toBe(false)
			expect(AirLock.eligible(cfg, ORIGIN, FORWARD, wide, true)).toBe(true)
			expect(AirLock.eligible(cfg, ORIGIN, FORWARD, candidate("a", cfg.KeepRange + 1, 0), true)).toBe(false)
			expect(AirLock.eligible(cfg, ORIGIN, FORWARD, candidate("a", 500, cfg.KeepConeHalfAngle + 0.5), true)).toBe(
				false
			)
		end)
	end)

	t.describe("step: 원뿔 안에 LockSeconds 동안 머물면 고정", function()
		t.test(
			"처음 보이면 Acquiring(진행 0), LockSeconds 직전까지 Acquiring, 정확히 LockSeconds 에 Locked(진행 1)",
			function()
				local cfg = config()
				local state = AirLock.newState()
				local result
				state, result = AirLock.step(cfg, state, input(10, { candidate("enemy", 800, 2) }))
				expect(result.Phase).toBe("Acquiring")
				expect(result.TargetId).toBe("enemy")
				expect(result.Progress).toBe(0)
				expect(result.Changed).toBe(true)
				state, result =
					AirLock.step(cfg, state, input(10 + cfg.LockSeconds - 0.01, { candidate("enemy", 800, 2) }))
				expect(result.Phase).toBe("Acquiring")
				expect(result.Progress).toBeGreaterThan(0.9)
				expect(result.Changed).toBe(false)
				state, result = AirLock.step(cfg, state, input(10 + cfg.LockSeconds, { candidate("enemy", 800, 2) }))
				expect(result.Phase).toBe("Locked")
				expect(result.Progress).toBe(1)
				expect(result.Changed).toBe(true)
				expect(state.Locked).toBe(true)
				state, result = AirLock.step(cfg, state, input(20, { candidate("enemy", 800, 2) }))
				expect(result.Phase).toBe("Locked")
				expect(result.Changed).toBe(false)
			end
		)

		t.test("원뿔·거리 밖의 후보는 잡지 않는다", function()
			local cfg = config()
			local _, result = AirLock.step(
				cfg,
				AirLock.newState(),
				input(1, { candidate("far", cfg.Range + 50, 0), candidate("wide", 500, cfg.ConeHalfAngle + 4) })
			)
			expect(result.Phase).toBe("None")
			expect(result.TargetId).toBeNil()
		end)

		t.test(
			"후보가 여럿이면 기수에 가장 가까운 각, 같으면 가까운 것, 그래도 같으면 Id 사전순",
			function()
				local cfg = config()
				local _, byAngle =
					AirLock.step(cfg, AirLock.newState(), input(1, { candidate("b", 700, 5), candidate("a", 900, 3) }))
				expect(byAngle.TargetId).toBe("a")
				local _, byDistance = AirLock.step(
					cfg,
					AirLock.newState(),
					input(1, { candidate("far", 1200, 4), candidate("near", 600, 4) })
				)
				expect(byDistance.TargetId).toBe("near")
				local _, byId = AirLock.step(
					cfg,
					AirLock.newState(),
					input(1, { candidate("zeta", 800, 4), candidate("alpha", 800, 4) })
				)
				expect(byId.TargetId).toBe("alpha")
			end
		)

		t.test(
			"이미 잡은 표적이 있으면 더 좋은 후보가 나타나도 바꾸지 않는다(깜박임 방지)",
			function()
				local cfg = config()
				local state = AirLock.newState()
				state = AirLock.step(cfg, state, input(1, { candidate("first", 900, 6) }))
				local result
				state, result =
					AirLock.step(cfg, state, input(1.5, { candidate("first", 900, 6), candidate("better", 500, 1) }))
				expect(result.TargetId).toBe("first")
				expect(result.Changed).toBe(false)
			end
		)

		t.test("고정 도중 표적이 바뀌면 처음부터: 새 표적의 진행은 0", function()
			local cfg = config()
			local state = AirLock.newState()
			state = AirLock.step(cfg, state, input(1, { candidate("a", 900, 4) }))
			local result
			state, result = AirLock.step(cfg, state, input(1.5, { candidate("b", 900, 4) })) -- a 가 사라졌다
			expect(result.Lost).toBe(true)
			expect(result.TargetId).toBe("b")
			expect(result.Phase).toBe("Acquiring")
			expect(result.Progress).toBe(0)
		end)
	end)

	t.describe("step: 놓치는 조건(유예·넓은 유지 한계·사라짐)", function()
		local function locked(cfg)
			local state = AirLock.newState()
			state = AirLock.step(cfg, state, input(0, { candidate("enemy", 800, 2) }))
			state = AirLock.step(cfg, state, input(cfg.LockSeconds, { candidate("enemy", 800, 2) }))
			expect(state.Locked).toBe(true)
			return state, cfg.LockSeconds
		end

		t.test("고정된 표적이 고정 원뿔을 벗어나도 유지 원뿔 안이면 놓지 않는다", function()
			local cfg = config()
			local state, now = locked(cfg)
			local result
			state, result =
				AirLock.step(cfg, state, input(now + 0.1, { candidate("enemy", 800, cfg.ConeHalfAngle + 3) }))
			expect(result.Phase).toBe("Locked")
			expect(result.Lost).toBe(false)
		end)

		t.test("유지 한계도 벗어나면 LossGraceSeconds 동안은 유지하고 넘으면 놓는다", function()
			local cfg = config()
			local state, now = locked(cfg)
			local out = candidate("enemy", 800, cfg.KeepConeHalfAngle + 5)
			local result
			state, result = AirLock.step(cfg, state, input(now + 0.1, { out }))
			expect(result.Phase).toBe("Locked") -- 유예 시작
			state, result = AirLock.step(cfg, state, input(now + 0.1 + cfg.LossGraceSeconds, { out }))
			expect(result.Phase).toBe("Locked") -- 경계 포함: 유예 안
			state, result = AirLock.step(cfg, state, input(now + 0.1 + cfg.LossGraceSeconds + 0.01, { out }))
			expect(result.Lost).toBe(true)
			expect(result.Phase).toBe("None")
			expect(result.Changed).toBe(true)
		end)

		t.test("유예 안에 돌아오면 이어 간다(타이머 처음부터가 아니다)", function()
			local cfg = config()
			local state, now = locked(cfg)
			local out = candidate("enemy", 800, cfg.KeepConeHalfAngle + 5)
			local result
			state = AirLock.step(cfg, state, input(now + 0.1, { out }))
			state, result = AirLock.step(cfg, state, input(now + 0.2, { candidate("enemy", 800, 1) }))
			expect(result.Phase).toBe("Locked")
			expect(state.LostAt).toBeNil()
			-- 유예가 새로 시작된다(이전 이탈 시각이 남지 않는다)
			state, result = AirLock.step(cfg, state, input(now + 5, { out }))
			expect(result.Phase).toBe("Locked")
		end)

		t.test(
			"표적이 후보 목록에서 사라지면(죽음·내림·진영 변경) 유예 없이 바로 놓는다",
			function()
				local cfg = config()
				local state, now = locked(cfg)
				local result
				state, result = AirLock.step(cfg, state, input(now + 0.05, {}))
				expect(result.Phase).toBe("None")
				expect(result.Lost).toBe(true)
				expect(result.TargetId).toBeNil()
			end
		)

		t.test(
			"고정 중(Acquiring)에는 넓은 유지 원뿔이 적용되지 않는다: 고정 원뿔을 벗어나 유예가 지나면 놓는다",
			function()
				local cfg = config()
				local state = AirLock.step(cfg, AirLock.newState(), input(0, { candidate("enemy", 800, 2) }))
				local out = candidate("enemy", 800, cfg.ConeHalfAngle + 3) -- 유지 한계 안이지만 고정 후보 밖
				local result
				state = AirLock.step(cfg, state, input(0.1, { out }))
				state, result = AirLock.step(cfg, state, input(0.1 + cfg.LossGraceSeconds + 0.01, { out }))
				expect(result.Lost).toBe(true)
				expect(result.Phase).toBe("None")
			end
		)

		t.test("공중 표적 유도탄을 고르지 않으면(Selected = false) 모두 놓는다", function()
			local cfg = config()
			local state, now = locked(cfg)
			local result
			state, result = AirLock.step(cfg, state, input(now + 0.1, { candidate("enemy", 800, 2) }, false))
			expect(result.Phase).toBe("None")
			expect(result.Lost).toBe(true)
			expect(state.TargetId).toBeNil()
		end)

		t.test("설정이 꺼져 있거나 시각·방향이 비정상이면 놓는다", function()
			local cfg = config()
			local state, now = locked(cfg)
			expect(
				select(2, AirLock.step(config({ Enabled = false }), state, input(now, { candidate("enemy", 800, 2) }))).Phase
			).toBe("None")
			expect(select(2, AirLock.step(cfg, state, input(0 / 0, { candidate("enemy", 800, 2) }))).Phase).toBe("None")
			expect(
				select(
					2,
					AirLock.step(
						cfg,
						state,
						input(now, { candidate("enemy", 800, 2) }, true, ORIGIN, { x = 0, y = 0, z = 0 })
					)
				).Phase
			).toBe("None")
		end)

		t.test("고정 시간 0 이면 처음 보이는 순간 고정된다", function()
			local cfg = config({ LockSeconds = 0 })
			local _, result = AirLock.step(cfg, AirLock.newState(), input(5, { candidate("enemy", 800, 2) }))
			expect(result.Phase).toBe("Locked")
		end)
	end)

	t.describe("설정: 거리·원뿔 각·고정 시간이 Config 에 있다", function()
		t.test("필수 수치가 양수이고 유지 한계가 고정 한계 이상이다", function()
			for _, key in
				{
					"Range",
					"ConeHalfAngle",
					"LockSeconds",
					"LossGraceSeconds",
					"KeepConeHalfAngle",
					"KeepRange",
					"ScanInterval",
					"SelectExpireSeconds",
				}
			do
				expect({ key, type(Config[key]) == "number" and Config[key] > 0 }).toEqual({ key, true })
			end
			expect(Config.KeepRange >= Config.Range).toBe(true)
			expect(Config.KeepConeHalfAngle >= Config.ConeHalfAngle).toBe(true)
			expect(Config.ConeHalfAngle < 90).toBe(true)
			expect(Config.Ui.SendInterval < Config.SelectExpireSeconds).toBe(true)
			expect(Config.Ui.ExpireSeconds > Config.StateResendSeconds).toBe(true)
		end)

		t.test(
			"HUD 칸(폭·높이·여유·간격·선호 위치)과 색이 있다 — HudLayout 이 읽는다",
			function()
				local numbers = {
					"DisplayOrder",
					"Width",
					"Height",
					"ScanStep",
					"TextSize",
					"MinTextSize",
					"MarkerSize",
					"MarkerThickness",
				}
				for _, key in numbers do
					expect({ key, type(Config.Ui[key]) == "number" and Config.Ui[key] > 0 }).toEqual({ key, true })
				end
				expect(type(Config.Ui.Margin)).toBe("number")
				expect(#Config.Ui.Anchor).toBe(2)
				local colors = {
					"TextColor",
					"LockedTextColor",
					"StrokeColor",
					"BackgroundColor",
					"AcquiringColor",
					"LockedColor",
				}
				for _, key in colors do
					expect({ key, #Config.Ui[key] }).toEqual({ key, 3 })
				end
			end
		)
	end)

	t.describe("hud: 클라이언트 안내 글자·표시 판단", function()
		local function hudInput(overrides)
			local base =
				{ Selected = true, Phase = "Locked", Since = 10, LockSeconds = 1.5, ReceivedAt = 10, Now = 10.2 }
			for key, value in overrides do
				base[key] = if value == "<nil>" then nil else value
			end
			return base
		end

		t.test("고르지 않았거나 설정이 꺼졌거나 시각이 이상하면 안 보인다", function()
			expect(AirLock.hud(Config, hudInput({ Selected = false })).Visible).toBe(false)
			expect(AirLock.hud(config({ Enabled = false }), hudInput({})).Visible).toBe(false)
			expect(AirLock.hud(Config, hudInput({ Now = 0 / 0 })).Visible).toBe(false)
			expect(AirLock.hud(nil, hudInput({})).Visible).toBe(false)
		end)

		t.test("고르고 서버 상태가 없으면 '탐색'(표시 없음)", function()
			local hud = AirLock.hud(Config, hudInput({ Phase = "<nil>", ReceivedAt = "<nil>" }))
			expect(hud).toEqual({ Visible = true, Kind = "Searching", Percent = 0, Marker = false })
			expect(AirLock.hud(Config, hudInput({ Phase = "None" })).Kind).toBe("Searching")
			expect(AirLock.hud(Config, hudInput({ Phase = "Nope" })).Kind).toBe("Searching")
		end)

		t.test("고정 중: 진행률 = (Now - Since) / LockSeconds, 표시 있음", function()
			local hud =
				AirLock.hud(Config, hudInput({ Phase = "Acquiring", Since = 10, ReceivedAt = 10.6, Now = 10.75 }))
			expect(hud.Kind).toBe("Acquiring")
			expect(hud.Percent).toBe(50) -- 0.75 / 1.5
			expect(hud.Marker).toBe(true)
			local start = AirLock.hud(Config, hudInput({ Phase = "Acquiring", Since = 10, ReceivedAt = 10, Now = 10 }))
			expect(start.Percent).toBe(0)
		end)

		t.test("진행률은 99 를 넘지 않고 음수가 되지 않는다(100 은 고정됨 뒤에만)", function()
			local late = AirLock.hud(Config, hudInput({ Phase = "Acquiring", Since = 1, ReceivedAt = 10, Now = 10.1 }))
			expect(late.Percent).toBe(99)
			local early =
				AirLock.hud(Config, hudInput({ Phase = "Acquiring", Since = 20, ReceivedAt = 10, Now = 10.1 }))
			expect(early.Percent).toBe(0)
			local zeroSeconds = AirLock.hud(Config, hudInput({ Phase = "Acquiring", LockSeconds = 0 }))
			expect(zeroSeconds.Percent).toBe(0)
			local missing = AirLock.hud(Config, hudInput({ Phase = "Acquiring", Since = "<nil>" }))
			expect(missing.Percent).toBe(0)
		end)

		t.test("고정됨: 100%·표시 있음", function()
			expect(AirLock.hud(Config, hudInput({})).Kind).toBe("Locked")
			expect(AirLock.hud(Config, hudInput({})).Percent).toBe(100)
			expect(AirLock.hud(Config, hudInput({})).Marker).toBe(true)
		end)

		t.test("서버 알림이 ExpireSeconds 넘게 오래됐으면 '탐색'(경계는 아직 유효)", function()
			local fresh = AirLock.hud(Config, hudInput({ ReceivedAt = 10, Now = 10 + Config.Ui.ExpireSeconds }))
			expect(fresh.Kind).toBe("Locked")
			local stale = AirLock.hud(Config, hudInput({ ReceivedAt = 10, Now = 10 + Config.Ui.ExpireSeconds + 0.01 }))
			expect(stale.Kind).toBe("Searching")
			expect(stale.Marker).toBe(false)
			expect(AirLock.hud(Config, hudInput({ ReceivedAt = "<nil>" })).Kind).toBe("Searching")
		end)

		t.test("입력을 바꾸지 않는다", function()
			local given = hudInput({})
			local before = table.clone(given)
			AirLock.hud(Config, given)
			expect(given).toEqual(before)
		end)
	end)

	----------------------------------------------------------------------
	-- 변이 시험
	----------------------------------------------------------------------
	local PATH = "src/shared/Logic/AirLock.luau"

	local function battery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			local cfg = config()
			local exact = config({ ConeHalfAngle = 90, Range = 100 })
			check(
				"경계 포함(원뿔·거리)",
				module.eligible(exact, ORIGIN, FORWARD, { Id = "a", Position = { x = 100, y = 100, z = 0 } }, false)
			)
			check(
				"경계 밖 거절(원뿔·거리)",
				not module.eligible(
					exact,
					ORIGIN,
					FORWARD,
					{ Id = "a", Position = { x = 100.01, y = 100, z = 0 } },
					false
				)
			)
			check(
				"원뿔 밖 거절",
				not module.eligible(cfg, ORIGIN, FORWARD, candidate("a", 500, cfg.ConeHalfAngle + 0.5), false)
			)
			check(
				"범위 안 거리",
				module.eligible(cfg, ORIGIN, FORWARD, candidate("a", cfg.Range - 0.001, 0), false)
			)
			check(
				"거리 밖 거절",
				not module.eligible(cfg, ORIGIN, FORWARD, candidate("a", cfg.Range + 1, 0), false)
			)
			check(
				"keep 원뿔이 더 넓다",
				module.eligible(cfg, ORIGIN, FORWARD, candidate("a", 500, cfg.ConeHalfAngle + 3), true)
			)
			local state = module.newState()
			local result
			state, result = module.step(cfg, state, input(10, { candidate("e", 800, 2) }))
			check("처음엔 고정 중", result.Phase == "Acquiring" and result.Progress == 0)
			state, result = module.step(cfg, state, input(10 + cfg.LockSeconds - 0.01, { candidate("e", 800, 2) }))
			check("시간 전에는 아직", result.Phase == "Acquiring")
			state, result = module.step(cfg, state, input(10 + cfg.LockSeconds, { candidate("e", 800, 2) }))
			check("시간이 되면 고정", result.Phase == "Locked" and result.Progress == 1)
			local wide = candidate("e", 800, cfg.ConeHalfAngle + 3)
			local s2 = module.step(cfg, state, input(20, { wide }))
			local _, r2 = module.step(cfg, s2, input(20 + cfg.LossGraceSeconds + 1, { wide }))
			check(
				"고정된 표적은 넓은 원뿔 안에서 유예 없이 유지",
				r2.Phase == "Locked" and not r2.Lost
			)
			local out = candidate("e", 800, cfg.KeepConeHalfAngle + 5)
			local s3, r3 = module.step(cfg, state, input(30, { out }))
			check("유예 시작", r3.Phase == "Locked")
			local _, r4 = module.step(cfg, s3, input(30 + cfg.LossGraceSeconds + 0.01, { out }))
			check("유예 지나면 놓는다", r4.Phase == "None" and r4.Lost)
			local _, r5 = module.step(cfg, state, input(31, {}))
			check("사라지면 바로 놓는다", r5.Phase == "None" and r5.Lost)
			local _, r6 = module.step(cfg, state, input(32, { candidate("e", 800, 2) }, false))
			check("고르지 않으면 놓는다", r6.Phase == "None")
			local _, byAngle =
				module.step(cfg, module.newState(), input(1, { candidate("b", 700, 5), candidate("a", 900, 3) }))
			check("각도가 작은 후보", byAngle.TargetId == "a")
			local _, byDist =
				module.step(cfg, module.newState(), input(1, { candidate("far", 1200, 4), candidate("near", 600, 4) }))
			check("같은 각이면 가까운 후보", byDist.TargetId == "near")
			local s7 = module.step(cfg, module.newState(), input(1, { candidate("first", 900, 6) }))
			local _, r7 = module.step(cfg, s7, input(1.5, { candidate("first", 900, 6), candidate("better", 500, 1) }))
			check("잡은 표적 유지", r7.TargetId == "first")
			check("s2 사용", s2 ~= nil)
			local function hudOf(overrides)
				local base =
					{ Selected = true, Phase = "Locked", Since = 10, LockSeconds = 1.5, ReceivedAt = 10, Now = 10.2 }
				for key, value in overrides do
					base[key] = value
				end
				return module.hud(cfg, base)
			end
			check("hud 고르지 않으면 숨김", hudOf({ Selected = false }).Visible == false)
			check("hud 상태 없으면 탐색", module.hud(cfg, { Selected = true, Now = 5 }).Kind == "Searching")
			check("hud 고정됨 표시", hudOf({}).Kind == "Locked" and hudOf({}).Marker == true)
			check(
				"hud 고정 중 진행률",
				hudOf({ Phase = "Acquiring", Since = 10, ReceivedAt = 10.6, Now = 10.75 }).Percent == 50
			)
			check(
				"hud 진행률 99 상한",
				hudOf({ Phase = "Acquiring", Since = 1, ReceivedAt = 10, Now = 10.1 }).Percent == 99
			)
			check(
				"hud 오래된 알림은 탐색",
				hudOf({ ReceivedAt = 10, Now = 10 + cfg.Ui.ExpireSeconds + 0.5 }).Kind == "Searching"
			)
			check(
				"hud 고정 중 표시",
				hudOf({ Phase = "Acquiring", Since = 10, ReceivedAt = 10.1, Now = 10.2 }).Marker == true
			)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 80))
		end
		return failures
	end

	t.describe("변이 시험(Logic/AirLock)", function()
		t.test("원본은 모든 점검을 통과한다", function()
			expect(battery(AirLock)).toEqual({})
		end)

		for _, case in
			{
				{
					"원뿔 경계를 미만으로(경계 제외)",
					"return distance <= range + EPSILON and angle <= cone + EPSILON",
					"return distance <= range + EPSILON and angle < cone",
				},
				{
					"거리 경계를 미만으로(경계 제외)",
					"return distance <= range + EPSILON and angle <= cone + EPSILON",
					"return distance < range and angle <= cone + EPSILON",
				},
				{
					"원뿔 검사 삭제",
					"return distance <= range + EPSILON and angle <= cone + EPSILON",
					"return distance <= range + EPSILON",
				},
				{
					"거리 검사 삭제",
					"return distance <= range + EPSILON and angle <= cone + EPSILON",
					"return angle <= cone + EPSILON",
				},
				{
					"keep 한계가 고정 한계와 같다",
					'numberOf(cfg, if keep then "KeepConeHalfAngle" else "ConeHalfAngle")',
					'numberOf(cfg, "ConeHalfAngle")',
				},
				{
					"고정 시간 비교를 초과로(경계 제외)",
					'if now - nextState.Since >= numberOf(cfg, "LockSeconds") then',
					'if now - nextState.Since > numberOf(cfg, "LockSeconds") then',
				},
				{
					"유예 삭제(벗어나면 바로 놓는다)",
					"if now - (nextState.LostAt :: number) > grace then",
					"if true then",
				},
				{
					"사라져도 유지",
					"nextState = AirLock.newState() -- 후보에서 사라졌다(죽음·내림·진영 변경): 바로 놓는다\n\t\t\tlost = true",
					"nextState.LostAt = now",
				},
				{ "선택 안 해도 고정", "or input.Selected ~= true then", "then" },
				{
					"각도 순서 뒤집기",
					"local better = angle < bestAngle - EPSILON",
					"local better = angle > bestAngle + EPSILON",
				},
				{ "고정된 표적도 고정 원뿔로만 유지", "local keep = state.Locked", "local keep = false" },
				{
					"hud: 고르지 않아도 보임",
					'if input.Selected ~= true or type(cfg) ~= "table" or cfg.Enabled ~= true or not isFinite(input.Now) then',
					'if type(cfg) ~= "table" or cfg.Enabled ~= true or not isFinite(input.Now) then',
				},
				{
					"hud: 오래된 알림 검사 삭제",
					"or input.Now - (receivedAt :: number) > expire",
					"or false",
				},
				{
					"hud: 진행률 99 상한 삭제",
					"Percent = math.min(99, math.floor(fraction * 100)),",
					"Percent = math.floor(fraction * 100),",
				},
				{
					"hud: 고정됨에 표시 없음",
					"return { Visible = true, Kind = AirLock.HudKind.Locked, Percent = 100, Marker = true }",
					"return { Visible = true, Kind = AirLock.HudKind.Locked, Percent = 100, Marker = false }",
				},
				{
					"hud: 진행률 계산이 LockSeconds 를 무시",
					"fraction = math.clamp((input.Now - (since :: number)) / (seconds :: number), 0, 1)",
					"fraction = math.clamp(input.Now - (since :: number), 0, 1)",
				},
			}
		do
			t.test("변이를 잡는다: " .. case[1], function()
				local module = Mutate.load(PATH, case[2], case[3])
				expect(#battery(module)).toBeGreaterThan(0)
			end)
		end
	end)
end
