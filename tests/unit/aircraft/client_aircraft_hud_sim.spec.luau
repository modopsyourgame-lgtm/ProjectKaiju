--!nonstrict
-- 6c단계 항공 HUD(Ui/AircraftHudView + Controllers/AircraftController) 시뮬레이션 스펙. 계약: docs/stages/stage-6c.md §3.4·§3.8·§9.2, 결정 D-161·D-167.
-- 사양: "PC 와 모바일 모두 지원." "서버 권한"(하차 요청은 인자 없는 Vehicle.Exit 뿐, 서버가 좌석을 다시 확인한다). 진짜 View·컨트롤러·순수 규칙(AircraftHudState)을 ClientWorld(opts.aircraft)의 가짜 세계에서 실행한다.
-- 확인하는 것: 항공기 운전석에서만 보임(승객석·지상 차량·내림은 숨김)·고도/속도/지상·비행/고도 한계 문구·갱신 주기·운전 중에만 Heartbeat 하나·PC 안내(기종별)·터치 버튼(≥100px, 기종별 글자, 전환은 슬롯 ≥ 2)·
--   터치 눌림 → AircraftDriveController.setTouchLift·전환 → 무기 컨트롤러·`X` 하차 → Vehicle.Exit(인자 없음, 채팅·처리된 입력·지상 차량은 무시)·6a 운전 HUD 의 하차 안내가 `X` 로 바뀜(승객석·지상 차량은 그대로)·
--   ResetOnSpawn=false·표시 순서·모바일 배율·실제 배치 = 순수 배치(AircraftHudState.layout + 다른 HUD 를 avoid 로)·정리.
-- 확인하지 못하는 것: 실제 렌더링(색·글자·겹침)·실제 터치·실제 엔진의 하차 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

local HudCtx = require("../hud/hudctx")

