--!strict
-- [순수] 맵 생성 진행률(3b단계 build-logic). 계약: docs/stages/stage-3b.md §3.4.
--
-- 단계 4개(Plan → Terrain → Instances → Finish)의 가중치(Config.MapBuild.Progress.Weights, 합계 1)와 단계 안의 완료 비율로 전체 진행률(0~1)을 만든다.
-- 전체 값은 단조 증가한다(입력이 줄어들어도 이미 낸 값보다 작아지지 않는다). 게시(Workspace Attr.MapProgress)는 shouldPublish 가 정한다:
-- 값이 바뀌었고 마지막 게시로부터 interval 초 이상 지났을 때만(완료 1 은 간격과 무관하게 한 번 반드시). 시각은 호출자가 넘긴다(os.clock 등).

local MapProgress = {}

MapProgress.Phases = { "Plan", "Terrain", "Instances", "Finish" } -- 고정 순서(가중치 표의 키와 같다)

export type Tracker = {
	Weights: { [string]: number },
	Fractions: { [string]: number }, -- 단계별 0~1
	Value: number, -- 단조 증가 전체값
	LastPublished: number?, -- 마지막 게시한 값
	LastPublishedAt: number?,
}

local WEIGHT_SUM_TOLERANCE = 1e-6 -- 가중치 합계 허용 오차(부동소수점)
local NOT_DONE_CAP = 1 - 1e-9 -- 끝나지 않은 단계가 있으면 부동소수점 합이 1 이 되어도 1 미만으로 둔다(완료 표시 방지)
local DONE = 1
local NONE = 0

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function knownPhase(tracker: Tracker, phase: string)
	if tracker.Weights[phase] == nil then
		error("MapProgress: 알 수 없는 단계: " .. tostring(phase), 3)
	end
end

-- weights 는 Phases 의 모든 키를 가져야 하고 각 값 >= 0, 합계가 1(±1e-6)이어야 한다. 아니면 error(메시지에 Config.MapBuild.Progress.Weights).
function MapProgress.new(weights: { [string]: number }): Tracker
	local copy: { [string]: number } = {}
	local fractions: { [string]: number } = {}
	local sum = 0
	for _, phase in MapProgress.Phases do
		local weight = weights[phase]
		if not isFinite(weight) or weight < 0 then
			error(
				string.format(
					"MapProgress: Config.MapBuild.Progress.Weights.%s 는 0 이상의 유한한 수여야 한다(값 %s)",
					phase,
					tostring(weight)
				),
				2
			)
		end
		copy[phase] = weight
		fractions[phase] = NONE
		sum += weight
	end
	if math.abs(sum - DONE) > WEIGHT_SUM_TOLERANCE then
		error(
			string.format(
				"MapProgress: Config.MapBuild.Progress.Weights 의 합계가 1 이어야 한다(현재 %s)",
				tostring(sum)
			),
			2
		)
	end
	return { Weights = copy, Fractions = fractions, Value = NONE, LastPublished = nil, LastPublishedAt = nil }
end

-- 단계 안 진행: done/total 비율(total <= 0 이면 1 로 본다). 0~1 로 자르고 같은 단계에서 줄어들지 않는다. 모르는 단계는 error.
function MapProgress.set(tracker: Tracker, phase: string, done: number, total: number)
	knownPhase(tracker, phase)
	local fraction: number
	if not (total > NONE) then
		fraction = DONE
	elseif done ~= done then
		fraction = NONE
	else
		fraction = math.clamp(done / total, NONE, DONE)
	end
	if fraction > tracker.Fractions[phase] then
		tracker.Fractions[phase] = fraction
	end
end

-- 단계 완료(비율 1). 건너뛴 단계(Debug.MapSkip*)도 이것으로 채운다.
function MapProgress.finish(tracker: Tracker, phase: string)
	knownPhase(tracker, phase)
	tracker.Fractions[phase] = DONE
end

-- 전체 진행률 0~1(단조). 4개 단계가 모두 끝나면 정확히 1.
function MapProgress.value(tracker: Tracker): number
	local sum = 0
	local allDone = true
	for _, phase in MapProgress.Phases do
		local fraction = tracker.Fractions[phase]
		sum += tracker.Weights[phase] * fraction
		if fraction < DONE then
			allDone = false
		end
	end
	local current = if allDone then DONE else math.min(sum, NOT_DONE_CAP)
	if current > tracker.Value then
		tracker.Value = current
	end
	return tracker.Value
end

-- 지금 Attr.MapProgress 를 갱신해야 하는가. 첫 호출(아직 게시한 적 없음)은 true. 게시했다면 호출자가 markPublished 를 부른다.
function MapProgress.shouldPublish(tracker: Tracker, now: number, interval: number): boolean
	local current = MapProgress.value(tracker)
	local lastValue, lastAt = tracker.LastPublished, tracker.LastPublishedAt
	if lastValue == nil or lastAt == nil then
		return true
	end
	if current >= DONE and lastValue < DONE then
		return true -- 완료는 간격과 무관하게 한 번 반드시
	end
	if current == lastValue then
		return false
	end
	return now - lastAt >= interval
end

function MapProgress.markPublished(tracker: Tracker, now: number)
	tracker.LastPublished = MapProgress.value(tracker)
	tracker.LastPublishedAt = now
end

return MapProgress
