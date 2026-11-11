--!strict
-- [순수] 차량 무기 HUD 상태와 배치(6b단계 projectile-logic): 보임 판정·무기 이름·탄약 문구·재장전 진행·조준선 벌어짐/한계 표시·버튼 활성·PC 안내·화면 배치(겹침 시험 대상).
-- 계약: docs/stages/stage-6b.md §3.3, 결정 D-150·D-151. 클라이언트 VehicleWeaponController·Ui/VehicleWeaponHudView 가 쓴다.
-- 문자열은 Config.Strings.VehicleWeapon, 수치는 Config.Ui.VehicleWeaponHud(+ 점프·스틱·목록·채팅 추정 영역은 Config.Ui.Combat 의 *Reserve)·Config.VehicleWeapons 를 인자로 받는다.
-- 화면 크기는 "UIScale 적용 전 px"(실제 크기 ÷ Config.Platform 배율) — 다른 View 와 같은 규약. 서버 값은 표시용이다(발사 가능 여부는 서버 WeaponRules 가 다시 판정). 입력 표는 바꾸지 않는다.
-- 설정 오류(Strings 키·Ui 키 누락)는 error, 외부 값(nil·NaN)은 안전하게.
--
-- ■ compute: Visible = (Role == "Driver" 이거나 (Role == "Passenger" 이고 DriverOnly == false)) 이고 WeaponId ~= nil. Visible 이 아니면 나머지는 빈/꺼진 값(문자열 "", 숫자 0, 불리언 false).
--   NameText = Strings.VehicleWeapon.Names[WeaponId](없으면 error — Data 와 Strings 불일치는 설정 실수). AmmoText = format(Strings.VehicleWeapon.Ammo, 반올림 정수 Mag, 반올림 정수 Reserve)(nil·음수·NaN 은 0, 표시 한도 999999).
--   Reloading = ReloadEndsAt ~= nil 이고 ReloadEndsAt > Now. ReloadFraction = Reloading 이면 clamp(1 - (ReloadEndsAt - Now) / ReloadTime, 0, 1), 아니면 0(WeaponCfg.ReloadTime <= 0 이면 1).
--   Empty = Mag <= 0 이고 Reserve <= 0. StatusText = Reloading → Strings.VehicleWeapon.Reloading, Empty → Strings.VehicleWeapon.Empty, 그 밖은 "".
--   AmmoLow = Mag / MagazineSize <= Ui.LowAmmoFraction (Mag <= 0 포함).
--   CrosshairGap = min(Ui.CrosshairMaxGap, Ui.CrosshairGap + max(0, Bloom) × Ui.CrosshairPixelsPerDegree). CrosshairLimited = AimLimited. LimitText = AimLimited 이면 Strings.VehicleWeapon.AimLimit, 아니면 "".
--   FireEnabled = Mag > 0 이고 not Reloading. ReloadEnabled = not Reloading 이고 Mag < MagazineSize 이고 Reserve > 0(서버 WeaponRules.startReload 의 Full/NoReserve 와 같은 뜻).
--   TouchVisible = Visible ∧ IsTouch, HintVisible = Visible ∧ not IsTouch. HintText = format(Strings.VehicleWeapon.HintPc, KeyNames[FireKey] 없으면 FireKey 그대로, KeyNames[ReloadKey] 없으면 ReloadKey 그대로).
--   (Visible 인데 WeaponCfg 가 표가 아니면 설정 실수로 error.)
--
-- ■ layout(uiAll, screen, isTouch, avoid): uiAll = Config.Ui 전체(VehicleWeaponHud·Combat 의 *Reserve 를 읽는다). avoid = 다른 HUD 의 영역 목록(6a 운전 HUD Status·Exit, 열기 버튼, MapLoadingState.otherHudRects 등. nil 이면 없음).
--   반환 { Ammo, Hint, ReloadBar, Crosshair, LimitLabel, Fire, Reload }(Rect). Fire·Reload 는 isTouch 일 때만 의미가 있고 PC 에서는 화면 밖 아닌 임의 자리(예: 0 크기)여도 되지만 키는 항상 있다.
--   - Crosshair = 화면 가운데 (2 × CrosshairMaxGap) 정사각형. ReloadBar = 화면 가운데 아래 ReloadBarOffsetY. LimitLabel = 가운데 + LimitLabelOffset 에 LimitLabelSize.
--   - PC: Ammo = 오른쪽 아래(AmmoPanelMargin), Hint = Ammo 바로 위(HintGap, 오른쪽 맞춤). 좁은 창에서 화면 밖으로 나가면 화면 안으로 민다(가운데 요소와 겹치면 Ammo 왼쪽으로).
--   - 터치: Fire(TouchFireSize)는 점프 영역(Combat.JumpReserve) 바로 왼쪽·아래쪽 여백(TouchMargin)에 맞춘 자리가 기본, Reload(TouchReloadSize)는 Fire 바로 위(TouchGap, 가운데 맞춤)가 기본.
--     기본 자리가 avoid·점프·이동 스틱 영역과 겹치면 점프 영역 중심에 가까운 순으로 격자(8px) 탐색해 겹침이 가장 적은 빈 자리를 찾는다(Fire 먼저, 그다음 Reload). Fire·Reload 는 점프·이동 스틱 영역과 절대 겹치지 않고,
--     서로 겹치지 않으며, 높이·너비 100px 이상(Config 가 작으면 100 으로 키운다), 화면 안. avoid 와의 겹침은 가능한 한 피하되 불가능하면 최소(시험이 알려진 좁은 화면의 허용치를 값으로 고정한다 — 12단계에서 0).
--     Ammo(터치)는 Fire·Reload·avoid·Crosshair 를 피해 가장 덜 겹치는 후보(오른쪽 위 목록 아래 / 버튼 묶음 위 / 버튼 묶음 왼쪽 / 이동 스틱 위)를 쓴다. Hint 는 터치에서 보이지 않지만 키는 있다(Ammo 위).
--   구현 메모: 버튼 후보는 (1) 화면 밖·점프·스틱·먼저 놓은 버튼과의 겹침 → (2) avoid 와의 겹침 → (3) 화면 가운데(조준선·재장전 막대·한계 문구)와의 겹침 → (4) 점프 영역 중심과의 거리 순으로 비교한다.

