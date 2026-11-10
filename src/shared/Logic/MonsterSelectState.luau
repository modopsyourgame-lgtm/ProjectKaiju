--!strict
-- [순수] 괴수 선택 규칙·화면 상태(5a단계). 계약: docs/stages/stage-5a.md §3.4, 결정 D-107·D-114. 서버(선택 판정·선택 창 대기)와 클라이언트(카드·카운트다운·배치)가 같이 쓴다.
-- 문자열은 Config.Strings 를 인자로 받는다(하드코딩 금지). 서버 값은 표시용: 여기서 "선택 가능"으로 계산돼도 확정은 서버가 다시 검증한다(ShopService.isUnlocked).
-- 화면 크기는 "UIScale 적용 전 px"(실제 크기 / Config.Platform 배율) — 다른 View 와 같은 규약. 입력 테이블은 바꾸지 않는다.

local MonsterSelectState = {}

-- 선택 결과 코드(Monster.Select 응답). Config.Strings.Monster.Result 가 이 키 전부 + Throttled 를 덮어야 한다.
MonsterSelectState.Code = {
	Ok = "Ok", -- 선택을 바꿨다(또는 첫 확정)
	Same = "Same", -- 이미 그 괴수가 선택돼 있다. 선택 창 대기 중이면 이것도 "확정"으로 친다
	NotFound = "NotFound", -- 카탈로그에 없거나 괴수 상품이 아님
	NotUnlocked = "NotUnlocked", -- 해금하지 않음
	WrongFaction = "WrongFaction", -- 괴수 진영이 아님
	Invalid = "Invalid", -- 문자열이 아님·너무 김
}

export type Rect = { x: number, y: number, w: number, h: number }
export type Item = {
	Kind: string,
	Faction: string,
	DefaultUnlocked: boolean,
	Family: string?,
	Habitat: string?,
	Tier: number?,
	StringKey: string,
	Sort: number,
}
export type Catalog = { Items: { [string]: Item }, Order: { string } } -- UnlockCatalog 모양(Logic/Catalog.Catalog)

-- 카탈로그 상품 종류 중 괴수(Data/Unlocks/Monsters 의 Kind 와 같은 문자열)
local MONSTER_KIND = "Monster"

----------------------------------------------------------------------
-- 서버: 선택 판정
----------------------------------------------------------------------

-- 괴수 상품 ID 목록(카탈로그 Order 순서, Kind == "Monster"). 진영 인자는 Names.Faction.Monster.
function MonsterSelectState.monsterList(catalog: Catalog, monsterFaction: string): { string }
	local list: { string } = {}
	for _, id in catalog.Order do
		local item = catalog.Items[id]
		if item ~= nil and item.Kind == MONSTER_KIND and item.Faction == monsterFaction then
			table.insert(list, id)
		end
	end
	return list
end

-- 기본 선택 = monsterList 에서 DefaultUnlocked 인 첫 괴수. 없으면 nil.
function MonsterSelectState.defaultMonster(catalog: Catalog, monsterFaction: string): string?
	for _, id in MonsterSelectState.monsterList(catalog, monsterFaction) do
		if catalog.Items[id].DefaultUnlocked then
			return id
		end
	end
	return nil
end

export type DecideInput = {
	Faction: string?, -- 요청한 플레이어의 현재 진영(서버가 FactionService 에서 읽음)
	MonsterId: any, -- 클라이언트가 보낸 값(검증 대상)
	Unlocked: boolean, -- ShopService.isUnlocked(player, MonsterId) (MonsterId 가 문자열일 때만 의미)
	Current: string?, -- 서버가 가진 현재 선택
}
-- 검사 순서(계약): 문자열·길이(Invalid, maxLength = Catalog 의 상품 ID 최대 길이를 호출자가 넘긴다) → Faction ~= monsterFaction(WrongFaction) → 카탈로그에 괴수로 없음(NotFound)
--   → Unlocked == false(NotUnlocked) → Current == MonsterId(Same) → Ok.
function MonsterSelectState.decide(
	catalog: Catalog,
	monsterFaction: string,
	maxIdLength: number,
	input: DecideInput
): string
	local Code = MonsterSelectState.Code
	local id = input.MonsterId
	if type(id) ~= "string" or #id < 1 or #id > maxIdLength then
		return Code.Invalid
	end
	if input.Faction ~= monsterFaction then
		return Code.WrongFaction
	end
	local item = catalog.Items[id]
	if item == nil or item.Kind ~= MONSTER_KIND or item.Faction ~= monsterFaction then
		return Code.NotFound
	end
	-- 해금 여부는 true 일 때만 인정한다(값이 빠져도 열리지 않게)
	if input.Unlocked ~= true then
		return Code.NotUnlocked
	end
	if input.Current == id then
		return Code.Same
	end
	return Code.Ok
