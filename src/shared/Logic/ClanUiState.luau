--!strict
-- [순수] 클랜 화면의 상태 계산(진영 탭, 슬롯 행 상태, 버튼 활성화, 결과 코드 → 한국어 메시지, 이름 입력 사전 검사). 그리기는 클라이언트 View(Ui/ClanView)가 한다.
-- 계약: docs/stages/stage-2b.md §3.8. 문자열은 Config.Strings 를, 한도는 Config.Clan 을 인자로 받는다(하드코딩 금지). require 금지.
-- 서버 값은 표시용이다: 여기서 버튼이 켜져 있어도 확정은 서버가 다시 검증한다(비활성 버튼은 편의일 뿐).
-- 입력은 ClanState.ClientState(서버가 본인에게만 보낸 상태, Seq 병합 완료본)이다.
--
-- ■ 패널 모드(Panel.Mode)
--   "Loading"    state == nil(아직 못 받음): 탭만 보이고 패널은 Strings.Clan.Loading
--   "Verifying"  그 진영 슬롯이 있는데 Verified == false(포인터를 클랜 레코드와 대조하는 중): Strings.Clan.Verifying, 모든 버튼 숨김·비활성
--   "Member"     슬롯이 있고 Verified: 클랜 이름·멤버 수 텍스트·역할(클랜장/멤버), 탈퇴 버튼, 클랜장은 삭제 버튼(확인 단계), 무전 채널 구역(RadioFactions 진영만)
--   "NoClan"     슬롯 없음: '이름으로 가입' 입력 + '만들기' 입력, 이 서버의 클랜 목록(가입 버튼), 안내 Strings.Clan.NoClan(StatusText)
-- ■ 버튼 활성화 규칙: args.Busy(요청 진행 중)이면 모든 버튼 비활성. 만들기·이름으로 가입은 입력이 비어 있지 않을 때만(공백만도 비어 있음 — 사전 검사는 이것뿐, 길이·문자는 서버가 판정).
--   목록 가입 버튼은 Full 이면 비활성 + Strings.Clan.ListFull. 삭제 버튼: 클랜장일 때만 보이고, args.ConfirmingDelete 이면 문구가 Strings.Clan.DeleteConfirm 으로 바뀐다(두 번째 누름이 확정).
--   채널 추가 입력·삭제 버튼은 Slot.CanManageChannels 일 때만 보이고, 채널 수가 cfg.MaxChannels 에 닿으면 추가 버튼 비활성.
-- ■ 현재 진영 강조: Tab.IsCurrent = (그 진영 == args.CurrentFaction). 선택 탭 = args.SelectedFaction(없으면 CurrentFaction, 그것도 없으면 Factions[1]).
-- 서버가 보낸 값은 형식을 방어적으로 읽는다(깨진 값이 와도 화면 전체가 오류로 멈추지 않는다).

local ClanUiState = {}

export type Tab = {
	Faction: string,
	Label: string,
	IsCurrent: boolean,
	IsSelected: boolean,
	MarkerText: string, -- 현재 진영이면 Strings.Clan.CurrentMarker, 아니면 ""
}
export type ListRow = { ClanId: string, Name: string, DetailText: string, ButtonText: string, ButtonEnabled: boolean }
export type ChannelRow = { ChannelId: string, Name: string, CanDelete: boolean, DeleteEnabled: boolean }

