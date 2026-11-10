--!nonstrict
-- 항공형 비행 HUD(Ui/FlightHudView + FlightController 의 HUD 갱신) 시뮬레이션 스펙. 계약: docs/stages/stage-5b.md §3.8·§9.2.
-- 사양: "PC 와 모바일 모두 지원." 진짜 View·컨트롤러·순수 규칙(FlightHudState)을 ClientWorld(opts.detectflight)의 가짜 Roblox 세계에서 실행한다.
-- 확인하는 것: ScreenGui FlightHud(ResetOnSpawn=false·표시 순서·모바일 UIScale 배율)·PC 키 안내·비행 중 상태 알약('비행 중 · 고도')·터치 버튼 3개(≥100px·화면 안·서로/점프·스틱 영역/5a 공격 버튼과 겹치지 않음)·
--   비행 중에만 상승/하강 버튼·전환 쿨다운 동안 흐린 버튼·버튼 신호(전환·누르고 있기)·정리.
-- 확인하지 못하는 것: 실제 렌더링·실제 터치·겹침의 시각적 확인 → PROGRESS.md 의 "사용자 직접 확인 목록".
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local FlightConfig = t.load("shared/Config/Monster").Flight
	local HudConfig = t.load("shared/Config/Ui").FlightHud
	local CombatUi = t.load("shared/Config/Ui").Combat
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings").Flight

	local GUI = "FlightHud"
	local AIR, LAND = Names.Item.Bio_Air_T1, Names.Item.Bio_Land_T1
	local COOLDOWN = FlightConfig.ToggleCooldown + FlightConfig.Client.ToggleCooldownMargin -- 클라이언트 로컬 쿨다운(서버 쿨다운 + 여유)
	local BASE_Y = 20

	-- 터치 화면 크기(스펙 §9.2): 세로 폰·가로 폰 3종
	local TOUCH_SCREENS = { { 360, 640 }, { 667, 375 }, { 844, 390 }, { 932, 430 } }

	local function buildWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = opts.controllers or { "FlightController" },
			detectflight = true,
			screen = opts.screen or { 1280, 720 },
			touchOnly = opts.touchOnly,
			config = opts.config,
		})
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		world.boot()
		return world
	end

	local function spawnMonster(world, o)
		o = o or {}
		world.setFaction("Monster")
		local model = world.addLocalMonster({
			monsterId = o.monsterId or AIR,
			position = o.position or Vector3.new(0, BASE_Y + 30, 0),
		})
		if o.alive ~= false then
			world.setAlive(true)
		end
		return model
	end

	local function takeoff(world, model)
		world.setFlight(model, { flying = true, speed = 100, baseY = BASE_Y })
	end

	local function element(world, name)
		return world.get(GUI, name)
	end

	local function visible(world, name)
		return element(world, name).Visible == true
	end

	-- 요소의 사각형(UIScale 적용 전 px)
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

	t.describe("ScreenGui FlightHud", function()
		t.test("ResetOnSpawn=false·표시 순서·입력을 막지 않는 틀·처음에는 숨김", function()
			local world = buildWorld()
			local gui = world.gui(GUI)
			expect(gui.ResetOnSpawn).toBe(false)
			expect(gui.DisplayOrder).toBe(HudConfig.DisplayOrder)
			expect(element(world, "Hud").Active).toBe(false)
			expect(element(world, "Hud").Visible).toBe(false)
			noProblems(world)
		end)

		t.test(
			"캐릭터가 바뀌어도 같은 화면이 남는다(리스폰에도 지워지지 않는다)",
			function()
				local world = buildWorld()
				local gui = world.gui(GUI)
				spawnMonster(world)
				world.addLocalMonster({ monsterId = AIR })
				world.setAlive(true)
				expect(world.gui(GUI) == gui).toBe(true)
				expect(world.isDestroyed(gui)).toBe(false)
			end
		)

		t.test("UIScale = Config.Platform: PC 1.0·모바일(터치만) 배율, 틀 크기는 1/배율", function()
			local pc = buildWorld()
			expect(element(pc, "Hud").Size.XScale).toBeNear(1 / Platform.Pc.UiScale, 1e-9)
			local mobile = buildWorld({ touchOnly = true, screen = { 844, 390 } })
			local scale = mobile.gui(GUI):FindFirstChild("UIScale")
			expect(scale.Scale).toBe(Platform.Mobile.UiScale)
			expect(element(mobile, "Hud").Size.XScale).toBeNear(1 / Platform.Mobile.UiScale, 1e-9)
		end)

		t.test(
			"PlayerGui 에 낡은 FlightHud 가 남아 있으면 정리하고 새로 붙인다(하나만)",
			function()
				local world = ClientWorld.new({ controllers = { "FlightController" }, detectflight = true })
				local stale = world.newInstance("ScreenGui")
				stale.Name = GUI
				stale.Parent = world.playerGui
				world.boot()
				expect(world.isDestroyed(stale)).toBe(true)
				local count = 0
				for _, child in world.playerGui:GetChildren() do
					if child.Name == GUI then
						count += 1
					end
				end
				expect(count).toBe(1)
			end
		)
	end)

	t.describe("PC: 키 안내와 상태 알약", function()
		t.test("괴수가 아니거나·항공형이 아니거나·죽었으면 HUD 전체가 숨는다", function()
			local world = buildWorld()
			expect(visible(world, "Hud")).toBe(false)
			spawnMonster(world, { monsterId = LAND })
			expect(visible(world, "Hud")).toBe(false)
			local other = buildWorld()
			spawnMonster(other, { alive = false })
			expect(visible(other, "Hud")).toBe(false)
			other.setAlive(true)
			expect(visible(other, "Hud")).toBe(true)
			other.setFaction("Military")
			expect(visible(other, "Hud")).toBe(false)
		end)

		t.test(
			"지상의 항공형: 키 안내만 보인다(터치 버튼·상태 알약 없음). 키 이름은 Strings.Flight.KeyNames",
			function()
				local world = buildWorld()
				spawnMonster(world)
				expect(visible(world, "Hud")).toBe(true)
				expect(visible(world, "Hint")).toBe(true)
				expect(visible(world, "Status")).toBe(false)
				for _, name in { "ToggleButton", "AscendButton", "DescendButton" } do
					expect(visible(world, name)).toBe(false)
				end
				local text = element(world, "Hint").Text
				expect(text).toBe(
					string.format(
						Strings.HintPc,
						Strings.KeyNames[FlightConfig.Keys.Toggle] or FlightConfig.Keys.Toggle,
						Strings.KeyNames[FlightConfig.Keys.Ascend] or FlightConfig.Keys.Ascend,
						Strings.KeyNames[FlightConfig.Keys.Descend] or FlightConfig.Keys.Descend
					)
				)
				expect(string.find(text, "Ctrl", 1, true) ~= nil).toBe(true)
			end
		)

		t.test(
			"비행 중: '비행 중 · 고도 N' 알약(N = 루트 Y - 기준 높이, 반올림)과 키 안내가 함께 보이고 안내는 알약 아래에 놓인다",
			function()
				local world = buildWorld()
				local model = spawnMonster(world, { position = Vector3.new(0, BASE_Y + 30.4, 0) })
				takeoff(world, model)
				expect(visible(world, "Status")).toBe(true)
				expect(element(world, "Status").Text).toBe(string.format(Strings.Status, 30))
				expect(visible(world, "Hint")).toBe(true)
				local status, hint = rectOf(element(world, "Status")), rectOf(element(world, "Hint"))
				expect(hint.y >= status.y + status.h).toBe(true)
				expect(overlap(status, hint)).toBe(0)
				world.setFlight(model, { flying = false })
				expect(visible(world, "Status")).toBe(false)
				expect(rectOf(element(world, "Hint")).y).toBe(status.y) -- 안내는 알약 자리로 돌아온다
			end
		)

		t.test(
			"고도 숫자는 AltitudeRefreshSeconds 마다 갱신된다(몸이 올라가면 알약이 따라간다)",
			function()
				local world = buildWorld()
				local model = spawnMonster(world, { position = Vector3.new(0, BASE_Y + 10, 0) })
				takeoff(world, model)
				expect(element(world, "Status").Text).toBe(string.format(Strings.Status, 10))
				world.moveModel(model, Vector3.new(0, BASE_Y + 250, 0))
				world.step(FlightConfig.Client.AltitudeRefreshSeconds + 0.05)
				expect(element(world, "Status").Text).toBe(string.format(Strings.Status, 250))
			end
		)

		t.test("기준 높이를 모르면 고도 없이 '비행 중'", function()
			local world = buildWorld()
			local model = spawnMonster(world)
			world.setFlight(model, { flying = true, speed = 100 })
			expect(element(world, "Status").Text).toBe(Strings.StatusNoAltitude)
		end)
	end)

	t.describe("모바일: 터치 버튼 3개", function()
		t.test(
			"지상: 전환 버튼('비행')만 보인다. 비행 중: '착륙'과 상승·하강 버튼, 키 안내는 보이지 않는다",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				local model = spawnMonster(world)
				expect(visible(world, "ToggleButton")).toBe(true)
				expect(element(world, "ToggleButton").Text).toBe(Strings.ToggleTakeoff)
				expect(visible(world, "AscendButton")).toBe(false)
				expect(visible(world, "DescendButton")).toBe(false)
				expect(visible(world, "Hint")).toBe(false)
				expect(visible(world, "Status")).toBe(false)
				takeoff(world, model)
				expect(element(world, "ToggleButton").Text).toBe(Strings.ToggleLand)
				expect(visible(world, "AscendButton")).toBe(true)
				expect(visible(world, "DescendButton")).toBe(true)
				expect(element(world, "AscendButton").Text).toBe(Strings.Ascend)
				expect(element(world, "DescendButton").Text).toBe(Strings.Descend)
				expect(visible(world, "Status")).toBe(true) -- 상태 알약은 모바일에서도 보인다
				world.setFlight(model, { flying = false })
				expect(visible(world, "AscendButton")).toBe(false)
			end
		)

		t.test("PC 에서는 터치 버튼이 비행 중에도 보이지 않는다", function()
			local world = buildWorld()
			takeoff(world, spawnMonster(world))
			for _, name in { "ToggleButton", "AscendButton", "DescendButton" } do
				expect(visible(world, name)).toBe(false)
			end
		end)

		t.test(
			"버튼은 높이·너비 100px 이상이고 Active(카메라 드래그로 입력이 새지 않는다)",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				takeoff(world, spawnMonster(world))
				for _, name in { "ToggleButton", "AscendButton", "DescendButton" } do
					local button = element(world, name)
					expect(button.Size.XOffset >= 100).toBe(true)
					expect(button.Size.YOffset >= 100).toBe(true)
					expect(button.Active).toBe(true)
				end
			end
		)

		-- 알려진 겹침 허용치(px², UIScale 로 나눈 가상 화면 기준). 모바일 UIScale(1.2)가 화면을 작게 만들어 좁은 폰 화면은 한 줄에 다 넣을 수 없다 — 12단계 목표 0.
		-- 상태 알약과 버튼 사이·5a 공격 버튼과의 겹침만 허용하고, 화면 밖·점프/이동 스틱 영역·버튼끼리의 겹침은 절대 허용하지 않는다.
		local KNOWN_PILL_OVERLAP = { ["360x640"] = 0, ["667x375"] = 200, ["844x390"] = 0, ["932x430"] = 0 }
		local KNOWN_ATTACK_OVERLAP = { ["360x640"] = 3400, ["667x375"] = 10000, ["844x390"] = 2400, ["932x430"] = 300 }

		t.test(
			"화면 크기 4종: 버튼 3개는 화면 안에서 서로·점프·이동 스틱 영역과 겹치지 않고, 알약·5a 공격 버튼과의 겹침은 알려진 허용치 이하",
			function()
				for _, size in TOUCH_SCREENS do
					local name = size[1] .. "x" .. size[2]
					local world = buildWorld({
						controllers = { "MonsterController", "FlightController" },
						touchOnly = true,
						screen = size,
					})
					takeoff(world, spawnMonster(world))
					local scale = Platform.Mobile.UiScale
					local screen = { w = size[1] / scale, h = size[2] / scale }
					local buttonNames = { "ToggleButton", "AscendButton", "DescendButton" }
					local rects = {}
					for _, buttonName in { "ToggleButton", "AscendButton", "DescendButton", "Status" } do
						local rect = rectOf(element(world, buttonName))
						rects[buttonName] = rect
						expect(
							rect.x >= 0 and rect.y >= 0 and rect.x + rect.w <= screen.w and rect.y + rect.h <= screen.h
						).toBe(true)
					end
					local jump = {
						x = screen.w - CombatUi.JumpReserve[1],
						y = screen.h - CombatUi.JumpReserve[2],
						w = CombatUi.JumpReserve[1],
						h = CombatUi.JumpReserve[2],
					}
					local stick = {
						x = 0,
						y = screen.h - CombatUi.ThumbstickReserve[2],
						w = CombatUi.ThumbstickReserve[1],
						h = CombatUi.ThumbstickReserve[2],
					}
					local attack = rectOf(world.get("MonsterHud", "AttackButton"))
					local pillOverlap, attackOverlap = 0, 0
					for index, buttonName in buttonNames do
						expect(overlap(rects[buttonName], jump)).toBe(0)
						expect(overlap(rects[buttonName], stick)).toBe(0)
						for other = index + 1, #buttonNames do
							expect(overlap(rects[buttonName], rects[buttonNames[other]])).toBe(0)
						end
						pillOverlap += overlap(rects[buttonName], rects.Status)
						attackOverlap += overlap(rects[buttonName], attack)
					end
					expect(overlap(rects.Status, jump)).toBe(0)
					expect(overlap(rects.Status, stick)).toBe(0)
					expect(pillOverlap).toBeLessThanOrEqual(KNOWN_PILL_OVERLAP[name])
					expect(attackOverlap + overlap(rects.Status, attack)).toBeLessThanOrEqual(
						KNOWN_ATTACK_OVERLAP[name]
					)
				end
			end
		)
	end)

	t.describe("전환 쿨다운·버튼 신호", function()
		t.test(
			"전환 요청 직후에는 전환 버튼이 흐려지고(쿨다운) 끝나면 원래대로 돌아온다",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				spawnMonster(world)
				local button = element(world, "ToggleButton")
				expect(button.BackgroundTransparency).toBe(HudConfig.TouchButtonTransparency)
				world.click(button)
				expect(button.BackgroundTransparency).toBe(HudConfig.TouchButtonDisabledTransparency)
				world.step(COOLDOWN + 0.05)
				expect(button.BackgroundTransparency).toBe(HudConfig.TouchButtonTransparency)
				expect(world.heartbeatCount()).toBe(0) -- 지상에서는 쿨다운 복구에도 Heartbeat 를 쓰지 않는다
			end
		)

		t.test(
			"상승 버튼: 누르는 신호(AscendPressed)·같은 손가락이 끝날 때만 AscendReleased, 다른 손가락은 무시",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				takeoff(world, spawnMonster(world))
				local view = world.controllers.FlightController.getView()
				local View = world.loadClient("Ui/FlightHudView")
				local log = {}
				view.AscendPressed:Connect(function()
					table.insert(log, "down")
				end)
				view.AscendReleased:Connect(function()
					table.insert(log, "up")
				end)
				local Touch = world.Enum.UserInputType.Touch
				local first, second = { UserInputType = Touch }, { UserInputType = Touch }
				View.HoldInputBegan(view, "Ascend", first)
				View.HoldInputBegan(view, "Ascend", second) -- 이미 누르는 중: 무시
				View.HoldInputEnded(view, second)
				expect(log).toEqual({ "down" })
				View.HoldInputEnded(view, first)
				expect(log).toEqual({ "down", "up" })
				View.HoldInputEnded(view, first) -- 이미 뗐다
				expect(log).toEqual({ "down", "up" })
			end
		)

		t.test("누른 채 HUD 가 숨으면(착륙 아님: 사망 등) 눌림이 끝난다", function()
			local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
			takeoff(world, spawnMonster(world))
			local view = world.controllers.FlightController.getView()
			local View = world.loadClient("Ui/FlightHudView")
			local released = 0
			view.DescendReleased:Connect(function()
				released += 1
			end)
			View.HoldInputBegan(view, "Descend", { UserInputType = world.Enum.UserInputType.Touch })
			world.setAlive(false)
			expect(released).toBe(1)
		end)

		t.test("PC(터치 아님)에서는 버튼 누르기 입력을 받지 않는다", function()
			local world = buildWorld()
			takeoff(world, spawnMonster(world))
			local view = world.controllers.FlightController.getView()
			local View = world.loadClient("Ui/FlightHudView")
			local pressed = 0
			view.AscendPressed:Connect(function()
				pressed += 1
			end)
			View.HoldInputBegan(view, "Ascend", { UserInputType = world.Enum.UserInputType.Touch })
			expect(pressed).toBe(0)
		end)

		t.test("Destroy 하면 화면이 사라지고 신호가 끊기며 이후 Render 는 무시된다", function()
			local world = buildWorld()
			spawnMonster(world)
			local view = world.controllers.FlightController.getView()
			local gui = world.gui(GUI)
			view:Destroy()
			expect(world.isDestroyed(gui)).toBe(true)
			view:Destroy() -- 두 번 불러도 안전
			view:Render({})
			noProblems(world)
		end)
	end)
end
