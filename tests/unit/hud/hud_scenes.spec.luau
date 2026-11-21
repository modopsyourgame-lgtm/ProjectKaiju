--!nonstrict
-- 12-가 통합 HUD 배치 점검(장면 × 화면). 계약: docs/stages/stage-12-13.md §3.1·§3.2·§9, 결정 D-304~D-306.
-- 사양 문장:
--   "4개 화면(PC 1280x720 · 터치 360x640 · 667x375 · 844x390) × 9개 장면(민간인 걷기·건설 모드·차량, 군인 걷기·지상 차량·항공기·함선, 괴수 지상·비행)에서
--    모든 HUD 영역이 화면 안에 있고, 서로 겹치지 않고(허용 면적 0), 버튼은 짧은 변 × 배율 ≥ 44px 이다."
--   "같은 DisplayOrder 층의 HUD 는 겹치지 않는다(D-306)." "KNOWN_…OVERLAP 허용 표는 전부 없다." "설정 버튼은 Core 의 마지막 칸이다(D-306)."
--   (사망·전환 대기 장면 두 개는 카운트다운 알약이 보이는 상태라 9개에 더해 점검한다.)
-- 확인하지 못하는 것: 실제 렌더링·실제 기기의 안전 영역(TopInsetPx 는 추정)·Roblox 기본 UI 의 실제 크기 → PROGRESS.md 의 사용자 직접 확인 목록.
local fs = require("@lune/fs")