end

-- 선택 창 대기(스폰 보류) 상태: 괴수 진영에 들어올 때 만든다. { EndsAt: 서버 시각, Confirmed: boolean }
export type Pick = { EndsAt: number, Confirmed: boolean }
function MonsterSelectState.newPick(now: number, seconds: number): Pick
	if type(seconds) ~= "number" or seconds ~= seconds or seconds < 0 or seconds == math.huge then
		error("MonsterSelectState.newPick: seconds 는 0 이상의 유한한 숫자여야 한다", 2)
	end
	return { EndsAt = now + seconds, Confirmed = false }
end
-- 스폰을 붙잡고 있는가 = pick ~= nil and not Confirmed and now < EndsAt. pick 이 nil 이면 false.
function MonsterSelectState.isHolding(pick: Pick?, now: number): boolean
	return pick ~= nil and not pick.Confirmed and now < pick.EndsAt
end
-- 확정(Confirmed = true)한 새 Pick. 이미 확정이면 그대로.
function MonsterSelectState.confirm(pick: Pick): Pick
	if pick.Confirmed then
		return pick
	end
	return { EndsAt = pick.EndsAt, Confirmed = true }
end

----------------------------------------------------------------------
-- 클라이언트: 화면 상태
----------------------------------------------------------------------

export type Input = {
	Catalog: Catalog,
	Strings: any, -- Config.Strings (Monster·Items 를 읽는다)
	MonsterFaction: string, -- Names.Faction.Monster
	MyFaction: string?, -- 내 Player Attribute Faction
	Unlocked: { [string]: boolean }?, -- ClientView.Unlocked. nil = 프로필 아직 없음(기본 해금만 해금으로 본다)
	Selected: string?, -- 서버가 확정한 선택(Monster.State). nil = 스냅샷 아직 없음
	Pending: string?, -- 카드를 눌러 로컬로 강조한 괴수(확인 전). nil = 없음
	PickEndsAt: number?, -- 서버가 보낸 선택 창 종료 시각(없거나 0 이면 대기 창 없음)
	Now: number, -- workspace:GetServerTimeNow()
	Open: boolean, -- 사용자가 '괴수 선택' 으로 연 상태
}
export type Card = {
	MonsterId: string,
	Name: string, -- Strings.Items[StringKey].Name
	Desc: string,
	FamilyText: string, -- Strings.Monster.FamilyNames[Family]
	HabitatText: string, -- Strings.Monster.HabitatNames[Habitat]
	TierText: string, -- Strings.Monster.TierFormat(Tier)
	Locked: boolean, -- 해금하지 않았다
	IsCurrent: boolean, -- 서버가 확정한 선택
	IsPending: boolean, -- 로컬 강조
	Enabled: boolean, -- 누를 수 있다 = not Locked and 스냅샷 있음
	StatusText: string, -- IsPending → PendingMarker, IsCurrent → CurrentMarker, Locked → LockedHint, 그 밖 ""
}
export type ViewModel = {
	Visible: boolean, -- MyFaction == MonsterFaction 이고 (대기 창이 열려 있거나 Open)
	Loading: boolean, -- Selected 스냅샷이 없다
	Title: string,
	Cards: { Card }, -- monsterList 순서
	Holding: boolean, -- 지금 대기 창(PickEndsAt 이 남음)
	CountdownVisible: boolean, -- Holding
	CountdownText: string, -- Strings.Monster.Countdown(남은 초 올림)
	HintText: string, -- Holding 이 아니면 NextSpawnHint, 그 밖에는 ""
	ConfirmMonsterId: string?, -- 확인을 누르면 서버에 보낼 ID = Pending(해금됨일 때) 아니면 Selected. 없으면 nil
	ConfirmEnabled: boolean, -- ConfirmMonsterId ~= nil
	ConfirmText: string, -- Holding 이면 ConfirmCurrent, 아니면 Confirm
	CloseVisible: boolean, -- not Holding (대기 창 동안은 확인하거나 시간이 끝나야 한다)
	OpenButtonVisible: boolean, -- MyFaction == MonsterFaction and not Visible
	OpenButtonText: string,
}

