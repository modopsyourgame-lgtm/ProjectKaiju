--!strict
-- [순수] 기지 반파·재건 알림(토스트)의 상태·문구·배치(8단계 base-client). 계약: docs/stages/stage-8.md §3.5·§3.6, 결정 D-207. 클라이언트 BaseController·Ui/BaseToastView 가 쓴다(7b SpawnChoiceUiState 와 같은 패턴).
-- 사양: "PC·모바일 모두 지원" — 화면 크기는 'UIScale 적용 전 px'(다른 View 와 같은 규약). 토스트는 눌러서 쓰는 버튼이 아니다(읽기 전용).
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 서버 값은 표시용이다(반파·재건 판정은 서버 BaseService). 설정 오류(Strings 키 누락·Config 값 비유한)는 error, 외부 값(이벤트·Attribute)은 오류 없이 nil/안전하게.
--
-- ■ Event = { BaseId: string, Event: string(Names.BaseEvent 값), RebuildAt: number, ServerTime: number } — 서버 Base.StatusChanged 페이로드(Rebuilt 면 RebuildAt = 0).
-- ■ parseEvent(cfg, payload) → Event?: payload 가 표이고 BaseId 가 1 이상 cfg.MaxIdLength(Config.Base.Client) 이하 문자열, Event 가 "HalfDestroyed" 또는 "Rebuilt", ServerTime 이 유한한 숫자,
--     HalfDestroyed 면 RebuildAt 이 유한하고 > 0 이어야 한다(Rebuilt 면 RebuildAt 은 0 으로 본다). 하나라도 어긋나면 nil. 남는 필드는 무시. 새 표를 돌려준다.
-- ■ dedupKey(event) → string: BaseId .. "|" .. Event .. "|" .. floor(RebuildAt)(같은 반파·재건이 이벤트와 접속 동기화 양쪽으로 와도 한 번만 보이게). accept(seen, event) → boolean: seen[key] 가 없으면 true 로 표시하고 true, 있으면 false.
--     seen 이 쌓이지 않게 연결부는 Rebuilt 를 받으면 그 기지의 이전 키를 지운다(연결부 몫 — 이 모듈은 seen 표만 바꾼다).
-- ■ minutesLeft(remainingSeconds) → number: 올림(초 / 60), 최소 1. 비유한·음수·0 이하는 1.
-- ■ baseName(strings, baseId) → string: Strings.Base.Names[baseId], 없으면 Strings.Base.UnknownName. strings = Config.Strings(전체, Base 섹션을 안에서 꺼낸다).
-- ■ message(strings, event, serverNow) → string: HalfDestroyed → format(Strings.Base.HalfDestroyed, 기지 이름, minutesLeft(event.RebuildAt - serverNow)), Rebuilt → format(Strings.Base.Rebuilt, 기지 이름). 모르는 Event 는 error.
-- ■ eventsFromAttributes(bases, serverNow) → { Event }: 접속 동기화. bases = { { BaseId: string, State: any, RebuildAt: any } }(연결부가 Workspace.Map.Bases 폴더 Attribute 에서 읽는다, 입력 순서 보존).
--     State == "HalfDestroyed" 이고 RebuildAt 이 유한한 숫자이며 RebuildAt > serverNow 인 기지만 { BaseId, Event = "HalfDestroyed", RebuildAt, ServerTime = serverNow } 로 돌려준다(Intact·이미 지난 재건 시각·잘못된 값은 알림 없음).
-- ■ compute(input) → ViewModel. input = { Toasts: { Toast }, Now: number(클라이언트 시계 os.clock), ServerNow: number(workspace:GetServerTimeNow()), CfgClient: Config.Base.Client, UiCfg: Config.Ui.BaseToast, Strings: Config.Strings }.
--     Toast = { Key: string(dedupKey), Event: Event, At: number(받은 Now) }. 표시 대상 = 0 <= Now - At < CfgClient.ToastSeconds(만료·미래 At 제외) 인 것 중 **가장 최근 CfgClient.MaxVisible 개**. 순서 = At 내림차순(최신이 위), 같으면 입력 뒤쪽이 위.
--     Row = { Key, Text = message(Strings, Event, ServerNow), Kind = Event.Event, Alpha }. 남은 시간 = ToastSeconds - (Now - At). Alpha = 1(남은 시간 >= UiCfg.FadeSeconds) 아니면 남은 시간 / UiCfg.FadeSeconds. 입력 표는 바꾸지 않는다.
-- ■ toastRects(ui, screen, anchorRect, count, options?) → { Rect }: ui = Config.Ui.BaseToast, anchorRect = SpawnChoiceUiState.buttonRect 결과(스폰 위치 열기 버튼 영역). options = { Avoid: { Rect }?, Slots: number? }.
--     (1) 기본 자리: 앵커 아래 가운데 세로 열. 너비 = min(Size[1], screen.w - 2 × ScreenMargin)(0 이하로 안 내려간다), x = (screen.w - 너비) / 2, 첫 y = anchorRect.y + anchorRect.h + AnchorGap, 다음 y = 이전 y + Size[2] + Gap. 높이 = Size[2].
--         아랫면이 screen.h 를 넘거나 Avoid 중 하나와 겹치는 줄부터는 만들지 않는다(앞에서부터 들어가는 만큼만). 줄은 Slots(없으면 count, 최소 count)개까지 계산하고 앞의 count 개를 돌려준다(count 가 달라도 줄 i 의 자리는 같다).
--     (2) 폴백(Avoid 가 있고 기본 자리가 Slots 개를 못 담을 때만): 앵커·Avoid 를 Gap 만큼 피하고 ScreenMargin 안쪽 화면에서 줄이 가장 많이 들어가는 빈자리를 찾는다(줄 수 > 너비 > 위쪽 순). 너비는 Size[1] 에서 MinWidth(화면이 더 좁으면 그 너비)까지 줄일 수 있고,
--         빈 구간이 여럿이면 가장 넓은 것(같으면 화면 가운데에 가까운 것) 안에서 가운데 정렬한다. 폴백이 기본 자리보다 줄을 더 담지 못하면 기본 자리를 쓴다. Avoid 가 nil 이면 폴백 없이 (1) 만(순수 단위 시험·장애물을 모르는 호출). Avoid 가 있으면 모든 줄이 화면 안·Avoid 와 겹침 0.

