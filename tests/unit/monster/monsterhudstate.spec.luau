--!nonstrict
-- 5a단계 monster-logic: Logic/MonsterHudState(전투 HUD 숨김·쿨다운·경고·공격 버튼 배치·공격 이펙트 계획). 계약: docs/stages/stage-5a.md §3.5·§9.2.
return function(t)
	local expect = t.expect
	local Hud = t.load("shared/Logic/MonsterHudState")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local MonsterSelectState = t.load("shared/Logic/MonsterSelectState")
	local Factions = t.load("shared/Data/Factions")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local HudCfg = t.load("shared/Config/Hud")
	local Monster = t.load("shared/Config/Monster")

	local MONSTER, ALIVE = "Monster", "Alive"

	t.describe("4단계 전투 HUD 숨김(괴수는 무기가 없다)", function()
		t.test("괴수 진영이면 숨기고, 다른 진영·진영 없음이면 숨기지 않는다", function()
			expect(Hud.shouldHideCombatHud("Monster", MONSTER)).toBe(true)
			expect(Hud.shouldHideCombatHud("Military", MONSTER)).toBe(false)
			expect(Hud.shouldHideCombatHud("Civilian", MONSTER)).toBe(false)
			expect(Hud.shouldHideCombatHud(nil, MONSTER)).toBe(false)
		end)
	end)

	t.describe("쿨다운 가능 여부 attackReady", function()
		t.test("공격한 적 없으면 true, 쿨다운 경계(>=)부터 true", function()
			expect(Hud.attackReady(10, nil, 1.2)).toBe(true)
			expect(Hud.attackReady(11.49, 10, 1.5)).toBe(false)
			expect(Hud.attackReady(11.5, 10, 1.5)).toBe(true)
		end)

		t.test(
			"쿨다운이 유한한 양수가 아니면 true(표시 오류로 공격이 막히지 않는다)",
			function()
				for _, bad in { 0, -1, 0 / 0, math.huge } do
					expect(Hud.attackReady(10, 10, bad)).toBe(true)
				end
			end
		)
	end)

	t.describe("HUD 상태 compute", function()
		local function input(extra)
			local result = {
				Faction = MONSTER,
				MonsterFaction = MONSTER,
				Phase = ALIVE,
				AlivePhase = ALIVE,
				HasMonsterBody = true,
				Now = 100,
				LastAttackAt = nil,
				Cooldown = 1.2,
				OffWater = false,
				IsTouch = false,
				Strings = Strings,
			}
			for key, value in extra or {} do
				result[key] = if value == "<nil>" then nil else value
			end
			return result
		end

		t.test(
			"보이는 조건: 괴수 진영 + 살아 있음 + 괴수 몸이 있다(하나라도 빠지면 숨김)",
			function()
				expect(Hud.compute(input()).Visible).toBe(true)
				expect(Hud.compute(input({ Faction = "Military" })).Visible).toBe(false)
				expect(Hud.compute(input({ Faction = "<nil>" })).Visible).toBe(false)
				expect(Hud.compute(input({ Phase = "Dead" })).Visible).toBe(false)
				expect(Hud.compute(input({ Phase = "<nil>" })).Visible).toBe(false)
				expect(Hud.compute(input({ HasMonsterBody = false })).Visible).toBe(false)
			end
		)

		t.test("숨겨져 있으면 공격·쿨다운·버튼·경고 모두 꺼진다", function()
			local vm = Hud.compute(input({ Phase = "Dead", IsTouch = true, OffWater = true, LastAttackAt = 99.9 }))
			expect(vm.AttackEnabled).toBe(false)
			expect(vm.CooldownVisible).toBe(false)
			expect(vm.TouchButtonVisible).toBe(false)
			expect(vm.WarningVisible).toBe(false)
		end)

		t.test(
			"쿨다운 막대: 방금 공격 = 1, 절반 = 0.5, 끝 = 0(준비), 공격 불가 ↔ 가능",
			function()
				local just = Hud.compute(input({ LastAttackAt = 100 }))
				expect(just.CooldownFraction).toBeNear(1, 1e-9)
				expect(just.CooldownVisible).toBe(true)
				expect(just.AttackEnabled).toBe(false)
				local half = Hud.compute(input({ LastAttackAt = 99.4 }))
				expect(half.CooldownFraction).toBeNear(0.5, 1e-9)
				local ready = Hud.compute(input({ LastAttackAt = 98.8 }))
				expect(ready.CooldownFraction).toBe(0)
				expect(ready.CooldownVisible).toBe(false)
				expect(ready.AttackEnabled).toBe(true)
			end
		)

		t.test(
			"쿨다운 비율은 0~1 로 자른다(시계가 앞서도 1 을 넘지 않고, 오래 지나도 0)",
			function()
				expect(Hud.compute(input({ LastAttackAt = 105 })).CooldownFraction).toBe(1)
				expect(Hud.compute(input({ LastAttackAt = 1 })).CooldownFraction).toBe(0)
			end
		)

		t.test(
			"Cooldown 을 모르면(nil) 표시 없음·공격 가능, 공격한 적 없어도 표시 없음",
			function()
				local vm = Hud.compute(input({ Cooldown = "<nil>", LastAttackAt = 100 }))
				expect(vm.CooldownFraction).toBe(0)
				expect(vm.CooldownVisible).toBe(false)
				expect(vm.AttackEnabled).toBe(true)
				expect(Hud.compute(input()).CooldownFraction).toBe(0)
			end
		)

		t.test("모바일 공격 버튼은 터치일 때만, 물 밖 경고는 OffWater == true 일 때만", function()
			expect(Hud.compute(input({ IsTouch = true })).TouchButtonVisible).toBe(true)
			expect(Hud.compute(input()).TouchButtonVisible).toBe(false)
			expect(Hud.compute(input({ OffWater = true })).WarningVisible).toBe(true)
			expect(Hud.compute(input({ OffWater = false })).WarningVisible).toBe(false)
			expect(Hud.compute(input({ OffWater = "<nil>" })).WarningVisible).toBe(false)
		end)

		t.test("문구는 Strings.Monster 에서 온다", function()
			local vm = Hud.compute(input())
			expect(vm.ButtonText).toBe(Strings.Monster.AttackButton)
			expect(vm.WarningText).toBe(Strings.Monster.OffWaterWarning)
		end)
	end)

	t.describe("모바일 공격 버튼 배치", function()
		local SCREENS = {
			{ w = 360, h = 640 },
			{ w = 667, h = 375 },
			{ w = 844, h = 390 },
			{ w = 932, h = 430 },
			{ w = 1280, h = 720 },
			{ w = 1920, h = 1080 },
		}
		local H = Ui.MonsterHud
		local JUMP = Ui.Combat.JumpReserve

		local function inside(rect, screen)
			return rect.x >= 0
				and rect.y >= 0
				and rect.x + rect.w <= screen.w + 1e-9
				and rect.y + rect.h <= screen.h + 1e-9
		end

		t.test(
			"기본 자리 = 점프 영역 왼쪽(TouchGap), 아래 가장자리 TouchMargin, 크기 = AttackButtonSize",
			function()
				local screen = { w = 844, h = 390 }
				local rect = Hud.attackButtonRect(H, screen, JUMP, nil)
				expect(rect.w).toBe(H.AttackButtonSize[1])
				expect(rect.h).toBe(H.AttackButtonSize[2])
				expect(rect.x).toBeNear(screen.w - JUMP[1] - H.TouchGap - rect.w, 1e-9)
				expect(rect.y).toBeNear(screen.h - H.TouchMargin - rect.h, 1e-9)
				expect(rect.h).toBeGreaterThanOrEqual(HudCfg.MinButtonPx)
			end
		)

		t.test("여러 화면 크기에서 화면 안이고 점프 영역과 겹치지 않는다", function()
			for _, screen in SCREENS do
				local rect = Hud.attackButtonRect(H, screen, JUMP, nil)
				local jump = CombatUiState.reservedRects(Ui.Combat, screen).Jump
				expect(inside(rect, screen)).toBe(true)
				expect(CombatUiState.overlaps(rect, jump)).toBe(false)
			end
		end)

		t.test(
			"다른 HUD(진영 변경·카운트다운·포인트·상점·클랜·괴수 선택 버튼)를 avoid 로 주면 겹치지 않는다",
			function()
				for _, screen in SCREENS do
					local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
					local avoid = {
						others.ChangeButton,
						others.Countdown,
						others.Points,
						others.ShopButton,
						others.ClanButton,
						MonsterSelectState.openButtonRect(Ui, screen),
					}
					local rect = Hud.attackButtonRect(H, screen, JUMP, avoid)
					local jump = CombatUiState.reservedRects(Ui.Combat, screen).Jump
					expect(inside(rect, screen)).toBe(true)
					expect(CombatUiState.overlaps(rect, jump)).toBe(false)
					for _, blocker in avoid do
						expect(CombatUiState.overlaps(rect, blocker)).toBe(false)
					end
				end
			end
		)

		t.test(
			"기본 자리가 avoid 와 겹치면 점프 영역에 가까운 빈 자리로 옮긴다(옮긴 뒤 겹침 없음)",
			function()
				local screen = { w = 844, h = 390 }
				local default = Hud.attackButtonRect(H, screen, JUMP, nil)
				local blocker = { x = default.x - 10, y = default.y - 10, w = default.w + 20, h = default.h + 20 }
				local moved = Hud.attackButtonRect(H, screen, JUMP, { blocker })
				expect(CombatUiState.overlaps(moved, blocker)).toBe(false)
				expect(inside(moved, screen)).toBe(true)
				expect(
					CombatUiState.overlaps(
						moved,
						{ x = screen.w - JUMP[1], y = screen.h - JUMP[2], w = JUMP[1], h = JUMP[2] }
					)
				).toBe(false)
				-- 기본 자리와 겹치지 않는 avoid 이면 기본 자리 그대로
				local far = { x = 0, y = 0, w = 10, h = 10 }
				expect(Hud.attackButtonRect(H, screen, JUMP, { far })).toEqual(default)
			end
		)

		t.test(
			"피할 자리가 없으면 가장 덜 겹치는 자리(화면 안, 점프와는 겹치지 않음)",
			function()
				local screen = { w = 844, h = 390 }
				local everything = { { x = 0, y = 0, w = screen.w, h = screen.h } }
				local rect = Hud.attackButtonRect(H, screen, JUMP, everything)
				expect(inside(rect, screen)).toBe(true)
				expect(
					CombatUiState.overlaps(
						rect,
						{ x = screen.w - JUMP[1], y = screen.h - JUMP[2], w = JUMP[1], h = JUMP[2] }
					)
				).toBe(false)
			end
		)

		t.test("화면이 버튼보다 작아도 오류 없이 화면 안으로 민다", function()
			local rect = Hud.attackButtonRect(H, { w = 100, h = 90 }, JUMP, nil)
			expect(rect.x).toBeGreaterThanOrEqual(0)
			expect(rect.y).toBeGreaterThanOrEqual(0)
		end)

		t.test("설정이 틀리면 error", function()
			expect(function()
				Hud.attackButtonRect({}, { w = 800, h = 400 }, JUMP, nil)
			end).toThrow("AttackButtonSize")
		end)
	end)

	t.describe("물 밖 경고 알약 배치 warningRect", function()
		local SCREENS = {
			{ w = 360, h = 640 },
			{ w = 667, h = 375 },
			{ w = 844, h = 390 },
			{ w = 932, h = 430 },
			{ w = 1280, h = 720 },
			{ w = 1920, h = 1080 },
		}
		local H = Ui.MonsterHud

		local function topRects(screen)
			-- 12단계: 진영 변경 버튼은 왼쪽 아래 열, 카운트다운은 사망 중에만 보인다 → 살아 있는 괴수 화면의 위쪽 가운데에는 '괴수 선택' 열기 버튼만 있다
			return { MonsterSelectState.openButtonRect(Ui, screen) }
		end

		t.test(
			"avoid 가 없으면 중심 = 화면 높이 × WarningAnchorY, 가로 가운데, 크기 = WarningSize",
			function()
				local screen = { w = 1280, h = 720 }
				local rect = Hud.warningRect(H, screen, nil)
				expect(rect.w).toBe(H.WarningSize[1])
				expect(rect.h).toBe(H.WarningSize[2])
				expect(rect.x).toBeNear((screen.w - rect.w) / 2, 1e-9)
				expect(rect.y + rect.h / 2).toBeNear(screen.h * H.WarningAnchorY, 1e-9)
			end
		)

		t.test("좁은 화면에서는 너비를 화면에 맞춘다", function()
			local narrow = H.WarningSize[1] - 40
			local rect = Hud.warningRect(H, { w = narrow, h = 640 }, nil)
			expect(rect.w).toBe(narrow)
			expect(rect.x).toBe(0)
		end)

		t.test(
			"여러 화면 크기에서 괴수 선택 버튼(위쪽 가운데)과 겹치지 않고 화면 안이다(WarningGap 만큼 떨어진다)",
			function()
				for _, screen in SCREENS do
					local avoid = topRects(screen)
					local rect = Hud.warningRect(H, screen, avoid)
					expect(rect.x >= 0 and rect.y >= 0).toBe(true)
					expect(rect.x + rect.w <= screen.w + 1e-9 and rect.y + rect.h <= screen.h + 1e-9).toBe(true)
					for _, blocker in avoid do
						expect(CombatUiState.overlaps(rect, blocker)).toBe(false)
					end
					-- 밀렸다면 가장 아래 버튼과 WarningGap 간격
					local bottom = 0
					for _, blocker in avoid do
						bottom = math.max(bottom, blocker.y + blocker.h)
					end
					local unpushed = Hud.warningRect(H, screen, nil)
					if CombatUiState.overlaps(unpushed, avoid[1]) then
						expect(rect.y).toBeGreaterThanOrEqual(bottom + H.WarningGap - 1e-9)
					end
				end
			end
		)

		t.test("기본 자리가 avoid 와 겹치지 않으면 그대로(밀지 않는다)", function()
			local screen = { w = 1280, h = 720 }
			local default = Hud.warningRect(H, screen, nil)
			local far = { x = 0, y = 0, w = 50, h = 50 }
			expect(Hud.warningRect(H, screen, { far })).toEqual(default)
		end)

		t.test("밀린 자리가 다른 영역과 또 겹치면 한 번 더 민다(순서와 상관없음)", function()
			local screen = { w = 1280, h = 720 }
			local default = Hud.warningRect(H, screen, nil)
			local first = { x = 0, y = default.y - 5, w = screen.w, h = 30 }
			local second = { x = 0, y = first.y + first.h + 2, w = screen.w, h = 30 }
			for _, avoid in { { first, second }, { second, first } } do
				local rect = Hud.warningRect(H, screen, avoid)
				expect(CombatUiState.overlaps(rect, first)).toBe(false)
				expect(CombatUiState.overlaps(rect, second)).toBe(false)
			end
		end)

		t.test("아래로 더 못 밀면 화면 아래 끝(화면 밖으로 나가지 않는다)", function()
			local screen = { w = 800, h = 200 }
			local rect = Hud.warningRect(H, screen, { { x = 0, y = 0, w = 800, h = 190 } })
			expect(rect.y + rect.h).toBeNear(screen.h, 1e-9)
		end)

		t.test("설정이 틀리면 error", function()
			expect(function()
				Hud.warningRect({}, { w = 800, h = 400 }, nil)
			end).toThrow("WarningSize")
			expect(function()
				Hud.warningRect({ WarningSize = { 360, 44 }, WarningAnchorY = 0.2 }, { w = 800, h = 400 }, nil)
			end).toThrow("WarningGap")
		end)
	end)

	t.describe("공격 이펙트 계획 attackFx", function()
		local ORIGIN = { x = 5, y = 6, z = 7 }

		t.test("반경 = Melee.Range × 서식지 AttackRange, 위치 = 루트 위치(복사본)", function()
			local fx = Hud.attackFx(Monster, "Sea", ORIGIN, { x = 0, y = 0, z = -1 })
			expect(fx.Radius).toBeNear(Monster.Melee.Range * Monster.Habitat.Sea.AttackRange, 1e-9)
			expect(fx.Position).toEqual(ORIGIN)
			expect(fx.Position).never.toBe(ORIGIN)
			expect(Hud.attackFx(Monster, "Land", ORIGIN, { x = 0, y = 0, z = -1 }).Radius).toBeNear(
				Monster.Melee.Range,
				1e-9
			)
		end)

		t.test("모르는 서식지는 배율 1.0", function()
			expect(Hud.attackFx(Monster, "Nope", ORIGIN, { x = 0, y = 0, z = -1 }).Radius).toBeNear(
				Monster.Melee.Range,
				1e-9
			)
		end)

		t.test("Yaw = atan2(-dx, -dz) 도: 앞(-Z) = 0, +X = -90, +Z = 180(또는 -180), -X = 90", function()
			local function yaw(x, z)
				return Hud.attackFx(Monster, "Land", ORIGIN, { x = x, y = 0, z = z }).Yaw
			end
			expect(yaw(0, -1)).toBeNear(0, 1e-9)
			expect(yaw(1, 0)).toBeNear(-90, 1e-9)
			expect(yaw(-1, 0)).toBeNear(90, 1e-9)
			expect(math.abs(yaw(0, 1))).toBeNear(180, 1e-9)
		end)

		t.test("Yaw 로 돌린 앞(-Z) 이 공격 방향과 같다(CFrame.Angles(0, rad(Yaw), 0))", function()
			for degrees = 0, 330, 30 do
				local dx, dz = math.sin(math.rad(degrees)), -math.cos(math.rad(degrees))
				local yaw = math.rad(Hud.attackFx(Monster, "Land", ORIGIN, { x = dx, y = 0, z = dz }).Yaw)
				-- 오른손 좌표계에서 Y 축 회전으로 -Z 를 돌린 결과 = (-sin, 0, -cos)
				expect(-math.sin(yaw)).toBeNear(dx, 1e-9)
				expect(-math.cos(yaw)).toBeNear(dz, 1e-9)
			end
		end)

		t.test("방향이 0 벡터(또는 수평 성분 0, 유한하지 않음)면 Yaw 0", function()
			expect(Hud.attackFx(Monster, "Land", ORIGIN, { x = 0, y = 0, z = 0 }).Yaw).toBe(0)
			expect(Hud.attackFx(Monster, "Land", ORIGIN, { x = 0, y = 1, z = 0 }).Yaw).toBe(0)
			expect(Hud.attackFx(Monster, "Land", ORIGIN, { x = 0 / 0, y = 0, z = 1 }).Yaw).toBe(0)
		end)
	end)
end
