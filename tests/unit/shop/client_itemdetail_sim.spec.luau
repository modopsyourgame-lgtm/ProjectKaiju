--!nonstrict
-- 상점·소환·차고·괴수 선택 화면의 상세 패널(Ui/ItemDetailView + 각 View 연결, D-396) 시뮬레이션 스펙. 계약: docs/SHOP_DETAILS.md §4.
-- 진짜 View·컨트롤러·순수 규칙을 ClientWorld(가짜 Roblox 세계)에서 실행한다. 상점 화면은 진짜 src/shared/ItemDetailSource(상세 정보 연결)까지 끝에서 끝까지 확인하고,
-- 나머지 화면은 같은 상세 정보 공급자를 시험용 환경(tests/support/ItemDetailData)으로 바꿔 끼워 화면 쪽 동작(항목 선택 → 패널 갱신, 선택 해제, 스크롤, 행동 버튼, 레이아웃 불변)만 본다.
-- 확인하는 것: 항목 선택 → 상세 패널이 보이고 내용이 바뀜 · ← 목록·탭 전환·창 닫기 → 패널이 닫히고 목록이 돌아옴 · 스크롤 영역(ScrollingFrame) 존재 · 행동 버튼이 목록 줄 버튼과 같은 글자·같은 일 ·
--             모든 화면이 같은 패널 구조 · 패널이 목록 칸과 같은 자리·크기라서 창의 다른 요소가 밀리지 않음 · 터치 대상 44px 이상 · 상세 생성 오류가 나도 선택·구매는 그대로.
-- 확인하지 못하는 것: 실제 렌더링(글자 크기·줄바꿈·겹침·스크롤 감각)·실제 터치 → PROGRESS.md 의 "사용자 직접 확인 목록".
local ClientWorld = require("../../support/ClientWorld")
local ItemDetailData = require("../../support/ItemDetailData")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local TableUtil = t.load("shared/Util/TableUtil")
	local Hud = t.load("shared/Config/Hud")
	local Vector3 = MapWorld.Vector3
	local MonstersData = t.load("shared/Data/Unlocks/Monsters")
	local MilitaryData = t.load("shared/Data/Unlocks/Military")
	local CivilianData = t.load("shared/Data/Unlocks/Civilian")
	local DETAIL = Strings.ItemDetail

	local data = ItemDetailData.new(t) -- 시험용 상세 정보 공급자(진짜 데이터를 같은 순서로 모은 환경)

	----------------------------------------------------------------------
	-- 도우미
	----------------------------------------------------------------------

	-- 상세 정보 공급자를 시험용 환경으로 바꿔 끼운다. calls 에 (kind, id) 호출을 기록하고 failWith 가 있으면 오류를 던진다.
	local function fakeSource(calls, failWith)
		return {
			envOf = function()
				return data.Env
			end,
			build = function(_config, kind, id)
				table.insert(calls, { Kind = kind, Id = id })
				if failWith ~= nil then
					error(failWith)
				end
				return data.Detail(kind, id)
			end,
		}
	end

	-- 카탈로그(UnlockCatalog)를 같은 규칙(Catalog.build)으로 만들어 넣는다(Roblox 전용 집계라서 폴더 순회를 못 한다)
	local function catalogOverride(w, withEquipment)
		local sections = {
			Monsters = TableUtil.deepCopy(MonstersData),
			Military = TableUtil.deepCopy(MilitaryData),
			Civilian = TableUtil.deepCopy(CivilianData),
		}
		if withEquipment then
			local registry = w.loadShared("EquipmentData")
			local vehicles = w.loadShared("Data/Vehicles")
			w.loadShared("Logic/Equipment").extendConfig(w.config, w.loadShared("Data/EquipmentRoster"), vehicles)
			sections.Equipment = registry.Items
		end
		local built, reason = w.loadShared("Logic/Catalog")
			.build(sections, w.loadShared("Data/Factions"), w.config.Shop.Prices)
		assert(built ~= nil, tostring(reason))
		return TableUtil.deepFreeze(built)
	end

	-- 상세 패널(Frame) 안의 모든 글자(만든 순서)
	local function texts(frame)
		local out = {}
		for _, node in frame:GetDescendants() do
			if node.ClassName == "TextLabel" or node.ClassName == "TextButton" then
				if node.Text ~= "" then
					table.insert(out, node.Text)
				end
			end
		end
		return out
	end

	local function hasText(frame, wanted)
		for _, text in texts(frame) do
			if text == wanted then
				return true
			end
		end
		return false
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	-- 패널의 공통 구조(어느 화면이든 같다): 제목 줄(Back·Title·Action) + 스크롤 영역
	local function structureOf(frame)
		local names = {}
		for _, node in frame:GetDescendants() do
			if
				node.Name == "Back"
				or node.Name == "Title"
				or node.Name == "Action"
				or node.Name == "DetailScroll"
				or node.Name == "Header"
			then
				table.insert(names, node.Name .. ":" .. node.ClassName)
			end
		end
		table.sort(names)
		return table.concat(names, ",")
	end

	local COMMON = "Action:TextButton,Back:TextButton,DetailScroll:ScrollingFrame,Header:Frame,Title:TextLabel"

	local function expectScrollable(frame)
		local scroll = frame:FindFirstChild("DetailScroll")
		expect(scroll.ClassName).toBe("ScrollingFrame")
		expect(scroll.ScrollingDirection).toBe("ScrollingDirection.Y")
		expect(scroll.AutomaticCanvasSize).toBe("AutomaticSize.Y")
		expect(scroll.ScrollBarThickness).toBeGreaterThan(0)
	end

	local function expectTouchTargets(frame)
		for _, name in { "Back", "Action" } do
			local button = frame:FindFirstChild(name, true)
			expect(button.Size.YOffset >= Hud.MinButtonPx).toBe(true)
			expect(button.Size.XOffset >= Hud.MinButtonPx).toBe(true)
		end
	end

	----------------------------------------------------------------------
	-- 1) 상점(군·민간·괴수): 진짜 ItemDetailSource 로 끝에서 끝까지
	----------------------------------------------------------------------
	local SHOP = "Shop"
	local PURCHASE = Names.Remote.ShopPurchase
	local GET_PROFILE = Names.Remote.DataGetProfile
	local PROFILE_CHANGED = Names.Remote.DataProfileChanged

	local function shopWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = { "DataController", "ShopController" },
			screen = opts.screen,
			touchOnly = opts.touchOnly,
			deferPropertySignals = opts.deferPropertySignals,
			overrides = function(w)
				local overrides = { UnlockCatalog = catalogOverride(w, true) }
				if opts.fake then
					overrides.ItemDetailSource = opts.fake
				end
				return overrides
			end,
		})
		world.view = { Seq = 1, Points = opts.points or 100000, Unlocked = {}, MonsterUpgrades = {} }
		world.server[GET_PROFILE] = function()
			return TableUtil.deepCopy(world.view)
		end
		world.server[PURCHASE] = function()
			return true, "Ok"
		end
		world.server[Names.Remote.FarmGetState] = function()
			return { Seq = 1, Vehicles = {}, Mods = {}, CooldownEndsAt = 0 }
		end
		world.boot()
		world.setAttr(Names.Attr.Faction, opts.faction or "Military")
		world.setAttr(Names.Attr.SpawnPhase, "Alive")
		world.click(world.get(SHOP, "OpenButton"))
		return world
	end

	local function shopRow(world, id)
		return world.get(SHOP, "Row_" .. id)
	end

	t.describe("상점: 항목을 고르면 상세 패널이 목록 칸을 대신 차지한다(군)", function()
		local ID = "Eq_Tank_04"

		local function openTankDetail(world)
			world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Tank"))
			world.click(shopRow(world, ID):FindFirstChild("Info"))
		end

		t.test(
			"정보 칸을 누르면 상세 패널이 보이고 이름·구역·체력·속도·무장·좌석이 진짜 데이터로 나온다",
			function()
				local world = shopWorld()
				local list = world.get(SHOP, "Scroll")
				local panel = world.get(SHOP, "Panel")
				local panelSize = panel.Size
				local detail = world.get(SHOP, "ItemDetail")
				expect(detail.Visible).toBe(false) -- 처음에는 닫혀 있다
				openTankDetail(world)
				expect(detail.Visible).toBe(true)
				expect(list.Visible).toBe(false) -- 목록 칸을 대신 차지한다
				expect(world.get(SHOP, "ItemDetail.Header.Title").Text).toBe(world.config.Strings.Items[ID].Name)
				local expected = data.Detail("Vehicle", ID)
				for _, line in expected.Lines do
					expect(hasText(detail, line.Label)).toBe(true)
					expect(hasText(detail, line.Value)).toBe(true)
				end
				for _, section in { "Basic", "Speed", "Weapons", "Features" } do
					expect(hasText(detail, DETAIL.Sections[section])).toBe(true)
				end
				expect(hasText(detail, DETAIL.Labels.Health)).toBe(true)
				expect(hasText(detail, DETAIL.Labels.WeaponRange)).toBe(true)
				expect(hasText(detail, Strings.Vehicle.RoleDriver)).toBe(true)
				-- 창의 다른 요소는 그대로다: 패널 크기·머리·메시지
				expect(panel.Size).toEqual(panelSize)
				noProblems(world)
			end
		)

		t.test(
			"상세 패널은 목록 칸과 같은 자리·같은 크기이고 스크롤 영역이 있으며 터치 대상은 44px 이상이다",
			function()
				for _, screen in { { 1280, 720 }, { 360, 640 }, { 667, 375 }, { 640, 300 } } do
					local world = shopWorld({ screen = screen, touchOnly = screen[1] < 1000 })
					openTankDetail(world)
					local detail = world.get(SHOP, "ItemDetail")
					local list = world.get(SHOP, "Scroll")
					expect(detail.Position).toEqual(list.Position)
					expect(detail.Size).toEqual(list.Size)
					expect(detail.AnchorPoint).toEqual(list.AnchorPoint)
					expectScrollable(detail)
					expect(structureOf(detail)).toBe(COMMON)
					expectTouchTargets(detail)
					noProblems(world)
				end
			end
		)

		t.test(
			"행동 버튼은 줄의 구매 버튼과 같은 글자이고 누르면 같은 구매 요청이 나간다",
			function()
				local world = shopWorld()
				openTankDetail(world)
				local rowButton = shopRow(world, ID):FindFirstChild("Button")
				local action = world.get(SHOP, "ItemDetail.Header.Action")
				expect(action.Visible).toBe(true)
				expect(action.Text).toBe(rowButton.Text)
				expect(action.Text).toBe(Strings.Shop.Buy)
				world.click(action)
				expect(#world.requestsTo(PURCHASE)).toBe(1)
				expect(world.requestsTo(PURCHASE)[1].args[1]).toBe(ID)
				-- 구매하면 줄 버튼이 '소환'으로 바뀌고, 열려 있는 상세의 행동 버튼도 따라 바뀐다
				world.fire(
					PROFILE_CHANGED,
					{ Seq = 2, Points = 97500, Unlocked = { [ID] = true }, MonsterUpgrades = {} }
				)
				expect(action.Text).toBe(shopRow(world, ID):FindFirstChild("Button").Text)
				expect(string.find(action.Text, "소환", 1, true) ~= nil).toBe(true)
				noProblems(world)
			end
		)

		t.test(
			"포인트가 모자라면 행동 버튼이 꺼져 있고 눌러도 요청이 없다(비활성 상품도 상세는 볼 수 있다)",
			function()
				local world = shopWorld({ points = 0 })
				openTankDetail(world)
				local action = world.get(SHOP, "ItemDetail.Header.Action")
				expect(world.get(SHOP, "ItemDetail").Visible).toBe(true)
				expect(action.AutoButtonColor).toBe(false)
				world.click(action)
				expect(#world.requestsTo(PURCHASE)).toBe(0)
			end
		)

		t.test(
			"← 목록·탭 전환·창 닫기는 상세를 닫고 목록을 되돌린다; 다시 열면 목록부터",
			function()
				local world = shopWorld()
				local detail = world.get(SHOP, "ItemDetail")
				local list = world.get(SHOP, "Scroll")
				openTankDetail(world)
				world.click(world.get(SHOP, "ItemDetail.Header.Back"))
				expect(detail.Visible).toBe(false)
				expect(list.Visible).toBe(true)
				-- 탭 전환
				world.click(shopRow(world, ID):FindFirstChild("Info"))
				expect(detail.Visible).toBe(true)
				world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Fighter"))
				expect(detail.Visible).toBe(false)
				expect(list.Visible).toBe(true)
				-- 창 닫기
				world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Tank"))
				world.click(shopRow(world, ID):FindFirstChild("Info"))
				expect(detail.Visible).toBe(true)
				world.click(world.get(SHOP, "CloseButton"))
				expect(detail.Visible).toBe(false)
				expect(list.Visible).toBe(true)
				noProblems(world)
			end
		)

		t.test("다른 항목을 고르면 내용이 바뀐다(선택 → 패널 갱신)", function()
			local world = shopWorld()
			openTankDetail(world)
			local detail = world.get(SHOP, "ItemDetail")
			local first = texts(detail)
			world.click(world.get(SHOP, "ItemDetail.Header.Back"))
			world.click(shopRow(world, "Eq_Tank_02"):FindFirstChild("Info"))
			expect(world.get(SHOP, "ItemDetail.Header.Title").Text).toBe(world.config.Strings.Items.Eq_Tank_02.Name)
			expect(table.concat(texts(detail), "|") ~= table.concat(first, "|")).toBe(true)
			expect(hasText(detail, data.Detail("Vehicle", "Eq_Tank_02").Lines[1].Value)).toBe(true)
		end)

		t.test(
			"항공기: 최소 비행 속도와 플레어 줄이 나오고 헬기에는 최소 비행 속도가 없다",
			function()
				local world = shopWorld()
				world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Fighter"))
				world.click(shopRow(world, "Eq_Fighter_09"):FindFirstChild("Info"))
				local detail = world.get(SHOP, "ItemDetail")
				expect(hasText(detail, DETAIL.Labels.MinFlightSpeed)).toBe(true) -- D-384: F-86 은 실제 속도 칸이 채워져 있어 "(환산)" 없는 라벨
				expect(hasText(detail, DETAIL.Labels.MinFlightSpeedEst)).toBe(false)
				expect(hasText(detail, DETAIL.Features.Flare.Label)).toBe(true)
				expect(hasText(detail, DETAIL.Features.CoordinateFire.Label)).toBe(true)
				world.click(world.get(SHOP, "ItemDetail.Header.Back"))
				world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Helicopter"))
				world.click(shopRow(world, "Eq_Helicopter_05"):FindFirstChild("Info"))
				expect(hasText(world.get(SHOP, "ItemDetail"), DETAIL.Labels.MinFlightSpeedEst)).toBe(false)
			end
		)

		t.test("보병 무기(소총)와 망원경도 상세가 나온다", function()
			local world = shopWorld()
			world.click(shopRow(world, "Eq_Rifle_01"):FindFirstChild("Info"))
			local detail = world.get(SHOP, "ItemDetail")
			expect(hasText(detail, DETAIL.Labels.WeaponRange)).toBe(true)
			expect(hasText(detail, DETAIL.Labels.WeaponAmmo)).toBe(true)
			expect(hasText(detail, DETAIL.Labels.WeaponSeat)).toBe(false)
			world.click(world.get(SHOP, "ItemDetail.Header.Back"))
			world.click(shopRow(world, "Mil_Binoculars_T1"):FindFirstChild("Info"))
			expect(hasText(world.get(SHOP, "ItemDetail"), DETAIL.Features.Zoom.Label)).toBe(true)
		end)
	end)

	t.describe("상점: 괴수와 민간 항목", function()
		t.test(
			"괴수 진영: 괴수 줄의 상세에 체력·지상/물/공중 속도·특수 능력이 나온다",
			function()
				local world = shopWorld({ faction = "Monster" })
				world.click(shopRow(world, "Bio_Air_T1"):FindFirstChild("Info"))
				local detail = world.get(SHOP, "ItemDetail")
				expect(hasText(detail, DETAIL.Labels.Health)).toBe(true)
				expect(hasText(detail, DETAIL.Labels.SpeedGroundEst)).toBe(true) -- 괴수는 실제 속도가 없어 전차 환산
				expect(hasText(detail, DETAIL.Labels.SpeedAirEst)).toBe(true)
				expect(hasText(detail, DETAIL.Labels.SpeedWaterEst)).toBe(false) -- 항공 서식은 물 속도가 없다
				expect(hasText(detail, DETAIL.Features.Ability.Label)).toBe(true)
				world.click(world.get(SHOP, "ItemDetail.Header.Back"))
				world.click(shopRow(world, "Bio_Land_T1"):FindFirstChild("Info"))
				local land = world.get(SHOP, "ItemDetail")
				expect(hasText(land, DETAIL.Labels.SpeedAirEst)).toBe(false)
				expect(hasText(land, DETAIL.Labels.SpeedWaterEst)).toBe(true)
				noProblems(world)
			end
		)

		t.test(
			"민간인: 민간 차량·개조 부품·무기의 상세(승객석·위장막·무기 거치)",
			function()
				local world = shopWorld({ faction = "Civilian" })
				local tabs = world.get(SHOP, "EquipmentTabs")
				world.click(tabs:FindFirstChild("CivilVehicle"))
				world.click(shopRow(world, "Civ_Vehicle_2"):FindFirstChild("Info"))
				local detail = world.get(SHOP, "ItemDetail")
				expect(hasText(detail, DETAIL.Features.Passengers.Label)).toBe(true)
				expect(hasText(detail, DETAIL.Sections.Weapons)).toBe(false) -- 비무장
				world.click(world.get(SHOP, "ItemDetail.Header.Back"))
				world.click(shopRow(world, "Mod_Camo"):FindFirstChild("Info"))
				expect(hasText(detail, DETAIL.Features.Camo.Label)).toBe(true)
				world.click(world.get(SHOP, "ItemDetail.Header.Back"))
				world.click(shopRow(world, "Mod_WeaponMount"):FindFirstChild("Info"))
				expect(hasText(detail, DETAIL.Features.WeaponMount.Label)).toBe(true)
				expect(hasText(detail, Strings.VehicleWeapon.Names.VWpn_MountRifle_T1)).toBe(true)
				noProblems(world)
			end
		)

		t.test(
			"상세 정보가 오류를 던져도 목록·구매는 그대로이고 '정보 없음' 페이지가 보인다",
			function()
				local calls = {}
				local world = shopWorld({ fake = fakeSource(calls, "일부러 낸 오류") })
				world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Tank"))
				world.click(shopRow(world, "Eq_Tank_04"):FindFirstChild("Info"))
				local detail = world.get(SHOP, "ItemDetail")
				expect(detail.Visible).toBe(true)
				expect(hasText(detail, DETAIL.Unavailable)).toBe(true)
				expect(world.logCount("Warn", "상세 정보를 만들지 못했다")).toBe(1)
				world.click(world.get(SHOP, "ItemDetail.Header.Back"))
				world.click(shopRow(world, "Eq_Tank_04"):FindFirstChild("Button"))
				expect(#world.requestsTo(PURCHASE)).toBe(1)
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test("행 목록 줄에는 '상세 ▸' 안내가 있고 업그레이드 줄에는 없다", function()
			local world = shopWorld({ faction = "Monster" })
			expect(shopRow(world, "Bio_Land_T1"):FindFirstChild("DetailHint", true).Text).toBe(DETAIL.RowHint)
			expect(
				world
					.gui(SHOP)
					:FindFirstChild("UpgradeRow_Bio_Land_T1_MaxHealth", true)
					:FindFirstChild("DetailHint", true)
			).toBeNil()
		end)
	end)

	----------------------------------------------------------------------
	-- 2) 차량 소환 창
	----------------------------------------------------------------------
	local SUMMON, SUMMON_OPEN = "VehicleSummon", "VehicleSummonOpen"
	local TANK, FIGHTER = Names.Item.Mil_Tank_T1, Names.Item.Mil_Fighter_T1

	local function summonWorld(calls, failWith)
		local world = ClientWorld.new({
			controllers = { "VehicleController" },
			carrier = true,
			overrides = function()
				return { ItemDetailSource = fakeSource(calls, failWith) }
			end,
		})
		local Signal = world.loadShared("Util/Signal")
		world.controllers.DataController = {
			getProfile = function()
				return { Unlocked = { [TANK] = true } } -- 전차만 해금(전투기 줄은 잠김)
			end,
			ProfileChanged = Signal.new(),
		}
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = "Military" })
		world.setSnapshot(world.vehicleSnapshot({ Pads = { Ground = "Ready", Air = "Ready" } }))
		world.click(world.get(SUMMON_OPEN, "OpenButton"))
		return world
	end

	t.describe("차량 소환 창: 줄을 누르면 상세 패널", function()
		t.test(
			"줄(해금)을 누르면 상세가 열리고 소환 버튼과 같은 행동 버튼이 있다",
			function()
				local calls = {}
				local world = summonWorld(calls)
				local detail = world.get(SUMMON, "ItemDetail")
				local list = world.get(SUMMON, "Scroll")
				expect(detail.Visible).toBe(false)
				world.click(world.get(SUMMON, "Row_" .. TANK))
				expect(detail.Visible).toBe(true)
				expect(list.Visible).toBe(false)
				expect(calls[#calls].Id).toBe(TANK)
				expect(world.get(SUMMON, "ItemDetail.Header.Title").Text).toBe(Strings.Items[TANK].Name)
				expect(hasText(detail, DETAIL.Labels.Health)).toBe(true)
				expect(structureOf(detail)).toBe(COMMON)
				expectScrollable(detail)
				expectTouchTargets(detail)
				expect(detail.Position).toEqual(list.Position)
				expect(detail.Size).toEqual(list.Size)
				local action = world.get(SUMMON, "ItemDetail.Header.Action")
				expect(action.Text).toBe(world.get(SUMMON, "Row_" .. TANK .. ".Summon").Text)
				expect(action.AutoButtonColor).toBe(true)
				world.click(action)
				expect(#world.requestsTo(Names.Remote.VehicleSummon)).toBe(1)
				expect(world.requestsTo(Names.Remote.VehicleSummon)[1].args[1]).toBe(TANK)
				noProblems(world)
			end
		)

		t.test("잠긴 줄(미해금)도 상세는 열리지만 행동 버튼은 꺼져 있다", function()
			local world = summonWorld({})
			world.click(world.get(SUMMON, "Row_" .. FIGHTER))
			local detail = world.get(SUMMON, "ItemDetail")
			expect(detail.Visible).toBe(true)
			expect(hasText(detail, DETAIL.Labels.MinFlightSpeedEst)).toBe(true)
			local action = world.get(SUMMON, "ItemDetail.Header.Action")
			expect(action.AutoButtonColor).toBe(false)
			world.click(action)
			expect(#world.requestsTo(Names.Remote.VehicleSummon)).toBe(0)
		end)

		t.test("← 목록·창 닫기로 상세가 닫히고 목록이 돌아온다", function()
			local world = summonWorld({})
			local detail = world.get(SUMMON, "ItemDetail")
			local list = world.get(SUMMON, "Scroll")
			world.click(world.get(SUMMON, "Row_" .. TANK))
			world.click(world.get(SUMMON, "ItemDetail.Header.Back"))
			expect(detail.Visible).toBe(false)
			expect(list.Visible).toBe(true)
			world.click(world.get(SUMMON, "Row_" .. TANK))
			world.click(world.get(SUMMON, "Close"))
			expect(detail.Visible).toBe(false)
			expect(list.Visible).toBe(true)
			expect(world.get(SUMMON, "Backdrop").Visible).toBe(false)
			noProblems(world)
		end)

		t.test("줄마다 '상세 ▸' 안내가 있다", function()
			local world = summonWorld({})
			expect(world.get(SUMMON, "Row_" .. TANK .. ".DetailHint").Text).toBe(DETAIL.RowHint)
		end)
	end)

	----------------------------------------------------------------------
	-- 3) 민간 차고(차량 줄·부품 줄 + 개조 탭)
	----------------------------------------------------------------------
	local GARAGE, GARAGE_OPEN = "FarmGarage", "FarmGarageOpen"
	local CAR = Names.Item.Civ_Vehicle_1
	local MOD_HEALTH = Names.Item.Mod_Health

	local function garageWorld(calls)
		local world = ClientWorld.new({
			controllers = { "FarmController" },
			mod = true,
			overrides = function()
				return { ItemDetailSource = fakeSource(calls) }
			end,
		})
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = "Civilian" })
		world.click(world.get(GARAGE_OPEN, "OpenButton"))
		return world
	end

	t.describe("차고 창: 차량 줄·개조 줄을 누르면 상세 패널", function()
		t.test(
			"차고 탭: 차량 줄을 누르면 상세가 열리고 꺼내기 버튼과 같은 행동 버튼이 있다",
			function()
				local calls = {}
				local world = garageWorld(calls)
				local detail = world.get(GARAGE, "ItemDetail")
				local list = world.get(GARAGE, "Scroll")
				world.click(world.get(GARAGE, "Row_" .. CAR))
				expect(detail.Visible).toBe(true)
				expect(list.Visible).toBe(false)
				expect(calls[#calls].Id).toBe(CAR)
				expect(world.get(GARAGE, "ItemDetail.Header.Title").Text).toBe(Strings.Items[CAR].Name)
				expect(hasText(detail, DETAIL.Features.Passengers.Label)).toBe(true)
				expect(structureOf(detail)).toBe(COMMON)
				expectScrollable(detail)
				expectTouchTargets(detail)
				expect(detail.Size).toEqual(list.Size)
				expect(world.get(GARAGE, "ItemDetail.Header.Action").Text).toBe(
					world.get(GARAGE, "Row_" .. CAR .. ".Summon").Text
				)
				world.click(world.get(GARAGE, "ItemDetail.Header.Back"))
				expect(detail.Visible).toBe(false)
				expect(list.Visible).toBe(true)
				noProblems(world)
			end
		)

		t.test("차고 탭의 부품 줄도 상세가 열린다(행동 버튼은 없다)", function()
			local calls = {}
			local world = garageWorld(calls)
			local row = world.gui(GARAGE):FindFirstChild("Mod_" .. MOD_HEALTH, true)
			if row ~= nil then
				world.click(row)
				expect(calls[#calls].Id).toBe(MOD_HEALTH)
				expect(world.get(GARAGE, "ItemDetail").Visible).toBe(true)
				expect(world.get(GARAGE, "ItemDetail.Header.Action").Visible).toBe(false)
				expect(hasText(world.get(GARAGE, "ItemDetail"), DETAIL.Labels.EffectHealth)).toBe(true)
			end
		end)

		t.test("개조 탭: 개조 줄을 누르면 개조 상세가 열리고 탭을 바꾸면 닫힌다", function()
			local calls = {}
			local world = garageWorld(calls)
			world.click(world.get(GARAGE, "TabMods"))
			local detail = world.get(GARAGE, "ModsItemDetail")
			local list = world.get(GARAGE, "ModsScroll")
			expect(detail.Visible).toBe(false)
			world.click(world.get(GARAGE, "ModRow_" .. MOD_HEALTH))
			expect(detail.Visible).toBe(true)
			expect(list.Visible).toBe(false)
			expect(calls[#calls].Id).toBe(MOD_HEALTH)
			expect(calls[#calls].Kind).toBe("Mod")
			expect(world.get(GARAGE, "ModsItemDetail.Header.Title").Text).toBe(Strings.Items[MOD_HEALTH].Name)
			expect(hasText(detail, DETAIL.Labels.EffectHealth)).toBe(true)
			expect(structureOf(detail)).toBe(COMMON)
			expectScrollable(detail)
			expectTouchTargets(detail)
			expect(detail.Size).toEqual(list.Size)
			expect(world.get(GARAGE, "ModsItemDetail.Header.Action").Text).toBe(
				world.get(GARAGE, "ModRow_" .. MOD_HEALTH .. ".Install").Text
			)
			-- 차고 탭으로 돌아가면 개조 상세는 닫히고 차고 목록이 보인다
			world.click(world.get(GARAGE, "TabGarage"))
			expect(detail.Visible).toBe(false)
			expect(world.get(GARAGE, "Scroll").Visible).toBe(true)
			expect(world.get(GARAGE, "ItemDetail").Visible).toBe(false)
			noProblems(world)
		end)

		t.test("창을 닫으면 두 상세가 모두 닫힌다", function()
			local world = garageWorld({})
			world.click(world.get(GARAGE, "Row_" .. CAR))
			world.click(world.get(GARAGE, "Close"))
			expect(world.get(GARAGE, "ItemDetail").Visible).toBe(false)
			expect(world.get(GARAGE, "ModsItemDetail").Visible).toBe(false)
		end)
	end)

	----------------------------------------------------------------------
	-- 4) 괴수 선택 창
	----------------------------------------------------------------------
	local MONSTER = "MonsterSelect"
	local BIO_LAND, BIO_SEA, NONBIO_LAND = Names.Item.Bio_Land_T1, Names.Item.Bio_Sea_T1, Names.Item.NonBio_Land_T1

	local function monsterWorld(calls, failWith)
		local world = ClientWorld.new({
			controllers = { "DataController", "MonsterSelectController" },
			monster = true,
			overrides = function(w)
				return { UnlockCatalog = catalogOverride(w, false), ItemDetailSource = fakeSource(calls, failWith) }
			end,
		})
		world.server[GET_PROFILE] = function()
			return { Seq = 1, Points = 0, Unlocked = {}, MonsterUpgrades = {} }
		end
		world.server[Names.Remote.MonsterGetState] = function()
			return {
				Seq = 1,
				Selected = BIO_LAND,
				PickEndsAt = world.serverTime() + 15,
				ServerTime = world.serverTime(),
			}
		end
		world.server[Names.Remote.MonsterSelect] = function()
			return true, "Ok"
		end
		world.boot()
		world.setAttr(Names.Attr.Faction, "Monster")
		return world
	end

	local function monsterCard(world, id)
		return world.get(MONSTER, "Card_" .. id)
	end

	t.describe("괴수 선택 창: 카드를 누르면 상세 패널(선택·확인 흐름은 그대로)", function()
		t.test(
			"해금된 카드: 선택(강조)과 상세가 같이 되고, 확인 버튼은 아래 줄에 그대로 있다",
			function()
				local calls = {}
				local world = monsterWorld(calls)
				local detail = world.get(MONSTER, "ItemDetail")
				local list = world.get(MONSTER, "Scroll")
				expect(detail.Visible).toBe(false)
				world.click(monsterCard(world, BIO_SEA))
				expect(detail.Visible).toBe(true)
				expect(list.Visible).toBe(false)
				expect(calls[#calls].Id).toBe(BIO_SEA)
				expect(calls[#calls].Kind).toBe("Monster")
				expect(world.get(MONSTER, "ItemDetail.Header.Title").Text).toBe(Strings.Items[BIO_SEA].Name)
				expect(hasText(detail, DETAIL.Labels.HealthWater)).toBe(true) -- 바다형: 물·육지 체력
				expect(hasText(detail, DETAIL.Labels.SpeedWaterEst)).toBe(true)
				expect(structureOf(detail)).toBe(COMMON)
				expectScrollable(detail)
				expectTouchTargets(detail)
				expect(detail.Size).toEqual(list.Size)
				expect(world.get(MONSTER, "ItemDetail.Header.Action").Visible).toBe(false) -- 확인은 아래 줄의 버튼
				-- 선택은 그대로 동작: 확인을 누르면 그 괴수를 보낸다
				expect(world.get(MONSTER, "Confirm").Visible).toBe(true)
				world.click(world.get(MONSTER, "Confirm"))
				expect(world.requestsTo(Names.Remote.MonsterSelect)[1].args[1]).toBe(BIO_SEA)
				noProblems(world)
			end
		)

		t.test("잠긴 카드: 상세는 열리지만 선택(강조)은 되지 않는다", function()
			local calls = {}
			local world = monsterWorld(calls)
			world.click(monsterCard(world, NONBIO_LAND))
			expect(world.get(MONSTER, "ItemDetail").Visible).toBe(true)
			expect(calls[#calls].Id).toBe(NONBIO_LAND)
			expect(monsterCard(world, NONBIO_LAND):FindFirstChild("Status").Text).toBe(Strings.Monster.LockedHint)
			expect(#world.requestsTo(Names.Remote.MonsterSelect)).toBe(0)
		end)

		t.test("← 목록으로 카드 목록이 돌아온다", function()
			local world = monsterWorld({})
			world.click(monsterCard(world, BIO_SEA))
			world.click(world.get(MONSTER, "ItemDetail.Header.Back"))
			expect(world.get(MONSTER, "ItemDetail").Visible).toBe(false)
			expect(world.get(MONSTER, "Scroll").Visible).toBe(true)
			-- 다른 카드를 고르면 내용이 바뀐다
			world.click(monsterCard(world, BIO_LAND))
			expect(world.get(MONSTER, "ItemDetail.Header.Title").Text).toBe(Strings.Items[BIO_LAND].Name)
		end)

		t.test(
			"상세 정보가 오류를 던져도 카드 선택은 그대로 된다(선택 먼저, 상세는 나중)",
			function()
				local world = monsterWorld({}, "일부러 낸 오류")
				world.click(monsterCard(world, BIO_SEA))
				expect(monsterCard(world, BIO_SEA):FindFirstChild("Status").Text).toBe(Strings.Monster.PendingMarker)
				expect(hasText(world.get(MONSTER, "ItemDetail"), DETAIL.Unavailable)).toBe(true)
				world.click(world.get(MONSTER, "Confirm"))
				expect(world.requestsTo(Names.Remote.MonsterSelect)[1].args[1]).toBe(BIO_SEA)
				expect(world.errors[1]).toBeNil()
			end
		)

		t.test("카드마다 '상세 ▸' 안내가 있다", function()
			local world = monsterWorld({})
			expect(monsterCard(world, BIO_LAND):FindFirstChild("DetailHint").Text).toBe(DETAIL.RowHint)
		end)
	end)

	----------------------------------------------------------------------
	-- 5) 모든 화면이 같은 패널
	----------------------------------------------------------------------
	-- 게시된 게임의 기본 SignalBehavior 는 Deferred 다(Studio 에 연 로컬 파일은 Immediate 라서 몰랐다): 속성 변경 신호의 핸들러가 값을 바꾼 줄이 아니라 나중에 돈다.
	-- 예전에는 상세를 열 때 목록 칸의 Visible 신호가 깃발을 내린 뒤에 도착해 상세를 곧바로 닫고 목록 칸을 숨긴 채 남겼다(상점 상세가 안 열리고 빈 창만 보임).
	t.describe(
		"속성 변경 신호가 뒤늦게(Deferred) 와도 상세는 열린 채로 있고 목록은 되돌아온다",
		function()
			for _, case in
				{
					{ Name = "군(전차)", Faction = "Military", Tab = "Tank", Id = "Eq_Tank_04" },
					{ Name = "민간(차량)", Faction = "Civilian", Tab = "CivilVehicle", Id = nil },
				}
			do
				t.test(
					case.Name
						.. ": 정보 칸을 누르면 상세가 보이고 목록 칸은 숨는다 → ← 목록 → 다시 누르면 또 열린다",
					function()
						local world = shopWorld({ faction = case.Faction, deferPropertySignals = true })
						local list = world.get(SHOP, "Scroll")
						local detail = world.get(SHOP, "ItemDetail")
						local tabs = world.get(SHOP, "EquipmentTabs")
						local tab = tabs:FindFirstChild(case.Tab)
						if tab ~= nil then
							world.click(tab)
						end
						local row = nil
						if case.Id ~= nil then
							row = shopRow(world, case.Id)
						else
							for _, child in list:GetChildren() do
								if string.sub(child.Name, 1, 4) == "Row_" then
									row = child
									break
								end
							end
						end
						expect(row ~= nil).toBe(true)
						for _ = 1, 2 do
							world.click(row:FindFirstChild("Info"))
							world.flush() -- 뒤늦게 온 속성 변경 신호를 모두 돌린다
							expect(detail.Visible).toBe(true)
							expect(list.Visible).toBe(false)
							expect(world.get(SHOP, "Backdrop").Visible).toBe(true) -- 상점은 그대로 열려 있다
							world.click(world.get(SHOP, "ItemDetail.Header.Back"))
							world.flush()
							expect(detail.Visible).toBe(false)
							expect(list.Visible).toBe(true)
						end
						noProblems(world)
					end
				)
			end

			t.test(
				"호스트가 목록 칸을 다시 보이게 하면(탭 전환 등) 뒤늦은 신호로도 상세가 닫힌다",
				function()
					local world = shopWorld({ deferPropertySignals = true })
					local list = world.get(SHOP, "Scroll")
					local detail = world.get(SHOP, "ItemDetail")
					world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Tank"))
					world.click(shopRow(world, "Eq_Tank_04"):FindFirstChild("Info"))
					expect(detail.Visible).toBe(true)
					list.Visible = true -- 호스트가 직접 바꿨다
					world.flush()
					expect(detail.Visible).toBe(false)
					expect(list.Visible).toBe(true)
				end
			)
		end
	)

	t.describe("모든 화면이 같은 상세 패널 컴포넌트를 쓴다", function()
		t.test(
			"상점·소환·차고(차고 탭·개조 탭)·괴수 선택의 패널은 같은 구조(Header: Back·Title·Action + 스크롤)다",
			function()
				local shop = shopWorld()
				shop.click(shop.get(SHOP, "EquipmentTabs"):FindFirstChild("Tank"))
				shop.click(shopRow(shop, "Eq_Tank_04"):FindFirstChild("Info"))
				local summon = summonWorld({})
				summon.click(summon.get(SUMMON, "Row_" .. TANK))
				local garage = garageWorld({})
				garage.click(garage.get(GARAGE, "Row_" .. CAR))
				local mods = garageWorld({})
				mods.click(mods.get(GARAGE, "TabMods"))
				mods.click(mods.get(GARAGE, "ModRow_" .. MOD_HEALTH))
				local monster = monsterWorld({})
				monster.click(monsterCard(monster, BIO_LAND))
				local frames = {
					shop.get(SHOP, "ItemDetail"),
					summon.get(SUMMON, "ItemDetail"),
					garage.get(GARAGE, "ItemDetail"),
					mods.get(GARAGE, "ModsItemDetail"),
					monster.get(MONSTER, "ItemDetail"),
				}
				for _, frame in frames do
					expect(frame.Visible).toBe(true)
					expect(structureOf(frame)).toBe(COMMON)
					expectScrollable(frame)
				end
			end
		)

		t.test(
			"긴 무장 목록(전투기: 무장 2개)도 같은 스크롤 영역 안에 줄이 전부 들어 있다",
			function()
				local world = shopWorld()
				world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Fighter"))
				world.click(shopRow(world, "Eq_Fighter_09"):FindFirstChild("Info"))
				local scroll = world.get(SHOP, "ItemDetail.DetailScroll")
				local count = 0
				for _, node in scroll:GetDescendants() do
					if node.Name == "Line" then
						count += 1
					end
				end
				local expected = #data.Detail("Vehicle", "Eq_Fighter_09").Lines
				expect(count).toBe(expected)
				expect(expected).toBeGreaterThan(10)
			end
		)

		t.test(
			"목록 칸의 크기가 바뀌면(화면 크기 변경) 상세 패널도 같은 칸을 따라간다",
			function()
				local world = shopWorld({ screen = { 1280, 720 } })
				world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Tank"))
				world.click(shopRow(world, "Eq_Tank_04"):FindFirstChild("Info"))
				local list = world.get(SHOP, "Scroll")
				local detail = world.get(SHOP, "ItemDetail")
				list.Size = world.get(SHOP, "Panel").Size
				expect(detail.Size).toEqual(list.Size)
				list.Position = world.get(SHOP, "Panel").Position
				expect(detail.Position).toEqual(list.Position)
			end
		)

		t.test(
			"상세 패널이 열려 있는 동안 호스트가 목록 칸을 다시 보이면(탭 전환 등) 패널은 닫힌다",
			function()
				local world = shopWorld()
				world.click(world.get(SHOP, "EquipmentTabs"):FindFirstChild("Tank"))
				world.click(shopRow(world, "Eq_Tank_04"):FindFirstChild("Info"))
				local list = world.get(SHOP, "Scroll")
				local detail = world.get(SHOP, "ItemDetail")
				expect(detail.Visible).toBe(true)
				list.Visible = true
				expect(detail.Visible).toBe(false)
			end
		)
	end)
end