local BaseUiState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Options = { Avoid: { Rect }?, Slots: number? }
export type Screen = { w: number, h: number }
export type Event = { BaseId: string, Event: string, RebuildAt: number, ServerTime: number }
export type Toast = { Key: string, Event: Event, At: number }
export type Row = { Key: string, Text: string, Kind: string, Alpha: number }
export type ViewModel = { Rows: { Row } }
export type Input = {
	Toasts: { Toast },
	Now: number,
	ServerNow: number,
	CfgClient: any,
	UiCfg: any,
	Strings: any,
}
export type AttributeBase = { BaseId: string, State: any, RebuildAt: any }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("BaseUiState: " .. where .. "." .. key .. " 는 유한한 수여야 한다")
	end
	return value
end

local function pairOf(tbl: any, key: string, where: string): (number, number)
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("BaseUiState: " .. where .. "." .. key .. " 는 유한한 수 두 개의 표여야 한다")
	end
	return value[1], value[2]
end

local function baseStrings(strings: any): any
	local section = if type(strings) == "table" then strings.Base else nil
	if type(section) ~= "table" then
		error("BaseUiState: Strings.Base 가 없다")
	end
	return section
end

-- 서버 이벤트 이름(= Names.BaseEvent, 순수 모듈은 require 금지라 문자열로 비교한다)
local EVENT_HALF_DESTROYED = "HalfDestroyed"
local EVENT_REBUILT = "Rebuilt"

function BaseUiState.parseEvent(cfg: any, payload: any): Event?
	local maxIdLength = numberOf(cfg, "MaxIdLength", "Client")
	if type(payload) ~= "table" then
		return nil
	end
	local baseId = payload.BaseId
	if type(baseId) ~= "string" or #baseId < 1 or #baseId > maxIdLength then
		return nil
	end
	local kind = payload.Event
	if kind ~= EVENT_HALF_DESTROYED and kind ~= EVENT_REBUILT then
		return nil
	end
	if not isFinite(payload.ServerTime) then
		return nil
	end
	local rebuildAt = 0
	if kind == EVENT_HALF_DESTROYED then
		if not isFinite(payload.RebuildAt) or payload.RebuildAt <= 0 then
			return nil
		end
		rebuildAt = payload.RebuildAt
	end
	return { BaseId = baseId, Event = kind, RebuildAt = rebuildAt, ServerTime = payload.ServerTime }
end

function BaseUiState.dedupKey(event: Event): string
	return string.format("%s|%s|%.0f", event.BaseId, event.Event, math.floor(event.RebuildAt))
end

function BaseUiState.accept(seen: { [string]: boolean }, event: Event): boolean
	local key = BaseUiState.dedupKey(event)
	if seen[key] then
		return false
	end
	seen[key] = true
	return true
end

function BaseUiState.minutesLeft(remainingSeconds: number): number
	if not isFinite(remainingSeconds) or remainingSeconds <= 0 then
		return 1
	end
	return math.max(1, math.ceil(remainingSeconds / 60))
