--!strict
-- [순수] 스폰 위치 선택 창의 상태와 배치(7b단계 deck-logic). 계약: docs/stages/stage-7b.md §3.5·§3.7, 결정 D-192·D-194. 클라이언트 SpawnChoiceController·Ui/SpawnChoiceView 가 쓴다(6a VehicleUiState 와 같은 패턴).
-- 사양: "모든 군인이 항모 갑판을 스폰 지점으로 골라 …", "PC·모바일 모두 지원" — 열기 버튼·줄·버튼은 터치 친화적 크기(Config.Ui.SpawnChoice, 모두 높이 44px 이상).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 서버 값(Snapshot)은 표시용이다: 선택의 검증·확정은 서버(SpawnChoiceService)가 한다. 화면 크기는 "UIScale 적용 전 px"(다른 View 와 같은 규약).
-- 설정 오류(Strings 키 누락·Config 값 비유한)는 error, 외부 값은 안전하게.
--
-- ■ 서버 응답 Snapshot(Spawn.GetChoices) = { Seq: number, Current: string?(nil = 기지), Carriers: { { Id: string, OwnerName: string?, IsMine: boolean, DeckUsable: boolean } } }.
-- ■ compute(input) → ViewModel. input = { Faction: string?, MilitaryFaction: string, Phase: string?, AlivePhase: string, DeadPhase: string, Seated: boolean, Snapshot: Snapshot?, Pending: boolean, Now: number,
--       Result: { Code: string, At: number }?, Notice: { Reason: string, At: number }?, Cfg: Config.Carrier, Strings: Config.Strings }
--     · ButtonVisible = Faction == MilitaryFaction ∧ (Phase == AlivePhase ∨ Phase == DeadPhase) ∧ not Seated. (사망·부활 대기 중에도 다음 부활 위치를 고를 수 있다. 차량 좌석에 앉아 있으면 운전 HUD 와 겹치지 않게 숨긴다. 창은 ButtonVisible 이 꺼지면 닫힌다 — View/컨트롤러 몫.)
--     · ButtonText = format(Strings.SpawnChoice.OpenButton, 지금 선택 이름): Snapshot 이 nil 이거나 Current == nil 이면 ButtonBase, 아니면 ButtonCarrier.
--     · Rows = [기지 줄] + [항모 줄들(Snapshot.Carriers 순서)]. ButtonVisible 이 false 이거나 Snapshot 이 nil 이면 기지 줄만(Snapshot nil = 아직 모름).
--         기지 줄 { Id = nil, Name = BaseRowName, Desc = BaseRowDesc, Selected = (Current == nil), CanSelect = (not Selected) ∧ (not Pending) }
--         항모 줄 { Id, Name = OwnerName ~= nil ? format(CarrierRowName, OwnerName) : CarrierRowNameNoOwner, Desc = (IsMine ? CarrierRowMine .. " · " : "") .. (DeckUsable ? DeckReady : DeckMoving), Selected = (Current == Id), CanSelect = (not Selected) ∧ (not Pending) }
--     · EmptyText = Snapshot 이 있고 항모가 하나도 없으면 Strings.SpawnChoice.NoCarriers, 아니면 nil. HintText = Strings.SpawnChoice.Hint.
--     · 메시지: Result 가 있고 Now - Result.At < Cfg.Client.ResultClearSeconds 이면 MessageText = Strings.SpawnChoice.Results[Code](없으면 Results.Error), MessageIsError = Code ~= "Ok".
--       아니면 Notice 가 있고 Now - Notice.At < Cfg.Client.NoticeSeconds 이면 MessageText = Strings.SpawnChoice.Notices[Reason](없으면 nil), MessageIsError = false. 둘 다 아니면 nil.
-- ■ acceptSnapshot(lastSeq, seq): 6a VehicleUiState.acceptSnapshot 과 같은 규칙(seq 가 유한한 정수이고 lastSeq 보다 크면 true, lastSeq 가 nil 이면 정수이기만 하면 true).
-- ■ buttonRect(ui, screen, vehicleOpenRect) → Rect: 위쪽 가운데 열기 버튼. vehicleOpenRect = 컨트롤러가 VehicleUiState.openButtonRect(uiAll, screen) 로 구한 '차량 소환' 열기 버튼 영역. x = 가운데 정렬, y = vehicleOpenRect.y + vehicleOpenRect.h + ui.OpenButtonGap, 크기 = ui.OpenButtonSize.
--     화면 안으로 민다(x·y 를 [0, screen - 크기] 로 자름). ui = Config.Ui.SpawnChoice.
-- ■ panelRect(ui, screen, rowCount) → Rect: 가운데 창. 폭 = min(PanelWidth, screen.w - 2 × Padding), 높이 = min(내용 높이, screen.h × PanelMaxHeightScale), 내용 높이 = Padding × 2 + TitleHeight + MessageHeight + rowCount × RowHeight
--     + max(0, rowCount - 1) × RowGap + CloseButtonSize[2] + 항목 사이 간격(Padding 단위, 항목 4개 = 제목·메시지·줄 묶음·닫기 → 간격 3곳). 가운데 정렬. (VehicleUiState.panelRect 와 같은 식, ui 만 다르다)

