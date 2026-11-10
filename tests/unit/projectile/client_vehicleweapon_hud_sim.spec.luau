--!nonstrict
-- 6b단계 차량 무기 HUD(Ui/VehicleWeaponHudView + VehicleWeaponController 의 HUD 갱신) 시뮬레이션 스펙(PC·모바일). 계약: docs/stages/stage-6b.md §3.7·§9.2.
-- 사양: "PC·모바일 모두 지원"(터치 버튼 100px 이상·점프/이동 스틱과 겹치지 않음) · "승객은 사격하지 않는다"(운전자에게만 보임). 진짜 View·컨트롤러·순수 규칙(VehicleWeaponHudState)을 ClientWorld 에서 실행한다.
-- 확인하는 것: 운전자일 때만 보임(승객·무기 없는 차량·내리면 숨김)·무기 이름/탄약/재장전 문구·재장전 막대·조준선 벌어짐과 한계 색/문구·PC 안내(터치 버튼 없음)·
--   터치 버튼(≥100px·화면 안·점프/스틱과 안 겹침·눌러 발사/재장전)·ResetOnSpawn=false·모바일 배율·실제 연결 결과 = 순수 배치(VehicleWeaponHudState.layout)·6a 운전 HUD 와 겹침 허용치 고정.
-- 확인하지 못하는 것: 실제 렌더링(색·글자 크기·겹침 체감)·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local State = t.load("shared/Logic/VehicleWeaponHudState")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local Factions = t.load("shared/Data/Factions")

	local GUI = "VehicleWeaponHud"
	local HUD_UI = Ui.VehicleWeaponHud
	local S = Strings.VehicleWeapon
	local TANK_ID, LAUNCHER_ID, CIVILIAN_ID = "Mil_Tank_T1", "Mil_MissileLauncher_T1", "Civ_Vehicle_1"
	local CANNON, MISSILE = Names.VehicleWeapon.TankCannon, Names.VehicleWeapon.MissileLauncher
	local EQUIP_WAIT = 0.6
	local SCREENS = { { 360, 640 }, { 667, 375 }, { 844, 390 }, { 932, 430 }, { 1280, 720 } }
	-- 6a 하차 버튼·상태 알약과 겹침 허용치(px², 두 버튼의 합). 좁은 폰 화면은 한 줄에 다 못 넣는다 — 12단계 목표 0. 순수 배치 스펙(vehicleweaponhudstate.spec)과 같은 값.
	local KNOWN_OVERLAP =
		{ ["360x640"] = 1800, ["667x375"] = 200, ["844x390"] = 250, ["932x430"] = 0, ["1280x720"] = 0 }

	local function newWorld(o)
		o = o or {}
		local controllers = { "ProjectileController", "VehicleController", "VehicleWeaponController" }
		if o.noDriveHud then
			controllers = { "VehicleWeaponController" }
		end
		local world = ClientWorld.new({
			controllers = controllers,
			projectile = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			config = o.config,
		})
		world.player.UserId = 7
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 4, 0) })
		world.addGround(0)
		world.aimCameraAt(Vector3.new(0, 0, -80), Vector3.new(0, 10, 0))
		world.boot()
		return world
	end

	local function board(world, vehicleId, o)
		o = o or {}
		local id = vehicleId or TANK_ID
		world.setWeaponSnapshot(function()
			return world.weaponSnapshot({ VehicleId = id, Slots = o.slots })
		end)
		return world.addDrivenVehicle(id, { position = Vector3.new(0, 3, 0), seat = o.seat })
	end

	local function element(world, name)
		return world.get(GUI, name)
	end

	local function visible(world, name)
		return element(world, name).Visible == true
	end

	local function rectOf(instance)
		return {
			x = instance.Position.XOffset,
			y = instance.Position.YOffset,
			w = instance.Size.XOffset,
			h = instance.Size.YOffset,
		}
	end

	local function areaOf(a, b)
		local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
		local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
		if width <= 0 or height <= 0 then
			return 0
		end
		return width * height
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	-- 조준선 벌어짐(px) = Crosshair 중심 - 팔 길이 - 위쪽 팔의 y
	local function gapOf(world)
		local center = element(world, "Crosshair").Size.XOffset / 2
		return center - HUD_UI.CrosshairArm - element(world, "Top").Position.YOffset
	end

	t.describe("보임 조건: 운전자 + 무기 있는 차량일 때만", function()
		t.test("처음에는 숨김. 운전석에 앉으면 보이고 내리면 다시 숨는다", function()
			local world = newWorld()
			expect(visible(world, "Hud")).toBe(false)
			board(world)
			expect(visible(world, "Hud")).toBe(true)
			world.unseatLocal()
			expect(visible(world, "Hud")).toBe(false)
			noProblems(world)
		end)

		t.test(
			"승객석(DriverOnly)·무기 없는 민간 차량에서는 숨김, 승객 사격 허용이면 승객도 보인다",
			function()
				local world = newWorld()
				board(world, TANK_ID, { seat = "SeatP1" })
				expect(visible(world, "Hud")).toBe(false)
				world.unseatLocal()
				board(world, CIVILIAN_ID)
				expect(visible(world, "Hud")).toBe(false)
				local open = newWorld({
					config = function(config)
						config.Projectile.Vehicle.DriverOnly = false
					end,
				})
				board(open, TANK_ID, { seat = "SeatP1" })
				expect(visible(open, "Hud")).toBe(true)
			end
		)

		t.test(
			"ScreenGui 는 ResetOnSpawn = false 라서 캐릭터가 다시 태어나도 남고, DisplayOrder 는 Config 값이다",
			function()
				local world = newWorld()
				local gui = world.gui(GUI)
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(HUD_UI.DisplayOrder)
				board(world)
				world.unseatLocal()
				world.player.Character = nil
				world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 4, 0) })
				expect(world.gui(GUI)).toBe(gui)
				board(world)
				expect(visible(world, "Hud")).toBe(true)
			end
		)

		t.test(
			"상태를 아직 모르는 동안에는 숨겨 두었다가 첫 스냅샷이 오면 보인다(가짜 0 / 0 을 보이지 않는다)",
			function()
				local world = newWorld()
				world.setWeaponSnapshot(false)
				world.addDrivenVehicle(TANK_ID, { position = Vector3.new(0, 3, 0) })
				expect(visible(world, "Hud")).toBe(false)
				world.sendWeaponState(world.weaponSnapshot({ VehicleId = TANK_ID }))
				world.stepFrames(1, 0.05)
				expect(visible(world, "Hud")).toBe(true)
			end
		)
	end)

	t.describe("무기 이름·탄약·재장전 문구와 막대", function()
		t.test("무기 이름 = Strings.VehicleWeapon.Names, 탄약 = 탄창 / 예비 (서버 스냅샷)", function()
			local world = newWorld()
			board(world, LAUNCHER_ID, { slots = { { Mag = 7, Reserve = 30 } } })
			expect(element(world, "Name").Text).toBe(S.Names[MISSILE])
			expect(element(world, "Count").Text).toBe(string.format(S.Ammo, 7, 30))
			expect(element(world, "Status").Text).toBe("")
			expect(visible(world, "ReloadBar")).toBe(false)
		end)

		t.test("탄창이 LowAmmoFraction 이하이면 탄약 글자가 경고 색이 된다", function()
			local world = newWorld()
			local size = VehicleWeapons[MISSILE].MagazineSize
			board(world, LAUNCHER_ID, { slots = { { Mag = size } } })
			expect(element(world, "Count").TextColor3.R).toBe(HUD_UI.TextColor[1])
			world.sendWeaponState(world.weaponSnapshot({
				VehicleId = LAUNCHER_ID,
				Slots = { { Mag = math.floor(size * HUD_UI.LowAmmoFraction) } },
			}))
			world.stepFrames(1, 0.05)
			expect(element(world, "Count").TextColor3.R).toBe(HUD_UI.LowAmmoColor[1])
		end)

		t.test(
			"재장전 중이면 문구·진행 막대가 보이고 진행률이 늘며, 끝나면 사라진다",
			function()
				local world = newWorld()
				board(world)
				world.step(EQUIP_WAIT)
				world.mouse1Down()
				world.mouse1Up()
				world.input.tap("R")
				world.stepFrames(1, 0.1)
				expect(element(world, "Status").Text).toBe(S.Reloading)
				expect(visible(world, "ReloadBar")).toBe(true)
				local first = element(world, "Fill").Size.XScale
				world.step(VehicleWeapons[CANNON].ReloadTime / 2, 0.1)
				local second = element(world, "Fill").Size.XScale
				expect(second).toBeGreaterThan(first)
				expect(second).toBeNear(0.5, 0.1)
				world.step(VehicleWeapons[CANNON].ReloadTime, 0.1)
				expect(visible(world, "ReloadBar")).toBe(false)
				expect(element(world, "Status").Text).toBe("")
				expect(element(world, "Count").Text).toBe(
					string.format(S.Ammo, VehicleWeapons[CANNON].MagazineSize, VehicleWeapons[CANNON].ReserveAmmo - 1)
				)
			end
		)

		t.test("탄창·예비 탄이 모두 0 이면 '탄약 없음'", function()
			local world = newWorld()
			board(world, TANK_ID, { slots = { { Mag = 0, Reserve = 0 } } })
			expect(element(world, "Status").Text).toBe(S.Empty)
		end)
	end)

	t.describe("조준선: 벌어짐과 포탑 한계", function()
		t.test(
			"발사하면 연사 퍼짐만큼 벌어졌다가(8px/도) 시간이 지나면 처음으로 돌아온다",
			function()
				local world = newWorld()
				board(world, LAUNCHER_ID)
				world.step(EQUIP_WAIT)
				local rest = gapOf(world)
				expect(rest).toBeNear(HUD_UI.CrosshairGap, 1e-9)
				world.mouse1Down()
				world.stepFrames(1, 0.01) -- 발사 직후(퍼짐이 거의 그대로)
				world.mouse1Up()
				local after = gapOf(world)
				expect(after).toBeGreaterThan(rest)
				expect(after).toBeNear(
					HUD_UI.CrosshairGap + VehicleWeapons[MISSILE].SpreadPerShot * HUD_UI.CrosshairPixelsPerDegree,
					0.5
				)
				world.step(
					VehicleWeapons[MISSILE].MaxSpread / VehicleWeapons[MISSILE].SpreadRecoverPerSecond + 0.5,
					0.1
				)
				expect(gapOf(world)).toBeNear(rest, 1e-9)
			end
		)

		t.test(
			"조준이 포탑 한계에서 잘리면 조준선이 한계 색이 되고 '포탑 한계' 문구가 보이며, 돌아오면 원래대로",
			function()
				local world = newWorld()
				board(world, LAUNCHER_ID)
				world.stepFrames(2, 0.1)
				expect(visible(world, "LimitLabel")).toBe(false)
				expect(element(world, "Top").BackgroundColor3.R).toBe(HUD_UI.CrosshairColor[1])
				world.aimCameraAt(Vector3.new(0, 0, 80), Vector3.new(0, 10, 0)) -- 발사대 뒤쪽 = 한계 밖
				world.stepFrames(2, 0.1)
				expect(visible(world, "LimitLabel")).toBe(true)
				expect(element(world, "LimitLabel").Text).toBe(S.AimLimit)
				for _, arm in { "Top", "Bottom", "Left", "Right" } do
					expect(element(world, arm).BackgroundColor3.R).toBe(HUD_UI.CrosshairLimitColor[1])
					expect(element(world, arm).BackgroundColor3.G).toBe(HUD_UI.CrosshairLimitColor[2])
				end
				world.aimCameraAt(Vector3.new(0, 0, -80), Vector3.new(0, 10, 0))
				world.stepFrames(2, 0.1)
				expect(visible(world, "LimitLabel")).toBe(false)
				expect(element(world, "Top").BackgroundColor3.R).toBe(HUD_UI.CrosshairColor[1])
			end
		)

		t.test("조준선은 화면 가운데에 놓인다(순수 배치와 같다)", function()
			local world = newWorld()
			board(world)
			local layout = State.layout(Ui, { w = 1280, h = 720 }, false, nil)
			expect(rectOf(element(world, "Crosshair"))).toEqual(layout.Crosshair)
			expect(layout.Crosshair.x + layout.Crosshair.w / 2).toBe(640)
			expect(layout.Crosshair.y + layout.Crosshair.h / 2).toBe(360)
		end)
	end)

	t.describe("PC: 안내 알약(터치 버튼 없음)과 배치", function()
		t.test(
			"터치 버튼은 없고 '[좌클릭] 발사 · [R] 재장전' 안내가 탄약 패널 위에 보인다",
			function()
				local world = newWorld()
				board(world)
				expect(visible(world, "FireButton")).toBe(false)
				expect(visible(world, "ReloadButton")).toBe(false)
				expect(visible(world, "Hint")).toBe(true)
				expect(element(world, "Hint").Text).toBe(
					string.format(S.HintPc, S.KeyNames[S.FireKey], S.KeyNames[S.ReloadKey])
				)
				local hint, ammo = rectOf(element(world, "Hint")), rectOf(element(world, "Ammo"))
				expect(areaOf(hint, ammo)).toBe(0)
				local layout = State.layout(Ui, { w = 1280, h = 720 }, false, nil)
				expect(ammo).toEqual(layout.Ammo)
				expect(hint).toEqual(layout.Hint)
			end
		)

		t.test("PC 배율 = Config.Platform.Pc.UiScale, Hud 틀은 1/배율 로 줄여 화면과 맞춘다", function()
			local world = newWorld()
			board(world)
			local scale = Platform.Pc.UiScale
			expect(world.gui(GUI):FindFirstChildOfClass("UIScale").Scale).toBe(scale)
			expect(element(world, "Hud").Size.XScale).toBeNear(1 / scale, 1e-9)
		end)
	end)

	t.describe("모바일: 발사·재장전 버튼", function()
		-- screen = UIScale 적용 전(논리) 크기. 실제 화면은 배율을 곱한 크기다(순수 배치 스펙의 화면 표와 같은 기준)
		local function mobileWorld(screen)
			local scale = Platform.Mobile.UiScale
			return newWorld({ touchOnly = true, screen = { screen[1] * scale, screen[2] * scale } })
		end

		for _, screen in SCREENS do
			local name = screen[1] .. "x" .. screen[2]
			t.test(
				name
					.. ": 버튼이 보이고(PC 안내 없음) 실제 배치 = 순수 배치, ≥100px·화면 안·점프/스틱·서로 안 겹침",
				function()
					local world = mobileWorld(screen)
					board(world)
					expect(visible(world, "FireButton")).toBe(true)
					expect(visible(world, "ReloadButton")).toBe(true)
					expect(visible(world, "Hint")).toBe(false)
					expect(element(world, "FireButton").Text).toBe(S.FireButton)
					expect(element(world, "ReloadButton").Text).toBe(S.ReloadButton)
					local scale = Platform.Mobile.UiScale
					local logical = { w = (screen[1] * scale) / scale, h = (screen[2] * scale) / scale }
					-- 순수 배치 시험과 같은 구성의 avoid
					local others = MapLoadingState.otherHudRects(Ui, logical, #Factions.List)
					local base = {
						others.Points,
						others.ShopButton,
						others.ClanButton,
						others.ChangeButton,
						others.Countdown,
						VehicleUiState.openButtonRect(Ui, logical),
					}
					local reserves = { Jump = Ui.Combat.JumpReserve, Thumbstick = Ui.Combat.ThumbstickReserve }
					local hud = VehicleUiState.hudLayout(Ui, logical, reserves, base)
					table.insert(base, hud.Status)
					table.insert(base, hud.Exit)
					local layout = State.layout(Ui, logical, true, base)
					local fire, reload = rectOf(element(world, "FireButton")), rectOf(element(world, "ReloadButton"))
					expect(fire).toEqual(layout.Fire)
					expect(reload).toEqual(layout.Reload)
					expect(rectOf(element(world, "Ammo"))).toEqual(layout.Ammo)
					for _, rect in { fire, reload } do
						expect(rect.w >= 100 and rect.h >= 100).toBe(true)
						expect(
							rect.x >= 0
								and rect.y >= 0
								and rect.x + rect.w <= logical.w
								and rect.y + rect.h <= logical.h
						).toBe(true)
					end
					local jump = {
						x = logical.w - Ui.Combat.JumpReserve[1],
						y = logical.h - Ui.Combat.JumpReserve[2],
						w = Ui.Combat.JumpReserve[1],
						h = Ui.Combat.JumpReserve[2],
					}
					local stick = {
						x = 0,
						y = logical.h - Ui.Combat.ThumbstickReserve[2],
						w = Ui.Combat.ThumbstickReserve[1],
						h = Ui.Combat.ThumbstickReserve[2],
					}
					for _, rect in { fire, reload } do
						expect(areaOf(rect, jump)).toBe(0)
						expect(areaOf(rect, stick)).toBe(0)
					end
					expect(areaOf(fire, reload)).toBe(0)
				end
			)
		end

		for _, screen in SCREENS do
			local name = screen[1] .. "x" .. screen[2]
			t.test(
				name
					.. ": 실제 6a 운전 HUD(하차 버튼·상태 알약)와 겹침이 허용치 이하다(좁은 폰은 12단계에서 0)",
				function()
					local world = mobileWorld(screen)
					board(world)
					local drive = {
						rectOf(world.get("VehicleHud", "Status")),
						rectOf(world.get("VehicleHud", "ExitButton")),
					}
					local total = 0
					for _, button in { rectOf(element(world, "FireButton")), rectOf(element(world, "ReloadButton")) } do
						for _, other in drive do
							total += areaOf(button, other)
						end
					end
					expect(total <= KNOWN_OVERLAP[name] + 1e-6).toBe(true)
				end
			)
		end

		t.test("모바일 배율 = Config.Platform.Mobile.UiScale", function()
			local world = mobileWorld({ 844, 390 })
			board(world)
			local scale = Platform.Mobile.UiScale
			expect(world.gui(GUI):FindFirstChildOfClass("UIScale").Scale).toBe(scale)
			expect(element(world, "Hud").Size.XScale).toBeNear(1 / scale, 1e-9)
		end)

		t.test(
			"발사 버튼을 누르고 있는 동안 Auto 무기가 연사하고 떼면 멈춘다(버튼 → Vehicle.Fire)",
			function()
				local world = mobileWorld({ 844, 390 })
				board(world, LAUNCHER_ID)
				world.step(EQUIP_WAIT)
				local input = world.pressButton(element(world, "FireButton"))
				world.stepFrames(30, 0.1)
				local count = #world.firedServer(Names.Remote.VehicleFire)
				expect(count).toBeGreaterThan(2)
				world.releaseButton(element(world, "FireButton"), input)
				world.stepFrames(30, 0.1)
				expect(#world.firedServer(Names.Remote.VehicleFire)).toBe(count)
				expect(world.firedServer(Names.Remote.VehicleFire)[1].args[1]).toBe(1)
			end
		)

		t.test(
			"재장전 버튼을 탭하면 Vehicle.Reload(1) 이 한 번 나가고 탄창이 가득이면 나가지 않는다",
			function()
				local world = mobileWorld({ 844, 390 })
				board(world)
				world.step(EQUIP_WAIT)
				world.tapButton(element(world, "ReloadButton"))
				expect(#world.firedServer(Names.Remote.VehicleReload)).toBe(0) -- 가득 찼다
				world.tapButton(element(world, "FireButton"))
				world.tapButton(element(world, "ReloadButton"))
				local list = world.firedServer(Names.Remote.VehicleReload)
				expect(#list).toBe(1)
				expect(list[1].args[1]).toBe(1)
			end
		)

		t.test("쓸 수 없을 때(재장전 중·탄창 없음)는 버튼이 더 흐려진다", function()
			local world = mobileWorld({ 844, 390 })
			board(world, TANK_ID, { slots = { { Mag = 0, Reserve = 0 } } })
			world.stepFrames(1, 0.1)
			expect(element(world, "FireButton").BackgroundTransparency).toBe(HUD_UI.TouchButtonDisabledTransparency)
			expect(element(world, "ReloadButton").BackgroundTransparency).toBe(HUD_UI.TouchButtonDisabledTransparency)
			world.sendWeaponState(world.weaponSnapshot({ VehicleId = TANK_ID, Slots = { { Mag = 3 } } }))
			world.stepFrames(1, 0.1)
			expect(element(world, "FireButton").BackgroundTransparency).toBe(HUD_UI.TouchButtonTransparency)
			expect(element(world, "ReloadButton").BackgroundTransparency).toBe(HUD_UI.TouchButtonTransparency)
		end)

		t.test("내리면 숨고, 숨는 순간 눌려 있던 발사 버튼은 끝난다", function()
			local world = mobileWorld({ 844, 390 })
			board(world, LAUNCHER_ID)
			world.step(EQUIP_WAIT)
			world.pressButton(element(world, "FireButton"))
			world.stepFrames(2, 0.1)
			world.unseatLocal()
			expect(visible(world, "Hud")).toBe(false)
			local before = #world.firedServer(Names.Remote.VehicleFire)
			world.stepFrames(20, 0.1)
			expect(#world.firedServer(Names.Remote.VehicleFire)).toBe(before)
			expect(world.controllers.VehicleWeaponController.getState().Firing).toBe(false)
		end)
	end)

	t.describe("정리와 동시성", function()
		t.test(
			"HUD 는 6a 운전 HUD 와 다른 ScreenGui 이고(운전 HUD 를 키우지 않는다) 둘 다 보인다",
			function()
				local world = newWorld()
				board(world)
				expect(world.gui("VehicleHud")).never.toBeNil()
				expect(world.gui(GUI)).never.toBe(world.gui("VehicleHud"))
				expect(world.get("VehicleHud", "Hud").Visible).toBe(true)
				expect(world.gui(GUI).DisplayOrder).toBeGreaterThan(world.gui("VehicleHud").DisplayOrder - 1)
				noProblems(world)
			end
		)

		t.test("화면 크기가 바뀌면 다시 배치한다", function()
			local world = newWorld({ touchOnly = true, screen = { 844, 390 } })
			board(world)
			local before = rectOf(element(world, "FireButton"))
			world.setViewport(667, 375)
			world.camera.ViewportSize = world.Vector2.new(667, 375)
			world.stepFrames(1, 0.1)
			local after = rectOf(element(world, "FireButton"))
			expect(after.x ~= before.x or after.y ~= before.y).toBe(true)
		end)
	end)
end
