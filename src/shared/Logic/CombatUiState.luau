--!strict
-- [순수] 전투 HUD 상태·배치 계산(4단계 combat-client). 계약: docs/stages/stage-4.md §3.5.
-- 컨트롤러가 서버 스냅샷(+ 예측 정정)·시각·히트 마커를 입력으로 넘기면 무엇을 보일지(ViewModel)와 어디에 둘지(layout)를 돌려준다. View(Ui/CombatHudView)는 그리기만 한다.
-- 화면 크기는 "UIScale 적용 전 px"(실제 크기 / Config.Platform 배율) — 다른 View 와 같은 규약. 이 모듈은 Roblox 를 모르고 require 도 없다(설정·문구·레지스트리는 인자).
--
-- ■ 탄약 예측 정정: 서버 스냅샷의 Mag 는 서버가 이미 처리한 발사만 반영한다. 클라이언트는 보낸 발사 중 서버가 아직 처리 확인(Snapshot.LastFireSeq)하지 않은 개수(PendingShots)를
--   displayMag(serverMag, pending) = max(0, serverMag - pending) 로 빼서 보인다. 서버가 거절한 발사도 LastFireSeq 가 올라가므로(서버는 형식이 올바른 seq 를 항상 소비한다) 자연히 정정된다.
-- ■ compute 해석:
--   Visible = Alive 이고 Snapshot 이 있다(무기가 없어도 보인다 — NoWeapon 문구). Alive == false 면 전부 숨김.
--   HasWeapon = Snapshot.Equipped 의 슬롯이 있다. WeaponName = strings.Items[registry.Info[id].StringKey].Name, 없으면 strings.Combat.NoWeapon.
--   AmmoText = string.format(strings.Combat.Ammo, displayMag, Reserve). AmmoLow = displayMag <= MagazineSize × ui.LowAmmoFraction. AmmoEmpty = displayMag == 0 and Reserve == 0.
--   Hint = AmmoEmpty 이면 strings.Combat.EmptyHint, 재장전 중이면 strings.Combat.Reloading, PC 에서 displayMag == 0 and Reserve > 0 이면 strings.Combat.ReloadHint, 아니면 nil.
--   Reloading = 장착 슬롯의 ReloadEndsAt ~= nil and Now < ReloadEndsAt. ReloadFraction = 1 - (ReloadEndsAt - Now)/weapons[id].ReloadTime 를 0~1 로 자른다(아니면 0).
--   Slots = 슬롯 번호 1..#Snapshot.Slots 의 행(Label = string.format(strings.Combat.SlotLabel, 번호), Equipped, Empty = false, Farmed = Source == "Farmed"). 빈 칸은 만들지 않는다.
--   Marker: Input.Hit 가 있고 Now - Hit.At < 종류별 시간(combat.Client.HitMarkerLifetime / HeadHitMarkerLifetime / KillMarkerLifetime)이면 Visible, Alpha = 1 - 경과/시간.
--   FireEnabled = Visible and HasWeapon and not Reloading and displayMag > 0. ReloadEnabled = HasWeapon and not Reloading and displayMag < MagazineSize and Reserve > 0. SwitchEnabled = #Slots >= 2.
--   CrosshairGap = min(ui.CrosshairMaxGap, ui.CrosshairGap + Input.Spread × ui.CrosshairPixelsPerDegree).
-- ■ 배치(Rect = { x, y, w, h } 왼쪽 위 기준 px):
--   touchLayout(ui, screen, avoid?): Fire·Reload·Switch 세 버튼(avoid = 다른 단계 HUD 영역 목록. 있으면 그 자리·이동 스틱·점프를 덜 가리는 배치를 찾는다). 기본 배치 = Fire 는 점프 영역(JumpReserve) 왼쪽 옆 아래, Reload 는 점프 영역 위, Switch 는 Fire 위(초기 값은 Config.Ui.Combat, 시험을 통과하도록 조정 가능).
--   hudLayout(ui, screen, isTouch, slotCount, avoid?): Ammo(탄약 패널), SlotBar(슬롯 줄 전체), ReloadBar(조준선 아래 막대), Crosshair(가운데 정사각형, 한 변 = 2 × CrosshairMaxGap).
--   reservedRects(ui, screen): Roblox 기본 UI 추정 영역 { Jump, Thumbstick, PlayerList, Chat }.
--   overlaps(a, b): 두 Rect 가 면적으로 겹치면 true(맞닿기만 하면 false).
-- ■ 겹침 시험이 보장할 것(스펙은 combat-client 가 쓴다): 여러 화면 크기(360x640, 667x375, 844x390, 932x430, 1280x720, 800x600, 1920x1080)에서
--   터치 버튼들·탄약 패널·슬롯 바는 서로, 그리고 reservedRects 와 겹치지 않고, 3b MapLoadingState.otherHudRects 의 위쪽 가운데 버튼/카운트다운(ChangeButton, Countdown)과 왼쪽 가운데
--   포인트·상점·클랜 버튼(Points, ShopButton, ClanButton)과도 겹치지 않으며 모두 화면 안에 있다(PC 는 터치 버튼 제외).

