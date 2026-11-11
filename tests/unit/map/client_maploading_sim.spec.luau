--!nonstrict
-- 맵 생성 중 문구 클라이언트(Controllers/MapLoadingController + Ui/MapLoadingView) 시뮬레이션 스펙.
-- Roblox GUI 를 직접 만지는 연결부라서 tests/support/ClientWorld 의 가짜 Roblox 세계(Instance·GUI 속성·Workspace Attribute·task·가짜 시계)에서
-- 진짜 소스를 그대로 실행한다. 순수 규칙(Logic/MapLoadingState)도 진짜를 쓴다. 시간은 world.step 으로 흘린다.
--
-- 확인하는 것: 화면 구성(ResetOnSpawn=false·DisplayOrder·안전 영역·입력 막지 않음·TextScaled), 속성이 하나도 없으면 숨김, 진행률·완료·실패 표시,
--             Attribute 가 바뀔 때만 갱신(같은 프레임 합치기·무관한 속성 무시·시간만 흘러서는 갱신 없음), 숨김은 task.delay 한 번(Heartbeat 없음),
--             PC·모바일 배율과 알약 위치, PlayerGui 가 늦게 생기는 경우, 정리(teardown).
-- 확인하지 못하는 것: 실제 렌더링(글자 크기·겹침·색), 실제 터치, 실제 복제 타이밍 → PROGRESS.md 의 "사용자 직접 확인 목록".
-- 계약: docs/stages/stage-3b.md §3.9, §6.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")

	local GUI = "MapLoading"
	local PROGRESS, READY, FAILED = Names.Attr.MapProgress, Names.Attr.MapReady, Names.Attr.MapFailed
	local READY_DELAY = 2 -- 시험용: 완료 문구를 보이는 시간(기본 설정은 0 이라 바로 숨는다)
	local FAILED_SECONDS = Ui.MapLoading.FailedShowSeconds

	-- opts: touchOnly·screen·noPlayerGui, readyDelay(초), attrs({ 이름 = 값 }: 부팅 전에 이미 있는 Workspace 속성)
	local function buildWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = { "MapLoadingController" },
			screen = opts.screen,
			touchOnly = opts.touchOnly,
			noPlayerGui = opts.noPlayerGui,
			config = function(config)
				if opts.readyDelay ~= nil then
					config.Ui.MapLoading.ReadyHideDelay = opts.readyDelay
				end
			end,
		})
		for name, value in opts.attrs or {} do
			world.workspace:SetAttribute(name, value)
		end
		return world
	end

	local function bootWorld(opts)
		local world = buildWorld(opts)
		world.boot()
		return world
	end

	local function pill(world)
		return world.get(GUI, "Pill")
	end

	local function textOf(percent)
		return string.format(Strings.MapLoading.Loading, percent)
	end

	local function expectNoErrors(world)
		expect(world.errors).toEqual({})
		expect(world.warns).toEqual({})
	end

	t.describe("화면 구성", function()
		t.test(
			"Init 은 PlayerGui 아래에 MapLoading 화면을 만든다(ResetOnSpawn=false, DisplayOrder, 안전 영역)",
			function()
				local world = buildWorld()
				world.init() -- Start 전에도 만들어진다(Init 은 대기하지 않는다)
				local gui = world.gui(GUI)
				expect(gui ~= nil).toBe(true)
				expect(gui.ClassName).toBe("ScreenGui")
				expect(gui.ResetOnSpawn).toBe(false) -- 캐릭터가 다시 태어나도 남아 있어야 한다
				expect(gui.DisplayOrder).toBe(Ui.MapLoading.DisplayOrder)
				expect(gui.DisplayOrder).toBeGreaterThan(Ui.FactionSelect.DisplayOrder)
				expect(gui.ScreenInsets).toBe("ScreenInsets.CoreUISafeInsets")
				expectNoErrors(world)
			end
		)

		t.test(
			"알약은 입력을 막지 않는다(Active=false)·TextScaled·처음에는 숨김, 틀(Hud)도 입력을 막지 않는다",
			function()
				local world = bootWorld()
				local label = pill(world)
				expect(label.ClassName).toBe("TextLabel") -- 버튼이 아니다
				expect(label.Active).toBe(false)
				expect(label.TextScaled).toBe(true)
				expect(label.Visible).toBe(false)
				local hud = world.get(GUI, "Hud")
				expect(hud.Active).toBe(false)
				expect(hud.BackgroundTransparency).toBe(1)
				expect(world.get(GUI, "UITextSizeConstraint").MaxTextSize).toBe(Ui.MapLoading.TextSize)
			end
		)

		t.test(
			"컨트롤러는 Priority 55(진영 선택 50 뒤)이고 외부에 공개하는 함수가 없다",
			function()
				local world = bootWorld()
				local controller = world.controllers.MapLoadingController
				expect(controller.Priority).toBe(55)
				local keys = {}
				for key in controller do
					table.insert(keys, key)
				end
				table.sort(keys)
				expect(keys).toEqual({ "Init", "Name", "Priority", "Start" })
			end
		)

		t.test("같은 이름의 낡은 화면이 있으면 정리하고 하나만 남긴다", function()
			local world = buildWorld()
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
		end)
	end)

	t.describe("표시 흐름", function()
		t.test("서버 속성이 하나도 없으면 문구를 숨긴 채 영원히 걸어 두지 않는다", function()
			local world = bootWorld()
			expect(pill(world).Visible).toBe(false)
			world.step(60)
			expect(pill(world).Visible).toBe(false)
			expect(world.pendingTimers()).toBe(0)
			expectNoErrors(world)
		end)

		t.test("진행률 속성이 오면 보이고 문구는 '맵 생성 중… n%' 다", function()
			local world = bootWorld()
			world.setWorkspaceAttr(PROGRESS, 0)
			expect(pill(world).Visible).toBe(true)
			expect(pill(world).Text).toBe(textOf(0))
			world.setWorkspaceAttr(PROGRESS, 0.37)
			expect(pill(world).Text).toBe(textOf(37))
			world.setWorkspaceAttr(PROGRESS, 0.9)
			expect(pill(world).Text).toBe(textOf(90))
			expectNoErrors(world)
		end)

		t.test("퍼센트는 줄어들지 않고, 준비 완료 전에는 진행률 1 이어도 99% 다", function()
			local world = bootWorld()
			world.setWorkspaceAttr(PROGRESS, 0.6)
			world.setWorkspaceAttr(PROGRESS, 0.2) -- 서버 값이 줄어도
			expect(pill(world).Text).toBe(textOf(60)) -- 화면은 줄지 않는다
			world.setWorkspaceAttr(PROGRESS, 1)
			expect(pill(world).Text).toBe(textOf(99))
			expect(pill(world).Visible).toBe(true)
		end)

		t.test(
			"접속했을 때 이미 진행 중이면 속성이 바뀌기를 기다리지 않고 바로 그린다",
			function()
				local world = bootWorld({ attrs = { [PROGRESS] = 0.55, [READY] = false } })
				expect(pill(world).Visible).toBe(true)
				expect(pill(world).Text).toBe(textOf(55))
			end
		)

		t.test(
			"접속했을 때 이미 준비 완료면 보이지 않는다(기본 설정: 완료 뒤 바로 숨김)",
			function()
				local world = bootWorld({ attrs = { [PROGRESS] = 1, [READY] = true } })
				expect(pill(world).Visible).toBe(false)
				expect(world.pendingTimers()).toBe(0)
			end
		)

		t.test("준비 완료(기본 설정)가 오면 문구가 사라진다", function()
			local world = bootWorld()
			world.setWorkspaceAttr(PROGRESS, 0.8)
			expect(pill(world).Visible).toBe(true)
			world.setWorkspaceAttr(PROGRESS, 1)
			world.setWorkspaceAttr(READY, true)
			expect(pill(world).Visible).toBe(false)
			expect(world.pendingTimers()).toBe(0)
		end)

		t.test(
			"준비 완료 뒤 ReadyHideDelay 동안 100% 로 보이다가 task.delay 한 번으로 숨는다",
			function()
				local world = bootWorld({ readyDelay = READY_DELAY })
				world.setWorkspaceAttr(PROGRESS, 0.7)
				world.setWorkspaceAttr(PROGRESS, 1)
				world.setWorkspaceAttr(READY, true)
				expect(pill(world).Visible).toBe(true)
				expect(pill(world).Text).toBe(textOf(100))
				expect(world.pendingTimers()).toBe(1) -- 숨길 때 한 번 깨어날 예약 하나
				world.step(READY_DELAY - 0.3)
				expect(pill(world).Visible).toBe(true)
				world.step(0.5)
				expect(pill(world).Visible).toBe(false)
				expect(world.pendingTimers()).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
				expectNoErrors(world)
			end
		)

		t.test(
			"같은 프레임의 여러 변경(진행률·완료)은 마지막 값으로 한 번만 그린다",
			function()
				local world = bootWorld({ readyDelay = READY_DELAY })
				local before = world.deferCalls
				world.workspace:SetAttribute(PROGRESS, 0.5)
				world.workspace:SetAttribute(PROGRESS, 1)
				world.workspace:SetAttribute(READY, true)
				world.flush()
				expect(world.deferCalls - before).toBe(1) -- 세 번 바뀌었어도 갱신 예약은 한 번
				expect(pill(world).Text).toBe(textOf(100))
			end
		)

		t.test(
			"실패하면 안내 문구(실패 색)를 FailedShowSeconds 동안 보인 뒤 task.delay 한 번으로 숨긴다",
			function()
				local world = bootWorld()
				world.setWorkspaceAttr(PROGRESS, 0.4)
				world.setWorkspaceAttr(FAILED, "Terrain")
				local label = pill(world)
				expect(label.Visible).toBe(true)
				expect(label.Text).toBe(Strings.MapLoading.Failed)
				local failedColor = Ui.MapLoading.FailedTextColor
				expect(label.TextColor3.R).toBe(failedColor[1])
				expect(label.TextColor3.G).toBe(failedColor[2])
				expect(label.TextColor3.B).toBe(failedColor[3])
				expect(world.pendingTimers()).toBe(1)
				world.step(FAILED_SECONDS - 0.5)
				expect(label.Visible).toBe(true)
				world.step(1)
				expect(label.Visible).toBe(false)
				expect(world.pendingTimers()).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
				expectNoErrors(world)
			end
		)

		t.test(
			"실패 뒤에 완료가 와도 안내 문구가 먼저고, 일반 글자색으로 돌아오지 않는다",
			function()
				local world = bootWorld()
				world.setWorkspaceAttr(FAILED, "Instances")
				world.setWorkspaceAttr(READY, true) -- 서버가 게이트를 열면서 완료를 알려도
				expect(pill(world).Text).toBe(Strings.MapLoading.Failed)
				expect(pill(world).TextColor3.R).toBe(Ui.MapLoading.FailedTextColor[1])
			end
		)

		t.test("진행 중 글자색은 TextColor 다(실패에서 돌아오지 않아도 처음 색)", function()
			local world = bootWorld()
			world.setWorkspaceAttr(PROGRESS, 0.1)
			expect(pill(world).TextColor3.R).toBe(Ui.MapLoading.TextColor[1])
		end)

		t.test(
			"완료를 본 뒤 서버가 다시 닫으면(Ready=false) 숨김 예약을 취소하고 진행 중으로 돌아간다",
			function()
				local world = bootWorld({ readyDelay = READY_DELAY })
				world.setWorkspaceAttr(PROGRESS, 0.5)
				world.setWorkspaceAttr(READY, true)
				expect(world.pendingTimers()).toBe(1)
				world.setWorkspaceAttr(READY, false)
				expect(world.pendingTimers()).toBe(0)
				expect(pill(world).Visible).toBe(true)
				world.step(READY_DELAY * 3)
				expect(pill(world).Visible).toBe(true) -- 취소된 예약이 숨기지 않는다
			end
		)
	end)

	t.describe("갱신은 Attribute 가 바뀔 때만", function()
		t.test("시간만 흘러서는 다시 그리지 않는다(Heartbeat 연결도 예약도 없다)", function()
			local world = bootWorld()
			world.setWorkspaceAttr(PROGRESS, 0.3)
			local deferCalls = world.deferCalls
			world.step(30)
			expect(world.deferCalls).toBe(deferCalls)
			expect(world.pendingTimers()).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			expect(pill(world).Text).toBe(textOf(30))
		end)

		t.test(
			"같은 값을 다시 쓰거나 무관한 속성(MapPlanHash)이 바뀌어도 갱신하지 않는다",
			function()
				local world = bootWorld()
				world.setWorkspaceAttr(PROGRESS, 0.3)
				local deferCalls = world.deferCalls
				world.setWorkspaceAttr(PROGRESS, 0.3)
				world.setWorkspaceAttr(Names.Attr.MapPlanHash, "abc")
				world.setWorkspaceAttr("Other", 1)
				expect(world.deferCalls).toBe(deferCalls)
			end
		)

		t.test("세 속성 각각의 변경이 갱신을 일으킨다", function()
			local world = bootWorld()
			for _, name in { PROGRESS, READY, FAILED } do
				local before = world.deferCalls
				world.setWorkspaceAttr(name, if name == PROGRESS then 0.2 elseif name == READY then false else "Plan")
				expect(world.deferCalls - before).toBe(1)
			end
		end)

		t.test(
			"서버가 보낸 이상한 값(문자열 진행률·숫자 Ready)은 정보 없음으로 본다",
			function()
				local world = bootWorld()
				world.setWorkspaceAttr(PROGRESS, "half")
				world.setWorkspaceAttr(READY, 1)
				expect(pill(world).Visible).toBe(false)
				expectNoErrors(world)
			end
		)
	end)

	t.describe("PC·모바일 배치", function()
		local SCREENS = {
			{ name = "휴대폰 세로 360x640", touch = true, size = { 360, 640 } },
			{ name = "휴대폰 가로 667x375", touch = true, size = { 667, 375 } },
			{ name = "PC 1280x720", touch = false, size = { 1280, 720 } },
			{ name = "PC 1920x1080", touch = false, size = { 1920, 1080 } },
		}

		for _, screen in SCREENS do
			t.test(
				screen.name .. ": UIScale 은 플랫폼 배율이고 알약은 MapLoadingState.layout 자리에 있다",
				function()
					local world = bootWorld({ touchOnly = screen.touch, screen = screen.size })
					local scale = if screen.touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
					expect(world.get(GUI, "UIScale").Scale).toBe(scale)
					-- Hud 틀은 1/배율 로 줄여서 화면 크기와 정확히 같다
					local hud = world.get(GUI, "Hud")
					expect(hud.Size.XScale).toBeNear(1 / scale, 1e-9)
					expect(hud.Size.YScale).toBeNear(1 / scale, 1e-9)
					local rect = MapLoadingState.layout(
						Ui.MapLoading,
						{ w = screen.size[1] / scale, h = screen.size[2] / scale }
					)
					local label = pill(world)
					expect(label.Position.XOffset).toBe(math.floor(rect.x))
					expect(label.Position.YOffset).toBe(math.floor(rect.y))
					expect(label.Size.XOffset).toBe(math.floor(rect.w))
					expect(label.Size.YOffset).toBe(math.floor(rect.h))
					-- 화면(배율 적용 전 px) 밖으로 나가지 않는다
					expect(label.Position.XOffset + label.Size.XOffset <= screen.size[1] / scale).toBe(true)
					expect(label.Position.YOffset + label.Size.YOffset <= screen.size[2] / scale).toBe(true)
				end
			)
		end

		t.test("화면 크기가 바뀌면(AbsoluteSize 신호) 알약 자리를 다시 계산한다", function()
			local world = bootWorld({ screen = { 1280, 720 } })
			local gui = world.gui(GUI)
			local before = pill(world).Position.YOffset
			gui.AbsoluteSize = world.Vector2.new(640, 360)
			local rect = MapLoadingState.layout(Ui.MapLoading, { w = 640, h = 360 })
			expect(pill(world).Position.YOffset).toBe(math.floor(rect.y))
			expect(pill(world).Position.YOffset).never.toBe(before)
		end)

		t.test(
			"Render 때 키보드 연결 등으로 플랫폼 배율이 바뀌면 UIScale·Hud 틀이 따라간다",
			function()
				local world = bootWorld({ touchOnly = true })
				expect(world.get(GUI, "UIScale").Scale).toBe(Platform.Mobile.UiScale)
				world.uis.KeyboardEnabled = true -- 블루투스 키보드 연결
				world.uis.MouseEnabled = true -- 마우스까지 연결(키보드만으로는 터치 판정 유지)
				world.setWorkspaceAttr(PROGRESS, 0.5)
				expect(world.get(GUI, "UIScale").Scale).toBe(Platform.Pc.UiScale)
				expect(world.get(GUI, "Hud").Size.XScale).toBeNear(1 / Platform.Pc.UiScale, 1e-9)
			end
		)
	end)

	t.describe("PlayerGui 가 늦게 생기는 경우와 정리", function()
		t.test(
			"PlayerGui 가 아직 없으면 Init 은 기다리지 않고, Start 가 기다렸다가 화면을 만든다",
			function()
				local world = buildWorld({ noPlayerGui = true })
				world.init()
				expect(world.gui(GUI)).toBeNil()
				world.start()
				world.playerGui.Parent = world.player -- 나중에 생긴다
				world.step(1)
				expect(world.gui(GUI) ~= nil).toBe(true)
				world.setWorkspaceAttr(PROGRESS, 0.2)
				expect(pill(world).Text).toBe(textOf(20))
				expectNoErrors(world)
			end
		)

		t.test(
			"WaitForChildTimeout 안에 PlayerGui 가 안 나타나면 오류를 기록하고 화면을 만들지 않는다",
			function()
				local world = buildWorld({ noPlayerGui = true })
				world.boot()
				world.step(Ui.MapLoading.WaitForChildTimeout + 1)
				expect(world.logCount("Error", "PlayerGui")).toBe(1)
				expect(world.gui(GUI)).toBeNil()
				world.setWorkspaceAttr(PROGRESS, 0.2) -- 화면이 없어도 속성 변경이 오류를 내지 않는다
				expect(world.errors).toEqual({})
			end
		)

		t.test(
			"플레이어가 사라지면(Destroying) 화면·연결·숨김 예약이 모두 정리된다",
			function()
				local world = bootWorld({ readyDelay = READY_DELAY })
				world.setWorkspaceAttr(PROGRESS, 0.5)
				world.setWorkspaceAttr(READY, true)
				local gui = world.gui(GUI)
				expect(world.pendingTimers()).toBe(1)
				world.player.Destroying:Fire()
				expect(world.isDestroyed(gui)).toBe(true)
				expect(world.pendingTimers()).toBe(0)
				for _, name in { PROGRESS, READY, FAILED } do
					expect(world.workspace:GetAttributeChangedSignal(name):Count()).toBe(0)
				end
				world.setWorkspaceAttr(PROGRESS, 0.9) -- 정리된 뒤의 변경은 아무 일도 하지 않는다
				world.step(10)
				expectNoErrors(world)
			end
		)
	end)
end
