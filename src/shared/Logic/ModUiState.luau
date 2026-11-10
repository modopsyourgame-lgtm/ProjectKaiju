--!strict
-- [순수] 차고 창 '개조' 탭의 상태·문구·배치(10b단계 bm-logic). 계약: docs/stages/stage-10b.md §3.6·§6, 결정 D-276·D-278. 클라이언트 FarmController(차고 창 탭 확장)·Ui/FarmGarageView 가 쓴다(10a FarmUiState 와 같은 패턴).
-- 사양: "차량 개조(민간인만 …)", "PC 와 모바일 모두 지원". 서버 값은 표시용이다(설치 판정·소모는 서버 ModService/ModRules).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 대상 차량 Instance 는 불투명 값(Target)으로만 다룬다(Instance 판정은 연결부가 isInstance 로 주입). 설정 오류(Strings 키 누락·Config 값 비유한)는 error, 외부 값(서버 페이로드)은 오류 없이 nil/안전하게.
-- registry = Data/Mods, cfg = Config.Mod, clientCfg = Config.Mod.Client, strings = Config.Strings(전체), ui = Config.Ui.ModTab, garageUi = Config.Ui.FarmGarage.
--
-- ■ Snapshot = { Seq: number, Target: any?(서버가 고른 가장 가까운 개조 가능 차량 Model — 없으면 nil), TargetVehicleId: string?, Installed: { [modId]: boolean }, CooldownEndsAt: number(서버 시각, 없으면 0), OwnedWeapons: { [Wpn 상품 ID]: boolean }(그 무기를 해금했거나 지금 소지품에 가진 것) }.
--     Mod.GetState 응답. Target 이 nil 이면 TargetVehicleId 도 nil.
-- ■ parseSnapshot(clientCfg, registry, payload, isInstance) → Snapshot?: payload 가 표이고 Seq 가 유한한 숫자, CooldownEndsAt 이 유한한 비음수, Installed 의 키가 registry.Info 에 있는 ID 이고 값이 true, OwnedWeapons 의 키가 길이 1..MaxIdLength 문자열이고 값이 true,
--     Target 이 nil 이거나 isInstance(Target) 이 true 이고 TargetVehicleId 가 길이 1..MaxIdLength 문자열(Target 이 있으면 필수)이어야 한다. 어긋나면 nil(새 표). acceptSnapshot(lastSeq, seq) → boolean: BuildUiState.acceptSnapshot 과 같은 규칙.
-- ■ tabCompute(input) → TabViewModel. input = { Snapshot: Snapshot?, Registry, Cfg, Strings, FarmMods: { [modId]: number }?(Farm.GetState 스냅샷의 Mods — 없으면 nil = 파밍 부품 0), Unlocked: { [modId]: boolean }?(프로필 해금 표 — nil = 모두 미해금),
--       Now: number(서버 시각), Result: { Code: string, Ok: boolean, At: number }?, ResultClearSeconds: number, SelectedOption: string?(무기 거치에서 고른 무기 상품 ID), WeaponItemOrder: { string }(무기 선택 줄 순서 = Cfg.WeaponMount.Allowed 의 키를 Data/Weapons.List 순으로) }.
--     TargetText = Snapshot 이 있고 Target 이 있으면 format(Strings.Mod.Target, 차량 이름 = Strings.Items[TargetVehicleId].Name 없으면 ID), 아니면 Strings.Mod.NoTarget.
--     Rows = Registry.List 순서마다 ModRow { ModId, Name(Strings.Items[id].Name), Desc, SourceText, Status, StatusText, CanInstall, NeedsOption(Info.Options == true), Installed }.
--       unlocked = Unlocked[id] == true, farmed = FarmMods[id] or 0. SourceText = unlocked → Strings.Mod.SourceUnlocked, farmed > 0 → format(SourceFarmed, farmed), 둘 다 아니면 SourceNone(둘 다 있으면 SourceUnlocked).
--       Status 순서(첫 해당): "Installed"(Snapshot 이 있고 Installed[id]) → "Unknown"(Snapshot == nil) → "NoTarget"(Snapshot.Target == nil) → "NoPart"(unlocked 도 farmed > 0 도 아님) → "Cooldown"(Snapshot.CooldownEndsAt - Now > 0, StatusText = format(StatusCooldown, ceil(남은 초))) → "Ready".
--       StatusText 는 Installed/NoTarget/NoPart/Unknown/Ready 가 각각 StatusInstalled/StatusNoTarget/StatusNoPart/StatusUnknown/StatusReady. CanInstall = Status == "Ready" ∧ (NeedsOption 이면 SelectedOption 이 OwnedWeapons 에 true 로 있고 Cfg.WeaponMount.Allowed 의 키).
--     OptionVisible = Rows 중 NeedsOption 인 줄이 Status "Ready"(또는 "Cooldown")인가. OptionRows = WeaponItemOrder 마다 { ItemId, Name(Strings.Items[id].Name), Owned(Snapshot.OwnedWeapons[id] == true), Selected(SelectedOption == id), StatusText(Owned 가 아니면 Strings.Mod.OptionNotOwned, 아니면 "") }.
--     OptionVisible 이 false 면 OptionRows 는 빈 목록. HintText = Strings.Mod.Hint. MessageText/MessageIsError = Result 가 있고 0 <= Now - Result.At < ResultClearSeconds 일 때: Ok 면 (Strings.Mod.OkMessage, false), 아니면 (Strings.Mod.Results[Code] 없으면 .Error, true). 아니면 nil/false.
-- ■ resultMessage(strings, code) → (string, boolean): "Ok" → (Strings.Mod.OkMessage, false), Results[code] 있으면 (그 문구, true), 없으면 Results.Error.
-- ■ panelRect(garageUi, ui, screen, rowCount, optionRowCount) → Rect: '개조' 탭이 열린 차고 창. 폭 = max(0, min(garageUi.PanelWidth, screen.w - 2 × garageUi.Padding)), 높이 = max(0, min(내용 높이, screen.h × garageUi.PanelMaxHeightScale)), 화면 가운데.
--     내용 높이 = 2 × garageUi.Padding + garageUi.TitleHeight + ui.TabHeight + garageUi.MessageHeight + ui.TargetHeight + 개조 줄들(n × ui.RowHeight + (n-1) × ui.RowGap, n = 0 이면 0) + (optionRowCount >= 1 이면 garageUi.HeaderHeight + m × ui.OptionRowHeight + (m-1) × ui.RowGap, 아니면 0) + garageUi.CloseButtonSize[2] + 항목 사이 간격(garageUi.Padding 단위) × (항목 수 - 1).
--     항목 = 제목·탭 줄·결과 메시지·대상 줄·개조 줄 묶음·(무기 선택 구역: optionRowCount >= 1 일 때만)·닫기 버튼 → 6곳 또는 7곳. 줄 수가 음수·비유한이면 0.
-- ■ tabRects(garageUi, ui, panel) → { Garage: Rect, Mods: Rect }: 탭 버튼 둘(차고 | 개조)의 자리. panel = panelRect 결과. 제목 줄 아래, ui.TabButtonSize, 가운데 모아 정렬, 간격 garageUi.Padding. 패널 안쪽 너비가 모자라면 버튼 너비를 줄인다(높이 ui.TabButtonSize[2] 유지).