local CombatUiState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }

export type SlotView = { WeaponId: string, Source: string, Mag: number, Reserve: number, ReloadEndsAt: number? }
export type Snapshot = { Seq: number, LastFireSeq: number, Equipped: number?, Slots: { SlotView } }
export type HitMarker = { At: number, Kind: string } -- Kind: "Hit" | "Head" | "Kill"

export type Context = {
	Ui: any, -- Config.Ui.Combat
	Combat: any, -- Config.Combat
	Weapons: any, -- Config.Weapons
	Registry: any, -- Data/Weapons (Info[id].StringKey)
	Strings: any, -- Config.Strings (Items, Combat)
}

export type Input = {
	Snapshot: Snapshot?,
	PendingShots: number, -- 아직 서버 확인이 없는 발사 수(0 이상)
	Alive: boolean,
	Now: number, -- 서버 시각(workspace:GetServerTimeNow())
	Hit: HitMarker?,
	Mobile: boolean,
	Spread: number, -- 클라이언트 추정 현재 퍼짐(도, WeaponRules.currentBloom + Ballistics.currentSpread)
}

export type SlotRow = { Index: number, Label: string, Name: string, Equipped: boolean, Empty: boolean, Farmed: boolean }

export type ViewModel = {
	Visible: boolean,
	HasWeapon: boolean,
	WeaponName: string,
	AmmoText: string,
	AmmoLow: boolean,
	AmmoEmpty: boolean,
	Hint: string?,
	Reloading: boolean,
	ReloadFraction: number,
	Slots: { SlotRow },
	MarkerVisible: boolean,
	MarkerKind: string,
	MarkerAlpha: number,
	CrosshairGap: number,
	FireEnabled: boolean,
	ReloadEnabled: boolean,
	SwitchEnabled: boolean,
}

-- 숫자이고 NaN·±무한대가 아닌가
local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 0 이상의 유한한 수만 통과(아니면 0)
local function nonNegative(value: any): number
	if isFinite(value) and value > 0 then
		return value
	end
	return 0
end

-- 설정 표에서 { 너비, 높이 } 쌍을 꺼낸다(설정 실수는 error).
local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("CombatUiState: Config.Ui.Combat." .. key .. " 는 { 너비, 높이 } 여야 한다")
	end
	return value[1], value[2]
end

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	if not isFinite(value) then
		error("CombatUiState: Config.Ui.Combat." .. key .. " 는 유한한 수여야 한다")
	end
	return value
end

-- 서버 스냅샷의 탄창 잔량에서 아직 서버가 확인하지 않은 발사 수를 뺀 표시용 값(0 미만으로 내려가지 않는다).
function CombatUiState.displayMag(serverMag: number, pendingShots: number): number
	return math.max(0, nonNegative(serverMag) - nonNegative(pendingShots))
end

-- 무기 ID 의 표시 이름(문구표에 없으면 nil).
local function itemName(ctx: Context, weaponId: string): string?
	local info = ctx.Registry.Info[weaponId]
	if info == nil then
		return nil
	end
	local item = ctx.Strings.Items[info.StringKey]
	if item == nil then
		return nil
	end
	return item.Name
