--!nonstrict
-- 6a단계 차량 운전 HUD(Ui/VehicleHudView + VehicleController 의 HUD 갱신) 와 전투 HUD 숨김(CombatController 한 줄) 시뮬레이션 스펙. 계약: docs/stages/stage-6a.md §3.9·§9.2.
-- 사양: "PC 와 모바일 모두 지원." 진짜 View·컨트롤러·순수 규칙(VehicleUiState)을 ClientWorld(opts.vehicle)의 가짜 Roblox 세계에서 실행한다.
-- 확인하는 것: 탑승 중에만 보임(차량 좌석·Tag.Vehicle 일 때만)·역할·속도·내구도 글자/막대·Attribute 변경 즉시 반영·갱신 주기(HudRefreshInterval)·탑승 중에만 Heartbeat 하나·
--   터치 하차 버튼(≥100px·화면 안·점프/스틱 영역과 겹치지 않음 → Vehicle.Exit 인자 없음)·PC 안내(하차 버튼 없음)·ResetOnSpawn=false·모바일 배율·정리·
--   CombatController 가 탑승 중에 전투 HUD·사격 입력을 막고 내리면 복원.
-- 확인하지 못하는 것: 실제 렌더링(색·글자·겹침)·실제 터치·실제 Humanoid 하차 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings").Vehicle
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local Factions = t.load("shared/Data/Factions")

	local GUI = "VehicleHud"
	local TANK, CIV = Names.Item.Mil_Tank_T1, Names.Item.Civ_Vehicle_1
	local EXIT = Names.Remote.VehicleExit
	local INTERVAL = VehicleConfig.Client.HudRefreshInterval
	local MAX_HEALTH = VehicleConfig.Stats[TANK].MaxHealth
	local TOUCH_SCREENS = { { 360, 640 }, { 667, 375 }, { 844, 390 }, { 932, 430 } }

	-- 운전 HUD 컨트롤러가 든 세계(전투 컨트롤러는 opts.combat 일 때). 내 캐릭터는 군인.
	local function buildWorld(o)
		o = o or {}
		local controllers = { "VehicleController" }
		if o.combat then
			table.insert(controllers, "CombatController")
		end
		local world = ClientWorld.new({
			controllers = controllers,
			vehicle = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			config = o.config,
		})
		world.player.UserId = 7
		world.server[Names.Remote.CombatGetState] = function()
			return nil
		end
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		world.boot()
		world.addLocalHuman({ faction = o.faction or "Military" })
		return world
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

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	-- 차량 모델을 놓고 운전석(driver = true)·승객석에 앉는다. 돌려주는 값: 모델, 좌석 표
	local function board(world, o)
		o = o or {}
		local model, seats = world.addVehicleModel(o.vehicleId or TANK, o.model)
		world.seatLocal(if o.passenger then seats.SeatP1 else seats.SeatDriver)
		return model, seats
	end

	t.describe("보임 조건: 차량 좌석에 앉아 있는 동안만", function()
		t.test(
			"처음에는 숨김. 운전석에 앉으면 보이고 역할 글자는 '운전석', 내리면 다시 숨는다",
			function()
				local world = buildWorld()
				expect(visible(world, "Hud")).toBe(false)
				board(world)
				expect(visible(world, "Hud")).toBe(true)
				expect(element(world, "Role").Text).toBe(Strings.RoleDriver)
				world.unseatLocal()
				expect(visible(world, "Hud")).toBe(false)
				noProblems(world)
			end
		)

		t.test("승객석에서는 역할 글자가 '승객석'", function()
			local world = buildWorld()
			board(world, { passenger = true })
			expect(visible(world, "Hud")).toBe(true)
			expect(element(world, "Role").Text).toBe(Strings.RolePassenger)
		end)

		t.test("민간 차량·민간인도 같은 HUD 를 본다(교차 탑승)", function()
			local world = buildWorld({ faction = "Civilian" })
			board(world, { vehicleId = CIV })
			expect(visible(world, "Hud")).toBe(true)
			expect(element(world, "Role").Text).toBe(Strings.RoleDriver)
		end)

		t.test("Tag.Vehicle 이 없는 좌석(벤치 같은 일반 좌석)에서는 운전 HUD 가 없다", function()
			local world = buildWorld()
			board(world, { model = { tagged = false } })
			expect(visible(world, "Hud")).toBe(false)
			expect(world.heartbeatCount()).toBe(0)
		end)

		t.test("차량을 갈아타면(다른 차량 좌석) 새 차량의 값으로 바뀐다", function()
			local world = buildWorld()
			board(world, { model = { health = 100, maxHealth = 200, position = Vector3.new(0, 10, 0) } })
			expect(element(world, "Health").Text).toBe(string.format(Strings.Health, 100, 200))
			local _, seats =
				world.addVehicleModel(CIV, { health = 30, maxHealth = 60, position = Vector3.new(50, 10, 0) })
			world.seatLocal(seats.SeatDriver)
			expect(element(world, "Health").Text).toBe(string.format(Strings.Health, 30, 60))
		end)
	end)

	t.describe("상태 알약: 속도·내구도", function()
		t.test("내구도 글자·막대 = 차량 Attribute(현재/최대, 비율)", function()
			local world = buildWorld()
			board(world, { model = { health = 150, maxHealth = 600 } })
			expect(element(world, "Health").Text).toBe(string.format(Strings.Health, 150, 600))
			expect(element(world, "Fill").Size.XScale).toBeNear(0.25, 1e-9)
		end)

		t.test(
			"차량 Attribute(VehicleHealth)가 바뀌면 다음 프레임을 기다리지 않고 바로 반영된다",
			function()
				local world = buildWorld()
				local model = board(world)
				expect(element(world, "Health").Text).toBe(string.format(Strings.Health, MAX_HEALTH, MAX_HEALTH))
				world.setVehicleAttr(model, "VehicleHealth", 10)
				expect(element(world, "Health").Text).toBe(string.format(Strings.Health, 10, MAX_HEALTH))
				expect(element(world, "Fill").Size.XScale).toBeNear(10 / MAX_HEALTH, 1e-9)
				world.setVehicleAttr(model, "VehicleMaxHealth", 20)
				expect(element(world, "Health").Text).toBe(string.format(Strings.Health, 10, 20))
			end
		)

		t.test("내구도가 낮으면(HealthLowFraction 이하) 막대 색이 바뀐다", function()
			local world = buildWorld()
			local model = board(world)
			local normal = element(world, "Fill").BackgroundColor3
			world.setVehicleAttr(model, "VehicleHealth", MAX_HEALTH * Ui.VehicleHud.HealthLowFraction)
			local low = element(world, "Fill").BackgroundColor3
			expect(low.R).toBe(Ui.VehicleHud.HealthLowColor[1])
			expect(normal.R).toBe(Ui.VehicleHud.HealthColor[1])
			world.setVehicleAttr(model, "VehicleHealth", MAX_HEALTH)
			expect(element(world, "Fill").BackgroundColor3.R).toBe(Ui.VehicleHud.HealthColor[1])
		end)

		t.test(
			"속도 글자 = PrimaryPart 수평 속도(위아래 무시, 부호 무관) × SpeedDisplayScale, HudRefreshInterval 마다 갱신",
			function()
				local world = buildWorld({
					config = function(config)
						config.Vehicle.Client.HudRefreshInterval = 1
						config.Vehicle.Client.SpeedDisplayScale = 2
					end,
				})
				local model = board(world)
				expect(element(world, "Speed").Text).toBe(string.format(Strings.Speed, 0))
				world.setAssemblyVelocity(model, Vector3.new(3, 50, -4)) -- 수평 5
				world.step(0.5)
				expect(element(world, "Speed").Text).toBe(string.format(Strings.Speed, 0)) -- 아직 갱신 주기 전
				world.step(0.6)
				expect(element(world, "Speed").Text).toBe(string.format(Strings.Speed, 10))
				world.setAssemblyVelocity(model, Vector3.new(-6, 0, 0))
				world.step(1.2)
				expect(element(world, "Speed").Text).toBe(string.format(Strings.Speed, 12))
			end
		)

		t.test("기본 갱신 주기에서 차량이 달리면 속도가 따라간다", function()
			local world = buildWorld()
			local model = board(world)
			world.setAssemblyVelocity(model, Vector3.new(0, 0, -20))
			world.step(INTERVAL + 0.1)
			expect(element(world, "Speed").Text).toBe(
				string.format(Strings.Speed, math.floor(20 * VehicleConfig.Client.SpeedDisplayScale + 0.5))
			)
		end)
	end)

	t.describe("Heartbeat 연결: 탑승 중에만 하나", function()
		t.test(
			"앉기 전 0 → 앉으면 1(운전석이든 승객석이든) → 내리면 0 → 다시 앉아도 1(겹치지 않는다)",
			function()
				local world = buildWorld()
				expect(world.heartbeatCount()).toBe(0)
				local _, seats = board(world)
				expect(world.heartbeatCount()).toBe(1)
				world.seatLocal(seats.SeatP1) -- 같은 차량의 다른 좌석으로
				expect(world.heartbeatCount()).toBe(1)
				world.unseatLocal()
				expect(world.heartbeatCount()).toBe(0)
				world.seatLocal(seats.SeatDriver)
				expect(world.heartbeatCount()).toBe(1)
				world.step(1)
				expect(world.heartbeatCount()).toBe(1)
			end
		)
	end)

	t.describe("PC: 안내 알약", function()
		t.test("하차 버튼은 없고 '[Space] 하차' 안내가 상태 알약 위에 놓인다", function()
			local world = buildWorld()
			board(world)
			expect(visible(world, "ExitButton")).toBe(false)
			expect(visible(world, "Hint")).toBe(true)
			expect(element(world, "Hint").Text).toBe(
				string.format(Strings.HintPc, Strings.KeyNames[Strings.ExitKey] or Strings.ExitKey)
			)
			local status, hint = rectOf(element(world, "Status")), rectOf(element(world, "Hint"))
			expect(hint.y + hint.h <= status.y).toBe(true)
			expect(overlap(status, hint)).toBe(0)
		end)
	end)

	t.describe("모바일: 하차 버튼", function()
		t.test(
			"터치에서는 하차 버튼이 보이고 PC 안내는 없다. 글자 = Strings.Vehicle.ExitButton",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				board(world)
				expect(visible(world, "ExitButton")).toBe(true)
				expect(element(world, "ExitButton").Text).toBe(Strings.ExitButton)
				expect(element(world, "ExitButton").Active).toBe(true)
				expect(visible(world, "Hint")).toBe(false)
			end
		)

		t.test(
			"누르면 Vehicle.Exit 를 인자 없이 한 번 보낸다(결과는 서버가 SeatPart 를 비우는 것)",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				board(world)
				world.click(element(world, "ExitButton"))
				local calls = world.firedServer(EXIT)
				expect(#calls).toBe(1)
				expect(calls[1].args.n).toBe(0)
				expect(visible(world, "Hud")).toBe(true) -- 클라이언트는 스스로 내리지 않는다: 서버 응답(SeatPart nil)을 기다린다
				world.unseatLocal()
				expect(visible(world, "Hud")).toBe(false)
			end
		)

		t.test(
			"터치 화면 4종: 하차 버튼 ≥ 100px·화면 안·점프/이동 스틱 영역과 절대 겹치지 않고 알약도 화면 안",
			function()
				for _, size in TOUCH_SCREENS do
					local world = buildWorld({ touchOnly = true, screen = size })
					board(world)
					local scale = Platform.Mobile.UiScale
					local screen = { x = 0, y = 0, w = size[1] / scale, h = size[2] / scale }
					local exit = rectOf(element(world, "ExitButton"))
					local status = rectOf(element(world, "Status"))
					local jump = Ui.Combat.JumpReserve
					local stick = Ui.Combat.ThumbstickReserve
					expect(exit.w >= 100 and exit.h >= 100).toBe(true)
					for _, rect in { exit, status } do
						expect(rect.x >= 0 and rect.y >= 0).toBe(true)
						expect(rect.x + rect.w <= screen.w + 1e-9 and rect.y + rect.h <= screen.h + 1e-9).toBe(true)
					end
					expect(overlap(exit, { x = screen.w - jump[1], y = screen.h - jump[2], w = jump[1], h = jump[2] })).toBe(
						0
					)
					expect(overlap(exit, { x = 0, y = screen.h - stick[2], w = stick[1], h = stick[2] })).toBe(0)
					expect(overlap(exit, status)).toBe(0)
				end
			end
		)

		-- 실제 연결(VehicleController → VehicleHudView.SetLayout, avoid 를 넘기지 않음)이 모으는 avoid 가
		-- 순수 로직 시험(vehicleuistate.spec avoidFor)과 같은 구성(다른 HUD 자리 + '차량 소환' 열기 버튼)인지 확인한다.
		-- 열기 버튼은 앉아 있어도 보이고 DisplayOrder 가 더 높아 알약·하차 버튼을 덮기 때문이다.
		-- 모바일(배율 1.2)은 환산 화면이 좁아 열기 버튼과 겹칠 일이 적으므로, 배율 1.0 인 같은 크기 창(PC 형태, 하차 버튼은 안 보이지만 자리는 계산된다)도 함께 본다 — 여기서 열기 버튼 회피가 드러난다.
		t.test(
			"실제 배치 = hudLayout(다른 HUD + 차량 소환 열기 버튼을 avoid 로) 그대로, 열기 버튼과의 겹침은 알려진 허용치 이하(터치 4종 + 배율 1.0 창 4종)",
			function()
				-- vehicleuistate.spec KNOWN_OVERLAP 과 같은 값(px², 12단계 목표 0). 배율 1.0 일 때 화면 크기 그대로 적용된다
				local KNOWN_OVERLAP = { ["360x640"] = 5600, ["667x375"] = 4100, ["844x390"] = 0, ["932x430"] = 0 }
				local cases = {}
				for _, size in TOUCH_SCREENS do
					table.insert(cases, { size = size, touch = true, scale = Platform.Mobile.UiScale })
					table.insert(cases, { size = size, touch = false, scale = Platform.Pc.UiScale })
				end
				for _, case in cases do
					local size = case.size
					local world = buildWorld({ touchOnly = case.touch, screen = size })
					board(world)
					local screen = { w = size[1] / case.scale, h = size[2] / case.scale }
					local others = MapLoadingState.otherHudRects(Ui, screen, #Factions.List)
					local openButton = VehicleUiState.openButtonRect(Ui, screen)
					local avoid = {
						others.Points,
						others.ShopButton,
						others.ClanButton,
						others.ChangeButton,
						others.Countdown,
						openButton,
					}
					local reserves = { Jump = Ui.Combat.JumpReserve, Thumbstick = Ui.Combat.ThumbstickReserve }
					local expected = VehicleUiState.hudLayout(Ui, screen, reserves, avoid)
					local status = rectOf(element(world, "Status"))
					local exit = rectOf(element(world, "ExitButton"))
					expect(status).toEqual(expected.Status)
					expect(exit).toEqual(expected.Exit)
					if case.scale == 1 then
						local name = size[1] .. "x" .. size[2]
						expect(overlap(status, openButton) + overlap(exit, openButton)).toBeLessThanOrEqual(
							KNOWN_OVERLAP[name]
						)
					end
				end
			end
		)
	end)

	t.describe("화면 구성과 정리", function()
		t.test(
			"ResetOnSpawn=false·표시 순서·입력을 막지 않는 틀. 캐릭터가 바뀌어도 같은 화면이 남는다",
			function()
				local world = buildWorld()
				local gui = world.gui(GUI)
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(Ui.VehicleHud.DisplayOrder)
				expect(element(world, "Hud").Active).toBe(false)
				world.addLocalHuman({ faction = "Military" })
				expect(world.gui(GUI) == gui).toBe(true)
				expect(world.isDestroyed(gui)).toBe(false)
			end
		)

		t.test("UIScale = Config.Platform(PC 1.0·모바일 배율), 틀 크기는 1/배율", function()
			local pc = buildWorld()
			expect(pc.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Pc.UiScale)
			local mobile = buildWorld({ touchOnly = true })
			expect(mobile.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
			expect(element(mobile, "Hud").Size.XScale).toBeNear(1 / Platform.Mobile.UiScale, 1e-9)
		end)

		t.test(
			"내 캐릭터가 사라지거나 바뀌면 앉은 채로 남지 않는다(HUD 숨김·Heartbeat 해제)",
			function()
				local world = buildWorld()
				board(world)
				expect(world.heartbeatCount()).toBe(1)
				world.addLocalHuman({ faction = "Military" }) -- 새 캐릭터(앉지 않음)
				expect(visible(world, "Hud")).toBe(false)
				expect(world.heartbeatCount()).toBe(0)
			end
		)

		t.test("플레이어가 사라지면(Destroying) 화면·연결을 모두 정리한다", function()
			local world = buildWorld()
			board(world)
			local gui = world.gui(GUI)
			world.player:Destroy()
			expect(world.isDestroyed(gui)).toBe(true)
			expect(world.heartbeatCount()).toBe(0)
			world.step(1)
			expect(world.errors[1]).toBeNil()
		end)
	end)

	t.describe(
		"CombatController: 탑승 중에는 전투 HUD·사격 입력을 막고 내리면 되돌린다",
		function()
			local STATE = Names.Remote.CombatState
			local FIRE = Names.Remote.CombatFire

			local function combatWorld()
				local world = buildWorld({ combat = true })
				world.addPart(Vector3.new(0, 10, -50), Vector3.new(40, 40, 1), "Wall")
				world.fire(STATE, {
					Seq = 1,
					LastFireSeq = 0,
					Equipped = 1,
					Slots = { { WeaponId = "Wpn_Rifle_T1", Source = "Default", Mag = 30, Reserve = 120 } },
					ServerTime = world.serverTime(),
				})
				world.step(0.5)
				return world
			end

			t.test("걸어 다닐 때 전투 HUD 가 보이고 사격이 나간다", function()
				local world = combatWorld()
				expect(world.get("Combat", "Hud").Visible).toBe(true)
				world.input.press("MouseButton1")
				world.input.release("MouseButton1")
				expect(#world.firedServer(FIRE)).toBe(1)
			end)

			t.test(
				"차량 좌석에 앉으면(운전석·승객석) 전투 HUD 가 숨고 사격 입력은 서버로 가지 않는다",
				function()
					for _, passenger in { false, true } do
						local world = combatWorld()
						board(world, { passenger = passenger })
						world.step(0.1) -- 좌석 변화는 Attribute 가 아니라 다음 Heartbeat 에서 알아챈다
						expect(world.get("Combat", "Hud").Visible).toBe(false)
						world.input.press("MouseButton1")
						world.input.release("MouseButton1")
						expect(#world.firedServer(FIRE)).toBe(0)
					end
				end
			)

			t.test("내리면 전투 HUD 와 사격이 되돌아온다", function()
				local world = combatWorld()
				board(world)
				world.step(0.1)
				world.unseatLocal()
				world.step(0.1)
				expect(world.get("Combat", "Hud").Visible).toBe(true)
				world.input.press("MouseButton1")
				world.input.release("MouseButton1")
				expect(#world.firedServer(FIRE)).toBe(1)
			end)
		end
	)
end