local VehicleWeaponHudState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }

export type HudInput = {
	Role: string?, -- 내가 앉은 좌석 역할("Driver" | "Passenger"), 차량 좌석이 아니면 nil
	WeaponId: string?, -- 그 차량 슬롯 1 의 무기 ID(무기 없는 차량이면 nil)
	Mag: number?, -- 표시할 탄창 잔량(클라이언트 예측 반영본, 모르면 nil)
	Reserve: number?,
	ReloadEndsAt: number?, -- 재장전 완료 시각(서버 시각), 아니면 nil
	Now: number, -- 서버 시각
	Bloom: number, -- 지금 퍼짐(도). WeaponRules.currentBloom
	AimLimited: boolean, -- 조준 방향이 포탑 한계로 잘렸는가(VehicleWeapon.clampAim 의 Clamped)
	IsTouch: boolean,
	DriverOnly: boolean, -- Config.Projectile.Vehicle.DriverOnly
	WeaponCfg: any?, -- Config.VehicleWeapons[WeaponId] (MagazineSize·ReloadTime 을 읽는다)
	Ui: any, -- Config.Ui.VehicleWeaponHud
	Strings: any, -- Config.Strings
}

export type HudViewModel = {
	Visible: boolean,
	NameText: string,
	AmmoText: string,
	AmmoLow: boolean,
	Reloading: boolean,
	ReloadFraction: number, -- 0~1
	StatusText: string, -- "" | 재장전 중 | 탄약 없음
	CrosshairGap: number, -- px
	CrosshairLimited: boolean,
	LimitText: string,
	FireEnabled: boolean,
	ReloadEnabled: boolean,
	TouchVisible: boolean,
	HintVisible: boolean,
	HintText: string,
}