end

-- 히트 마커 종류별 표시 시간(초). 모르는 종류는 nil.
local function markerLifetime(combat: any, kind: string): number?
	local client = combat.Client
	if kind == "Hit" then
		return client.HitMarkerLifetime
	elseif kind == "Head" then
		return client.HeadHitMarkerLifetime
	elseif kind == "Kill" then
		return client.KillMarkerLifetime
	end
	return nil
end

function CombatUiState.compute(ctx: Context, input: Input): ViewModel
	local ui = ctx.Ui
	local combatStrings = ctx.Strings.Combat
	local snapshot = input.Snapshot
	local visible = input.Alive == true and snapshot ~= nil
	local pending = nonNegative(input.PendingShots)

	local view: ViewModel = {
		Visible = visible,
		HasWeapon = false,
		WeaponName = combatStrings.NoWeapon,
		AmmoText = "",
		AmmoLow = false,
		AmmoEmpty = false,
		Hint = nil,
		Reloading = false,
		ReloadFraction = 0,
		Slots = {},
		MarkerVisible = false,
		MarkerKind = "Hit",
		MarkerAlpha = 0,
		CrosshairGap = math.min(
			ui.CrosshairMaxGap,
			ui.CrosshairGap + nonNegative(input.Spread) * ui.CrosshairPixelsPerDegree
		),
		FireEnabled = false,
		ReloadEnabled = false,
		SwitchEnabled = false,
	}
	if not visible or snapshot == nil then
		return view
	end

	-- 슬롯 줄(빈 칸은 만들지 않는다)
	for index, slot in snapshot.Slots do
		table.insert(view.Slots, {
			Index = index,
			Label = string.format(combatStrings.SlotLabel, index),
			Name = itemName(ctx, slot.WeaponId) or slot.WeaponId,
			Equipped = index == snapshot.Equipped,
			Empty = false,
			Farmed = slot.Source == "Farmed",
		})
	end
	view.SwitchEnabled = #view.Slots >= 2

	-- 히트 마커(수명 안일 때만)
	local hit = input.Hit
	if hit ~= nil and isFinite(input.Now) and isFinite(hit.At) then
		local lifetime = markerLifetime(ctx.Combat, hit.Kind)
		if lifetime ~= nil and lifetime > 0 then
			local elapsed = math.max(0, input.Now - hit.At)
			if elapsed < lifetime then
				view.MarkerVisible = true
				view.MarkerKind = hit.Kind
				view.MarkerAlpha = 1 - elapsed / lifetime
			end
		end
	end

	-- 장착 무기
	local equippedIndex = snapshot.Equipped
	local slot = if equippedIndex ~= nil then snapshot.Slots[equippedIndex] else nil
	if slot == nil then
		return view
	end
	local weapon = ctx.Weapons[slot.WeaponId]
	local magazineSize = if weapon ~= nil then weapon.MagazineSize else slot.Mag -- 모르는 무기: 경고·재장전 판정만 포기

	local mag = CombatUiState.displayMag(slot.Mag, pending)
	local reserve = slot.Reserve
	local endsAt = slot.ReloadEndsAt
	local reloading = endsAt ~= nil and isFinite(input.Now) and input.Now < endsAt

	view.HasWeapon = true
	view.WeaponName = itemName(ctx, slot.WeaponId) or combatStrings.NoWeapon
	view.AmmoText = string.format(combatStrings.Ammo, mag, reserve)
	view.AmmoLow = mag <= magazineSize * ui.LowAmmoFraction
	view.AmmoEmpty = mag == 0 and reserve == 0
	view.Reloading = reloading
	if reloading and endsAt ~= nil and weapon ~= nil and weapon.ReloadTime > 0 then
		view.ReloadFraction = math.clamp(1 - (endsAt - input.Now) / weapon.ReloadTime, 0, 1)
	end

	if view.AmmoEmpty then
		view.Hint = combatStrings.EmptyHint
	elseif reloading then
		view.Hint = combatStrings.Reloading
	elseif not input.Mobile and mag == 0 and reserve > 0 then
		view.Hint = combatStrings.ReloadHint
	end

	view.FireEnabled = not reloading and mag > 0
	view.ReloadEnabled = not reloading and mag < magazineSize and reserve > 0
	return view
