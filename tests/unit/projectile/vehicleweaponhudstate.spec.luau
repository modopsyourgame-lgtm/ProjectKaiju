--!nonstrict
-- 6b단계 projectile-logic: Logic/VehicleWeaponHudState(차량 무기 HUD 문구·탄약·재장전·조준선·버튼 활성·PC 안내와 화면 배치). 계약: docs/stages/stage-6b.md §3.3·§9.2.
-- 사양: "PC·모바일 모두 지원"(터치 버튼 100px 이상·점프/이동 스틱과 겹치지 않음)·"승객은 사격하지 않는다"(운전자에게만 보임). 문구·수치는 Config.Strings·Config.Ui·Config.VehicleWeapons 에서 읽는다.
return function(t)
	local expect = t.expect
	local State = t.load("shared/Logic/VehicleWeaponHudState")
	local WeaponRules = t.load("shared/Logic/WeaponRules")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local Factions = t.load("shared/Data/Factions")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Names = t.load("shared/Names")
	local TableUtil = t.load("shared/Util/TableUtil")

	local HUD_UI = Ui.VehicleWeaponHud
	local S = Strings.VehicleWeapon
	local TANK_ID = Names.VehicleWeapon.TankCannon
	local TANK = VehicleWeapons[TANK_ID]

	local function near(a, b, epsilon)
		return math.abs(a - b) <= (epsilon or 1e-9)
	end

	----------------------------------------------------------------------
	-- compute
	----------------------------------------------------------------------
	local function inputWith(overrides)
		local input = {
			Role = "Driver",
			WeaponId = TANK_ID,
			Mag = 4,
			Reserve = 30,
			ReloadEndsAt = nil,
			Now = 100,
			Bloom = 0,
			AimLimited = false,
			IsTouch = false,
			DriverOnly = true,
			WeaponCfg = TANK,
			Ui = HUD_UI,
			Strings = Strings,
		}
		for key, value in overrides or {} do
			input[key] = if value == "<nil>" then nil else value
		end
		return input
	end
	local function compute(overrides)
		return State.compute(inputWith(overrides))
	end

	t.describe("compute: 보임 = (운전자 또는 승객 허용 설정의 승객) ∧ 무기 있음", function()
		t.test("운전자 + 무기 있음이면 보이고 이름이 Strings 의 표시 이름이다", function()
			local vm = compute({})
			expect(vm.Visible).toBe(true)
			expect(vm.NameText).toBe(S.Names[TANK_ID])
		end)

		t.test("승객은 DriverOnly 이면 안 보이고, 승객 사격 허용 설정이면 보인다", function()
			expect(compute({ Role = "Passenger" }).Visible).toBe(false)
			expect(compute({ Role = "Passenger", DriverOnly = false }).Visible).toBe(true)
			expect(compute({ Role = "Driver", DriverOnly = false }).Visible).toBe(true)
		end)

		t.test(
			"좌석이 아니거나(Role 없음) 무기 없는 차량(WeaponId 없음)이면 안 보인다",
			function()
				expect(compute({ Role = "<nil>" }).Visible).toBe(false)
				expect(compute({ WeaponId = "<nil>" }).Visible).toBe(false)
				expect(compute({ Role = "Observer" }).Visible).toBe(false)
			end
		)

		t.test(
			'안 보일 때는 나머지가 전부 빈/꺼진 값이다(문자열 ""·숫자 0·불리언 false)',
			function()
				local blank = {
					Visible = false,
					NameText = "",
					AmmoText = "",
					AmmoLow = false,
					Reloading = false,
					ReloadFraction = 0,
					StatusText = "",
					CrosshairGap = 0,
					CrosshairLimited = false,
					LimitText = "",
					FireEnabled = false,
					ReloadEnabled = false,
					TouchVisible = false,
					HintVisible = false,
					HintText = "",
				}
				expect(compute({ Role = "<nil>", Mag = 0, AimLimited = true, IsTouch = true })).toEqual(blank)
				expect(compute({ Role = "Passenger", Bloom = 5 })).toEqual(blank)
				-- 안 보일 때는 무기 설정이 없어도 오류가 아니다
				expect(compute({ WeaponId = "<nil>", WeaponCfg = "<nil>" })).toEqual(blank)
			end
		)

		t.test("입력 표를 바꾸지 않는다", function()
			local input = inputWith({ ReloadEndsAt = 103 })
			local before = TableUtil.deepCopy(input)
			State.compute(input)
			expect(input).toEqual(before)
		end)
	end)

	t.describe('compute: 탄약 문구(AmmoText = "탄창 / 예비")', function()
		t.test("Strings.VehicleWeapon.Ammo 형식으로 현재 탄창과 예비 탄을 보여 준다", function()
			expect(compute({ Mag = 4, Reserve = 30 }).AmmoText).toBe(string.format(S.Ammo, 4, 30))
			expect(compute({ Mag = 0, Reserve = 0 }).AmmoText).toBe(string.format(S.Ammo, 0, 0))
		end)

		t.test(
			"반올림 정수로 보여 주고, nil·NaN·음수는 0, 표시 한도(999999)를 넘지 않는다",
			function()
				expect(compute({ Mag = 3.6, Reserve = 2.4 }).AmmoText).toBe(string.format(S.Ammo, 4, 2))
				expect(compute({ Mag = "<nil>", Reserve = "<nil>" }).AmmoText).toBe(string.format(S.Ammo, 0, 0))
				expect(compute({ Mag = 0 / 0, Reserve = -5 }).AmmoText).toBe(string.format(S.Ammo, 0, 0))
				expect(compute({ Mag = 5, Reserve = 1e9 }).AmmoText).toBe(string.format(S.Ammo, 5, 999999))
				expect(compute({ Mag = 5, Reserve = math.huge }).AmmoText).toBe(string.format(S.Ammo, 5, 999999))
			end
		)

		t.test("AmmoLow: 탄창 / 탄창 크기 <= LowAmmoFraction (경계 포함, 빈 탄창 포함)", function()
			local cfg = table.clone(TANK)
			cfg.MagazineSize = 100
			local atEdge = math.floor(100 * HUD_UI.LowAmmoFraction)
			expect(compute({ WeaponCfg = cfg, Mag = atEdge }).AmmoLow).toBe(true)
			expect(compute({ WeaponCfg = cfg, Mag = atEdge + 1 }).AmmoLow).toBe(false)
			expect(compute({ WeaponCfg = cfg, Mag = 0 }).AmmoLow).toBe(true)
			expect(compute({ WeaponCfg = cfg, Mag = 100 }).AmmoLow).toBe(false)
		end)
	end)

	t.describe("compute: 재장전·상태 문구·버튼 활성", function()
		t.test("Reloading 은 완료 시각이 지금보다 뒤일 때만(경계: 같으면 끝난 것)", function()
			expect(compute({ ReloadEndsAt = 100.001 }).Reloading).toBe(true)
			expect(compute({ ReloadEndsAt = 100 }).Reloading).toBe(false)
			expect(compute({ ReloadEndsAt = 99 }).Reloading).toBe(false)
			expect(compute({ ReloadEndsAt = "<nil>" }).Reloading).toBe(false)
			expect(compute({ ReloadEndsAt = 0 / 0 }).Reloading).toBe(false)
		end)

		t.test(
			"ReloadFraction = 1 - 남은 시간 / ReloadTime 을 0~1 로 자른 값, 재장전 중이 아니면 0",
			function()
				local time = TANK.ReloadTime
				expect(near(compute({ ReloadEndsAt = 100 + time * 0.75 }).ReloadFraction, 0.25)).toBe(true)
				expect(near(compute({ ReloadEndsAt = 100 + time * 0.25 }).ReloadFraction, 0.75)).toBe(true)
				expect(compute({ ReloadEndsAt = 100 + time }).ReloadFraction).toBe(0)
				expect(compute({ ReloadEndsAt = 100 + time * 5 }).ReloadFraction).toBe(0) -- 서버 시각 편차로 남은 시간이 더 길어도 0
				expect(compute({ ReloadEndsAt = 99 }).ReloadFraction).toBe(0)
				local instant = table.clone(TANK)
				instant.ReloadTime = 0
				expect(compute({ WeaponCfg = instant, ReloadEndsAt = 101 }).ReloadFraction).toBe(1)
			end
		)

		t.test(
			'StatusText: 재장전 중 → "재장전 중", 탄창·예비 모두 0 → "탄약 없음", 그 밖은 "" (재장전이 우선)',
			function()
				expect(compute({ ReloadEndsAt = 102 }).StatusText).toBe(S.Reloading)
				expect(compute({ Mag = 0, Reserve = 0 }).StatusText).toBe(S.Empty)
				expect(compute({ Mag = 0, Reserve = 0, ReloadEndsAt = 102 }).StatusText).toBe(S.Reloading)
				expect(compute({ Mag = 0, Reserve = 6 }).StatusText).toBe("")
				expect(compute({ Mag = 1, Reserve = 0 }).StatusText).toBe("")
			end
		)

		t.test("FireEnabled = 탄창 > 0 이고 재장전 중이 아님", function()
			expect(compute({ Mag = 1 }).FireEnabled).toBe(true)
			expect(compute({ Mag = 0 }).FireEnabled).toBe(false)
			expect(compute({ Mag = 3, ReloadEndsAt = 102 }).FireEnabled).toBe(false)
		end)

		t.test(
			"ReloadEnabled 는 서버 WeaponRules.startReload 의 Ok 와 같은 뜻이다(Full·NoReserve·Reloading 은 꺼짐)",
			function()
				for _, mag in { 0, 3, TANK.MagazineSize } do
					for _, reserve in { 0, 12 } do
						for _, reloading in { false, true } do
							local slot = WeaponRules.newSlot(TANK, TANK_ID, 0)
							slot.Mag, slot.Reserve = mag, reserve
							slot.ReloadEndsAt = if reloading then 105 else nil
							local code = WeaponRules.startReload(TANK, slot, 100)
							local vm = compute({
								Mag = mag,
								Reserve = reserve,
								ReloadEndsAt = if reloading then 105 else "<nil>",
							})
							expect(vm.ReloadEnabled).toBe(code == WeaponRules.Code.Ok)
						end
					end
				end
			end
		)
	end)

	t.describe("compute: 조준선·한계 문구·PC 안내", function()
		t.test(
			"CrosshairGap = min(최대, 기본 틈 + 퍼짐 × 도당 픽셀), 퍼짐이 음수·NaN 이면 0 으로 본다",
			function()
				expect(compute({ Bloom = 0 }).CrosshairGap).toBe(HUD_UI.CrosshairGap)
				expect(
					near(
						compute({ Bloom = 1 }).CrosshairGap,
						math.min(HUD_UI.CrosshairMaxGap, HUD_UI.CrosshairGap + HUD_UI.CrosshairPixelsPerDegree)
					)
				).toBe(true)
				expect(compute({ Bloom = 1000 }).CrosshairGap).toBe(HUD_UI.CrosshairMaxGap)
				expect(compute({ Bloom = -3 }).CrosshairGap).toBe(HUD_UI.CrosshairGap)
				expect(compute({ Bloom = 0 / 0 }).CrosshairGap).toBe(HUD_UI.CrosshairGap)
				-- 퍼짐이 커질수록 벌어진다(단조)
				expect(compute({ Bloom = 0.5 }).CrosshairGap <= compute({ Bloom = 0.8 }).CrosshairGap).toBe(true)
			end
		)

		t.test(
			'조준이 포탑 한계에 잘리면 조준선이 한계 표시이고 "포탑 한계" 문구가 나온다',
			function()
				local limited = compute({ AimLimited = true })
				expect(limited.CrosshairLimited).toBe(true)
				expect(limited.LimitText).toBe(S.AimLimit)
				local free = compute({ AimLimited = false })
				expect(free.CrosshairLimited).toBe(false)
				expect(free.LimitText).toBe("")
			end
		)

		t.test("PC 에서는 안내가 보이고 터치 버튼은 숨고, 터치에서는 반대다", function()
			local pc = compute({ IsTouch = false })
			expect(pc.HintVisible).toBe(true)
			expect(pc.TouchVisible).toBe(false)
			local touch = compute({ IsTouch = true })
			expect(touch.HintVisible).toBe(false)
			expect(touch.TouchVisible).toBe(true)
		end)

		t.test(
			"PC 안내 문구는 키 표시 이름(KeyNames)을 넣는다, 표에 없는 키는 키 이름 그대로",
			function()
				local vm = compute({})
				expect(vm.HintText).toBe(string.format(S.HintPc, S.KeyNames[S.FireKey], S.KeyNames[S.ReloadKey]))
				local custom = TableUtil.deepCopy(Strings)
				custom.VehicleWeapon.KeyNames = {}
				expect(compute({ Strings = custom }).HintText).toBe(string.format(S.HintPc, S.FireKey, S.ReloadKey))
			end
		)
	end)

	t.describe("compute: 설정 실수는 error(외부 값은 안전하게)", function()
		t.test(
			"Strings.Names 에 없는 무기 ID·Strings 키 누락·WeaponCfg 없음·Ui 키 누락은 오류",
			function()
				expect(function()
					compute({ WeaponId = "VWpn_Unknown" })
				end).toThrow()
				expect(function()
					compute({ WeaponCfg = "<nil>" })
				end).toThrow()
				for _, key in { "Ammo", "Reloading", "Empty", "AimLimit", "HintPc", "FireKey", "ReloadKey", "KeyNames" } do
					local broken = TableUtil.deepCopy(Strings)
					broken.VehicleWeapon[key] = nil
					expect(function()
						compute({ Strings = broken })
					end).toThrow()
				end
				for _, key in { "LowAmmoFraction", "CrosshairGap", "CrosshairMaxGap", "CrosshairPixelsPerDegree" } do
					local broken = table.clone(HUD_UI)
					broken[key] = nil
					expect(function()
						compute({ Ui = broken })
					end).toThrow()
				end
			end
		)
	end)

	----------------------------------------------------------------------
	-- layout
	----------------------------------------------------------------------
	local SCREENS = {
		{ w = 360, h = 640 },
		{ w = 667, h = 375 },
		{ w = 844, h = 390 },
		{ w = 932, h = 430 },
		{ w = 1280, h = 720 },
		{ w = 1920, h = 1080 },
	}
	local function nameOf(screen)
		return screen.w .. "x" .. screen.h
	end
	local function inside(rect, screen)
		return rect.x >= 0 and rect.y >= 0 and rect.x + rect.w <= screen.w + 1e-9 and rect.y + rect.h <= screen.h + 1e-9
	end
	local function areaOf(a, b)
		local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
		local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
		if width <= 0 or height <= 0 then
			return 0
		end
		return width * height
	end
	local function totalArea(rect, others)
		local total = 0
		for _, other in others do
			total += areaOf(rect, other)
		end
		return total
	end
	-- VehicleWeaponController 가 모으는 avoid: 6a 운전 HUD(Status·Exit) + 왼쪽 가운데(포인트·상점·클랜)·위쪽 가운데(진영 변경·카운트다운)·'차량 소환' 열기 버튼
	local function avoidFor(screen)
		local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
		local base = {
			others.Points,
			others.ShopButton,
			others.ClanButton,
			others.ChangeButton,
			others.Countdown,
			VehicleUiState.openButtonRect(Ui, screen),
		}
		local reserves = { Jump = Ui.Combat.JumpReserve, Thumbstick = Ui.Combat.ThumbstickReserve }
		local hud = VehicleUiState.hudLayout(Ui, screen, reserves, base)
		table.insert(base, hud.Status)
		table.insert(base, hud.Exit)
		return base
	end
	local function reservedOf(screen)
		local reserved = CombatUiState.reservedRects(Ui.Combat, screen)
		return { reserved.Jump, reserved.Thumbstick }
	end

	t.describe("overlaps: 넓이 > 0 으로 겹칠 때만 true(닿기만 하면 false)", function()
		t.test("겹침·맞닿음·떨어짐·크기 0", function()
			local a = { x = 0, y = 0, w = 10, h = 10 }
			expect(State.overlaps(a, { x = 9, y = 9, w = 10, h = 10 })).toBe(true)
			expect(State.overlaps(a, { x = 10, y = 0, w = 10, h = 10 })).toBe(false)
			expect(State.overlaps(a, { x = 0, y = 10, w = 10, h = 10 })).toBe(false)
			expect(State.overlaps(a, { x = 11, y = 11, w = 5, h = 5 })).toBe(false)
			expect(State.overlaps(a, { x = 2, y = 2, w = 0, h = 5 })).toBe(false)
			expect(State.overlaps(a, { x = 2, y = 2, w = 3, h = 3 })).toBe(true)
			expect(State.overlaps({ x = 2, y = 2, w = 3, h = 3 }, a)).toBe(true)
		end)
	end)

	t.describe("layout: 화면 가운데 요소(조준선·재장전 막대·한계 문구)", function()
		for _, screen in SCREENS do
			t.test(
				nameOf(screen)
					.. ": 조준선은 가운데 정사각형(2 × CrosshairMaxGap), 막대·문구는 설정 위치(터치·PC 모두)",
				function()
					for _, isTouch in { true, false } do
						local layout = State.layout(Ui, screen, isTouch, nil)
						local crosshair = layout.Crosshair
						expect(crosshair.w).toBe(2 * HUD_UI.CrosshairMaxGap)
						expect(crosshair.h).toBe(2 * HUD_UI.CrosshairMaxGap)
						expect(near(crosshair.x + crosshair.w / 2, screen.w / 2)).toBe(true)
						expect(near(crosshair.y + crosshair.h / 2, screen.h / 2)).toBe(true)
						local bar = layout.ReloadBar
						expect(bar.w).toBe(HUD_UI.ReloadBarSize[1])
						expect(bar.h).toBe(HUD_UI.ReloadBarSize[2])
						expect(near(bar.x + bar.w / 2, screen.w / 2)).toBe(true)
						expect(near(bar.y + bar.h / 2, screen.h / 2 + HUD_UI.ReloadBarOffsetY)).toBe(true)
						local label = layout.LimitLabel
						expect(near(label.x, screen.w / 2 + HUD_UI.LimitLabelOffset[1])).toBe(true)
						expect(near(label.y, screen.h / 2 + HUD_UI.LimitLabelOffset[2])).toBe(true)
						expect(label.w).toBe(HUD_UI.LimitLabelSize[1])
						expect(State.overlaps(bar, label)).toBe(false) -- 재장전 막대와 한계 문구는 서로 가리지 않는다
						expect(inside(crosshair, screen) and inside(bar, screen) and inside(label, screen)).toBe(true)
					end
				end
			)
		end
	end)

	t.describe("layout PC: 탄약 패널은 오른쪽 아래, 안내는 그 바로 위(오른쪽 맞춤)", function()
		for _, screen in SCREENS do
			t.test(
				nameOf(screen)
					.. ": 화면 안·탄약 패널과 안내가 겹치지 않고 조준선·재장전 막대와도 안 겹친다",
				function()
					local layout = State.layout(Ui, screen, false, avoidFor(screen))
					expect(inside(layout.Ammo, screen) and inside(layout.Hint, screen)).toBe(true)
					expect(State.overlaps(layout.Ammo, layout.Hint)).toBe(false)
					for _, other in { layout.Crosshair, layout.ReloadBar, layout.LimitLabel } do
						expect(State.overlaps(layout.Ammo, other)).toBe(false)
						expect(State.overlaps(layout.Hint, other)).toBe(false)
					end
					expect(layout.Ammo.w).toBe(HUD_UI.AmmoPanelSize[1])
					expect(layout.Ammo.h).toBe(HUD_UI.AmmoPanelSize[2])
					expect(near(layout.Ammo.x + layout.Ammo.w, screen.w - HUD_UI.AmmoPanelMargin)).toBe(true)
					expect(near(layout.Ammo.y + layout.Ammo.h, screen.h - HUD_UI.AmmoPanelMargin)).toBe(true)
					local above = near(layout.Hint.x + layout.Hint.w, layout.Ammo.x + layout.Ammo.w)
						and near(layout.Hint.y + layout.Hint.h + HUD_UI.HintGap, layout.Ammo.y)
					-- 낮은 화면(조준선 영역과 겹칠 때)에서는 탄약 패널 왼쪽(아래 맞춤)으로 옮긴다
					local beside = near(layout.Hint.x + layout.Hint.w + HUD_UI.HintGap, layout.Ammo.x)
						and near(layout.Hint.y + layout.Hint.h, layout.Ammo.y + layout.Ammo.h)
					expect(above or beside).toBe(true)
					if screen.h >= 720 then
						expect(above).toBe(true) -- 보통 화면은 항상 "바로 위"
					end
				end
			)
		end

		t.test(
			"PC 에서는 Fire·Reload 키가 있지만 의미 없는 0 크기이고, avoid 는 PC 배치에 영향이 없다",
			function()
				local layout = State.layout(Ui, SCREENS[5], false, nil)
				expect(layout.Fire.w).toBe(0)
				expect(layout.Reload.h).toBe(0)
				expect(State.layout(Ui, SCREENS[5], false, avoidFor(SCREENS[5]))).toEqual(layout)
			end
		)

		t.test(
			"아주 좁은 창(300px 너비)에서도 탄약 패널·안내가 화면 안으로 밀려 들어온다",
			function()
				local narrow = { w = 300, h = 400 }
				local layout = State.layout(Ui, narrow, false, nil)
				expect(inside(layout.Ammo, narrow)).toBe(true)
				expect(inside(layout.Hint, narrow)).toBe(true)
				expect(layout.Ammo.x >= 0 and layout.Hint.x >= 0).toBe(true)
			end
		)
	end)

	t.describe(
		"layout 터치: 발사·재장전 버튼(점프·이동 스틱과 절대 겹치지 않음, 100px 이상, 화면 안)",
		function()
			-- 알려진 겹침 허용치(px², 두 버튼이 다른 HUD(avoid)와 겹친 면적 합의 상한). 좁은 폰 화면은 6a 하차 버튼·알약과 한 줄에 다 못 넣는다 — 12단계 목표 0.
			local KNOWN_BUTTON_OVERLAP = {
				["360x640"] = 1800,
				["667x375"] = 200,
				["844x390"] = 250,
				["932x430"] = 0,
				["1280x720"] = 0,
				["1920x1080"] = 0,
			}
			-- 탄약 패널(터치)이 avoid 와 겹친 면적 허용치
			local KNOWN_AMMO_OVERLAP = {
				["360x640"] = 11500,
				["667x375"] = 3900,
				["844x390"] = 0,
				["932x430"] = 0,
				["1280x720"] = 0,
				["1920x1080"] = 0,
			}

			for _, screen in SCREENS do
				local name = nameOf(screen)
				t.test(
					name
						.. ": 화면 안·100px 이상·점프/이동 스틱과 안 겹침·서로 안 겹침(다른 HUD 를 avoid 로 줘도 안 줘도)",
					function()
						for _, avoid in { avoidFor(screen), {}, "<nil>" } do
							local layout = State.layout(Ui, screen, true, if avoid == "<nil>" then nil else avoid)
							for _, button in { layout.Fire, layout.Reload } do
								expect(inside(button, screen)).toBe(true)
								expect(button.w >= 100 and button.h >= 100).toBe(true)
								for _, reserved in reservedOf(screen) do
									expect(State.overlaps(button, reserved)).toBe(false)
								end
							end
							expect(State.overlaps(layout.Fire, layout.Reload)).toBe(false)
						end
					end
				)

				t.test(
					name
						.. ": 탄약 패널은 발사·재장전 버튼과 안 겹치고 화면 안이며, 다른 HUD 와의 겹침은 허용치 이하",
					function()
						local avoid = avoidFor(screen)
						local layout = State.layout(Ui, screen, true, avoid)
						expect(inside(layout.Ammo, screen) and inside(layout.Hint, screen)).toBe(true)
						expect(State.overlaps(layout.Ammo, layout.Fire)).toBe(false)
						expect(State.overlaps(layout.Ammo, layout.Reload)).toBe(false)
						expect(
							totalArea(layout.Fire, avoid) + totalArea(layout.Reload, avoid)
								<= KNOWN_BUTTON_OVERLAP[name]
						).toBe(true)
						expect(totalArea(layout.Ammo, avoid) <= KNOWN_AMMO_OVERLAP[name]).toBe(true)
					end
				)
			end

			t.test(
				"자리가 넉넉하면(1920x1080·avoid 없음) 기본 자리다: 발사 = 점프 영역 왼쪽·아래 여백, 재장전 = 발사 바로 위(가운데 맞춤)",
				function()
					local screen = SCREENS[6]
					local layout = State.layout(Ui, screen, true, nil)
					local jump = CombatUiState.reservedRects(Ui.Combat, screen).Jump
					expect(layout.Fire.w).toBe(HUD_UI.TouchFireSize[1])
					expect(layout.Fire.h).toBe(HUD_UI.TouchFireSize[2])
					expect(near(layout.Fire.x + layout.Fire.w + HUD_UI.TouchGap, jump.x)).toBe(true)
					expect(near(layout.Fire.y + layout.Fire.h + HUD_UI.TouchMargin, screen.h)).toBe(true)
					expect(layout.Reload.w).toBe(HUD_UI.TouchReloadSize[1])
					expect(near(layout.Reload.y + layout.Reload.h + HUD_UI.TouchGap, layout.Fire.y)).toBe(true)
					expect(near(layout.Reload.x + layout.Reload.w / 2, layout.Fire.x + layout.Fire.w / 2)).toBe(true)
				end
			)

			t.test(
				"avoid 가 기본 자리를 막으면 버튼이 비켜서 avoid 와의 겹침이 줄어든다(점프·이동 스틱은 여전히 피한다)",
				function()
					local screen = SCREENS[6]
					local free = State.layout(Ui, screen, true, nil)
					local blocked = State.layout(Ui, screen, true, { free.Fire, free.Reload })
					expect(areaOf(blocked.Fire, free.Fire) + areaOf(blocked.Reload, free.Reload)).toBe(0)
					expect(areaOf(blocked.Fire, free.Reload) + areaOf(blocked.Reload, free.Fire)).toBe(0)
					for _, button in { blocked.Fire, blocked.Reload } do
						expect(inside(button, screen)).toBe(true)
						for _, reserved in reservedOf(screen) do
							expect(State.overlaps(button, reserved)).toBe(false)
						end
					end
					expect(State.overlaps(blocked.Fire, blocked.Reload)).toBe(false)
				end
			)

			t.test(
				"화면 전체를 avoid 로 줘도(불가능한 요구) 점프·스틱·서로 겹침 금지와 화면 안은 지킨다",
				function()
					for _, screen in SCREENS do
						local layout = State.layout(Ui, screen, true, { { x = 0, y = 0, w = screen.w, h = screen.h } })
						for _, button in { layout.Fire, layout.Reload } do
							expect(inside(button, screen)).toBe(true)
							for _, reserved in reservedOf(screen) do
								expect(State.overlaps(button, reserved)).toBe(false)
							end
						end
						expect(State.overlaps(layout.Fire, layout.Reload)).toBe(false)
					end
				end
			)

			t.test("Config 의 버튼 크기가 100px 보다 작아도 100px 로 키운다", function()
				local small = TableUtil.deepCopy(Ui)
				small.VehicleWeaponHud.TouchFireSize = { 60, 70 }
				small.VehicleWeaponHud.TouchReloadSize = { 40, 99 }
				local layout = State.layout(small, SCREENS[5], true, nil)
				expect(layout.Fire.w).toBe(100)
				expect(layout.Fire.h).toBe(100)
				expect(layout.Reload.w).toBe(100)
				expect(layout.Reload.h).toBe(100)
			end)

			t.test("같은 입력은 같은 배치이고(결정적) 입력 표를 바꾸지 않는다", function()
				local screen = SCREENS[2]
				local avoid = avoidFor(screen)
				local before = TableUtil.deepCopy(avoid)
				expect(State.layout(Ui, screen, true, avoid)).toEqual(State.layout(Ui, screen, true, avoid))
				expect(avoid).toEqual(before)
			end)

			t.test("Config.Ui 에 VehicleWeaponHud·Combat 이 없거나 키가 빠지면 error", function()
				expect(function()
					State.layout({}, SCREENS[1], true, nil)
				end).toThrow()
				local broken = TableUtil.deepCopy(Ui)
				broken.VehicleWeaponHud.TouchFireSize = nil
				expect(function()
					State.layout(broken, SCREENS[1], true, nil)
				end).toThrow()
				local noReserve = TableUtil.deepCopy(Ui)
				noReserve.Combat.JumpReserve = nil
				expect(function()
					State.layout(noReserve, SCREENS[1], true, nil)
				end).toThrow()
			end)
		end
	)
end
