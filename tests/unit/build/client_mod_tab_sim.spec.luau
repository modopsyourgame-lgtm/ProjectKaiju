--!nonstrict
-- 10b단계 차고 창 '개조' 탭(Controllers/FarmController + Ui/FarmGarageView 확장) 시뮬레이션 스펙. 계약: docs/stages/stage-10b.md §3.6·§3.9·§6·§9, 결정 D-276·D-278.
-- 사양: "차량 개조(민간인만, 대상은 맵 기본 스폰 차량과 민간인이 소환한 차량) …" "서버 권한: 개조는 서버에서만 확정한다." "PC 와 모바일 모두 지원."
-- 확인하는 것: 탭 둘(차고 | 개조)·개조 탭을 열 때와 주기마다 Mod.GetState 조회(차고 탭에서는 안 함)·대상 차량 줄·줄 상태(설치됨·대상 없음·부품 없음·쿨다운·설치 가능)와 출처(해금 우선·파밍 개수)·
--   설치 요청(Mod.Install 인자 = 대상 차량·개조 ID·무기 상품 ID?)과 결과 메시지·요청 뒤 곧바로 재조회(Mod·Farm)·누를 수 없는 줄은 보내지 않음·응답 대기 중 중복 무시·통신 오류 → Error·
--   무기 거치의 무기 선택 줄(보유한 무기만 고를 수 있고, 고른 무기가 option 으로 간다)·낡은 Seq·형식 불량 스냅샷 무시·창을 닫으면 차고 탭으로 돌아가고 조회·Heartbeat 가 멈춤·터치 최소 높이·창 자리 = ModUiState.panelRect.
-- 확인하지 못하는 것: 실제 렌더링·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Mod = t.load("shared/Config/Mod")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")
	local ModUiState = t.load("shared/Logic/ModUiState")
	local RefineryUiState = t.load("shared/Logic/RefineryUiState")

	local GUI, OPEN_GUI = "FarmGarage", "FarmGarageOpen"
	local TEXT = Strings.Mod
	local ITEMS = Strings.Items
	local GET_STATE, INSTALL = Names.Remote.ModGetState, Names.Remote.ModInstall
	local FARM_STATE = Names.Remote.FarmGetState
	local POLL = Mod.Client.SnapshotPollSeconds
	local CLEAR = Mod.Client.ResultClearSeconds
	local CAR = Names.Item.Civ_Vehicle_1
	local HEALTH, SPEED, MOUNT, REFLECTOR, CAMO =
		Names.Item.Mod_Health,
		Names.Item.Mod_Speed,
		Names.Item.Mod_WeaponMount,
		Names.Item.Mod_Reflector,
		Names.Item.Mod_Camo
	local SMG, PISTOL = Names.Item.Wpn_Smg_T1, Names.Item.Wpn_Pistol_T1

	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "FarmController" },
			mod = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
		})
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = o.faction or "Civilian" })
		return world
	end

	-- 대상 차량이 있는 개조 스냅샷을 서버가 주는 것으로 정한다. o = modSnapshot 옵션(Target 은 자동)
	local function withTarget(world, o)
		local car = world.addModVehicleModel(CAR, { position = Vector3.new(0, 3, 0), owner = 7 })
		local options = o or {}
		options.Target = car
		options.TargetVehicleId = CAR
		world.setModSnapshot(world.modSnapshot(options))
		return car
	end

	local function openGarage(world)
		world.click(world.get(OPEN_GUI, "OpenButton"))
	end

	local function openMods(world)
		openGarage(world)
		world.click(world.get(GUI, "TabMods"))
	end

	local function modsCount(world)
		return #world.requestsTo(GET_STATE)
	end

	local function statusOf(world, modId)
		return world.get(GUI, "ModRow_" .. modId .. ".Status").Text
	end

	local function installButton(world, modId)
		return world.get(GUI, "ModRow_" .. modId .. ".Install")
	end

	local function message(world)
		return world.get(GUI, "Message").Text
	end

	local function controller(world)
		return world.controllers.FarmController
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.describe("탭 줄: 차고 | 개조", function()
		t.test(
			"창을 열면 탭 둘이 보이고 처음에는 차고 탭이다(Mod.GetState 는 아직 안 부른다)",
			function()
				local world = buildWorld()
				openGarage(world)
				expect(world.get(GUI, "TabGarage").Text).toBe(TEXT.TabGarage)
				expect(world.get(GUI, "TabMods").Text).toBe(TEXT.TabMods)
				expect(world.get(GUI, "Scroll").Visible).toBe(true)
				expect(world.get(GUI, "ModsScroll").Visible).toBe(false)
				expect(controller(world).getState().Tab).toBe("Garage")
				expect(modsCount(world)).toBe(0)
				world.step(POLL * 3)
				expect(modsCount(world)).toBe(0) -- 차고 탭에서는 개조 조회를 하지 않는다
				noProblems(world)
			end
		)

		t.test(
			"개조 탭을 누르면 개조 구역이 보이고 곧바로 Mod.GetState 를 한 번 조회한다",
			function()
				local world = buildWorld()
				withTarget(world)
				openMods(world)
				expect(world.get(GUI, "ModsScroll").Visible).toBe(true)
				expect(world.get(GUI, "Scroll").Visible).toBe(false)
				expect(controller(world).getState().Tab).toBe("Mods")
				expect(modsCount(world)).toBe(1)
				-- 5종 개조 줄이 Data/Mods 순서대로 있다
				for _, modId in { HEALTH, SPEED, MOUNT, REFLECTOR, CAMO } do
					expect(world.get(GUI, "ModRow_" .. modId .. ".Name").Text).toBe(ITEMS[modId].Name)
				end
				expect(world.get(GUI, "Hint").Text).toBe(TEXT.Hint)
				noProblems(world)
			end
		)

		t.test("차고 탭으로 돌아가면 차고 줄이 다시 보이고 개조 조회가 멈춘다", function()
			local world = buildWorld()
			withTarget(world)
			openMods(world)
			world.click(world.get(GUI, "TabGarage"))
			expect(world.get(GUI, "Scroll").Visible).toBe(true)
			expect(world.get(GUI, "ModsScroll").Visible).toBe(false)
			expect(world.get(GUI, "Hint").Text).toBe(Strings.Farm.Garage.Hint)
			local count = modsCount(world)
			world.step(POLL * 3)
			expect(modsCount(world)).toBe(count)
		end)

		t.test(
			"창을 닫았다 열면 차고 탭으로 돌아와 있고, 닫으면 개조 조회와 Heartbeat 가 멈춘다",
			function()
				local world = buildWorld()
				withTarget(world)
				openMods(world)
				world.click(world.get(GUI, "Close"))
				expect(world.heartbeatCount()).toBe(0)
				local count = modsCount(world)
				world.step(POLL * 3)
				expect(modsCount(world)).toBe(count)
				openGarage(world)
				expect(controller(world).getState().Tab).toBe("Garage")
				expect(world.get(GUI, "Scroll").Visible).toBe(true)
			end
		)

		t.test("군인이 되거나 죽으면 열린 개조 탭도 닫힌다", function()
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
				withTarget(world)
				openMods(world)
				change(world)
				expect(world.get(GUI, "Backdrop").Visible).toBe(false)
				expect(controller(world).getState().Tab).toBe("Garage")
				expect(world.heartbeatCount()).toBe(0)
			end
		end)
	end)

	t.describe("조회: 열 때와 SnapshotPollSeconds 마다", function()
		t.test("개조 탭이 열린 동안 Mod.Client.SnapshotPollSeconds 마다 다시 조회한다", function()
			local world = buildWorld()
			withTarget(world)
			openMods(world)
			expect(modsCount(world)).toBe(1)
			world.step(POLL + 0.3)
			expect(modsCount(world)).toBe(2)
			world.step(POLL)
			expect(modsCount(world)).toBe(3)
		end)

		t.test(
			"낡은 Seq·형식 불량 스냅샷은 채택하지 않는다(대상 줄이 바뀌지 않는다)",
			function()
				local world = buildWorld()
				local car = withTarget(world, { Seq = 10 })
				openMods(world)
				local before = world.get(GUI, "ModTarget").Text
				expect(before).toBe(string.format(TEXT.Target, ITEMS[CAR].Name))
				world.setModSnapshot(world.modSnapshot({ Seq = 9 })) -- 낡은 번호(대상 없음)
				world.step(POLL + 0.2)
				expect(world.get(GUI, "ModTarget").Text).toBe(before)
				world.setModSnapshot({
					Seq = 20,
					CooldownEndsAt = 0,
					Installed = { Mod_Nope = true },
					OwnedWeapons = {},
					Target = car,
					TargetVehicleId = CAR,
				}) -- 형식 불량
				world.step(POLL + 0.2)
				expect(world.get(GUI, "ModTarget").Text).toBe(before)
				world.setModSnapshot(world.modSnapshot({ Seq = 21 })) -- 새 번호
				world.step(POLL + 0.2)
				expect(world.get(GUI, "ModTarget").Text).toBe(TEXT.NoTarget)
			end
		)

		t.test("서버가 응답하지 않아도(nil) 오류 없이 넘어가고 줄은 '확인 중' 이다", function()
			local world = buildWorld()
			world.setModSnapshot(false)
			openMods(world)
			world.step(POLL + 0.2)
			expect(modsCount(world)).toBe(2)
			expect(statusOf(world, HEALTH)).toBe(Strings.Mod.SourceNone .. " / " .. TEXT.StatusUnknown)
			noProblems(world)
		end)
	end)

	t.describe("줄 상태와 출처", function()
		t.test("대상 차량 줄: 있으면 이름, 없으면 안내 문구", function()
			local world = buildWorld()
			world.setModSnapshot(world.modSnapshot({}))
			openMods(world)
			expect(world.get(GUI, "ModTarget").Text).toBe(TEXT.NoTarget)
			expect(statusOf(world, HEALTH)).toBe(TEXT.SourceNone .. " / " .. TEXT.StatusNoTarget)
		end)

		t.test(
			"해금(영구)·파밍 부품 개수·없음 — 해금이 우선이고 설치된 개조는 '이미 설치됨'",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [SPEED] = true })
				world.setFarmSnapshot(world.farmSnapshot({ Mods = { [HEALTH] = 2, [SPEED] = 3, [REFLECTOR] = 1 } }))
				withTarget(world, { Installed = { [REFLECTOR] = true } })
				openMods(world)
				expect(statusOf(world, HEALTH)).toBe(string.format(TEXT.SourceFarmed, 2) .. " / " .. TEXT.StatusReady)
				expect(statusOf(world, SPEED)).toBe(TEXT.SourceUnlocked .. " / " .. TEXT.StatusReady) -- 해금 우선
				expect(statusOf(world, MOUNT)).toBe(TEXT.SourceNone .. " / " .. TEXT.StatusNoPart)
				expect(statusOf(world, REFLECTOR)).toBe(
					string.format(TEXT.SourceFarmed, 1) .. " / " .. TEXT.StatusInstalled
				)
				expect(installButton(world, REFLECTOR).Text).toBe(TEXT.InstalledMark)
				expect(installButton(world, HEALTH).Text).toBe(TEXT.InstallButton)
			end
		)

		t.test(
			"설치 쿨다운 중에는 남은 초를 올림해서 보이고, 끝나면 설치 가능으로 돌아온다",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [HEALTH] = true })
				withTarget(world, { CooldownEndsAt = world.serverTime() + 2.5 })
				openMods(world)
				expect(statusOf(world, HEALTH)).toBe(
					TEXT.SourceUnlocked .. " / " .. string.format(TEXT.StatusCooldown, 3)
				)
				world.step(3)
				expect(statusOf(world, HEALTH)).toBe(TEXT.SourceUnlocked .. " / " .. TEXT.StatusReady)
			end
		)
	end)

	t.describe("설치 요청: Mod.Install(대상 차량, 개조 ID, 무기 상품 ID?)", function()
		t.test(
			"설치 버튼 → 대상 차량과 개조 ID 를 보내고(option 없음) '설치했습니다' 를 보인 뒤 Mod·Farm 을 다시 조회한다",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [SPEED] = true })
				local car = withTarget(world)
				openMods(world)
				local modBefore, farmBefore = modsCount(world), #world.requestsTo(FARM_STATE)
				world.click(installButton(world, SPEED))
				local calls = world.requestsTo(INSTALL)
				expect(#calls).toBe(1)
				expect(calls[1].args[1] == car).toBe(true)
				expect(calls[1].args[2]).toBe(SPEED)
				expect(calls[1].args[3]).toBeNil()
				expect(message(world)).toBe(TEXT.OkMessage)
				expect(modsCount(world)).toBe(modBefore + 1)
				expect(#world.requestsTo(FARM_STATE)).toBe(farmBefore + 1) -- 소모된 파밍 부품 수를 다시 보인다
				world.step(CLEAR + 0.2)
				expect(message(world)).toBe("")
				noProblems(world)
			end
		)

		t.test("서버가 거절하면 그 코드의 문구를 오류로 보인다(코드마다)", function()
			for _, code in { "Seated", "TooFar", "NotYours", "Already", "Cooldown" } do
				local world = buildWorld()
				world.setFarmUnlocked({ [HEALTH] = true })
				withTarget(world)
				openMods(world)
				world.setModInstallResult(false, code)
				world.click(installButton(world, HEALTH))
				expect(message(world)).toBe(TEXT.Results[code])
			end
		end)

		t.test("모르는 코드·nil 응답(호출 제한)·통신 오류는 Error 문구다", function()
			local world = buildWorld()
			world.setFarmUnlocked({ [HEALTH] = true })
			withTarget(world)
			openMods(world)
			world.setModInstallResult(false, "Nope")
			world.click(installButton(world, HEALTH))
			expect(message(world)).toBe(TEXT.Results.Error)
			world.server[INSTALL] = function()
				return nil
			end
			world.step(CLEAR + 0.2)
			world.click(installButton(world, HEALTH))
			expect(message(world)).toBe(TEXT.Results.Error)
			world.server[INSTALL] = function()
				error("연결 끊김")
			end
			world.step(CLEAR + 0.2)
			world.click(installButton(world, HEALTH))
			expect(message(world)).toBe(TEXT.Results.Error)
			expect(world.logCount("Warn", "개조 설치 요청 실패")).toBe(1)
			expect(world.errors[1]).toBeNil()
		end)

		t.test(
			"누를 수 없는 줄(부품 없음·대상 없음·이미 설치됨)은 눌러도 요청을 보내지 않는다",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [SPEED] = true })
				withTarget(world, { Installed = { [SPEED] = true } })
				openMods(world)
				world.click(installButton(world, HEALTH)) -- 부품 없음
				world.click(installButton(world, SPEED)) -- 이미 설치됨
				expect(#world.requestsTo(INSTALL)).toBe(0)
				local none = buildWorld()
				none.setFarmUnlocked({ [SPEED] = true })
				none.setModSnapshot(none.modSnapshot({})) -- 대상 없음
				openMods(none)
				none.click(installButton(none, SPEED))
				expect(#none.requestsTo(INSTALL)).toBe(0)
			end
		)

		t.test(
			"응답을 기다리는 동안 다시 눌러도 요청은 하나이고, 응답 뒤에는 다시 보낼 수 있다",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [HEALTH] = true, [SPEED] = true })
				withTarget(world)
				openMods(world)
				world.server[INSTALL] = function()
					return coroutine.yield(ClientWorld.PENDING)
				end
				world.click(installButton(world, HEALTH))
				world.click(installButton(world, HEALTH))
				world.click(installButton(world, SPEED))
				expect(#world.requestsTo(INSTALL)).toBe(1)
				world.respond(true, "Ok")
				expect(message(world)).toBe(TEXT.OkMessage)
				world.server[INSTALL] = nil
				world.setModInstallResult(true, "Ok")
				world.click(installButton(world, SPEED))
				expect(#world.requestsTo(INSTALL)).toBe(2)
			end
		)

		t.test(
			"개조 탭이 아닐 때·창이 닫혔을 때는 설치 신호가 와도 보내지 않는다",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [HEALTH] = true })
				withTarget(world)
				openMods(world)
				local view = controller(world).getGarageView()
				world.click(world.get(GUI, "TabGarage"))
				view.InstallPressed:Fire(HEALTH)
				world.click(world.get(GUI, "Close"))
				view.InstallPressed:Fire(HEALTH)
				world.flush()
				expect(#world.requestsTo(INSTALL)).toBe(0)
			end
		)
	end)

	t.describe("무기 거치: 무기 선택 줄", function()
		t.test(
			"거치 줄이 설치 가능하면 무기 선택 구역이 보이고, 보유하지 않은 무기는 '보유 필요' 로 표시된다",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [MOUNT] = true })
				withTarget(world, { OwnedWeapons = { [SMG] = true } })
				openMods(world)
				expect(world.get(GUI, "OptionBlock").Visible).toBe(true)
				expect(world.get(GUI, "OptionHeader").Text).toBe(TEXT.OptionHeader)
				expect(world.get(GUI, "Option_" .. SMG).Text).toBe(ITEMS[SMG].Name)
				expect(world.get(GUI, "Option_" .. PISTOL).Text).toBe(
					ITEMS[PISTOL].Name .. " / " .. TEXT.OptionNotOwned
				)
				-- 무기 선택 전에는 거치 설치 버튼이 비활성이다(눌러도 요청 없음)
				world.click(installButton(world, MOUNT))
				expect(#world.requestsTo(INSTALL)).toBe(0)
			end
		)

		t.test(
			"보유한 무기를 고르면 설치 버튼이 켜지고 그 무기 상품 ID 가 option 으로 간다",
			function()
				local world = buildWorld()
				world.setFarmUnlocked({ [MOUNT] = true })
				local car = withTarget(world, { OwnedWeapons = { [SMG] = true } })
				openMods(world)
				world.click(world.get(GUI, "Option_" .. SMG))
				world.click(installButton(world, MOUNT))
				local calls = world.requestsTo(INSTALL)
				expect(#calls).toBe(1)
				expect(calls[1].args[1] == car).toBe(true)
				expect(calls[1].args[2]).toBe(MOUNT)
				expect(calls[1].args[3]).toBe(SMG)
			end
		)

		t.test("보유하지 않은 무기는 눌러도 고를 수 없다(설치 요청도 없다)", function()
			local world = buildWorld()
			world.setFarmUnlocked({ [MOUNT] = true })
			withTarget(world, { OwnedWeapons = { [SMG] = true } })
			openMods(world)
			world.click(world.get(GUI, "Option_" .. PISTOL))
			world.click(installButton(world, MOUNT))
			expect(#world.requestsTo(INSTALL)).toBe(0)
		end)

		t.test("거치 줄이 설치 불가(부품 없음)이면 무기 선택 구역은 숨는다", function()
			local world = buildWorld()
			withTarget(world, { OwnedWeapons = { [SMG] = true } })
			openMods(world)
			expect(world.get(GUI, "OptionBlock").Visible).toBe(false)
		end)
	end)

	t.describe("배치: PC·모바일", function()
		for _, case in { { 1280, 720, false }, { 360, 640, true }, { 667, 375, true }, { 844, 390, true } } do
			t.test(
				"개조 탭 창 = ModUiState.panelRect·화면 안·터치 최소 높이 44px 이상 ("
					.. case[1]
					.. "x"
					.. case[2]
					.. ")",
				function()
					local world = buildWorld({ screen = { case[1], case[2] }, touchOnly = case[3] })
					world.setFarmUnlocked({ [MOUNT] = true })
					withTarget(world, { OwnedWeapons = { [SMG] = true } })
					openMods(world)
					local scale = if case[3] then Platform.Mobile.UiScale else Platform.Pc.UiScale
					local view = { w = case[1] / scale, h = case[2] / scale }
					local expected = ModUiState.panelRect(Ui.FarmGarage, Ui.ModTab, view, 5, 4)
					local panel = world.get(GUI, "Panel")
					expect(panel.Position.XOffset).toBeNear(expected.x, 1e-6)
					expect(panel.Position.YOffset).toBeNear(expected.y, 1e-6)
					expect(panel.Size.XOffset).toBeNear(expected.w, 1e-6)
					expect(panel.Size.YOffset).toBeNear(expected.h, 1e-6)
					expect(expected.x >= 0 and expected.y >= 0 and expected.x + expected.w <= view.w).toBe(true)
					expect(expected.y + expected.h <= view.h + 1e-6).toBe(true)
					for _, name in { "TabGarage", "TabMods" } do
						expect(world.get(GUI, name).Size.YOffset >= 44).toBe(true)
					end
					expect(installButton(world, HEALTH).Size.YOffset >= 44).toBe(true)
					expect(world.get(GUI, "Option_" .. SMG).Size.YOffset >= 44).toBe(true)
					expect(world.get(GUI, "Close").Size.YOffset >= 44).toBe(true)
					-- 탭 버튼 자리는 순수 규칙(tabRects)과 같다(탭 줄 안 좌표 = 패널 기준 좌표 - 안쪽 여백 / 탭 줄 윗면)
					local tabs = RefineryUiState.tabRects(Ui.FarmGarage, Ui.ModTab, expected) -- D-403: 탭이 셋(차고 | 개조 | 정제소)
					local garageTab = world.get(GUI, "TabGarage")
					expect(garageTab.Size.XOffset).toBeNear(tabs.Garage.w, 1e-6)
					expect(garageTab.Position.XOffset).toBeNear(
						tabs.Garage.x - expected.x - Ui.FarmGarage.Padding,
						1e-6
					)
				end
			)
		end
	end)
end