end

-- 다음/이전 슬롯 번호(휠·교체 버튼). direction 은 +1 / -1 (그 밖은 부호만 본다, 0·NaN 은 nil). 슬롯이 2 개 미만이거나 Snapshot 이 없으면 nil. 끝에서 돌아온다.
function CombatUiState.nextSlot(snapshot: Snapshot?, direction: number): number?
	if snapshot == nil or #snapshot.Slots < 2 or not isFinite(direction) or direction == 0 then
		return nil
	end
	local count = #snapshot.Slots
	local step = if direction > 0 then 1 else -1
	local current = snapshot.Equipped
	if current == nil then
		return if step > 0 then 1 else count
	end
	return (current - 1 + step) % count + 1
end

local function rect(x: number, y: number, w: number, h: number): Rect
	return { x = x, y = y, w = w, h = h }
end

-- 두 Rect 가 면적으로 겹치면 true(맞닿기만 하면 false, 너비나 높이가 0 이하인 사각형은 면적이 없어 겹치지 않는다).
function CombatUiState.overlaps(a: Rect, b: Rect): boolean
	if a.w <= 0 or a.h <= 0 or b.w <= 0 or b.h <= 0 then
		return false
	end
	return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

-- 겹친 면적(px²). 겹치지 않으면 0.
local function overlapArea(a: Rect, b: Rect): number
	local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	if width <= 0 or height <= 0 then
		return 0
	end
	return width * height
end

-- "반드시 피할" 겹침(자기들끼리·화면 밖)에 곱하는 가중치. Roblox 기본 UI 추정 영역과의 겹침(가중치 1)보다 훨씬 나쁘게 본다(알고리즘 상수).
local HARD_WEIGHT = 1000

-- 눌러서 쓰는 다른 UI(상점·클랜 열기 버튼, 이동 스틱, 점프)를 가리는 겹침에 곱하는 가중치. 가리기만 하는 것(채팅·목록·조준선)보다 나쁘게 본다(알고리즘 상수).
local CRITICAL_WEIGHT = 10

-- 배치 후보의 나쁜 정도(0 이면 완벽) = HARD_WEIGHT × (화면 밖으로 나간 면적 + own 과 겹친 면적) + CRITICAL_WEIGHT × (critical 과 겹친 면적) + soft 와 겹친 면적.
-- own = 전투 HUD 자기 요소들, critical = 눌러서 쓰는 다른 UI(없을 수 있다), soft = Roblox 기본 UI 추정 영역·조준선.
local function penalty(candidate: Rect, own: { Rect }, soft: { Rect }, screen: Screen, critical: { Rect }?): number
	local hard = candidate.w * candidate.h - overlapArea(candidate, rect(0, 0, screen.w, screen.h))
	for _, blocker in own do
		hard += overlapArea(candidate, blocker)
	end
	local light = 0
	for _, blocker in soft do
		light += overlapArea(candidate, blocker)
	end
	if critical ~= nil then
		for _, blocker in critical do
			light += CRITICAL_WEIGHT * overlapArea(candidate, blocker)
		end
	end
	return HARD_WEIGHT * hard + light
end

-- 화면 안으로 밀어 넣는다(사각형이 화면보다 크면 왼쪽·위쪽 기준).
local function clampInto(r: Rect, screen: Screen): Rect
	return rect(math.max(0, math.min(r.x, screen.w - r.w)), math.max(0, math.min(r.y, screen.h - r.h)), r.w, r.h)
end

-- 격자 탐색 간격(px): 화면 가장자리에서 가까운 순으로 빈 자리를 찾는 배치 해상도(게임플레이 수치가 아니라 계산 정밀도)
local SCAN_STEP = 8

