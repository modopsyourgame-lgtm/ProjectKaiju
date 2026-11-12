--!strict
-- [순수] 차량 소환 창·운전 HUD 상태와 배치(6a단계 vehicle-logic). 계약: docs/stages/stage-6a.md §3.5, 결정 D-136. 클라이언트 VehicleController·Ui/VehicleSummonView·Ui/VehicleHudView 가 쓴다.
-- 하는 일: (1) 소환 창의 열기 버튼 표시·차량 줄(이름·상태 문구·소환 버튼 활성)·결과 메시지 (2) 탑승 중 HUD(역할·속도·내구도·하차 버튼·PC 안내) (3) 열기 버튼·창·HUD 요소의 화면 배치(겹침 시험 대상) (4) 전투 HUD 숨김 규칙.
-- 문자열은 Config.Strings.Vehicle(+ Strings.Items[차량 ID].Name), 수치는 Config.Ui.VehicleSummon·VehicleHud·Config.Vehicle 을 인자로 받는다. 화면 크기는 "UIScale 적용 전 px"(실제 크기 ÷ Config.Platform 배율) — 다른 View 와 같은 규약.
-- 서버 값(진영·스폰 단계·Snapshot·Attribute)은 표시용이다: 소환 가능 여부·해금·패드·쿨다운은 서버(VehicleService)가 다시 판정한다. 입력 테이블은 바꾸지 않는다. 설정 오류(Strings 키 누락 등)는 error, 외부 값은 안전하게.
--
-- 소환 창 줄 상태(Status) 결정 순서 — 서버 VehicleRules.checkSummon 순서와 맞춘다:
--   Disabled(Cfg.Summon.EnabledClasses[Class] ~= true) → Locked(Unlocked 표에서 true 가 아님. 표가 nil 이면 Locked) → Cooldown(Snapshot 있음 ∧ CooldownEndsAt > Now)
--   → 패드 상태(Snapshot.Pads[SummonPadKind]: "NoPad" → NoPad, "Busy" → Busy, "Ready" → Ready) → Snapshot 이 nil 이거나 그 종류 값이 없으면 Unknown.
--   CanSummon = Status == "Ready". StatusText = Strings.Vehicle.StatusReady/StatusLocked/StatusDisabled/StatusNoPad(%s = PadKinds[패드 종류])/StatusBusy(%s)/StatusCooldown(%d = 올림한 남은 초)/StatusUnknown.
--
-- (7b 추가 — 위 순서·문구는 그대로, 계약: docs/stages/stage-7b.md §3.7, 결정 D-191. 구현자는 이 머리말이 정본이다) 소환 창 줄 상태 Status 에 "Oversized" · "DeckMoving" 이 더해진다. 패드 상태 단계(Disabled → Locked → Cooldown 다음)만 바뀐다:
--   · 줄 패드 종류가 Snapshot.Pads 와 BasePads 에 모두 있다고 하자. 기체 Info.Size == "Oversized" 이면 패드 상태는 BasePads[종류](갑판 패드 제외)로 본다. 그 값이 "NoPad" 인데 Pads[종류] ~= "NoPad"(갑판 패드가 범위 안에 있다) → Status "Oversized", StatusText = Strings.Vehicle.StatusOversized, CanSummon = false.
--   · 그 밖에 패드 상태가 "NoPad" 이고 Snapshot.Deck == "Moving"(항모 갑판 패드가 범위 안인데 항모가 움직임) 이면서 그 줄의 패드 종류가 "Air" → Status "DeckMoving", StatusText = Strings.Vehicle.StatusDeckMoving, CanSummon = false.
--   · BasePads·Deck 가 nil 이면(7a 서버·시험) 7a 와 똑같다. summonCompute 의 문자열 키 검사에 StatusOversized·StatusDeckMoving 이 더해진다(아래 SUMMON_STRING_KEYS 가 아니라 이 두 상태가 쓰일 때만 필요 — 없으면 error).
-- 열기 버튼: ButtonVisible = Faction == MilitaryFaction ∧ Phase == AlivePhase(군대가 살아 있을 때만). 창은 ButtonVisible 이 꺼지면 닫힌다(View/컨트롤러 몫).
-- 결과 메시지: Result = { Code, At } 이고 Now - At < Cfg.Client.ResultClearSeconds 이면 MessageText = Strings.Vehicle.Results[Code](없으면 Results.Error), MessageIsError = Code ~= "Ok". 아니면 nil.

