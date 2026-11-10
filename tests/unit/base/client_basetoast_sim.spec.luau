--!nonstrict
-- 8단계 기지 반파·재건 알림(Controllers/BaseController + Ui/BaseToastView) 시뮬레이션 스펙. 계약: docs/stages/stage-8.md §3.10·§6·§9.2, 결정 D-207.
-- 사양: "기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다." (군인에게 알림) · "PC·모바일 모두 지원".
-- 진짜 컨트롤러·View·순수 규칙(BaseUiState)을 ClientWorld(opts.base)의 가짜 Roblox 세계에서 실행한다(시간은 world.stepClient 의 가짜 시계, 서버 이벤트는 world.fireBaseStatus).
-- 확인하는 것: 문구('반파 — N분'·'재건 완료')·중복 이벤트 한 번·접속 동기화(진영이 대상일 때만, 이벤트와 겹쳐도 한 번)·페이드·만료·MaxVisible 상한·ResetOnSpawn=false·배율·
--   잘못된 페이로드 무시·Rebuilt 가 반파 토스트와 이전 키를 정리·Heartbeat 연결은 토스트 있는 동안만·Init 은 구독하지 않음·정리.
-- 확인하지 못하는 것: 실제 렌더링(색·글자 모양)·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local BaseConfig = t.load("shared/Config/Base")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")

	local GUI = "BaseToast"
	local REMOTE = Names.Remote.BaseStatusChanged
	local CLIENT = BaseConfig.Client
	local TOAST = Ui.BaseToast
	local ATTR_STATE, ATTR_AT = Names.Attr.BaseState, Names.Attr.BaseRebuildAt
	local HALF, REBUILT = Names.BaseEvent.HalfDestroyed, Names.BaseEvent.Rebuilt
	local REBUILD_SECONDS = BaseConfig.RebuildSeconds
	local BASE_A, BASE_B = "BaseNorth", "BaseSouthwest"
	local DT = 0.05

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "BaseController" },
			base = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			noPlayerGui = o.noPlayerGui,
			config = o.config,
		})
		world.player.UserId = 7
		world.boot()
		if o.faction ~= false then
			world.setFaction(o.faction or "Military")
		end
		return world
	end

	local function half(world, baseId, secondsLeft)
		local now = world.serverTime()
		return world.baseStatusPayload({
			BaseId = baseId or BASE_A,
			Event = HALF,
			RebuildAt = now + (secondsLeft or REBUILD_SECONDS),
			ServerTime = now,
		})
	end

	local function rebuilt(world, baseId)
		return world.baseStatusPayload({ BaseId = baseId or BASE_A, Event = REBUILT, RebuildAt = 0 })
	end

	local function texts(world)
		local out = {}
		for _, row in world.toastRows() do
			table.insert(out, row.Text)
		end
		return out
	end

	local function halfText(baseId, minutes)
		return string.format(Strings.Base.HalfDestroyed, Strings.Base.Names[baseId], minutes)
	end

	local function rebuiltText(baseId)
		return string.format(Strings.Base.Rebuilt, Strings.Base.Names[baseId])
	end

	local function controllerState(world)
		return world.controllers.BaseController.getState()
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.describe("이벤트 수신 → 문구", function()
		t.test("반파: '<기지> 반파 — N분 뒤 재건'(남은 시간 올림·최소 1분)", function()
			local world = newWorld()
			world.fireBaseStatus(half(world, BASE_A, REBUILD_SECONDS))
			expect(texts(world)).toEqual({ halfText(BASE_A, 30) })
			world.fireBaseStatus(half(world, BASE_B, 61))
			expect(texts(world)[1]).toBe(halfText(BASE_B, 2))
			world.fireBaseStatus(half(world, "BaseElsewhere", 1))
			expect(texts(world)[1]).toBe(string.format(Strings.Base.HalfDestroyed, Strings.Base.UnknownName, 1))
			noProblems(world)
		end)

		t.test(
			"재건: '<기지> 재건 완료'이고 그 기지의 반파 토스트는 사라진다(다른 기지 것은 남는다)",
			function()
				local world = newWorld()
				world.fireBaseStatus(half(world, BASE_A))
				world.fireBaseStatus(half(world, BASE_B))
				world.fireBaseStatus(rebuilt(world, BASE_A))
				local shown = texts(world)
				expect(shown).toEqual({ rebuiltText(BASE_A), halfText(BASE_B, 30) })
				noProblems(world)
			end
		)

		t.test("남은 시간 글자는 시간이 흐르면 줄어든다(서버 시각 기준)", function()
			local world = newWorld()
			world.fireBaseStatus(half(world, BASE_A, 125)) -- 3분(올림)
			expect(texts(world)[1]).toBe(halfText(BASE_A, 3))
			world.stepClient(CLIENT.ToastSeconds - 1)
			expect(texts(world)[1]).toBe(halfText(BASE_A, 2)) -- 6초 지나 남은 119초 → 2분
		end)

		t.test("같은 이벤트가 또 와도 토스트는 한 번만 보인다", function()
			local world = newWorld()
			local payload = half(world, BASE_A)
			world.fireBaseStatus(payload)
			world.fireBaseStatus(payload)
			world.fireBaseStatus({
				BaseId = payload.BaseId,
				Event = payload.Event,
				RebuildAt = payload.RebuildAt + 0.4, -- 정수 부분이 같으면 같은 반파
				ServerTime = payload.ServerTime,
			})
			expect(#world.toastRows()).toBe(1)
			expect(controllerState(world).SeenCount).toBe(1)
		end)

		t.test(
			"가장 최근 MaxVisible 개만 보이고 최신이 위, 넘치면 오래된 것부터 지운다",
			function()
				local world = newWorld()
				for index = 1, CLIENT.MaxVisible + 2 do
					world.fireBaseStatus(half(world, "Base" .. index))
					world.stepClient(DT)
				end
				local rows = world.toastRows()
				expect(#rows).toBe(CLIENT.MaxVisible)
				local newest = CLIENT.MaxVisible + 2
				expect(rows[1].Text).toBe(string.format(Strings.Base.HalfDestroyed, Strings.Base.UnknownName, 30))
				expect(controllerState(world).ToastCount).toBe(CLIENT.MaxVisible)
				expect(controllerState(world).ToastKeys[CLIENT.MaxVisible]).toBe(
					string.format("Base%d|%s|%.0f", newest, HALF, math.floor(world.serverTime() - DT + REBUILD_SECONDS))
				)
			end
		)

		t.test(
			"같은 프레임에 이벤트가 여러 개 와도 화면 갱신은 한 번으로 합쳐진다",
			function()
				local world = newWorld()
				local gui = world.gui(GUI)
				world.fireBaseStatus(half(world, BASE_A))
				world.fireBaseStatus(half(world, BASE_B))
				expect(world.gui(GUI)).toBe(gui)
				expect(#world.toastRows()).toBe(2)
			end
		)
	end)

	t.describe("잘못된 페이로드는 무시한다", function()
		local function bad(world)
			local good = half(world, BASE_A)
			local function with(key, value)
				local copy = {
					BaseId = good.BaseId,
					Event = good.Event,
					RebuildAt = good.RebuildAt,
					ServerTime = good.ServerTime,
				}
				copy[key] = value
				return copy
			end
			return {
				"문자열",
				123,
				{},
				with("BaseId", 5),
				with("BaseId", ""),
				with("BaseId", string.rep("x", CLIENT.MaxIdLength + 1)),
				with("Event", "Exploded"),
				with("Event", nil),
				with("ServerTime", 0 / 0),
				with("ServerTime", "now"),
				with("RebuildAt", 0), -- 반파는 재건 시각 > 0
				with("RebuildAt", math.huge),
				with("RebuildAt", "soon"),
			}
		end

		t.test("형식·길이·종류가 어긋나면 토스트도 키도 남기지 않는다", function()
			local world = newWorld()
			for index, payload in bad(world) do
				world.fireBaseStatus(payload)
				expect({ index, #world.toastRows() }).toEqual({ index, 0 })
			end
			expect(controllerState(world).ToastCount).toBe(0)
			expect(controllerState(world).SeenCount).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			noProblems(world)
		end)

		t.test("BaseId 가 MaxIdLength 와 같으면 받는다(경계)", function()
			local world = newWorld()
			world.fireBaseStatus(half(world, string.rep("x", CLIENT.MaxIdLength)))
			expect(#world.toastRows()).toBe(1)
		end)
	end)

	t.describe("접속 동기화: 이미 반파인 기지(진영이 알림 대상일 때만)", function()
		t.test(
			"군인이 되면 폴더 Attribute 의 반파 기지를 한 번 알린다(Intact·지난 재건 시각·잘못된 값은 알림 없음)",
			function()
				local world = newWorld({ faction = false })
				local now = world.serverTime()
				world.setBaseFolder(BASE_A, { [ATTR_STATE] = HALF, [ATTR_AT] = now + 600 })
				world.setBaseFolder(BASE_B, { [ATTR_STATE] = "Intact", [ATTR_AT] = 0 })
				world.setBaseFolder("BaseOld", { [ATTR_STATE] = HALF, [ATTR_AT] = now - 1 })
				world.setBaseFolder("BaseBad", { [ATTR_STATE] = HALF, [ATTR_AT] = "soon" })
				expect(#world.toastRows()).toBe(0)
				world.setFaction("Military")
				expect(texts(world)).toEqual({ halfText(BASE_A, 10) })
				expect(controllerState(world).SyncedFor).toBe("Military")
				noProblems(world)
			end
		)

		t.test("민간인·괴수 진영이거나 진영을 아직 고르지 않았으면 읽지 않는다", function()
			for _, faction in { "Civilian", "Monster", false } do
				local world = newWorld({ faction = faction })
				world.setBaseFolder(BASE_A, { [ATTR_STATE] = HALF, [ATTR_AT] = world.serverTime() + 600 })
				world.stepClient(DT)
				expect({ tostring(faction), #world.toastRows() }).toEqual({ tostring(faction), 0 })
				expect(controllerState(world).SyncedFor).toBeNil()
			end
		end)

		t.test(
			"이미 군인으로 접속해 있고 맵 폴더가 늦게 생겨도(WaitForChild) 한 번 알린다",
			function()
				local world = newWorld()
				expect(#world.toastRows()).toBe(0)
				world.setBaseFolder(BASE_A, { [ATTR_STATE] = HALF, [ATTR_AT] = world.serverTime() + 300 })
				world.stepClient(0.5) -- WaitForChild 가 다음 확인 때 찾는다
				expect(texts(world)).toEqual({ halfText(BASE_A, 5) })
			end
		)

		t.test("이벤트와 접속 동기화가 같은 반파를 알려도 한 번만 보인다", function()
			local world = newWorld({ faction = false })
			local payload = half(world, BASE_A)
			world.fireBaseStatus(payload)
			world.setBaseFolder(BASE_A, { [ATTR_STATE] = HALF, [ATTR_AT] = payload.RebuildAt })
			world.setFaction("Military")
			expect(#world.toastRows()).toBe(1)
		end)

		t.test("JoinSync = false 면 읽지 않는다(이벤트는 그대로 받는다)", function()
			local world = newWorld({
				faction = false,
				config = function(config)
					config.Base.Client.JoinSync = false
				end,
			})
			world.setBaseFolder(BASE_A, { [ATTR_STATE] = HALF, [ATTR_AT] = world.serverTime() + 600 })
			world.setFaction("Military")
			expect(#world.toastRows()).toBe(0)
			world.fireBaseStatus(half(world, BASE_B))
			expect(#world.toastRows()).toBe(1)
		end)

		t.test(
			"진영이 대상이 아니게 되면 알림을 모두 비우고, 다시 군인이 되면 한 번 더 읽는다",
			function()
				local world = newWorld({ faction = false })
				world.setBaseFolder(BASE_A, { [ATTR_STATE] = HALF, [ATTR_AT] = world.serverTime() + 600 })
				world.setFaction("Military")
				expect(#world.toastRows()).toBe(1)
				world.setFaction("Civilian")
				expect(#world.toastRows()).toBe(0)
				expect(controllerState(world).SeenCount).toBe(0)
				expect(controllerState(world).SyncedFor).toBeNil()
				world.setFaction("Military")
				expect(#world.toastRows()).toBe(1)
			end
		)
	end)

	t.describe("페이드·만료·Heartbeat", function()
		t.test(
			"남은 시간이 FadeSeconds 보다 길면 불투명, 그 안에서는 투명해지고 ToastSeconds 에 사라진다",
			function()
				local world = newWorld()
				world.fireBaseStatus(half(world, BASE_A))
				local row = world.toastRows()[1]
				expect(row.TextTransparency).toBe(0)
				expect(row.BackgroundTransparency).toBeNear(TOAST.BackgroundTransparency, 1e-9)

				world.stepClient(CLIENT.ToastSeconds - TOAST.FadeSeconds / 2) -- 남은 시간 = Fade / 2 → Alpha 0.5
				row = world.toastRows()[1]
				expect(row.TextTransparency).toBeNear(0.5, 0.05)
				expect(row.BackgroundTransparency).toBeNear(1 - (1 - TOAST.BackgroundTransparency) * 0.5, 0.05)

				world.stepClient(TOAST.FadeSeconds / 2 + DT)
				expect(#world.toastRows()).toBe(0)
				expect(controllerState(world).ToastCount).toBe(0)
			end
		)

		t.test("ToastSeconds 직전까지 보이고 그때 사라진다(경계)", function()
			local world = newWorld()
			world.fireBaseStatus(half(world, BASE_A))
			world.stepClient(CLIENT.ToastSeconds - 0.2)
			expect(#world.toastRows()).toBe(1)
			world.stepClient(0.3)
			expect(#world.toastRows()).toBe(0)
		end)

		t.test("Heartbeat 연결은 토스트가 있는 동안만 하나다(없을 때·여러 개일 때)", function()
			local world = newWorld()
			expect(world.heartbeatCount()).toBe(0)
			world.fireBaseStatus(half(world, BASE_A))
			expect(world.heartbeatCount()).toBe(1)
			expect(controllerState(world).Ticking).toBe(true)
			world.fireBaseStatus(half(world, BASE_B))
			expect(world.heartbeatCount()).toBe(1)
			world.stepClient(CLIENT.ToastSeconds + 1)
			expect(world.heartbeatCount()).toBe(0)
			expect(controllerState(world).Ticking).toBe(false)
			world.fireBaseStatus(half(world, BASE_A, 700)) -- 새 반파(재건 시각이 달라 새 알림)
			expect(world.heartbeatCount()).toBe(1)
		end)

		t.test(
			"재건 토스트가 남아 있는 동안은 Heartbeat 가 하나이고 만료되면 끊긴다",
			function()
				local world = newWorld()
				world.fireBaseStatus(half(world, BASE_A))
				world.fireBaseStatus(rebuilt(world, BASE_A))
				expect(controllerState(world).ToastCount).toBe(1)
				expect(world.heartbeatCount()).toBe(1)
				world.stepClient(CLIENT.ToastSeconds + 1)
				expect(world.heartbeatCount()).toBe(0)
			end
		)
	end)

	t.describe(
		"Rebuilt 가 이전 키를 정리한다(반파·재건이 반복돼도 계속 보이고 키가 쌓이지 않는다)",
		function()
			t.test("반파 → 재건 → 새 반파 → 재건이 모두 보인다", function()
				local world = newWorld()
				for cycle = 1, 5 do
					world.fireBaseStatus(half(world, BASE_A, REBUILD_SECONDS - cycle))
					expect({ cycle, texts(world)[1] }).toEqual({ cycle, halfText(BASE_A, 30) })
					world.fireBaseStatus(rebuilt(world, BASE_A))
					expect({ cycle, texts(world)[1] }).toEqual({ cycle, rebuiltText(BASE_A) })
					expect(controllerState(world).SeenCount).toBe(1) -- 재건 키 하나만
					world.stepClient(CLIENT.ToastSeconds + 1)
					expect(#world.toastRows()).toBe(0)
				end
				noProblems(world)
			end)

			t.test("같은 재건이 또 와도 한 번만 보인다", function()
				local world = newWorld()
				world.fireBaseStatus(half(world, BASE_A))
				world.fireBaseStatus(rebuilt(world, BASE_A))
				world.fireBaseStatus(rebuilt(world, BASE_A))
				expect(#world.toastRows()).toBe(1)
			end)
		end
	)

	t.describe("화면: ScreenGui 'BaseToast'", function()
		t.test("ResetOnSpawn=false·표시 순서는 Config·읽기 전용(입력을 받지 않음)", function()
			local world = newWorld()
			world.fireBaseStatus(half(world, BASE_A))
			local gui = world.gui(GUI)
			expect(gui.ResetOnSpawn).toBe(false)
			expect(gui.DisplayOrder).toBe(TOAST.DisplayOrder)
			expect(TOAST.DisplayOrder > 48 and TOAST.DisplayOrder < 50).toBe(true)
			local row = world.toastRows()[1]
			expect(row.Frame.Active).toBe(false)
			expect(row.Label.Active).toBe(false)
			expect(row.Label.TextScaled).toBe(false)
			expect(row.Label.TextSize).toBe(TOAST.TextSize)
			for _, descendant in gui:GetDescendants() do
				expect(descendant.ClassName == "TextButton" or descendant.ClassName == "ImageButton").toBe(false)
			end
			-- 반파·재건은 종류별 색
			world.fireBaseStatus(rebuilt(world, BASE_B))
			local rows = world.toastRows()
			local function rgb(color)
				return { color.R, color.G, color.B }
			end
			expect(rgb(rows[1].BackgroundColor3)).toEqual(TOAST.RebuiltColor)
			expect(rgb(rows[2].BackgroundColor3)).toEqual(TOAST.HalfDestroyedColor)
		end)

		t.test("UIScale = Config.Platform: PC 1.0·모바일(터치만) 배율, 틀 크기는 1/배율", function()
			local pc = newWorld()
			expect(pc.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Pc.UiScale)
			local mobile = newWorld({ touchOnly = true, screen = { 844, 390 } })
			expect(mobile.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
			expect(mobile.get(GUI, "Hud").Size.XScale).toBeNear(1 / Platform.Mobile.UiScale, 1e-9)
		end)

		t.test("같은 줄 Instance 를 재사용하고 쓰지 않는 줄은 숨긴다", function()
			local world = newWorld()
			world.fireBaseStatus(half(world, BASE_A))
			world.fireBaseStatus(half(world, BASE_B))
			local before = world.toastRows({ includeHidden = true })
			expect(#before).toBe(2)
			world.stepClient(CLIENT.ToastSeconds + 1)
			expect(#world.toastRows()).toBe(0)
			local hidden = world.toastRows({ includeHidden = true })
			expect(#hidden).toBe(2)
			expect(hidden[1].Frame).toBe(before[1].Frame)
			world.fireBaseStatus(half(world, BASE_A, 700))
			expect(#world.toastRows({ includeHidden = true })).toBe(2)
			expect(world.toastRows()[1].Frame).toBe(before[1].Frame)
		end)

		t.test("낡은 BaseToast 가 남아 있으면 정리하고 새로 붙인다(하나만)", function()
			local world = ClientWorld.new({ controllers = { "BaseController" }, base = true })
			local stale = world.newInstance("ScreenGui")
			stale.Name = GUI
			stale.Parent = world.playerGui
			world.boot()
			expect(world.isDestroyed(stale)).toBe(true)
			expect(world.gui(GUI)).never.toBeNil()
		end)

		t.test(
			"PlayerGui 가 늦게 생기면 Start 가 기다렸다가 만든다(Init 은 대기하지 않는다), 그 사이 받은 알림도 그려진다",
			function()
				local world = newWorld({ noPlayerGui = true })
				expect(world.playerGui:FindFirstChild(GUI)).toBeNil()
				world.fireBaseStatus(half(world, BASE_A))
				world.playerGui.Parent = world.player
				world.stepClient(0.5)
				expect(world.gui(GUI)).never.toBeNil()
				expect(texts(world)).toEqual({ halfText(BASE_A, 30) })
			end
		)
	end)

	t.describe("수명주기", function()
		t.test("Init 은 서버 통신(Net 구독)을 하지 않고 Start 가 구독한다", function()
			local world = ClientWorld.new({ controllers = { "BaseController" }, base = true })
			world.player.UserId = 7
			world.init()
			expect(world.clientEvents[REMOTE]).toBeNil()
			expect(world.heartbeatCount()).toBe(0)
			world.start()
			expect(world.clientEvents[REMOTE]).never.toBeNil()
			expect(world.heartbeatCount()).toBe(0) -- 토스트가 없으면 Heartbeat 연결이 없다
		end)

		t.test(
			"플레이어가 나가면(Destroying) 화면·Heartbeat 가 정리되고 이후 이벤트는 무시된다",
			function()
				local world = newWorld()
				world.fireBaseStatus(half(world, BASE_A))
				local gui = world.gui(GUI)
				world.player.Destroying:Fire()
				world.flush()
				expect(world.isDestroyed(gui)).toBe(true)
				expect(world.heartbeatCount()).toBe(0)
				world.fireBaseStatus(half(world, BASE_B))
				world.stepClient(1)
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test("화면 크기가 바뀌어도(카메라 ViewportSize) 오류 없이 다시 놓인다", function()
			local world = newWorld()
			world.fireBaseStatus(half(world, BASE_A))
			local before = world.toastRows()[1].Position
			world.setViewport(360, 640)
			world.flush()
			local after = world.toastRows()[1].Position
			expect(after.XOffset).never.toBe(before.XOffset)
			noProblems(world)
		end)
	end)
end