end

function BaseUiState.baseName(strings: any, baseId: string): string
	local section = baseStrings(strings)
	local names = section.Names
	local name = if type(names) == "table" then names[baseId] else nil
	if type(name) == "string" then
		return name
	end
	return section.UnknownName
end

function BaseUiState.message(strings: any, event: Event, serverNow: number): string
	local section = baseStrings(strings)
	local name = BaseUiState.baseName(strings, event.BaseId)
	if event.Event == EVENT_HALF_DESTROYED then
		return string.format(section.HalfDestroyed, name, BaseUiState.minutesLeft(event.RebuildAt - serverNow))
	elseif event.Event == EVENT_REBUILT then
		return string.format(section.Rebuilt, name)
	end
	error("BaseUiState.message: 모르는 Event: " .. tostring(event.Event))
end

function BaseUiState.eventsFromAttributes(bases: { AttributeBase }, serverNow: number): { Event }
	local events: { Event } = {}
	if not isFinite(serverNow) then
		return events
	end
	for _, base in bases do
		if
			type(base) == "table"
			and type(base.BaseId) == "string"
			and base.State == EVENT_HALF_DESTROYED
			and isFinite(base.RebuildAt)
			and base.RebuildAt > serverNow
		then
			table.insert(events, {
				BaseId = base.BaseId,
				Event = EVENT_HALF_DESTROYED,
				RebuildAt = base.RebuildAt,
				ServerTime = serverNow,
			})
		end
	end
	return events
end

function BaseUiState.compute(input: Input): ViewModel
	local toastSeconds = numberOf(input.CfgClient, "ToastSeconds", "Client")
	local maxVisible = math.floor(numberOf(input.CfgClient, "MaxVisible", "Client"))
	local fadeSeconds = numberOf(input.UiCfg, "FadeSeconds", "Ui.BaseToast")
	local now = input.Now
	local shown: { { Toast: Toast, Index: number } } = {}
	if isFinite(now) then
		for index, toast in input.Toasts do
			local age = now - toast.At
			if isFinite(toast.At) and age >= 0 and age < toastSeconds then
				table.insert(shown, { Toast = toast, Index = index })
			end
		end
	end
	-- 최신이 위(At 내림차순, 같으면 입력 뒤쪽이 위)
	table.sort(shown, function(a, b)
		if a.Toast.At ~= b.Toast.At then
			return a.Toast.At > b.Toast.At
		end
		return a.Index > b.Index
	end)
	local rows: { Row } = {}
	for position, entry in shown do
		if position > maxVisible then
			break
		end
		local toast = entry.Toast
		local remaining = toastSeconds - (now - toast.At)
		local alpha = 1
		if remaining < fadeSeconds then
			alpha = remaining / fadeSeconds
		end
		table.insert(rows, {
			Key = toast.Key,
			Text = BaseUiState.message(input.Strings, toast.Event, input.ServerNow),
			Kind = toast.Event.Event,
			Alpha = alpha,
		})
	end
	return { Rows = rows }
end

local EPS = 1e-6

local function overlapsRect(a: Rect, b: Rect): boolean
	return a.x < b.x + b.w - EPS and b.x < a.x + a.w - EPS and a.y < b.y + b.h - EPS and b.y < a.y + a.h - EPS
end

local TOAST_SCAN_STEP = 8 -- 격자 탐색 간격(px): 토스트 세로 자리를 찾는 배치 해상도(게임플레이 수치가 아니라 계산 정밀도)

local function overlapsAny(rect: Rect, obstacles: { Rect }): boolean
	for _, obstacle in obstacles do
		if overlapsRect(rect, obstacle) then
			return true
		end
	end
	return false
end

-- 세로 구간 [y0, y1] 에서 장애물(위아래·좌우 clearance 만큼 부풀림)을 피한 가로 빈 구간 중 가장 알맞은 것을 고른다.
-- 알맞음 = (fullWidth 로 자른) 너비가 넓은 것, 같으면 화면 가운데에 가까운 것. 돌려주는 값 = x, 너비(없으면 0 너비).
local function bestSlot(
	obstacles: { Rect },
	y0: number,
	y1: number,
	left: number,
	right: number,
	clearance: number,
	fullWidth: number,
	centerX: number
): (number, number)
	local blocks: { { number } } = {}
	for _, obstacle in obstacles do
		if obstacle.y - clearance < y1 - EPS and obstacle.y + obstacle.h + clearance > y0 + EPS then
			table.insert(blocks, { obstacle.x - clearance, obstacle.x + obstacle.w + clearance })
		end
	end
	table.sort(blocks, function(a, b)
		return a[1] < b[1]
	end)
	local bestX, bestWidth, bestDistance = left, 0, math.huge
	local function consider(from: number, to: number)
		local width = math.min(to - from, fullWidth)
		if width <= 0 then
			return
		end
		local x = math.clamp(centerX - width / 2, from, to - width)
		local distance = math.abs(x + width / 2 - centerX)
		if width > bestWidth + EPS or (width >= bestWidth - EPS and distance < bestDistance - EPS) then
			bestX, bestWidth, bestDistance = x, width, distance
		end
	end
	local cursor = left
	for _, block in blocks do
		if block[1] > cursor then
			consider(cursor, math.min(block[1], right))
		end
		cursor = math.max(cursor, block[2])
	end
	if cursor < right then
		consider(cursor, right)
	end
	return bestX, bestWidth