local function textOf(value: any): string
	return if type(value) == "string" then value else ""
end

function MonsterSelectState.compute(input: Input): ViewModel
	local strings: any = input.Strings.Monster
	local items: any = input.Strings.Items
	local isMonster = input.MyFaction ~= nil and input.MyFaction == input.MonsterFaction
	local pickEndsAt = input.PickEndsAt
	local holding = isMonster and type(pickEndsAt) == "number" and pickEndsAt > 0 and input.Now < pickEndsAt
	local visible = isMonster and (holding or input.Open)

	local selected, pending = input.Selected, input.Pending
	local cards: { Card } = {}
	local unlockedById: { [string]: boolean } = {}
	for _, id in MonsterSelectState.monsterList(input.Catalog, input.MonsterFaction) do
		local item = input.Catalog.Items[id]
		local names = items[item.StringKey]
		local locked = not (item.DefaultUnlocked or (input.Unlocked ~= nil and input.Unlocked[id] == true))
		local isCurrent = selected == id
		local isPending = pending == id
		local status = ""
		if isPending then
			status = strings.PendingMarker
		elseif isCurrent then
			status = strings.CurrentMarker
		elseif locked then
			status = strings.LockedHint
		end
		unlockedById[id] = not locked
		table.insert(cards, {
			MonsterId = id,
			Name = if type(names) == "table" then textOf(names.Name) else id,
			Desc = if type(names) == "table" then textOf(names.Desc) else "",
			FamilyText = textOf(item.Family and strings.FamilyNames[item.Family]),
			HabitatText = textOf(item.Habitat and strings.HabitatNames[item.Habitat]),
			TierText = if item.Tier ~= nil then string.format(strings.TierFormat, item.Tier) else "",
			Locked = locked,
			IsCurrent = isCurrent,
			IsPending = isPending,
			Enabled = not locked and selected ~= nil,
			StatusText = status,
		})
	end

	-- 확인 대상: 로컬 강조(해금된 괴수일 때)가 있으면 그것, 아니면 서버가 확정한 선택
	local confirmId: string? = selected
	if pending ~= nil and unlockedById[pending] == true then
		confirmId = pending
	end

	return {
		Visible = visible,
		Loading = selected == nil,
		Title = strings.Title,
		Cards = cards,
		Holding = holding,
		CountdownVisible = holding,
		CountdownText = if holding and pickEndsAt ~= nil
			then string.format(strings.Countdown, math.ceil(pickEndsAt - input.Now))
			else "",
		HintText = if holding then "" else strings.NextSpawnHint,
		ConfirmMonsterId = confirmId,
		ConfirmEnabled = confirmId ~= nil,
		ConfirmText = if holding then strings.ConfirmCurrent else strings.Confirm,
		CloseVisible = not holding,
		OpenButtonVisible = isMonster and not visible,
		OpenButtonText = strings.OpenButton,
	}
end

-- 응답 코드 → 한국어 메시지(Strings.Monster.Result). 모르는 코드·nil 은 Invalid 문구.
function MonsterSelectState.resultMessage(strings: any, code: any): string
	local results = strings.Monster.Result
	local message = if type(code) == "string" then results[code] else nil
	if type(message) == "string" then
		return message
	end
	return results[MonsterSelectState.Code.Invalid]