export type Panel = {
	Faction: string,
	Mode: string, -- "Loading" | "Verifying" | "Member" | "NoClan"
	StatusText: string, -- Loading/Verifying/NoClan 일 때의 안내 문구, Member 이면 ""
	ClanName: string,
	MemberText: string, -- Strings.Clan.MemberCount(멤버 수, cfg.MaxMembers)
	RoleText: string, -- 클랜장 / 멤버
	IsOwner: boolean,
	LeaveVisible: boolean,
	LeaveEnabled: boolean,
	DeleteVisible: boolean,
	DeleteEnabled: boolean,
	DeleteText: string, -- 확인 단계면 DeleteConfirm, 아니면 Delete
	CreateVisible: boolean,
	CreateEnabled: boolean, -- 입력이 비어 있지 않고 Busy 가 아님(입력값은 args.CreateInput)
	JoinVisible: boolean,
	JoinEnabled: boolean, -- 입력값은 args.JoinInput
	NameHintText: string, -- Strings.Clan.NameHint(cfg.Name 최소·최대)
	ListVisible: boolean,
	ListRows: { ListRow },
	ListEmptyText: string, -- 목록이 비면 Strings.Clan.ListEmpty, 아니면 ""
	ChannelsVisible: boolean, -- Member 이고 ChannelsSupported
	ChannelsNotSupportedText: string, -- Member 인데 괴수처럼 채널이 없는 진영이면 Strings.Clan.ChannelNotSupported, 아니면 ""
	ChannelsCountText: string,
	ChannelRows: { ChannelRow },
	ChannelsEmptyText: string,
	ChannelAddVisible: boolean,
	ChannelAddEnabled: boolean, -- 입력(args.ChannelInput)이 비어 있지 않고, Busy 가 아니고, 채널 수 < cfg.MaxChannels
}

export type ViewModel = {
	Title: string,
	CloseText: string,
	OpenText: string,
	Tabs: { Tab },
	Panel: Panel,
}

export type Args = {
	Strings: any, -- Config.Strings
	Cfg: any, -- Config.Clan
	State: any?, -- ClanState.ClientState (nil = 아직 못 받음)
	Factions: { string }, -- 탭 순서(Names.Faction 값 전부: 민간인 / 군대 / 괴수 순서는 Config 가 아니라 호출자가 넘긴다)
	CurrentFaction: string?,
	SelectedFaction: string?,
	ConfirmingDelete: boolean,
	Busy: boolean,
	CreateInput: string,
	JoinInput: string,
	ChannelInput: string,
}

-- 패널 모드 값. View 가 같은 문자열로 분기한다.
ClanUiState.Modes = table.freeze({
	Loading = "Loading",
	Verifying = "Verifying",
	Member = "Member",
	NoClan = "NoClan",
})

-- 클라이언트가 서버 응답이 없을 때(호출 제한·통신 오류) 쓰는 결과 코드. Strings.Clan.Result.Throttled 와 같은 이름.
ClanUiState.THROTTLED = "Throttled"

local RESULT_FALLBACK = "Invalid"

-- root[경로...] 문자열을 안전하게 꺼낸다(예: textAt(Strings, "Clan", "Result", code)). 중간 표나 값이 없거나 문자열이 아니면 "".
local function textAt(root: any, ...: any): string
	local node: any = root
	for _, key in { ... } do
		if type(node) ~= "table" or type(key) ~= "string" then
			return ""
		end
		node = (node :: { [string]: any })[key]
	end
	if type(node) ~= "string" then
		return ""
	end
	return node
end

-- string.format 이 형식 오류로 멈추지 않게 한다(문구에 잘못된 % 가 있거나 인자가 안 맞으면 ""). 누락·오타는 스펙(정합 검사)이 잡는다.
local function safeFormat(template: string, ...: any): string
	if template == "" then
		return ""
	end
	local ok, text = pcall(string.format, template, ...)
	if ok and type(text) == "string" then
		return text
	end
	return ""
end

-- 유한한 숫자인가(NaN·무한대 제외)
local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 0 이상의 정수로 읽는다(아니면 0)
local function countOf(value: any): number
	if isFinite(value) and value > 0 then
		return math.floor(value)
	end
	return 0
end

local function tableOf(value: any): { [any]: any }
	if type(value) == "table" then
		return value :: { [any]: any }
	end
	return {}
end

-- 입력 문자열이 공백만 있거나 비었는가(앞뒤 공백을 지운 길이가 0). 길이·문자 규칙은 서버(ClanName)가 판정한다.
function ClanUiState.isBlank(text: any): boolean
	if type(text) ~= "string" then
		return true
	end
	return string.match(text :: string, "^%s*$") ~= nil