-- 선호 후보 뒤에 붙이는 "빈 자리 탐색" 후보: 크기 w×h 를 화면 안 격자 위에 놓은 모든 위치, 가장자리에 가까운 순(같으면 위 → 왼쪽).
local function withScan(preferred: { Rect }, w: number, h: number, screen: Screen): { Rect }
	local scanned: { { Rect: Rect, Edge: number } } = {}
	local maxX = math.max(0, screen.w - w)
	local maxY = math.max(0, screen.h - h)
	local y = 0
	while y <= maxY + 1e-9 do
		local x = 0
		while x <= maxX + 1e-9 do
			local edge = math.min(x, y, maxX - x, maxY - y)
			table.insert(scanned, { Rect = rect(x, y, w, h), Edge = edge })
			x += SCAN_STEP
		end
		y += SCAN_STEP
	end
	table.sort(scanned, function(a, b)
		if a.Edge ~= b.Edge then
			return a.Edge < b.Edge
		end
		if a.Rect.y ~= b.Rect.y then
			return a.Rect.y < b.Rect.y
		end
		return a.Rect.x < b.Rect.x
	end)
	local result = table.clone(preferred)
	for _, entry in scanned do
		table.insert(result, entry.Rect)
	end
	return result
end

-- 후보 중 나쁜 정도가 가장 낮은 것(같으면 앞의 것). 후보는 최소 하나.
local function pickBest(candidates: { Rect }, own: { Rect }, soft: { Rect }, screen: Screen, critical: { Rect }?): Rect
	local best = candidates[1]
	local bestScore = penalty(best, own, soft, screen, critical)
	for index = 2, #candidates do
		local score = penalty(candidates[index], own, soft, screen, critical)
		if score < bestScore then
			best, bestScore = candidates[index], score
		end
	end
	return best
end

-- Roblox 기본 UI 추정 영역(겹침 시험·배치 후보 평가용). 화면 가장자리에 붙인다.
function CombatUiState.reservedRects(
	ui: any,
	screen: Screen
): { Jump: Rect, Thumbstick: Rect, PlayerList: Rect, Chat: Rect }
	local jumpW, jumpH = pairOf(ui, "JumpReserve")
	local stickW, stickH = pairOf(ui, "ThumbstickReserve")
	local listW, listH = pairOf(ui, "PlayerListReserve")
	local chatW, chatH = pairOf(ui, "ChatReserve")
	return {
		Jump = rect(screen.w - jumpW, screen.h - jumpH, jumpW, jumpH),
		Thumbstick = rect(0, screen.h - stickH, stickW, stickH),
		PlayerList = rect(screen.w - listW, 0, listW, listH),
		Chat = rect(0, 0, chatW, chatH),
	}
end

-- 화면 가운데 "비워 둘 곳"(12단계): 평상시 조준선(가운데 ± (CrosshairGap + CrosshairArm))과 그 아래 재장전 막대. 다른 HUD 가 이 자리를 가리지 않게 배치 피하기 목록(avoid)에 더한다.
-- ui 는 CrosshairGap·CrosshairArm·ReloadBarSize·ReloadBarOffsetY 가 있는 표(Config.Ui.Combat 또는 Config.Ui.VehicleWeaponHud). 벌어짐 상한(CrosshairMaxGap)까지는 잡지 않는다(반동 순간만 퍼진다).
function CombatUiState.centerKeepOut(ui: any, screen: Screen): { Rect }
	local half = numberOf(ui, "CrosshairGap") + numberOf(ui, "CrosshairArm")
	local barW, barH = pairOf(ui, "ReloadBarSize")
	local cx, cy = screen.w / 2, screen.h / 2
	return {
		rect(cx - half, cy - half, 2 * half, 2 * half),
		rect(cx - barW / 2, cy + numberOf(ui, "ReloadBarOffsetY") - barH / 2, barW, barH),
	}
end

local function reservedList(ui: any, screen: Screen): { Rect }
	local reserved = CombatUiState.reservedRects(ui, screen)
	return { reserved.Jump, reserved.Thumbstick, reserved.PlayerList, reserved.Chat }
end