export type HudLayout = {
	Ammo: Rect,
	Hint: Rect,
	ReloadBar: Rect,
	Crosshair: Rect,
	LimitLabel: Rect,
	Fire: Rect,
	Reload: Rect,
}

-- 탄약 표시 한도(자릿수 폭주 방지) — 표시 전용 상수(사양 문구에 없는 계산 안전장치)
local MAX_DISPLAY = 999999
-- 터치 버튼 최소 크기(px) — 사양: 터치 친화(높이·너비 100px 이상)
local MIN_TOUCH_SIZE = 44 -- 12단계: 100 → 44(Config.Hud.MinButtonPx 와 같은 값. 버튼 크기 하한 — 작은 휴대폰 화면에 들어가게)
-- 격자 탐색 간격(px): 빈 자리를 찾는 배치 해상도(게임플레이 수치가 아니라 계산 정밀도)
local SCAN_STEP = 8
-- "반드시 피할" 겹침(화면 밖·자기들끼리)에 곱하는 가중치(알고리즘 상수)
local HARD_WEIGHT = 1000

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- nil·NaN·음수 = 0, +무한대 = 표시 한도로 정리한 수(논리 판정·표시용)
local function cleanAmount(value: any): number
	if value == math.huge then
		return MAX_DISPLAY
	end
	if not isFinite(value) then
		return 0
	end
	return math.min(MAX_DISPLAY, math.max(0, value))
end