return function(t)
	local HudConfig = t.load("shared/Config/Hud")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local AircraftConfig = t.load("shared/Config/Aircraft")
	local MapConfig = t.load("shared/Config/Map")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")
	local AircraftHudState = t.load("shared/Logic/AircraftHudState")

	local GUI = "AircraftHud"
	local FIGHTER, HELI, TANK = "Mil_Fighter_T1", "Mil_Heli_T1", "Mil_Tank_T1"
	local EXIT = Names.Remote.VehicleExit
	local INTERVAL = AircraftConfig.Client.HudRefreshInterval
	local GROUND = MapConfig.GroundY
	local TICK = 0.1
	local AIR = Strings.Aircraft

	-- 항공 컨트롤러가 든 세계 + 내 캐릭터(군인). o.controllers·o.touchOnly·o.screen·o.config
	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = o.controllers or { "AircraftDriveController", "AircraftController", "VehicleController" },
			aircraft = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			config = o.config,
		})
		world.player.UserId = 7
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		world.boot()
		world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 50, 0) })
		return world
	end

	-- 항공기를 놓고 앉는다. o.vehicleId·o.seat(기본 SeatDriver)·o.model(addVehicleModel 옵션)
	local function board(world, o)
		o = o or {}
		local model, seats =
			world.addVehicleModel(o.vehicleId or FIGHTER, o.model or { position = Vector3.new(0, GROUND + 100, 0) })
		world.seatLocal(seats[o.seat or "SeatDriver"])
		return model, seats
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

	local function overlap(a, b)
		local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
		local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
		if width <= 0 or height <= 0 then
			return 0
		end
		return width * height
	end

	local function controller(world)
		return world.controllers.AircraftController
	end

	local function drive(world)
		return world.controllers.AircraftDriveController
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	local function exits(world)
		return world.firedServer(EXIT)
	end

	-- 터치 버튼을 누른다(누른 채로). 돌려주는 값: 입력 객체(떼려면 releaseButton)
	local function hold(world, name)
		return world.pressButton(element(world, name))
	end

	t.describe("보임 조건: 항공기 운전석에서만", function()
		t.test(
			"처음에는 숨김이고 Heartbeat 가 없다. 운전석에 앉으면 보이고(Heartbeat 하나) 내리면 다시 숨는다",
			function()
				local world = buildWorld()
				expect(world.gui(GUI)).never.toBeNil()
				expect(visible(world, "Hud")).toBe(false)
				expect(controller(world).getState().Ticking).toBe(false)
				board(world)
				expect(visible(world, "Hud")).toBe(true)
				expect(controller(world).getState().Ticking).toBe(true)
				expect(controller(world).getState().Driving).toBe(true)
				world.unseatLocal()
				expect(visible(world, "Hud")).toBe(false)
				expect(controller(world).getState().Ticking).toBe(false)
				noProblems(world)
			end
		)

		t.test(
			"승객석·지상 차량 운전석·Tag.Vehicle 없는 좌석에서는 보이지 않고 Heartbeat 도 없다",
			function()
				local world = buildWorld()
				board(world, { vehicleId = HELI, seat = "SeatP1" })
				expect(visible(world, "Hud")).toBe(false)
				expect(controller(world).getState().Ticking).toBe(false)
				local _, tankSeats = world.addVehicleModel(TANK, { position = Vector3.new(60, 10, 0) })
				world.seatLocal(tankSeats.SeatDriver)
				expect(visible(world, "Hud")).toBe(false)
				local _, untagged =
					world.addVehicleModel(FIGHTER, { position = Vector3.new(120, 10, 0), tagged = false })
				world.seatLocal(untagged.SeatDriver)
				expect(visible(world, "Hud")).toBe(false)
				expect(controller(world).getState().Ticking).toBe(false)
			end
		)

		t.test(
			"고도·대기 속도 문구는 조종 계산값을 반올림해서 보이고 갱신 주기(HudRefreshInterval)마다 바뀐다",
			function()
				local world = buildWorld()
				local model = board(world)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
				world.step(TICK)
				-- 몸체 바닥 높이 = 120 - 1.5 - GroundY = 98.5 → 반올림 99
				local scale = VehicleConfig.Client.SpeedDisplayScale
				expect(element(world, "Status").Text).toBe(string.format(AIR.Status, 99, 150 * scale))
				expect(element(world, "State").Text).toBe(AIR.StateAir .. AIR.GearDown)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -100))
				world.step(INTERVAL / 2)
				expect(element(world, "Status").Text).toBe(string.format(AIR.Status, 99, 150 * scale)) -- 아직 간격 전
				world.step(INTERVAL / 2)
				expect(element(world, "Status").Text).toBe(string.format(AIR.Status, 99, 100 * scale))
			end
		)

		t.test(
			"지상이면 '지상', 고도 한계(MaxHeight - WarnMargin) 이상이면 경고 문구·경고 색",
			function()
				local world = buildWorld()
				world.setGround(GROUND)
				local _, _ = board(world, { model = { position = Vector3.new(0, GROUND + 2.5, 0) } })
				world.step(TICK)
				expect(element(world, "State").Text).toBe(AIR.StateGround .. AIR.GearDown)
				local normalColor = element(world, "State").TextColor3
				local high = buildWorld()
				local altitude = AircraftConfig.Altitude.MaxHeight - AircraftConfig.Altitude.WarnMargin
				board(high, { model = { position = Vector3.new(0, GROUND + altitude + 1.5, 0) } })
				high.step(TICK)
				expect(element(high, "State").Text).toBe(AIR.CeilingWarning)
				expect(element(high, "State").TextColor3).never.toBe(normalColor)
			end
		)
	end)

	t.describe("PC 안내와 터치 버튼(기종별)", function()
		local function keys(rotary)
			local k = AircraftConfig.Client.Keys
			local fighter = AircraftConfig.Fighter.Keys
			local names = AIR.KeyNames
			local function label(key)
				return names[key] or key
			end
			return if rotary then "Shift" else label(fighter.NoseUp[1]),
				if rotary then "Ctrl" else label(fighter.NoseDown[1]),
				label(k.Exit),
				label(k.Slot[1]),
				label(k.Slot[2])
		end

		t.test(
			"PC: 안내 알약이 보이고(전투기·헬기 문구가 다르다) 터치 버튼은 없다",
			function()
				for _, case in
					{
						{ FIGHTER, AIR.HintFighterKeyboard },
						{ "Mil_Bomber_T1", AIR.HintBomberKeyboard }, -- D-371: 폭격기는 키가 같고 안내만 다르다
						{ HELI, AIR.HintRotary },
					}
				do
					local world = buildWorld()
					board(world, { vehicleId = case[1] })
					expect(visible(world, "Hint")).toBe(true)
					expect(element(world, "Hint").Text).toBe(string.format(case[2], keys(case[1] == HELI)))
					for _, name in { "UpButton", "DownButton", "SwitchButton" } do
						expect(visible(world, name)).toBe(false)
					end
				end
			end
		)

		t.test(
			"터치: 고정익 상승·하강과 공통 전환 버튼, 헬기는 별도 두 스틱을 사용한다",
			function()
				for _, case in
					{
						{ FIGHTER, AIR.UpFixedWing, AIR.DownFixedWing },
						{ HELI, AIR.UpRotary, AIR.DownRotary },
					}
				do
					local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
					board(world, { vehicleId = case[1] })
					expect(visible(world, "Hint")).toBe(false)
					expect(element(world, "UpButton").Text).toBe(case[2])
					expect(element(world, "DownButton").Text).toBe(case[3])
					expect(element(world, "SwitchButton").Text).toBe(AIR.SwitchButton)
					for _, name in { "UpButton", "DownButton", "SwitchButton" } do
						expect(visible(world, name)).toBe(case[1] == FIGHTER or name == "SwitchButton")
						expect(element(world, name).Active).toBe(true)
						local rect = rectOf(element(world, name))
						expect(rect.w >= HudConfig.MinButtonPx and rect.h >= HudConfig.MinButtonPx).toBe(true)
					end
				end
			end
		)
	end)

	t.test("전투기 G는 기어를 전환하고 휠로 무기 슬롯을 순환한다", function()
		local world = buildWorld()
		local cycles = {}
		world.controllers.VehicleWeaponController = {
			cycleSlot = function(step)
				table.insert(cycles, step)
			end,
		}
		board(world)
		world.input.tap("G")
		world.input.tap("Q")
		world.input.tap("E")
		world.input.scroll(1)
		world.input.scroll(-1)
		world.input.scroll(1, true)
		world.player:SetAttribute("DevToolsInputActive", true)
		world.input.tap("G")
		world.input.scroll(1)
		expect(#world.firedServer(Names.Remote.VehicleGear)).toBe(1)
		expect(cycles).toEqual({ 1, -1 })
		noProblems(world)
	end)

	t.describe("터치 버튼 → 조종·무기 전환", function()
		t.test(
			"상승 버튼은 누르는 동안 setTouchLift(+1), 하강은 -1, 둘 다 누르면 0, 떼면 풀린다",
			function()
				local world = buildWorld({ touchOnly = true })
				local model = board(world)
				world.setAssemblyVelocity(model, Vector3.new(0, 0, -150))
				local up = hold(world, "UpButton")
				expect(drive(world).getState().TouchLift).toBe(1)
				expect(controller(world).getState().UpHeld).toBe(true)
				world.step(TICK)
				expect(world.liveInstances("LinearVelocity")[1].VectorVelocity.Y > 0).toBe(true) -- 실제로 기수가 올라간다
				local down = hold(world, "DownButton")
				expect(drive(world).getState().TouchLift).toBe(0)
				world.releaseButton(element(world, "UpButton"), up)
				expect(drive(world).getState().TouchLift).toBe(-1)
				world.releaseButton(element(world, "DownButton"), down)
				expect(drive(world).getState().TouchLift).toBe(0)
				expect(controller(world).getState().DownHeld).toBe(false)
			end
		)

		t.test("누른 채로 내리면(버튼이 사라져도) 눌림은 풀린다", function()
			local world = buildWorld({ touchOnly = true })
			board(world)
			hold(world, "UpButton")
			expect(drive(world).getState().TouchLift).toBe(1)
			world.unseatLocal()
			expect(controller(world).getState().UpHeld).toBe(false)
			expect(drive(world).getState().TouchLift).toBe(0)
		end)

		t.test(
			"전환 버튼은 무기 컨트롤러의 cycleSlot(+1)을 부른다(운전석에서만). 컨트롤러가 없어도 오류가 없다",
			function()
				local world = buildWorld({ touchOnly = true })
				local calls = {}
				world.controllers.VehicleWeaponController = {
					cycleSlot = function(step)
						table.insert(calls, step)
						return 2
					end,
					setActiveSlot = function() end,
				}
				board(world)
				world.tapButton(element(world, "SwitchButton"))
				expect(calls).toEqual({ 1 })
				noProblems(world)
				local bare = buildWorld({ touchOnly = true })
				board(bare)
				bare.tapButton(element(bare, "SwitchButton"))
				noProblems(bare)
			end
		)

		t.test(
			"전환 버튼은 무기 슬롯이 둘인 두 기종에서 보이고, 슬롯 수는 Data/Vehicles 를 따른다",
			function()
				for _, vehicleId in { FIGHTER, HELI } do
					local world = buildWorld({ touchOnly = true })
					board(world, { vehicleId = vehicleId })
					expect(visible(world, "SwitchButton")).toBe(true)
				end
				-- 슬롯이 하나뿐인 표(Data 를 바꾼 가정)에서는 숨김 — 순수 규칙의 몫(aircrafthudstate.spec)이고 여기서는 연결이 슬롯 수를 Data 에서 읽는지만 본다
				local Vehicles = t.load("shared/Data/Vehicles")
				expect(#Vehicles.Info[FIGHTER].Weapons).toBe(2)
				expect(#Vehicles.Info[HELI].Weapons).toBe(2)
			end
		)
	end)

	t.describe("X 하차 → Vehicle.Exit", function()
		t.test(
			"항공기 운전석·승객석에서 X 를 누르면 인자 없이 한 번 보낸다. 다른 키(Space 포함)는 보내지 않는다",
			function()
				local world = buildWorld()
				board(world)
				world.input.tap("X")
				expect(#exits(world)).toBe(1)
				expect(exits(world)[1].args.n).toBe(0)
				world.input.tap("Space")
				world.input.tap("Z")
				expect(#exits(world)).toBe(1)
				local passenger = buildWorld()
				board(passenger, { vehicleId = HELI, seat = "SeatP1" })
				passenger.input.tap("X")
				expect(#exits(passenger)).toBe(1)
			end
		)

		t.test(
			"처리된 입력(gameProcessed)·채팅 중·앉아 있지 않음·지상 차량이면 무시한다",
			function()
				local world = buildWorld()
				world.input.tap("X")
				expect(#exits(world)).toBe(0) -- 앉지 않음
				board(world)
				world.input.tap("X", true)
				expect(#exits(world)).toBe(0) -- 다른 UI 가 처리한 입력
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.input.tap("X")
				expect(#exits(world)).toBe(0) -- 채팅 중
				world.input.focusTextBox(nil)
				world.unseatLocal()
				local _, tankSeats = world.addVehicleModel(TANK, { position = Vector3.new(60, 10, 0) })
				world.seatLocal(tankSeats.SeatDriver)
				world.input.tap("X")
				expect(#exits(world)).toBe(0) -- 지상 차량은 6a 그대로(Space)
			end
		)
	end)

	t.describe("6a 운전 HUD 의 하차 안내", function()
		local function hint(world)
			return world.get("VehicleHud", "Hint").Text
		end

		t.test(
			"항공기 운전석이면 [X] 하차, 승객석·지상 차량이면 6a 그대로 [Space] 하차",
			function()
				local world = buildWorld()
				local _, seats = board(world)
				expect(hint(world)).toBe(string.format(Strings.Vehicle.HintPc, AircraftConfig.Client.Keys.Exit))
				world.seatLocal(seats.SeatDriver) -- 같은 좌석(변화 없음)
				expect(hint(world)).toBe(string.format(Strings.Vehicle.HintPc, "X"))
				local _, heliSeats = world.addVehicleModel(HELI, { position = Vector3.new(60, GROUND + 100, 0) })
				world.seatLocal(heliSeats.SeatP1)
				expect(hint(world)).toBe(string.format(Strings.Vehicle.HintPc, "Space"))
				local _, tankSeats = world.addVehicleModel(TANK, { position = Vector3.new(120, 10, 0) })
				world.seatLocal(tankSeats.SeatDriver)
				expect(hint(world)).toBe(string.format(Strings.Vehicle.HintPc, "Space"))
			end
		)
	end)

	t.describe("화면 구성: ResetOnSpawn·표시 순서·모바일 배율·정리", function()
		t.test(
			"ResetOnSpawn=false·표시 순서·입력을 막지 않는 틀. 캐릭터가 바뀌어도 같은 화면이 남는다",
			function()
				local world = buildWorld()
				local gui = world.gui(GUI)
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(Ui.AircraftHud.DisplayOrder)
				expect(element(world, "Hud").Active).toBe(false)
				world.addLocalHuman({ faction = "Military" })
				expect(world.gui(GUI)).toBe(gui)
				expect(world.isDestroyed(gui)).toBe(false)
			end
		)

		t.test("UIScale: PC 는 Platform.Pc, 모바일은 Platform.Mobile 배율", function()
			local pc = buildWorld()
			expect(pc.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Pc.UiScale)
			local mobile = buildWorld({ touchOnly = true })
			expect(mobile.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
			expect(element(mobile, "Hud").Size.XScale).toBeNear(1 / Platform.Mobile.UiScale, 1e-9)
		end)

		t.test(
			"PlayerGui 가 늦게 생기면 Start 가 기다렸다가 만든다(Init 은 대기하지 않는다)",
			function()
				local world = ClientWorld.new({
					controllers = { "AircraftDriveController", "AircraftController" },
					aircraft = true,
					noPlayerGui = true,
				})
				world.boot()
				expect(world.playerGui:FindFirstChild(GUI)).toBeNil()
				world.playerGui.Parent = world.player
				world.step(0.5)
				expect(world.gui(GUI)).never.toBeNil()
			end
		)

		t.test(
			"낡은 AircraftHud 가 남아 있으면 정리하고 새로 붙인다. 플레이어가 사라지면 화면·Heartbeat 가 정리된다",
			function()
				local world = ClientWorld.new({ controllers = { "AircraftController" }, aircraft = true })
				local stale = world.newInstance("ScreenGui")
				stale.Name = GUI
				stale.Parent = world.playerGui
				world.boot()
				expect(world.isDestroyed(stale)).toBe(true)
				local gui = world.gui(GUI)
				world.player:Destroy()
				expect(world.isDestroyed(gui)).toBe(true)
				expect(world.heartbeatCount()).toBe(0)
			end
		)
	end)

	t.describe(
		"배치: 실제 연결 결과 = 순수 배치(AircraftHudState.layout + 다른 HUD 를 avoid 로)",
		function()
			local reserves = { Jump = Ui.Combat.JumpReserve, Thumbstick = Ui.Combat.ThumbstickReserve }

			-- View 가 모으는 avoid 와 같은 것(12단계): HudLayout.vehicleStack 의 UpperAvoid = 고정 HUD + 6a 운전 HUD Status·Exit + 6b 무기 HUD 결과 영역(실제 Config.Hud 의 안전 영역 보정 포함)
			local hudCtx, HudLayout = HudCtx.new(t)
			local function expectedAvoid(screen, isTouch)
				local scale = if isTouch then Platform.Mobile.UiScale else Platform.Pc.UiScale
				return HudLayout.vehicleStack(hudCtx, screen, isTouch, scale).UpperAvoid
			end

			local CASES = {
				{ size = { 360, 640 }, touch = true },
				{ size = { 667, 375 }, touch = true },
				{ size = { 844, 390 }, touch = true },
				{ size = { 932, 430 }, touch = true },
				{ size = { 1280, 720 }, touch = false },
				{ size = { 1920, 1080 }, touch = false },
			}

			t.test(
				"6개 화면: 알약·버튼 위치 = 순수 배치. 터치 버튼은 ≥ MinButtonPx·화면 안·서로·점프/스틱과 겹치지 않는다",
				function()
					for _, case in CASES do
						local size = case.size
						local world = buildWorld({
							controllers = {
								"AircraftDriveController",
								"AircraftController",
								"VehicleController",
								"VehicleWeaponController",
							},
							touchOnly = case.touch,
							screen = size,
						})
						world.setWeaponSnapshot(function()
							return world.weaponSnapshot({ VehicleId = FIGHTER })
						end)
						board(world)
						local scale = if case.touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
						local screen = { w = size[1] / scale, h = size[2] / scale }
						local expected =
							AircraftHudState.layout(Ui, screen, case.touch, reserves, expectedAvoid(screen, case.touch))
						local rects = {}
						for name, key in
							{
								Status = "Status",
								State = "State",
								Hint = "Hint",
								UpButton = "Up",
								DownButton = "Down",
								SwitchButton = "Switch",
							}
						do
							rects[key] = rectOf(element(world, name))
						end
						for _, key in { "Status", "State" } do
							expect(rects[key]).toEqual(expected[key])
						end
						if case.touch then
							for _, key in { "Up", "Down", "Switch" } do
								expect(rects[key]).toEqual(expected[key])
								expect(rects[key].w >= HudConfig.MinButtonPx and rects[key].h >= HudConfig.MinButtonPx).toBe(
									true
								)
								expect(rects[key].x >= 0 and rects[key].y >= 0).toBe(true)
								expect(rects[key].x + rects[key].w <= screen.w + 1e-9).toBe(true)
								expect(rects[key].y + rects[key].h <= screen.h + 1e-9).toBe(true)
								expect(overlap(rects[key], {
									x = screen.w - reserves.Jump[1],
									y = screen.h - reserves.Jump[2],
									w = reserves.Jump[1],
									h = reserves.Jump[2],
								})).toBe(0)
								expect(overlap(rects[key], {
									x = 0,
									y = screen.h - reserves.Thumbstick[2],
									w = reserves.Thumbstick[1],
									h = reserves.Thumbstick[2],
								})).toBe(0)
							end
							expect(
								overlap(rects.Up, rects.Down)
									+ overlap(rects.Up, rects.Switch)
									+ overlap(rects.Down, rects.Switch)
							).toBe(0)
						else
							expect(rects.Hint).toEqual(expected.Hint)
						end
						noProblems(world)
					end
				end
			)

			-- 12단계: 허용 표 없음 — 실제 6b 무기 HUD 의 발사·재장전 버튼과 겹침이 0 이다.
			t.test(
				"터치 버튼과 6b 무기 HUD 의 발사·재장전 버튼의 겹침은 0(844x390·932x430)",
				function()
					for _, size in { { 844, 390 }, { 932, 430 } } do
						local world = buildWorld({
							controllers = {
								"AircraftDriveController",
								"AircraftController",
								"VehicleController",
								"VehicleWeaponController",
							},
							touchOnly = true,
							screen = size,
						})
						world.setWeaponSnapshot(function()
							return world.weaponSnapshot({ VehicleId = FIGHTER })
						end)
						board(world)
						local fire = rectOf(world.get("VehicleWeaponHud", "FireButton"))
						local reload = rectOf(world.get("VehicleWeaponHud", "ReloadButton"))
						local total = 0
						for _, name in { "UpButton", "DownButton", "SwitchButton" } do
							local rect = rectOf(element(world, name))
							total += overlap(rect, fire) + overlap(rect, reload)
						end
						expect(total).toBe(0)
					end
				end
			)
		end
	)
end
