--!strict
-- [순수] 장면별 전체 HUD 영역 수집기(12-가). 계약: docs/stages/stage-12-13.md §3.2. 구현: hud-layout 패키지.
-- 각 View 가 실제로 부르는 배치 함수(MapLoadingState.otherHudRects, CombatUiState.hudLayout/touchLayout, MonsterHudState, FlightHudState, VehicleUiState, VehicleWeaponHudState,
-- AircraftHudState, ShipHudState, BuildUiState, FarmUiState·SpawnChoiceUiState·MonsterSelectState·RadioUiState.buttonRect, BaseUiState.toastRects)를
-- 같은 순서·같은 avoid 로 불러 "그 장면에서 보이는 모든 요소"를 HudAudit.Element 목록으로 돌려준다. 모듈은 인자로 주입(Mods)해 require 가 없다.
-- 배치 순서(앞이 먼저 놓이고 뒤가 피한다): ① Core(포인트·상점·클랜·설정 버튼·진영 변경·카운트다운 = MapLoadingState.otherHudRects) + Reserved ② 열기 버튼들 ③ 장면별 HUD(전투·괴수·비행·운전·무기·항공·함선·건설 막대)
--   ④ 유연 배치(무전 버튼·토스트 — 빈자리 탐색). View 가 이 순서와 다르게 놓으면 검사가 틀린 자리를 본다 → 일관성 스펙(hud_consistency_sim)이 실제 View 와 비교한다.
-- 원점(D-305): ScreenInsets = CoreUISafeInsets 인 ScreenGui(GROUPS 표의 SafeInset)는 위쪽을 Config.Hud.TopInsetPx ÷ 배율(= inset) 만큼 비운 영역 안에 그려진다 → 그 ScreenGui 의 View 는
--   화면 크기 { w, h - inset } 로 배치를 계산하고(AbsoluteSize 가 줄어든다) 결과는 inset 만큼 아래로 내려 그려진다. 이 모듈은 S 요소를 그렇게 계산한 뒤 y += inset 해서
--   "화면 원점 기준(= ScreenInsets DeviceSafeInsets 인 ScreenGui 와 같은 좌표계)"으로 돌려준다. 안전 영역 ScreenGui 를 피하는 DeviceSafeInsets ScreenGui 의 View 도 같은 보정(HudLayout.shifted)을 쓴다.
--
-- 장면 정의(Config.Hud.Scenes)의 Groups 문자열은 아래 GROUPS 표에 모두 있어야 한다(hud_scenes.spec 이 검사). 새 HUD 를 만들면 두 곳을 함께 고친다.

local HudLayout = {}
-- 기본 이동/점프 영역을 대체한다. 이 두 영역에서는 기본 조작을 비활성화한다.
function HudLayout.helicopterSticks(ui: any, screen: any, avoid: any, place: any): any
	local settings = ui.AircraftHud
	local result = {}
	for _, side in { "Left", "Right" } do
		local reserve = if side == "Left" then ui.Combat.ThumbstickReserve else ui.Combat.JumpReserve
		local size = math.min(
			settings.HelicopterStickDiameter,
			reserve[1] - 2 * settings.HelicopterStickMargin,
			reserve[2] - 2 * settings.HelicopterStickMargin
		)

		if side == "Left" then
			local stickSettings = ui.HelicopterStick
			for _, diameter in stickSettings.Diameters do
				local params = table.clone(stickSettings)
				params.TouchButtonSize = { diameter, diameter }
				local area = { w = screen.w - ui.Combat.JumpReserve[1], h = screen.h }
				local empty = { x = 0, y = 0, w = 0, h = 0 }
				local rect, fits = place(params, area, true, avoid, { Jump = empty, Thumbstick = empty })
				result.Left = rect
				if fits then
					break
				end
			end
		else
			result.Right =
				{ x = screen.w - (reserve[1] + size) / 2, y = screen.h - (reserve[2] + size) / 2, w = size, h = size }
		end
	end
	return result
end

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
export type Element = { Id: string, Rect: Rect, Kind: string, Group: string, Parent: string? }

export type Mods = {
	-- 이름 = Logic 모듈 테이블(tests 가 t.load 로 모아 넘긴다)
	MapLoadingState: any,
	CombatUiState: any,
	MonsterHudState: any,
	MonsterSelectState: any,
	FlightHudState: any,
	VehicleUiState: any,
	VehicleWeaponHudState: any,
	AircraftHudState: any,
	ShipHudState: any,
	BuildUiState: any,
	FarmUiState: any,
	SpawnChoiceUiState: any,
	BaseUiState: any,
	RadioUiState: any,
	ModUiState: any?, -- modals 전용(없으면 개조 패널은 건너뛴다)
	QualityUiState: any?, -- modals 전용(없으면 품질 설정 패널은 건너뛴다)
}

export type Context = {
	Mods: Mods,
	Ui: any, -- Config.Ui (집계 전체)
	Hud: any, -- Config.Hud
	Platform: any, -- Config.Platform
	Quality: any, -- Config.Quality
	ClanCoordination: any?,
	FirePreparation: any?,
	GunReticle: any?,
	GroundWeaponSwitch: any?,
	Flare: any?,
	AircraftWarning: any?,
	AirLock: any?,
	FactionCount: number, -- Data/Factions.List 길이(MapLoadingState.otherHudRects 인자)
	SlotCount: number, -- 전투 HUD 슬롯 바 칸 수(Config.Combat.MaxSlots)
	ToastSlots: { Base: number, Build: number, Farm: number }, -- 토스트 동시 줄 수(Config.Base/Build/Farm.Client.MaxVisible)
}

export type ScreenSpec = { Id: string, W: number, H: number, Touch: boolean } -- Config.Hud.Screens 의 한 항목

type GroupSpec = {
	SafeInset: boolean, -- 이 묶음의 ScreenGui 가 ScreenInsets = CoreUISafeInsets 인가
	SafeElements: { [string]: boolean }?, -- SafeInset 이 아닌 묶음 안에서 안전 영역 ScreenGui 에 사는 요소 이름(예: MonsterHud.Warning)
}

-- 묶음 정의 표: 이름 → ScreenGui 의 ScreenInsets 정보. Config.Hud.Scenes 의 모든 Groups 문자열이 여기 있어야 한다.
-- 안전 영역 ScreenGui(View 머리말에 ScreenInsets = CoreUISafeInsets): PointsHud·Shop·Clan 열기 버튼·FactionSelect(= Core), 열기 버튼 ScreenGui 들, 토스트, 무전 버튼, 괴수 경고 알약.
-- DeviceSafeInsets ScreenGui: 전투·괴수 공격·비행·운전·무기·항공·함선 HUD, 건설 모드 막대(조준선을 화면 정중앙에 두려는 것들).
HudLayout.GROUPS = {
	Helicopter = { SafeInset = false },
	Boarding = { SafeInset = false },
	Core = { SafeInset = true },
	CoreCountdown = { SafeInset = true }, -- 카운트다운 알약(Id "Core.Countdown"): 사망·전환 대기 장면 전용
	MonsterSelectOpen = { SafeInset = true },
	RadarHuman = { SafeInset = false },
	RadarMonster = { SafeInset = false },
	VehicleSummonOpen = { SafeInset = true },
	SpawnChoiceOpen = { SafeInset = true },
	FarmGarageOpen = { SafeInset = true },
	BuildOpen = { SafeInset = true },
	Radio = { SafeInset = true },
	ClanCoordination = { SafeInset = false },
	FirePreparation = { SafeInset = false },
	GunFreeLook = { SafeInset = false }, -- 전차·자주포 모바일 '자유 시점' 버튼(터치 전용, D-393)
	GroundSwitch = { SafeInset = false }, -- 지상 발사차 모바일 '무기 전환' 버튼(터치 전용, D-401)
	AircraftFlare = { SafeInset = false }, -- 전투기·폭격기 플레어 알약(PC)·버튼(터치): 남은 개수·재사용 대기를 글자로 보인다(D-394)
	AircraftWarning = { SafeInset = false }, -- 항공기 경고 문구 목록(빨간 글자 줄 묶음, 입력 없음 — PC·터치 공통, D-395)
	AirLock = { SafeInset = false }, -- 공중 표적 유도탄 고정 안내 글자 줄(탐색·고정 중·고정됨, 입력 없음 — PC·터치 공통, D-400)
	BaseToast = { SafeInset = true },
	BuildToast = { SafeInset = true },
	FarmToast = { SafeInset = true },
	Combat = { SafeInset = false },
	MonsterHud = { SafeInset = false, SafeElements = { Warning = true } },
	FlightHud = { SafeInset = false },
	VehicleHud = { SafeInset = false },
	VehicleWeaponHud = { SafeInset = false },
	AircraftHud = { SafeInset = false },
	ShipHud = { SafeInset = false },
	BuildModeBar = { SafeInset = false },
} :: { [string]: GroupSpec }