-- 배치 후보를 평가할 외부 영역 두 묶음. avoid 가 있으면 점프·이동 스틱도 avoid 와 같이 "눌러서 쓰는 UI"(critical)로 보고, 나머지 기본 UI(목록·채팅)는 soft.
-- avoid 가 없으면 예전처럼 기본 UI 추정 영역 전부가 같은 가중치의 soft 다(critical = nil).
local function externalSets(ui: any, screen: Screen, avoid: { Rect }?): ({ Rect }, { Rect }?)
	if avoid == nil then
		return reservedList(ui, screen), nil
	end
	local reserved = CombatUiState.reservedRects(ui, screen)
	local critical = table.clone(avoid)
	table.insert(critical, reserved.Jump)
	table.insert(critical, reserved.Thumbstick)
	return { reserved.PlayerList, reserved.Chat }, critical
end

-- 터치 버튼을 놓을 자리 탐색 후보: 크기 w×h 를 화면 안 격자 위에 놓은 모든 위치, 점프 영역 중심에 가까운 순(엄지가 닿는 자리 우선, 같으면 아래 → 오른쪽).
local function scanNearJump(w: number, h: number, screen: Screen, jump: Rect): { Rect }
	local scanned: { { Rect: Rect, Distance: number } } = {}
	local maxX = math.max(0, screen.w - w)
	local maxY = math.max(0, screen.h - h)
	local jumpX = jump.x + jump.w / 2
	local jumpY = jump.y + jump.h / 2
	local y = 0
	while y <= maxY + 1e-9 do
		local x = 0
		while x <= maxX + 1e-9 do
			local dx = x + w / 2 - jumpX
			local dy = y + h / 2 - jumpY
			table.insert(scanned, { Rect = rect(x, y, w, h), Distance = dx * dx + dy * dy })
			x += SCAN_STEP
		end
		y += SCAN_STEP
	end
	table.sort(scanned, function(a, b)
		if a.Distance ~= b.Distance then
			return a.Distance < b.Distance
		end
		if a.Rect.y ~= b.Rect.y then
			return a.Rect.y > b.Rect.y
		end
		return a.Rect.x > b.Rect.x
	end)
	local result: { Rect } = {}
	for _, entry in scanned do
		table.insert(result, entry.Rect)
	end
	return result
end

