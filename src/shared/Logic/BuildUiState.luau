--!strict
-- [순수] 건설 메뉴·건설 모드·고스트·경보 토스트의 상태·문구·배치(10b단계 bm-logic). 계약: docs/stages/stage-10b.md §3.6·§6, 결정 D-277·D-278. 클라이언트 BuildController·Ui/BuildMenuView·Ui/BuildToastView 가 쓴다(8단계 BaseUiState·10a FarmUiState 와 같은 패턴).
-- 사양: "PC 와 모바일 모두 지원", "모바일 터치 조작(…건설…)", "서버 권한: 건설은 서버에서만 확정한다." 서버 값·고스트 판정은 표시용이다(설치 확정은 서버 BuildPlacement).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 화면 크기는 'UIScale 적용 전 px'(다른 View 와 같은 규약). 설정 오류(Strings 키 누락·Config 값 비유한)는 error, 외부 값(서버 페이로드)은 오류 없이 nil/안전하게.
-- 방향 규약: 맵 -Z = 북(N), +X = 동(E)(3a 와 같다). registry = Data/BuildKinds, cfg = Config.Build, clientCfg = Config.Build.Client, strings = Config.Strings(전체), ui = Config.Ui.BuildMenu / uiToast = Config.Ui.BuildToast, uiAll = Config.Ui 전체.
--
-- ■ Snapshot = { Seq: number, Counts: { [kind]: number }, CooldownEndsAt: number(서버 시각, 없으면 0) } — Build.GetState 응답. parseSnapshot(clientCfg, registry, payload) → Snapshot?: payload 가 표이고 Seq 가 유한한 숫자, CooldownEndsAt 이 유한한 비음수,
--     Counts 의 키가 registry.Info 에 있는 종류이고 값이 0 이상 정수여야 한다(registry.List 의 종류 중 빠진 것은 0 으로 채운 새 표). 어긋나면 nil. acceptSnapshot(lastSeq, seq) → boolean: seq 가 유한한 숫자이고 lastSeq 가 nil 이거나 seq > lastSeq 일 때만 true.
-- ■ Alarm = { DeviceId: string, Kind: string(registry Class "Alarm" 인 종류), X: number, Z: number, ServerTime: number } — Build.Alarm 페이로드. parseAlarm(clientCfg, registry, payload) → Alarm?: DeviceId 길이 1..clientCfg.MaxIdLength 문자열, Kind 가 registry 의 경보 종류,
--     X·Z·ServerTime 이 유한한 숫자여야 한다. 어긋나면 nil(새 표).
-- ■ bearing(fromX, fromZ, toX, toZ) → (direction: string, distance: number): 방향 = 8방위 "N"|"NE"|"E"|"SE"|"S"|"SW"|"W"|"NW"(북 = -Z, 동 = +X, 각 45° 구간의 한가운데, 경계는 시계 방향 쪽으로), 거리 = 수평 거리를 반올림한 정수. 같은 위치면 ("N", 0).
-- ■ alarmMessage(strings, alarm, fromX, fromZ) → string: format(Strings.Build.Alarm[alarm.Kind] 없으면 .Unknown, Strings.Build.Directions[방향], 거리). fromX·fromZ = 알림을 받은 플레이어의 지금 수평 위치.
-- ■ toastCompute(input) → { Rows: { ToastRow } }: input = { Toasts: { { Key: string, Text: string, At: number } }, Now: number, CfgClient: Config.Build.Client, UiCfg: Config.Ui.BuildToast }. 표시 대상 = 0 <= Now - At < CfgClient.ToastSeconds 인 것 중 가장 최근 CfgClient.MaxVisible 개,
--     순서 = At 내림차순(같으면 입력 뒤쪽이 위). ToastRow = { Key, Text, Alpha }(남은 시간 >= FadeSeconds 면 1, 아니면 남은 시간 / FadeSeconds).
-- ■ openButtonRect(ui, garageRect) → Rect: 건설 열기 버튼 영역. ui = Config.Ui.BuildMenu, garageRect = 차고 열기 버튼 영역(연결부가 VehicleUiState.openButtonRect(Config.Ui, screen) 로 구해 넘긴다 — 이 모듈이 다시 계산하지 않는다).
--     x = garageRect 와 가운데 정렬, y = garageRect.y + garageRect.h + ui.OpenButtonGap, w·h = ui.OpenButtonSize. (군인의 '스폰 위치' 버튼과 같은 자리 규칙 — 민간인에게는 비어 있다.)
-- ■ costsFromConfig(config) → { [종류]: 포인트 }: 집계 Config 의 Config.Build.CostSource(종류 → 경로)가 가리키는 숫자를 모은다(D-409). menuCompute 의 input.Costs 로 넘긴다.
-- ■ menuCompute(input) → MenuViewModel. input = { Faction: string?, CivilianFaction: string, Phase: string?, AlivePhase: string, Registry, Cfg, Strings, Snapshot: Snapshot?, Selected: string?(선택된 종류), Demolish: boolean, Now: number(서버 시각),
--       Result: { Code: string, Ok: boolean, At: number, Removed: boolean? }?, ResultClearSeconds: number, IsTouch: boolean, Keys: { Open, Place, Rotate, Demolish }(PC 키 이름) }.
--     ButtonVisible = Faction == CivilianFaction ∧ Phase == AlivePhase(아니면 Rows 빈 목록). ButtonText = Strings.Build.OpenButton.
--     Rows = registry.List 순서마다 MenuRow { Kind, Name(Strings.Build.Kinds[kind].Name), Desc, CostText(D-409: input.Costs[kind] 가 양수면 format(Strings.Build.Cost, 천 단위 쉼표 값), 아니면 Strings.Build.CostFree), CountText = format(Strings.Build.Count, 개수, Cfg.Limits.PerPlayerKind[kind]), Selected = (Selected == kind ∧ not Demolish), CanSelect = Snapshot == nil 이거나 개수 < 상한 }.
--     개수 = Snapshot.Counts[kind](Snapshot nil 이면 0). HintText = IsTouch 면 Strings.Build.HintTouch, 아니면 format(Strings.Build.HintPc, 키 표시 이름들 — Strings.Build.KeyNames[키] 없으면 키 이름 그대로, 순서 Place·Rotate·Demolish·Open), Demolish 이면 Strings.Build.DemolishHint.
--     MessageText/MessageIsError = Result 가 있고 0 <= Now - Result.At < ResultClearSeconds 일 때: Ok 면 (Removed 면 OkRemoved 아니면 OkPlaced, false), 아니면 (Strings.Build.Results[Code] 없으면 .Error, true). 아니면 nil/false.
-- ■ ghostPoint(cfg, origin, look, aimPoint, isTouch) → { x, z }: 고스트가 놓일 수평 위치. origin = 플레이어 루트 { x, y, z }, look = 수평 시선 { x, z }(길이 0 이면 (0, -1)), aimPoint = PC 마우스 조준 지면 점 { x, z }?(nil 가능).
--     isTouch 가 거짓이고 aimPoint 가 있으면 aimPoint, 아니면 origin + 정규화한 look × clientCfg.GhostForward. 결과가 origin 에서 cfg.Place.MaxDistance 보다 멀면 origin 쪽으로 MaxDistance 에 맞춰 자른다. (clientCfg = cfg.Client 이므로 cfg = Config.Build 전체를 받는다.)
-- ■ rotateYaw(cfg, yaw) → number: (yaw + cfg.Place.YawStep) 를 [0, 360) 로 정규화(서버 BuildPlacement.snapYaw 와 같은 단위). 비유한이면 0.
-- ■ ghostCompute(input) → { Valid: boolean, Code: string, Color: { r, g, b }, Transparency: number }: 클라이언트 근사 점검(서버가 최종 판정). input = { Cfg, UiCfg: Config.Ui.BuildMenu, Demolish: boolean, X, Z, Yaw, PlayerX, PlayerZ, PlayerFootY, Ground: { Hit: boolean, Y: number?, NormalY: number?, IsWater: boolean? }?, Count: number, Limit: number }.
--     Code 순서(첫 실패에서 멈춘다): "Full"(Count >= Limit) → "TooFar"(수평 거리 > Cfg.Place.MaxDistance 또는 |Ground.Y - PlayerFootY| > Cfg.Place.MaxHeightGap) → "NoGround"(Ground 가 nil 이거나 Hit 거짓) → "Water"(IsWater) → "Steep"(NormalY < Cfg.Place.MinNormalY) → "Ok". Valid = Code == "Ok".
--     Color = Valid 면 UiCfg.GhostValidColor, 아니면 Demolish 가 아닐 때 UiCfg.GhostInvalidColor, Demolish 이면 UiCfg.DemolishColor. Transparency = UiCfg.GhostTransparency.
-- ■ modeBarRects(ui, screen, names) → { [name]: Rect }: 건설 모드 막대. names = 왼쪽부터 순서대로 { "Rotate", "Place", "Demolish", "Cancel" } 중 보일 것. 버튼 크기 ui.ModeBarButtonSize, 간격 ui.ModeBarGap, 한 줄을 화면 가운데에 정렬, 아랫면 = screen.h - ui.ModeBarBottomMargin.
--     줄 전체 너비가 screen.w 보다 넓으면 버튼 너비를 (screen.w - 2 × 여백 - 간격 합) / 개수 로 줄인다(최소 높이 유지). 이름 순서가 곧 위치 순서다.
-- ■ panelRect(ui, screen, rowCount) → Rect: 메뉴 창. 화면 가운데. 폭 = max(0, min(PanelWidth, screen.w - 2 × Padding)), 높이 = max(0, min(내용 높이, screen.h × PanelMaxHeightScale)).
--     내용 높이 = 2 × Padding + TitleHeight + MessageHeight + 종류 줄들(n × RowHeight + (n-1) × RowGap, n = 0 이면 0) + HintTextSize × 2 + CloseButtonSize[2] + 항목 사이 간격(Padding 단위) × (항목 수 - 1). 항목 = 제목·결과 메시지·종류 줄 묶음·안내 문구·닫기 버튼 5개 → 간격 4곳. rowCount 가 음수·비유한이면 0.
-- ■ 토스트 줄 자리는 BaseUiState.toastRects(Config.Ui.BuildToast, screen, 앵커 = 건설 열기 버튼, count, { Avoid = 파밍 토스트 줄 + otherHudRects(FactionPanel 제외) }) 를 연결부가 그대로 쓴다(중복 구현 금지).

