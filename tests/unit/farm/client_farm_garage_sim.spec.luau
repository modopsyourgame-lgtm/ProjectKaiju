--!nonstrict
-- 10a단계 민간인 차고 창(Controllers/FarmController + Ui/FarmGarageView) 시뮬레이션 스펙. 계약: docs/stages/stage-10a.md §3.8·§6·§9, 결정 D-254·D-255.
-- 사양: "포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다." "서버 권한: 소환은 서버에서만 확정한다." "PC 와 모바일 모두 지원."
-- 진짜 컨트롤러·View·순수 규칙(FarmUiState)을 ClientWorld(opts.farm)의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계, 서버 응답은 world.setFarmSnapshot·world.setSummonResult).
-- 확인하는 것: 열기 버튼(민간인·살아 있을 때만, 군인 '차량 소환' 버튼 자리)·G 키(채팅 중·처리된 입력 무시)·창 열기/닫기·열 때와 주기마다 Farm.GetState 조회·줄 상태(미보유·확인 중·쿨다운·꺼낼 수 있음)·출처(해금 우선)·부품 줄·
--   낡은 Seq·형식 불량 무시·Farm.State 푸시·꺼내기 요청(차량 ID 문자열 하나, 응답 대기 중 중복 무시)·결과 메시지와 만료·해금 표(DataController)·진영 변경 시 닫힘·ResetOnSpawn=false·모바일 배율·정리·Heartbeat 는 창이 열린 동안만.
-- 확인하지 못하는 것: 실제 렌더링(색·글자 모양)·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Farm = t.load("shared/Config/Farm")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")

	local GUI, OPEN_GUI = "FarmGarage", "FarmGarageOpen"
	local GARAGE = Strings.Farm.Garage
	local GET_STATE, SUMMON = Names.Remote.FarmGetState, Names.Remote.VehicleSummon
	local CAR1, CAR2 = Names.Item.Civ_Vehicle_1, Names.Item.Civ_Vehicle_2
	local MOD = Names.Item.Mod_Health
	local POLL = Farm.Client.SnapshotPollSeconds
	local CLEAR = Farm.Client.ResultClearSeconds

	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "FarmController" },
			farm = { noProfile = o.noProfile },
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			noPlayerGui = o.noPlayerGui,
		})
		world.player.UserId = 7
		world.boot()
		if o.human ~= false then
			world.addLocalHuman({ faction = o.faction or "Civilian" })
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

	local function sourceAndStatus(source, status)
		return source .. " / " .. status
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.describe("열기 버튼: 민간인이 살아 있을 때만", function()
		t.test(
			"처음(진영 선택 전)에는 숨김, 민간인·살아 있음에서 보이고 글자는 Strings.Farm.Garage.OpenButton",
			function()
				local world = buildWorld({ human = false })
				expect(openButton(world).Visible).toBe(false)
				world.addLocalHuman({ faction = "Civilian" })
				expect(openButton(world).Visible).toBe(true)
				expect(openButton(world).Text).toBe(GARAGE.OpenButton)
				noProblems(world)
			end
		)

		t.test("군인·괴수·죽었을 때·스폰 중에는 숨김", function()
			local world = buildWorld()
			for _, faction in { "Military", "Monster" } do
				world.setFaction(faction)
				expect(openButton(world).Visible).toBe(false)
			end
			world.setFaction("Civilian")
			expect(openButton(world).Visible).toBe(true)
			for _, phase in { "Dead", "Spawning" } do
				world.setPhase(phase)
				expect(openButton(world).Visible).toBe(false)
			end
			world.setPhase("Alive")
			expect(openButton(world).Visible).toBe(true)
		end)

		t.test(
			"자리는 VehicleUiState.openButtonRect(군인 '차량 소환' 버튼과 같은 자리), 높이는 터치 최소 44px 이상",
			function()
				for _, screen in { { 1280, 720 }, { 360, 640 }, { 844, 390 } } do
					local world = buildWorld({ screen = screen })
					local scale = world.gui(GUI):FindFirstChild("UIScale").Scale
					local rect = VehicleUiState.openButtonRect(Ui, { w = screen[1] / scale, h = screen[2] / scale })
					local button = openButton(world)
					expect(button.AnchorPoint.X).toBe(0.5)
					expect(button.Position.XScale).toBe(0.5)
					expect(button.Position.YOffset).toBeNear(rect.y, 1e-9)
					expect(button.Size.XOffset).toBe(rect.w)
					expect(button.Size.YOffset).toBe(rect.h)
					expect(rect.h >= 44).toBe(true)
				end
			end
		)
	end)

	t.describe("화면 구성", function()
		t.test(
			"ScreenGui 둘: ResetOnSpawn=false·표시 순서는 Config·창은 처음에 닫혀 있고 캐릭터가 다시 태어나도 남는다",
			function()
				local world = buildWorld()
				local gui, openGui = world.gui(GUI), world.gui(OPEN_GUI)
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(Ui.FarmGarage.DisplayOrder)
				expect(openGui.ResetOnSpawn).toBe(false)
				expect(openGui.DisplayOrder).toBe(Ui.FarmGarage.OpenButtonDisplayOrder)
				expect(backdrop(world).Visible).toBe(false)
				world.addLocalHuman({ faction = "Civilian" })
				expect(world.gui(GUI) == gui).toBe(true)
				expect(world.gui(OPEN_GUI) == openGui).toBe(true)
				expect(world.isDestroyed(gui)).toBe(false)
			end
		)

		t.test("UIScale = Config.Platform: PC 배율·모바일(터치만) 배율, 막 크기는 1/배율", function()
			expect(buildWorld().gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Pc.UiScale)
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
	end)

	t.describe("창 열기·닫기와 G 키", function()
		t.test(
			"열기 버튼 → 창이 열리고 Farm.GetState 를 한 번 조회한다. 닫기 버튼·막(바깥)을 누르면 닫힌다",
			function()
				local world = buildWorld()
				expect(getStateCount(world)).toBe(0) -- 열기 전에는 서버에 묻지 않는다
				open(world)
				expect(backdrop(world).Visible).toBe(true)
				expect(getStateCount(world)).toBe(1)
				expect(world.get(GUI, "Title").Text).toBe(GARAGE.WindowTitle)
				expect(world.get(GUI, "Close").Text).toBe(GARAGE.CloseButton)
				expect(world.get(GUI, "Hint").Text).toBe(GARAGE.Hint)
				world.click(world.get(GUI, "Close"))
				expect(backdrop(world).Visible).toBe(false)
				open(world)
				world.click(backdrop(world))
				expect(backdrop(world).Visible).toBe(false)
				noProblems(world)
			end
		)

		t.test("Config.Farm.Client.OpenKey(G)로 열고 한 번 더 누르면 닫는다", function()
			expect(Farm.Client.OpenKey).toBe("G")
			local world = buildWorld()
			world.key(Farm.Client.OpenKey)
			expect(backdrop(world).Visible).toBe(true)
			world.key(Farm.Client.OpenKey)
			expect(backdrop(world).Visible).toBe(false)
		end)

		t.test("처리된 입력(gameProcessed)·글자 입력 중·다른 키(V·B)는 무시한다", function()
			local world = buildWorld()
			world.key("G", true)
			expect(backdrop(world).Visible).toBe(false)
			world.input.focusTextBox(world.newInstance("TextBox"))
			world.key("G")
			expect(backdrop(world).Visible).toBe(false)
			world.input.focusTextBox(nil)
			world.key("V")
			world.key("B")
			expect(backdrop(world).Visible).toBe(false)
			expect(getStateCount(world)).toBe(0)
		end)

		t.test("열기 버튼이 안 보이는 상태(군인·죽음)에서는 G 키도 열지 않는다", function()
			local world = buildWorld({ faction = "Military" })
			world.key("G")
			expect(backdrop(world).Visible).toBe(false)
			world.setFaction("Civilian")
			world.setPhase("Dead")
			world.key("G")
			expect(backdrop(world).Visible).toBe(false)
			expect(getStateCount(world)).toBe(0)
		end)

		t.test("진영이 바뀌거나 죽으면 열린 창이 닫히고 조회와 Heartbeat 를 멈춘다", function()
			for _, change in
				{
					function(world)
						world.setFaction("Military")
					end,
					function(world)
						world.setPhase("Dead")
					end,
				}
			do
				local world = buildWorld()
				open(world)
				expect(world.heartbeatCount()).toBe(1)
				change(world)
				expect(backdrop(world).Visible).toBe(false)
				expect(world.heartbeatCount()).toBe(0)
				local count = getStateCount(world)
				world.step(POLL * 3)
				expect(getStateCount(world)).toBe(count)
			end
		end)

		t.test("Heartbeat 연결은 창이 열려 있는 동안만 하나이고 닫으면 끊는다", function()
			local world = buildWorld()
			expect(world.heartbeatCount()).toBe(0)
			open(world)
			world.step(1)
			expect(world.heartbeatCount()).toBe(1)
			world.click(world.get(GUI, "Close"))
			expect(world.heartbeatCount()).toBe(0)
		end)
	end)

	t.describe("스냅샷 조회와 줄 상태", function()
		t.test(
			"창이 열려 있는 동안 SnapshotPollSeconds 마다 다시 조회하고 닫으면 멈춘다",
			function()
				local world = buildWorld()
				open(world)
				expect(getStateCount(world)).toBe(1)
				world.step(POLL - 0.5)
				expect(getStateCount(world)).toBe(1) -- 아직 주기 전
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
			"줄 = 민간 차량 2종뿐(군 차량 줄 없음). 해금도 파밍도 없으면 '해금 또는 파밍 필요'·출처 '없음'·버튼 꺼짐",
			function()
				local world = buildWorld()
				open(world)
				local count = 0
				for _, child in world.get(GUI, "VehicleList"):GetChildren() do
					if string.sub(child.Name, 1, 4) == "Row_" then
						count += 1
					end
				end
				expect(count).toBe(2)
				expect(world.get(GUI, "Scroll"):FindFirstChild("Row_Mil_Tank_T1", true)).toBeNil()
				expect(rowPart(world, CAR1, "Name").Text).toBe(Strings.Items[CAR1].Name)
				expect(rowPart(world, CAR1, "Desc").Text).toBe(Strings.Items[CAR1].Desc)
				expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceNone, GARAGE.StatusNotOwned))
				expect(statusOf(world, CAR2)).toBe(sourceAndStatus(GARAGE.SourceNone, GARAGE.StatusNotOwned))
				expect(world.get(GUI, "EmptyVehicles").Visible).toBe(false)
				world.click(summonButton(world, CAR1))
				expect(#world.requestsTo(SUMMON)).toBe(0)
			end
		)

		t.test(
			"파밍 권리가 있으면 '파밍 xN'·꺼낼 수 있음, 해금했으면 '해금'(둘 다면 해금 우선)",
			function()
				local world = buildWorld()
				world.setFarmSnapshot(world.farmSnapshot({ Vehicles = { [CAR1] = 2, [CAR2] = 1 } }))
				world.setFarmUnlocked({ [CAR2] = true })
				open(world)
				expect(statusOf(world, CAR1)).toBe(
					sourceAndStatus(string.format(GARAGE.SourceFarmed, 2), GARAGE.StatusReady)
				)
				expect(statusOf(world, CAR2)).toBe(sourceAndStatus(GARAGE.SourceUnlocked, GARAGE.StatusReady))
			end
		)

		t.test(
			"해금만 있으면(파밍 없음) 사망 뒤에도 꺼낼 수 있는 줄이다(해금은 정리 대상이 아니다)",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [CAR1] = true })
				open(world)
				expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceUnlocked, GARAGE.StatusReady))
				world.click(summonButton(world, CAR1))
				expect(#world.requestsTo(SUMMON)).toBe(1)
			end
		)

		t.test(
			"해금 표가 바뀌면(DataController.ProfileChanged) 줄이 바로 바뀌고, 프로필이 없으면(nil) 모두 미해금으로 본다",
			function()
				local world = buildWorld()
				open(world)
				expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceNone, GARAGE.StatusNotOwned))
				world.setFarmUnlocked({ [CAR1] = true })
				expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceUnlocked, GARAGE.StatusReady))
				local noProfile = buildWorld({ noProfile = true })
				open(noProfile)
				expect(statusOf(noProfile, CAR1)).toBe(sourceAndStatus(GARAGE.SourceNone, GARAGE.StatusNotOwned))
			end
		)

		t.test(
			"쿨다운 중이면 올림한 남은 초를 보이고 시간이 흐르면 줄어들다가 끝나면 '꺼낼 수 있음'",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [CAR1] = true })
				world.setFarmSnapshot(world.farmSnapshot({ Seq = 1, CooldownEndsAt = world.serverTime() + 4.2 }))
				open(world)
				expect(statusOf(world, CAR1)).toBe(
					sourceAndStatus(GARAGE.SourceUnlocked, string.format(GARAGE.StatusCooldown, 5))
				)
				world.step(2)
				expect(statusOf(world, CAR1)).toBe(
					sourceAndStatus(GARAGE.SourceUnlocked, string.format(GARAGE.StatusCooldown, 3))
				)
				world.click(summonButton(world, CAR1)) -- 쿨다운 중에는 서버에 보내지 않는다
				expect(#world.requestsTo(SUMMON)).toBe(0)
				world.step(3)
				expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceUnlocked, GARAGE.StatusReady))
			end
		)

		t.test(
			"서버가 nil 을 주면(민간인·살아 있음이 아님·호출 제한) 가진 줄은 '확인 중'으로 남고 오류가 나지 않는다",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [CAR1] = true })
				world.setFarmSnapshot(false)
				open(world)
				expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceUnlocked, GARAGE.StatusUnknown))
				world.click(summonButton(world, CAR1))
				expect(#world.requestsTo(SUMMON)).toBe(0)
				world.setFarmSnapshot(nil)
				world.step(POLL + 0.2)
				expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceUnlocked, GARAGE.StatusReady))
				noProblems(world)
			end
		)

		t.test("조회가 오류(통신 실패)여도 창은 남고 경고만 기록한다", function()
			local world = buildWorld()
			world.setFarmSnapshot(function()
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
				world.setFarmUnlocked({ [CAR1] = true })
				world.setFarmSnapshot(world.farmSnapshot({ Seq = 10, CurrentVehicleId = CAR1 }))
				open(world)
				expect(world.get(GUI, "Message").Text).toBe(string.format(GARAGE.Current, Strings.Items[CAR1].Name))
				for _, stale in
					{
						world.farmSnapshot({ Seq = 9 }),
						world.farmSnapshot({ Seq = 10 }),
						world.farmSnapshot({ Seq = 0 / 0 }),
						{ Seq = 12, CooldownEndsAt = 0, Vehicles = { [CAR1] = 0 }, Mods = {} }, -- 개수가 양의 정수가 아니다
						{ Seq = 12, CooldownEndsAt = -1, Vehicles = {}, Mods = {} },
						{ Seq = 12, CooldownEndsAt = 0, Vehicles = {}, Mods = {}, CurrentVehicleId = 5 },
						"garbage",
					}
				do
					world.setFarmSnapshot(stale)
					world.step(POLL + 0.2)
					expect(world.get(GUI, "Message").Text).toBe(string.format(GARAGE.Current, Strings.Items[CAR1].Name))
				end
				world.setFarmSnapshot(world.farmSnapshot({ Seq = 11 }))
				world.step(POLL + 0.2)
				expect(world.get(GUI, "Message").Text).toBe("")
			end
		)

		t.test("현재 꺼낸 차량: 안내 문구와 외곽선(IsCurrent)", function()
			local world = buildWorld()
			world.setFarmSnapshot(world.farmSnapshot({ CurrentVehicleId = CAR1 }))
			open(world)
			expect(world.get(GUI, "Message").Text).toBe(string.format(GARAGE.Current, Strings.Items[CAR1].Name))
			expect(rowPart(world, CAR1, "Name").Parent:FindFirstChild("UIStroke").Enabled).toBe(true)
			expect(rowPart(world, CAR2, "Name").Parent:FindFirstChild("UIStroke").Enabled).toBe(false)
		end)

		t.test("창을 닫았다 다시 열면 낡은 스냅샷을 비우고 새로 조회한다", function()
			local world = buildWorld()
			world.setFarmUnlocked({ [CAR1] = true })
			world.setFarmSnapshot(world.farmSnapshot({ CooldownEndsAt = world.serverTime() + 50 }))
			open(world)
			expect(string.find(statusOf(world, CAR1), "50", 1, true)).never.toBeNil()
			world.click(world.get(GUI, "Close"))
			world.setFarmSnapshot(world.farmSnapshot({}))
			open(world)
			expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceUnlocked, GARAGE.StatusReady))
		end)
	end)

	t.describe("부품 줄과 Farm.State 푸시", function()
		t.test("파밍한 부품은 '<이름> x<개수>' 줄이고 없으면 빈 안내 문구", function()
			local world = buildWorld()
			open(world)
			expect(world.get(GUI, "EmptyMods").Visible).toBe(true)
			expect(world.get(GUI, "EmptyMods").Text).toBe(GARAGE.EmptyMods)
			expect(world.get(GUI, "ModsHeader").Text).toBe(GARAGE.ModsHeader)
			world.fireFarmState(world.farmSnapshot({ Mods = { [MOD] = 2 } }))
			expect(world.get(GUI, "Mod_" .. MOD .. ".Text").Text).toBe(
				string.format(GARAGE.ModCount, Strings.Items[MOD].Name, 2)
			)
			expect(world.get(GUI, "EmptyMods").Visible).toBe(false)
		end)

		t.test(
			"Farm.State 푸시: 더 새로운 Seq 는 채택해 창을 다시 그리고, 같거나 낡은 Seq·형식 불량은 무시한다",
			function()
				local world = buildWorld()
				world.setFarmSnapshot(world.farmSnapshot({ Seq = 20 }))
				open(world)
				world.fireFarmState(world.farmSnapshot({ Seq = 21, Vehicles = { [CAR1] = 1 } }))
				expect(statusOf(world, CAR1)).toBe(
					sourceAndStatus(string.format(GARAGE.SourceFarmed, 1), GARAGE.StatusReady)
				)
				for _, stale in
					{
						world.farmSnapshot({ Seq = 21, Vehicles = {} }),
						world.farmSnapshot({ Seq = 3, Vehicles = {} }),
						"garbage",
						{},
					}
				do
					world.fireFarmState(stale)
					expect(statusOf(world, CAR1)).toBe(
						sourceAndStatus(string.format(GARAGE.SourceFarmed, 1), GARAGE.StatusReady)
					)
				end
				world.fireFarmState(world.farmSnapshot({ Seq = 22, Vehicles = {} })) -- 장부 정리(사망·전환): 권리가 사라졌다
				expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceNone, GARAGE.StatusNotOwned))
				expect(world.controllers.FarmController.getState().LastSeq).toBe(22)
				noProblems(world)
			end
		)

		t.test(
			"창이 닫혀 있을 때 온 푸시는 채택하지 않는다(다시 열면 새로 조회한다)",
			function()
				local world = buildWorld()
				world.fireFarmState(world.farmSnapshot({ Vehicles = { [CAR1] = 3 } }))
				expect(world.controllers.FarmController.getState().LastSeq).toBeNil()
				open(world)
				expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceNone, GARAGE.StatusNotOwned))
			end
		)
	end)

	t.describe("꺼내기 요청(서버가 확정한다)", function()
		local function ownedWorld(o)
			local world = buildWorld(o)
			world.setFarmSnapshot(world.farmSnapshot({ Vehicles = { [CAR1] = 1 } }))
			open(world)
			return world
		end

		t.test(
			"준비된 줄의 꺼내기 버튼 → 차량 ID와 현장 소환 요청·결과 메시지·곧바로 스냅샷 다시 조회",
			function()
				local world = ownedWorld()
				local before = getStateCount(world)
				world.click(summonButton(world, CAR1))
				local requests = world.requestsTo(SUMMON)
				expect(#requests).toBe(1)
				expect(requests[1].args.n).toBe(2)
				expect(requests[1].args[2]).toBe("Nearby")
				expect(requests[1].args[1]).toBe(CAR1)
				expect(world.get(GUI, "Message").Text).toBe(GARAGE.OkMessage)
				expect(getStateCount(world)).toBe(before + 1)
				noProblems(world)
			end
		)

		t.test(
			"서버가 거절하면 그 코드의 문구를 보이고 ResultClearSeconds 뒤에 지운다",
			function()
				local world = ownedWorld()
				world.setSummonResult(false, "NoSpace")
				world.click(summonButton(world, CAR1))
				expect(world.get(GUI, "Message").Text).toBe(GARAGE.Results.NoSpace)
				world.step(CLEAR - 0.5)
				expect(world.get(GUI, "Message").Text).toBe(GARAGE.Results.NoSpace)
				world.step(1)
				expect(world.get(GUI, "Message").Text).toBe("")
			end
		)

		t.test("모르는 코드는 '요청에 실패했습니다'(Results.Error)로 보인다", function()
			local world = ownedWorld()
			world.setSummonResult(false, "SomethingNew")
			world.click(summonButton(world, CAR1))
			expect(world.get(GUI, "Message").Text).toBe(GARAGE.Results.Error)
		end)

		t.test(
			"서버가 응답하지 않거나(호출 제한 nil) 통신이 실패해도 Error 문구이고 다시 누를 수 있다",
			function()
				local world = ownedWorld()
				world.server[SUMMON] = function()
					return nil
				end
				world.click(summonButton(world, CAR1))
				expect(world.get(GUI, "Message").Text).toBe(GARAGE.Results.Error)
				world.server[SUMMON] = function()
					error("연결 끊김")
				end
				world.click(summonButton(world, CAR1))
				expect(world.get(GUI, "Message").Text).toBe(GARAGE.Results.Error)
				expect(#world.requestsTo(SUMMON)).toBe(2)
				expect(world.logCount("Warn", "꺼내기 요청 실패")).toBe(1)
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test(
			"응답을 기다리는 동안 다시 눌러도 요청은 하나뿐이고, 응답 뒤에는 다시 보낼 수 있다",
			function()
				local world = ownedWorld()
				world.server[SUMMON] = function()
					return coroutine.yield(ClientWorld.PENDING)
				end
				world.click(summonButton(world, CAR1))
				world.click(summonButton(world, CAR1))
				expect(#world.requestsTo(SUMMON)).toBe(1)
				world.respond(true, "Ok")
				expect(world.get(GUI, "Message").Text).toBe(GARAGE.OkMessage)
				world.click(summonButton(world, CAR1))
				expect(#world.requestsTo(SUMMON)).toBe(2)
			end
		)

		t.test("누를 수 없는 줄(미보유·쿨다운)의 버튼은 서버에 보내지 않는다", function()
			local world = ownedWorld()
			world.click(summonButton(world, CAR2)) -- 미보유
			expect(#world.requestsTo(SUMMON)).toBe(0)
		end)

		t.test("창이 닫힌 뒤에 들어온 조회 응답은 창 상태를 바꾸지 않는다", function()
			local world = buildWorld()
			world.setFarmUnlocked({ [CAR1] = true })
			open(world)
			world.server[GET_STATE] = function()
				return coroutine.yield(ClientWorld.PENDING)
			end
			world.step(POLL + 0.2) -- 주기 조회가 응답을 기다린다
			world.click(world.get(GUI, "Close"))
			world.respond(world.farmSnapshot({ Seq = 99, CooldownEndsAt = world.serverTime() + 500 }))
			world.server[GET_STATE] = nil
			open(world)
			expect(statusOf(world, CAR1)).toBe(sourceAndStatus(GARAGE.SourceUnlocked, GARAGE.StatusReady)) -- 닫힌 사이의 낡은 응답(쿨다운)은 버려졌다
		end)
	end)

	t.describe("정리", function()
		t.test(
			"플레이어가 사라지면(Destroying) 화면과 연결을 모두 정리하고 이후 입력은 아무 일도 없다",
			function()
				local world = buildWorld()
				open(world)
				local gui, openGui = world.gui(GUI), world.gui(OPEN_GUI)
				world.player:Destroy()
				expect(world.isDestroyed(gui)).toBe(true)
				expect(world.isDestroyed(openGui)).toBe(true)
				expect(world.heartbeatCount()).toBe(0)
				local count = getStateCount(world)
				world.key("G")
				world.step(POLL * 2)
				expect(getStateCount(world)).toBe(count)
				expect(world.errors[1]).toBeNil()
			end
		)
	end)
end
