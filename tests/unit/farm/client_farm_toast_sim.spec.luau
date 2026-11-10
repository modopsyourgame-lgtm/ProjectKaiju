--!nonstrict
-- 10a단계 파밍 토스트(Controllers/FarmController + Ui/FarmToastView) 시뮬레이션 스펙. 계약: docs/stages/stage-10a.md §3.8·§6·§9, 결정 D-254·D-255.
-- 사양: "맵의 집에서 파밍한 것은 …(획득)" · "PC·모바일 모두 지원". 진짜 컨트롤러·View·순수 규칙(FarmUiState)을 ClientWorld(opts.farm)의 가짜 Roblox 세계에서 실행한다(시간은 world.stepClient 의 가짜 시계, 서버 이벤트는 world.fireFarmResult).
-- 확인하는 것: 종류별 문구(무기·차량·부품·이미 비어 있음·거절·모르는 코드)·잘못된 페이로드 무시·최신이 위·MaxVisible 상한·페이드·만료·Heartbeat 연결은 토스트 있는 동안만·Init 은 구독하지 않고 Start 가 구독·
--   ResetOnSpawn=false·배율(모바일)·PlayerGui 가 늦게 생겨도 됨·정리·토스트는 서버로 아무것도 보내지 않는다.
-- 확인하지 못하는 것: 실제 렌더링(색·글자 모양)·실제 터치 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Farm = t.load("shared/Config/Farm")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Strings = t.load("shared/Config/Strings")

	local GUI = "FarmToast"
	local CLIENT = Farm.Client
	local TOAST = Ui.FarmToast
	local TOAST_STRINGS = Strings.Farm.Toast
	local WEAPON, VEHICLE, MOD = "Wpn_Pistol_T1", "Civ_Vehicle_1", "Mod_Health"

	local function newWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "FarmController" },
			farm = true,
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

	local function result(world, o)
		world.fireFarmResult(world.farmResultPayload(o))
	end

	-- 보이는 줄(위에서 아래 순서)
	local function rows(world)
		local out = {}
		local hud = world.gui(GUI):FindFirstChild("Hud")
		for _, frame in hud:GetChildren() do
			if frame.Visible ~= false then
				table.insert(out, { Frame = frame, Label = frame:FindFirstChild("Text") })
			end
		end
		table.sort(out, function(a, b)
			return a.Frame.Position.YOffset < b.Frame.Position.YOffset
		end)
		return out
	end

	local function texts(world)
		local out = {}
		for _, row in rows(world) do
			table.insert(out, row.Label.Text)
		end
		return out
	end

	local function gotText(kind, itemId)
		return string.format(TOAST_STRINGS[kind], Strings.Items[itemId].Name)
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.describe("Farm.Result 수신 → 문구", function()
		t.test("획득: 무기·차량·부품은 '<종류> 획득: <상품 이름>'", function()
			local world = newWorld()
			for _, case in { { "Weapon", WEAPON }, { "Vehicle", VEHICLE }, { "Mod", MOD } } do
				world.stepClient(CLIENT.ToastSeconds + 1)
				result(world, { Kind = case[1], ItemId = case[2] })
				expect(texts(world)).toEqual({ gotText(case[1], case[2]) })
			end
			noProblems(world)
		end)

		t.test(
			"이미 뒤진 집(Empty)과 거절 코드는 Strings.Farm.Toast 의 문구, 모르는 코드는 Unknown",
			function()
				local world = newWorld()
				result(world, { Kind = "Empty", Code = "Empty" })
				expect(texts(world)).toEqual({ TOAST_STRINGS.Empty })
				world.stepClient(CLIENT.ToastSeconds + 1)
				for _, code in { "WrongFaction", "TooFar", "Cooldown", "Damaged", "NoLoot", "Failed" } do
					result(world, { Kind = "Rejected", Code = code })
					expect(texts(world)[1]).toBe(TOAST_STRINGS.Rejected[code])
				end
				result(world, { Kind = "Rejected", Code = "BrandNewCode" })
				expect(texts(world)[1]).toBe(TOAST_STRINGS.Rejected.Unknown)
				noProblems(world)
			end
		)

		t.test(
			"종류별 배경색: 획득·이미 비어 있음·거절이 서로 다르다(Config.Ui.FarmToast)",
			function()
				local world = newWorld()
				local function colorAfter(o)
					world.stepClient(CLIENT.ToastSeconds + 1)
					result(world, o)
					local color = rows(world)[1].Frame.BackgroundColor3
					return { color.R, color.G, color.B }
				end
				local function expected(rgb) -- 가짜 Color3.fromRGB 는 받은 값을 그대로 R·G·B 로 둔다
					return { rgb[1], rgb[2], rgb[3] }
				end
				expect(colorAfter({ Kind = "Weapon", ItemId = WEAPON })).toEqual(expected(TOAST.GotColor))
				expect(colorAfter({ Kind = "Empty" })).toEqual(expected(TOAST.EmptyColor))
				expect(colorAfter({ Kind = "Rejected", Code = "TooFar" })).toEqual(expected(TOAST.RejectedColor))
			end
		)

		t.test("형식이 틀린 페이로드는 무시하고 오류·경고도 없다", function()
			local world = newWorld()
			local tooLong = string.rep("x", CLIENT.MaxIdLength + 1)
			for _, bad in
				{
					"garbage",
					42,
					{},
					{ Kind = "Nope", ItemId = WEAPON },
					{ Kind = "Weapon" }, -- ItemId 없음
					{ Kind = "Weapon", ItemId = 5 },
					{ Kind = "Vehicle", ItemId = tooLong },
					{ Kind = "Rejected" }, -- Code 없음
					{ Kind = "Rejected", Code = tooLong },
					{ Kind = "Mod", ItemId = MOD, Code = 7 },
				}
			do
				world.fireFarmResult(bad)
				expect(#rows(world)).toBe(0)
			end
			expect(world.controllers.FarmController.getState().ToastCount).toBe(0)
			noProblems(world)
		end)
	end)

	t.describe("줄 수·시간", function()
		t.test("최신이 맨 위이고 MaxVisible 개를 넘으면 가장 오래된 것부터 사라진다", function()
			local world = newWorld()
			local ids = { "Mod_Health", "Mod_Speed", "Mod_Camo", "Mod_Reflector", "Mod_WeaponMount" }
			for index = 1, CLIENT.MaxVisible + 2 do
				result(world, { Kind = "Mod", ItemId = ids[index] })
				world.stepClient(0.05)
			end
			local shown = texts(world)
			expect(#shown).toBe(CLIENT.MaxVisible)
			expect(shown[1]).toBe(gotText("Mod", ids[CLIENT.MaxVisible + 2])) -- 최신이 위
			expect(shown[#shown]).toBe(gotText("Mod", ids[3]))
			expect(world.controllers.FarmController.getState().ToastCount).toBe(CLIENT.MaxVisible)
		end)

		t.test("ToastSeconds 가 지나면 사라지고 끝부분(FadeSeconds)에는 점점 투명해진다", function()
			local world = newWorld()
			result(world, { Kind = "Weapon", ItemId = WEAPON })
			local opaque = rows(world)[1].Frame.BackgroundTransparency
			expect(opaque).toBeNear(TOAST.BackgroundTransparency, 1e-9)
			world.stepClient(CLIENT.ToastSeconds - TOAST.FadeSeconds / 2)
			local fading = rows(world)[1].Frame.BackgroundTransparency
			expect(fading > opaque).toBe(true)
			world.stepClient(TOAST.FadeSeconds)
			expect(#rows(world)).toBe(0)
			expect(world.controllers.FarmController.getState().ToastCount).toBe(0)
		end)

		t.test("Heartbeat 연결은 토스트가 있는 동안만 하나이고 사라지면 끊는다", function()
			local world = newWorld()
			expect(world.heartbeatCount()).toBe(0)
			result(world, { Kind = "Weapon", ItemId = WEAPON })
			result(world, { Kind = "Vehicle", ItemId = VEHICLE })
			expect(world.heartbeatCount()).toBe(1)
			expect(world.controllers.FarmController.getState().Ticking).toBe(true)
			world.stepClient(CLIENT.ToastSeconds + 1)
			expect(world.heartbeatCount()).toBe(0)
			expect(world.controllers.FarmController.getState().Ticking).toBe(false)
		end)

		t.test(
			"토스트 Key 는 단조 증가 번호이고 토스트는 서버로 아무것도 보내지 않는다",
			function()
				local world = newWorld()
				for _ = 1, 3 do
					result(world, { Kind = "Empty" })
				end
				expect(world.controllers.FarmController.getState().ToastKeys).toEqual({ "1", "2", "3" })
				expect(#world.requests).toBe(0)
			end
		)
	end)

	t.describe("화면 구성·수명주기", function()
		t.test(
			"Init 은 구독하지 않고(대기 금지) Start 가 Farm.Result·Farm.State 를 구독한다",
			function()
				local world = ClientWorld.new({ controllers = { "FarmController" }, farm = true })
				world.player.UserId = 7
				world.init()
				expect(next(world.clientEvents)).toBeNil()
				expect(#world.requests).toBe(0)
				world.start()
				expect(world.clientEvents[Names.Remote.FarmResult]).never.toBeNil()
				expect(world.clientEvents[Names.Remote.FarmState]).never.toBeNil()
			end
		)

		t.test(
			"ScreenGui: ResetOnSpawn=false·표시 순서는 Config·캐릭터가 다시 태어나도 같은 화면이 남는다",
			function()
				local world = newWorld()
				local gui = world.gui(GUI)
				expect(gui.ResetOnSpawn).toBe(false)
				expect(gui.DisplayOrder).toBe(TOAST.DisplayOrder)
				world.addLocalHuman({ faction = "Civilian" })
				expect(world.gui(GUI) == gui).toBe(true)
				expect(world.isDestroyed(gui)).toBe(false)
			end
		)

		t.test("UIScale = Config.Platform: PC 배율·모바일(터치만) 배율", function()
			expect(newWorld().gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Pc.UiScale)
			local mobile = newWorld({ touchOnly = true, screen = { 844, 390 } })
			expect(mobile.gui(GUI):FindFirstChild("UIScale").Scale).toBe(Platform.Mobile.UiScale)
			result(mobile, { Kind = "Weapon", ItemId = WEAPON })
			expect(rows(mobile)[1].Label.TextSize).toBe(TOAST.TextSize)
		end)

		t.test(
			"PlayerGui 가 늦게 생기면 Start 가 기다렸다가 만들고 그 사이 받은 이벤트도 구독이 되어 있다",
			function()
				local world = newWorld({ noPlayerGui = true, human = false })
				expect(world.playerGui:FindFirstChild(GUI)).toBeNil()
				world.playerGui.Parent = world.player
				world.step(0.5)
				expect(world.gui(GUI)).never.toBeNil()
				result(world, { Kind = "Weapon", ItemId = WEAPON })
				expect(#rows(world)).toBe(1)
			end
		)

		t.test("낡은 FarmToast 가 남아 있으면 정리하고 새로 붙인다(하나만)", function()
			local world = ClientWorld.new({ controllers = { "FarmController" }, farm = true })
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

		t.test(
			"플레이어가 사라지면(Destroying) 화면·Heartbeat 를 모두 정리하고 이후 이벤트는 무시한다",
			function()
				local world = newWorld()
				result(world, { Kind = "Weapon", ItemId = WEAPON })
				local gui = world.gui(GUI)
				world.player:Destroy()
				expect(world.isDestroyed(gui)).toBe(true)
				expect(world.heartbeatCount()).toBe(0)
				world.fireFarmResult(world.farmResultPayload({ Kind = "Weapon", ItemId = WEAPON }))
				world.stepClient(1)
				expect(world.errors[1]).toBeNil()
			end
		)
	end)
end