local BuildUiState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
export type Snapshot = { Seq: number, Counts: { [string]: number }, CooldownEndsAt: number }
export type Alarm = { DeviceId: string, Kind: string, X: number, Z: number, ServerTime: number }
export type ToastRow = { Key: string, Text: string, Alpha: number }
export type MenuRow = {
	Kind: string,
	Name: string,
	Desc: string,
	CostText: string, -- D-409: 건설비 한 줄("건설비 20,000P" 또는 "건설비 없음")
	CountText: string,
	Selected: boolean,
	CanSelect: boolean,
}
export type MenuViewModel = {
	ButtonVisible: boolean,
	ButtonText: string,
	Rows: { MenuRow },
	HintText: string,
	MessageText: string?,
	MessageIsError: boolean,
}
export type Ghost = { Valid: boolean, Code: string, Color: { r: number, g: number, b: number }, Transparency: number }

-- 8방위 이름(Strings.Build.Directions 의 키와 같다. build_config.spec 가 일치를 검사)
BuildUiState.Directions = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
-- 건설 모드 막대 버튼 이름
BuildUiState.ModeButtons = { "Rotate", "Place", "Demolish", "Cancel" }
-- ghostCompute 코드
BuildUiState.GhostCode =
	{ Ok = "Ok", Full = "Full", TooFar = "TooFar", NoGround = "NoGround", Water = "Water", Steep = "Steep" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isCount(value: any): boolean
	return isFinite(value) and value >= 0 and value == math.floor(value)
end

local function isId(value: any, maxLength: number): boolean
	return type(value) == "string" and #value >= 1 and #value <= maxLength
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("BuildUiState: " .. where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function tableOf(tbl: any, key: string, where: string): any
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" then
		error("BuildUiState: " .. where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function stringOf(tbl: any, key: string, where: string): string
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "string" then
		error("BuildUiState: " .. where .. "." .. key .. " 문자열이 없다", 3)
	end
	return value
end

-- { 너비, 높이 } 크기 쌍
local function pairOf(tbl: any, key: string, where: string): (number, number)
	local value = tableOf(tbl, key, where)
	if not isFinite(value[1]) or not isFinite(value[2]) then
		error("BuildUiState: " .. where .. "." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

-- Config 의 { R, G, B } 배열을 { r, g, b } 로
local function colorOf(tbl: any, key: string, where: string): { r: number, g: number, b: number }
	local value = tableOf(tbl, key, where)
	if not isFinite(value[1]) or not isFinite(value[2]) or not isFinite(value[3]) then
		error("BuildUiState: " .. where .. "." .. key .. " 는 { R, G, B } 여야 한다", 3)
	end
	return { r = value[1], g = value[2], b = value[3] }
end

local function round(value: number): number
	return math.floor(value + 0.5)
end

local function normalizeYaw(value: number): number
	return value % 360
end

function BuildUiState.parseSnapshot(_clientCfg: any, registry: any, payload: any): Snapshot?
	if type(payload) ~= "table" then
		return nil
	end
	local seq, cooldownEndsAt, counts = payload.Seq, payload.CooldownEndsAt, payload.Counts
	if not isFinite(seq) or not isFinite(cooldownEndsAt) or cooldownEndsAt < 0 or type(counts) ~= "table" then
		return nil
	end
	local copy: { [string]: number } = {}
	for kind, amount in counts do
		if type(kind) ~= "string" or type(registry.Info[kind]) ~= "table" or not isCount(amount) then
			return nil
		end
		copy[kind] = amount
	end
	for _, kind in registry.List do
		if copy[kind] == nil then
			copy[kind] = 0
		end
	end
	return { Seq = seq, Counts = copy, CooldownEndsAt = cooldownEndsAt }
end

function BuildUiState.acceptSnapshot(lastSeq: number?, seq: any): boolean
	if not isFinite(seq) then
		return false
	end
	return lastSeq == nil or seq > lastSeq
end

function BuildUiState.parseAlarm(clientCfg: any, registry: any, payload: any): Alarm?
	local maxLength = numberOf(clientCfg, "MaxIdLength", "clientCfg")
	if type(payload) ~= "table" then
		return nil
	end
	local kind = payload.Kind
	local info = if type(kind) == "string" then registry.Info[kind] else nil
	if
		not isId(payload.DeviceId, maxLength)
		or type(info) ~= "table"
		or info.Class ~= "Alarm"
		or not isFinite(payload.X)
		or not isFinite(payload.Z)
		or not isFinite(payload.ServerTime)
	then
		return nil
	end
	return { DeviceId = payload.DeviceId, Kind = kind, X = payload.X, Z = payload.Z, ServerTime = payload.ServerTime }
end

function BuildUiState.bearing(fromX: number, fromZ: number, toX: number, toZ: number): (string, number)
	local dx, dz = toX - fromX, toZ - fromZ
	local distance = round(math.sqrt(dx * dx + dz * dz))
	if dx == 0 and dz == 0 then
		return "N", 0
	end
	-- 북(-Z)에서 시계 방향(동 = +X)으로 잰 각도(도). 8방위는 45도 구간의 한가운데가 중심이고 경계는 시계 방향 쪽 이름이 가진다
	local angle = normalizeYaw(math.deg(math.atan2(dx, -dz)))
	local index = math.floor((angle + 22.5) / 45) % 8
	return BuildUiState.Directions[index + 1], distance
end

function BuildUiState.alarmMessage(strings: any, alarm: Alarm, fromX: number, fromZ: number): string
	local build = tableOf(strings, "Build", "Strings")
	local alarms = tableOf(build, "Alarm", "Strings.Build")
	local template = alarms[alarm.Kind]
	if type(template) ~= "string" then
		template = stringOf(alarms, "Unknown", "Strings.Build.Alarm")
	end
	local direction, distance = BuildUiState.bearing(fromX, fromZ, alarm.X, alarm.Z)
	local directionText = stringOf(tableOf(build, "Directions", "Strings.Build"), direction, "Strings.Build.Directions")
	return string.format(template, directionText, distance)
end

function BuildUiState.toastCompute(input: any): { Rows: { ToastRow } }
	local toastSeconds = numberOf(input.CfgClient, "ToastSeconds", "CfgClient")
	local maxVisible = numberOf(input.CfgClient, "MaxVisible", "CfgClient")
	local fadeSeconds = numberOf(input.UiCfg, "FadeSeconds", "UiCfg")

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
		table.insert(rows, {
			Key = toast.Key,
			Text = toast.Text,
			Alpha = if remaining >= fadeSeconds then 1 else remaining / fadeSeconds,
		})
	end
	return { Rows = rows }
end

function BuildUiState.openButtonRect(ui: any, garageRect: Rect): Rect
	local width, height = pairOf(ui, "OpenButtonSize", "ui")
	return {
		x = garageRect.x + (garageRect.w - width) / 2,
		y = garageRect.y + garageRect.h + numberOf(ui, "OpenButtonGap", "ui"),
		w = width,
		h = height,
	}
end

local HINT_KEY_ORDER = { "Place", "Rotate", "Demolish", "Open" }

-- 1234567 → "1,234,567"(건설비 표시용)
local function withCommas(value: number): string
	local text = tostring(math.floor(value + 0.5))
	while true do
		local replaced, count = string.gsub(text, "^(-?%d+)(%d%d%d)", "%1,%2")
		text = replaced
		if count == 0 then
			break
		end
	end
	return text
end

-- D-409: 종류 줄의 건설비 한 줄. 건설비가 있으면 "건설비 20,000P", 없거나 올바르지 않으면 "건설비 없음".
-- (D-403 에서는 설명 끝에 붙였는데, 정제소 설명이 길어 줄임표에 잘려 건설비가 안 보였다 → 별도 줄.)
-- costs = { [종류] = 포인트 }? — 연결부가 BuildUiState.costsFromConfig 로 만든다.
local function costText(build: any, costs: any, kind: string): string
	local cost = if type(costs) == "table" then costs[kind] else nil
	if type(cost) ~= "number" or cost ~= cost or cost <= 0 or cost == math.huge then
		return stringOf(build, "CostFree", "Strings.Build")
	end
	return string.format(stringOf(build, "Cost", "Strings.Build"), withCommas(cost))
end

-- D-409: 건설비를 Config 에서 자동으로 읽는다. config = 집계 Config. Config.Build.CostSource = { [종류] = { 경로... } } 가 가리키는 자리의 숫자를 모은다
-- (종류를 더하거나 건설비를 바꿔도 이 함수·화면 코드는 그대로다). 경로가 끊겼거나 숫자가 아니면 그 종류는 뺀다(= "건설비 없음").
function BuildUiState.costsFromConfig(config: any): { [string]: number }
	local out: { [string]: number } = {}
	local source = if type(config) == "table" and type(config.Build) == "table" then config.Build.CostSource else nil
	if type(source) ~= "table" then
		return out
	end
	for kind, path in source do
		local node: any = config
		if type(path) == "table" then
			for _, key in path do
				node = if type(node) == "table" then node[key] else nil
			end
		else
			node = nil
		end
		if type(node) == "number" then
			out[kind] = node
		end
	end
	return out
end

function BuildUiState.menuCompute(input: any): MenuViewModel
	local build = tableOf(input.Strings, "Build", "Strings")
	local registry = input.Registry
	local snapshot = input.Snapshot
	local limits = tableOf(tableOf(input.Cfg, "Limits", "Cfg"), "PerPlayerKind", "Cfg.Limits")
	local visible = input.Faction ~= nil
		and input.Faction == input.CivilianFaction
		and input.Phase ~= nil
		and input.Phase == input.AlivePhase

	local rows: { MenuRow } = {}
	if visible then
		local kinds = tableOf(build, "Kinds", "Strings.Build")
		local countFormat = stringOf(build, "Count", "Strings.Build")
		for _, kind in registry.List do
			local text = tableOf(kinds, kind, "Strings.Build.Kinds")
			local limit = numberOf(limits, kind, "Cfg.Limits.PerPlayerKind")
			local count = if snapshot ~= nil then snapshot.Counts[kind] or 0 else 0
			table.insert(rows, {
				Kind = kind,
				Name = stringOf(text, "Name", "Strings.Build.Kinds." .. kind),
				Desc = stringOf(text, "Desc", "Strings.Build.Kinds." .. kind),
				CostText = costText(build, input.Costs, kind),
				CountText = string.format(countFormat, count, limit),
				Selected = input.Selected == kind and not input.Demolish,
				CanSelect = snapshot == nil or count < limit,
			})
		end
	end

	local hint: string
	if input.Demolish then
		hint = stringOf(build, "DemolishHint", "Strings.Build")
	elseif input.IsTouch then
		hint = stringOf(build, "HintTouch", "Strings.Build")
	else
		local names = tableOf(build, "KeyNames", "Strings.Build")
		local shown: { string } = {}
		for _, slot in HINT_KEY_ORDER do
			local key = input.Keys[slot]
			table.insert(shown, if type(names[key]) == "string" then names[key] else tostring(key))
		end
		hint = string.format(stringOf(build, "HintPc", "Strings.Build"), table.unpack(shown))
	end

	local messageText: string? = nil
	local messageIsError = false
	local result = input.Result
	if result ~= nil then
		local age = input.Now - result.At
		if age >= 0 and age < input.ResultClearSeconds then
			if result.Ok then
				messageText = stringOf(build, if result.Removed then "OkRemoved" else "OkPlaced", "Strings.Build")
			else
				local results = tableOf(build, "Results", "Strings.Build")
				local text = results[result.Code]
				messageText = if type(text) == "string"
					then text
					else stringOf(results, "Error", "Strings.Build.Results")
				messageIsError = true
			end
		end
	end

	return {
		ButtonVisible = visible,
		ButtonText = stringOf(build, "OpenButton", "Strings.Build"),
		Rows = rows,
		HintText = hint,
		MessageText = messageText,
		MessageIsError = messageIsError,
	}
end

function BuildUiState.ghostPoint(
	cfg: any,
	origin: { x: number, y: number, z: number },
	look: { x: number, z: number },
	aimPoint: { x: number, z: number }?,
	isTouch: boolean
): { x: number, z: number }
	local forward = numberOf(tableOf(cfg, "Client", "cfg"), "GhostForward", "cfg.Client")
	local maxDistance = numberOf(tableOf(cfg, "Place", "cfg"), "MaxDistance", "cfg.Place")
	local lookX, lookZ = look.x, look.z
	local lookLength = if isFinite(lookX) and isFinite(lookZ) then math.sqrt(lookX * lookX + lookZ * lookZ) else 0
	if lookLength <= 0 then
		lookX, lookZ, lookLength = 0, -1, 1
	end
	local x, z
	if not isTouch and aimPoint ~= nil and isFinite(aimPoint.x) and isFinite(aimPoint.z) then
		x, z = aimPoint.x, aimPoint.z
	else
		x, z = origin.x + lookX / lookLength * forward, origin.z + lookZ / lookLength * forward
	end
	local dx, dz = x - origin.x, z - origin.z
	local distance = math.sqrt(dx * dx + dz * dz)
	if distance > maxDistance then
		local scale = maxDistance / distance
		x, z = origin.x + dx * scale, origin.z + dz * scale
	end
	return { x = x, z = z }
end

function BuildUiState.rotateYaw(cfg: any, yaw: number): number
	if not isFinite(yaw) then
		return 0
	end
	return normalizeYaw(yaw + numberOf(tableOf(cfg, "Place", "cfg"), "YawStep", "cfg.Place"))
end

function BuildUiState.ghostCompute(input: any): Ghost
	local place = tableOf(input.Cfg, "Place", "Cfg")
	local maxDistance = numberOf(place, "MaxDistance", "Cfg.Place")
	local maxGap = numberOf(place, "MaxHeightGap", "Cfg.Place")
	local minNormalY = numberOf(place, "MinNormalY", "Cfg.Place")
	local ui = input.UiCfg
	local ground = input.Ground
	local hitGround = ground ~= nil and ground.Hit == true and isFinite(ground.Y) and isFinite(ground.NormalY)

	local code = BuildUiState.GhostCode.Ok
	local dx, dz = input.X - input.PlayerX, input.Z - input.PlayerZ
	if input.Count >= input.Limit then
		code = BuildUiState.GhostCode.Full
	elseif
		math.sqrt(dx * dx + dz * dz) > maxDistance
		or (hitGround and math.abs((ground.Y :: number) - input.PlayerFootY) > maxGap)
	then
		code = BuildUiState.GhostCode.TooFar
	elseif not hitGround then
		code = BuildUiState.GhostCode.NoGround
	elseif ground.IsWater == true then
		code = BuildUiState.GhostCode.Water
	elseif (ground.NormalY :: number) < minNormalY then
		code = BuildUiState.GhostCode.Steep
	end

	local valid = code == BuildUiState.GhostCode.Ok
	local colorKey = if valid then "GhostValidColor" elseif input.Demolish then "DemolishColor" else "GhostInvalidColor"
	return {
		Valid = valid,
		Code = code,
		Color = colorOf(ui, colorKey, "ui"),
		Transparency = numberOf(ui, "GhostTransparency", "ui"),
	}
end

-- 막대 위 한 줄(힌트 문구) 크기: 높이 = HintTextSize + ModeTextExtra, 막대 윗면과의 간격 ModeTextGap(구조 상수 — View 가 같이 쓴다)
BuildUiState.ModeTextGap = 6
BuildUiState.ModeTextExtra = 8
function BuildUiState.modeTextHeight(ui: any): number
	return numberOf(ui, "HintTextSize", "ui") + BuildUiState.ModeTextExtra
end

local BAR_SCAN_STEP = 8 -- 격자 탐색 간격(px): 막대 세로 자리를 찾는 배치 해상도(게임플레이 수치가 아니라 계산 정밀도)

local function rectOverlapArea(a: Rect, b: Rect): number
	local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	if width <= 0 or height <= 0 then
		return 0
	end
	return width * height
end

-- 막대 위 한 줄(힌트 문구)의 자리(12단계): 막대 첫 줄 바로 위 → 막대 바로 아래 → 격자 탐색(avoid·막대 버튼과 겹침 0, 막대에 가까운 순) → 모두 안 되면 막대 바로 위. 너비 = 막대 첫 줄 너비(ModeTextMinWidth 이상).
function BuildUiState.modePlaceText(
	ui: any,
	screen: Screen,
	rects: { [string]: Rect },
	names: { string },
	avoid: { Rect }?
): Rect
	local first = rects[names[1]]
	local last = BuildUiState.firstRowLast(rects, names) :: Rect
	local above = BuildUiState.modeTextRect(ui, screen, first, last)
	if avoid == nil then
		return above
	end
	local blockers: { Rect } = table.clone(avoid)
	for _, name in names do
		table.insert(blockers, rects[name])
	end
	local function free(rect: Rect): boolean
		if
			rect.x < -1e-9
			or rect.y < -1e-9
			or rect.x + rect.w > screen.w + 1e-9
			or rect.y + rect.h > screen.h + 1e-9
		then
			return false
		end
		for _, other in blockers do
			if rectOverlapArea(rect, other) > 0 then
				return false
			end
		end
		return true
	end
	if free(above) then
		return above
	end
	local bottomMost = first
	for _, name in names do
		if rects[name].y + rects[name].h > bottomMost.y + bottomMost.h then
			bottomMost = rects[name]
		end
	end
	local below = { x = above.x, y = bottomMost.y + bottomMost.h + BuildUiState.ModeTextGap, w = above.w, h = above.h }
	if free(below) then
		return below
	end
	-- 격자 탐색: 막대 첫 줄 너비 → 그보다 좁은 너비들(ModeTextMinWidth 의 1·0.75·0.5 배, 글자는 잘린다) 순서로 시도한다
	local widths = { above.w }
	local minWidth = if type(ui.ModeTextMinWidth) == "number" then ui.ModeTextMinWidth else above.w
	for _, factor in { 1, 0.75, 0.5 } do
		if minWidth * factor < above.w then
			table.insert(widths, minWidth * factor)
		end
	end
	for _, width in widths do
		local best: Rect? = nil
		local bestDistance = math.huge
		local top = 0
		while top + above.h <= screen.h + 1e-9 do
			local left = 0
			while left + width <= screen.w + 1e-9 do
				local candidate = { x = left, y = top, w = width, h = above.h }
				local distance = math.abs(top - above.y) + math.abs(left - above.x)
				if distance < bestDistance and free(candidate) then
					best, bestDistance = candidate, distance
				end
				left += BAR_SCAN_STEP
			end
			top += BAR_SCAN_STEP
		end
		if best ~= nil then
			return best
		end
	end
	return above
end

-- 첫 줄의 마지막 버튼(막대가 두 줄로 놓였을 수 있다: 첫 버튼과 윗면 y 가 같은 마지막 버튼). 막대 위 한 줄은 첫 줄 너비다.
function BuildUiState.firstRowLast(rects: { [string]: Rect }, names: { string }): Rect?
	local first = rects[names[1]]
	if first == nil then
		return nil
	end
	local last = first
	for _, name in names do
		local rect = rects[name]
		if rect ~= nil and math.abs(rect.y - first.y) < 1e-6 then
			last = rect
		end
	end
	return last
end

-- 막대 위 한 줄 영역: 가운데 정렬, 폭 = min(PanelWidth, 화면 너비 - 2 × Padding), 막대 첫 버튼 윗면 바로 위(ModeTextGap).
function BuildUiState.modeTextRect(ui: any, screen: Screen, firstBar: Rect, lastBar: Rect?): Rect
	local height = BuildUiState.modeTextHeight(ui)
	if lastBar ~= nil then
		-- 12단계: 첫 줄 전체 너비(첫 버튼 왼쪽 ~ 첫 줄 마지막 버튼 오른쪽)와 같다(좁은 화면에서 다른 HUD 를 덜 가리게). 그 너비가 ModeTextMinWidth 보다 좁으면(세로 한 줄 막대) 오른쪽 끝을 맞춰 왼쪽으로 넓힌다.
		local right = lastBar.x + lastBar.w
		local width = right - firstBar.x
		local minWidth = if type(ui.ModeTextMinWidth) == "number" then ui.ModeTextMinWidth else 0
		if width < minWidth then
			width = minWidth
		end
		return {
			x = math.max(0, right - width),
			y = firstBar.y - BuildUiState.ModeTextGap - height,
			w = width,
			h = height,
		}
	end
	local padding = numberOf(ui, "Padding", "ui")
	local width = math.max(0, math.min(numberOf(ui, "PanelWidth", "ui"), screen.w - 2 * padding))
	return { x = (screen.w - width) / 2, y = firstBar.y - BuildUiState.ModeTextGap - height, w = width, h = height }
end

-- avoid(12단계, 선택): 막대와 막대 위 한 줄이 피할 다른 HUD 영역들(전투 HUD·점프 영역 등). 기본 자리(아래 규칙)가 avoid 와 겹치면 세로 위치를 8px 격자로 훑어 겹침 0 인 가장 가까운 자리를 쓴다(없으면 기본 자리).
function BuildUiState.modeBarRects(ui: any, screen: Screen, names: { string }, avoid: { Rect }?): { [string]: Rect }
	local rects: { [string]: Rect } = {}
	local count = #names
	if count == 0 then
		return rects
	end
	local buttonW, buttonH = pairOf(ui, "ModeBarButtonSize", "ui")
	local gap = numberOf(ui, "ModeBarGap", "ui")
	local margin = numberOf(ui, "Padding", "ui")
	local gaps = gap * (count - 1)
	local width = buttonW
	if count * buttonW + gaps > screen.w then
		width = math.max(0, (screen.w - 2 * margin - gaps) / count)
	end
	local total = count * width + gaps
	local startX = (screen.w - total) / 2
	local y = screen.h - numberOf(ui, "ModeBarBottomMargin", "ui") - buttonH
	-- 12단계: 위쪽 띠 규칙. ModeBarBandTop 이 있고 "막대 위 한 줄 + 막대"가 위쪽 가운데 열기 버튼 줄(윗면 ModeBarBandTop) 아래·화면 가운데 조준선(가운데 ModeBarCenterHalf 위) 위의 띠에 들어가면(높은 화면) 거기에 둔다.
	-- 낮은 화면(휴대폰 가로)에는 그 띠가 없어 위의 아래 여백 식(조준선·재장전 막대 아래)을 쓴다.
	if type(ui.ModeBarBandTop) == "number" then
		local barTop = ui.ModeBarBandTop + BuildUiState.modeTextHeight(ui) + BuildUiState.ModeTextGap
		if barTop + buttonH <= screen.h / 2 - numberOf(ui, "ModeBarCenterHalf", "ui") then
			y = barTop
		end
	end
	-- cols 칸씩 줄바꿈해서 놓는다(cols == count 면 한 줄). 위 한 줄(힌트 문구)은 첫 줄 위 · 첫 줄 너비.
	local function build(top: number, left: number, cols: number): { [string]: Rect }
		local built: { [string]: Rect } = {}
		for index, name in names do
			local column = (index - 1) % cols
			local row = (index - 1) // cols
			built[name] = {
				x = left + column * (width + gap),
				y = top + row * (buttonH + gap),
				w = width,
				h = buttonH,
			}
		end
		return built
	end
	local function layoutWidth(cols: number): number
		return cols * width + (cols - 1) * gap
	end
	local function overlap(top: number, left: number, cols: number): number
		local built = build(top, left, cols)
		local sum = 0
		for _, other in avoid :: { Rect } do
			for _, rect in built do
				sum += rectOverlapArea(rect, other)
			end
		end
		return sum
	end
	local x = startX
	local columns = count
	if avoid ~= nil and overlap(y, x, columns) > 0 then
		-- 기본 자리와 가장 가까운(세로 거리 + 가로 거리) 겹침 0 자리를 8px 격자로 찾는다(막대 버튼만 본다 — 막대 위 한 줄은 modePlaceText 가 따로 놓는다).
		-- 한 줄로 안 되면 두 줄(칸 수의 절반씩), 그래도 안 되면 세로 한 줄로 바꿔 다시 찾는다(좁은 화면에서 전투 HUD 와 같이 보이는 건설 모드를 위해).
		local found = false
		for _, cols in { count, math.ceil(count / 2), 1 } do
			local rows = math.ceil(count / cols)
			local height = rows * buttonH + (rows - 1) * gap
			local best: { number }? = nil
			local bestDistance = math.huge
			local top = 0
			while top + height <= screen.h + 1e-9 do
				local left = 0
				while left + layoutWidth(cols) <= screen.w + 1e-9 do
					local distance = math.abs(top - y) + math.abs(left - startX)
					if distance < bestDistance and overlap(top, left, cols) == 0 then
						best, bestDistance = { top, left }, distance
					end
					left += BAR_SCAN_STEP
				end
				top += BAR_SCAN_STEP
			end
			if best ~= nil then
				y, x, columns, found = best[1], best[2], cols, true
				break
			end
		end
		if not found then
			columns = count
		end
	end
	return build(y, x, columns)
end

function BuildUiState.panelRect(ui: any, screen: Screen, rowCount: number): Rect
	local padding = numberOf(ui, "Padding", "ui")
	local rowGap = numberOf(ui, "RowGap", "ui")
	local _, closeHeight = pairOf(ui, "CloseButtonSize", "ui")
	local rows = if isFinite(rowCount) and rowCount > 0 then math.floor(rowCount) else 0
	local rowsHeight = if rows == 0 then 0 else rows * numberOf(ui, "RowHeight", "ui") + (rows - 1) * rowGap

	local content = 2 * padding
		+ numberOf(ui, "TitleHeight", "ui")
		+ numberOf(ui, "MessageHeight", "ui")
		+ rowsHeight
		+ numberOf(ui, "HintTextSize", "ui") * 2
		+ closeHeight
		+ padding * 4
	local width = math.max(0, math.min(numberOf(ui, "PanelWidth", "ui"), screen.w - 2 * padding))
	local height = math.max(0, math.min(content, screen.h * numberOf(ui, "PanelMaxHeightScale", "ui")))
	return { x = (screen.w - width) / 2, y = (screen.h - height) / 2, w = width, h = height }
end

return BuildUiState