end

-- 선택 탭을 정한다: selected 가 factions 에 있으면 그것, 아니면 current, 아니면 factions[1].
function ClanUiState.resolveSelected(factions: { string }, current: string?, selected: string?): string
	if selected ~= nil and table.find(factions, selected) ~= nil then
		return selected
	end
	if current ~= nil and table.find(factions, current) ~= nil then
		return current
	end
	return factions[1] or ""
end

-- 결과 코드 → 한국어 메시지. Strings.Clan.Result[code], 모르는 코드는 Result.Invalid. Ok 는 Result.Ok(보통 호출자가 표시하지 않음).
function ClanUiState.messageFor(strings: any, code: any): string
	if type(code) == "string" then
		local text = textAt(strings, "Clan", "Result", code)
		if text ~= "" then
			return text
		end
	end
	return textAt(strings, "Clan", "Result", RESULT_FALLBACK)
end

-- 기본 패널(Loading·Verifying 등): 모든 구역 숨김, 모든 버튼 비활성. 모드에 맞는 칸만 아래에서 채운다.
local function newPanel(faction: string, mode: string, statusText: string): Panel
	return {
		Faction = faction,
		Mode = mode,
		StatusText = statusText,
		ClanName = "",
		MemberText = "",
		RoleText = "",
		IsOwner = false,
		LeaveVisible = false,
		LeaveEnabled = false,
		DeleteVisible = false,
		DeleteEnabled = false,
		DeleteText = "",
		CreateVisible = false,
		CreateEnabled = false,
		JoinVisible = false,
		JoinEnabled = false,
		NameHintText = "",
		ListVisible = false,
		ListRows = {},
		ListEmptyText = "",
		ChannelsVisible = false,
		ChannelsNotSupportedText = "",
		ChannelsCountText = "",
		ChannelRows = {},
		ChannelsEmptyText = "",
		ChannelAddVisible = false,
		ChannelAddEnabled = false,
	}
end

local function buildTabs(args: Args, selected: string): { Tab }
	local tabs: { Tab } = {}
	local markerText = textAt(args.Strings, "Clan", "CurrentMarker")
	for _, faction in args.Factions do
		local isCurrent = args.CurrentFaction ~= nil and faction == args.CurrentFaction
		local label = textAt(args.Strings, "Faction", faction)
		if label == "" then
			label = faction
		end
		table.insert(tabs, {
			Faction = faction,
			Label = label,
			IsCurrent = isCurrent,
			IsSelected = faction == selected,
			MarkerText = if isCurrent then markerText else "",
		})
	end
	return tabs
end