----------------------------------------------------------------------
-- 화면·좌표 도우미
----------------------------------------------------------------------

-- View·컨트롤러가 쓰는 배치 문맥을 만든다(순수: 모듈 표는 호출자가 require 해서 넘긴다). config = 집계 Config(없는 구역은 nil 이어도 된다), mods = HudLayout.Mods 의 모듈 표(필요한 것만).
function HudLayout.contextFor(config: any, mods: any): any
	local toastSlots = { Base = 0, Build = 0, Farm = 0 }
	local function slotsOf(section: any): number
		local client: any = if type(section) == "table" then section.Client else nil
		local value: any = if type(client) == "table" then client.MaxVisible else nil
		return if type(value) == "number" then value else 0
	end
	toastSlots.Base = slotsOf(config.Base)
	toastSlots.Build = slotsOf(config.Build)
	toastSlots.Farm = slotsOf(config.Farm)
	local combat: any = config.Combat
	return {
		Mods = mods,
		Ui = config.Ui,
		Hud = config.Hud,
		Platform = config.Platform,
		Quality = config.Quality,
		ClanCoordination = config.ClanCoordination,
		FirePreparation = config.FirePreparation,
		GunReticle = config.GunReticle,
		GroundWeaponSwitch = config.GroundWeaponSwitch,
		Flare = config.Flare,
		AircraftWarning = config.AircraftWarning,
		AirLock = config.AirLock,
		FactionCount = 1, -- 진영 선택 패널(FactionPanel)의 크기에만 영향 — 고정 HUD 목록은 FactionPanel 을 쓰지 않는다
		SlotCount = if type(combat) == "table" and type(combat.MaxSlots) == "number" then combat.MaxSlots else 0,
		ToastSlots = toastSlots,
	}
end

-- 화면의 UIScale(Touch 면 Platform.Mobile.UiScale, 아니면 Platform.Pc.UiScale)
function HudLayout.scaleOf(ctx: Context, screen: ScreenSpec): number
	local entry: any = if screen.Touch then ctx.Platform.Mobile else ctx.Platform.Pc
	local scale = if type(entry) == "table" then entry.UiScale else nil
	assert(
		type(scale) == "number" and scale == scale and scale > 0,
		"HudLayout.scaleOf: Config.Platform.Mobile/Pc.UiScale 는 0 보다 큰 수여야 한다"
	)
	return scale
end

-- 가상 화면(원본 ÷ 배율)
function HudLayout.virtualScreen(ctx: Context, screen: ScreenSpec): Screen
	local scale = HudLayout.scaleOf(ctx, screen)
	return { w = screen.W / scale, h = screen.H / scale }
end

-- 위쪽 안전 영역 높이(가상 px) = Config.Hud.TopInsetPx[Touch|Pc] ÷ 배율. 설정이 없거나 이상하면 0(보정 없음). View 들도 이 함수로 같은 값을 얻는다.
function HudLayout.topInset(hud: any, isTouch: boolean, scale: number): number
	local table_: any = if type(hud) == "table" then hud.TopInsetPx else nil
	local px: any = if type(table_) == "table" then table_[if isTouch then "Touch" else "Pc"] else nil
	if type(px) ~= "number" or px ~= px or px <= 0 or type(scale) ~= "number" or scale ~= scale or scale <= 0 then
		return 0
	end
	return px / scale
end

-- 사각형을 위로 dy 만큼 내린 복사본(안전 영역 좌표 → 화면 원점 좌표).
function HudLayout.shifted(rect: Rect, dy: number): Rect
	return { x = rect.x, y = rect.y + dy, w = rect.w, h = rect.h }
end

-- 목록의 모든 사각형을 dy 만큼 내린 새 목록.
function HudLayout.shiftedAll(rects: { Rect }, dy: number): { Rect }
	local result: { Rect } = {}
	for _, rect in rects do
		table.insert(result, HudLayout.shifted(rect, dy))
	end
	return result
end

