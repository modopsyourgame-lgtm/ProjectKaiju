--!nonstrict
-- 6a단계 차량 소환 창(Controllers/VehicleController + Ui/VehicleSummonView) 시뮬레이션 스펙. 계약: docs/stages/stage-6a.md §3.9·§6·§9.2.
-- 사양: "지상 차량과 항공기는 기지에서 소환한다." "서버 권한: 소환은 서버에서만 확정한다." "PC 와 모바일 모두 지원."
-- 진짜 컨트롤러·View·순수 규칙(VehicleUiState)을 ClientWorld(opts.vehicle)의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계).
-- 확인하는 것: 열기 버튼(군대·살아 있을 때만, 괴수 선택 버튼 자리)·V 키(채팅 중·처리된 입력 무시)·창 열기/닫기·열 때와 주기마다 스냅샷 조회·줄 상태(잠김·쿨다운·패드·사용할 수 없음)·
--   소환 요청(차량 ID 문자열 하나, 응답 대기 중 중복 클릭 무시)·결과 메시지와 만료·낡은 스냅샷 무시·해금 표(DataController)·진영 변경 시 닫힘·ResetOnSpawn=false·모바일 배율·정리·Heartbeat 연결 없음.
-- 확인하지 못하는 것: 실제 렌더링(색·글자·겹침)·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local VehicleConfig = t.load("shared/Config/Vehicle")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings").Vehicle
	local ItemStrings = t.load("shared/Config/Strings").Items
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")

	local GUI, OPEN_GUI = "VehicleSummon", "VehicleSummonOpen"
	local GET_STATE, SUMMON = Names.Remote.VehicleGetState, Names.Remote.VehicleSummon
	local TANK, LAUNCHER, FIGHTER = Names.Item.Mil_Tank_T1, Names.Item.Mil_MissileLauncher_T1, Names.Item.Mil_Fighter_T1
	local DESTROYER = Names.Item.Mil_Destroyer_T1 -- 7a: 함선도 켜졌다(소환이 꺼진 종류는 이제 기본 설정에 없다 — Disabled 는 설정을 끄고 확인)
	local POLL = VehicleConfig.Client.SnapshotPollSeconds
	local CLEAR = VehicleConfig.Client.ResultClearSeconds

	-- 소환 컨트롤러가 든 세계. DataController 는 가짜(해금 표만 준다): opts.unlocked = { [ID] = true }
	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "VehicleController" },
			vehicle = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			noPlayerGui = o.noPlayerGui,
			config = o.config,
		})
		local Signal = world.loadShared("Util/Signal")
		local profile = { Unlocked = o.unlocked or { [TANK] = true, [LAUNCHER] = true } }
		world.profile = profile
		world.profileChanged = Signal.new()
		world.controllers.DataController = {
			getProfile = function()
				return if o.noProfile then nil else profile
			end,
			ProfileChanged = world.profileChanged,
		}
		world.player.UserId = 7
		world.boot()
		if o.human ~= false then
			world.addLocalHuman({ faction = o.faction or "Military" })
		end
		return world
	end

	local function openButton(world)
		return world.get(OPEN_GUI, "OpenButton")
	end

	local function backdrop(world)
		return world.get(GUI, "Backdrop")
	end

	local function rowPart(world, vehicleId, part)
		return world.get(GUI, "Row_" .. vehicleId .. "." .. part)
	end

	local function statusOf(world, vehicleId)
		return rowPart(world, vehicleId, "Status").Text
	end

	local function summonButton(world, vehicleId)
		return rowPart(world, vehicleId, "Summon")
	end

	local function open(world)
		world.click(openButton(world))
	end

	local function getStateCount(world)
		return #world.requestsTo(GET_STATE)
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.describe("열기 버튼: 군대 진영이 살아 있을 때만", function()
		t.test(
			"처음(진영 선택 전)에는 숨김, 군대·살아 있음에서 보이고 글자는 Strings.Vehicle.OpenButton",
			function()
				local world = buildWorld({ human = false })
				expect(openButton(world).Visible).toBe(false)
				world.addLocalHuman({ faction = "Military" })
				expect(openButton(world).Visible).toBe(true)
				expect(openButton(world).Text).toBe(Strings.OpenButton)
				noProblems(world)
			end
		)

		t.test("민간인·괴수·죽었을 때·스폰 중에는 숨김", function()
			local world = buildWorld()
			for _, faction in { "Civilian", "Monster" } do
				world.setFaction(faction)
				expect(openButton(world).Visible).toBe(false)
			end
			world.setFaction("Military")
			expect(openButton(world).Visible).toBe(true)
			for _, phase in { "Dead", "Spawning" } do
				world.setPhase(phase)
				expect(openButton(world).Visible).toBe(false)
			end
			world.setPhase("Alive")
			expect(openButton(world).Visible).toBe(true)
		end)

		t.test(
			"자리는 VehicleUiState.openButtonRect(괴수 선택 버튼과 같은 자리): 위쪽 가운데·크기는 Config",
			function()
				for _, screen in { { 1280, 720 }, { 360, 640 }, { 844, 390 } } do
					local world = buildWorld({ screen = screen })
					local scale = world.gui(GUI):FindFirstChild("UIScale").Scale
					local rect = VehicleUiState.openButtonRect(Ui, { w = screen[1] / scale, h = screen[2] / scale })
					local button = openButton(world)
					expect(button.AnchorPoint.X).toBe(0.5)
					expect(button.Position.XScale).toBe(0.5)
					expect(button.Position.YOffset).toBeNear(rect.y, 1e-9)
					expect(button.Size.XOffset).toBe(Ui.VehicleSummon.OpenButtonSize[1])
					expect(button.Size.YOffset).toBe(Ui.VehicleSummon.OpenButtonSize[2])
				end
			end
		)
	end)

	t.describe("화면 구성", function()
		t.test("ScreenGui 둘: ResetOnSpawn=false·표시 순서는 Config·창은 처음에 닫혀 있다", function()
			local world = buildWorld()
			expect(world.gui(GUI).ResetOnSpawn).toBe(false)
			expect(world.gui(GUI).DisplayOrder).toBe(Ui.VehicleSummon.DisplayOrder)
			expect(world.gui(OPEN_GUI).ResetOnSpawn).toBe(false)
			expect(world.gui(OPEN_GUI).DisplayOrder).toBe(Ui.VehicleSummon.OpenButtonDisplayOrder)
			expect(backdrop(world).Visible).toBe(false)
		end)

		t.test("캐릭터가 다시 태어나도 같은 화면이 남는다", function()
			local world = buildWorld()
			local gui, openGui = world.gui(GUI), world.gui(OPEN_GUI)
			world.addLocalHuman({ faction = "Military" })
			expect(world.gui(GUI) == gui).toBe(true)
			expect(world.gui(OPEN_GUI) == openGui).toBe(true)
			expect(world.isDestroyed(gui)).toBe(false)
		end)

		t.test("UIScale = Config.Platform: PC 1.0·모바일(터치만) 배율, 틀 크기는 1/배율", function()
			local pc = buildWorld()
			expect(pc.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Pc.UiScale)
			local mobile = buildWorld({ touchOnly = true, screen = { 844, 390 } })
			expect(mobile.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
			expect(mobile.gui(OPEN_GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
			expect(backdrop(mobile).Size.XScale).toBeNear(1 / Platform.Mobile.UiScale, 1e-9)
		end)

		t.test(
			"PlayerGui 가 늦게 생기면 Start 가 기다렸다가 만든다(Init 은 대기하지 않는다)",
			function()
				local world = buildWorld({ noPlayerGui = true, human = false })
				expect(world.playerGui:FindFirstChild(GUI)).toBeNil()
				world.playerGui.Parent = world.player
				world.step(0.5)
				expect(world.gui(GUI)).never.toBeNil()
				expect(world.gui(OPEN_GUI)).never.toBeNil()
			end
		)

		t.test("낡은 VehicleSummon 이 남아 있으면 정리하고 새로 붙인다(하나만)", function()
			local world = ClientWorld.new({ controllers = { "VehicleController" }, vehicle = true })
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

	t.describe("창 열기·닫기와 V 키", function()
		t.test(
			"열기 버튼 → 창이 열리고 스냅샷을 한 번 조회한다. 닫기 버튼·막(바깥)을 누르면 닫힌다",
			function()
				local world = buildWorld()
				expect(getStateCount(world)).toBe(0) -- 열기 전에는 서버에 묻지 않는다
				open(world)
				expect(backdrop(world).Visible).toBe(true)
				expect(getStateCount(world)).toBe(1)
				expect(world.get(GUI, "Title").Text).toBe(Strings.WindowTitle)
				world.click(world.get(GUI, "Close"))
				expect(backdrop(world).Visible).toBe(false)
				open(world)
				expect(backdrop(world).Visible).toBe(true)
				world.click(backdrop(world))
				expect(backdrop(world).Visible).toBe(false)
				noProblems(world)
			end
		)

		t.test("V 키로 열고 한 번 더 누르면 닫는다", function()
			local world = buildWorld()
			world.key("V")
			expect(backdrop(world).Visible).toBe(true)
			world.key("V")
			expect(backdrop(world).Visible).toBe(false)
		end)

		t.test("처리된 입력(gameProcessed)·글자 입력 중·다른 키는 무시한다", function()
			local world = buildWorld()
			world.key("V", true)
			expect(backdrop(world).Visible).toBe(false)
			world.input.focusTextBox(world.newInstance("TextBox"))
			world.key("V")
			expect(backdrop(world).Visible).toBe(false)
			world.input.focusTextBox(nil)
			world.key("B")
			expect(backdrop(world).Visible).toBe(false)
			expect(getStateCount(world)).toBe(0)
		end)

		t.test("열기 버튼이 안 보이는 상태(민간인·죽음)에서는 V 키도 열지 않는다", function()
			local world = buildWorld({ faction = "Civilian" })
			world.key("V")
			expect(backdrop(world).Visible).toBe(false)
			world.setFaction("Military")
			world.setPhase("Dead")
			world.key("V")
			expect(backdrop(world).Visible).toBe(false)
			expect(getStateCount(world)).toBe(0)
		end)

		t.test("진영이 바뀌거나 죽으면 열린 창이 닫히고 조회를 멈춘다", function()
			for _, change in
				{
					function(world)
						world.setFaction("Civilian")
					end,
					function(world)
						world.setPhase("Dead")
					end,
				}
			do
				local world = buildWorld()
				open(world)
				expect(backdrop(world).Visible).toBe(true)
				change(world)
				expect(backdrop(world).Visible).toBe(false)
				local count = getStateCount(world)
				world.step(POLL * 3)
				expect(getStateCount(world)).toBe(count)
				expect(world.pendingTimers()).toBeLessThanOrEqual(1) -- 남은 것은 깨어나서 끝낼 폴링 스레드뿐
			end
		end)
	end)

	t.describe("스냅샷 조회와 줄 상태", function()
		t.test(
			"창이 열려 있는 동안 SnapshotPollSeconds 마다 다시 조회하고 닫으면 멈춘다",
			function()
				local world = buildWorld()
				open(world)
				expect(getStateCount(world)).toBe(1)
				world.step(POLL)
				expect(getStateCount(world)).toBe(2)
				world.step(POLL)
				expect(getStateCount(world)).toBe(3)
				world.click(world.get(GUI, "Close"))
				world.step(POLL * 3)
				expect(getStateCount(world)).toBe(3)
			end
		)

		t.test(
			"기존 군 차량과 편성 차량이 표시되고 해금 여부에 따라 소환 상태가 달라진다",
			function()
				local world = buildWorld({ unlocked = { [TANK] = true, [LAUNCHER] = true, [FIGHTER] = true } })
				open(world)
				expect(statusOf(world, TANK)).toBe(Strings.StatusReady)
				expect(statusOf(world, LAUNCHER)).toBe(Strings.StatusReady)
				expect(statusOf(world, FIGHTER)).toBe(Strings.StatusReady) -- 6c: 항공 소환이 켜졌다
				expect(statusOf(world, DESTROYER)).toBe(Strings.StatusLocked) -- 7a: 함선도 소환이 켜졌다(해금 전이라 잠김)
				expect(rowPart(world, TANK, "Name").Text).toBe(ItemStrings[TANK].Name)
				expect(rowPart(world, TANK, "Desc").Text).toBe(ItemStrings[TANK].Desc)
				local rows = 0
				for _, child in world.get(GUI, "Scroll"):GetChildren() do
					if string.sub(child.Name, 1, 4) == "Row_" then
						rows += 1
					end
				end
				expect(rows).toBe(101)
				expect(statusOf(world, "Eq_Fighter_17")).toBe(Strings.StatusLocked)
				expect(statusOf(world, "Eq_Radar_06")).toBe(Strings.StatusLocked)
				expect(statusOf(world, "Eq_Ship_16")).toBe(Strings.StatusLocked)
				expect(statusOf(world, "Eq_Bomber_17")).toBe(Strings.StatusLocked)
				expect(world.get(GUI, "Scroll"):FindFirstChild("Row_Eq_Ship_10")).toBeNil()
				expect(world.playerGui:FindFirstChild(GUI):FindFirstChild("Row_Civ_Vehicle_1", true)).toBeNil() -- 민간 차량 줄은 없다
				expect(world.get(GUI, "Empty").Visible).toBe(false)
			end
		)

		t.test(
			"종류 스위치(EnabledClasses.Ship)를 끈 설정이면 함선 줄은 해금해도 '아직 소환할 수 없음'(7a: 설정을 끄고 Disabled 확인)",
			function()
				local world = buildWorld({
					unlocked = { [TANK] = true, [DESTROYER] = true },
					config = function(config)
						config.Vehicle.Summon.EnabledClasses.Ship = false
					end,
				})
				open(world)
				expect(statusOf(world, DESTROYER)).toBe(Strings.StatusDisabled)
				expect(statusOf(world, TANK)).toBe(Strings.StatusReady)
			end
		)

		t.test("해금하지 않은 차량은 '상점에서 해금 필요'이고 소환 버튼이 꺼진다", function()
			local world = buildWorld({ unlocked = { [TANK] = true } })
			open(world)
			expect(statusOf(world, LAUNCHER)).toBe(Strings.StatusLocked)
			expect(statusOf(world, TANK)).toBe(Strings.StatusReady)
		end)

		t.test("프로필을 아직 못 받았으면(nil) 모두 잠김으로 본다", function()
			local world = buildWorld({ noProfile = true })
			open(world)
			expect(statusOf(world, TANK)).toBe(Strings.StatusLocked)
		end)

		t.test("해금 표가 바뀌면(DataController.ProfileChanged) 줄이 바로 바뀐다", function()
			local world = buildWorld({ unlocked = {} })
			open(world)
			expect(statusOf(world, TANK)).toBe(Strings.StatusLocked)
			world.profile.Unlocked[TANK] = true
			world.profileChanged:Fire(world.profile)
			world.flush()
			expect(statusOf(world, TANK)).toBe(Strings.StatusReady)
		end)

		t.test(
			"쿨다운 중이면 올림한 남은 초, 패드 없음·사용 중은 패드 종류 이름을 보인다",
			function()
				local world = buildWorld()
				world.setSnapshot(world.vehicleSnapshot({ Seq = 1, CooldownEndsAt = world.serverTime() + 4.2 }))
				open(world)
				expect(statusOf(world, TANK)).toBe(string.format(Strings.StatusCooldown, 5))
				world.setSnapshot(world.vehicleSnapshot({ Seq = 2, Pads = { Ground = "NoPad" } }))
				world.step(POLL)
				expect(statusOf(world, TANK)).toBe(string.format(Strings.StatusNoPad, Strings.PadKinds.Ground))
				world.setSnapshot(world.vehicleSnapshot({ Seq = 3, Pads = { Ground = "Busy" } }))
				world.step(POLL)
				expect(statusOf(world, TANK)).toBe(string.format(Strings.StatusBusy, Strings.PadKinds.Ground))
			end
		)

		t.test(
			"서버가 nil 을 주면(준비 전·호출 제한) 상태는 '확인 중'으로 남고 오류가 나지 않는다",
			function()
				local world = buildWorld()
				world.setSnapshot(false)
				open(world)
				expect(statusOf(world, TANK)).toBe(Strings.StatusUnknown)
				world.setSnapshot(nil)
				world.step(POLL)
				expect(statusOf(world, TANK)).toBe(Strings.StatusReady)
				noProblems(world)
			end
		)

		t.test("조회가 오류(통신 실패)여도 창은 남고 경고만 기록한다", function()
			local world = buildWorld()
			world.setSnapshot(function()
				error("연결 끊김")
			end)
			open(world)
			expect(backdrop(world).Visible).toBe(true)
			expect(world.logCount("Warn", "조회하지 못했다")).toBe(1)
			expect(world.errors[1]).toBeNil()
		end)

		t.test(
			"낡은 스냅샷(Seq 가 같거나 작음)·형식이 틀린 응답은 채택하지 않는다",
			function()
				local world = buildWorld()
				world.setSnapshot(world.vehicleSnapshot({ Seq = 10, Pads = { Ground = "Busy" } }))
				open(world)
				expect(statusOf(world, TANK)).toBe(string.format(Strings.StatusBusy, Strings.PadKinds.Ground))
				for _, stale in
					{
						world.vehicleSnapshot({ Seq = 9, Pads = { Ground = "Ready" } }),
						world.vehicleSnapshot({ Seq = 10, Pads = { Ground = "Ready" } }),
						world.vehicleSnapshot({ Seq = 0 / 0, Pads = { Ground = "Ready" } }),
						world.vehicleSnapshot({ Seq = 11.5, Pads = { Ground = "Ready" } }),
						{ Seq = 12, CooldownEndsAt = 0 }, -- Pads 없음
						"garbage",
					}
				do
					world.setSnapshot(stale)
					world.step(POLL)
					expect(statusOf(world, TANK)).toBe(string.format(Strings.StatusBusy, Strings.PadKinds.Ground))
				end
				world.setSnapshot(world.vehicleSnapshot({ Seq = 11, Pads = { Ground = "Ready" } }))
				world.step(POLL)
				expect(statusOf(world, TANK)).toBe(Strings.StatusReady)
			end
		)

		t.test("현재 소환한 차량: 안내 문구와 외곽선(IsCurrent)", function()
			local world = buildWorld()
			world.setSnapshot(world.vehicleSnapshot({ CurrentVehicleId = TANK }))
			open(world)
			expect(world.get(GUI, "Message").Text).toBe(string.format(Strings.Current, ItemStrings[TANK].Name))
			local stroke = rowPart(world, TANK, "Name").Parent:FindFirstChild("UIStroke")
			expect(stroke.Enabled).toBe(true)
			expect(rowPart(world, LAUNCHER, "Name").Parent:FindFirstChild("UIStroke").Enabled).toBe(false)
			expect(world.get(GUI, "Hint").Text).toBe(Strings.Hint) -- 새 차량을 소환하면 이전 차량이 사라진다는 안내
		end)

		t.test("창을 닫았다 다시 열면 낡은 스냅샷을 비우고 새로 조회한다", function()
			local world = buildWorld()
			world.setSnapshot(world.vehicleSnapshot({ Pads = { Ground = "Busy" } }))
			open(world)
			world.click(world.get(GUI, "Close"))
			world.setSnapshot(world.vehicleSnapshot({ Pads = { Ground = "Ready" } }))
			open(world)
			expect(statusOf(world, TANK)).toBe(Strings.StatusReady)
		end)
	end)

	t.describe("소환 요청(서버가 확정한다)", function()
		t.test(
			"패드가 없어도 현장 소환 요청을 보내고 서버의 거절 사유를 표시한다",
			function()
				local world = buildWorld()
				local snapshot = world.vehicleSnapshot({ Pads = { Ground = "NoPad" } })
				snapshot.Field = true
				world.setSnapshot(snapshot)
				world.setSummonResult(false, "Steep")
				open(world)
				expect(statusOf(world, TANK)).toBe(Strings.StatusField)
				world.click(summonButton(world, TANK))
				expect(world.requestsTo(SUMMON)[1].args[2]).toBe("Nearby")
				expect(world.get(GUI, "Message").Text).toBe(Strings.Results.Steep)
			end
		)

		t.test(
			"준비된 줄의 소환 버튼 → Vehicle.Summon(차량 ID 문자열 하나)·결과 메시지·곧바로 스냅샷 다시 조회",
			function()
				local world = buildWorld()
				open(world)
				local before = getStateCount(world)
				world.click(summonButton(world, TANK))
				local requests = world.requestsTo(SUMMON)
				expect(#requests).toBe(1)
				expect(requests[1].args.n).toBe(1)
				expect(requests[1].args[1]).toBe(TANK)
				expect(world.get(GUI, "Message").Text).toBe(Strings.Results.Ok)
				expect(getStateCount(world)).toBe(before + 1)
				noProblems(world)
			end
		)

		t.test(
			"서버가 거절하면 그 코드의 문구를 보이고 ResultClearSeconds 뒤에 지운다",
			function()
				local world = buildWorld()
				world.setSummonResult(false, "Cooldown")
				open(world)
				world.click(summonButton(world, TANK))
				expect(world.get(GUI, "Message").Text).toBe(Strings.Results.Cooldown)
				world.step(CLEAR - 0.5)
				expect(world.get(GUI, "Message").Text).toBe(Strings.Results.Cooldown)
				world.step(1)
				expect(world.get(GUI, "Message").Text).toBe("")
			end
		)

		t.test("모르는 코드는 '요청에 실패했습니다'(Results.Error)로 보인다", function()
			local world = buildWorld()
			world.setSummonResult(false, "SomethingNew")
			open(world)
			world.click(summonButton(world, TANK))
			expect(world.get(GUI, "Message").Text).toBe(Strings.Results.Error)
		end)

		t.test(
			"서버가 응답하지 않거나(호출 제한 nil) 통신이 실패해도 Error 문구이고 다시 누를 수 있다",
			function()
				local world = buildWorld()
				open(world)
				world.server[SUMMON] = function()
					return nil
				end
				world.click(summonButton(world, TANK))
				expect(world.get(GUI, "Message").Text).toBe(Strings.Results.Error)
				world.server[SUMMON] = function()
					error("연결 끊김")
				end
				world.click(summonButton(world, TANK))
				expect(world.get(GUI, "Message").Text).toBe(Strings.Results.Error)
				expect(#world.requestsTo(SUMMON)).toBe(2)
				expect(world.logCount("Warn", "소환 요청 실패")).toBe(1)
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test(
			"응답을 기다리는 동안 다시 눌러도 요청은 하나뿐이고, 응답 뒤에는 다시 보낼 수 있다",
			function()
				local world = buildWorld()
				open(world)
				world.server[SUMMON] = function()
					return coroutine.yield(ClientWorld.PENDING)
				end
				world.click(summonButton(world, TANK))
				world.click(summonButton(world, TANK))
				world.click(summonButton(world, LAUNCHER))
				expect(#world.requestsTo(SUMMON)).toBe(1)
				world.respond(true, "Ok")
				expect(world.get(GUI, "Message").Text).toBe(Strings.Results.Ok)
				world.click(summonButton(world, TANK))
				expect(#world.requestsTo(SUMMON)).toBe(2)
			end
		)

		t.test(
			"누를 수 없는 줄(잠김·쿨다운·패드 없음·사용할 수 없음)의 버튼은 서버에 보내지 않는다",
			function()
				local world = buildWorld({ unlocked = { [TANK] = true, [DESTROYER] = true } })
				world.setSnapshot(world.vehicleSnapshot({ Pads = { Ground = "NoPad" } }))
				open(world)
				world.click(summonButton(world, TANK)) -- 패드 없음
				world.click(summonButton(world, LAUNCHER)) -- 잠김
				world.click(summonButton(world, DESTROYER)) -- 소환 불가 종류(함선)
				world.setSnapshot(world.vehicleSnapshot({ CooldownEndsAt = world.serverTime() + 5 }))
				world.step(POLL)
				world.click(summonButton(world, TANK)) -- 쿨다운
				expect(#world.requestsTo(SUMMON)).toBe(0)
			end
		)

		t.test("창이 닫힌 뒤에 들어온 응답·스냅샷은 창 상태를 바꾸지 않는다", function()
			local world = buildWorld()
			open(world)
			world.server[GET_STATE] = function()
				return coroutine.yield(ClientWorld.PENDING)
			end
			world.step(POLL) -- 폴링 조회가 응답을 기다린다
			world.click(world.get(GUI, "Close"))
			world.respond(world.vehicleSnapshot({ Seq = 99, Pads = { Ground = "Busy" } }))
			world.server[GET_STATE] = nil
			open(world)
			expect(statusOf(world, TANK)).toBe(Strings.StatusReady) -- 닫힌 사이의 낡은 응답(Busy)은 버려졌다
		end)
	end)

	t.describe("정리와 연결 수", function()
		t.test(
			"Heartbeat 연결이 없다(열어도·소환해도) — 이 컨트롤러는 이벤트와 task.delay 만 쓴다",
			function()
				local world = buildWorld()
				expect(world.heartbeatCount()).toBe(0)
				open(world)
				world.click(summonButton(world, TANK))
				world.step(1)
				expect(world.heartbeatCount()).toBe(0)
			end
		)

		t.test(
			"플레이어가 사라지면(Destroying) 화면과 연결을 모두 정리하고 이후 입력은 아무 일도 없다",
			function()
				local world = buildWorld()
				open(world)
				local gui, openGui = world.gui(GUI), world.gui(OPEN_GUI)
				world.player:Destroy()
				expect(world.isDestroyed(gui)).toBe(true)
				expect(world.isDestroyed(openGui)).toBe(true)
				local count = getStateCount(world)
				world.step(POLL * 2)
				expect(getStateCount(world)).toBe(count)
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test(
			"Names.Remote 에는 서버→클라이언트 이벤트 구독이 없다(Init 에서 Net 수신을 하지 않는다)",
			function()
				local world = buildWorld()
				expect(next(world.clientEvents)).toBeNil()
			end
		)
	end)
end