-- 슬롯이 있고 검증된 진영의 패널(클랜 이름·역할·탈퇴·삭제·무전 채널)
local function fillMember(panel: Panel, args: Args, slot: any)
	local strings, cfg = args.Strings, args.Cfg
	local idle = not args.Busy
	local isOwner = slot.IsOwner == true
	panel.ClanName = if type(slot.Name) == "string" then slot.Name else ""
	panel.MemberText =
		safeFormat(textAt(strings, "Clan", "MemberCount"), countOf(slot.MemberCount), countOf(cfg.MaxMembers))
	panel.RoleText = textAt(strings, "Clan", if isOwner then "OwnerBadge" else "MemberBadge")
	panel.IsOwner = isOwner
	panel.LeaveVisible = true
	panel.LeaveEnabled = idle
	panel.DeleteVisible = isOwner
	panel.DeleteEnabled = isOwner and idle
	panel.DeleteText = textAt(strings, "Clan", if isOwner and args.ConfirmingDelete then "DeleteConfirm" else "Delete")

	-- 무전 하위 채널(민간인·군대 클랜만). 지원하지 않는 진영(괴수)은 안내 문구만.
	if cfg.SubchannelsEnabled == false then
		return
	end
	if slot.ChannelsSupported ~= true then
		panel.ChannelsNotSupportedText = textAt(strings, "Clan", "ChannelNotSupported")
		return
	end
	local canManage = slot.CanManageChannels == true
	local rows: { ChannelRow } = {}
	for _, channel in tableOf(slot.Channels) do
		local entry = tableOf(channel)
		if type(entry.Id) == "string" then
			table.insert(rows, {
				ChannelId = entry.Id,
				Name = if type(entry.Name) == "string" then entry.Name else "",
				CanDelete = canManage,
				DeleteEnabled = canManage and idle,
			})
		end
	end
	panel.ChannelsVisible = true
	panel.ChannelRows = rows
	panel.ChannelsCountText = safeFormat(textAt(strings, "Clan", "ChannelsCount"), #rows, countOf(cfg.MaxChannels))
	panel.ChannelsEmptyText = if #rows == 0 then textAt(strings, "Clan", "ChannelsEmpty") else ""
	panel.ChannelAddVisible = canManage
	panel.ChannelAddEnabled = canManage
		and idle
		and not ClanUiState.isBlank(args.ChannelInput)
		and #rows < countOf(cfg.MaxChannels)
end

-- 슬롯이 없는 진영의 패널(이름으로 가입·만들기·이 서버의 클랜 목록)
local function fillNoClan(panel: Panel, args: Args, list: any)
	local strings, cfg = args.Strings, args.Cfg
	local idle = not args.Busy
	local nameCfg = tableOf(cfg.Name)
	panel.CreateVisible = true
	panel.CreateEnabled = idle and not ClanUiState.isBlank(args.CreateInput)
	panel.JoinVisible = true
	panel.JoinEnabled = idle and not ClanUiState.isBlank(args.JoinInput)
	panel.NameHintText =
		safeFormat(textAt(strings, "Clan", "NameHint"), countOf(nameCfg.MinLength), countOf(nameCfg.MaxLength))
	panel.ListVisible = true
	local maxMembers = countOf(cfg.MaxMembers)
	local rows: { ListRow } = {}
	for _, item in tableOf(list) do
		local entry = tableOf(item)
		if type(entry.ClanId) == "string" then
			local full = entry.Full == true
			table.insert(rows, {
				ClanId = entry.ClanId,
				Name = if type(entry.Name) == "string" then entry.Name else "",
				DetailText = safeFormat(
					textAt(strings, "Clan", "ListMembers"),
					countOf(entry.MemberCount),
					maxMembers,
					countOf(entry.OnlineCount)
				),
				ButtonText = textAt(strings, "Clan", if full then "ListFull" else "JoinButton"),
				ButtonEnabled = idle and not full,
			})
		end
	end
	panel.ListRows = rows
	panel.ListEmptyText = if #rows == 0 then textAt(strings, "Clan", "ListEmpty") else ""
end

function ClanUiState.compute(args: Args): ViewModel
	local strings = args.Strings
	local selected = ClanUiState.resolveSelected(args.Factions, args.CurrentFaction, args.SelectedFaction)
	local modes = ClanUiState.Modes

	local panel: Panel
	if args.State == nil then
		panel = newPanel(selected, modes.Loading, textAt(strings, "Clan", "Loading"))
	else
		local state = tableOf(args.State)
		local slot = tableOf(state.Slots)[selected]
		if type(slot) == "table" then
			if (slot :: any).Verified ~= true then
				panel = newPanel(selected, modes.Verifying, textAt(strings, "Clan", "Verifying"))
			else
				panel = newPanel(selected, modes.Member, "")
				fillMember(panel, args, slot)
			end
		else
			panel = newPanel(selected, modes.NoClan, textAt(strings, "Clan", "NoClan"))
			fillNoClan(panel, args, tableOf(state.Lists)[selected])
		end
	end

	return {
		Title = textAt(strings, "Clan", "Title"),
		CloseText = textAt(strings, "Clan", "Close"),
		OpenText = textAt(strings, "Clan", "OpenButton"),
		Tabs = buildTabs(args, selected),
		Panel = panel,
	}
end

return ClanUiState
