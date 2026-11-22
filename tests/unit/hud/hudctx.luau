--!nonstrict
-- 12단계 HUD 배치 스펙 공용 도우미(스펙 파일이 아니다 — 이름이 .spec 으로 끝나지 않아 러너가 실행하지 않는다).
-- HudLayout 문맥(Context)을 실제 Config·실제 Logic 모듈로 만든다. 사용:  local HudCtx = require("../hud/hudctx");  local ctx = HudCtx.new(t, { noInset = true })
--   options.HudLayout / options.Mods = { 모듈이름 = 모듈 } 로 변이 시험이 망가뜨린 사본을 끼운다.
--   noInset = true 면 안전 영역 보정(Config.Hud.TopInsetPx)을 0 으로 둔 사본을 쓴다 — View·순수 배치 함수가 그리는 좌표 그대로 비교하는 스펙용.
local HudCtx = {}

local MODULE_NAMES = {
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
	"ModUiState",
	"RefineryUiState",
}

function HudCtx.new(t, options)
	options = options or {}
	local HudLayout = options.HudLayout or t.load("shared/Logic/HudLayout") -- options.HudLayout: 변이 시험이 망가뜨린 사본을 넣는다
	local mods = {}
	for _, name in MODULE_NAMES do
		mods[name] = t.load("shared/Logic/" .. name)
	end
	for name, module in options.Mods or {} do
		mods[name] = module -- 변이 시험이 망가뜨린 순수 모듈 사본
	end
	local ok, quality = pcall(function()
		return t.load("shared/Logic/QualityUiState")
	end)
	if ok then
		mods.QualityUiState = quality
	end
	local hud = t.load("shared/Config/Hud")
	if options.noInset then
		hud = table.clone(hud)
		hud.TopInsetPx = { Pc = 0, Touch = 0 }
	end
	local config = {
		Ui = t.load("shared/Config/Ui"),
		Hud = hud,
		Platform = t.load("shared/Config/Platform"),
		ClanCoordination = t.load("shared/Config/ClanCoordination"),
		FirePreparation = t.load("shared/Config/FirePreparation"),
		GunReticle = t.load("shared/Config/GunReticle"),
		GroundWeaponSwitch = t.load("shared/Config/GroundWeaponSwitch"),
		Flare = t.load("shared/Config/Flare"),
		AircraftWarning = t.load("shared/Config/AircraftWarning"),
		AirLock = t.load("shared/Config/AirLock"),
		Quality = t.load("shared/Config/Quality"),
		Combat = t.load("shared/Config/Combat"),
		Base = t.load("shared/Config/Base"),
		Build = t.load("shared/Config/Build"),
		Farm = t.load("shared/Config/Farm"),
	}
	local ctx = HudLayout.contextFor(config, mods)
	ctx.FactionCount = #t.load("shared/Data/Factions").List
	return ctx, HudLayout
end

-- 서 있을 때(걷는 상태) 무전 버튼이 피해야 하는 다른 HUD 전부를 HudLayout 의 목록 함수(coreList·fixedAvoid)와 따로, 순수 모듈을 직접 불러 모은다(안전 영역 좌표).
-- screen = 화면 원점 가상 화면(원본 ÷ 배율). 터치는 무전 버튼 자리가 설정 버튼 옆 고정 칸이라 RadioSlot 은 뺀다. 점프 예약 영역은 두 화면 모두, 이동 스틱은 PC 만 본다(터치는 Config.Hud.ReservedTouch 가 제외 — D-305).
function HudCtx.standingRects(ctx, HudLayout, screen, touch, scale)
	local mods, ui = ctx.Mods, ctx.Ui
	local inset = HudLayout.topInset(ctx.Hud, touch, scale)
	local safe = { w = screen.w, h = math.max(0, screen.h - inset) }
	local garage = mods.VehicleUiState.openButtonRect(ui, safe)
	local list = {
		garage,
		mods.BuildUiState.openButtonRect(ui.BuildMenu, garage),
		mods.MonsterSelectState.openButtonRect(ui, safe),
		mods.SpawnChoiceUiState.buttonRect(ui.SpawnChoice, safe, garage),
	}
	for name, rect in mods.MapLoadingState.otherHudRects(ui, safe, ctx.FactionCount) do
		if name ~= "FactionPanel" and name ~= "RadioSlot" then
			table.insert(list, rect)
		end
	end
	local reserved = mods.CombatUiState.reservedRects(ui.Combat, safe)
	table.insert(list, reserved.Jump)
	if touch then
		local _, buttons = HudLayout.combatRects(ctx, screen, true, scale)
		for _, rect in { buttons.Fire, buttons.Reload, buttons.Switch } do
			table.insert(list, HudLayout.shifted(rect, -inset))
		end
	else
		table.insert(list, reserved.Thumbstick)
		for _, rect in mods.CombatUiState.centerKeepOut(ui.Combat, screen) do
			table.insert(list, HudLayout.shifted(rect, -inset))
		end
	end
	return list
end

return HudCtx
