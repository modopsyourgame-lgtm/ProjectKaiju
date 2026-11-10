--!nonstrict
-- 7a단계 함선 HUD(Ui/ShipHudView + Controllers/ShipController) 와 6a 운전 HUD 의 '항행 불가 구간' 경고(Controllers/VehicleController 추가) 시뮬레이션 스펙.
-- 계약: docs/stages/stage-7a.md §3.4·§3.8·§9.2, 결정 D-174·D-184. 사양: "PC 와 모바일 모두 지원." 진짜 View·컨트롤러·순수 규칙(ShipHudState·VehicleUiState)을 ClientWorld(opts.ship)의 가짜 세계에서 실행한다.
-- 확인하는 것: 함선 운전석에서만 보임(승객석·지상 차량·항공기·내림은 숨김)·운전 중에만 Heartbeat 하나·PC 안내 문구·터치 전환 버튼(≥100px·Active·구축함/전함만, 항모는 안 보임)·
--   6a 운전 HUD 가 해안 앞에서 막히면 '항행 불가 구간' 문구(풀리면 사라짐·함선이 아니면 없음)·ResetOnSpawn=false·표시 순서·모바일 배율·PlayerGui 늦은 생성·낡은 화면 정리·
--   실제 배치 = 순수 배치(ShipHudState.layout + 다른 HUD 를 avoid 로).
-- 확인하지 못하는 것: 실제 렌더링(색·글자·겹침)·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local ShipWorld = require("../../support/ShipWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local ShipConfig = t.load("shared/Config/Ship")
	local MapConfig = t.load("shared/Config/Map")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")
	local AssetVehicles = t.load("shared/Assets/Vehicles")
	local ShipHudState = t.load("shared/Logic/ShipHudState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local VehicleWeaponHudState = t.load("shared/Logic/VehicleWeaponHudState")
	local Factions = t.load("shared/Data/Factions")

	local GUI = "ShipHud"
	local DESTROYER, BATTLESHIP, CARRIER = "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1"
	local TANK, FIGHTER = "Mil_Tank_T1", "Mil_Fighter_T1"
	local STAND = ShipWorld.SEA_STAND
	local SEA_MIN_X = ShipWorld.SEA_MIN_X
	local WATER_Y = MapConfig.GroundY - MapConfig.WaterDrop
	local SHIP = Strings.Ship

	local function hullY(id)
		return WATER_Y - ShipConfig.Stats[id].Draft + AssetVehicles[id].Size[2] / 2
	end

	-- 함선 컨트롤러가 든 세계 + 내 캐릭터(군인). o.controllers·o.touchOnly·o.screen·o.config·o.aircraft
	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = o.controllers or { "ShipDriveController", "ShipController", "VehicleController" },
			ship = true,
			aircraft = o.aircraft,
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

	-- 함선을 놓고 앉는다. o.vehicleId·o.seat(기본 SeatDriver)·o.model(addVehicleModel 옵션)
	local function board(world, o)
		o = o or {}
		local id = o.vehicleId or DESTROYER
		local model, seats = world.addVehicleModel(
			id,
			o.model or { position = Vector3.new(STAND.x, hullY(id), STAND.z), yaw = ShipWorld.SHIP_SPAWN_YAW }
		)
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
		return world.controllers.ShipController
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("보임 조건: 함선 운전석에서만", function()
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
				expect(controller(world).getState().Driving).toBe(false)
				noProblems(world)
			end
		)

		t.test(
			"승객석·지상 차량 운전석·항공기 운전석·Tag.Vehicle 없는 좌석에서는 보이지 않고 Heartbeat 도 없다",
			function()
				local world = buildWorld({ aircraft = true })
				board(world, { seat = "SeatP1" })
				expect(visible(world, "Hud")).toBe(false)
				expect(controller(world).getState().Ticking).toBe(false)
				local _, tankSeats = world.addVehicleModel(TANK, { position = Vector3.new(60, 10, 0) })
				world.seatLocal(tankSeats.SeatDriver)
				expect(visible(world, "Hud")).toBe(false)
				local _, jetSeats = world.addVehicleModel(FIGHTER, { position = Vector3.new(90, 120, 0) })
				world.seatLocal(jetSeats.SeatDriver)
				expect(visible(world, "Hud")).toBe(false)
				local _, untagged =
					world.addVehicleModel(DESTROYER, { position = Vector3.new(120, 10, 0), tagged = false })
				world.seatLocal(untagged.SeatDriver)
				expect(visible(world, "Hud")).toBe(false)
				expect(controller(world).getState().Ticking).toBe(false)
			end
		)
	end)

	t.describe("PC 안내와 터치 전환 버튼", function()
		t.test(
			"PC: 안내 알약이 보이고 문구는 Strings.Ship.HintPc(키 표시 이름). 전환 버튼은 없다",
			function()
				local world = buildWorld()
				board(world)
				local keys = ShipConfig.Client.Keys
				local function label(key)
					return SHIP.KeyNames[key] or key
				end
				expect(visible(world, "Hint")).toBe(true)
				expect(element(world, "Hint").Text).toBe(
					string.format(SHIP.HintPc, label(keys.Slot[1]), label(keys.Slot[2]), label(keys.CycleSlot))
				)
				expect(visible(world, "SwitchButton")).toBe(false)
			end
		)

		for _, id in { DESTROYER, BATTLESHIP } do
			t.test(
				"터치 "
					.. id
					.. ": 안내는 없고 전환 버튼이 보인다(≥ 100px, 글자, 눌러 받는다 Active)",
				function()
					local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
					board(world, { vehicleId = id })
					expect(visible(world, "Hint")).toBe(false)
					expect(visible(world, "SwitchButton")).toBe(true)
					expect(element(world, "SwitchButton").Text).toBe(SHIP.SwitchButton)
					expect(element(world, "SwitchButton").Active).toBe(true)
					local rect = rectOf(element(world, "SwitchButton"))
					expect(rect.w >= 100 and rect.h >= 100).toBe(true)
				end
			)
		end

		t.test(
			"항모는 무기가 없어 전환 버튼이 안 보인다(함선 HUD 자체는 운전석에서 보인다)",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				board(world, { vehicleId = CARRIER })
				expect(visible(world, "Hud")).toBe(true)
				expect(visible(world, "SwitchButton")).toBe(false)
			end
		)

		t.test(
			"전환 버튼은 무기 컨트롤러의 cycleSlot(+1)을 부른다(운전 중에만). 컨트롤러가 없어도 오류가 없다",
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
			"운전 중 Heartbeat 연결은 컨트롤러마다 하나씩이다(함선 조종·함선 HUD·6a 운전 HUD)",
			function()
				local world = buildWorld()
				board(world)
				world.step(ShipConfig.Client.HudRefreshInterval * 5)
				expect(world.heartbeatCount()).toBe(3) -- 함선 조종·함선 HUD·6a 운전 HUD 가 각각 하나
				expect(visible(world, "Hint")).toBe(true)
			end
		)
	end)

	t.describe("6a 운전 HUD: 해안 앞에서 막히면 '항행 불가 구간' 문구", function()
		local REACH = AssetVehicles[DESTROYER].Size[3] / 2 + ShipConfig.Nav.ProbeMargin
		local RESPONSE = Strings.Vehicle

		local function speedText(world)
			return world.get("VehicleHud", "Speed").Text
		end

		local function westwardAt(world, centerX)
			return board(world, {
				model = { position = Vector3.new(centerX, hullY(DESTROYER), STAND.z), yaw = 90 },
			})
		end

		t.test(
			"막히면 속도 문구 뒤에 경고가 붙고(형식 = SpeedWithWarning), 풀리면 6a 문구로 돌아온다",
			function()
				local world = buildWorld()
				world.setMapReady(true)
				local model, seats = westwardAt(world, SEA_MIN_X + REACH + 300)
				world.step(0.5)
				local normal = speedText(world)
				expect(string.find(normal, RESPONSE.ShipNavBlocked, 1, true)).toBeNil()
				world.setVehicleCFrame(
					model,
					MapWorld.CFrame.new(SEA_MIN_X + REACH - 5, hullY(DESTROYER), STAND.z)
						* MapWorld.CFrame.Angles(0, math.rad(90), 0)
				)
				world.setThrottle(seats.SeatDriver, 1)
				world.step(0.5)
				expect(speedText(world)).toBe(string.format(RESPONSE.SpeedWithWarning, normal, RESPONSE.ShipNavBlocked))
				-- 물러나면(후진) 풀리고 유지 시간이 지나면 문구가 사라진다
				world.setThrottle(seats.SeatDriver, -1)
				world.setVehicleCFrame(
					model,
					MapWorld.CFrame.new(SEA_MIN_X + REACH + 300, hullY(DESTROYER), STAND.z)
						* MapWorld.CFrame.Angles(0, math.rad(90), 0)
				)
				world.step(ShipConfig.Nav.BlockedClearSeconds + 0.5)
				expect(string.find(speedText(world), RESPONSE.ShipNavBlocked, 1, true)).toBeNil()
				noProblems(world)
			end
		)

		t.test(
			"막힘이 아니면(마스크 없음·정지·항행 가능) 6a 운전 HUD 문구에 경고가 없다",
			function()
				local world = buildWorld() -- MapReady 를 안 켜서 마스크가 없다
				local _, seats = westwardAt(world, SEA_MIN_X + REACH - 5)
				world.setThrottle(seats.SeatDriver, 1)
				world.step(0.5)
				expect(string.find(speedText(world), RESPONSE.ShipNavBlocked, 1, true)).toBeNil()
			end
		)

		t.test(
			"함선 조종 컨트롤러가 없는 세계의 6a 운전 HUD 는 그대로다(경고 없음, 오류 없음)",
			function()
				local world = buildWorld({ controllers = { "VehicleController" } })
				board(world)
				world.step(0.5)
				expect(string.find(speedText(world), RESPONSE.ShipNavBlocked, 1, true)).toBeNil()
				noProblems(world)
			end
		)

		t.test("지상 차량 운전석의 6a 운전 HUD 에는 경고가 붙지 않는다", function()
			local world = buildWorld()
			world.setMapReady(true)
			local _, tankSeats = world.addVehicleModel(TANK, { position = Vector3.new(SEA_MIN_X + 10, 3, STAND.z) })
			world.seatLocal(tankSeats.SeatDriver)
			world.step(0.5)
			expect(string.find(speedText(world), RESPONSE.ShipNavBlocked, 1, true)).toBeNil()
		end)
	end)

	t.describe("화면 구성: ResetOnSpawn·표시 순서·모바일 배율·정리", function()
		t.test(
			"ResetOnSpawn=false·표시 순서·입력을 막지 않는 틀. 캐릭터가 바뀌어도 같은 화면이 남는다",
			function()
				local world = buildWorld()
				local gui = world.gui(GUI)
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(Ui.ShipHud.DisplayOrder)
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
					controllers = { "ShipDriveController", "ShipController" },
					ship = true,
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
			"낡은 ShipHud 가 남아 있으면 정리하고 새로 붙인다. 플레이어가 사라지면 화면·Heartbeat 가 정리된다",
			function()
				local world = ClientWorld.new({ controllers = { "ShipController" }, ship = true })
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

		t.test("Init 을 다시 불러도 화면·연결이 겹치지 않는다", function()
			local world = buildWorld()
			board(world)
			controller(world).Init(world.ctx)
			expect(#world.playerGui:GetChildren() > 0).toBe(true)
			local count = 0
			for _, child in world.playerGui:GetChildren() do
				if child.Name == GUI then
					count += 1
				end
			end
			expect(count).toBe(1)
			expect(world.heartbeatCount()).toBe(3) -- 이전 컨트롤러의 연결은 정리되고 새 컨트롤러가 앉은 상태를 다시 본다
		end)
	end)

	t.describe(
		"배치: 실제 연결 결과 = 순수 배치(ShipHudState.layout + 다른 HUD 를 avoid 로)",
		function()
			local reserves = { Jump = Ui.Combat.JumpReserve, Thumbstick = Ui.Combat.ThumbstickReserve }

			-- View 가 모으는 avoid 와 같은 구성: 다른 HUD 자리 + 열기 버튼 + 6a 운전 HUD Status·Exit + 6b 무기 HUD 결과 영역
			local function expectedAvoid(screen, isTouch)
				local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
				local list = {
					others.Points,
					others.ShopButton,
					others.ClanButton,
					others.ChangeButton,
					others.Countdown,
					VehicleUiState.openButtonRect(Ui, screen),
				}
				local hud = VehicleUiState.hudLayout(Ui, screen, reserves, list)
				table.insert(list, hud.Status)
				table.insert(list, hud.Exit)
				local weapon =
					VehicleWeaponHudState.layout(Ui, screen, isTouch, if isTouch then table.clone(list) else nil)
				for _, rect in { weapon.Ammo, weapon.Hint, weapon.ReloadBar, weapon.Crosshair, weapon.LimitLabel } do
					table.insert(list, rect)
				end
				if isTouch then
					table.insert(list, weapon.Fire)
					table.insert(list, weapon.Reload)
				end
				return list
			end

			-- 알려진 겹침 허용치(px²): 함선 전환 버튼과 실제 6b 발사·재장전 버튼의 겹친 면적 상한(shiphudstate.spec KNOWN_OVERLAP_TOUCH 와 같다, 12단계 목표 0)
			local KNOWN_TOUCH = { ["360x640"] = 3336, ["667x375"] = 2496, ["844x390"] = 1776, ["932x430"] = 0 }

			local CASES = {
				{ size = { 360, 640 }, touch = true },
				{ size = { 667, 375 }, touch = true },
				{ size = { 844, 390 }, touch = true },
				{ size = { 932, 430 }, touch = true },
				{ size = { 1280, 720 }, touch = false },
				{ size = { 1920, 1080 }, touch = false },
			}

			t.test(
				"6개 화면: 알약·버튼 위치 = 순수 배치. 터치 버튼은 ≥ 100px·화면 안·점프/스틱과 겹치지 않는다",
				function()
					for _, case in CASES do
						local size = case.size
						local world = buildWorld({
							controllers = {
								"ShipDriveController",
								"ShipController",
								"VehicleController",
								"VehicleWeaponController",
							},
							touchOnly = case.touch,
							screen = size,
						})
						world.setWeaponSnapshot(function()
							return world.weaponSnapshot({ VehicleId = DESTROYER })
						end)
						board(world)
						local scale = if case.touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
						local screen = { w = size[1] / scale, h = size[2] / scale }
						local expected =
							ShipHudState.layout(Ui, screen, case.touch, reserves, expectedAvoid(screen, case.touch))
						if case.touch then
							local rect = rectOf(element(world, "SwitchButton"))
							expect(rect).toEqual(expected.Switch)
							expect(rect.w >= 100 and rect.h >= 100).toBe(true)
							expect(rect.x >= 0 and rect.y >= 0).toBe(true)
							expect(rect.x + rect.w <= screen.w + 1e-9).toBe(true)
							expect(rect.y + rect.h <= screen.h + 1e-9).toBe(true)
							expect(overlap(rect, {
								x = screen.w - reserves.Jump[1],
								y = screen.h - reserves.Jump[2],
								w = reserves.Jump[1],
								h = reserves.Jump[2],
							})).toBe(0)
							expect(overlap(rect, {
								x = 0,
								y = screen.h - reserves.Thumbstick[2],
								w = reserves.Thumbstick[1],
								h = reserves.Thumbstick[2],
							})).toBe(0)
							local fire = rectOf(world.get("VehicleWeaponHud", "FireButton"))
							local reload = rectOf(world.get("VehicleWeaponHud", "ReloadButton"))
							expect(overlap(rect, fire) + overlap(rect, reload)).toBeLessThanOrEqual(
								KNOWN_TOUCH[size[1] .. "x" .. size[2]]
							)
						else
							expect(rectOf(element(world, "Hint"))).toEqual(expected.Hint)
							expect(rectOf(element(world, "Hint")).w).toBe(
								math.min(Ui.ShipHud.HintSize[1], screen.w - 2 * Ui.ShipHud.TouchMargin)
							)
						end
						noProblems(world)
					end
				end
			)
		end
	)
end