return function(t)
	local expect = t.expect
	local HudLayout = t.load("shared/Logic/HudLayout")
	local HudAudit = t.load("shared/Logic/HudAudit")
	local Hud = t.load("shared/Config/Hud")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local Quality = t.load("shared/Config/Quality")
	local Combat = t.load("shared/Config/Combat")
	local BaseConfig = t.load("shared/Config/Base")
	local BuildConfig = t.load("shared/Config/Build")
	local FarmConfig = t.load("shared/Config/Farm")
	local Factions = t.load("shared/Data/Factions")

	local mods = {}
	for _, name in
		{
			"MapLoadingState",
			"CombatUiState",
			"MonsterHudState",
			"MonsterSelectState",
			"FlightHudState",
			"VehicleUiState",
			"VehicleWeaponHudState",
			"AircraftHudState",
			"ShipHudState",
			"BuildUiState",
			"FarmUiState",
			"SpawnChoiceUiState",
			"BaseUiState",
			"RadioUiState",
		}
	do
		mods[name] = t.load("shared/Logic/" .. name)
	end
	local ctx = {
		ClanCoordination = t.load("shared/Config/ClanCoordination"),
		FirePreparation = t.load("shared/Config/FirePreparation"),
		GunReticle = t.load("shared/Config/GunReticle"),
		GroundWeaponSwitch = t.load("shared/Config/GroundWeaponSwitch"),
		Flare = t.load("shared/Config/Flare"),
		AircraftWarning = t.load("shared/Config/AircraftWarning"),
		AirLock = t.load("shared/Config/AirLock"),
		Mods = mods,
		Ui = Ui,
		Hud = Hud,
		Platform = Platform,
		Quality = Quality,
		FactionCount = #Factions.List,
		SlotCount = Combat.MaxSlots,
		ToastSlots = {
			Base = BaseConfig.Client.MaxVisible,
			Build = BuildConfig.Client.MaxVisible,
			Farm = FarmConfig.Client.MaxVisible,
		},
	}

	t.test("나침반은 Roblox 상단 영역을 피하면서 화면 상단 가운데에 고정된다", function()
		local compass, warning, coords = HudLayout.radarCompassRects(Ui.RadarCompass, 640, 236, 590, 58)
		t.expect(compass.y).toBe(0)
		t.expect(compass.x + compass.w / 2).toBe(320)
		t.expect(compass.x >= 236 and compass.x + compass.w <= 590).toBe(true)
		t.expect(coords.y).toBe(compass.h + Ui.RadarCompass.Gap)
		t.expect(warning.y).toBe(coords.y)
		local narrow = HudLayout.radarCompassRects(Ui.RadarCompass, 280, 152, 280, 58)
		t.expect(narrow.y).toBe(58)
	end)

	local function optionsFor(screen)
		return {
			Scale = HudLayout.scaleOf(ctx, screen),
			MinButtonPx = Hud.MinButtonPx,
			Tolerance = Hud.OverlapTolerance,
			ExemptKindPairs = Hud.ExemptKindPairs,
		}
	end

	local REQUIRED_SCENES = {
		"CivilianWalk",
		"CivilianBuildMode",
		"CivilianVehicle",
		"MilitaryWalk",
		"MilitaryGroundVehicle",
		"MilitaryAircraft",
		"MilitaryShip",
		"MonsterGround",
		"MonsterFlying",
	}
	local REQUIRED_SCREENS = { "Pc1280x720", "Touch360x640", "Touch667x375", "Touch640x300", "Touch844x390" }

	local function toastGroups(scene)
		local list = {}
		for _, group in scene.Groups do
			if string.find(group, "Toast", 1, true) then
				table.insert(list, group)
			end
		end
		return list
	end

	t.describe("설정 구조(Config.Hud)", function()
		t.test(
			"화면 5종·장면 9종(+사망·전환 대기 2종)이 모두 있고 허용 면적은 0, 버튼 최소 크기는 44px",
			function()
				local screenIds, sceneIds = {}, {}
				for _, screen in Hud.Screens do
					table.insert(screenIds, screen.Id)
				end
				for _, scene in Hud.Scenes do
					sceneIds[scene.Id] = true
				end
				expect(screenIds).toEqual(REQUIRED_SCREENS)
				for _, id in REQUIRED_SCENES do
					expect(sceneIds[id]).toBe(true)
				end
				expect(Hud.OverlapTolerance).toBe(0)
				expect(Hud.MinButtonPx).toBe(44)
			end
		)

		t.test(
			"장면의 모든 묶음 이름이 HudLayout.GROUPS 에 있다(새 HUD 를 만들면 두 곳을 함께 고친다)",
			function()
				for _, scene in Hud.Scenes do
					for _, group in scene.Groups do
						expect(HudLayout.GROUPS[group] ~= nil).toBe(true)
					end
				end
			end
		)

		t.test(
			"Reserved 이름은 모두 알려진 것이다(점프·이동 스틱·플레이어 목록·채팅·위쪽 모서리 두 곳)",
			function()
				local known =
					{ Jump = true, Thumbstick = true, PlayerList = true, Chat = true, TopLeft = true, TopRight = true }
				for _, name in Hud.ReservedTouch do
					expect(known[name]).toBe(true)
				end
				for _, name in Hud.ReservedPc do
					expect(known[name]).toBe(true)
				end
			end
		)
	end)

	t.describe("모든 장면 × 모든 화면: 화면 안·겹침 0·버튼 44px 이상", function()
		for _, scene in Hud.Scenes do
			for _, screen in Hud.Screens do
				t.test(scene.Id .. " / " .. screen.Id, function()
					local elements = HudLayout.collect(ctx, scene.Groups, screen)
					expect(#elements > 0).toBe(true)
					local violations =
						HudAudit.check(elements, HudLayout.virtualScreen(ctx, screen), optionsFor(screen))
					if #violations > 0 then
						error("HUD 배치 위반 " .. #violations .. "건\n" .. HudAudit.describe(violations), 0)
					end
				end)
			end
		end
	end)

	t.describe("같은 DisplayOrder 층의 HUD 는 겹치지 않는다(D-306)", function()
		-- 묶음 → ScreenGui 층(DisplayOrder). 열기 버튼·막대·무전은 전용 ScreenGui 의 OpenButtonDisplayOrder/ButtonDisplayOrder.
		local function layerOf(group)
			local table_ = {
				Core = Ui.PointsHud.DisplayOrder,
				MonsterSelectOpen = Ui.MonsterSelect.OpenButtonDisplayOrder,
				VehicleSummonOpen = Ui.VehicleSummon.OpenButtonDisplayOrder,
				SpawnChoiceOpen = Ui.SpawnChoice.OpenButtonDisplayOrder,
				FarmGarageOpen = Ui.FarmGarage.OpenButtonDisplayOrder,
				BuildOpen = Ui.BuildMenu.OpenButtonDisplayOrder,
				BuildModeBar = Ui.BuildMenu.OpenButtonDisplayOrder,
				Radio = Ui.Radio.ButtonDisplayOrder,
				Combat = Ui.Combat.DisplayOrder,
				MonsterHud = Ui.MonsterHud.DisplayOrder,
				FlightHud = Ui.FlightHud.DisplayOrder,
				VehicleHud = Ui.VehicleHud.DisplayOrder,
				VehicleWeaponHud = Ui.VehicleWeaponHud.DisplayOrder,
				AircraftHud = Ui.AircraftHud.DisplayOrder,
				ShipHud = Ui.ShipHud.DisplayOrder,
				BaseToast = Ui.BaseToast.DisplayOrder,
				BuildToast = Ui.BuildToast.DisplayOrder,
				FarmToast = Ui.FarmToast.DisplayOrder,
			}
			return table_[group]
		end

		t.test("층(DisplayOrder)이 같은 묶음의 요소끼리는 모든 장면·화면에서 겹침 0", function()
			for _, scene in Hud.Scenes do
				for _, screen in Hud.Screens do
					local byLayer = {}
					for _, element in HudLayout.collect(ctx, scene.Groups, screen) do
						local layer = layerOf(element.Group)
						if layer ~= nil then
							byLayer[layer] = byLayer[layer] or {}
							table.insert(byLayer[layer], element)
						end
					end
					for layer, list in byLayer do
						for first = 1, #list - 1 do
							for second = first + 1, #list do
								local a, b = list[first], list[second]
								local exempt = (a.Kind == "Marker" or a.Kind == "Bar")
									and (b.Kind == "Marker" or b.Kind == "Bar")
								if not exempt and HudAudit.overlapArea(a.Rect, b.Rect) > 0 then
									error(
										string.format(
											"%s / %s: 층 %s 의 %s 와 %s 가 겹친다",
											scene.Id,
											screen.Id,
											tostring(layer),
											a.Id,
											b.Id
										),
										0
									)
								end
							end
						end
					end
				end
			end
		end)
	end)

	t.describe("설정 버튼은 Core 의 마지막 칸이다(D-306)", function()
		t.test(
			"Core 가 있는 장면마다 Core.SettingsButton 이 있고 크기는 Config.Ui.Settings, 포인트·상점·클랜 버튼 아래에 놓인다",
			function()
				for _, screen in Hud.Screens do
					local elements = HudLayout.collect(ctx, { "Core" }, screen)
					local byId = {}
					for _, element in elements do
						byId[element.Id] = element
					end
					local settings = byId["Core.SettingsButton"]
					expect(settings ~= nil).toBe(true)
					expect(settings.Kind).toBe("Button")
					expect(settings.Rect.w).toBe(Ui.Settings.OpenButtonSize[1])
					expect(settings.Rect.h).toBe(Ui.Settings.OpenButtonSize[2])
					for _, id in { "Core.Points", "Core.ShopButton", "Core.ClanButton" } do
						expect(settings.Rect.y >= byId[id].Rect.y + byId[id].Rect.h).toBe(true)
					end
				end
			end
		)
	end)

	t.describe("토스트: 모든 화면에서 첫 줄이 보인다", function()
		t.test(
			"토스트 종류 하나가 단독으로 올 때 장면마다 줄이 1줄 이상, 최대 MaxVisible 줄(경보가 우선이라 둘이 겹치면 뒤의 것은 줄이 없을 수 있다)",
			function()
				for _, scene in Hud.Scenes do
					for _, group in toastGroups(scene) do
						local groups = {}
						for _, name in scene.Groups do
							if name == group or not string.find(name, "Toast", 1, true) then
								table.insert(groups, name)
							end
						end
						for _, screen in Hud.Screens do
							local rows = 0
							for _, element in HudLayout.collect(ctx, groups, screen) do
								if element.Group == group then
									rows += 1
								end
							end
							if rows < 1 then
								error(scene.Id .. " / " .. screen.Id .. ": " .. group .. " 줄이 없다", 0)
							end
							expect(rows <= ctx.ToastSlots.Base).toBe(true)
						end
					end
				end
			end
		)
	end)

	t.describe("겹침 허용 표 삭제: 소스·스펙 어디에도 없다", function()
		local function listFiles(dir, out)
			for _, entry in fs.readDir(dir) do
				local path = dir .. "/" .. entry
				if fs.isDir(path) then
					listFiles(path, out)
				elseif string.sub(entry, -5) == ".luau" then
					table.insert(out, path)
				end
			end
			return out
		end

		t.test("KNOWN_…OVERLAP 이름이 src·tests 전체에 한 줄도 없다", function()
			local needle = "KNOWN_[%u_]*" .. "OVERLAP"
			local found = {}
			for _, root in { "src", "tests" } do
				for _, path in listFiles(root, {}) do
					local lineNumber = 0
					for line in string.gmatch(fs.readFile(path) .. "\n", "([^\n]*)\n") do
						lineNumber += 1
						if string.find(line, needle) ~= nil then
							table.insert(found, path .. ":" .. lineNumber)
						end
					end
				end
			end
			if #found > 0 then
				error("겹침 허용 표가 남아 있다: " .. table.concat(found, ", "), 0)
			end
		end)
	end)
end
