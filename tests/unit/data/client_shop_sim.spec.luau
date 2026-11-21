--!nonstrict
-- 상점·포인트 HUD 클라이언트(Controllers/DataController + Controllers/ShopController + Ui/ShopView + Ui/PointsHudView) 시뮬레이션 스펙.
-- 이 파일들은 Roblox GUI 를 직접 만지는 연결부라서 Lune 에서 그대로는 돌릴 수 없다. 그래서 tests/support/ClientWorld 의 가짜 Roblox 세계
-- (Instance·GUI 속성·이벤트·Enum·task·Net·가짜 시계)에서 진짜 소스를 실행한다. 순수 규칙(ShopUiState·Shop·ProfileSchema·Catalog)도 진짜를 쓴다.
--
-- 확인하는 것: 프로필 보기 수신(Seq 병합·조회 재시도), 화면 구성과 안전 영역, 왼쪽 가운데 쌓기, 구매·업그레이드 요청과 응답 코드 메시지,
--             중복 클릭 잠금, nil 응답 = Throttled, 서버 값이 와야 화면이 바뀜, PC·모바일 배율, 정리(teardown).
-- 확인하지 못하는 것: 실제 렌더링(글자 모양·겹침·색), 실제 터치 입력, 실제 복제 타이밍 → PROGRESS.md 의 "사용자 직접 확인 목록".
-- 계약: docs/stages/stage-2a.md §3.11~3.12, §6.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local ShopRules = t.load("shared/Logic/Shop")
	local TableUtil = t.load("shared/Util/TableUtil")
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")

	local PURCHASE = Names.Remote.ShopPurchase
	local UPGRADE = Names.Remote.ShopUpgrade
	local GET_PROFILE = Names.Remote.DataGetProfile
	local PROFILE_CHANGED = Names.Remote.DataProfileChanged
	local PENDING = ClientWorld.PENDING
	local SHOP, HUD = "Shop", "PointsHud"

	local DEFAULT_POINTS = 5000 -- 시험용 잔액(상점 가격표의 어떤 괴수 상품·업그레이드 첫 단계도 살 수 있는 값)
	local LAND, AIR = Names.Item.NonBio_Land_T1, Names.Item.NonBio_Air_T1 -- 구매해야 하는 괴수 상품(가격이 다르다)
	local BIO = Names.Item.Bio_Land_T1 -- 기본 해금 괴수
	local TANK = Names.Item.Mil_Tank_T1
	local HEALTH = Names.Upgrade.MaxHealth

	local SCREENS = {
		{ name = "휴대폰 세로 360x640", touch = true, size = { 360, 640 } },
		{ name = "휴대폰 가로 667x375", touch = true, size = { 667, 375 } },
		{ name = "PC 1280x720", touch = false, size = { 1280, 720 } },
		{ name = "PC 1920x1080", touch = false, size = { 1920, 1080 } },
	}

	-- 서버가 보내는 프로필 보기(ClientView)
	local function viewOf(seq, points, extra)
		local view = { Seq = seq, Points = points, Unlocked = {}, MonsterUpgrades = {} }
		for key, value in extra or {} do
			view[key] = value
		end
		return view
	end

	local function buildWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = { "DataController", "ShopController" },
			screen = opts.screen,
			touchOnly = opts.touchOnly,
			noPlayerGui = opts.noPlayerGui,
			config = opts.config,
			-- UnlockCatalog 는 Roblox 전용 집계(폴더 순회)라서 같은 규칙(Catalog.build)으로 직접 만들어 넣는다
			overrides = function(w)
				local sections = {
					Monsters = TableUtil.deepCopy(MonstersData),
					Military = TableUtil.deepCopy(MilitaryData),
					Civilian = TableUtil.deepCopy(CivilianData),
				}
				if opts.equipment then
					local registry = w.loadShared("EquipmentData")
					local vehicles = w.loadShared("Data/Vehicles")
					w.loadShared("Logic/Equipment")
						.extendConfig(w.config, w.loadShared("Data/EquipmentRoster"), vehicles)
					sections.Equipment = registry.Items
				end
				local built, reason = w.loadShared("Logic/Catalog")
					.build(sections, w.loadShared("Data/Factions"), w.config.Shop.Prices)
				assert(built ~= nil, tostring(reason))
				return { UnlockCatalog = TableUtil.deepFreeze(built) }
			end,
		})
		world.view = viewOf(1, opts.points or DEFAULT_POINTS)
		world.server[GET_PROFILE] = function()
			return TableUtil.deepCopy(world.view)
		end
		world.server[PURCHASE] = function()
			return true, "Ok"
		end
		world.server[UPGRADE] = function()
			return true, "Ok"
		end
		return world
	end

	-- 가짜 스레드에서 처리되지 않은 오류나 전역 warn, 오류 로그가 없어야 한다.
	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	local function visible(instance)
		return instance.Visible == true
	end

	-- 시작해서(프로필 수신) 진영을 정한 세계
	local function bootAs(world, faction)
		world.boot()
		world.setAttr(Names.Attr.Faction, faction)
		return world
	end

	local function openShop(world)
		world.click(world.get(SHOP, "OpenButton"))
	end

	local function row(world, itemId)
		return world.get(SHOP, "Row_" .. itemId)
	end

	local function rowButton(world, itemId)
		return row(world, itemId):FindFirstChild("Button")
	end

	local function upgradeButton(world, monsterId, upgradeId)
		return world.get(SHOP, "UpgradeRow_" .. monsterId .. "_" .. upgradeId):FindFirstChild("Button")
	end

	local function message(world)
		return world.get(SHOP, "Message").Text
	end

	-- 이름이 prefix 로 시작하는 화면 요소의 이름 목록(정렬)
	local function namesWith(world, prefix)
		local out = {}
		for _, descendant in world.gui(SHOP):GetDescendants() do
			if string.sub(descendant.Name, 1, #prefix) == prefix then
				table.insert(out, descendant.Name)
			end
		end
		table.sort(out)
		return out
	end

	local function uiScaleOf(world, guiName)
		return world.gui(guiName):FindFirstChild("UIScale").Scale
	end

	t.test("모바일 군 상점에서 종류 탭과 단계 묶음을 전환한다", function()
		local world = bootAs(buildWorld({ equipment = true, touchOnly = true, screen = { 667, 375 } }), "Military")
		openShop(world)
		local tabs = world.get(SHOP, "EquipmentTabs")
		expect(tabs.ScrollingDirection).toBe("ScrollingDirection.X")
		expect(world.get(SHOP, "EquipmentStage_1").Visible).toBe(true)
		expect(row(world, "Eq_Rifle_01"):FindFirstChild("Preview", true) ~= nil).toBe(true)
		world.click(tabs:FindFirstChild("Fighter"))
		expect(world.get(SHOP, "EquipmentStage_6").Visible).toBe(true)
		expect(row(world, "Eq_Fighter_17"):FindFirstChild("Preview", true) ~= nil).toBe(true)
		expect(world.gui(SHOP):FindFirstChild("Row_Eq_Rifle_01", true)).toBeNil()
		noProblems(world)
	end)

	t.test("짧은 모바일 안전 영역에서도 장비 탭과 스크롤 목록이 겹치지 않는다", function()
		for _, screen in { { 580, 196 }, { 640, 300 }, { 360, 640 } } do
			local world = bootAs(buildWorld({ equipment = true, touchOnly = true, screen = screen }), "Military")
			openShop(world)
			local panel = world.get(SHOP, "Panel")
			local tabs = world.get(SHOP, "EquipmentTabs")
			local scroll = world.get(SHOP, "Scroll")
			expect(world.gui(SHOP).DisplayOrder).toBeGreaterThan(world.config.Ui.FactionSelect.DisplayOrder)
			expect(panel.Size.XOffset).toBeLessThanOrEqual(screen[1])
			expect(panel.Size.YOffset).toBeLessThanOrEqual(screen[2])
			expect(tabs.Position.YOffset + tabs.Size.YOffset).toBeLessThanOrEqual(scroll.Position.YOffset)
			expect(panel.Size.YOffset + scroll.Size.YOffset).toBeGreaterThanOrEqual(44)
			expect(tabs:FindFirstChild("Fighter").Size.YOffset).toBeGreaterThanOrEqual(44)
		end
	end)

	t.test("같은 장비 줄에서 구매 후 비용을 표시하고 현장 소환을 요청한다", function()
		local id = "Eq_Tank_04"
		local world = bootAs(buildWorld({ equipment = true, points = 100000 }), "Military")
		world.setAttr(Names.Attr.SpawnPhase, "Alive")
		openShop(world)
		world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Tank"))
		expect(rowButton(world, id).Text).toBe(Strings.Shop.Buy)
		world.click(rowButton(world, id))
		expect(world.requestsTo(PURCHASE)[1].args[1]).toBe(id)
		world.fire(PROFILE_CHANGED, viewOf(2, 97500, { Unlocked = { [id] = true } }))
		expect(rowButton(world, id).Text).toBe("소환 125 P")
		world.server[Names.Remote.VehicleSummon] = function()
			return false, "ShortRunway"
		end
		world.click(rowButton(world, id))
		local request = world.requestsTo(Names.Remote.VehicleSummon)[1]
		expect({ request.args[1], request.args[2] }).toEqual({ id, "Nearby" })
		expect(world.get(SHOP, "Message").Text).toBe(Strings.Vehicle.Results.ShortRunway)
	end)

	t.test(
		"민간 차량과 무기만 탭으로 보이며 파밍 차량도 같은 줄에서 소환할 수 있다",
		function()
			local id = "Civ_Vehicle_1"
			local world = buildWorld()
			world.server[Names.Remote.FarmGetState] = function()
				return { Seq = 1, Vehicles = { [id] = 1 }, Mods = {}, CooldownEndsAt = 0 }
			end
			bootAs(world, "Civilian")
			world.setAttr(Names.Attr.SpawnPhase, "Alive")
			openShop(world)
			local tabs = world.get(SHOP, "EquipmentTabs")
			expect(tabs:FindFirstChild("CivilVehicle").Visible).toBe(true)
			expect(tabs:FindFirstChild("CivilWeapon").Visible).toBe(true)
			expect(tabs:FindFirstChild("Tank")).toBeNil()
			expect(string.find(rowButton(world, id).Text, "소환", 1, true) ~= nil).toBe(true)
			expect(row(world, id):FindFirstChild("Preview", true) ~= nil).toBe(true)
			world.click(tabs:FindFirstChild("CivilWeapon"))
			expect(world.gui(SHOP):FindFirstChild("Row_" .. id, true)).toBeNil()
			expect(row(world, "Wpn_Pistol_T1"):FindFirstChild("Preview", true) ~= nil).toBe(true)
		end
	)

	local function sortedKeys(map)
		local out = {}
		for key in map do
			table.insert(out, key)
		end
		table.sort(out)
		return out
	end

	----------------------------------------------------------------------
	-- DataController: 프로필 보기 수신
	----------------------------------------------------------------------
	t.describe("DataController: 프로필 보기 수신", function()
		t.test(
			"Start 는 이벤트를 구독하고 Data.GetProfile 로 조회해서 보기를 보관하고 ProfileChanged 를 알린다",
			function()
				local world = buildWorld()
				world.init()
				local controller = world.controllers.DataController
				expect(controller.Priority).toBe(10)
				expect(controller.getProfile()).toBeNil() -- 받기 전
				local received = {}
				controller.ProfileChanged:Connect(function(view)
					table.insert(received, view)
				end)
				world.start()
				expect(#world.requestsTo(GET_PROFILE)).toBe(1)
				expect(world.clientEvents[PROFILE_CHANGED]:Count()).toBe(1)
				expect(controller.getProfile().Points).toBe(DEFAULT_POINTS)
				expect(#received).toBe(1)
				expect(received[1].Points).toBe(DEFAULT_POINTS)
				noProblems(world)
			end
		)

		t.test(
			"이벤트가 오면 더 큰 Seq 만 채택하고, 같거나 낡은 Seq·형식 불량은 무시한다",
			function()
				local world = buildWorld()
				world.boot()
				local controller = world.controllers.DataController
				local changes = 0
				controller.ProfileChanged:Connect(function()
					changes += 1
				end)
				world.fire(PROFILE_CHANGED, viewOf(5, 700))
				expect(controller.getProfile().Points).toBe(700)
				expect(changes).toBe(1)
				for _, ignored in { viewOf(4, 1), viewOf(5, 2), { Seq = 9, Points = "엉터리" }, "엉터리" } do
					world.fire(PROFILE_CHANGED, ignored)
				end
				expect(controller.getProfile().Points).toBe(700)
				expect(changes).toBe(1)
				world.fire(PROFILE_CHANGED, viewOf(6, 800))
				expect(controller.getProfile().Points).toBe(800)
				noProblems(world)
			end
		)

		t.test(
			"먼저 온 이벤트가 나중에 도착한 낡은 조회 응답으로 덮어써지지 않는다(Seq 로 순서 보장)",
			function()
				local world = buildWorld()
				world.server[GET_PROFILE] = function()
					return coroutine.yield(PENDING) -- 응답이 느리다
				end
				world.boot()
				expect(#world.pending).toBe(1)
				world.fire(PROFILE_CHANGED, viewOf(7, 111))
				world.respond(viewOf(2, 222)) -- 낡은 응답
				expect(world.controllers.DataController.getProfile().Points).toBe(111)
				noProblems(world)
			end
		)

		-- 서버가 아직 프로필을 불러오지 못했거나(nil) 호출 제한이면 응답이 없다. 통신 오류·엉터리 응답도 죽지 않고 재시도한다.
		for label, bad in
			{
				["nil(로드 전·호출 제한)"] = function()
					return nil
				end,
				["통신 오류"] = function()
					error("통신 오류")
				end,
				["형식이 틀린 응답"] = function()
					return "엉터리"
				end,
			}
		do
			t.test(
				"조회가 실패하면("
					.. label
					.. ") 경고를 한 번 남기고 재시도 간격 뒤에 다시 조회하며, 성공하면 멈춘다",
				function()
					local world = buildWorld()
					local calls = 0
					world.server[GET_PROFILE] = function()
						calls += 1
						if calls < 3 then
							return bad()
						end
						return viewOf(1, DEFAULT_POINTS)
					end
					world.boot()
					expect(calls).toBe(1)
					expect(world.controllers.DataController.getProfile()).toBeNil()
					expect(world.logCount("Warn", "프로필을 받지 못했다")).toBe(1)
					local retry = world.config.Ui.Shop.ProfileRetrySeconds
					expect(retry).toBeGreaterThan(1) -- 서버 호출 제한(초당 1회)보다 길다
					world.step(retry - 0.5)
					expect(calls).toBe(1)
					world.step(0.6)
					expect(calls).toBe(2)
					world.step(retry + 0.1)
					expect(calls).toBe(3)
					expect(world.controllers.DataController.getProfile().Points).toBe(DEFAULT_POINTS)
					expect(world.logCount("Warn", "프로필을 받지 못했다")).toBe(1) -- 반복 경고 없음
					world.step(retry * 3)
					expect(calls).toBe(3) -- 성공하면 더는 조회하지 않는다
					expect(world.errors[1]).toBeNil()
				end
			)
		end

		t.test(
			"재시도를 기다리는 동안 이벤트가 먼저 와서 값이 채워지면 더 조회하지 않는다",
			function()
				local world = buildWorld()
				local calls = 0
				world.server[GET_PROFILE] = function()
					calls += 1
					return nil
				end
				world.boot()
				world.fire(PROFILE_CHANGED, viewOf(3, 333))
				world.step(world.config.Ui.Shop.ProfileRetrySeconds * 3)
				expect(calls).toBe(1)
				expect(world.controllers.DataController.getProfile().Points).toBe(333)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 화면 구성·배치
	----------------------------------------------------------------------
	t.describe("상점 클라이언트: 화면 구성과 배치", function()
		t.test(
			"Init 은 PlayerGui 아래에 PointsHud·Shop 화면을 만든다(ResetOnSpawn=false, DisplayOrder, 안전 영역)",
			function()
				local world = buildWorld()
				world.init()
				expect(world.controllers.ShopController.Priority).toBe(60)
				for guiName, ui in { [HUD] = world.config.Ui.PointsHud, [SHOP] = world.config.Ui.Shop } do
					local gui = world.gui(guiName)
					expect(gui.ClassName).toBe("ScreenGui")
					expect(gui.ResetOnSpawn).toBe(false) -- 캐릭터가 다시 태어나도 남아 있어야 한다
					expect(gui.DisplayOrder).toBe(ui.DisplayOrder)
					expect(gui.ScreenInsets).toBe("ScreenInsets.CoreUISafeInsets")
				end
				noProblems(world)
			end
		)

		t.test(
			"진영을 고르기 전에는 포인트 HUD·열기 버튼·패널이 숨겨져 있고, 진영을 고르면 HUD 와 열기 버튼이 나타난다",
			function()
				local world = buildWorld()
				world.boot()
				expect(visible(world.get(HUD, "Pill"))).toBe(false)
				expect(visible(world.get(SHOP, "OpenButton"))).toBe(false)
				expect(visible(world.get(SHOP, "Backdrop"))).toBe(false)
				world.setAttr(Names.Attr.Faction, "Military")
				expect(visible(world.get(HUD, "Pill"))).toBe(true)
				expect(visible(world.get(SHOP, "OpenButton"))).toBe(true)
				expect(world.get(SHOP, "OpenButton").Text).toBe(Strings.Shop.OpenButton)
				expect(visible(world.get(SHOP, "Backdrop"))).toBe(false) -- 열기를 눌러야 열린다
				noProblems(world)
			end
		)

		t.test(
			"PlayerGui 가 아직 없으면 Init 은 기다리지 않고, Start 가 나타날 때까지 기다렸다가 화면을 만든다",
			function()
				local world = buildWorld({ noPlayerGui = true })
				world.init() -- 대기 금지: 화면이 아직 없어도 오류 없이 끝난다
				expect(world.errors[1]).toBeNil()
				world.start()
				world.step(1)
				expect(world.gui(SHOP)).toBeNil()
				world.playerGui.Parent = world.player
				world.step(0.5)
				expect(world.gui(SHOP)).never.toBeNil()
				expect(world.gui(HUD)).never.toBeNil()
				noProblems(world)
			end
		)

		t.test(
			"PlayerGui 가 끝내 나타나지 않으면 오류 로그만 남기고 멈춘다(예외 없음)",
			function()
				local world = buildWorld({
					noPlayerGui = true,
					config = function(config)
						config.Ui.Shop.WaitForChildTimeout = 2
					end,
				})
				world.boot()
				world.step(5)
				expect(world.errors[1]).toBeNil()
				expect(world.gui(SHOP)).toBeNil()
				expect(world.logCount("Error", "PlayerGui")).toBe(1)
			end
		)

		-- 겹침 방지: 포인트 알약과 '상점' 열기 버튼은 같은 Hud 틀(화면 크기에 맞춘 투명 틀) 안에서 왼쪽 가운데에 위아래로 쌓는다.
		-- 가짜 환경은 렌더링을 못 하므로 "겹칠 수 없는 구조인가"(위치 관계)를 본다. 실제 모양은 사람이 확인한다.
		t.test(
			"포인트 알약과 열기 버튼은 왼쪽 아래 열에 위아래로 쌓이고(겹치지 않음) 화면 안이다",
			function()
				for _, screen in SCREENS do
					local world = buildWorld({ touchOnly = screen.touch, screen = screen.size })
					bootAs(world, "Military")
					local hudUi, shopUi = world.config.Ui.PointsHud, world.config.Ui.Shop
					local pill = world.get(HUD, "Pill")
					local open = world.get(SHOP, "OpenButton")
					local where = screen.name
					-- 둘 다 왼쪽 가장자리 여백에서 시작하고 세로 기준(화면 높이 비율)이 같다
					expect(pill.Position.XOffset).toBe(hudUi.Margin)
					expect(open.Position.XOffset).toBe(hudUi.Margin)
					expect(pill.Position.YScale).toBe(hudUi.AnchorY)
					expect(open.Position.YScale).toBe(hudUi.AnchorY)
					-- 열기 버튼의 위쪽 끝 = 알약의 아래쪽 끝 + 간격(같은 기준 위의 오프셋 비교)
					expect(open.Position.YOffset - pill.Position.YOffset).toBe(pill.Size.YOffset + shopUi.OpenButtonGap)
					expect(open.Position.YOffset).toBeGreaterThan(pill.Position.YOffset + pill.Size.YOffset - 1)
					-- 두 화면 모두 투명 틀 안에 있고, 틀은 입력을 막지 않으며 화면 크기에 맞춘다(1/배율)
					for _, guiName in { HUD, SHOP } do
						local hud = world.get(guiName, "Hud")
						local scale = uiScaleOf(world, guiName)
						expect(hud.Active).toBe(false)
						expect(hud.BackgroundTransparency).toBe(1)
						expect(hud.Size.XScale * scale).toBeNear(1, 1e-9)
						expect(hud.Size.YScale * scale).toBeNear(1, 1e-9)
					end
					-- 화면상 위치(12단계: 왼쪽 아래 열): 쌓음 전체가 화면 안(위쪽 가운데 열기 버튼 줄과의 겹침은 hud_scenes.spec 이 검사한다)
					local scale = uiScaleOf(world, HUD)
					local virtualH = screen.size[2] / scale
					local top = hudUi.AnchorY * virtualH + pill.Position.YOffset
					local bottom = top + pill.Size.YOffset + shopUi.OpenButtonGap + open.Size.YOffset
					if bottom > virtualH + 1e-6 or top < 0 then
						error(
							where
								.. ": 왼쪽 아래 쌓음이 화면 밖이다 (위 "
								.. top
								.. ", 아래 "
								.. bottom
								.. ", 화면 높이 "
								.. virtualH
								.. ")",
							0
						)
					end
					expect((hudUi.Margin + math.max(hudUi.Size[1], shopUi.OpenButtonSize[1])) * scale).toBeLessThanOrEqual(
						screen.size[1]
					)
					noProblems(world)
				end
			end
		)

		t.test("터치 친화 크기: 열기 버튼·구매 버튼·행 높이는 Config 값 이상이다", function()
			local world = bootAs(buildWorld(), "Monster")
			local ui = world.config.Ui.Shop
			expect(world.get(SHOP, "OpenButton").Size.XOffset).toBe(ui.OpenButtonSize[1])
			expect(world.get(SHOP, "OpenButton").Size.YOffset).toBeGreaterThanOrEqual(ui.OpenButtonSize[2])
			expect(ui.BuyButtonSize[2]).toBeGreaterThanOrEqual(64)
			expect(ui.RowHeight).toBeGreaterThanOrEqual(100)
			openShop(world)
			local button = rowButton(world, LAND)
			expect(button.Size.XOffset).toBeGreaterThanOrEqual(ui.BuyButtonSize[1])
			expect(button.Size.YOffset).toBeGreaterThanOrEqual(ui.BuyButtonSize[2])
			expect(row(world, LAND).Size.YOffset).toBeGreaterThanOrEqual(ui.RowHeight)
			expect(upgradeButton(world, BIO, HEALTH).Size.YOffset).toBeGreaterThanOrEqual(ui.BuyButtonSize[2])
			noProblems(world)
		end)

		t.test(
			"터치 기기는 주변 입력 장치와 관계없이 모바일 배율을 유지하고 터치가 꺼지면 PC 배율로 바뀐다",
			function()
				local function distinguishScales(config)
					config.Platform.Mobile.UiScale = 1.2
				end
				local pc = bootAs(buildWorld({ config = distinguishScales }), "Military")
				local mobile = bootAs(buildWorld({ touchOnly = true, config = distinguishScales }), "Military")
				local platform = pc.config.Platform
				expect(platform.Mobile.UiScale).never.toBe(platform.Pc.UiScale)
				for _, guiName in { HUD, SHOP } do
					expect(uiScaleOf(pc, guiName)).toBe(platform.Pc.UiScale)
					expect(uiScaleOf(mobile, guiName)).toBe(platform.Mobile.UiScale)
				end
				mobile.uis.KeyboardEnabled = true
				mobile.uis.MouseEnabled = true
				mobile.fire(PROFILE_CHANGED, viewOf(2, 10))
				expect(uiScaleOf(mobile, HUD)).toBe(platform.Mobile.UiScale)
				mobile.uis.TouchEnabled = false
				mobile.fire(PROFILE_CHANGED, viewOf(3, 10)) -- 아무 갱신
				for _, guiName in { HUD, SHOP } do
					expect(uiScaleOf(mobile, guiName)).toBe(platform.Pc.UiScale)
					expect(mobile.get(guiName, "Hud").Size.XScale * platform.Pc.UiScale).toBeNear(1, 1e-9)
				end
			end
		)

		t.test(
			"패널은 화면 너비에 맞춰 줄고(좁은 화면은 행이 세로 배치), 화면 크기가 바뀌면 다시 맞춘다",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 360, 780 } })
				bootAs(world, "Monster")
				openShop(world)
				local ui = world.config.Ui.Shop
				local scale = world.config.Platform.Mobile.UiScale
				local panel = world.get(SHOP, "Panel")
				expect(panel.Size.XOffset).toBe(math.floor(360 / scale - 2 * ui.Padding))
				expect(panel.Size.XOffset).toBeLessThan(ui.PanelWidth)
				expect(rowButton(world, LAND).Size.XScale).toBe(1) -- 좁은 화면: 버튼이 행 전체 너비
				world.gui(SHOP).AbsoluteSize = world.Vector2.new(1920, 1080)
				expect(panel.Size.XOffset).toBe(ui.PanelWidth)
				expect(rowButton(world, LAND).Size.XScale).toBe(0)
				-- 내용이 화면보다 길면 패널은 화면 높이 비율 한도까지만 자라고 안쪽이 스크롤한다
				world.get(SHOP, "Scroll"):FindFirstChild("UIListLayout").AbsoluteContentSize =
					world.Vector2.new(0, 9000)
				expect(panel.Size.YOffset).toBeLessThanOrEqual(1080 * ui.PanelMaxHeightScale)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 표시: 포인트 HUD · 행 상태 · 서버 값 반영
	----------------------------------------------------------------------
	t.describe("상점 클라이언트: 서버 값 반영", function()
		t.test(
			"프로필을 받기 전에는 HUD 가 '-' 이고 상점은 불러오는 중이며 어떤 버튼도 요청하지 않는다",
			function()
				local world = buildWorld()
				world.server[GET_PROFILE] = function()
					return nil
				end
				bootAs(world, "Monster")
				expect(world.get(HUD, "Pill").Text).toBe(Strings.Points.HudLoading)
				openShop(world)
				expect(visible(world.get(SHOP, "Loading"))).toBe(true)
				expect(world.get(SHOP, "Loading").Text).toBe(Strings.Shop.Loading)
				world.click(rowButton(world, LAND))
				world.click(upgradeButton(world, BIO, HEALTH))
				expect(#world.requestsTo(PURCHASE)).toBe(0)
				expect(#world.requestsTo(UPGRADE)).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"프로필을 받으면 HUD 에 천 단위 쉼표 포인트가 보이고, 변경 이벤트로 갱신된다",
			function()
				local world = buildWorld({ points = 1234567 })
				bootAs(world, "Military")
				expect(world.get(HUD, "Pill").Text).toBe(string.format(Strings.Points.Hud, "1,234,567"))
				world.fire(PROFILE_CHANGED, viewOf(2, 42))
				expect(world.get(HUD, "Pill").Text).toBe(string.format(Strings.Points.Hud, "42"))
				world.fire(PROFILE_CHANGED, viewOf(1, 999)) -- 낡은 Seq 는 화면을 바꾸지 않는다
				expect(world.get(HUD, "Pill").Text).toBe(string.format(Strings.Points.Hud, "42"))
				noProblems(world)
			end
		)

		t.test(
			"행은 현재 진영의 상품이고, 괴수 진영만 업그레이드 행(괴수 × 업그레이드 3종)이 있다",
			function()
				local world = bootAs(buildWorld(), "Monster")
				openShop(world)
				local monsters = {}
				for id, item in MonstersData do
					table.insert(monsters, id)
					expect(row(world, id).Name).toBe("Row_" .. id)
					expect(item.Faction).toBe("Monster")
				end
				table.sort(monsters)
				expect(#namesWith(world, "Row_")).toBe(#monsters)
				expect(#namesWith(world, "UpgradeRow_")).toBe(#monsters * #world.config.Shop.UpgradeOrder)
				expect(world.get(SHOP, "Row_" .. BIO .. ".NameText").Text).toBe(Strings.Items[BIO].Name)

				local oldRow = row(world, BIO)
				world.setAttr(Names.Attr.Faction, "Military") -- 진영이 바뀌면 행이 바뀌고 낡은 행은 지워진다
				expect(world.isDestroyed(oldRow)).toBe(true)
				expect(#namesWith(world, "UpgradeRow_")).toBe(0)
				expect(#namesWith(world, "Row_")).toBe(2) -- 소총 탭: 망원경 + 로켓 발사기(D-399, 군 무기 상품도 소총 탭)
				world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Tank"))
				expect(row(world, TANK).Name).toBe("Row_" .. TANK)
				noProblems(world)
			end
		)

		t.test(
			"행 상태: 기본 해금은 보유 중, 가격 이상이면 구매 가능(경계값), 모자라면 포인트 부족, 서버가 해금을 알려 주면 보유 중",
			function()
				local prices = TableUtil.deepCopy(buildWorld().config.Shop.Prices)
				expect(prices[AIR]).toBeGreaterThan(prices[LAND])
				local world = buildWorld({ points = prices[LAND] }) -- 정확히 가격만큼
				bootAs(world, "Monster")
				openShop(world)
				expect(rowButton(world, BIO).Text).toBe(Strings.Shop.Owned)
				expect(rowButton(world, LAND).Text).toBe(Strings.Shop.Buy)
				world.click(rowButton(world, AIR)) -- 포인트 부족: 누르면 아무 일도 없다
				expect(#world.requestsTo(PURCHASE)).toBe(0)
				expect(world.get(SHOP, "Row_" .. AIR .. ".MetaB").Text).toBe(Strings.Shop.NotEnoughHint)
				world.click(rowButton(world, BIO)) -- 보유 중
				expect(#world.requestsTo(PURCHASE)).toBe(0)
				world.fire(PROFILE_CHANGED, viewOf(2, 0, { Unlocked = { [LAND] = true } }))
				expect(rowButton(world, LAND).Text).toBe(Strings.Shop.Owned)
				world.click(rowButton(world, LAND))
				expect(#world.requestsTo(PURCHASE)).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"업그레이드 행: 해금한 괴수만 강화할 수 있고, 레벨·최대 레벨이 표시된다",
			function()
				local maxLevel = buildWorld().config.Shop.Upgrades[HEALTH].MaxLevel
				local world = buildWorld()
				bootAs(world, "Monster")
				openShop(world)
				world.click(upgradeButton(world, LAND, HEALTH)) -- 아직 사지 않은 괴수: 잠김
				expect(#world.requestsTo(UPGRADE)).toBe(0)
				expect(upgradeButton(world, LAND, HEALTH).Text).toBe(Strings.Shop.LockedHint)
				world.click(upgradeButton(world, BIO, HEALTH))
				expect(#world.requestsTo(UPGRADE)).toBe(1)
				world.fire(
					PROFILE_CHANGED,
					viewOf(2, DEFAULT_POINTS, { MonsterUpgrades = { [BIO] = { [HEALTH] = maxLevel } } })
				)
				expect(upgradeButton(world, BIO, HEALTH).Text).toBe(Strings.Shop.MaxLevel)
				world.click(upgradeButton(world, BIO, HEALTH))
				expect(#world.requestsTo(UPGRADE)).toBe(1) -- 최대 레벨은 요청하지 않는다
				noProblems(world)
			end
		)

		t.test("같은 프레임의 프로필·진영 변경은 한 번의 갱신으로 합쳐진다", function()
			local world = bootAs(buildWorld(), "Monster")
			local before = world.deferCalls
			world.player:SetAttribute(Names.Attr.Faction, "Civilian")
			world.clientEvents[PROFILE_CHANGED]:Fire(viewOf(2, 77))
			world.clientEvents[PROFILE_CHANGED]:Fire(viewOf(3, 88))
			world.flush()
			expect(world.deferCalls - before).toBe(1)
			expect(world.get(HUD, "Pill").Text).toBe(string.format(Strings.Points.Hud, "88"))
			noProblems(world)
		end)
	end)

	----------------------------------------------------------------------
	-- 요청: 구매·업그레이드
	----------------------------------------------------------------------
	t.describe("상점 클라이언트: 구매·업그레이드 요청", function()
		t.test(
			"활성 구매 버튼은 Shop.Purchase 로 상품 ID 문자열 하나만 보내고, 성공 응답이어도 서버 값(프로필)이 오기 전에는 행이 바뀌지 않는다",
			function()
				local world = bootAs(buildWorld(), "Monster")
				openShop(world)
				world.click(rowButton(world, LAND))
				local requests = world.requestsTo(PURCHASE)
				expect(#requests).toBe(1)
				expect(requests[1].args.n).toBe(1)
				expect(requests[1].args[1]).toBe(LAND)
				expect(message(world)).toBe(Strings.Shop.Result.Ok)
				expect(rowButton(world, LAND).Text).toBe(Strings.Shop.Buy) -- 표시 전용: 서버가 보내 줘야 바뀐다
				world.fire(
					PROFILE_CHANGED,
					viewOf(2, DEFAULT_POINTS - world.config.Shop.Prices[LAND], { Unlocked = { [LAND] = true } })
				)
				expect(rowButton(world, LAND).Text).toBe(Strings.Shop.Owned)
				noProblems(world)
			end
		)

		t.test("강화 버튼은 Shop.Upgrade 로 괴수 ID 와 업그레이드 ID 만 보낸다", function()
			local world = bootAs(buildWorld(), "Monster")
			openShop(world)
			world.click(upgradeButton(world, BIO, HEALTH))
			local requests = world.requestsTo(UPGRADE)
			expect(requests[1].args.n).toBe(2)
			expect(requests[1].args[1]).toBe(BIO)
			expect(requests[1].args[2]).toBe(HEALTH)
			expect(message(world)).toBe(Strings.Shop.Result.Ok)
			expect(#world.requestsTo(PURCHASE)).toBe(0)
		end)

		-- 결과 코드마다 한국어 메시지. 실패해도 화면(행)은 서버 값이 오기 전에는 그대로다.
		for _, code in sortedKeys(ShopRules.Code) do
			if code ~= "Ok" then
				t.test(
					"응답 코드 "
						.. code
						.. " → 한국어 메시지를 보여 주고 MessageClearSeconds 뒤에 지운다",
					function()
						local world = bootAs(buildWorld(), "Monster")
						openShop(world)
						world.server[PURCHASE] = function()
							return false, code
						end
						world.click(rowButton(world, LAND))
						expect(message(world)).toBe(Strings.Shop.Result[code])
						expect(message(world)).never.toBe("")
						local clearAfter = world.config.Ui.Shop.MessageClearSeconds
						world.step(clearAfter - 0.5)
						expect(message(world)).toBe(Strings.Shop.Result[code])
						world.step(0.6)
						expect(message(world)).toBe("")
						noProblems(world)
					end
				)
			end
		end

		t.test("낡은 '메시지 지우기' 예약이 새 메시지를 일찍 지우지 않는다", function()
			local world = bootAs(buildWorld(), "Monster")
			openShop(world)
			local clearAfter = world.config.Ui.Shop.MessageClearSeconds
			world.server[PURCHASE] = function()
				return false, "NotEnough"
			end
			world.click(rowButton(world, LAND))
			world.step(clearAfter - 1)
			world.server[PURCHASE] = function()
				return false, "AlreadyOwned"
			end
			world.click(rowButton(world, LAND))
			world.step(2) -- 첫 예약 시각이 지났지만 두 번째 메시지는 남아 있어야 한다
			expect(message(world)).toBe(Strings.Shop.Result.AlreadyOwned)
			world.step(clearAfter)
			expect(message(world)).toBe("")
		end)

		t.test(
			"nil 응답(서버 호출 제한)과 통신 오류는 Throttled 메시지이고 잠금이 풀리며, 이상한 코드는 안전하게 처리한다",
			function()
				local world = bootAs(buildWorld(), "Monster")
				openShop(world)
				local calls = 0
				world.server[PURCHASE] = function()
					calls += 1
					if calls == 1 then
						return nil -- 호출 제한: 응답 없음
					elseif calls == 2 then
						error("통신 오류")
					elseif calls == 3 then
						return false, 42 -- 코드가 문자열이 아니다
					end
					return false, "처음 보는 코드"
				end
				local expected =
					{ Strings.Shop.Result.Throttled, Strings.Shop.Result.Throttled, Strings.Shop.Result.Invalid, "" }
				for index = 1, 4 do
					world.click(rowButton(world, LAND)) -- 매번 잠겨 있지 않아야 눌린다
					expect(calls).toBe(index)
					expect(message(world)).toBe(expected[index])
				end
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test(
			"응답을 기다리는 동안 모든 버튼이 잠겨 중복 요청이 없고, 응답이 오면 풀린다",
			function()
				local world = bootAs(buildWorld(), "Monster")
				openShop(world)
				world.server[PURCHASE] = function()
					return coroutine.yield(PENDING)
				end
				world.click(rowButton(world, LAND))
				world.click(rowButton(world, LAND)) -- 연타
				world.click(rowButton(world, AIR))
				world.click(upgradeButton(world, BIO, HEALTH))
				expect(#world.requestsTo(PURCHASE)).toBe(1)
				expect(#world.requestsTo(UPGRADE)).toBe(0)
				world.respond(false, "NotEnough")
				expect(message(world)).toBe(Strings.Shop.Result.NotEnough)
				world.server[PURCHASE] = function()
					return true, "Ok"
				end
				world.click(rowButton(world, AIR)) -- 잠금이 풀렸다
				expect(#world.requestsTo(PURCHASE)).toBe(2)
				noProblems(world)
			end
		)
	end)

	----------------------------------------------------------------------
	-- 열기·닫기, 정리
	----------------------------------------------------------------------
	t.describe("상점 클라이언트: 열기·닫기와 정리", function()
		t.test(
			"열기 버튼으로 패널을 열면 열기 버튼이 숨겨지고, 닫기 버튼·패널 바깥(막)으로 닫으면 다시 보이며 메시지가 지워진다",
			function()
				local world = bootAs(buildWorld(), "Monster")
				openShop(world)
				expect(visible(world.get(SHOP, "Backdrop"))).toBe(true)
				expect(visible(world.get(SHOP, "OpenButton"))).toBe(false)
				expect(world.get(SHOP, "CloseButton").Text).toBe(Strings.Shop.Close)
				expect(world.get(SHOP, "Title").Text).toBe(Strings.Shop.Title)
				world.server[PURCHASE] = function()
					return false, "NotEnough"
				end
				world.click(rowButton(world, LAND))
				expect(message(world)).never.toBe("")
				world.click(world.get(SHOP, "CloseButton"))
				expect(visible(world.get(SHOP, "Backdrop"))).toBe(false)
				expect(visible(world.get(SHOP, "OpenButton"))).toBe(true)
				expect(message(world)).toBe("")
				openShop(world)
				world.click(world.get(SHOP, "Backdrop")) -- 바깥을 누르면 닫는다
				expect(visible(world.get(SHOP, "Backdrop"))).toBe(false)
				noProblems(world)
			end
		)

		t.test("목록은 열려 있는 동안에만 만든다(닫힌 동안은 행 Instance 가 없다)", function()
			local world = bootAs(buildWorld(), "Monster")
			expect(#namesWith(world, "Row_")).toBe(0)
			openShop(world)
			expect(#namesWith(world, "Row_")).toBeGreaterThan(0)
			local before = row(world, LAND)
			world.fire(PROFILE_CHANGED, viewOf(2, 1)) -- 갱신은 행을 새로 만들지 않고 재사용한다
			expect(row(world, LAND)).toBe(before)
		end)

		t.test(
			"플레이어가 사라지면(Destroying) 화면과 모든 연결을 정리하고 이후 변경·늦은 응답이 오류를 내지 않는다",
			function()
				local world = bootAs(buildWorld(), "Monster")
				openShop(world)
				world.server[PURCHASE] = function()
					return coroutine.yield(PENDING)
				end
				world.click(rowButton(world, LAND))
				local shop, hud = world.gui(SHOP), world.gui(HUD)
				world.player.Destroying:Fire()
				expect(world.isDestroyed(shop)).toBe(true)
				expect(world.isDestroyed(hud)).toBe(true)
				expect(world.clientEvents[PROFILE_CHANGED]:Count()).toBe(0) -- 이벤트 구독도 끊긴다
				world.respond(true, "Ok") -- 정리 뒤에 돌아온 응답
				world.setAttr(Names.Attr.Faction, "Military")
				world.step(10) -- 지연된 '메시지 지우기' 도 무시된다
				noProblems(world)
			end
		)
	end)
end