-- 터치 버튼 세 개. avoid = 다른 단계 HUD 의 영역(왼쪽 가운데 포인트·상점·클랜 버튼, 위쪽 가운데 진영 변경·카운트다운. nil 이면 없음).
-- 후보 배치 셋 중 Roblox 기본 UI 추정 영역(점프·이동 스틱·플레이어 목록·채팅)과 avoid 에 덜 겹치는 것을 고른다(같으면 앞의 것):
--   1) 한 줄: [재장전][교체][발사] + 점프  — 낮고 넓은 화면(가로 휴대폰)
--   2) 발사 = 점프 왼쪽, 재장전 = 점프 위, 교체 = 발사 위  — 높은 화면(세로 휴대폰). 계약의 기본 배치
--   3) 발사·교체 = 한 줄(점프 왼쪽), 재장전 = 점프 위
-- avoid 가 있고 위 셋이 그것들과 겹치면, 발사 → 재장전 → 교체 순으로 점프 영역에 가까운 빈 자리를 격자로 찾아 더 적게 겹치는 배치를 쓴다
-- (상점·클랜 열기 버튼은 DisplayOrder 가 전투 HUD 보다 높아서, 겹치면 재장전·교체를 누르다 상점이 열린다).
function CombatUiState.touchLayout(
	ui: any,
	screen: Screen,
	avoid: { Rect }?
): { Fire: Rect, Reload: Rect, Switch: Rect }
	local fireW, fireH = pairOf(ui, "TouchFireSize")
	local reloadW, reloadH = pairOf(ui, "TouchReloadSize")
	local switchW, switchH = pairOf(ui, "TouchSwitchSize")
	local margin = numberOf(ui, "TouchMargin")
	local gap = numberOf(ui, "TouchGap")
	local jump = CombatUiState.reservedRects(ui, screen).Jump
	local blockers, critical = externalSets(ui, screen, avoid)

	-- 발사 버튼은 모든 기본 후보에서 점프 영역 바로 왼쪽, 아래쪽 여백에 맞춘다(엄지가 점프 옆에서 닿는 자리).
	local fire = rect(jump.x - gap - fireW, screen.h - margin - fireH, fireW, fireH)
	local rowSwitch = rect(fire.x - gap - switchW, screen.h - margin - switchH, switchW, switchH)
	local rowReload = rect(rowSwitch.x - gap - reloadW, screen.h - margin - reloadH, reloadW, reloadH)
	local upReload = rect(screen.w - margin - reloadW, jump.y - gap - reloadH, reloadW, reloadH)
	local upSwitch = rect(fire.x + (fireW - switchW) / 2, fire.y - gap - switchH, switchW, switchH)

	local options = {
		{ Fire = fire, Reload = rowReload, Switch = rowSwitch },
		{ Fire = fire, Reload = upReload, Switch = upSwitch },
		{ Fire = fire, Reload = upReload, Switch = rowSwitch },
	}
	local function score(option: { Fire: Rect, Reload: Rect, Switch: Rect }): number
		return penalty(option.Fire, {}, blockers, screen, critical)
			+ penalty(option.Reload, {}, blockers, screen, critical)
			+ penalty(option.Switch, {}, blockers, screen, critical)
	end
	local best = options[1]
	local bestScore = math.huge
	for _, option in options do
		local optionScore = score(option)
		if optionScore < bestScore then
			best, bestScore = option, optionScore
		end
	end

	-- 기본 후보가 avoid·기본 UI 와 겹치면(avoid 가 있을 때만) 빈 자리 탐색으로 한 개씩 놓아 본다. 놓는 순서 여섯 가지를 다 해 보고 가장 나은 것을 쓴다
	-- (먼저 놓는 버튼이 좋은 자리를 가져가므로 순서에 따라 결과가 다르다).
	if avoid ~= nil and bestScore > 0 then
		local sizes = { Fire = { fireW, fireH }, Reload = { reloadW, reloadH }, Switch = { switchW, switchH } }
		local candidatesBySize: { [string]: { Rect } } = {}
		local function candidatesOf(name: string): { Rect }
			local size = sizes[name]
			local key = size[1] .. "x" .. size[2]
			local cached = candidatesBySize[key]
			if cached == nil then
				cached = scanNearJump(size[1], size[2], screen, jump)
				candidatesBySize[key] = cached
			end
			return cached
		end
		local orders = {
			{ "Fire", "Reload", "Switch" },
			{ "Fire", "Switch", "Reload" },
			{ "Reload", "Fire", "Switch" },
			{ "Reload", "Switch", "Fire" },
			{ "Switch", "Fire", "Reload" },
			{ "Switch", "Reload", "Fire" },
		}
		for _, order in orders do
			local placed: { Rect } = {}
			local option: any = {}
			for _, name in order do
				local spot = pickBest(candidatesOf(name), placed, blockers, screen, critical)
				option[name] = spot
				table.insert(placed, spot)
			end
			local optionScore = score(option)
			if optionScore < bestScore then
				best, bestScore = option, optionScore
			end
		end
	end
	return best
end