end

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	if type(value) ~= "table" or type(value[1]) ~= "number" or type(value[2]) ~= "number" then
		error("MonsterSelectState: Config.Ui 의 " .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	if type(value) ~= "number" then
		error("MonsterSelectState: Config.Ui 의 " .. key .. " 는 숫자여야 한다", 3)
	end
	return value
end

-- 선택 창 패널 영역(화면 가운데). 폭 = min(PanelWidth, 화면 너비 - 2 × Padding), 높이 = min(내용 높이, 화면 높이 × PanelMaxHeightScale).
-- 내용 높이 = 위아래 Padding + TitleHeight + CountdownHeight + (cardCount × CardHeight + (cardCount - 1) × CardGap) + MessageHeight + 버튼 줄(ConfirmButtonSize 높이) + 항목 사이 간격(Padding 으로 5곳).
function MonsterSelectState.panelRect(ui: any, screen: { w: number, h: number }, cardCount: number): Rect
	local padding = numberOf(ui, "Padding")
	local _, confirmHeight = pairOf(ui, "ConfirmButtonSize")
	local count = math.max(0, math.floor(cardCount))
	local cardsHeight = count * numberOf(ui, "CardHeight") + math.max(0, count - 1) * numberOf(ui, "CardGap")
	local gapCount = 5 -- 제목·카운트다운·카드 묶음·메시지·버튼 줄 사이와 가장자리 쪽 간격(계약의 "Padding 으로 5곳")
	local contentHeight = 2 * padding
		+ numberOf(ui, "TitleHeight")
		+ numberOf(ui, "CountdownHeight")
		+ cardsHeight
		+ numberOf(ui, "MessageHeight")
		+ confirmHeight
		+ gapCount * padding
	local width = math.max(0, math.min(numberOf(ui, "PanelWidth"), screen.w - 2 * padding))
	local height = math.max(0, math.min(contentHeight, screen.h * numberOf(ui, "PanelMaxHeightScale")))
	return { x = (screen.w - width) / 2, y = (screen.h - height) / 2, w = width, h = height }
end

-- 위쪽 가운데 '괴수 선택' 열기 버튼 영역. 1단계 '진영 변경' 버튼(ChangeButtonSize)·카운트다운 알약 아래에 OpenButtonGap 간격으로 쌓는다.
-- uiAll = Config.Ui 전체(FactionSelect·MonsterSelect). y = edge + changeH + spacing + (줄 수 × CountdownTextSize + 2 × spacing) + OpenButtonGap, x 는 가운데 정렬.
-- 카운트다운 알약은 글자에 맞춰 자라고 줄바꿈(TextWrapped)하므로 좁은 세로 화면(너비 < OpenButtonWrapMaxWidth)에서는 두 줄이 될 수 있다
--   → 그 화면에서는 줄 수 = OpenButtonCountdownLines(2)로 높이를 비워 둬 둘째 줄을 가리지 않는다. 넓은 화면(가로 폰·PC)은 한 줄(낮은 화면의 공간을 아낀다).
function MonsterSelectState.openButtonRect(uiAll: any, screen: { w: number, h: number }): Rect
	local faction = uiAll.FactionSelect
	local monsterUi = uiAll.MonsterSelect
	if type(faction) ~= "table" or type(monsterUi) ~= "table" then
		error("MonsterSelectState.openButtonRect: Config.Ui 에 FactionSelect·MonsterSelect 가 있어야 한다", 2)
	end
	local _, changeHeight = pairOf(faction, "ChangeButtonSize")
	local edge = numberOf(faction, "ChangeButtonMargin")
	local spacing = numberOf(faction, "ButtonSpacing")
	local lines = 1
	if screen.w < numberOf(monsterUi, "OpenButtonWrapMaxWidth") then
		lines = math.max(1, math.floor(numberOf(monsterUi, "OpenButtonCountdownLines")))
	end
	local countdownHeight = lines * numberOf(faction, "CountdownTextSize") + 2 * spacing
	local buttonWidth, buttonHeight = pairOf(monsterUi, "OpenButtonSize")
	return {
		x = (screen.w - buttonWidth) / 2,
		y = edge + changeHeight + spacing + countdownHeight + numberOf(monsterUi, "OpenButtonGap"),
		w = buttonWidth,
		h = buttonHeight,
	}
end

return MonsterSelectState