local ModUiState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
export type Snapshot = {
	Seq: number,
	Target: any?,
	TargetVehicleId: string?,
	Installed: { [string]: boolean },
	CooldownEndsAt: number,
	OwnedWeapons: { [string]: boolean },
}
export type ModRow = {
	ModId: string,
	Name: string,
	Desc: string,
	SourceText: string,
	Status: string, -- "Installed" | "Unknown" | "NoTarget" | "NoPart" | "Cooldown" | "Ready"
	StatusText: string,
	CanInstall: boolean,
	NeedsOption: boolean,
	Installed: boolean,
}
export type OptionRow = { ItemId: string, Name: string, Owned: boolean, Selected: boolean, StatusText: string }
export type TabViewModel = {
	TargetText: string,
	Rows: { ModRow },
	OptionVisible: boolean,
	OptionRows: { OptionRow },
	HintText: string,
	MessageText: string?,
	MessageIsError: boolean,
}

ModUiState.RowStatus = {
	Installed = "Installed",
	Unknown = "Unknown",
	NoTarget = "NoTarget",
	NoPart = "NoPart",
	Cooldown = "Cooldown",
	Ready = "Ready",
}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isId(value: any, maxLength: number): boolean
	return type(value) == "string" and #value >= 1 and #value <= maxLength
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("ModUiState: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function tableOf(tbl: any, key: string, where: string): any
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" then
		error("ModUiState: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function stringOf(tbl: any, key: string, where: string): string
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "string" then
		error("ModUiState: " .. where .. "." .. key .. " 문자열이 없다", 3)
	end
	return value
end

local function pairOf(tbl: any, key: string, where: string): (number, number)
	local value = tableOf(tbl, key, where)
	if not isFinite(value[1]) or not isFinite(value[2]) then
		error("ModUiState: " .. where .. "." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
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

-- 상품 이름: Strings.Items[id].Name, 없으면 ID 그대로
local function itemName(strings: any, itemId: string): string
	local items = tableOf(strings, "Items", "Strings")
	local entry = items[itemId]
	if type(entry) == "table" and type(entry.Name) == "string" then
		return entry.Name
	end
	return itemId
end

function ModUiState.parseSnapshot(clientCfg: any, registry: any, payload: any, isInstance: (any) -> boolean): Snapshot?
	local maxLength = numberOf(clientCfg, "MaxIdLength", "clientCfg")
	if type(payload) ~= "table" then
		return nil
	end
	local seq, cooldownEndsAt = payload.Seq, payload.CooldownEndsAt
	if not isFinite(seq) or not isFinite(cooldownEndsAt) or cooldownEndsAt < 0 then
		return nil
	end
	if type(payload.Installed) ~= "table" or type(payload.OwnedWeapons) ~= "table" then
		return nil
	end
	local installed: { [string]: boolean } = {}
	for modId, flag in payload.Installed do
		if type(modId) ~= "string" or type(registry.Info[modId]) ~= "table" or flag ~= true then
			return nil
		end
		installed[modId] = true
	end
	local owned: { [string]: boolean } = {}
	for itemId, flag in payload.OwnedWeapons do
		if not isId(itemId, maxLength) or flag ~= true then
			return nil
		end
		owned[itemId] = true
	end
	local target = payload.Target
	local targetVehicleId = nil
	if target ~= nil then
		if not isInstance(target) or not isId(payload.TargetVehicleId, maxLength) then
			return nil
		end
		targetVehicleId = payload.TargetVehicleId
	end
	return {
		Seq = seq,
		Target = target,
		TargetVehicleId = targetVehicleId,
		Installed = installed,
		CooldownEndsAt = cooldownEndsAt,
		OwnedWeapons = owned,
	}
end

function ModUiState.acceptSnapshot(lastSeq: number?, seq: any): boolean
	if not isFinite(seq) then
		return false
	end
	return lastSeq == nil or seq > lastSeq
end

function ModUiState.resultMessage(strings: any, code: any): (string, boolean)
	local mod = tableOf(strings, "Mod", "Strings")
	if code == "Ok" then
		return stringOf(mod, "OkMessage", "Strings.Mod"), false
	end
	local results = tableOf(mod, "Results", "Strings.Mod")
	local text = if type(code) == "string" then results[code] else nil
	if type(text) == "string" then
		return text, true
	end
	return stringOf(results, "Error", "Strings.Mod.Results"), true
end

function ModUiState.tabCompute(input: any): TabViewModel
	local strings = input.Strings
	local mod = tableOf(strings, "Mod", "Strings")
	local snapshot: Snapshot? = input.Snapshot
	local registry = input.Registry
	local selected = input.SelectedOption
	local allowed = tableOf(tableOf(input.Cfg, "WeaponMount", "Cfg"), "Allowed", "Cfg.WeaponMount")
	local farmMods = input.FarmMods or {}
	local unlockedMods = input.Unlocked or {}
	local items = tableOf(strings, "Items", "Strings")

	local targetText: string
	if snapshot ~= nil and snapshot.Target ~= nil then
		targetText =
			string.format(stringOf(mod, "Target", "Strings.Mod"), itemName(strings, snapshot.TargetVehicleId or ""))
	else
		targetText = stringOf(mod, "NoTarget", "Strings.Mod")
	end

	local cooldownRemaining = if snapshot ~= nil then snapshot.CooldownEndsAt - input.Now else 0
	local rows: { ModRow } = {}
	local optionVisible = false
	for _, modId in registry.List do
		local info = registry.Info[modId]
		local entry = items[modId]
		local unlocked = unlockedMods[modId] == true
		local farmed = farmMods[modId] or 0
		local needsOption = info.Options == true

		local sourceText: string
		if unlocked then
			sourceText = stringOf(mod, "SourceUnlocked", "Strings.Mod")
		elseif farmed > 0 then
			sourceText = string.format(stringOf(mod, "SourceFarmed", "Strings.Mod"), farmed)
		else
			sourceText = stringOf(mod, "SourceNone", "Strings.Mod")
		end

		local status, statusKey
		if snapshot ~= nil and snapshot.Installed[modId] == true then
			status, statusKey = ModUiState.RowStatus.Installed, "StatusInstalled"
		elseif snapshot == nil then
			status, statusKey = ModUiState.RowStatus.Unknown, "StatusUnknown"
		elseif snapshot.Target == nil then
			status, statusKey = ModUiState.RowStatus.NoTarget, "StatusNoTarget"
		elseif not unlocked and not (farmed > 0) then
			status, statusKey = ModUiState.RowStatus.NoPart, "StatusNoPart"
		elseif cooldownRemaining > 0 then
			status, statusKey = ModUiState.RowStatus.Cooldown, "StatusCooldown"
		else
			status, statusKey = ModUiState.RowStatus.Ready, "StatusReady"
		end
		local statusText = stringOf(mod, statusKey, "Strings.Mod")
		if status == ModUiState.RowStatus.Cooldown then
			statusText = string.format(statusText, math.ceil(cooldownRemaining))
		end

		local canInstall = status == ModUiState.RowStatus.Ready
		if canInstall and needsOption then
			canInstall = type(selected) == "string"
				and snapshot ~= nil
				and snapshot.OwnedWeapons[selected] == true
				and allowed[selected] ~= nil
		end
		if needsOption and (status == ModUiState.RowStatus.Ready or status == ModUiState.RowStatus.Cooldown) then
			optionVisible = true
		end

		table.insert(rows, {
			ModId = modId,
			Name = itemName(strings, modId),
			Desc = if type(entry) == "table" and type(entry.Desc) == "string" then entry.Desc else "",
			SourceText = sourceText,
			Status = status,
			StatusText = statusText,
			CanInstall = canInstall,
			NeedsOption = needsOption,
			Installed = status == ModUiState.RowStatus.Installed,
		})
	end

	local optionRows: { OptionRow } = {}
	if optionVisible then
		for _, itemId in input.WeaponItemOrder do
			local owned = snapshot ~= nil and snapshot.OwnedWeapons[itemId] == true
			table.insert(optionRows, {
				ItemId = itemId,
				Name = itemName(strings, itemId),
				Owned = owned,
				Selected = selected == itemId,
				StatusText = if owned then "" else stringOf(mod, "OptionNotOwned", "Strings.Mod"),
			})
		end
	end

	local messageText: string? = nil
	local messageIsError = false
	local result = input.Result
	if result ~= nil then
		local age = input.Now - result.At
		if age >= 0 and age < input.ResultClearSeconds then
			messageText, messageIsError = ModUiState.resultMessage(strings, result.Code)
		end
	end

	return {
		TargetText = targetText,
		Rows = rows,
		OptionVisible = optionVisible,
		OptionRows = optionRows,
		HintText = stringOf(mod, "Hint", "Strings.Mod"),
		MessageText = messageText,
		MessageIsError = messageIsError,
	}
end

function ModUiState.panelRect(garageUi: any, ui: any, screen: Screen, modRowCount: number, optionRowCount: number): Rect
	local padding = numberOf(garageUi, "Padding", "garageUi")
	local rowGap = numberOf(ui, "RowGap", "ui")
	local _, closeHeight = pairOf(garageUi, "CloseButtonSize", "garageUi")
	local mods = rowCount(modRowCount)
	local options = rowCount(optionRowCount)
	local optionBlock = 0
	if options >= 1 then
		optionBlock = numberOf(garageUi, "HeaderHeight", "garageUi")
			+ stackHeight(options, numberOf(ui, "OptionRowHeight", "ui"), rowGap)
	end
	-- 항목: 제목·탭 줄·결과 메시지·대상 줄·개조 줄 묶음·(무기 선택 구역)·닫기 버튼
	local items = if options >= 1 then 7 else 6

	local content = 2 * padding
		+ numberOf(garageUi, "TitleHeight", "garageUi")
		+ numberOf(ui, "TabHeight", "ui")
		+ numberOf(garageUi, "MessageHeight", "garageUi")
		+ numberOf(ui, "TargetHeight", "ui")
		+ stackHeight(mods, numberOf(ui, "RowHeight", "ui"), rowGap)
		+ optionBlock
		+ closeHeight
		+ padding * (items - 1)
	local width = math.max(0, math.min(numberOf(garageUi, "PanelWidth", "garageUi"), screen.w - 2 * padding))
	local height = math.max(0, math.min(content, screen.h * numberOf(garageUi, "PanelMaxHeightScale", "garageUi")))
	return { x = (screen.w - width) / 2, y = (screen.h - height) / 2, w = width, h = height }
end

function ModUiState.tabRects(garageUi: any, ui: any, panel: Rect): { Garage: Rect, Mods: Rect }
	local padding = numberOf(garageUi, "Padding", "garageUi")
	local buttonW, buttonH = pairOf(ui, "TabButtonSize", "ui")
	local inner = panel.w - 2 * padding
	local width = buttonW
	if 2 * buttonW + padding > inner then
		width = math.max(0, (inner - padding) / 2)
	end
	local total = 2 * width + padding
	local startX = panel.x + (panel.w - total) / 2
	-- 제목 줄 아래(항목 사이 간격 padding), 탭 줄 높이 안에서 세로 가운데
	local rowTop = panel.y + padding + numberOf(garageUi, "TitleHeight", "garageUi") + padding
	local y = rowTop + (numberOf(ui, "TabHeight", "ui") - buttonH) / 2
	return {
		Garage = { x = startX, y = y, w = width, h = buttonH },
		Mods = { x = startX + width + padding, y = y, w = width, h = buttonH },
	}
end

return ModUiState