local SpawnChoiceUiState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
export type ChoiceItem = { Id: string, OwnerName: string?, IsMine: boolean, DeckUsable: boolean }
export type Snapshot = { Seq: number, Current: string?, Carriers: { ChoiceItem } }

export type Input = {
	Faction: string?,
	MilitaryFaction: string,
	Phase: string?,
	AlivePhase: string,
	DeadPhase: string,
	Seated: boolean,
	Snapshot: Snapshot?,
	Pending: boolean,
	Now: number,
	Result: { Code: string, At: number }?,
	Notice: { Reason: string, At: number }?,
	Cfg: any,
	Strings: any,
}
export type Row = {
	Id: string?, -- nil = 기지 줄
	Name: string,
	Desc: string,
	Selected: boolean,
	CanSelect: boolean,
}
export type ViewModel = {
	ButtonVisible: boolean,
	ButtonText: string,
	Rows: { Row },
	EmptyText: string?,
	HintText: string,
	MessageText: string?,
	MessageIsError: boolean,
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("SpawnChoiceUiState: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function pairOf(tbl: any, key: string, where: string): (number, number)
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("SpawnChoiceUiState: " .. where .. "." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

local function tableOf(parent: any, key: string, where: string): any
	local value = if type(parent) == "table" then parent[key] else nil
	if type(value) ~= "table" then
		error("SpawnChoiceUiState: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local STRING_KEYS = {
	"OpenButton",
	"ButtonBase",
	"ButtonCarrier",
	"BaseRowName",
	"BaseRowDesc",
	"CarrierRowName",
	"CarrierRowNameNoOwner",
	"CarrierRowMine",
	"DeckReady",
	"DeckMoving",
	"NoCarriers",
	"Hint",
}

-- Strings.SpawnChoice 의 문자열 키 확인(빠졌으면 error)
local function requireStrings(strings: any): any
	local section = tableOf(strings, "SpawnChoice", "Strings")
	for _, key in STRING_KEYS do
		if type(section[key]) ~= "string" then
			error("SpawnChoiceUiState: Strings.SpawnChoice." .. key .. " 문자열이 없다", 3)
		end
	end
	return section
end

local MINE_SEPARATOR = " · " -- '내 항공모함 · 갑판에서 …' 줄 설명 구분(표시용 기호, 게임플레이 수치 아님)

function SpawnChoiceUiState.compute(input: Input): ViewModel
	local strings = requireStrings(input.Strings)
	local results = tableOf(strings, "Results", "Strings.SpawnChoice")
	if type(results.Error) ~= "string" then
		error("SpawnChoiceUiState: Strings.SpawnChoice.Results.Error 문자열이 없다", 2)
	end
	local notices = tableOf(strings, "Notices", "Strings.SpawnChoice")
	local client = tableOf(input.Cfg, "Client", "Cfg")
	local resultClear = numberOf(client, "ResultClearSeconds", "Cfg.Client")
	local noticeSeconds = numberOf(client, "NoticeSeconds", "Cfg.Client")
	local now = input.Now

	local phase = input.Phase
	local buttonVisible = input.Faction ~= nil
		and input.Faction == input.MilitaryFaction
		and phase ~= nil
		and (phase == input.AlivePhase or phase == input.DeadPhase)
		and input.Seated ~= true

	local snapshot = input.Snapshot
	local current: string? = if snapshot ~= nil then snapshot.Current else nil
	local pending = input.Pending == true

	local rows: { Row } = {
		{
			Id = nil,
			Name = strings.BaseRowName,
			Desc = strings.BaseRowDesc,
			Selected = current == nil,
			CanSelect = current ~= nil and not pending,
		},
	}
	if buttonVisible and snapshot ~= nil then
		for _, carrier in snapshot.Carriers do
			local selected = current == carrier.Id
			local desc = if carrier.DeckUsable then strings.DeckReady else strings.DeckMoving
			if carrier.IsMine then
				desc = strings.CarrierRowMine .. MINE_SEPARATOR .. desc
			end
			table.insert(rows, {
				Id = carrier.Id,
				Name = if carrier.OwnerName ~= nil
					then string.format(strings.CarrierRowName, carrier.OwnerName)
					else strings.CarrierRowNameNoOwner,
				Desc = desc,
				Selected = selected,
				CanSelect = not selected and not pending,
			})
		end
	end

	local emptyText: string? = nil
	if snapshot ~= nil and #snapshot.Carriers == 0 then
		emptyText = strings.NoCarriers
	end

	local messageText: string? = nil
	local messageIsError = false
	local result = input.Result
	local notice = input.Notice
	if
		result ~= nil
		and type(result.Code) == "string"
		and isFinite(result.At)
		and isFinite(now)
		and now - result.At < resultClear
	then
		messageText = if type(results[result.Code]) == "string" then results[result.Code] else results.Error
		messageIsError = result.Code ~= "Ok"
	elseif
		notice ~= nil
		and type(notice.Reason) == "string"
		and isFinite(notice.At)
		and isFinite(now)
		and now - notice.At < noticeSeconds
	then
		local text: any = notices[notice.Reason]
		messageText = if type(text) == "string" then text else nil
	end

	return {
		ButtonVisible = buttonVisible,
		ButtonText = string.format(
			strings.OpenButton,
			if current == nil then strings.ButtonBase else strings.ButtonCarrier
		),
		Rows = rows,
		EmptyText = emptyText,
		HintText = strings.Hint,
		MessageText = messageText,
		MessageIsError = messageIsError,
	}
end

function SpawnChoiceUiState.acceptSnapshot(lastSeq: number?, seq: any): boolean
	if not isFinite(seq) or (seq :: number) ~= math.floor(seq :: number) then
		return false
	end
	if lastSeq == nil then
		return true
	end
	return (seq :: number) > lastSeq
end

function SpawnChoiceUiState.buttonRect(ui: any, screen: Screen, vehicleOpenRect: Rect): Rect
	local width, height = pairOf(ui, "OpenButtonSize", "Ui.SpawnChoice")
	local gap = numberOf(ui, "OpenButtonGap", "Ui.SpawnChoice")
	local x = (screen.w - width) / 2
	local y = vehicleOpenRect.y + vehicleOpenRect.h + gap
	return {
		x = math.clamp(x, 0, math.max(0, screen.w - width)),
		y = math.clamp(y, 0, math.max(0, screen.h - height)),
		w = width,
		h = height,
	}
end

-- 항목 = 제목·메시지·줄 묶음·닫기 버튼 4개(줄 묶음은 줄 수와 상관없이 한 항목) → 간격 3곳
local PANEL_ITEM_COUNT = 4
function SpawnChoiceUiState.panelRect(ui: any, screen: Screen, rowCount: number): Rect
	local padding = numberOf(ui, "Padding", "Ui.SpawnChoice")
	local _, closeHeight = pairOf(ui, "CloseButtonSize", "Ui.SpawnChoice")
	local rowsN = if isFinite(rowCount) then math.max(0, math.floor(rowCount)) else 0
	local rowsHeight = rowsN * numberOf(ui, "RowHeight", "Ui.SpawnChoice")
	if rowsN >= 1 then
		rowsHeight += (rowsN - 1) * numberOf(ui, "RowGap", "Ui.SpawnChoice")
	end
	local contentHeight = 2 * padding
		+ numberOf(ui, "TitleHeight", "Ui.SpawnChoice")
		+ numberOf(ui, "MessageHeight", "Ui.SpawnChoice")
		+ rowsHeight
		+ closeHeight
		+ (PANEL_ITEM_COUNT - 1) * padding
	local width = math.max(0, math.min(numberOf(ui, "PanelWidth", "Ui.SpawnChoice"), screen.w - 2 * padding))
	local height =
		math.max(0, math.min(contentHeight, screen.h * numberOf(ui, "PanelMaxHeightScale", "Ui.SpawnChoice")))
	return { x = (screen.w - width) / 2, y = (screen.h - height) / 2, w = width, h = height }
end

return SpawnChoiceUiState