function CombatUiState.hudLayout(
	ui: any,
	screen: Screen,
	isTouch: boolean,
	slotCount: number,
	avoid: { Rect }? -- 다른 단계 HUD 영역(터치 배치에서 가리지 않을 곳). nil 이면 없음
): { Ammo: Rect, SlotBar: Rect, ReloadBar: Rect, Crosshair: Rect }
	local ammoW, ammoH = pairOf(ui, "AmmoPanelSize")
	local slotW, slotH = pairOf(ui, "SlotButtonSize")
	local barW, barH = pairOf(ui, "ReloadBarSize")
	local ammoMargin = numberOf(ui, "AmmoPanelMargin")
	local slotGap = numberOf(ui, "SlotGap")
	local slotBottom = numberOf(ui, "SlotBarBottomMargin")
	local barOffsetY = numberOf(ui, "ReloadBarOffsetY")
	local maxGap = numberOf(ui, "CrosshairMaxGap")

	local count = math.max(0, math.floor(nonNegative(slotCount)))
	local slotBarW = count * slotW + math.max(0, count - 1) * slotGap
	local reloadBar = rect((screen.w - barW) / 2, screen.h / 2 + barOffsetY - barH / 2, barW, barH)
	local crosshair = rect(screen.w / 2 - maxGap, screen.h / 2 - maxGap, 2 * maxGap, 2 * maxGap)

	-- PC: 탄약 패널은 오른쪽 아래, 슬롯 바는 아래 가운데.
	local ammo = rect(screen.w - ammoMargin - ammoW, screen.h - ammoMargin - ammoH, ammoW, ammoH)
	local slotBar = rect((screen.w - slotBarW) / 2, screen.h - slotBottom - slotH, slotBarW, slotH)
	if not isTouch then
		-- 좁은 창에서 가운데 슬롯 바가 탄약 패널과 겹치면 슬롯 바를 탄약 패널 왼쪽으로 민다(화면 안일 때만).
		if CombatUiState.overlaps(slotBar, ammo) then
			local shiftedX = ammo.x - slotGap - slotBarW
			if shiftedX >= 0 then
				slotBar = rect(shiftedX, slotBar.y, slotBarW, slotH)
			end
		end
		return { Ammo = ammo, SlotBar = slotBar, ReloadBar = reloadBar, Crosshair = crosshair }
	end

	-- 모바일: 오른쪽 아래는 점프·터치 버튼이 쓴다. 터치 버튼·Roblox 기본 UI 추정 영역과 가장 덜 겹치는 후보를 고른다(탄약 → 슬롯 바 순).
	local gap = numberOf(ui, "TouchGap")
	local buttons = CombatUiState.touchLayout(ui, screen, avoid)
	local reserved = CombatUiState.reservedRects(ui, screen)
	local soft, critical = externalSets(ui, screen, avoid)
	table.insert(soft, crosshair) -- 화면 가운데(조준선)는 가리지 않는다
	local own = { buttons.Fire, buttons.Reload, buttons.Switch }
	local clusterTop = math.min(buttons.Fire.y, buttons.Reload.y, buttons.Switch.y)
	local clusterLeft = math.min(buttons.Fire.x, buttons.Reload.x, buttons.Switch.x)
	local clusterRight = math.max(
		buttons.Fire.x + buttons.Fire.w,
		buttons.Reload.x + buttons.Reload.w,
		buttons.Switch.x + buttons.Switch.w
	)
	local belowList = reserved.PlayerList.y + reserved.PlayerList.h + gap

	ammo = pickBest(
		withScan({
			clampInto(rect(screen.w - ammoMargin - ammoW, belowList, ammoW, ammoH), screen), -- 오른쪽 위(플레이어 목록 아래)
			clampInto(rect(clusterRight - ammoW, clusterTop - gap - ammoH, ammoW, ammoH), screen), -- 버튼 묶음 위
			clampInto(rect(clusterLeft - gap - ammoW, screen.h - ammoMargin - ammoH, ammoW, ammoH), screen), -- 버튼 묶음 왼쪽
			clampInto(rect(ammoMargin, reserved.Thumbstick.y - gap - ammoH, ammoW, ammoH), screen), -- 이동 스틱 위
		}, ammoW, ammoH, screen),
		own,
		soft,
		screen,
		critical
	)
	table.insert(own, ammo)
	slotBar = pickBest(
		withScan({
			clampInto(
				rect(buttons.Fire.x + buttons.Fire.w - slotBarW, clusterTop - slotGap - slotH, slotBarW, slotH),
				screen
			), -- 버튼 묶음 위
			clampInto(rect(clusterLeft - gap - slotBarW, screen.h - slotBottom - slotH, slotBarW, slotH), screen), -- 버튼 묶음 왼쪽
			clampInto(rect((screen.w - slotBarW) / 2, screen.h - slotBottom - slotH, slotBarW, slotH), screen), -- 아래 가운데
			clampInto(rect((screen.w - slotBarW) / 2, ammoMargin, slotBarW, slotH), screen), -- 위 가운데
		}, slotBarW, slotH, screen),
		own,
		soft,
		screen,
		critical
	)
	return { Ammo = ammo, SlotBar = slotBar, ReloadBar = reloadBar, Crosshair = crosshair }
end

return CombatUiState
