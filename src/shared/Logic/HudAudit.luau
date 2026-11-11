--!strict
-- [순수] 통합 HUD 배치 검사(12-가). 계약: docs/stages/stage-12-13.md §3.1. 구현: hud-layout 패키지.
-- 한 화면·한 장면에서 "동시에 보이는 모든 HUD 요소"의 영역 목록을 받아 (1) 화면 밖 (2) 서로 겹침 (3) 버튼 크기 미달 (4) 잘못된 영역(NaN·음수 크기)·중복 ID 를 찾는다.
-- Roblox 를 모르고 require 도 없다. 좌표는 "UIScale 적용 전 px"(= 실제 화면 ÷ 배율)이고, 버튼 크기 검사는 × 배율한 실제 크기로 한다.
-- 겹침 규칙: 두 요소의 겹친 면적 > opts.Tolerance 이면 위반. 단 (a) 한쪽이 다른 쪽의 Parent 이면 허용 (b) Kind 쌍이 opts.ExemptKindPairs("종류A|종류B", 사전순)에 있으면 허용.
--   Kind: "Button"(눌러서 쓴다 — 크기 검사 대상) | "Panel" | "Label" | "Bar" | "Marker"(조준선 같은 장식) | "Reserved"(Roblox 기본 UI 추정 영역: 점프·이동 스틱·플레이어 목록·채팅).
--   "Reserved" 는 화면 밖 검사에서 제외한다(추정 영역이라) — 다른 요소와의 겹침은 똑같이 센다.

local HudAudit = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Screen = { w: number, h: number }
export type Kind = "Button" | "Panel" | "Label" | "Bar" | "Marker" | "Reserved"

export type Element = {
	Id: string, -- "<묶음>.<이름>" (예: "Combat.Fire", "Core.Points"). 한 장면 안에서 유일
	Rect: Rect,
	Kind: Kind,
	Group: string, -- 묶음 이름(Config.Hud.Scenes[*].Groups 의 문자열). 보고서용
	Parent: string?, -- 부모 요소 ID(부모와는 겹쳐도 된다)
}

export type Options = {
	Scale: number, -- UIScale(PC 1.0, 터치 Config.Platform.Mobile.UiScale)
	MinButtonPx: number, -- Config.Hud.MinButtonPx
	Tolerance: number, -- Config.Hud.OverlapTolerance (px²)
	ExemptKindPairs: { string }, -- Config.Hud.ExemptKindPairs
}

export type ViolationCode = "OutOfBounds" | "Overlap" | "TooSmall" | "BadRect" | "DuplicateId"

export type Violation = {
	Code: ViolationCode,
	A: string, -- 요소 ID
	B: string?, -- 겹침 상대(Overlap 만)
	Area: number?, -- 겹친 면적 px²(Overlap) 또는 화면 밖으로 나간 면적(OutOfBounds)
	Detail: string, -- 한국어 한 줄 설명(스펙 실패 메시지에 그대로 쓴다)
}

local BOUNDS_EPSILON = 1e-9 -- 부동소수 오차(px): 화면 가장자리에 정확히 맞닿은 요소를 밖으로 보지 않는다(게임플레이 수치 아님)
local AREA_EPSILON = 1e-6 -- 부동소수 오차(px²): 맞닿기만 한 요소의 겹침 면적이 0 이 아닌 극소값으로 나오는 것을 무시한다(게임플레이 수치 아님)

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 가상 화면 = 원본 크기 ÷ 배율. scale 이 0 이하·NaN 이면 error.
function HudAudit.virtualScreen(raw: Screen, scale: number): Screen
	if not isFinite(scale) or scale <= 0 then
		error("HudAudit.virtualScreen: scale 은 0 보다 큰 유한한 수여야 한다", 2)
	end
	return { w = raw.w / scale, h = raw.h / scale }
end

-- 두 사각형의 겹친 면적(px², 겹치지 않거나 너비·높이 0 이하면 0).
function HudAudit.overlapArea(a: Rect, b: Rect): number
	if a.w <= 0 or a.h <= 0 or b.w <= 0 or b.h <= 0 then
		return 0
	end
	local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	if width <= 0 or height <= 0 then
		return 0
	end
	return width * height
end

local function validRect(rect: any): boolean
	return type(rect) == "table"
		and isFinite(rect.x)
		and isFinite(rect.y)
		and isFinite(rect.w)
		and isFinite(rect.h)
		and rect.w > 0
		and rect.h > 0
end

local function fmt(value: number): string
	return string.format("%.1f", value)
end

local function rectText(rect: Rect): string
	return string.format("(%s,%s %sx%s)", fmt(rect.x), fmt(rect.y), fmt(rect.w), fmt(rect.h))
