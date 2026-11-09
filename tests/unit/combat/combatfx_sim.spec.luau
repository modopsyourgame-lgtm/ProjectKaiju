--!nonstrict
-- 4단계 전투 HUD·이펙트(Ui/CombatHudView + Ui/CombatFx) 시뮬레이션 스펙: 컨트롤러와 함께 도는 화면(HUD 표시·모바일 버튼·배율·배치·수명주기)과
-- CombatFx 단독(파트 속성·수명·MaxLiveParts 재사용·정리). 조준·입력·예측 탄약은 client_combat_sim.spec.
-- 확인하지 못하는 것: 실제 렌더링(색·글자·겹침), 실제 터치·카메라 스크립트와의 상호작용 → PROGRESS.md 의 사용자 직접 확인 목록.
-- 계약: docs/stages/stage-4.md §3.9·§6
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Combat = t.load("shared/Config/Combat")
	local CombatUiState = t.load("shared/Logic/CombatUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")

	-- View 가 터치 배치에서 피하는 다른 HUD 자리(가운데 진영 선택 패널은 제외)
	local function avoidRects(screen)
		local list = {}
		for name, rect in MapLoadingState.otherHudRects(Ui, screen, 1) do
			if name ~= "FactionPanel" then
				table.insert(list, rect)
			end
		end
		return list
	end

	local FIRE, RELOAD, EQUIP, GET_STATE =
		Names.Remote.CombatFire, Names.Remote.CombatReload, Names.Remote.CombatEquip, Names.Remote.CombatGetState
	local STATE, HIT, FX = Names.Remote.CombatState, Names.Remote.CombatHit, Names.Remote.CombatFx
	local RIFLE, PISTOL, SMG = "Wpn_Rifle_T1", "Wpn_Pistol_T1", "Wpn_Smg_T1"
	local TICK = 0.01 -- 연사 시험의 걸음(초)

	local function near(vector, x, y, z, epsilon)
		expect(vector.X).toBeNear(x, epsilon or 1e-6)
		expect(vector.Y).toBeNear(y, epsilon or 1e-6)
		expect(vector.Z).toBeNear(z, epsilon or 1e-6)
	end

	-- 전투 컨트롤러가 든 세계: 내 캐릭터(0,5,0), 카메라(0,10,0)에서 -Z 를 봄, 서버 GetState 기본은 nil(준비 전)
	local function newWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = { "CombatController" },
			screen = opts.screen or { 1280, 720 },
			touchOnly = opts.touchOnly,
			noPlayerGui = opts.noPlayerGui,
			config = opts.config,
		})
		world.player.UserId = 1
		world.addLocalCharacter({ position = Vector3.new(0, 5, 0), rig = opts.rig })
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		world.server[GET_STATE] = opts.getState or function()
			return nil
		end
		world.boot()
		if opts.alive ~= false then
			world.setAlive(true)
		end
		return world
	end

	local function slotInfo(id, mag, reserve, endsAt)
		return { WeaponId = id, Source = "Default", Mag = mag or 30, Reserve = reserve or 120, ReloadEndsAt = endsAt }
	end

	-- 서버 스냅샷(Combat.State)
	local function snapshot(world, o)
		o = o or {}
		return {
			Seq = o.Seq or 1,
			LastFireSeq = o.LastFireSeq or 0,
			Equipped = if o.Equipped == false then nil else o.Equipped or 1,
			Slots = o.Slots or { slotInfo(RIFLE) },
			ServerTime = o.ServerTime or world.serverTime(),
		}
	end

	-- 스냅샷을 보내고 장착 대기(0.45초)가 지나도록 흘린다
	local function ready(world, o)
		world.fire(STATE, snapshot(world, o))
		world.step(0.5)
	end

	local function wall(world, z)
		return world.addPart(Vector3.new(0, 10, z or -50), Vector3.new(40, 40, 1), "Wall")
	end

	local function fired(world, name)
		return world.firedServer(name or FIRE)
	end

	local function ammoText(world)
		return world.get("Combat", "Count").Text
	end

	local function tap(world, button)
		world.input.press(button)
		world.input.release(button)
	end

	local function sameColor(color, rgb)
		return color.R == rgb[1] and color.G == rgb[2] and color.B == rgb[3]
	end

	t.describe("HUD 표시", function()
		t.test(
			"스냅샷 전·살아 있지 않을 때는 숨김, 살아 있고 스냅샷이 있으면 보임",
			function()
				local world = newWorld({ alive = false })
				expect(world.get("Combat", "Hud").Visible).toBe(false)
				world.setAlive(true)
				world.step(0.05)
				expect(world.get("Combat", "Hud").Visible).toBe(false) -- 스냅샷 없음
				ready(world)
				expect(world.get("Combat", "Hud").Visible).toBe(true)
				world.setAlive(false)
				world.step(0.05)
				expect(world.get("Combat", "Hud").Visible).toBe(false)
			end
		)

		t.test("무기 이름·탄약·재장전 힌트·슬롯 바 문구", function()
			local world = newWorld()
			ready(world, { Slots = { slotInfo(RIFLE, 0, 40), slotInfo(PISTOL, 12, 48) } })
			local strings = t.load("shared/Config/Strings")
			expect(world.get("Combat", "Name").Text).toBe(strings.Items[RIFLE].Name)
			expect(ammoText(world)).toBe("0 / 40")
			expect(world.get("Combat", "Hint").Text).toBe(strings.Combat.ReloadHint) -- PC: 탄창 0 + 예비 탄
			expect(world.get("Combat", "Slot1").Text).toBe("1")
			expect(world.get("Combat", "Slot2").Text).toBe("2")
			expect(world.get("Combat", "Slot2").Visible).toBe(true)
			expect(world.get("Combat", "SlotBar"):FindFirstChild("Slot3")).toBeNil() -- 슬롯 수만큼만
		end)

		t.test(
			"슬롯이 줄면(무기를 잃으면) 남는 버튼은 숨긴다. 무기가 없으면 NoWeapon 문구",
			function()
				local world = newWorld()
				ready(world, { Slots = { slotInfo(RIFLE), slotInfo(PISTOL, 12, 48) } })
				world.fire(STATE, snapshot(world, { Seq = 2, Slots = { slotInfo(RIFLE) } }))
				world.step(0.05)
				expect(world.get("Combat", "Slot2").Visible).toBe(false)
				world.fire(STATE, snapshot(world, { Seq = 3, Equipped = false, Slots = {} }))
				world.step(0.05)
				expect(world.get("Combat", "Name").Text).toBe(t.load("shared/Config/Strings").Combat.NoWeapon)
				expect(world.get("Combat", "Slot1").Visible).toBe(false)
			end
		)

		t.test("슬롯 버튼을 누르면 그 슬롯을 장착한다(PC 마우스 클릭)", function()
			local world = newWorld()
			ready(world, { Slots = { slotInfo(RIFLE), slotInfo(PISTOL, 12, 48) } })
			world.click(world.get("Combat", "Slot2"))
			expect(fired(world, EQUIP)[1].args[1]).toBe(2)
		end)

		t.test("조준선은 연사 퍼짐만큼 벌어지고 시간이 지나면 되돌아온다", function()
			local world = newWorld()
			wall(world)
			ready(world)
			local arm = world.get("Combat", "Top")
			local rest = arm.Position.YOffset
			tap(world, "MouseButton1")
			world.step(0.05)
			expect(arm.Position.YOffset).toBeLessThan(rest) -- 위쪽 팔이 더 위로
			world.step(3)
			expect(arm.Position.YOffset).toBe(rest)
		end)

		t.test(
			"히트 마커: Hit·Head·Kill 색과 수명(HitMarkerLifetime 등), 유효 데미지가 없으면 표시 없음",
			function()
				local world = newWorld()
				ready(world)
				local marker = world.get("Combat", "HitMarker")
				local bar = world.get("Combat", "A")
				expect(marker.Visible).toBe(false)
				local cases = {
					{
						{ Seq = 1, Effective = 10, Killed = false, Head = false },
						"HitMarkerColor",
						Combat.Client.HitMarkerLifetime,
					},
					{
						{ Seq = 2, Effective = 10, Killed = false, Head = true },
						"HeadMarkerColor",
						Combat.Client.HeadHitMarkerLifetime,
					},
					{
						{ Seq = 3, Effective = 10, Killed = true, Head = true },
						"KillMarkerColor",
						Combat.Client.KillMarkerLifetime,
					},
				}
				for _, case in cases do
					world.fire(HIT, case[1])
					world.step(0.02)
					expect(marker.Visible).toBe(true)
					expect(sameColor(bar.BackgroundColor3, Ui.Combat[case[2]])).toBe(true)
					world.step(case[3] - 0.02 + 0.05)
					expect(marker.Visible).toBe(false)
				end
				world.fire(HIT, { Seq = 4, Effective = 0, Killed = false, Head = false })
				world.fire(HIT, "garbage")
				world.step(0.1)
				expect(marker.Visible).toBe(false)
			end
		)

		t.test(
			"아무 변화가 없으면 화면을 다시 그리지 않는다(재장전·마커 같은 움직임이 있을 때만)",
			function()
				local world = newWorld()
				ready(world)
				world.step(0.2)
				local renders = 0
				local view = world.controllers.CombatController.getView()
				local original = view.Render
				view.Render = function(self, vm)
					renders += 1
					return original(self, vm)
				end
				world.step(1)
				expect(renders).toBe(0)
				world.fire(HIT, { Seq = 1, Effective = 5, Killed = false, Head = false })
				world.step(1)
				expect(renders).toBeGreaterThan(0)
				local afterMarker = renders
				world.step(1)
				expect(renders).toBe(afterMarker) -- 마커가 사라진 뒤에는 다시 멈춘다
			end
		)
	end)

	t.describe("로컬 사격 이펙트 · 타인의 Combat.Fx · 시각 반동", function()
		local function fxParts(world)
			local folder = world.workspace:FindFirstChild(Names.Folder.CombatFx)
			return if folder ~= nil then folder:GetChildren() else {}
		end

		t.test("내가 쏘면 총구 섬광 + 탄도 선이 생기고 수명이 지나면 사라진다", function()
			local world = newWorld()
			wall(world)
			ready(world)
			expect(#fxParts(world)).toBe(0)
			tap(world, "MouseButton1")
			expect(#fxParts(world)).toBe(2)
			world.step(Combat.Fx.TracerLifetime + 0.05)
			expect(#fxParts(world)).toBe(0)
		end)

		t.test(
			"탄도 선은 총구에서 맞은 점까지(사거리 안), 사거리 밖이면 사거리 끝까지",
			function()
				local world = newWorld()
				wall(world, -50)
				ready(world)
				tap(world, "MouseButton1")
				local tracer
				for _, part in fxParts(world) do
					if part.Size.Z > 1 then
						tracer = part
					end
				end
				local toWall = (Vector3.new(0, 10, -49.5) - Vector3.new(0.4, 6.3, -1.0)).Magnitude
				expect(tracer.Size.Z).toBeNear(toWall, 1e-6)

				local far = newWorld()
				ready(far) -- 벽 없음: 목표는 AimMaxDistance 지점 → 소총 사거리(600) 끝까지
				tap(far, "MouseButton1")
				for _, part in fxParts(far) do
					if part.Size.Z > 1 then
						expect(part.Size.Z).toBeNear(t.load("shared/Config/Weapons")[RIFLE].Range, 1e-6)
					end
				end
			end
		)

		t.test(
			"타인의 Combat.Fx: 섬광 + 끝점마다 탄도 선(MaxEnds 까지). 내 것·형식 오류는 무시",
			function()
				local world = newWorld()
				ready(world)
				local ends = {}
				for index = 1, Combat.Fx.MaxEnds + 3 do
					table.insert(ends, Vector3.new(index, 5, -30))
				end
				world.fire(FX, { Shooter = 2, Weapon = RIFLE, Origin = Vector3.new(0, 5, -10), Ends = ends })
				expect(#fxParts(world)).toBe(1 + Combat.Fx.MaxEnds)
				world.step(1)
				expect(#fxParts(world)).toBe(0)
				world.fire(
					FX,
					{ Shooter = 1, Weapon = RIFLE, Origin = Vector3.new(0, 5, -10), Ends = { Vector3.new(1, 1, 1) } }
				)
				world.fire(FX, { Shooter = 2, Weapon = RIFLE, Origin = "x", Ends = {} })
				world.fire(FX, { Shooter = 2, Weapon = RIFLE, Origin = Vector3.new(0, 5, -10), Ends = "x" })
				world.fire(FX, 5)
				expect(#fxParts(world)).toBe(0)
			end
		)

		t.test(
			"시각 반동: 발사 때 카메라를 위로 튕기고 RecoilRecoverPerSecond 로 돌아오며, 끝나면 렌더 연결을 푼다",
			function()
				local world = newWorld()
				wall(world)
				ready(world)
				-- 기본 카메라 스크립트 흉내: 매 프레임 카메라를 원래 자세로 되돌린다(Camera 우선순위 200)
				local base = world.camera.CFrame
				world.runSource([[
				local RunService = game:GetService("RunService")
				return function(base)
					RunService:BindToRenderStep("TestCamera", 200, function()
						workspace.CurrentCamera.CFrame = base
					end)
				end
			]])(base)
				local cfg = t.load("shared/Config/Weapons")[RIFLE]
				expect(world.renderBindCount()).toBe(1) -- 시험용 카메라만
				tap(world, "MouseButton1")
				expect(world.renderBindCount()).toBe(2)
				world.step(0.1)
				local pitch = math.asin(world.camera.CFrame.LookVector.Y)
				expect(pitch).toBeNear(math.rad(cfg.RecoilPitch), 1e-6) -- 카메라 갱신 뒤에 덧씌워진다
				world.step(0.1)
				expect(math.asin(world.camera.CFrame.LookVector.Y)).toBeNear(
					math.rad(cfg.RecoilPitch - cfg.RecoilRecoverPerSecond * 0.1),
					1e-6
				)
				world.step(1)
				expect(world.renderBindCount()).toBe(1)
				expect(math.asin(world.camera.CFrame.LookVector.Y)).toBeNear(0, 1e-9)
			end
		)

		t.test("RecoilEnabled = false 면 카메라를 건드리지 않는다", function()
			local world = newWorld({
				config = function(config)
					config.Combat.Client.RecoilEnabled = false
				end,
			})
			wall(world)
			ready(world)
			tap(world, "MouseButton1")
			expect(world.renderBindCount()).toBe(0)
		end)
	end)

	t.describe("모바일: 터치 버튼·배율·배치", function()
		local PHONE = { 844, 390 }

		local function button(world, name)
			return world.get("Combat", name)
		end

		t.test("PC 에서는 터치 버튼이 보이지 않고 UIScale 은 PC 배율", function()
			local world = newWorld()
			ready(world)
			expect(world.get("Combat", "UIScale").Scale).toBe(Platform.Pc.UiScale)
			for _, name in { "FireButton", "ReloadButton", "SwitchButton" } do
				expect(button(world, name).Visible).toBe(false)
			end
		end)

		t.test(
			"모바일: UIScale = Platform.Mobile.UiScale, 터치 버튼 3개가 보이고 높이 100px 이상",
			function()
				local world = newWorld({ touchOnly = true, screen = PHONE })
				ready(world)
				expect(world.get("Combat", "UIScale").Scale).toBe(Platform.Mobile.UiScale)
				for _, name in { "FireButton", "ReloadButton", "SwitchButton" } do
					expect(button(world, name).Visible).toBe(true)
					expect(button(world, name).Size.YOffset).toBeGreaterThanOrEqual(100)
					expect(button(world, name).Active).toBe(true)
				end
			end
		)

		t.test(
			"키보드만 붙은 터치 기기(마우스 없음)는 터치 버튼을 유지하고, 마우스도 있으면 PC 조작",
			function()
				local world = newWorld({ touchOnly = true, screen = PHONE })
				ready(world)
				world.uis.KeyboardEnabled = true -- 블루투스 키보드 연결(마우스는 없음)
				world.step(0.05)
				expect(world.get("Combat", "UIScale").Scale).toBe(Platform.Mobile.UiScale)
				for _, name in { "FireButton", "ReloadButton", "SwitchButton" } do
					expect(button(world, name).Visible).toBe(true)
				end
				world.uis.MouseEnabled = true -- 마우스(트랙패드)까지 연결: 마우스 왼쪽으로 쏠 수 있다
				world.step(0.05)
				expect(world.get("Combat", "UIScale").Scale).toBe(Platform.Pc.UiScale)
				for _, name in { "FireButton", "ReloadButton", "SwitchButton" } do
					expect(button(world, name).Visible).toBe(false)
				end
			end
		)

		t.test(
			"배치는 CombatUiState 가 계산한 값(UIScale 적용 전 px = 실제 / 배율)을 그대로 쓴다",
			function()
				local world = newWorld({ touchOnly = true, screen = PHONE })
				ready(world)
				local scale = Platform.Mobile.UiScale
				local screen = { w = PHONE[1] / scale, h = PHONE[2] / scale }
				local avoid = avoidRects(screen)
				local buttons = CombatUiState.touchLayout(Ui.Combat, screen, avoid)
				local layout = CombatUiState.hudLayout(Ui.Combat, screen, true, 1, avoid)
				for name, rect in
					{
						FireButton = buttons.Fire,
						ReloadButton = buttons.Reload,
						SwitchButton = buttons.Switch,
						Ammo = layout.Ammo,
					}
				do
					local frame = button(world, name)
					expect(frame.Position.XOffset).toBeNear(rect.x, 1e-9)
					expect(frame.Position.YOffset).toBeNear(rect.y, 1e-9)
					expect(frame.Size.XOffset).toBeNear(rect.w, 1e-9)
					expect(frame.Size.YOffset).toBeNear(rect.h, 1e-9)
				end
				-- 화면이 바뀌면(회전 등) 다시 배치한다
				world.setViewport(390, 844)
				world.step(0.05)
				local portraitScreen = { w = 390 / scale, h = 844 / scale }
				local portrait = CombatUiState.touchLayout(Ui.Combat, portraitScreen, avoidRects(portraitScreen))
				expect(button(world, "FireButton").Position.XOffset).toBeNear(portrait.Fire.x, 1e-9)
				expect(button(world, "FireButton").Position.YOffset).toBeNear(portrait.Fire.y, 1e-9)
			end
		)

		t.test("조준선·히트 마커는 화면 정중앙(안전 영역 없이 ScreenInsets.None)", function()
			local world = newWorld({ screen = { 1280, 720 } })
			ready(world)
			local gui = world.gui("Combat")
			expect(gui.ScreenInsets).toBe("ScreenInsets.None")
			local crosshair = world.get("Combat", "Crosshair")
			expect(crosshair.Position.XOffset + crosshair.Size.XOffset / 2).toBeNear(640, 1e-9)
			expect(crosshair.Position.YOffset + crosshair.Size.YOffset / 2).toBeNear(360, 1e-9)
		end)

		t.test(
			"ScreenGui: ResetOnSpawn = false, DisplayOrder = Config.Ui.Combat.DisplayOrder, 죽고 다시 살아도 같은 화면",
			function()
				local world = newWorld()
				ready(world)
				local gui = world.gui("Combat")
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(Ui.Combat.DisplayOrder)
				world.setAlive(false)
				world.setAlive(true)
				world.step(0.1)
				expect(world.gui("Combat") == gui).toBe(true)
				expect(world.isDestroyed(gui)).toBe(false)
			end
		)

		t.test("발사 버튼 신호: 누르고 있는 동안 연사(Auto), 떼면 멈춘다", function()
			local world = newWorld({ touchOnly = true, screen = PHONE })
			wall(world)
			ready(world)
			local view = world.controllers.CombatController.getView()
			view.FirePressed:Fire()
			world.step(0.5, TICK)
			view.FireReleased:Fire()
			local count = #fired(world)
			expect(count).toBeGreaterThanOrEqual(5)
			world.step(0.5, TICK)
			expect(#fired(world)).toBe(count)
		end)

		t.test("재장전·교체·슬롯 버튼(탭)은 PC 입력과 같은 요청을 보낸다", function()
			local world = newWorld({ touchOnly = true, screen = PHONE })
			ready(world, { Slots = { slotInfo(RIFLE, 10, 120), slotInfo(PISTOL, 12, 48), slotInfo(SMG, 30, 120) } })
			world.click(button(world, "ReloadButton"))
			expect(fired(world, RELOAD)[1].args[1]).toBe(1)
			world.click(button(world, "SwitchButton")) -- 교체 = 다음 슬롯
			expect(fired(world, EQUIP)[1].args[1]).toBe(2)
			world.click(button(world, "Slot3"))
			expect(fired(world, EQUIP)[2].args[1]).toBe(3)
		end)

		t.test("살아 있지 않거나 채팅 중이면 터치 버튼 신호도 무시", function()
			local world = newWorld({ touchOnly = true, screen = PHONE })
			wall(world)
			ready(world, { Slots = { slotInfo(RIFLE, 10, 120), slotInfo(PISTOL, 12, 48) } })
			world.setAlive(false)
			local view = world.controllers.CombatController.getView()
			view.FirePressed:Fire()
			view.ReloadPressed:Fire()
			view.SwitchPressed:Fire()
			view.SlotPressed:Fire(2)
			world.step(0.3, TICK)
			expect(#fired(world, FIRE) + #fired(world, RELOAD) + #fired(world, EQUIP)).toBe(0)
		end)

		t.test(
			"발사 버튼 누르기 해석: 포인터 입력만, 같은 입력이 끝날 때 한 번 FireReleased, 다른 손가락은 무시",
			function()
				local world = newWorld({ touchOnly = true, screen = PHONE })
				ready(world)
				local view = world.controllers.CombatController.getView()
				local events = {}
				view.FirePressed:Connect(function()
					table.insert(events, "press")
				end)
				view.FireReleased:Connect(function()
					table.insert(events, "release")
				end)
				local touchType = world.runSource("return Enum.UserInputType.Touch")
				local keyboardType = world.runSource("return Enum.UserInputType.Keyboard")
				local finger1, finger2 = { UserInputType = touchType }, { UserInputType = touchType }
				view:FireInputBegan({ UserInputType = keyboardType }) -- 키보드는 무시
				view:FireInputBegan(finger1)
				view:FireInputBegan(finger2) -- 이미 누르는 중
				view:FireInputEnded(finger2) -- 다른 손가락
				expect(events).toEqual({ "press" })
				view:FireInputEnded(finger1)
				view:FireInputEnded(finger1)
				expect(events).toEqual({ "press", "release" })
			end
		)

		t.test("눌려 있던 발사 버튼은 HUD 가 숨겨지면(죽음) 끝난다", function()
			local world = newWorld({ touchOnly = true, screen = PHONE })
			ready(world)
			local view = world.controllers.CombatController.getView()
			local released = 0
			view.FireReleased:Connect(function()
				released += 1
			end)
			view:FireInputBegan({ UserInputType = world.runSource("return Enum.UserInputType.Touch") })
			world.setAlive(false)
			world.step(0.1)
			expect(released).toBe(1)
		end)
	end)

	t.describe("수명주기: 첫 스냅샷 재시도 · 연결 수 · 정리", function()
		t.test(
			"Start: 서버 준비 전(nil)이면 StateRetrySeconds 간격으로 다시 묻고, 받으면 멈춘다",
			function()
				local world
				local calls = 0
				world = newWorld({
					getState = function()
						calls += 1
						if calls <= 2 then
							return nil
						end
						return snapshot(world)
					end,
				})
				expect(calls).toBe(1)
				world.step(Combat.Client.StateRetrySeconds + 0.1)
				expect(calls).toBe(2)
				world.step(Combat.Client.StateRetrySeconds)
				expect(calls).toBe(3)
				world.step(0.6)
				expect(ammoText(world)).toBe("30 / 120")
				world.step(20)
				expect(calls).toBe(3)
				expect(world.pendingTimers()).toBe(0)
			end
		)

		t.test(
			"서버가 오류를 내도 재시도를 멈추지 않는다. 이벤트로 먼저 받으면 재시도를 멈춘다",
			function()
				local calls = 0
				local world = newWorld({
					getState = function()
						calls += 1
						error("서버 준비 전")
					end,
				})
				world.step(Combat.Client.StateRetrySeconds * 2 + 0.2)
				expect(calls).toBe(3)
				world.fire(STATE, snapshot(world))
				world.step(20)
				expect(calls).toBe(3)
			end
		)

		t.test("서버가 아예 응답하지 않아도(대기) 입력·이벤트 처리는 계속된다", function()
			local world = newWorld({
				getState = function()
					coroutine.yield(ClientWorld.PENDING)
				end,
			})
			wall(world)
			ready(world)
			tap(world, "MouseButton1")
			expect(#fired(world)).toBe(1)
		end)

		t.test("PlayerGui 가 늦게 생기면 Start 가 기다렸다가 화면을 만든다", function()
			local world = ClientWorld.new({ controllers = { "CombatController" }, noPlayerGui = true })
			world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
			world.server[GET_STATE] = function()
				return nil
			end
			world.boot()
			expect(world.gui("Combat")).toBeNil()
			world.playerGui.Parent = world.player
			world.step(0.5)
			expect(world.gui("Combat") ~= nil).toBe(true)
		end)

		t.test(
			"Heartbeat 연결은 하나 이하, 렌더 연결은 반동 중에만, 대기 중인 예약은 없다",
			function()
				local world = newWorld()
				wall(world)
				ready(world)
				expect(world.heartbeatCount()).toBeLessThanOrEqual(1)
				expect(world.renderBindCount()).toBe(0)
				tap(world, "MouseButton1")
				expect(world.heartbeatCount()).toBeLessThanOrEqual(1)
				world.step(2)
				expect(world.renderBindCount()).toBe(0)
				expect(world.pendingTimers()).toBe(0)
			end
		)

		t.test(
			"정리: 플레이어가 사라지면 화면·Fx 폴더·연결·반동 바인딩이 모두 없어진다",
			function()
				local world = newWorld()
				wall(world)
				ready(world)
				tap(world, "MouseButton1") -- Fx 와 반동 바인딩을 살려 둔다
				local gui = world.gui("Combat")
				world.player:Destroy()
				world.flush()
				expect(world.isDestroyed(gui)).toBe(true)
				expect(world.gui("Combat")).toBeNil()
				expect(world.workspace:FindFirstChild(Names.Folder.CombatFx)).toBeNil()
				expect(world.heartbeatCount()).toBe(0)
				expect(world.renderBindCount()).toBe(0)
				expect(world.pendingTimers()).toBe(0)
				expect(world.uis.InputBegan:Count()).toBe(0)
				expect(world.uis.InputEnded:Count()).toBe(0)
				expect(world.uis.InputChanged:Count()).toBe(0)
				local before = #fired(world)
				world.step(0.5)
				tap(world, "MouseButton1")
				expect(#fired(world)).toBe(before)
				expect(world.errors).toEqual({})
			end
		)

		t.test("실행 중 오류가 없다(가짜 스레드 오류·경고 없음)", function()
			local world = newWorld({ touchOnly = true, screen = { 844, 390 } })
			wall(world)
			ready(world, { Slots = { slotInfo(RIFLE), slotInfo(PISTOL, 12, 48) } })
			world.input.press("MouseButton1")
			world.step(1, TICK)
			world.input.release("MouseButton1")
			tap(world, "R")
			world.input.scroll(-1)
			world.fire(HIT, { Seq = 1, Effective = 5, Killed = true, Head = false })
			world.step(2)
			expect(world.errors).toEqual({})
			expect(world.warns).toEqual({})
		end)
	end)

	t.describe("CombatFx 단독: 파트 속성·수명·MaxLiveParts 재사용·정리", function()
		local FxConfig = Combat.Fx

		local function newFx(config)
			local world = ClientWorld.new({ config = config })
			local fx = world.loadClient("Ui/CombatFx").new({ Config = world.config })
			local function parts()
				local folder = world.workspace:FindFirstChild(Names.Folder.CombatFx)
				return if folder ~= nil then folder:GetChildren() else {}
			end
			return world, fx, parts
		end

		t.test(
			"섬광: FlashSize 정육면체가 그 위치에, 충돌·질의·접촉 없는 고정 파트, FlashLifetime 뒤 사라짐",
			function()
				local world, fx, parts = newFx()
				fx:Flash(Vector3.new(1, 2, 3))
				local list = parts()
				expect(#list).toBe(1)
				local part = list[1]
				near(part.CFrame.Position, 1, 2, 3)
				near(part.Size, FxConfig.FlashSize, FxConfig.FlashSize, FxConfig.FlashSize)
				expect(part.Anchored).toBe(true)
				expect(part.CanCollide).toBe(false)
				expect(part.CanQuery).toBe(false)
				expect(part.CanTouch).toBe(false)
				expect(sameColor(part.Color, FxConfig.FlashColor)).toBe(true)
				world.step(FxConfig.FlashLifetime - 0.02, TICK)
				expect(#parts()).toBe(1)
				world.step(0.04, TICK)
				expect(#parts()).toBe(0)
				expect(world.isDestroyed(part)).toBe(true)
			end
		)

		t.test(
			"탄도 선: from→to 중점·길이·방향, 폭 TracerWidth, TracerLifetime 뒤 사라짐. 길이 0·잘못된 값은 무시",
			function()
				local world, fx, parts = newFx()
				fx:Tracer(Vector3.new(0, 5, 0), Vector3.new(0, 5, -10))
				local part = parts()[1]
				near(part.CFrame.Position, 0, 5, -5)
				near(part.Size, FxConfig.TracerWidth, FxConfig.TracerWidth, 10)
				near(part.CFrame.LookVector, 0, 0, -1)
				expect(sameColor(part.Color, FxConfig.TracerColor)).toBe(true)
				fx:Tracer(Vector3.new(1, 1, 1), Vector3.new(1, 1, 1))
				fx:Tracer("x", Vector3.new(0, 0, 0))
				fx:Tracer(Vector3.new(0, 0, 0), Vector3.new(0 / 0, 0, 0))
				fx:Flash(nil)
				expect(#parts()).toBe(1)
				world.step(FxConfig.TracerLifetime + 0.02, TICK)
				expect(#parts()).toBe(0)
			end
		)

		t.test("비스듬한 탄도 선도 from 에서 to 방향을 바라본다", function()
			local _, fx, parts = newFx()
			local from, target = Vector3.new(2, 3, 4), Vector3.new(-20, 10, 40)
			fx:Tracer(from, target)
			local part = parts()[1]
			local direction = (target - from).Unit
			near(part.CFrame.LookVector, direction.X, direction.Y, direction.Z, 1e-6)
			near(part.CFrame.Position, (from.X + target.X) / 2, (from.Y + target.Y) / 2, (from.Z + target.Z) / 2, 1e-6)
		end)

		t.test(
			"MaxLiveParts: 넘으면 가장 오래된 파트를 거둬서 다시 쓰고 예약도 갈아탄다",
			function()
				local world, fx, parts = newFx(function(config)
					config.Combat.Fx.MaxLiveParts = 3
				end)
				for index = 1, 3 do
					fx:Flash(Vector3.new(index, 0, 0))
				end
				local first = parts()[1]
				expect(world.pendingTimers()).toBe(3)
				fx:Flash(Vector3.new(9, 0, 0))
				fx:Flash(Vector3.new(10, 0, 0))
				expect(#parts()).toBe(3)
				expect(fx:LiveCount()).toBe(3)
				expect(world.pendingTimers()).toBe(3) -- 거둔 파트의 낡은 예약은 취소됐다
				expect(world.isDestroyed(first)).toBe(false)
				expect(first.CFrame.Position.X == 1).toBe(false) -- 첫 파트가 새 위치로 재사용됨
				world.step(FxConfig.FlashLifetime + 0.05, TICK)
				expect(#parts()).toBe(0)
				expect(world.pendingTimers()).toBe(0)
			end
		)

		t.test(
			"Heartbeat 연결을 만들지 않고, Destroy 하면 파트·폴더·예약이 모두 없어진다",
			function()
				local world, fx, parts = newFx()
				fx:Flash(Vector3.new(0, 0, 0))
				fx:Tracer(Vector3.new(0, 0, 0), Vector3.new(0, 0, -5))
				expect(world.heartbeatCount()).toBe(0)
				local folder = world.workspace:FindFirstChild(Names.Folder.CombatFx)
				fx:Destroy()
				fx:Destroy()
				expect(world.isDestroyed(folder)).toBe(true)
				expect(world.workspace:FindFirstChild(Names.Folder.CombatFx)).toBeNil()
				expect(world.pendingTimers()).toBe(0)
				fx:Flash(Vector3.new(0, 0, 0)) -- 파괴 뒤 호출은 무시
				expect(#parts()).toBe(0)
				expect(world.errors).toEqual({})
			end
		)

		t.test(
			"같은 이름의 낡은 폴더가 있으면 정리하고 새로 만든다. 설정이 이상하면 만들 때 오류",
			function()
				local world = ClientWorld.new({})
				local stale = world.newInstance("Folder")
				stale.Name = Names.Folder.CombatFx
				stale.Parent = world.workspace
				local Fx = world.loadClient("Ui/CombatFx")
				Fx.new({ Config = world.config })
				expect(world.isDestroyed(stale)).toBe(true)
				expect(world.workspace:FindFirstChild(Names.Folder.CombatFx) ~= nil).toBe(true)
				world.config.Combat.Fx.MaxLiveParts = 0
				expect(function()
					Fx.new({ Config = world.config })
				end).toThrow("MaxLiveParts")
			end
		)
	end)
end