end

function BaseUiState.toastRects(ui: any, screen: Screen, anchorRect: Rect, count: number, options: Options?): { Rect }
	local sizeW, sizeH = pairOf(ui, "Size", "Ui.BaseToast")
	local anchorGap = numberOf(ui, "AnchorGap", "Ui.BaseToast")
	local gap = numberOf(ui, "Gap", "Ui.BaseToast")
	local margin = numberOf(ui, "ScreenMargin", "Ui.BaseToast")
	local rects: { Rect } = {}
	if not isFinite(count) or count < 1 then
		return rects
	end
	local wanted = math.floor(count)
	local slots = wanted
	local avoid: { Rect }? = nil
	if options ~= nil then
		avoid = options.Avoid
		if isFinite(options.Slots) then
			slots = math.max(wanted, math.floor(options.Slots :: number))
		end
	end
	local obstacles: { Rect } = if avoid ~= nil then avoid else {}

	-- (1) 기본 자리: 앵커 아래 가운데 열(Avoid 와 겹치는 줄부터는 만들지 않는다)
	local fullWidth = math.max(0, math.min(sizeW, screen.w - 2 * margin))
	local x = (screen.w - fullWidth) / 2
	local y = anchorRect.y + anchorRect.h + anchorGap
	local primary: { Rect } = {}
	for _ = 1, slots do
		if y + sizeH > screen.h then
			break -- 아랫면이 화면 밖인 줄부터는 만들지 않는다
		end
		local rect = { x = x, y = y, w = fullWidth, h = sizeH }
		if overlapsAny(rect, obstacles) then
			break
		end
		table.insert(primary, rect)
		y += sizeH + gap
	end

	local chosen = primary
	if avoid ~= nil and #primary < slots then
		-- (2) 폴백: 기본 자리에 줄이 모자라면(모바일 가로·좁은 화면) 장애물을 피한 빈자리(위쪽 우선, 너비는 MinWidth 까지 줄인다)에서 가장 많이 들어가는 곳
		local minWidth = math.min(numberOf(ui, "MinWidth", "Ui.BaseToast"), fullWidth)
		local blockers: { Rect } = { anchorRect }
		for _, obstacle in obstacles do
			table.insert(blockers, obstacle)
		end
		local left, right, top, bottom = margin, screen.w - margin, margin, screen.h - margin
		for rowCount = slots, #primary + 1, -1 do
			local span = rowCount * sizeH + (rowCount - 1) * gap
			local ys = { top, bottom - span }
			for _, blocker in blockers do
				table.insert(ys, blocker.y + blocker.h + gap)
			end
			-- 12단계: 장애물 아랫면 말고도 격자(TOAST_SCAN_STEP)를 훑는다 — 작은 휴대폰 화면의 좁은 빈틈에도 들어가게
			local scanY = top
			while scanY + span <= bottom + EPS do
				table.insert(ys, scanY)
				scanY += TOAST_SCAN_STEP
			end
			table.sort(ys)
			local bestY, bestX, bestWidth = 0, 0, 0
			for _, y0 in ys do
				if y0 >= top - EPS and y0 + span <= bottom + EPS then
					local slotX, slotWidth =
						bestSlot(blockers, y0, y0 + span, left, right, gap, fullWidth, screen.w / 2)
					if slotWidth >= minWidth and slotWidth > 0 and slotWidth > bestWidth + EPS then
						bestY, bestX, bestWidth = y0, slotX, slotWidth
					end
				end
			end
			if bestWidth > 0 then
				local found: { Rect } = {}
				for index = 1, rowCount do
					table.insert(
						found,
						{ x = bestX, y = bestY + (index - 1) * (sizeH + gap), w = bestWidth, h = sizeH }
					)
				end
				chosen = found
				break
			end
		end
	end

	for index = 1, math.min(wanted, #chosen) do
		table.insert(rects, chosen[index])
	end
	return rects
end

return BaseUiState