end

local function exemptSet(pairs: { string }): { [string]: boolean }
	local set: { [string]: boolean } = {}
	for _, entry in pairs do
		set[entry] = true
	end
	return set
end

local function kindPair(a: string, b: string): string
	if a <= b then
		return a .. "|" .. b
	end
	return b .. "|" .. a
end

local CODE_ORDER: { [string]: number } = { OutOfBounds = 1, Overlap = 2, TooSmall = 3, BadRect = 4, DuplicateId = 5 }

local function violationLess(a: Violation, b: Violation): boolean
	if a.Code ~= b.Code then
		return CODE_ORDER[a.Code] < CODE_ORDER[b.Code]
	end
	if a.A ~= b.A then
		return a.A < b.A
	end
	return (a.B or "") < (b.B or "")
end

-- 모든 위반(정렬: Code → A → B 사전순, 같은 입력은 같은 출력). 위반이 없으면 빈 배열.
function HudAudit.check(elements: { Element }, screen: Screen, opts: Options): { Violation }
	local violations: { Violation } = {}
	local exempt = exemptSet(opts.ExemptKindPairs)
	local seen: { [string]: boolean } = {}
	local usable: { Element } = {} -- 영역이 올바른 요소(겹침·화면 밖 검사 대상)

	for _, element in elements do
		if seen[element.Id] then
			table.insert(violations, {
				Code = "DuplicateId",
				A = element.Id,
				Detail = string.format("요소 ID %s 가 한 장면에 두 번 이상 나온다", element.Id),
			})
		end
		seen[element.Id] = true
		if validRect(element.Rect) then
			table.insert(usable, element)
		else
			table.insert(violations, {
				Code = "BadRect",
				A = element.Id,
				Detail = string.format(
					"%s 의 영역이 잘못됐다(NaN·무한대이거나 너비·높이가 0 이하)",
					element.Id
				),
			})
		end
	end

	-- 화면 안 + 버튼 크기
	for _, element in usable do
		local rect = element.Rect
		if element.Kind ~= "Reserved" then
			local outside = rect.x < -BOUNDS_EPSILON
				or rect.y < -BOUNDS_EPSILON
				or rect.x + rect.w > screen.w + BOUNDS_EPSILON
				or rect.y + rect.h > screen.h + BOUNDS_EPSILON
			if outside then
				local inside = HudAudit.overlapArea(rect, { x = 0, y = 0, w = screen.w, h = screen.h })
				table.insert(violations, {
					Code = "OutOfBounds",
					A = element.Id,
					Area = rect.w * rect.h - inside,
					Detail = string.format(
						"%s %s 가 화면(%sx%s) 밖으로 나간다",
						element.Id,
						rectText(rect),
						fmt(screen.w),
						fmt(screen.h)
					),
				})
			end
		end
		if element.Kind == "Button" then
			local actual = math.min(rect.w, rect.h) * opts.Scale
			if actual + BOUNDS_EPSILON < opts.MinButtonPx then
				table.insert(violations, {
					Code = "TooSmall",
					A = element.Id,
					Area = actual,
					Detail = string.format(
						"%s 버튼의 짧은 변이 화면에서 %spx(최소 %spx)",
						element.Id,
						fmt(actual),
						fmt(opts.MinButtonPx)
					),
				})
			end
		end
	end

	-- 겹침(쌍마다 한 번)
	for first = 1, #usable - 1 do
		local a = usable[first]
		for second = first + 1, #usable do
			local b = usable[second]
			local related = a.Parent == b.Id or b.Parent == a.Id
			if not related and not exempt[kindPair(a.Kind, b.Kind)] then
				local area = HudAudit.overlapArea(a.Rect, b.Rect)
				if area > opts.Tolerance + AREA_EPSILON then
					local idA, idB = a.Id, b.Id
					if idB < idA then
						idA, idB = idB, idA
					end
					table.insert(violations, {
						Code = "Overlap",
						A = idA,
						B = idB,
						Area = area,
						Detail = string.format(
							"%s %s 와 %s %s 가 %spx² 겹친다",
							a.Id,
							rectText(a.Rect),
							b.Id,
							rectText(b.Rect),
							fmt(area)
						),
					})
				end
			end
		end
	end

	table.sort(violations, violationLess)
	return violations
end

-- 위반 목록을 줄 단위 문자열로(스펙 실패 메시지용). 빈 목록이면 "".
function HudAudit.describe(violations: { Violation }): string
	local lines: { string } = {}
	for _, violation in violations do
		table.insert(lines, string.format("[%s] %s", violation.Code, violation.Detail))
	end
	return table.concat(lines, "\n")
end

return HudAudit
