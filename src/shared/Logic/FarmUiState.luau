--!strict
-- [순수] 민간인 파밍 토스트·차고 창의 상태·문구·배치(10a단계 farm-logic). 계약: docs/stages/stage-10a.md §3.5·§3.6, 결정 D-254·D-255. 클라이언트 FarmController·Ui/FarmToastView·Ui/FarmGarageView 가 쓴다(8단계 BaseUiState·6a VehicleUiState 와 같은 패턴).
-- 사양: "PC·모바일 모두 지원". 화면 크기는 'UIScale 적용 전 px'(다른 View 와 같은 규약). 서버 값은 표시용이다(파밍·소환 판정은 서버).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 설정 오류(Strings 키 누락·Config 값 비유한)는 error, 외부 값(서버 페이로드·Attribute)은 오류 없이 nil/안전하게.
-- 차고 열기 버튼의 자리는 이 모듈이 계산하지 않는다: 연결부가 VehicleUiState.openButtonRect(Config.Ui 전체, screen) 를 그대로 쓴다(군인의 '차량 소환' 버튼과 같은 자리). 토스트 줄 자리는 BaseUiState.toastRects(Config.Ui.FarmToast, screen, 열기 버튼 영역, count, { Avoid }) 를 그대로 쓴다.
--
-- ■ Snapshot = { Seq: number, Vehicles: { [Id]: number }, Mods: { [Id]: number }, CooldownEndsAt: number(서버 시각, 쿨다운이 없으면 0), CurrentVehicleId: string? } — 서버 Farm.GetState 응답·Farm.State 이벤트 페이로드.
-- ■ parseSnapshot(clientCfg, payload) → Snapshot?: payload 가 표이고 Seq 가 유한한 숫자, CooldownEndsAt 이 유한한 비음수, Vehicles·Mods 가 표(키 = 길이 1..clientCfg.MaxIdLength 문자열, 값 = 양의 정수), CurrentVehicleId 가 nil 이거나 그 길이의 문자열이어야 한다. 하나라도 어긋나면 nil. 남는 필드는 무시, 새 표를 돌려준다. clientCfg = Config.Farm.Client.
-- ■ acceptSnapshot(lastSeq, seq) → boolean: seq 가 유한한 숫자이고 lastSeq 가 nil 이거나 seq > lastSeq 일 때만 true(같은 번호·옛 번호는 버린다).
-- ■ Result = { Kind: string(Names.FarmResult 값), ItemId: string?, Code: string } — 서버 Farm.Result 페이로드.
-- ■ parseResult(clientCfg, payload) → Result?: payload 가 표이고 Kind 가 "Weapon"|"Vehicle"|"Mod"|"Empty"|"Rejected" 중 하나. Weapon/Vehicle/Mod 는 ItemId 가 길이 1..MaxIdLength 문자열이어야 하고, Rejected 는 Code 가 길이 1..MaxIdLength 문자열이어야 한다(Code 가 없으면 Weapon/Vehicle/Mod 는 "Ok", Empty 는 "Empty"). 어긋나면 nil. 새 표.
-- ■ itemName(strings, itemId) → string: Strings.Items[itemId].Name, 없으면 itemId.
-- ■ toastMessage(strings, result) → (string, string): (문구, 종류 "Got"|"Empty"|"Rejected"). Weapon/Vehicle/Mod → format(Strings.Farm.Toast.<Kind>, itemName) 종류 Got. Empty → Toast.Empty 종류 Empty. Rejected → Toast.Rejected[Code] 없으면 Toast.Rejected.Unknown, 종류 Rejected. strings = Config.Strings(전체).
-- ■ toastCompute(input) → { Rows: { ToastRow } }: input = { Toasts: { { Key: string, Result: Result, At: number } }, Now: number(os.clock), CfgClient: Config.Farm.Client, UiCfg: Config.Ui.FarmToast, Strings }.
--     표시 대상 = 0 <= Now - At < CfgClient.ToastSeconds 인 것 중 가장 최근 CfgClient.MaxVisible 개, 순서 = At 내림차순(같으면 입력 뒤쪽이 위). ToastRow = { Key, Text, Kind, Alpha }. 남은 시간 = ToastSeconds - (Now - At). Alpha = 1(남은 시간 >= UiCfg.FadeSeconds) 아니면 남은 시간 / FadeSeconds.
-- ■ resultMessage(strings, code) → (string, boolean): 소환 결과 코드 → (문구, 오류인가). "Ok" → (Strings.Farm.Garage.OkMessage, false), Results[code] 있으면 (그 문구, true), 없으면 Results.Error.
-- ■ garageCompute(input) → GarageViewModel. input = { Faction: string?, CivilianFaction: string, Phase: string?, AlivePhase: string, Registry: Data/Vehicles, Strings, Unlocked: { [Id]: boolean }?, ModOrder: { string }, Snapshot: Snapshot?, Now: number(workspace:GetServerTimeNow()), Result: { Code: string, At: number }?, ResultClearSeconds: number }
--     ButtonVisible = Faction == CivilianFaction ∧ Phase == AlivePhase. ButtonText = Strings.Farm.Garage.OpenButton. ButtonVisible 이 false 면 Rows·ModRows 는 빈 목록이다.
--     Rows = Registry.List 순서에서 Info.Faction == CivilianFaction 인 차량마다 GarageRow { VehicleId, Name(itemName), Desc(Strings.Items[id].Desc 없으면 ""), SourceText, Status, StatusText, CanSummon, IsCurrent(Snapshot.CurrentVehicleId == VehicleId) }.
--       farmed = Snapshot.Vehicles[id] or 0, unlocked = Unlocked[id] == true(Unlocked nil 이면 false). SourceText = unlocked → SourceUnlocked, farmed > 0 → format(SourceFarmed, farmed), 둘 다 아니면 SourceNone(해금과 파밍이 둘 다 있으면 SourceUnlocked).
--       Status 순서: "NotOwned"(unlocked 도 아니고 farmed == 0) → "Unknown"(Snapshot == nil) → "Cooldown"(Snapshot.CooldownEndsAt - Now > 0, StatusText = format(StatusCooldown, ceil(남은 초))) → "Ready". CanSummon = Status == "Ready". StatusText 는 Ready/NotOwned/Unknown 이 각각 StatusReady/StatusNotOwned/StatusUnknown.
--       (Disabled — Config.Vehicle.Summon.EnabledClasses 가 꺼진 종류 — 는 클라이언트가 모른다: 서버가 Disabled 로 거절하면 결과 메시지로 보인다. 그래서 StatusDisabled 문자열은 예약이고 이 계산은 쓰지 않는다.)
--     ModRows = ModOrder 순서에서 Snapshot.Mods[id] > 0 인 부품만 { ItemId, Name, Count, Text = format(ModCount, 이름, 개수) }. Snapshot 이 nil 이면 빈 목록.
--     CurrentText = Snapshot.CurrentVehicleId 가 있으면 format(Current, 이름). HintText = Strings.Farm.Garage.Hint. EmptyVehiclesText = Rows 가 비었을 때만 Strings.Farm.Garage.EmptyVehicles(아니면 nil), EmptyModsText = ModRows 가 비었을 때만 EmptyMods.
--     MessageText/MessageIsError = Result 가 있고 0 <= Now - Result.At < ResultClearSeconds 일 때 resultMessage(Result.Code), 아니면 nil/false. (Result.At 도 서버 시각 기준 = 클라이언트가 응답을 받은 GetServerTimeNow.)
-- ■ panelRect(ui, screen, vehicleRowCount, modRowCount) → Rect: ui = Config.Ui.FarmGarage. 화면 가운데. 폭 = max(0, min(PanelWidth, screen.w - 2 × Padding)), 높이 = max(0, min(내용 높이, screen.h × PanelMaxHeightScale)).
--     내용 높이 = 2 × Padding + TitleHeight + MessageHeight + HeaderHeight(차량) + 차량 줄들(n × RowHeight + (n-1) × RowGap, n=0 이면 0) + HeaderHeight(부품) + 부품 줄들(m × ModRowHeight + (m-1) × RowGap, m=0 이면 ModRowHeight 한 줄(빈 안내 문구 자리)) + CloseButtonSize[2] + 항목 사이 간격(Padding 단위) × (항목 수 - 1).
--     항목 = 제목·결과 메시지·차량 구역(제목+줄들)·부품 구역(제목+줄들)·닫기 버튼 5개 → 간격 4곳. 줄 수가 음수·비유한이면 0.