local VehicleUiState = {}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 표시 숫자의 한도(%d 가 정수로 못 바꾸는 값·자릿수 폭주를 막는 표시용 상수, 게임플레이 수치 아님)
local MAX_DISPLAY_NUMBER = 999999
-- 터치 버튼 최소 크기(px). 사양 "PC 와 모바일 모두 지원" — 하차 버튼은 높이·너비가 이 값 이상(Config 값이 더 크면 Config 그대로)
local MIN_TOUCH_SIZE = 44 -- 12단계: 100 → 44(Config.Hud.MinButtonPx 와 같은 값. 버튼 크기 하한 — 작은 휴대폰 화면에 들어가게)
-- 격자 탐색 간격(px): 빈 자리를 찾는 배치 해상도(게임플레이 수치가 아니라 계산 정밀도)
local SCAN_STEP = 8

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("VehicleUiState: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function pairOf(tbl: any, key: string, where: string): (number, number)
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("VehicleUiState: " .. where .. "." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

local function tableOf(parent: any, key: string, where: string): any
	local value = if type(parent) == "table" then parent[key] else nil
	if type(value) ~= "table" then
		error("VehicleUiState: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

-- Strings.Vehicle 의 문자열 키 확인(빠졌으면 error)
local function requireStrings(strings: any, keys: { string }): any
	local vehicle = tableOf(strings, "Vehicle", "Strings")
	for _, key in keys do
		if type(vehicle[key]) ~= "string" then
			error("VehicleUiState: Strings.Vehicle." .. key .. " 문자열이 없다", 3)
		end
	end
	return vehicle
end

local function roundedDisplay(value: any): number
	if not isFinite(value) then
		return 0
	end
	return math.clamp(math.floor((value :: number) + 0.5), -MAX_DISPLAY_NUMBER, MAX_DISPLAY_NUMBER)
end

-- 서버 Vehicle.GetState 응답. Pads[패드 종류] = "Ready" | "NoPad" | "Busy". CooldownEndsAt = 서버 시각(GetServerTimeNow 기준, 쿨다운이 없으면 0). CurrentVehicleId = 이 플레이어가 소환해 지금 살아 있는 차량 ID(없으면 nil).
-- (7b) BasePads = 갑판 패드를 뺀 패드 상태(Oversized 줄 판정용), Deck = 갑판 상태 "None" | "Moving" | "Ready"(VehicleRules.deckStatus). 둘 다 선택 필드 — 없으면 7a 와 똑같이 동작한다.
export type Snapshot = {
	Seq: number,
	Pads: { [string]: string },
	CooldownEndsAt: number,
	CurrentVehicleId: string?,
	BasePads: { [string]: string }?,
	Deck: string?,
	Field: boolean?,
}

export type SummonInput = {
	Faction: string?, -- 내 Player Attribute Faction
	MilitaryFaction: string, -- Names.Faction.Military
	Phase: string?, -- 내 Player Attribute SpawnPhase
	AlivePhase: string, -- SpawnFlow.Phase.Alive 값(인자로 받는다 — require 금지)
	Registry: any, -- Data/Vehicles
	Cfg: any, -- Config.Vehicle
	Strings: any, -- Config.Strings
	Unlocked: { [string]: boolean }?, -- 클라이언트가 아는 해금 표(DataController 프로필 보기). 모르면 nil
	Snapshot: Snapshot?,
	Now: number, -- workspace:GetServerTimeNow()
	Result: { Code: string, At: number }?, -- 마지막 소환 요청 결과(클라이언트가 받은 시각)
}
export type Row = {
	VehicleId: string,
	Name: string, -- Strings.Items[VehicleId].Name, 없으면 VehicleId
	Desc: string, -- Strings.Items[VehicleId].Desc, 없으면 ""
	Status: string, -- "Disabled" | "Locked" | "Cooldown" | "NoPad" | "Busy" | "Ready" | "Unknown" | (7b) "Oversized" | "DeckMoving"
	StatusText: string,
	CanSummon: boolean,
	IsCurrent: boolean, -- Snapshot.CurrentVehicleId == VehicleId
}
export type SummonViewModel = {
	ButtonVisible: boolean,
	ButtonText: string, -- Strings.Vehicle.OpenButton
	Rows: { Row }, -- 진영의 차량(Data/Vehicles.List 순서, Info.Faction == 내 진영). ButtonVisible 이 false 면 빈 목록
	CurrentText: string?, -- Snapshot.CurrentVehicleId 가 있으면 format(Strings.Vehicle.Current, 이름)
	HintText: string, -- Strings.Vehicle.Hint
	MessageText: string?,
	MessageIsError: boolean,
}

local SUMMON_STRING_KEYS = {
	"OpenButton",
	"Current",
	"Hint",
	"StatusReady",
	"StatusLocked",
	"StatusDisabled",
	"StatusNoPad",
	"StatusBusy",
	"StatusCooldown",
	"StatusUnknown",
}

-- (7b) 새 줄 상태가 쓰일 때만 필요한 문자열 키
local OVERSIZED_STRING_KEYS = { "StatusOversized" }
local DECK_MOVING_STRING_KEYS = { "StatusDeckMoving" }

local function itemText(strings: any, vehicleId: string, field: string, fallback: string): string
	local items: any = if type(strings) == "table" then strings.Items else nil
	local entry: any = if type(items) == "table" then items[vehicleId] else nil
	local text: any = if type(entry) == "table" then entry[field] else nil
	if type(text) == "string" then
		return text
	end
	return fallback
end

function VehicleUiState.summonCompute(input: SummonInput): SummonViewModel
	local strings = requireStrings(input.Strings, SUMMON_STRING_KEYS)
	local results = tableOf(strings, "Results", "Strings.Vehicle")
	if type(results.Error) ~= "string" then
		error("VehicleUiState: Strings.Vehicle.Results.Error 문자열이 없다", 2)
	end
	local padKinds = tableOf(strings, "PadKinds", "Strings.Vehicle")
	local cfg = input.Cfg
	local enabledClasses = tableOf(tableOf(cfg, "Summon", "Cfg"), "EnabledClasses", "Cfg.Summon")
	local resultClear = numberOf(tableOf(cfg, "Client", "Cfg"), "ResultClearSeconds", "Cfg.Client")
	local registry = input.Registry
	local now = input.Now

	local faction = input.Faction
	local buttonVisible = faction ~= nil and faction == input.MilitaryFaction and input.Phase == input.AlivePhase
	local snapshot = input.Snapshot
	local cooldownLeft = 0
	if snapshot ~= nil and isFinite(snapshot.CooldownEndsAt) and isFinite(now) then
		cooldownLeft = snapshot.CooldownEndsAt - now
	end

	local rows: { Row } = {}
	if buttonVisible then
		for _, vehicleId in registry.List do
			local info = registry.Info[vehicleId]
			if info ~= nil and info.Faction == faction then
				local status: string
				local statusText: string
				local padStatus: any = if snapshot ~= nil and type(snapshot.Pads) == "table"
					then snapshot.Pads[info.SummonPadKind]
					else nil
				local padKindName: string = padKinds[info.SummonPadKind] or info.SummonPadKind
				-- (7b) 대형(Oversized) 기체는 갑판 패드를 뺀 BasePads 로 패드 상태를 본다(Pads·BasePads 둘 다 있을 때만). 갑판 패드만 가까우면 Oversized 줄
				local effectivePad: any = padStatus
				local oversized = false
				if info.Size == "Oversized" and type(padStatus) == "string" then
					local basePads: any = if snapshot ~= nil then snapshot.BasePads else nil
					local baseStatus: any = if type(basePads) == "table" then basePads[info.SummonPadKind] else nil
					if type(baseStatus) == "string" then
						effectivePad = baseStatus
						oversized = baseStatus == "NoPad" and padStatus ~= "NoPad"
					end
				end
				local deckMoving = snapshot ~= nil and snapshot.Deck == "Moving"
				if enabledClasses[info.Class] ~= true then
					status, statusText = "Disabled", strings.StatusDisabled
				elseif input.Unlocked == nil or input.Unlocked[vehicleId] ~= true then
					status, statusText = "Locked", strings.StatusLocked
				elseif cooldownLeft > 0 then
					status, statusText = "Cooldown", string.format(strings.StatusCooldown, math.ceil(cooldownLeft))
				elseif oversized then
					status, statusText =
						"Oversized", requireStrings(input.Strings, OVERSIZED_STRING_KEYS).StatusOversized
				elseif effectivePad == "NoPad" and deckMoving and info.SummonPadKind == "Air" then
					status, statusText =
						"DeckMoving", requireStrings(input.Strings, DECK_MOVING_STRING_KEYS).StatusDeckMoving
				elseif snapshot ~= nil and snapshot.Field and effectivePad ~= "Ready" then
					status, statusText = "Field", strings.StatusField
				elseif effectivePad == "NoPad" then
					status, statusText = "NoPad", string.format(strings.StatusNoPad, padKindName)
				elseif effectivePad == "Busy" then
					status, statusText = "Busy", string.format(strings.StatusBusy, padKindName)
				elseif effectivePad == "Ready" then
					status, statusText = "Ready", strings.StatusReady
				else
					status, statusText = "Unknown", strings.StatusUnknown
				end
				table.insert(rows, {
					VehicleId = vehicleId,
					Name = itemText(input.Strings, vehicleId, "Name", vehicleId),
					Desc = itemText(input.Strings, vehicleId, "Desc", ""),
					Status = status,
					StatusText = statusText,
					CanSummon = status == "Ready" or status == "Field",
					IsCurrent = snapshot ~= nil and snapshot.CurrentVehicleId == vehicleId,
				})
			end
		end
	end

	local currentText: string? = nil
	if snapshot ~= nil and type(snapshot.CurrentVehicleId) == "string" then
		local currentId = snapshot.CurrentVehicleId
		currentText = string.format(strings.Current, itemText(input.Strings, currentId, "Name", currentId))
	end

	local messageText: string? = nil
	local messageIsError = false
	local result = input.Result
	if result ~= nil and type(result.Code) == "string" and isFinite(result.At) and isFinite(now) then
		if now - result.At < resultClear then
			messageText = if type(results[result.Code]) == "string" then results[result.Code] else results.Error
			messageIsError = result.Code ~= "Ok"
		end
	end

	return {
		ButtonVisible = buttonVisible,
		ButtonText = strings.OpenButton,
		Rows = rows,
		CurrentText = currentText,
		HintText = strings.Hint,
		MessageText = messageText,
		MessageIsError = messageIsError,
	}
end

-- 낡은 Snapshot 버리기: seq 가 유한한 정수이고 lastSeq 보다 크면 true(lastSeq 가 nil 이면 정수이기만 하면 true).
function VehicleUiState.acceptSnapshot(lastSeq: number?, seq: any): boolean
	if not isFinite(seq) or (seq :: number) ~= math.floor(seq :: number) then
		return false
	end
	if lastSeq == nil then
		return true
	end
	return (seq :: number) > lastSeq
end

export type HudInput = {
	Role: string?, -- 내가 차량 좌석에 앉아 있으면 그 좌석 역할("Driver" | "Passenger"), 아니면 nil (좌석 파트 Attr VehicleSeatRole)
	SpeedStuds: number?, -- 차량 수평 속도(studs/초, 부호 무관). 모르면 nil
	Health: number?, -- 차량 Attr VehicleHealth
	MaxHealth: number?, -- 차량 Attr VehicleMaxHealth
	IsTouch: boolean, -- 터치 UI 판정(D-097 과 같은 식)
	Cfg: any, -- Config.Vehicle
	Ui: any, -- Config.Ui.VehicleHud
	Strings: any, -- Config.Strings
	ExitKey: string?, -- (6c 추가) PC 하차 안내에 쓸 KeyCode 이름. nil 이면 Strings.Vehicle.ExitKey(Space). 항공기 운전석은 Space 를 상승에 쓰므로 AircraftHudState.compute 의 ExitKey 를 넘긴다
	NavBlocked: boolean?, -- (7a 추가) 함선이 항행 불가 구간 앞에서 막혔는가(ShipDrive.step Output.Blocked, 컨트롤러가 ShipDriveController.getShipInfo().Blocked 를 넘긴다). nil·false 면 6a 와 같다
}
export type HudViewModel = {
	Visible: boolean, -- Role ~= nil
	RoleText: string, -- Driver → Strings.Vehicle.RoleDriver, Passenger → RolePassenger
	SpeedText: string, -- format(Strings.Vehicle.Speed, 반올림(|SpeedStuds| × Cfg.Client.SpeedDisplayScale)). SpeedStuds 가 nil 이면 0. (7a) Visible ∧ NavBlocked == true 이면 format(Strings.Vehicle.SpeedWithWarning, 위 문구, Strings.Vehicle.ShipNavBlocked) — 두 문자열 키는 NavBlocked 일 때만 필요하다(다른 입력은 6a 와 완전히 같다)
	HealthText: string, -- format(Strings.Vehicle.Health, 반올림 현재, 반올림 최대). 값을 모르면 0 / 0
	HealthFraction: number, -- 0~1 (최대가 0 이하이거나 모르면 0)
	HealthLow: boolean, -- HealthFraction <= Ui.HealthLowFraction (보이는 동안)
	ExitVisible: boolean, -- Visible ∧ IsTouch (터치 하차 버튼)
	HintVisible: boolean, -- Visible ∧ not IsTouch
	HintText: string, -- format(Strings.Vehicle.HintPc, KeyNames[ExitKey] 없으면 ExitKey)
}

local HUD_STRING_KEYS = { "RoleDriver", "RolePassenger", "Speed", "Health", "HintPc", "ExitKey" }
local NAV_STRING_KEYS = { "SpeedWithWarning", "ShipNavBlocked" } -- (7a) NavBlocked 일 때만 필요

function VehicleUiState.hudCompute(input: HudInput): HudViewModel
	local strings = requireStrings(input.Strings, HUD_STRING_KEYS)
	local keyNames = tableOf(strings, "KeyNames", "Strings.Vehicle")
	local displayScale = numberOf(tableOf(input.Cfg, "Client", "Cfg"), "SpeedDisplayScale", "Cfg.Client")
	local lowFraction = numberOf(input.Ui, "HealthLowFraction", "Ui.VehicleHud")

	local role = input.Role
	local visible = role ~= nil
	local roleText = ""
	if role == "Driver" then
		roleText = strings.RoleDriver
	elseif role == "Passenger" then
		roleText = strings.RolePassenger
	end

	local speed = if isFinite(input.SpeedStuds) then math.abs(input.SpeedStuds :: number) * displayScale else 0
	local maxHealth = if isFinite(input.MaxHealth) then input.MaxHealth :: number else 0
	local health = if isFinite(input.Health) then input.Health :: number else 0
	local fraction = 0
	if maxHealth > 0 then
		fraction = math.clamp(health / maxHealth, 0, 1)
	end
	local exitKey: string = if type(input.ExitKey) == "string" and input.ExitKey ~= ""
		then input.ExitKey
		else strings.ExitKey
	local keyLabel: any = keyNames[exitKey]

	local speedText = string.format(strings.Speed, roundedDisplay(speed))
	if visible and input.NavBlocked == true then
		local warning = requireStrings(input.Strings, NAV_STRING_KEYS)
		speedText = string.format(warning.SpeedWithWarning, speedText, warning.ShipNavBlocked)
	end

	return {
		Visible = visible,
		RoleText = roleText,
		SpeedText = speedText,
		HealthText = string.format(strings.Health, roundedDisplay(health), roundedDisplay(maxHealth)),
		HealthFraction = fraction,
		HealthLow = visible and fraction <= lowFraction,
		ExitVisible = visible and input.IsTouch,
		HintVisible = visible and not input.IsTouch,
		HintText = string.format(strings.HintPc, if type(keyLabel) == "string" then keyLabel else exitKey),
	}
end

-- 탑승 중이면 4단계 전투 HUD·입력을 막는다(D-137: 탑승 중 소지품 무기 사격 금지 — 서버도 거절). seated = Humanoid.SeatPart ~= nil(어떤 좌석이든).
function VehicleUiState.shouldHideCombatHud(seated: boolean): boolean
	return seated == true
end

local function compactRightWidth(uiAll: any, screen: Screen, primaryWidth: number, margin: number): number?
	local maxHeight = uiAll.VehicleSummon.CompactOpenHeight
	if type(maxHeight) ~= "number" or screen.h > maxHeight or screen.w <= screen.h then
		return nil
	end
	local rightWidth = 0
	for _, ui in { uiAll.SpawnChoice, uiAll.BuildMenu } do
		if type(ui) == "table" then
			local width = pairOf(ui, "OpenButtonSize", "Ui")
			rightWidth = math.max(rightWidth, width + numberOf(ui, "OpenButtonGap", "Ui"))
		end
	end
	if rightWidth == 0 or primaryWidth + rightWidth + 2 * margin > screen.w then
		return nil
	end
	return rightWidth
end

-- 위쪽 가운데 '차량 소환' 열기 버튼 영역. 괴수 선택 버튼(MonsterSelectState.openButtonRect)과 같은 자리 계산: y = FactionSelect.ChangeButtonMargin(안전 영역 위쪽 끝에서, 위쪽 가운데 맨 윗줄), x 는 가운데 정렬.
-- uiAll = Config.Ui 전체(FactionSelect·MonsterSelect·VehicleSummon). 12단계: 진영 변경 버튼·카운트다운이 이 줄 위가 아니라 왼쪽 아래 열·열기 버튼 줄 아래로 옮겨서 맨 위에 온다.
function VehicleUiState.openButtonRect(uiAll: any, screen: Screen): Rect
	local faction = tableOf(uiAll, "FactionSelect", "Ui")
	local _ = tableOf(uiAll, "MonsterSelect", "Ui") -- 12단계: 위치 계산에는 쓰이지 않지만 설정 구역 검증은 유지한다
	local vehicleUi = tableOf(uiAll, "VehicleSummon", "Ui")
	local edge = numberOf(faction, "ChangeButtonMargin", "Ui.FactionSelect")
	local buttonWidth, buttonHeight = pairOf(vehicleUi, "OpenButtonSize", "Ui.VehicleSummon")
	local rightWidth = compactRightWidth(uiAll, screen, buttonWidth, edge) or 0
	return {
		x = (screen.w - buttonWidth - rightWidth) / 2,
		y = edge,
		w = buttonWidth,
		h = buttonHeight,
	}
end

-- 낮은 가로 화면에서는 스폰 위치·건설 버튼을 첫 줄로 올려 조준선을 비운다.
function VehicleUiState.compactSecondaryOpenRect(uiAll: any, screen: Screen, primary: Rect, secondary: Rect): Rect
	if compactRightWidth(uiAll, screen, primary.w, primary.y) == nil then
		return secondary
	end
	local gap = secondary.y - primary.y - primary.h
	return { x = primary.x + primary.w + gap, y = primary.y, w = secondary.w, h = secondary.h }
end

-- 소환 창 영역: 화면 가운데. 폭 = min(PanelWidth, screen.w - 2 × Padding), 높이 = min(내용 높이, screen.h × PanelMaxHeightScale), 내용 높이 = Padding×2 + TitleHeight + MessageHeight + rowCount×RowHeight
--   + (rowCount - 1) × RowGap(rowCount >= 1) + CloseButtonSize[2] + 항목 사이 간격(Padding 단위, 항목 수 - 1). 가운데 정렬.
--   항목 = 제목·결과 메시지·차량 줄 묶음·닫기 버튼 4개(줄 묶음은 줄 수와 상관없이 한 항목) → 간격 3곳.
local PANEL_ITEM_COUNT = 4
function VehicleUiState.panelRect(ui: any, screen: Screen, rowCount: number): Rect
	local padding = numberOf(ui, "Padding", "Ui.VehicleSummon")
	local _, closeHeight = pairOf(ui, "CloseButtonSize", "Ui.VehicleSummon")
	local rowsN = if isFinite(rowCount) then math.max(0, math.floor(rowCount)) else 0
	local rowsHeight = rowsN * numberOf(ui, "RowHeight", "Ui.VehicleSummon")
	if rowsN >= 1 then
		rowsHeight += (rowsN - 1) * numberOf(ui, "RowGap", "Ui.VehicleSummon")
	end
	local contentHeight = 2 * padding
		+ numberOf(ui, "TitleHeight", "Ui.VehicleSummon")
		+ numberOf(ui, "MessageHeight", "Ui.VehicleSummon")
		+ rowsHeight
		+ closeHeight
		+ (PANEL_ITEM_COUNT - 1) * padding
	local width = math.max(0, math.min(numberOf(ui, "PanelWidth", "Ui.VehicleSummon"), screen.w - 2 * padding))
	local height =
		math.max(0, math.min(contentHeight, screen.h * numberOf(ui, "PanelMaxHeightScale", "Ui.VehicleSummon")))
	return { x = (screen.w - width) / 2, y = (screen.h - height) / 2, w = width, h = height }
end

export type Reserves = { Jump: { number }, Thumbstick: { number } } -- Config.Ui.Combat.JumpReserve / ThumbstickReserve ({ 너비, 높이 })
export type HudLayout = { Status: Rect, Exit: Rect }

local function overlapArea(a: Rect, b: Rect): number
	local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	if width <= 0 or height <= 0 then
		return 0
	end
	return width * height
end

local function reservePair(reserves: any, key: string): (number, number)
	local value = if type(reserves) == "table" then reserves[key] else nil
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("VehicleUiState.hudLayout: reserves." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

-- 사각형 하나의 자리 찾기. 선호 자리(화면 안으로 민 것)가 blockers(반드시 피할 것)·avoid(가급적 피할 것)와 겹치지 않으면 그대로.
-- 겹치면 격자로 훑어 (blockers·화면 밖 면적이 가장 작은, 보통 0) → (avoid 겹침 면적이 가장 작은) → (선호 자리에 가까운) 순으로 고른다.
local function place(preferred: Rect, blockers: { Rect }, avoid: { Rect }, screen: Screen): Rect
	local width, height = preferred.w, preferred.h
	local maxX = math.max(0, screen.w - width)
	local maxY = math.max(0, screen.h - height)
	local screenRect: Rect = { x = 0, y = 0, w = screen.w, h = screen.h }

	local function hardOf(candidate: Rect): number
		local total = width * height - overlapArea(candidate, screenRect)
		for _, blocker in blockers do
			total += overlapArea(candidate, blocker)
		end
		return total
	end
	local function softOf(candidate: Rect): number
		local total = 0
		for _, other in avoid do
			total += overlapArea(candidate, other)
		end
		return total
	end

	local start: Rect =
		{ x = math.clamp(preferred.x, 0, maxX), y = math.clamp(preferred.y, 0, maxY), w = width, h = height }
	local bestHard, bestSoft = hardOf(start), softOf(start)
	if bestHard <= 0 and bestSoft <= 0 then
		return start
	end
	local best, bestDistance = start, 0

	local columns: { number } = {}
	local x = 0
	while x <= maxX do
		table.insert(columns, x)
		x += SCAN_STEP
	end
	if columns[#columns] ~= maxX then
		table.insert(columns, maxX)
	end
	local rowsList: { number } = {}
	local y = 0
	while y <= maxY do
		table.insert(rowsList, y)
		y += SCAN_STEP
	end
	if rowsList[#rowsList] ~= maxY then
		table.insert(rowsList, maxY)
	end

	for _, row in rowsList do
		for _, column in columns do
			local candidate: Rect = { x = column, y = row, w = width, h = height }
			local hard = hardOf(candidate)
			if hard <= bestHard then
				local soft = softOf(candidate)
				local dx, dy = column - start.x, row - start.y
				local distance = dx * dx + dy * dy
				if hard < bestHard or soft < bestSoft or (soft == bestSoft and distance < bestDistance) then
					best, bestHard, bestSoft, bestDistance = candidate, hard, soft, distance
				end
			end
		end
	end
	return best
end

-- 운전 HUD 배치. Status = 화면 아래 가운데(폭 = min(StatusSize[1], screen.w - 2 × TouchMargin), 아랫면 = screen.h - StatusBottomMargin). Exit(터치 하차 버튼, ExitButtonSize)는
-- 오른쪽 아래 점프 영역(reserves.Jump) 바로 위(TouchGap 간격)에서 시작해 화면 안·점프·이동 스틱 영역과 겹치지 않는 자리를 찾는다. avoid = 다른 HUD 영역(MapLoadingState.otherHudRects 등) — 가능한 한 피한다.
-- 규칙: 두 영역 모두 화면 안, Exit 는 reserves 와 절대 겹치지 않음, 높이 100 이상.
--   구현: Exit 를 먼저 놓고(reserves 는 반드시 피함, avoid 는 가급적 피함), Status 는 Exit 를 반드시 피하고 reserves·avoid 는 가급적 피한다(상태 알약은 누르는 UI 가 아니라 이동 스틱 영역과 조금 겹쳐도 되지만 겹침이 적은 자리를 고른다).
--   크기는 Config 그대로(Exit 는 100px 미만이면 100 으로 키운다, Status 만 너비를 화면에 맞춘다).
function VehicleUiState.hudLayout(uiAll: any, screen: Screen, reserves: Reserves, avoid: { Rect }?): HudLayout
	local ui = tableOf(uiAll, "VehicleHud", "Ui")
	local statusW, statusH = pairOf(ui, "StatusSize", "Ui.VehicleHud")
	local exitW, exitH = pairOf(ui, "ExitButtonSize", "Ui.VehicleHud")
	local margin = numberOf(ui, "TouchMargin", "Ui.VehicleHud")
	local gap = numberOf(ui, "TouchGap", "Ui.VehicleHud")
	local bottomMargin = numberOf(ui, "StatusBottomMargin", "Ui.VehicleHud")
	local jumpW, jumpH = reservePair(reserves, "Jump")
	local stickW, stickH = reservePair(reserves, "Thumbstick")
	exitW, exitH = math.max(exitW, MIN_TOUCH_SIZE), math.max(exitH, MIN_TOUCH_SIZE)

	local jumpRect: Rect = { x = screen.w - jumpW, y = screen.h - jumpH, w = jumpW, h = jumpH }
	local stickRect: Rect = { x = 0, y = screen.h - stickH, w = stickW, h = stickH }
	local avoidList: { Rect } = avoid or {}

	local exit = place(
		{ x = screen.w - margin - exitW, y = jumpRect.y - gap - exitH, w = exitW, h = exitH },
		{ jumpRect, stickRect },
		avoidList,
		screen
	)

	local softList: { Rect } = { stickRect, jumpRect }
	for _, other in avoidList do
		table.insert(softList, other)
	end
	local width = math.max(0, math.min(statusW, screen.w - 2 * margin))
	local status = place(
		{ x = (screen.w - width) / 2, y = screen.h - bottomMargin - statusH, w = width, h = statusH },
		{ exit },
		softList,
		screen
	)

	return { Status = status, Exit = exit }
end

-- 안내 알약(PC '[Space] 하차') 자리: 상태 알약 바로 위(TouchGap 간격), 높이 = HintTextSize + HINT_EXTRA. 위로 넘치면 화면 위쪽 끝으로 민다. uiAll = Config.Ui 전체. 12단계: View 와 HudLayout 이 같이 쓴다.
local HINT_EXTRA = 12 -- px: 안내 알약 높이 = 안내 글자 크기 + 이 값
function VehicleUiState.hintRect(uiAll: any, status: Rect): Rect
	local ui = tableOf(uiAll, "VehicleHud", "Ui")
	local gap = numberOf(ui, "TouchGap", "Ui.VehicleHud")
	local height = numberOf(ui, "HintTextSize", "Ui.VehicleHud") + HINT_EXTRA
	return { x = status.x, y = math.max(0, status.y - gap - height), w = status.w, h = height }
end

return VehicleUiState
