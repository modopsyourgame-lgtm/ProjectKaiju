--!nonstrict
-- 12-가 HUD 수집기(Logic/HudLayout) ↔ 실제 View 일치 시뮬레이션. 계약: docs/stages/stage-12-13.md §3.2("일관성")·§9.
-- 사양 문장: "collect 가 View 와 어긋나면 검사가 틀린 자리를 본다" → 진짜 View·컨트롤러(ClientWorld 의 가짜 GUI)가 놓은 대표 요소의 실제 자리가 HudLayout 이 돌려주는 자리와 같다.
--   대표: 전투 HUD(터치 발사·재장전·교체 버튼, 탄약 패널, 슬롯 바) · 6a 운전 HUD(하차 버튼·상태 알약) · 무전 버튼(터치 고정 자리·PC 빈자리 탐색) ·
--   진영 변경·포인트·상점·클랜·설정 버튼(왼쪽 아래 열). 4 화면(PC 1280x720 · 터치 360x640 · 667x375 · 844x390) 모두.
-- 확인하지 못하는 것: 실제 렌더링·실제 기기의 안전 영역·품질 설정 버튼(quality-client 가 같은 규칙 SettingsButton 으로 스펙을 둔다) → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local HudCtx = require("../hud/hudctx")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Hud = t.load("shared/Config/Hud")
	local Ui = t.load("shared/Config/Ui")
	local Platform = t.load("shared/Config/Platform")
	local MapLoadingState = t.load("shared/Logic/MapLoadingState")
	local Factions = t.load("shared/Data/Factions")

	local ctx, HudLayout = HudCtx.new(t)

	local function scaleOf(screen)
		return if screen.Touch then Platform.Mobile.UiScale else Platform.Pc.UiScale
	end

	local function rectOf(instance, safeHeight)
		local position, size = instance.Position, instance.Size
		return {
			x = position.XOffset,
			y = position.YOffset + position.YScale * (safeHeight or 0),
			w = size.XOffset,
			h = size.YOffset,
		}
	end

	local function expectRect(actual, expected, label)
		for _, key in { "x", "y", "w", "h" } do
			if math.abs(actual[key] - expected[key]) > 1e-6 then
				error(
					string.format(
						"%s: %s 가 다르다 — View %.3f / HudLayout %.3f (%s)",
						label,
						key,
						actual[key],
						expected[key],
						string.format(
							"View {%.1f,%.1f,%.1f,%.1f} 수집기 {%.1f,%.1f,%.1f,%.1f}",
							actual.x,
							actual.y,
							actual.w,
							actual.h,
							expected.x,
							expected.y,
							expected.w,
							expected.h
						)
					),
					0
				)
			end
		end
	end

	-- 같은 크기의 실제 화면(원본 px)과 그 가상 화면(배율로 나눈 것)
	local function virtualOf(screen)
		return { w = screen.W / scaleOf(screen), h = screen.H / scaleOf(screen) }
	end

	t.describe("전투 HUD: 실제 View 의 요소 = HudLayout.combatRects", function()
		for _, screen in Hud.Screens do
			t.test(screen.Id, function()
				local world = ClientWorld.new({
					controllers = { "CombatController" },
					screen = { screen.W, screen.H },
					touchOnly = screen.Touch,
				})
				world.player.UserId = 1
				world.addLocalCharacter({ position = Vector3.new(0, 5, 0) })
				world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
				world.server[Names.Remote.CombatGetState] = function()
					return nil
				end
				world.boot()
				world.setAlive(true)
				local virtual = virtualOf(screen)
				local layout, buttons = HudLayout.combatRects(ctx, virtual, screen.Touch, scaleOf(screen), 0)
				expectRect(rectOf(world.get("Combat", "Ammo")), layout.Ammo, "탄약 패널")
				expectRect(rectOf(world.get("Combat", "SlotBar")), layout.SlotBar, "슬롯 바")
				if screen.Touch then
					expectRect(rectOf(world.get("Combat", "FireButton")), buttons.Fire, "발사 버튼")
					expectRect(rectOf(world.get("Combat", "ReloadButton")), buttons.Reload, "재장전 버튼")
					expectRect(rectOf(world.get("Combat", "SwitchButton")), buttons.Switch, "교체 버튼")
				end
			end)
		end
	end)

	t.describe(
		"6a 운전 HUD: 실제 View 의 하차 버튼·상태 알약 = HudLayout.vehicleStack 의 운전 HUD",
		function()
			for _, screen in Hud.Screens do
				t.test(screen.Id, function()
					local world = ClientWorld.new({
						controllers = { "VehicleController" },
						vehicle = true,
						screen = { screen.W, screen.H },
						touchOnly = screen.Touch,
					})
					world.player.UserId = 7
					world.server[Names.Remote.CombatGetState] = function()
						return nil
					end
					world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
					world.boot()
					world.addLocalHuman({ faction = "Military" })
					local _, seats = world.addVehicleModel(Names.Item.Mil_Tank_T1)
					world.seatLocal(seats.SeatDriver)
					local expected = HudLayout.vehicleStack(ctx, virtualOf(screen), screen.Touch, scaleOf(screen)).Hud
					expectRect(rectOf(world.get("VehicleHud", "Status")), expected.Status, "상태 알약")
					if screen.Touch then
						expectRect(rectOf(world.get("VehicleHud", "ExitButton")), expected.Exit, "하차 버튼")
					end
				end)
			end
		end
	)

	t.describe(
		"무전 버튼: 실제 View 의 버튼 = HudLayout.radioRect(터치는 설정 버튼 옆 고정 자리)",
		function()
			for _, screen in Hud.Screens do
				t.test(screen.Id, function()
					local world = ClientWorld.new({
						controllers = { "RadioController" },
						radio = true,
						projectile = true,
						screen = { screen.W, screen.H },
						touchOnly = screen.Touch,
					})
					world.player.UserId = 7
					world.setRadioFaction("Civilian")
					world.setRadioPhase("Alive")
					world.setRadioSnapshot(
						world.radioSnapshot({ Frequency = 300, FrequencyCount = 2, Target = "Frequency" })
					)
					world.boot()
					if screen.Touch then
						world.gui("RadioButton").AbsoluteSize =
							world.Vector2.new(screen.W, screen.H - Hud.TopInsetPx.Touch)
						world.flush()
					end
					local expected = HudLayout.radioRect(ctx, virtualOf(screen), screen.Touch, scaleOf(screen))
					local safeHeight = virtualOf(screen).h - HudLayout.topInset(Hud, screen.Touch, scaleOf(screen))
					expectRect(rectOf(world.get("RadioButton", "Button"), safeHeight), expected, "무전 버튼")
					if screen.Touch then
						local slot = MapLoadingState.otherHudRects(Ui, {
							w = virtualOf(screen).w,
							h = virtualOf(screen).h - HudLayout.topInset(Hud, true, scaleOf(screen)),
						}, #Factions.List).RadioSlot
						expectRect(expected, slot, "무전 고정 자리")
					end
				end)
			end
		end
	)

	t.test(
		"노치와 상단 바가 있는 낮은 화면에서 설정과 무전 버튼은 실제 안전 영역 안에 있다",
		function()
			local world = ClientWorld.new({
				controllers = { "QualityController", "RadioController" },
				quality = true,
				combat = true,
				radio = true,
				projectile = true,
				screen = { 640, 300 },
				touchOnly = true,
			})
			world.setRadioFaction("Civilian")
			world.setRadioPhase("Alive")
			world.setRadioSnapshot(world.radioSnapshot({ Frequency = 300, FrequencyCount = 2, Target = "Frequency" }))
			world.boot()

			local safe = { w = 590, h = 196 }
			for _, name in { "QualitySettingsButton", "RadioButton" } do
				world.gui(name).AbsoluteSize = world.Vector2.new(safe.w, safe.h)
				expect(world.gui(name).SafeAreaCompatibility).toBe("SafeAreaCompatibility.None")
				expect(world.get(name, "Button").Position.YScale).toBe(1)
			end
			world.flush()
			assert(#world.errors == 0, table.concat(world.errors, "\n"))
			local expected = MapLoadingState.otherHudRects(Ui, safe, #Factions.List)
			local settings = rectOf(world.get("QualitySettingsButton", "Button"), safe.h)
			local radio = rectOf(world.get("RadioButton", "Button"), safe.h)
			expectRect(settings, expected.SettingsButton, "설정 버튼")
			expectRect(radio, expected.RadioSlot, "무전 버튼")
			expect(settings.y + settings.h).toBeLessThan(safe.h)
			expect(radio.y + radio.h).toBeLessThan(safe.h)
		end
	)

	t.describe("왼쪽 아래 열: 수집기 = otherHudRects(안전 영역 좌표 + inset)", function()
		for _, screen in Hud.Screens do
			t.test(screen.Id, function()
				local virtual = virtualOf(screen)
				local inset = HudLayout.topInset(Hud, screen.Touch, scaleOf(screen))
				local safe = MapLoadingState.otherHudRects(Ui, { w = virtual.w, h = virtual.h - inset }, #Factions.List)
				local byId = {}
				for _, element in HudLayout.collect(ctx, { "Core", "CoreCountdown" }, screen) do
					byId[element.Id] = element.Rect
				end
				for id, name in
					{
						["Core.ChangeButton"] = "ChangeButton",
						["Core.Points"] = "Points",
						["Core.ShopButton"] = "ShopButton",
						["Core.ClanButton"] = "ClanButton",
						["Core.SettingsButton"] = "SettingsButton",
						["Core.Countdown"] = "Countdown",
					}
				do
					expectRect(
						byId[id],
						{ x = safe[name].x, y = safe[name].y + inset, w = safe[name].w, h = safe[name].h },
						id
					)
				end
				-- 안전 영역 보정이 실제로 일어난다(터치·PC 모두 inset > 0)
				expect(inset > 0).toBe(true)
			end)
		end
	end)

	t.describe("원점 보정 도우미", function()
		t.test(
			"topInset = TopInsetPx ÷ 배율(설정이 없으면 0), shifted·shiftedAll 은 복사본을 아래로 민다",
			function()
				expect(HudLayout.topInset(Hud, true, 1.2)).toBeNear(Hud.TopInsetPx.Touch / 1.2, 1e-9)
				expect(HudLayout.topInset(Hud, false, 1)).toBe(Hud.TopInsetPx.Pc)
				expect(HudLayout.topInset({}, true, 1.2)).toBe(0)
				expect(HudLayout.topInset(nil, true, 1.2)).toBe(0)
				expect(HudLayout.topInset(Hud, true, 0)).toBe(0)
				local original = { x = 1, y = 2, w = 3, h = 4 }
				local moved = HudLayout.shifted(original, 10)
				expect(moved).toEqual({ x = 1, y = 12, w = 3, h = 4 })
				expect(original.y).toBe(2)
				expect(HudLayout.shiftedAll({ original }, -2)[1].y).toBe(0)
			end
		)
	end)
end