local function clone(rect: Rect): Rect
	return { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
end

-- 조준선: 레이아웃이 돌려주는 정사각형은 "벌어짐 상한(CrosshairMaxGap)"까지 포함한 틀이라 검사에는 너무 크다. 평상시(퍼짐 0) 팔 끝까지 = 가운데 ± (CrosshairGap + CrosshairArm) 로 본다.
local function nominalCrosshair(frame: Rect, ui: any): Rect
	local half = ui.CrosshairGap + ui.CrosshairArm
	local cx, cy = frame.x + frame.w / 2, frame.y + frame.h / 2
	return { x = cx - half, y = cy - half, w = 2 * half, h = 2 * half }
end

local function pairValue(tbl: any, key: string): { number }
	local value = if type(tbl) == "table" then tbl[key] else nil
	assert(
		type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number",
		"HudLayout: " .. key .. " 는 { 너비, 높이 } 여야 한다"
	)
	return { value[1], value[2] }
end

----------------------------------------------------------------------
-- 수집
----------------------------------------------------------------------

type Builder = {
	ctx: Context,
	screen: Screen, -- 가상 화면
	touch: boolean,
	inset: number, -- 가상 px
	elements: { Element },
}

local function add(builder: Builder, group: string, name: string, kind: string, rect: Rect, safe: boolean?)
	local spec = HudLayout.GROUPS[group]
	local isSafe = if safe ~= nil then safe else spec.SafeInset
	if spec.SafeElements ~= nil and spec.SafeElements[name] ~= nil then
		isSafe = spec.SafeElements[name]
	end
	table.insert(builder.elements, {
		Id = group .. "." .. name,
		Rect = if isSafe then HudLayout.shifted(rect, builder.inset) else clone(rect),
		Kind = kind,
		Group = group,
		Parent = nil,
	})
end

-- 안전 영역 좌표의 위쪽 가운데 열기 버튼 자리들(차량 소환·차고 = 같은 자리 / 괴수 선택 / 스폰 위치 / 건설)
local function openRects(ctx: Context, screen: Screen): { Monster: Rect, Vehicle: Rect, Spawn: Rect, Build: Rect }
	local mods = ctx.Mods
	local vehicle = mods.VehicleUiState.openButtonRect(ctx.Ui, screen)
	local spawn = mods.SpawnChoiceUiState.buttonRect(ctx.Ui.SpawnChoice, screen, vehicle)
	local build = mods.BuildUiState.openButtonRect(ctx.Ui.BuildMenu, vehicle)
	return {
		Monster = mods.MonsterSelectState.openButtonRect(ctx.Ui, screen),
		Vehicle = vehicle,
		Spawn = mods.VehicleUiState.compactSecondaryOpenRect(ctx.Ui, screen, vehicle, spawn),
		Build = mods.VehicleUiState.compactSecondaryOpenRect(ctx.Ui, screen, vehicle, build),
	}
end

-- Core(FactionPanel 제외)의 안전 영역 좌표 목록. includeCountdown = false 면 카운트다운도 뺀다(카운트다운은 사망·전환 대기 중에만 보이고 그때는 전투·운전 HUD 가 숨는다).
local function coreList(ctx: Context, screen: Screen, includeCountdown: boolean): { Rect }
	local list: { Rect } = {}
	for name, rect in ctx.Mods.MapLoadingState.otherHudRects(ctx.Ui, screen, ctx.FactionCount) do
		if name ~= "FactionPanel" and (includeCountdown or name ~= "Countdown") then
			table.insert(list, rect)
		end
	end
	table.sort(list, function(a, b)
		if a.y ~= b.y then
			return a.y < b.y
		end
		return a.x < b.x
	end)
	return list
end

local function reservePairs(ctx: Context): { Jump: { number }, Thumbstick: { number } }
	return { Jump = pairValue(ctx.Ui.Combat, "JumpReserve"), Thumbstick = pairValue(ctx.Ui.Combat, "ThumbstickReserve") }
end

-- 무전 버튼 자리(안전 영역 좌표). 다른 HUD 보다 먼저 놓는다: 고정 HUD(진영 변경·포인트·상점·클랜·설정·카운트다운·열기 버튼 네 가지·가운데 조준선/막대)와 점프·이동 스틱 영역을 피한 가장 가까운 빈자리를 RadioUiState.buttonRect 가 찾는다.
-- fixedAvoid 가 이 자리를 목록에 넣어 다른 None HUD 는 무전 버튼을 피한다. screen = 화면 원점 가상 화면(원본 ÷ 배율), 돌려주는 것 = (사각형, 겹침 0 인 자리를 찾았는가).
function HudLayout.radioRect(ctx: any, screen: Screen, isTouch: boolean, scale: number): (Rect, boolean)
	local mods = ctx.Mods
	local ui: any = ctx.Ui
	local inset = HudLayout.topInset(ctx.Hud, isTouch, scale)
	local screenS: Screen = { w = screen.w, h = math.max(0, screen.h - inset) }
	if isTouch then
		-- 터치: 왼쪽 아래 열의 설정 버튼 옆 고정 자리(MapLoadingState.otherHudRects.RadioSlot)
		local slot: Rect? = mods.MapLoadingState.otherHudRects(ui, screenS, ctx.FactionCount).RadioSlot
		if slot ~= nil then
			return slot, true
		end
	end
	local avoid: { Rect } = coreList(ctx, screenS, true)
	local opens = openRects(ctx, screenS)
	for _, rect in { opens.Monster, opens.Vehicle, opens.Spawn, opens.Build } do
		table.insert(avoid, rect)
	end
	local keepOut: any = mods.CombatUiState.centerKeepOut(ui.Combat, screen)
	for _, rect in keepOut do
		table.insert(avoid, HudLayout.shifted(rect, -inset))
	end
	local reserved = mods.CombatUiState.reservedRects(ui.Combat, screenS)
	return mods.RadioUiState.buttonRect(
		ui.Radio,
		screenS,
		isTouch,
		avoid,
		{ Jump = reserved.Jump, Thumbstick = reserved.Thumbstick }
	)
end

-- Roblox 기본 UI 추정 영역(화면 원점 좌표) 이름 → 사각형. names 에 있는 것만. 이름: Jump·Thumbstick·PlayerList·Chat(CombatUiState.reservedRects) · TopLeft·TopRight(위쪽 모서리 아이콘 줄: 폭 Config.Hud.TopCornerWidthPx, 높이 = 안전 영역 inset).
-- 높이 0(inset 0)인 위쪽 모서리 줄은 돌려주지 않는다.
function HudLayout.reservedRects(
	ctx: any,
	screen: Screen,
	isTouch: boolean,
	scale: number,
	names: { string }
): { [string]: Rect }
	local inset = HudLayout.topInset(ctx.Hud, isTouch, scale)
	local reserved = ctx.Mods.CombatUiState.reservedRects(ctx.Ui.Combat, screen)
	local cornerWidth = ctx.Hud.TopCornerWidthPx
	local special: { [string]: Rect } = {
		TopLeft = { x = 0, y = 0, w = cornerWidth, h = inset },
		TopRight = { x = screen.w - cornerWidth, y = 0, w = cornerWidth, h = inset },
	}
	local result: { [string]: Rect } = {}
	for _, name in names do
		local rect: Rect? = special[name] or reserved[name]
		assert(rect ~= nil, "HudLayout.reservedRects: 모르는 예약 영역 " .. tostring(name))
		if rect.w > 0 and rect.h > 0 then
			result[name] = clone(rect)
		end
	end
	return result
end

-- DeviceSafeInsets ScreenGui HUD(전투·괴수 공격·비행·운전·무기·항공·함선)가 피해야 하는 "고정 HUD"의 화면 원점 좌표 목록 = Core(진영 선택 패널 제외) + 위쪽 가운데 열기 버튼 네 가지(괴수 선택·차량 소환/차고·스폰 위치·건설).
-- 열기 버튼은 진영에 따라 일부만 보이지만 View 는 어떤 것이 보이는지 모르므로 전부 피한다(보수적). screen = DeviceSafeInsets ScreenGui 의 화면(원본 ÷ 배율), scale = UIScale.
-- ctx 는 { Mods, Ui, Hud, FactionCount } 만 쓴다. Config.Ui 에 해당 구역이 없으면(시험용 가짜 설정) 있는 것만 돌려준다. View 와 collect 가 같은 함수를 부른다(일관성).
function HudLayout.fixedAvoid(ctx: any, screen: Screen, isTouch: boolean, scale: number): { Rect }
	local mods = ctx.Mods
	local ui: any = ctx.Ui
	local list: { Rect } = {}
	if type(ui) ~= "table" then
		return list
	end
	local inset = HudLayout.topInset(ctx.Hud, isTouch, scale)
	local screenS: Screen = { w = screen.w, h = math.max(0, screen.h - inset) }
	if
		type(ui.FactionSelect) == "table"
		and type(ui.PointsHud) == "table"
		and type(ui.Shop) == "table"
		and type(ui.Clan) == "table"
	then
		for _, rect in coreList(ctx, screenS, false) do
			table.insert(list, HudLayout.shifted(rect, inset))
		end
	end
	if type(ui.FactionSelect) == "table" then
		if type(ui.MonsterSelect) == "table" then
			table.insert(list, HudLayout.shifted(mods.MonsterSelectState.openButtonRect(ui, screenS), inset))
		end
		if type(ui.VehicleSummon) == "table" and type(ui.MonsterSelect) == "table" then
			local vehicle = mods.VehicleUiState.openButtonRect(ui, screenS)
			table.insert(list, HudLayout.shifted(vehicle, inset))
			if type(ui.SpawnChoice) == "table" then
				local spawn = mods.SpawnChoiceUiState.buttonRect(ui.SpawnChoice, screenS, vehicle)
				local rect = mods.VehicleUiState.compactSecondaryOpenRect(ui, screenS, vehicle, spawn)
				table.insert(list, HudLayout.shifted(rect, inset))
			end
			if type(ui.BuildMenu) == "table" then
				local build = mods.BuildUiState.openButtonRect(ui.BuildMenu, vehicle)
				local rect = mods.VehicleUiState.compactSecondaryOpenRect(ui, screenS, vehicle, build)
				table.insert(list, HudLayout.shifted(rect, inset))
			end
		end
	end
	if type(ui.Radio) == "table" and mods.RadioUiState ~= nil and type(ui.Combat) == "table" then
		local radio = HudLayout.radioRect(ctx, screen, isTouch, scale)
		table.insert(list, HudLayout.shifted(radio, inset))
	end
	if ui.RadarCompass ~= nil then
		local corner = if isTouch then ctx.Hud.TopCornerWidthPx else 0
		local compass, warning, coordinates =
			HudLayout.radarCompassRects(ui.RadarCompass, screen.w, corner, screen.w - corner, inset)
		table.insert(list, compass)
		table.insert(list, if warning.h >= coordinates.h then warning else coordinates)
	end
	-- Roblox 기본 UI 의 위쪽 모서리 아이콘 줄·플레이어 목록·채팅 창(Config.Hud.ReservedTouch/ReservedPc 에서 점프·이동 스틱만 뺀 것: 그 둘은 각 HUD 배치 함수가 reserves 로 이미 안다)
	if type(ctx.Hud) == "table" and type(ui.Combat) == "table" then
		local names: any = if isTouch then ctx.Hud.ReservedTouch else ctx.Hud.ReservedPc
		for name, rect in HudLayout.reservedRects(ctx, screen, isTouch, scale, names) do
			if name ~= "Jump" and name ~= "Thumbstick" then
				table.insert(list, rect)
			end
		end
	end
	return list
end

-- 전투 HUD 배치 함수에 넘길 설정 표. 터치는 휴대폰에서 플레이어 목록·채팅이 위쪽 모서리 아이콘 줄(Config.Hud.TopCornerWidthPx × 안전 영역 inset)로 접혀 있으므로 PlayerListReserve·ChatReserve 를 그 크기로 바꾼 사본을 쓴다
-- (배치 엔진이 펼쳐진 창 크기를 피하느라 빈자리를 낭비하지 않게). PC 는 Config.Ui.Combat 그대로.
function HudLayout.combatUi(ctx: any, isTouch: boolean, scale: number): any
	local ui: any = ctx.Ui.Combat
	if not isTouch or type(ctx.Hud) ~= "table" then
		return ui
	end
	local inset = HudLayout.topInset(ctx.Hud, isTouch, scale)
	local copy = table.clone(ui)
	copy.PlayerListReserve = { ctx.Hud.TopCornerWidthPx, inset }
	copy.ChatReserve = { ctx.Hud.TopCornerWidthPx, inset }
	return copy
end

-- 전투 HUD(조준선·탄약·슬롯 바·재장전 막대, 터치는 발사·재장전·교체 버튼)의 영역(화면 원점 좌표). 터치는 고정 HUD(fixedAvoid)와 화면 가운데 조준선·재장전 막대(CombatUiState.centerKeepOut)를 피해 놓는다.
-- CombatHudView·HudLayout.collect·buildBarRects 가 같은 함수를 부른다. 돌려주는 것 = (hudLayout 결과, 터치 버튼 3개 또는 nil).
function HudLayout.combatRects(
	ctx: any,
	screen: Screen,
	isTouch: boolean,
	scale: number,
	slotCount: number?
): (any, any)
	local mods = ctx.Mods
	local ui: any = ctx.Ui
	local avoid: { Rect }? = nil
	if isTouch then
		avoid = HudLayout.fixedAvoid(ctx, screen, isTouch, scale)
		for _, rect in mods.CombatUiState.centerKeepOut(ui.Combat, screen) do
			table.insert(avoid :: { Rect }, rect)
		end
	end
	local combatUi: any = HudLayout.combatUi(ctx, isTouch, scale)
	local layout = mods.CombatUiState.hudLayout(combatUi, screen, isTouch, slotCount or ctx.SlotCount, avoid)
	local buttons = nil
	if isTouch then
		buttons = mods.CombatUiState.touchLayout(combatUi, screen, avoid)
	end
	return layout, buttons
end

-- 건설 모드 막대 4 버튼과 막대 위 한 줄(화면 원점 좌표). 전투 HUD(combatRects)·고정 HUD·점프 영역·가운데 조준선/막대를 피한 자리를 BuildUiState.modeBarRects 가 찾는다(한 줄로 안 되면 두 줄).
-- 걷는 민간인에게만 보이는 막대라 탑승 HUD 는 없다. 전투 HUD 는 막대를 모르고(항상 같은 자리), 막대가 전투 HUD 를 따라 비킨다. BuildMenuView 와 HudLayout 이 같은 함수를 부른다.
-- 돌려주는 것 = { Rotate, Place, Demolish, Cancel, Text }(막대는 항상 네 칸 자리를 모두 정한다 — View 는 보일 버튼만 그 자리에 놓는다).
function HudLayout.buildBarRects(ctx: any, screen: Screen, isTouch: boolean, scale: number): { [string]: Rect }
	local mods = ctx.Mods
	local ui: any = ctx.Ui
	local avoid = HudLayout.fixedAvoid(ctx, screen, isTouch, scale)
	for _, rect in mods.CombatUiState.centerKeepOut(ui.Combat, screen) do
		table.insert(avoid, rect)
	end
	local layout, buttons = HudLayout.combatRects(ctx, screen, isTouch, scale)
	for _, rect in { layout.Ammo, layout.SlotBar } do
		table.insert(avoid, rect)
	end
	if buttons ~= nil then
		table.insert(avoid, buttons.Fire)
		table.insert(avoid, buttons.Reload)
		table.insert(avoid, buttons.Switch)
	end
	local reserved = mods.CombatUiState.reservedRects(ui.Combat, screen)
	table.insert(avoid, reserved.Jump)
	local names = { "Rotate", "Place", "Demolish", "Cancel" }
	local rects = mods.BuildUiState.modeBarRects(ui.BuildMenu, screen, names, avoid)
	rects.Text = mods.BuildUiState.modePlaceText(ui.BuildMenu, screen, rects, names, avoid)
	return rects
end

-- 괴수 HUD 영역(화면 원점 좌표 — 경고 알약만 안전 영역 좌표): Bar = 쿨다운 막대, Attack = 터치 공격 버튼(터치만, nil 가능; 고정 HUD + 쿨다운 막대를 피한다), Warning = 물 밖 경고 알약(안전 영역 ScreenGui 라
-- 화면 높이에서 위쪽 inset 을 뺀 화면으로 계산하고 위쪽 가운데 열기 버튼 줄의 '괴수 선택' 버튼 아래로만 비킨다 — 진영 변경 버튼은 왼쪽 아래 열이고 카운트다운은 사망 중에만 보인다).
-- 괴수 HUD View 와 HudLayout.collect 가 같은 함수를 부른다.
function HudLayout.monsterRects(
	ctx: any,
	screen: Screen,
	isTouch: boolean,
	scale: number
): { Bar: Rect, Attack: Rect?, Ability: Rect?, Submerge: Rect?, Warning: Rect }
	local mods = ctx.Mods
	local ui: any = ctx.Ui
	local monsterUi: any = ui.MonsterHud
	local inset = HudLayout.topInset(ctx.Hud, isTouch, scale)
	local screenS: Screen = { w = screen.w, h = math.max(0, screen.h - inset) }
	local barW, barH = monsterUi.CooldownBarSize[1], monsterUi.CooldownBarSize[2]
	local bar: Rect = {
		x = (screen.w - barW) / 2,
		y = screen.h / 2 + monsterUi.CooldownBarOffsetY - barH / 2,
		w = barW,
		h = barH,
	}
	local attack: Rect? = nil
	local ability: Rect? = nil
	local submerge: Rect? = nil
	if isTouch then
		local avoid = HudLayout.fixedAvoid(ctx, screen, isTouch, scale)
		table.insert(avoid, bar)
		attack = mods.MonsterHudState.attackButtonRect(monsterUi, screen, reservePairs(ctx).Jump, avoid)
		if monsterUi.AbilityButtonSize then
			table.insert(avoid, attack :: Rect)
			local abilityUi = table.clone(monsterUi)
			abilityUi.AttackButtonSize = monsterUi.AbilityButtonSize
			ability = mods.MonsterHudState.attackButtonRect(abilityUi, screen, reservePairs(ctx).Jump, avoid)
			table.insert(avoid, ability :: Rect)
			submerge = mods.MonsterHudState.attackButtonRect(abilityUi, screen, reservePairs(ctx).Jump, avoid)
		end
	end
	local warningAvoid: { Rect } = { { x = bar.x, y = bar.y - inset, w = bar.w, h = bar.h } }
	if type(ui.FactionSelect) == "table" and type(ui.MonsterSelect) == "table" then
		table.insert(warningAvoid, mods.MonsterSelectState.openButtonRect(ui, screenS))
	end
	if ui.RadarCompass ~= nil then
		local corner = if isTouch then ctx.Hud.TopCornerWidthPx else 0
		local compass, warning =
			HudLayout.radarCompassRects(ui.RadarCompass, screen.w, corner, screen.w - corner, inset)
		table.insert(warningAvoid, HudLayout.shifted(compass, -inset))
		table.insert(warningAvoid, HudLayout.shifted(warning, -inset))
	end
	return {
		Bar = bar,
		Attack = attack,
		Ability = ability,
		Submerge = submerge,
		Warning = mods.MonsterHudState.warningRect(monsterUi, screenS, warningAvoid),
	}
end

-- 비행 HUD 가 피해야 하는 영역(화면 원점 좌표): 고정 HUD + 5a 공격 버튼(터치) + 쿨다운 막대 + 경고 알약(안전 영역 → 원점 보정). 비행 HUD View·HudLayout.collect 가 같은 함수를 부른다.
function HudLayout.flightAvoid(ctx: any, screen: Screen, isTouch: boolean, scale: number): { Rect }
	local list = HudLayout.fixedAvoid(ctx, screen, isTouch, scale)
	if type(ctx.Ui.MonsterHud) ~= "table" then
		return list
	end
	local monster = HudLayout.monsterRects(ctx, screen, isTouch, scale)
	if monster.Attack ~= nil then
		table.insert(list, monster.Attack)
	end
	if monster.Ability and monster.Submerge then
		table.insert(list, monster.Ability)
		table.insert(list, monster.Submerge)
	end
	table.insert(list, monster.Bar)
	table.insert(list, HudLayout.shifted(monster.Warning, HudLayout.topInset(ctx.Hud, isTouch, scale)))
	return list
end

-- 운전 HUD → 무기 HUD → (항공·함선 HUD 가 피할 목록) 의 배치(화면 원점 좌표). 운전·무기·항공·함선 View 와 HudLayout.collect 가 같은 함수를 부른다.
--   Avoid = 고정 HUD + 무기 HUD 의 조준선·재장전 막대 자리(운전 HUD 가 피한다), Hud = VehicleUiState.hudLayout(Avoid),
--   WeaponAvoid = Avoid + 운전 HUD 의 Status·Exit(무기 HUD 가 피한다), Weapon = VehicleWeaponHudState.layout(터치만 WeaponAvoid),
--   UpperAvoid = WeaponAvoid + 무기 HUD 결과 영역들(항공·함선 HUD 가 피한다).
function HudLayout.vehicleStack(ctx: any, screen: Screen, isTouch: boolean, scale: number): any
	local mods = ctx.Mods
	local ui: any = ctx.Ui
	local reserves = reservePairs(ctx)
	local avoid = HudLayout.fixedAvoid(ctx, screen, isTouch, scale)
	for _, rect in mods.CombatUiState.centerKeepOut(ui.VehicleWeaponHud, screen) do
		table.insert(avoid, rect)
	end
	local hud = mods.VehicleUiState.hudLayout(ui, screen, reserves, avoid)
	local weaponAvoid: { Rect } = table.clone(avoid)
	table.insert(weaponAvoid, hud.Status)
	table.insert(weaponAvoid, hud.Exit)
	local weapon =
		mods.VehicleWeaponHudState.layout(ui, screen, isTouch, if isTouch then table.clone(weaponAvoid) else nil)
	local upper: { Rect } = table.clone(weaponAvoid)
	for _, rect in { weapon.Ammo, weapon.Hint, weapon.ReloadBar, weapon.Crosshair, weapon.LimitLabel } do
		table.insert(upper, rect)
	end
	if isTouch then
		table.insert(upper, weapon.Fire)
		table.insert(upper, weapon.Reload)
	end
	return { Avoid = avoid, Hud = hud, WeaponAvoid = weaponAvoid, Weapon = weapon, UpperAvoid = upper }
end

-- 군인·민간인 토스트가 피할 HUD 묶음. state = { Alive: 살아 있는가, Seated: 좌석에 앉았는가, VehicleClass: "Ground"|"Air"|"Ship"|nil, BuildMode: 건설 모드 막대가 보이는가 }.
-- 항상: 고정 HUD(Core·열기 버튼들·무전). 살아 있지 않으면 카운트다운. 걷고 있으면 전투 HUD(+건설 모드 막대). 앉아 있으면 운전·무기 HUD(+항공기면 항공 HUD, 함선이면 함선 HUD).
function HudLayout.liveGroups(
	state: { Alive: boolean, Seated: boolean, VehicleClass: string?, BuildMode: boolean }
): { string }
	local groups: { string } =
		{ "Core", "VehicleSummonOpen", "SpawnChoiceOpen", "FarmGarageOpen", "BuildOpen", "Radio" }
	if not state.Alive then
		table.insert(groups, "CoreCountdown")
	elseif state.Seated then
		table.insert(groups, "VehicleHud")
		table.insert(groups, "VehicleWeaponHud")
		if state.VehicleClass == "Air" then
			table.insert(groups, "AircraftHud")
		elseif state.VehicleClass == "Ship" then
			table.insert(groups, "ShipHud")
		end
	else
		table.insert(groups, "Combat")
		if state.BuildMode then
			table.insert(groups, "BuildModeBar")
		end
	end
	return groups
end

-- 토스트가 피해야 하는 HUD(안전 영역 좌표): liveGroups(state) 의 모든 요소. 토스트 컨트롤러는 자기 상태(앉음·건설 모드 등)를 읽어 넘기고, HudLayout.collect 는 장면 정의에서 같은 상태를 만들어 같은 함수를 부른다(일관성).
-- screen = 화면 원점 가상 화면(원본 ÷ 배율). 돌려주는 것 = 안전 영역 좌표 목록(토스트 ScreenGui 가 안전 영역이라).
-- 같은 (문맥·화면·터치·배율·상태)이면 결과를 재사용한다(토스트가 떠 있는 동안 매 프레임 불리므로 — 계산이 무겁다). 문맥(Config) 표가 사라지면 같이 사라진다(약한 키).
local toastAvoidMemo: { [any]: { [string]: { Rect } } } = setmetatable({}, { __mode = "k" }) :: any

function HudLayout.toastAvoid(
	ctx: any,
	screen: Screen,
	isTouch: boolean,
	scale: number,
	state: { Alive: boolean, Seated: boolean, VehicleClass: string?, BuildMode: boolean }
): { Rect }
	local key = string.format(
		"%.3f,%.3f,%s,%.4f,%s,%s,%s,%s",
		screen.w,
		screen.h,
		tostring(isTouch),
		scale,
		tostring(state.Alive),
		tostring(state.Seated),
		tostring(state.VehicleClass),
		tostring(state.BuildMode)
	)
	local memo = toastAvoidMemo[ctx]
	if memo == nil then
		memo = {}
		toastAvoidMemo[ctx] = memo
	end
	local cached = memo[key]
	if cached ~= nil then
		return table.clone(cached)
	end
	local spec: ScreenSpec = { Id = "live", W = screen.w * scale, H = screen.h * scale, Touch = isTouch }
	local inset = HudLayout.topInset(ctx.Hud, isTouch, scale)
	local list: { Rect } = {}
	for _, element in HudLayout.collect(ctx, HudLayout.liveGroups(state), spec) do
		table.insert(list, HudLayout.shifted(element.Rect, -inset))
	end
	memo[key] = list
	return table.clone(list)
end

-- 토스트 줄들의 자리(안전 영역 좌표). group = "BaseToast"(앵커 = 스폰 위치 열기 버튼) | "BuildToast" | "FarmToast"(앵커 = 건설 열기 버튼). count = 그릴 줄 수, slots = 동시 줄 수 상한(Config.*.Client.MaxVisible),
-- state = liveGroups 의 상태, extraAvoid = 더 피할 안전 영역 좌표 영역(예: 파밍 토스트가 피하는 경보 토스트 줄). 컨트롤러와 HudLayout.collect 가 같은 함수를 부른다.
function HudLayout.toastRows(
	ctx: any,
	group: string,
	screen: Screen,
	isTouch: boolean,
	scale: number,
	state: { Alive: boolean, Seated: boolean, VehicleClass: string?, BuildMode: boolean },
	count: number,
	slots: number,
	extraAvoid: { Rect }?
): { Rect }
	local mods = ctx.Mods
	local inset = HudLayout.topInset(ctx.Hud, isTouch, scale)
	local screenS: Screen = { w = screen.w, h = math.max(0, screen.h - inset) }
	local opens = openRects(ctx, screenS)
	local anchor = if group == "BaseToast" then opens.Spawn else opens.Build
	local avoid = HudLayout.toastAvoid(ctx, screen, isTouch, scale, state)
	if extraAvoid ~= nil then
		for _, rect in extraAvoid do
			table.insert(avoid, rect)
		end
	end
	return mods.BaseUiState.toastRects(ctx.Ui[group], screenS, anchor, count, { Avoid = avoid, Slots = slots })
end

-- 장면 하나의 모든 요소(화면 원점 좌표). 묶음 순서는 groups 와 무관하게 위 배치 순서로 고정한다.
function HudLayout.radarCompassRects(
	cfg: any,
	width: number,
	left: number?,
	right: number?,
	topbarBottom: number?
): (Rect, Rect, Rect)
	local center = width / 2
	local available = 2 * (math.min(center - (left or 0), (right or width) - center) - cfg.Margin)
	local y = 0
	if available < cfg.MinWidth then
		y = topbarBottom or 0
		available = width - 2 * cfg.Margin
	end
	local w = math.max(0, math.min(cfg.Width, available))
	local x = center - w / 2
	local below = y + cfg.Height + cfg.Gap
	return { x = x, y = y, w = w, h = cfg.Height }, { x = x, y = below, w = w, h = cfg.WarningHeight }, {
		x = x,
		y = below,
		w = w,
		h = cfg.CoordinateHeight,
	}
end

function HudLayout.collect(ctx: Context, groups: { string }, screenSpec: ScreenSpec): { Element }
	local want: { [string]: boolean } = {}
	for _, name in groups do
		assert(HudLayout.GROUPS[name] ~= nil, "HudLayout.collect: 모르는 묶음 " .. tostring(name))
		want[name] = true
	end
	local mods = ctx.Mods
	local ui: any = ctx.Ui
	local scale = HudLayout.scaleOf(ctx, screenSpec)
	local screen = HudLayout.virtualScreen(ctx, screenSpec)
	local touch = screenSpec.Touch
	local inset = HudLayout.topInset(ctx.Hud, touch, scale)
	local builder: Builder = { ctx = ctx, screen = screen, touch = touch, inset = inset, elements = {} }

	local screenS: Screen = { w = screen.w, h = math.max(0, screen.h - inset) } -- 안전 영역 ScreenGui 가 보는 화면(위쪽 inset 을 뺀다)
	local others = mods.MapLoadingState.otherHudRects(ui, screenS, ctx.FactionCount, want.MonsterSelectOpen)
	local opens = openRects(ctx, screenS)
	local reserves = reservePairs(ctx)

	-- ① Core
	if want.Core then
		add(builder, "Core", "Points", "Label", others.Points)
		add(builder, "Core", "ShopButton", "Button", others.ShopButton)
		add(builder, "Core", "ClanButton", "Button", others.ClanButton)
		if others.SettingsButton ~= nil then
			add(builder, "Core", "SettingsButton", "Button", others.SettingsButton)
		end
		add(builder, "Core", "ChangeButton", "Button", others.ChangeButton)
	end
	if want.CoreCountdown then
		add(builder, "Core", "Countdown", "Label", others.Countdown)
	end

	-- ② 열기 버튼
	if want.MonsterSelectOpen then
		add(builder, "MonsterSelectOpen", "Open", "Button", opens.Monster)
	end
	if ui.RadarCompass ~= nil and (want.RadarHuman or want.RadarMonster) then
		local group = if want.RadarMonster then "RadarMonster" else "RadarHuman"
		local corner = if touch then ctx.Hud.TopCornerWidthPx else 0
		local compass, warning, coordinates =
			HudLayout.radarCompassRects(ui.RadarCompass, screen.w, corner, screen.w - corner, inset)
		add(builder, group, "Compass", "Label", compass)
		if want.RadarMonster then
			add(builder, group, "RadarWarning", "Label", warning)
		else
			add(builder, group, "Coordinates", "Label", coordinates)
		end
	end
	if want.VehicleSummonOpen then
		add(builder, "VehicleSummonOpen", "Open", "Button", opens.Vehicle)
	end
	if want.SpawnChoiceOpen then
		add(builder, "SpawnChoiceOpen", "Open", "Button", opens.Spawn)
	end
	if want.FarmGarageOpen then
		add(builder, "FarmGarageOpen", "Open", "Button", opens.Vehicle)
	end
	if want.BuildOpen then
		add(builder, "BuildOpen", "Open", "Button", opens.Build)
	end

	-- ③ 장면별 HUD
	if want.Combat then
		local layout, buttons = HudLayout.combatRects(ctx, screen, touch, scale)
		add(builder, "Combat", "Ammo", "Panel", layout.Ammo)
		add(builder, "Combat", "SlotBar", "Button", layout.SlotBar)
		add(builder, "Combat", "ReloadBar", "Bar", layout.ReloadBar)
		add(builder, "Combat", "Crosshair", "Marker", nominalCrosshair(layout.Crosshair, ui.Combat))
		if buttons ~= nil then
			add(builder, "Combat", "Fire", "Button", buttons.Fire)
			add(builder, "Combat", "Reload", "Button", buttons.Reload)
			add(builder, "Combat", "Switch", "Button", buttons.Switch)
		end
	end

	-- 괴수 HUD
	local monster: any = nil
	if want.MonsterHud or want.FlightHud then
		monster = HudLayout.monsterRects(ctx, screen, touch, scale)
	end
	if want.MonsterHud then
		if monster.Attack ~= nil then
			add(builder, "MonsterHud", "Attack", "Button", monster.Attack)
		end
		if monster.Ability and monster.Submerge then
			add(builder, "MonsterHud", "Ability", "Button", monster.Ability)
			add(builder, "MonsterHud", "Submerge", "Button", monster.Submerge)
		end
		add(builder, "MonsterHud", "CooldownBar", "Bar", monster.Bar)
		add(builder, "MonsterHud", "Warning", "Label", monster.Warning)
	end

	if want.FlightHud then
		local layout =
			mods.FlightHudState.layout(ui.FlightHud, screen, reserves, HudLayout.flightAvoid(ctx, screen, touch, scale))
		if touch then
			add(builder, "FlightHud", "Toggle", "Button", layout.Toggle)
			add(builder, "FlightHud", "Up", "Button", layout.Up)
			add(builder, "FlightHud", "Down", "Button", layout.Down)
		end
		add(builder, "FlightHud", "Status", "Label", layout.Status)
	end

	-- 운전·무기·항공·함선
	local stack: any = nil
	if want.VehicleHud or want.VehicleWeaponHud or want.AircraftHud or want.ShipHud then
		stack = HudLayout.vehicleStack(ctx, screen, touch, scale)
	end
	if want.VehicleHud then
		local hudLayout = stack.Hud
		add(builder, "VehicleHud", "Status", "Label", hudLayout.Status)
		if touch then
			add(builder, "VehicleHud", "Exit", "Button", hudLayout.Exit)
		else
			add(builder, "VehicleHud", "Hint", "Label", mods.VehicleUiState.hintRect(ui, hudLayout.Status))
		end
	end
	if want.VehicleWeaponHud then
		local weapon = stack.Weapon
		add(builder, "VehicleWeaponHud", "Ammo", "Panel", weapon.Ammo)
		if not touch then
			add(builder, "VehicleWeaponHud", "Hint", "Label", weapon.Hint)
		end
		add(builder, "VehicleWeaponHud", "LimitLabel", "Label", weapon.LimitLabel)
		add(builder, "VehicleWeaponHud", "ReloadBar", "Bar", weapon.ReloadBar)
		add(builder, "VehicleWeaponHud", "Crosshair", "Marker", nominalCrosshair(weapon.Crosshair, ui.VehicleWeaponHud))
		if touch then
			add(builder, "VehicleWeaponHud", "Fire", "Button", weapon.Fire)
			add(builder, "VehicleWeaponHud", "Reload", "Button", weapon.Reload)
		end
	end
	if want.AircraftHud then
		local layout = mods.AircraftHudState.layout(ui, screen, touch, reserves, stack.UpperAvoid)
		if touch then
			add(builder, "AircraftHud", "Up", "Button", layout.Up)
			add(builder, "AircraftHud", "Down", "Button", layout.Down)
			add(builder, "AircraftHud", "Switch", "Button", layout.Switch)
		end
		add(builder, "AircraftHud", "Status", "Label", layout.Status)
		add(builder, "AircraftHud", "State", "Label", layout.State)
		if not touch then
			add(builder, "AircraftHud", "Hint", "Label", layout.Hint)
		end
	end
	if want.ShipHud then
		local layout = mods.ShipHudState.layout(ui, screen, touch, reserves, stack.UpperAvoid)
		if touch then
			add(builder, "ShipHud", "Switch", "Button", layout.Switch)
		else
			add(builder, "ShipHud", "Hint", "Label", layout.Hint)
		end
	end

	if want.BuildModeBar then
		local rects = HudLayout.buildBarRects(ctx, screen, touch, scale)
		for _, name in { "Rotate", "Place", "Demolish", "Cancel" } do
			add(builder, "BuildModeBar", name, "Button", rects[name])
		end
		add(builder, "BuildModeBar", "Text", "Label", rects.Text)
	end

	-- Reserved(Roblox 기본 UI 추정 영역): 화면 원점 좌표(이름은 reservedRects 참고)
	local reservedNames: { string } = if touch then ctx.Hud.ReservedTouch else ctx.Hud.ReservedPc
	local reservedList = HudLayout.reservedRects(ctx, screen, touch, scale, reservedNames)
	for _, name in reservedNames do
		local rect = reservedList[name]
		if rect ~= nil then
			table.insert(builder.elements, {
				Id = "Reserved." .. name,
				Rect = rect,
				Kind = "Reserved",
				Group = "Reserved",
				Parent = nil,
			})
		end
	end

	-- ④ 유연 배치: 무전 버튼(고정 HUD 만 피해 먼저 놓이는 것 — fixedAvoid 와 같은 자리), 토스트(빈자리 탐색: 이 장면의 상태에서 보이는 HUD 전부와 앞선 토스트를 피한다)
	if want.Radio then
		local radio = HudLayout.radioRect(ctx, screen, touch, scale)
		add(builder, "Radio", "Button", "Button", radio) -- radioRect 는 안전 영역 좌표라 add 가 inset 을 더한다
	end
	local state = {
		Alive = not want.CoreCountdown,
		Seated = want.VehicleHud == true,
		VehicleClass = if want.AircraftHud
			then "Air"
			elseif want.ShipHud then "Ship"
			elseif want.VehicleHud then "Ground"
			else nil,
		BuildMode = want.BuildModeBar == true,
	}
	local shown: { Rect } = {} -- 앞선 토스트 줄(안전 영역 좌표) — 뒤의 토스트가 피한다
	local function toasts(group: string, slots: number)
		if not want[group] then
			return
		end
		local rects = HudLayout.toastRows(ctx, group, screen, touch, scale, state, slots, slots, shown)
		for index, rect in rects do
			add(builder, group, "Row" .. index, "Label", rect)
			table.insert(shown, rect)
		end
	end
	toasts("BaseToast", ctx.ToastSlots.Base)
	toasts("BuildToast", ctx.ToastSlots.Build)
	toasts("FarmToast", ctx.ToastSlots.Farm)

	if want.Boarding and ui.Boarding then
		local avoid = {}
		for _, element in builder.elements do
			table.insert(avoid, element.Rect)
		end
		local empty = { x = 0, y = 0, w = 0, h = 0 }
		for _, role in (if want.VehicleHud then { "Passenger" } else { "Driver", "Passenger" }) do
			local rect =
				mods.RadioUiState.buttonRect(ui.Boarding, screen, touch, avoid, { Jump = empty, Thumbstick = empty })
			add(builder, "Boarding", role, "Button", rect)
			table.insert(avoid, rect)
		end
	end

	if want.Helicopter and touch then
		local avoid = {}
		for _, element in builder.elements do
			table.insert(avoid, element.Rect)
		end
		for name, rect in HudLayout.helicopterSticks(ui, screen, avoid, mods.RadioUiState.buttonRect) do
			add(builder, "Helicopter", name .. "Stick", "Button", rect)
			builder.elements[#builder.elements].Parent = "Reserved."
				.. (if name == "Left" then "Thumbstick" else "Jump")
		end
	end
	-- 새 조작도 기존 HUD와 같은 좌표계로 빈자리를 검색한다.
	local avoid = {}
	for _, element in builder.elements do
		table.insert(avoid, element.Rect)
	end
	local empty = { x = 0, y = 0, w = 0, h = 0 }
	-- kind 를 안 주면 Button(누르는 조작). 글자만 있는 묶음(항공기 경고)은 "Label" 로 넣는다(44px 최소 크기 검사 대상이 아니다).
	local function control(group, name, settings, width, kind)
		local options = {
			PcButtonSize = { width / scale, settings.Height / scale },
			TouchButtonSize = { width / scale, settings.Height / scale },
			ButtonMargin = settings.Margin / scale,
			ScanStep = settings.ScanStep / scale,
			PreferredAnchorPc = settings.Anchor,
			PreferredAnchorTouch = settings.Anchor,
		}
		local rect = mods.RadioUiState.buttonRect(options, screen, touch, avoid, { Jump = empty, Thumbstick = empty })
		add(builder, group, name, kind or "Button", rect)
		table.insert(avoid, rect)
	end
	if want.ClanCoordination and ctx.ClanCoordination then
		local c = ctx.ClanCoordination
		local width = if touch then c.Layout.TouchWidth else c.Layout.Width
		control("ClanCoordination", "Chat", c.Layout, width)
		control("ClanCoordination", "Share", c.Layout, width)
	end
	if want.FirePreparation and ctx.FirePreparation then
		local c = ctx.FirePreparation.Ui
		control("FirePreparation", "Prepare", c, if touch then c.TouchWidth else c.Width)
	end
	if want.GunFreeLook and ctx.GunReticle and touch then
		local c = ctx.GunReticle.Ui -- 터치 전용 버튼(PC 는 우클릭): 빈자리 탐색이 앞선 HUD 와 겹치지 않게 놓는다
		control("GunFreeLook", "FreeLook", c, c.TouchWidth)
	end
	if want.GroundSwitch and ctx.GroundWeaponSwitch and touch then
		local c = ctx.GroundWeaponSwitch.Ui -- 터치 전용 버튼(PC 는 키): 빈자리 탐색이 앞선 HUD 와 겹치지 않게 놓는다(D-401)
		control("GroundSwitch", "Switch", c, c.TouchWidth)
	end
	if want.AircraftFlare and ctx.Flare then
		local c = ctx.Flare.Ui -- PC 는 알약(남은 개수·대기 글자 + 클릭), 터치는 버튼: 같은 요소가 두 환경에서 빈자리를 차지한다
		control("AircraftFlare", "Flare", c, if touch then c.TouchWidth else c.Width)
	end
	if want.AircraftWarning and ctx.AircraftWarning then
		-- 항공기 경고(D-395): 켜진 경고 문구를 한 줄에 모두 보이는 빨간 글자 줄 하나. 입력이 없는 글자라 Label 이고 PC·터치 모두 같은 자리 탐색이다
		local c = ctx.AircraftWarning.Ui
		control("AircraftWarning", "Text", c, c.Width, "Label")
	end
	if want.AirLock and ctx.AirLock then
		-- 공중 표적 유도탄 고정 안내(D-400): 한 줄 글자. 입력이 없는 글자라 Label 이고 PC·터치 모두 같은 자리 탐색이다(항공기 경고 줄 바로 아래가 선호 위치)
		local c = ctx.AirLock.Ui
		control("AirLock", "Text", c, c.Width, "Label")
	end
	return builder.elements
end

-- 모달 패널 영역(Kind "Panel", Group "Modal"): Config.Hud.ModalRowCounts 의 줄 수로 각 panelRect 를 부른다. 겹침 검사 대상이 아니라 화면 안 검사 전용.
function HudLayout.modals(ctx: Context, screenSpec: ScreenSpec): { Element }
	local mods = ctx.Mods
	local ui: any = ctx.Ui
	local screen = HudLayout.virtualScreen(ctx, screenSpec)
	local rows: any = ctx.Hud.ModalRowCounts
	local list: { Element } = {}
	local function push(name: string, rect: Rect)
		table.insert(list, { Id = "Modal." .. name, Rect = clone(rect), Kind = "Panel", Group = "Modal", Parent = nil })
	end
	push("Vehicle", mods.VehicleUiState.panelRect(ui.VehicleSummon, screen, rows.Vehicle))
	push("Spawn", mods.SpawnChoiceUiState.panelRect(ui.SpawnChoice, screen, rows.Spawn))
	push("Farm", mods.FarmUiState.panelRect(ui.FarmGarage, screen, rows.Farm, rows.Mod))
	push("Build", mods.BuildUiState.panelRect(ui.BuildMenu, screen, rows.Build))
	if mods.ModUiState ~= nil then
		push("Mod", mods.ModUiState.panelRect(ui.FarmGarage, ui.ModTab, screen, rows.Mod, rows.Mod))
	end
	push("Monster", mods.MonsterSelectState.panelRect(ui.MonsterSelect, screen, rows.Monster))
	if mods.RefineryUiState ~= nil then
		push("Refinery", mods.RefineryUiState.panelRect(ui.Refinery, screen, rows.Refinery)) -- D-403 정제소 창
	end
	if mods.QualityUiState ~= nil then
		push("Quality", mods.QualityUiState.panelRect(ctx.Quality, screen, rows.Quality))
	end
	return list
end

----------------------------------------------------------------------
-- 재사용(memo): 위 배치 함수들은 같은 (문맥·화면·터치·배율[·슬롯 수])이면 같은 결과다. View 가 relayout 마다·토스트가 떠 있는 동안 매 프레임 부르므로 한 번만 계산하고 복사본을 돌려준다.
-- 문맥(Config) 표가 사라지면 같이 사라진다(약한 키). 결과는 호출자가 고쳐도(예: 목록에 항목 추가) 캐시가 망가지지 않게 깊은 복사본이다.
----------------------------------------------------------------------
local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, child in value do
		copy[key] = deepCopy(child)
	end
	return copy
end

local resultMemo: { [any]: { [string]: any } } = setmetatable({}, { __mode = "k" }) :: any

local function memoize(name: string)
	local original = (HudLayout :: any)[name];
	(HudLayout :: any)[name] = function(
		ctx: any,
		screen: Screen,
		isTouch: boolean,
		scale: number,
		extra: any?,
		...: any
	)
		local key = string.format(
			"%s|%.4f|%.4f|%s|%.5f|%s",
			name,
			screen.w,
			screen.h,
			tostring(isTouch),
			scale,
			tostring(extra)
		)
		local store = resultMemo[ctx]
		if store == nil then
			store = {}
			resultMemo[ctx] = store
		end
		local cached = store[key]
		if cached == nil then
			cached = table.pack(original(ctx, screen, isTouch, scale, extra, ...))
			store[key] = cached
		end
		local first, second = deepCopy(cached[1]), deepCopy(cached[2])
		return first, second
	end
end

for _, name in
	{ "radioRect", "fixedAvoid", "combatRects", "buildBarRects", "monsterRects", "flightAvoid", "vehicleStack" }
do
	memoize(name)
end

return HudLayout