local FarmUiState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
export type Snapshot = {
	Seq: number,
	Vehicles: { [string]: number },
	Mods: { [string]: number },
	CooldownEndsAt: number,
	CurrentVehicleId: string?,
}
export type Result = { Kind: string, ItemId: string?, Code: string }
export type ToastRow = { Key: string, Text: string, Kind: string, Alpha: number }
export type GarageRow = {
	VehicleId: string,
	Name: string,
	Desc: string,
	SourceText: string,
	Status: string, -- "NotOwned" | "Unknown" | "Cooldown" | "Ready"
	StatusText: string,
	CanSummon: boolean,
	IsCurrent: boolean,
}
export type ModRow = { ItemId: string, Name: string, Count: number, Text: string }
export type GarageViewModel = {
	ButtonVisible: boolean,
	ButtonText: string,
	Rows: { GarageRow },
	ModRows: { ModRow },
	CurrentText: string?,
	HintText: string,
	EmptyVehiclesText: string?,
	EmptyModsText: string?,
	MessageText: string?,
	MessageIsError: boolean,
}
export type ToastInput = {
	Toasts: { { Key: string, Result: Result, At: number } },
	Now: number,
	CfgClient: any,
	UiCfg: any,
	Strings: any,
}
export type GarageInput = {
	Faction: string?,
	CivilianFaction: string,
	Phase: string?,
	AlivePhase: string,
	Registry: any,
	Strings: any,
	Unlocked: { [string]: boolean }?,
	ModOrder: { string },
	Snapshot: Snapshot?,
	Now: number,
	Result: { Code: string, At: number }?,
	ResultClearSeconds: number,
}