-- 표시용 정수(반올림, 상한 MAX_DISPLAY)
local function displayInt(value: number): number
	return math.min(MAX_DISPLAY, math.floor(value + 0.5))
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error(where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function pairOf(tbl: any, key: string, where: string): (number, number)
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error(where .. "." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

local function stringOf(tbl: any, key: string, where: string): string
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "string" then
		error(where .. "." .. key .. " 는 문자열이어야 한다", 3)
	end
	return value
end

local BLANK: HudViewModel = {
	Visible = false,
	NameText = "",
	AmmoText = "",
	AmmoLow = false,
	Reloading = false,
	ReloadFraction = 0,
	StatusText = "",
	CrosshairGap = 0,
	CrosshairLimited = false,
	LimitText = "",
	FireEnabled = false,
	ReloadEnabled = false,
	TouchVisible = false,
	HintVisible = false,
	HintText = "",
}

function VehicleWeaponHudState.compute(input: HudInput): HudViewModel
	local role = input.Role
	local seated = role == "Driver" or (role == "Passenger" and input.DriverOnly == false)
	local weaponId = input.WeaponId
	if not seated or weaponId == nil then
		return table.clone(BLANK)
	end

	local strings = input.Strings and input.Strings.VehicleWeapon
	if type(strings) ~= "table" then
		error("VehicleWeaponHudState.compute: Strings.VehicleWeapon 이 없다")
	end
	local names = strings.Names
	local name = if type(names) == "table" then names[weaponId] else nil
	if type(name) ~= "string" then
		error("VehicleWeaponHudState.compute: Strings.VehicleWeapon.Names 에 무기 ID 가 없다: " .. weaponId)
	end
	local cfg = input.WeaponCfg
	if type(cfg) ~= "table" then
		error("VehicleWeaponHudState.compute: WeaponCfg 가 표가 아니다: " .. weaponId)
	end
	local ui = input.Ui
	local magazineSize = numberOf(cfg, "MagazineSize", "WeaponCfg")
	local reloadTime = numberOf(cfg, "ReloadTime", "WeaponCfg")
	local lowFraction = numberOf(ui, "LowAmmoFraction", "Ui")
	local crosshairGap = numberOf(ui, "CrosshairGap", "Ui")
	local crosshairMax = numberOf(ui, "CrosshairMaxGap", "Ui")
	local pixelsPerDegree = numberOf(ui, "CrosshairPixelsPerDegree", "Ui")
	local ammoFormat = stringOf(strings, "Ammo", "Strings.VehicleWeapon")
	local reloadingText = stringOf(strings, "Reloading", "Strings.VehicleWeapon")
	local emptyText = stringOf(strings, "Empty", "Strings.VehicleWeapon")
	local limitText = stringOf(strings, "AimLimit", "Strings.VehicleWeapon")
	local hintFormat = stringOf(strings, "HintPc", "Strings.VehicleWeapon")
	local fireKey = stringOf(strings, "FireKey", "Strings.VehicleWeapon")
	local reloadKey = stringOf(strings, "ReloadKey", "Strings.VehicleWeapon")
	local keyNames = strings.KeyNames
	if type(keyNames) ~= "table" then
		error("VehicleWeaponHudState.compute: Strings.VehicleWeapon.KeyNames 가 표가 아니다")
	end

	local mag = cleanAmount(input.Mag)
	local reserve = cleanAmount(input.Reserve)
	local now = input.Now
	local endsAt = input.ReloadEndsAt
	local reloading = isFinite(endsAt) and isFinite(now) and (endsAt :: number) > now
	local fraction = 0
	if reloading then
		fraction = if reloadTime <= 0 then 1 else math.clamp(1 - ((endsAt :: number) - now) / reloadTime, 0, 1)
	end
	local empty = mag <= 0 and reserve <= 0
	local status = ""
	if reloading then
		status = reloadingText
	elseif empty then
		status = emptyText
	end
	local limited = input.AimLimited == true
	local bloom = if isFinite(input.Bloom) then math.max(0, input.Bloom) else 0
	local fireLabel = if type(keyNames[fireKey]) == "string" then keyNames[fireKey] else fireKey
	local reloadLabel = if type(keyNames[reloadKey]) == "string" then keyNames[reloadKey] else reloadKey
	local touch = input.IsTouch == true

	return {
		Visible = true,
		NameText = name,
		AmmoText = string.format(ammoFormat, displayInt(mag), displayInt(reserve)),
		AmmoLow = mag / math.max(magazineSize, 1e-9) <= lowFraction,
		Reloading = reloading,
		ReloadFraction = fraction,
		StatusText = status,
		CrosshairGap = math.min(crosshairMax, crosshairGap + bloom * pixelsPerDegree),
		CrosshairLimited = limited,
		LimitText = if limited then limitText else "",
		FireEnabled = mag > 0 and not reloading,
		ReloadEnabled = not reloading and mag < magazineSize and reserve > 0,
		TouchVisible = touch,
		HintVisible = not touch,
		HintText = string.format(hintFormat, fireLabel, reloadLabel),
	}
end

----------------------------------------------------------------------
-- 배치
----------------------------------------------------------------------
local function rect(x: number, y: number, w: number, h: number): Rect
	return { x = x, y = y, w = w, h = h }
end

-- 두 영역이 넓이 > 0 으로 겹치는가(닿기만 하면 false). 시험·배치 공용
function VehicleWeaponHudState.overlaps(a: Rect, b: Rect): boolean
	if a.w <= 0 or a.h <= 0 or b.w <= 0 or b.h <= 0 then
		return false
	end
	return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

local function overlapArea(a: Rect, b: Rect): number
	local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	if width <= 0 or height <= 0 then
		return 0
	end
	return width * height
end

-- 화면 안으로 민다(사각형이 화면보다 크면 왼쪽·위쪽 기준)
local function clampInto(r: Rect, screen: Screen): Rect
	return rect(math.max(0, math.min(r.x, screen.w - r.w)), math.max(0, math.min(r.y, screen.h - r.h)), r.w, r.h)
end

local function sumOverlap(candidate: Rect, others: { Rect }): number
	local total = 0
	for _, other in others do
		total += overlapArea(candidate, other)
	end
	return total
end

-- 격자 좌표(0 부터 SCAN_STEP 간격 + 끝 좌표)
local function gridAxis(limit: number): { number }
	local axis: { number } = {}
	local value = 0
	while value <= limit do
		table.insert(axis, value)
		value += SCAN_STEP
	end
	if axis[#axis] ~= limit then
		table.insert(axis, limit)
	end
	return axis
end

type Score = { Hard: number, Avoid: number, Center: number, Distance: number }

-- a 가 b 보다 나쁜가 아닌가(엄격히 더 좋으면 true). 사전식: Hard → Avoid → Center → Distance
local function betterScore(a: Score, b: Score): boolean
	if a.Hard ~= b.Hard then
		return a.Hard < b.Hard
	end
	if a.Avoid ~= b.Avoid then
		return a.Avoid < b.Avoid
	end
	if a.Center ~= b.Center then
		return a.Center < b.Center
	end
	return a.Distance < b.Distance
end

-- 터치 버튼 하나의 자리. preferred 가 완벽(겹침 0)이면 그대로, 아니면 격자 전체를 훑어 가장 나은 자리를 고른다(같으면 선호 자리 → 점프 중심에 가까운 자리).
local function placeButton(
	preferred: Rect,
	screen: Screen,
	fixed: { Rect }, -- 점프·이동 스틱·먼저 놓은 버튼: 절대 겹치면 안 된다
	avoid: { Rect },
	center: { Rect },
	jump: Rect
): Rect
	local width, height = preferred.w, preferred.h
	local screenRect = rect(0, 0, screen.w, screen.h)
	local jumpX, jumpY = jump.x + jump.w / 2, jump.y + jump.h / 2
	local function scoreOf(candidate: Rect): Score
		local dx, dy = candidate.x + width / 2 - jumpX, candidate.y + height / 2 - jumpY
		return {
			Hard = width * height - overlapArea(candidate, screenRect) + sumOverlap(candidate, fixed),
			Avoid = sumOverlap(candidate, avoid),
			Center = sumOverlap(candidate, center),
			Distance = dx * dx + dy * dy,
		}
	end

	local start = clampInto(preferred, screen)
	local best, bestScore = start, scoreOf(start)
	if bestScore.Hard <= 0 and bestScore.Avoid <= 0 and bestScore.Center <= 0 then
		return start
	end
	for _, y in gridAxis(math.max(0, screen.h - height)) do
		for _, x in gridAxis(math.max(0, screen.w - width)) do
			local candidate = rect(x, y, width, height)
			local score = scoreOf(candidate)
			if betterScore(score, bestScore) then
				best, bestScore = candidate, score
			end
		end
	end
	return best
end

function VehicleWeaponHudState.layout(uiAll: any, screen: Screen, isTouch: boolean, avoid: { Rect }?): HudLayout
	local ui = if type(uiAll) == "table" then uiAll.VehicleWeaponHud else nil
	local combat = if type(uiAll) == "table" then uiAll.Combat else nil
	if type(ui) ~= "table" or type(combat) ~= "table" then
		error("VehicleWeaponHudState.layout: Config.Ui 에 VehicleWeaponHud·Combat 이 있어야 한다")
	end
	local where = "Ui.VehicleWeaponHud"
	local ammoW, ammoH = pairOf(ui, "AmmoPanelSize", where)
	local ammoMargin = numberOf(ui, "AmmoPanelMargin", where)
	local barW, barH = pairOf(ui, "ReloadBarSize", where)
	local barOffsetY = numberOf(ui, "ReloadBarOffsetY", where)
	local limitOffsetX, limitOffsetY = pairOf(ui, "LimitLabelOffset", where)
	local limitW, limitH = pairOf(ui, "LimitLabelSize", where)
	local hintW, hintH = pairOf(ui, "HintSize", where)
	local hintGap = numberOf(ui, "HintGap", where)
	local maxGap = numberOf(ui, "CrosshairMaxGap", where)
	local fireW, fireH = pairOf(ui, "TouchFireSize", where)
	local reloadW, reloadH = pairOf(ui, "TouchReloadSize", where)
	local margin = numberOf(ui, "TouchMargin", where)
	local gap = numberOf(ui, "TouchGap", where)
	local jumpW, jumpH = pairOf(combat, "JumpReserve", "Ui.Combat")
	local stickW, stickH = pairOf(combat, "ThumbstickReserve", "Ui.Combat")
	local listW, listH = pairOf(combat, "PlayerListReserve", "Ui.Combat")
	local chatW, chatH = pairOf(combat, "ChatReserve", "Ui.Combat")
	fireW, fireH = math.max(fireW, MIN_TOUCH_SIZE), math.max(fireH, MIN_TOUCH_SIZE)
	reloadW, reloadH = math.max(reloadW, MIN_TOUCH_SIZE), math.max(reloadH, MIN_TOUCH_SIZE)

	local centerX, centerY = screen.w / 2, screen.h / 2
	local crosshair = rect(centerX - maxGap, centerY - maxGap, 2 * maxGap, 2 * maxGap)
	local reloadBar = rect((screen.w - barW) / 2, centerY + barOffsetY - barH / 2, barW, barH)
	local limitLabel = rect(centerX + limitOffsetX, centerY + limitOffsetY, limitW, limitH)

	-- Ammo 바로 위(오른쪽 맞춤)에 안내 알약
	-- (조준선·재장전 막대·한계 문구와 겹치면 탄약 패널 왼쪽(아래 맞춤)으로 옮긴다 — 낮은 화면 대비)
	local function hintFor(ammo: Rect): Rect
		local above = clampInto(rect(ammo.x + ammo.w - hintW, ammo.y - hintGap - hintH, hintW, hintH), screen)
		local blockers: { Rect } = { crosshair, reloadBar, limitLabel }
		if sumOverlap(above, blockers) <= 0 then
			return above
		end
		local beside = clampInto(rect(ammo.x - hintGap - hintW, ammo.y + ammo.h - hintH, hintW, hintH), screen)
		if sumOverlap(beside, blockers) < sumOverlap(above, blockers) and overlapArea(beside, ammo) <= 0 then
			return beside
		end
		return above
	end

	if not isTouch then
		local ammo = clampInto(rect(screen.w - ammoMargin - ammoW, screen.h - ammoMargin - ammoH, ammoW, ammoH), screen)
		return {
			Ammo = ammo,
			Hint = hintFor(ammo),
			ReloadBar = reloadBar,
			Crosshair = crosshair,
			LimitLabel = limitLabel,
			Fire = rect(0, 0, 0, 0),
			Reload = rect(0, 0, 0, 0),
		}
	end

	local jump = rect(screen.w - jumpW, screen.h - jumpH, jumpW, jumpH)
	local stick = rect(0, screen.h - stickH, stickW, stickH)
	local playerList = rect(screen.w - listW, 0, listW, listH)
	local chat = rect(0, 0, chatW, chatH)
	local avoidList: { Rect } = avoid or {}
	local centerRects: { Rect } = { crosshair, reloadBar, limitLabel }

	-- 기본 자리: Fire = 점프 영역 바로 왼쪽·아래쪽 여백, Reload = Fire 바로 위(가운데 맞춤)
	local fireDefault = rect(jump.x - gap - fireW, screen.h - margin - fireH, fireW, fireH)
	local reloadDefault = rect(fireDefault.x + (fireW - reloadW) / 2, fireDefault.y - gap - reloadH, reloadW, reloadH)
	local fixed: { Rect } = { jump, stick }
	local function placeFire(extraFixed: { Rect }, preferred: Rect): Rect
		local blockers = table.clone(fixed)
		table.move(extraFixed, 1, #extraFixed, #blockers + 1, blockers)
		return placeButton(preferred, screen, blockers, avoidList, centerRects, jump)
	end
	-- 두 버튼 묶음의 나쁜 정도(avoid 겹침 → 가운데 겹침). 점프·스틱·서로의 겹침은 placeButton 이 이미 막는다
	local function pairCost(a: Rect, b: Rect): (number, number)
		return sumOverlap(a, avoidList) + sumOverlap(b, avoidList),
			sumOverlap(a, centerRects) + sumOverlap(b, centerRects)
	end

	-- 순서 두 가지(Fire 먼저 / Reload 먼저)를 다 해 보고 더 덜 겹치는 쪽(같으면 Fire 먼저)을 쓴다 — 먼저 놓는 버튼이 좋은 자리를 가져가기 때문
	local fire = placeFire({}, fireDefault)
	local reload = placeFire({ fire }, rect(fire.x + (fireW - reloadW) / 2, fire.y - gap - reloadH, reloadW, reloadH))
	local bestAvoid, bestCenter = pairCost(fire, reload)
	if bestAvoid > 0 or bestCenter > 0 then
		local reload2 = placeFire({}, reloadDefault)
		local fire2 = placeFire({ reload2 }, fireDefault)
		local avoid2, center2 = pairCost(fire2, reload2)
		if avoid2 < bestAvoid or (avoid2 == bestAvoid and center2 < bestCenter) then
			fire, reload = fire2, reload2
		end
	end

	-- Ammo(터치): 후보 중 Fire·Reload(반드시)·avoid·조준선·기본 UI 추정 영역과 가장 덜 겹치는 것
	local clusterTop = math.min(fire.y, reload.y)
	local clusterLeft = math.min(fire.x, reload.x)
	local clusterRight = math.max(fire.x + fire.w, reload.x + reload.w)
	local own: { Rect } = { fire, reload }
	local soft: { Rect } = { jump, stick, playerList, chat, crosshair, reloadBar, limitLabel }
	for _, other in avoidList do
		table.insert(soft, other)
	end
	local screenRect = rect(0, 0, screen.w, screen.h)
	local function ammoPenalty(candidate: Rect): number
		local hard = candidate.w * candidate.h - overlapArea(candidate, screenRect) + sumOverlap(candidate, own)
		return HARD_WEIGHT * hard + sumOverlap(candidate, soft)
	end
	local preferred: { Rect } = {
		clampInto(rect(screen.w - ammoMargin - ammoW, listH + gap, ammoW, ammoH), screen), -- 오른쪽 위(플레이어 목록 아래)
		clampInto(rect(clusterRight - ammoW, clusterTop - gap - ammoH, ammoW, ammoH), screen), -- 버튼 묶음 위
		clampInto(rect(clusterLeft - gap - ammoW, screen.h - ammoMargin - ammoH, ammoW, ammoH), screen), -- 버튼 묶음 왼쪽
		clampInto(rect(ammoMargin, stick.y - gap - ammoH, ammoW, ammoH), screen), -- 이동 스틱 위
	}
	local ammo = preferred[1]
	local ammoScore = ammoPenalty(ammo)
	for index = 2, #preferred do
		local score = ammoPenalty(preferred[index])
		if score < ammoScore then
			ammo, ammoScore = preferred[index], score
		end
	end
	if ammoScore > 0 then
		-- 후보가 다 겹치면 화면 가장자리에 가까운 순으로 격자 탐색(같으면 위 → 왼쪽)
		local maxX, maxY = math.max(0, screen.w - ammoW), math.max(0, screen.h - ammoH)
		local bestEdge = math.huge
		local scanned = false
		for _, y in gridAxis(maxY) do
			for _, x in gridAxis(maxX) do
				local candidate = rect(x, y, ammoW, ammoH)
				local score = ammoPenalty(candidate)
				local edge = math.min(x, y, maxX - x, maxY - y)
				if score < ammoScore or (scanned and score == ammoScore and edge < bestEdge) then
					ammo, ammoScore, bestEdge, scanned = candidate, score, edge, true
				end
			end
		end
	end

	return {
		Ammo = ammo,
		Hint = hintFor(ammo),
		ReloadBar = reloadBar,
		Crosshair = crosshair,
		LimitLabel = limitLabel,
		Fire = fire,
		Reload = reload,
	}
end

return VehicleWeaponHudState