-- 토스트 종류(ToastRow.Kind)와 줄 상태 이름. Names.FarmResult·FarmSite.Code 와 같은 문자열(farm_config.spec 가 일치를 검사)
FarmUiState.ResultKinds = { "Weapon", "Vehicle", "Mod", "Empty", "Rejected" }
FarmUiState.ToastKind = { Got = "Got", Empty = "Empty", Rejected = "Rejected" }
FarmUiState.RowStatus = { NotOwned = "NotOwned", Unknown = "Unknown", Cooldown = "Cooldown", Ready = "Ready" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isPositiveInteger(value: any): boolean
	return isFinite(value) and value > 0 and value == math.floor(value)
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("FarmUiState: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function tableOf(tbl: any, key: string, where: string): any
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" then
		error("FarmUiState: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function stringOf(tbl: any, key: string, where: string): string
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "string" then
		error("FarmUiState: " .. where .. "." .. key .. " 문자열이 없다", 3)
	end
	return value
end

-- 길이 1..maxLength 의 문자열인가
local function isId(value: any, maxLength: number): boolean
	return type(value) == "string" and #value >= 1 and #value <= maxLength
end

-- { [Id] = 양의 정수 } 표를 검사해 새 표로 복사한다(어긋나면 nil)
local function copyCounts(source: any, maxLength: number): { [string]: number }?
	if type(source) ~= "table" then
		return nil
	end
	local copy: { [string]: number } = {}
	for key, amount in source do
		if not isId(key, maxLength) or not isPositiveInteger(amount) then
			return nil
		end
		copy[key] = amount
	end
	return copy
end

function FarmUiState.parseSnapshot(clientCfg: any, payload: any): Snapshot?
	local maxLength = numberOf(clientCfg, "MaxIdLength", "clientCfg")
	if type(payload) ~= "table" then
		return nil
	end
	local seq = payload.Seq
	local cooldownEndsAt = payload.CooldownEndsAt
	if not isFinite(seq) or not isFinite(cooldownEndsAt) or cooldownEndsAt < 0 then
		return nil
	end
	local vehicles = copyCounts(payload.Vehicles, maxLength)
	local mods = copyCounts(payload.Mods, maxLength)
	if vehicles == nil or mods == nil then
		return nil
	end
	local current = payload.CurrentVehicleId
	if current ~= nil and not isId(current, maxLength) then
		return nil
	end
	return {
		Seq = seq,
		Vehicles = vehicles,
		Mods = mods,
		CooldownEndsAt = cooldownEndsAt,
		CurrentVehicleId = current,
	}
end

function FarmUiState.acceptSnapshot(lastSeq: number?, seq: any): boolean
	if not isFinite(seq) then
		return false
	end
	return lastSeq == nil or seq > lastSeq
end

function FarmUiState.parseResult(clientCfg: any, payload: any): Result?
	local maxLength = numberOf(clientCfg, "MaxIdLength", "clientCfg")
	if type(payload) ~= "table" then
		return nil
	end
	local kind = payload.Kind
	local known = false
	for _, name in FarmUiState.ResultKinds do
		if name == kind then
			known = true
		end
	end
	if not known then
		return nil
	end

	local code = payload.Code
	if code ~= nil and not isId(code, maxLength) then
		return nil
	end
	if kind == "Rejected" then
		if code == nil then
			return nil
		end
		return { Kind = kind, ItemId = nil, Code = code }
	elseif kind == "Empty" then
		return { Kind = kind, ItemId = nil, Code = code or "Empty" }
	end
	-- Weapon / Vehicle / Mod
	if not isId(payload.ItemId, maxLength) then
		return nil
	end
	return { Kind = kind, ItemId = payload.ItemId, Code = code or "Ok" }
end

function FarmUiState.itemName(strings: any, itemId: string): string
	local items: any = if type(strings) == "table" then strings.Items else nil
	local entry: any = if type(items) == "table" then items[itemId] else nil
	if type(entry) == "table" and type(entry.Name) == "string" then
		return entry.Name
	end
	return itemId
end

function FarmUiState.toastMessage(strings: any, result: Result): (string, string)
	local toast = tableOf(tableOf(strings, "Farm", "Strings"), "Toast", "Strings.Farm")
	local kind = result.Kind
	if kind == "Weapon" or kind == "Vehicle" or kind == "Mod" then
		local name = FarmUiState.itemName(strings, result.ItemId or "")
		return string.format(stringOf(toast, kind, "Strings.Farm.Toast"), name), FarmUiState.ToastKind.Got
	elseif kind == "Empty" then
		return stringOf(toast, "Empty", "Strings.Farm.Toast"), FarmUiState.ToastKind.Empty
	elseif kind == "Rejected" then
		local rejected = tableOf(toast, "Rejected", "Strings.Farm.Toast")
		local text = rejected[result.Code]
		if type(text) ~= "string" then
			text = stringOf(rejected, "Unknown", "Strings.Farm.Toast.Rejected")
		end
		return text, FarmUiState.ToastKind.Rejected
	end
	error("FarmUiState: 알 수 없는 결과 종류: " .. tostring(kind), 2)
end

function FarmUiState.toastCompute(input: ToastInput): { Rows: { ToastRow } }
	local toastSeconds = numberOf(input.CfgClient, "ToastSeconds", "CfgClient")
	local maxVisible = numberOf(input.CfgClient, "MaxVisible", "CfgClient")
	local fadeSeconds = numberOf(input.UiCfg, "FadeSeconds", "UiCfg")

	-- 표시 대상(보이는 시간 안) — 입력 순서를 기억해 같은 At 은 뒤쪽이 위로 온다
	local alive: { { Index: number, Toast: any } } = {}
	for index, toast in input.Toasts do
		local age = input.Now - toast.At
		if age >= 0 and age < toastSeconds then
			table.insert(alive, { Index = index, Toast = toast })
		end
	end
	table.sort(alive, function(a, b)
		if a.Toast.At ~= b.Toast.At then
			return a.Toast.At > b.Toast.At
		end
		return a.Index > b.Index
	end)

	local rows: { ToastRow } = {}
	for position = 1, math.min(#alive, math.max(0, math.floor(maxVisible))) do
		local toast = alive[position].Toast
		local remaining = toastSeconds - (input.Now - toast.At)
		local text, kind = FarmUiState.toastMessage(input.Strings, toast.Result)
		table.insert(rows, {
			Key = toast.Key,
			Text = text,
			Kind = kind,
			Alpha = if remaining >= fadeSeconds then 1 else remaining / fadeSeconds,
		})
	end
	return { Rows = rows }
end

function FarmUiState.resultMessage(strings: any, code: string): (string, boolean)
	local garage = tableOf(tableOf(strings, "Farm", "Strings"), "Garage", "Strings.Farm")
	if code == "Ok" then
		return stringOf(garage, "OkMessage", "Strings.Farm.Garage"), false
	end
	local results = tableOf(garage, "Results", "Strings.Farm.Garage")
	local text = results[code]
	if type(text) == "string" then
		return text, true
	end
	local vehicleResults = if type(strings.Vehicle) == "table" then strings.Vehicle.Results else nil
	if type(vehicleResults) == "table" and type(vehicleResults[code]) == "string" then
		return vehicleResults[code], true
	end
	return stringOf(results, "Error", "Strings.Farm.Garage.Results"), true
end

function FarmUiState.garageCompute(input: GarageInput): GarageViewModel
	local strings = input.Strings
	local garage = tableOf(tableOf(strings, "Farm", "Strings"), "Garage", "Strings.Farm")
	local snapshot = input.Snapshot
	local now = input.Now
	local visible = input.Faction ~= nil
		and input.Faction == input.CivilianFaction
		and input.Phase ~= nil
		and input.Phase == input.AlivePhase

	local rows: { GarageRow } = {}
	local modRows: { ModRow } = {}
	if visible then
		local items: any = if type(strings) == "table" then strings.Items else nil
		local list = tableOf(input.Registry, "List", "Registry")
		local infos = tableOf(input.Registry, "Info", "Registry")
		local unlockedSet: { [string]: boolean } = input.Unlocked or {}
		for _, vehicleId in list do
			local info = infos[vehicleId]
			if info == nil or info.Faction ~= input.CivilianFaction then
				continue
			end
			local farmed = if snapshot ~= nil then snapshot.Vehicles[vehicleId] or 0 else 0
			local unlocked = unlockedSet[vehicleId] == true

			local sourceText
			if unlocked then
				sourceText = stringOf(garage, "SourceUnlocked", "Strings.Farm.Garage")
			elseif farmed > 0 then
				sourceText = string.format(stringOf(garage, "SourceFarmed", "Strings.Farm.Garage"), farmed)
			else
				sourceText = stringOf(garage, "SourceNone", "Strings.Farm.Garage")
			end

			local status, statusText
			if not unlocked and farmed == 0 then
				status = FarmUiState.RowStatus.NotOwned
				statusText = stringOf(garage, "StatusNotOwned", "Strings.Farm.Garage")
			elseif snapshot == nil then
				status = FarmUiState.RowStatus.Unknown
				statusText = stringOf(garage, "StatusUnknown", "Strings.Farm.Garage")
			elseif snapshot.CooldownEndsAt - now > 0 then
				status = FarmUiState.RowStatus.Cooldown
				statusText = string.format(
					stringOf(garage, "StatusCooldown", "Strings.Farm.Garage"),
					math.ceil(snapshot.CooldownEndsAt - now)
				)
			else
				status = FarmUiState.RowStatus.Ready
				statusText = stringOf(garage, "StatusReady", "Strings.Farm.Garage")
			end

			local entry: any = if type(items) == "table" then items[vehicleId] else nil
			local desc = if type(entry) == "table" and type(entry.Desc) == "string" then entry.Desc else ""
			table.insert(rows, {
				VehicleId = vehicleId,
				Name = FarmUiState.itemName(strings, vehicleId),
				Desc = desc,
				SourceText = sourceText,
				Status = status,
				StatusText = statusText,
				CanSummon = status == FarmUiState.RowStatus.Ready,
				IsCurrent = snapshot ~= nil and snapshot.CurrentVehicleId == vehicleId,
			})
		end

		if snapshot ~= nil then
			for _, modId in input.ModOrder do
				local count = snapshot.Mods[modId] or 0
				if count > 0 then
					local name = FarmUiState.itemName(strings, modId)
					table.insert(modRows, {
						ItemId = modId,
						Name = name,
						Count = count,
						Text = string.format(stringOf(garage, "ModCount", "Strings.Farm.Garage"), name, count),
					})
				end
			end
		end
	end

	local currentText: string? = nil
	if snapshot ~= nil and snapshot.CurrentVehicleId ~= nil then
		currentText = string.format(
			stringOf(garage, "Current", "Strings.Farm.Garage"),
			FarmUiState.itemName(strings, snapshot.CurrentVehicleId)
		)
	end

	local messageText: string? = nil
	local messageIsError = false
	local result = input.Result
	if result ~= nil then
		local age = now - result.At
		if age >= 0 and age < input.ResultClearSeconds then
			messageText, messageIsError = FarmUiState.resultMessage(strings, result.Code)
		end
	end

	return {
		ButtonVisible = visible,
		ButtonText = stringOf(garage, "OpenButton", "Strings.Farm.Garage"),
		Rows = rows,
		ModRows = modRows,
		CurrentText = currentText,
		HintText = stringOf(garage, "Hint", "Strings.Farm.Garage"),
		EmptyVehiclesText = if #rows == 0 then stringOf(garage, "EmptyVehicles", "Strings.Farm.Garage") else nil,
		EmptyModsText = if #modRows == 0 then stringOf(garage, "EmptyMods", "Strings.Farm.Garage") else nil,
		MessageText = messageText,
		MessageIsError = messageIsError,
	}
end

local function rowCount(value: any): number
	if not isFinite(value) or value < 0 then
		return 0
	end
	return math.floor(value)
end

-- n 줄의 높이(줄 사이 간격 포함). n == 0 이면 0
local function stackHeight(count: number, rowHeight: number, gap: number): number
	if count <= 0 then
		return 0
	end
	return count * rowHeight + (count - 1) * gap
end

function FarmUiState.panelRect(ui: any, screen: Screen, vehicleRowCount: number, modRowCount: number): Rect
	local padding = numberOf(ui, "Padding", "ui")
	local rowGap = numberOf(ui, "RowGap", "ui")
	local modRowHeight = numberOf(ui, "ModRowHeight", "ui")
	local closeSize: any = ui.CloseButtonSize
	if type(closeSize) ~= "table" or not isFinite(closeSize[2]) then
		error("FarmUiState: ui.CloseButtonSize 는 { 너비, 높이 } 여야 한다", 2)
	end
	local vehicles = rowCount(vehicleRowCount)
	local mods = rowCount(modRowCount)

	local content = 2 * padding
		+ numberOf(ui, "TitleHeight", "ui")
		+ numberOf(ui, "MessageHeight", "ui")
		+ numberOf(ui, "HeaderHeight", "ui") * 2
		+ stackHeight(vehicles, numberOf(ui, "RowHeight", "ui"), rowGap)
		+ (if mods == 0 then modRowHeight else stackHeight(mods, modRowHeight, rowGap))
		+ closeSize[2]
		+ padding * 4

	local width = math.max(0, math.min(numberOf(ui, "PanelWidth", "ui"), screen.w - 2 * padding))
	local height = math.max(0, math.min(content, screen.h * numberOf(ui, "PanelMaxHeightScale", "ui")))
	return { x = (screen.w - width) / 2, y = (screen.h - height) / 2, w = width, h = height }
end

return FarmUiState
