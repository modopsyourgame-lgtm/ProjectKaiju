--!strict
-- [순수] 감지 Highlight 의 클라이언트 표시 규칙(5b단계). 계약: docs/stages/stage-5b.md §3.2, 결정 D-122. 클라이언트 DetectionController 가 쓴다.
-- 사양: "Roblox의 동시 Highlight 표시 한도(약 31개)를 넘으면 각 괴수 기준 가까운 순으로 우선 표시한다." "벽 너머로도 보인다(Config 토글)." "인간 화면에는 보이지 않는다."
-- 이 모듈은 Instance 를 만들지 않는다: 무엇을 보일지(가까운 순 선택·만들고 지울 목록·스타일 값)만 정한다. 설정은 cfg = Config.Detection, 위치는 { x, y, z }, 인스턴스 참조는 불투명 값으로 다룬다.

local DetectionUiState = {}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

export type Vec3 = { x: number, y: number, z: number }
-- 서버가 보낸 대상 한 개(Detection.State 의 Targets 원소). Instance 는 그 클라이언트에 스트리밍되지 않은 대상이면 nil 로 도착한다.
export type Target = { Id: string, Instance: any, IsVehicle: boolean }
export type Payload = { Seq: number, Targets: { Target } }
-- 가까운 순 선택 후보: 클라이언트가 Instance 의 위치를 구해 붙인다.
export type Candidate = { Id: string, Instance: any, Position: Vec3 }
export type Style = {
	FillColor: { number }, -- { r, g, b } 0~255
	OutlineColor: { number },
	FillTransparency: number,
	OutlineTransparency: number,
	DepthMode: string, -- "AlwaysOnTop"(SeeThroughWalls == true) | "Occluded"  (Enum.HighlightDepthMode 의 이름)
}
-- 만들고·지우고·유지할 목록. Create = 새로 만들 후보(wanted 순서), Destroy = 지울 Id(사전순), Keep = 그대로 둘 Id(사전순).
export type Plan = { Create: { Candidate }, Destroy: { string }, Keep: { string } }

-- 이 클라이언트가 감지 Highlight 를 보여야 하는가 = faction == monsterFaction. nil(진영 미선택)·인간 진영은 false.
function DetectionUiState.enabled(faction: string?, monsterFaction: string): boolean
	return faction ~= nil and faction == monsterFaction
end

-- 낡은 메시지를 버린다. seq 가 유한한 정수이고 lastSeq 가 nil 이거나 seq > lastSeq 일 때만 true. (서버 Seq 는 단조 증가)
function DetectionUiState.accept(lastSeq: number?, seq: any): boolean
	if not isFinite(seq) or seq ~= math.floor(seq) then
		return false
	end
	return lastSeq == nil or seq > lastSeq
end

-- 수신 페이로드 정규화(외부 값 방어). payload 가 표가 아니거나 Seq 가 유한한 숫자가 아니거나 Targets 가 표가 아니면 nil.
-- 그렇지 않으면 { Seq, Targets }: Targets 의 원소 중 표가 아니거나 Id 가 비어 있지 않은 문자열이 아니거나 Instance 가 nil("그 클라이언트에 스트리밍되지 않은 대상")인 것은 건너뛴다.
-- IsVehicle 은 true 일 때만 true. 같은 Id 가 두 번 오면 먼저 온 것만 둔다. 입력은 바꾸지 않는다.
function DetectionUiState.normalize(payload: any): Payload?
	if type(payload) ~= "table" or not isFinite(payload.Seq) or type(payload.Targets) ~= "table" then
		return nil
	end
	local targets: { Target } = {}
	local seen: { [string]: boolean } = {}
	for index = 1, #payload.Targets do
		local entry = payload.Targets[index]
		if type(entry) == "table" then
			local id = entry.Id
			if type(id) == "string" and id ~= "" and entry.Instance ~= nil and not seen[id] then
				seen[id] = true
				table.insert(targets, { Id = id, Instance = entry.Instance, IsVehicle = entry.IsVehicle == true })
			end
		end
	end
	return { Seq = payload.Seq, Targets = targets }
end

-- 기준점 origin(내 괴수 루트, 없으면 카메라 위치)에서 가까운 순으로 최대 max 개. 거리 제곱 오름차순, 같으면 Id 사전순(결정적). 위치가 유한하지 않은 후보는 뺀다.
-- max 는 0 이상의 정수여야 한다(아니면 error). max == 0 이면 빈 목록. 입력은 바꾸지 않는다.
function DetectionUiState.rank(origin: Vec3, candidates: { Candidate }, max: number): { Candidate }
	if not isFinite(max) or max < 0 or max ~= math.floor(max) then
		error("DetectionUiState.rank: max 는 0 이상의 정수여야 한다", 2)
	end
	local entries: { { Candidate: Candidate, Distance: number } } = {}
	for _, candidate in candidates do
		local position = candidate.Position
		local dx, dy, dz = position.x - origin.x, position.y - origin.y, position.z - origin.z
		local distance = dx * dx + dy * dy + dz * dz
		if isFinite(distance) then
			table.insert(entries, { Candidate = candidate, Distance = distance })
		end
	end
	table.sort(entries, function(a, b)
		if a.Distance ~= b.Distance then
			return a.Distance < b.Distance
		end
		return a.Candidate.Id < b.Candidate.Id
	end)
	local result: { Candidate } = {}
	for index = 1, math.min(#entries, max) do
		table.insert(result, entries[index].Candidate)
	end
	return result
end

-- 표시 집합 갱신 계획. shown = 지금 Highlight 가 있는 Id → 그 Highlight 의 Adornee 참조, wanted = 보여야 할 후보(rank 결과).
--   · Id 가 shown 에만 있다 → Destroy.   · Id 가 wanted 에만 있다 → Create.
--   · 둘 다 있고 Instance 가 같다 → Keep.   · 둘 다 있는데 Instance 가 다르다(리스폰으로 새 Model) → Destroy 와 Create 둘 다(교체).
function DetectionUiState.plan(shown: { [string]: any }, wanted: { Candidate }): Plan
	local wantedById: { [string]: Candidate } = {}
	local create: { Candidate } = {}
	local keep: { string } = {}
	for _, candidate in wanted do
		if wantedById[candidate.Id] == nil then
			wantedById[candidate.Id] = candidate
			local current = shown[candidate.Id]
			if current ~= nil and current == candidate.Instance then
				table.insert(keep, candidate.Id)
			else
				table.insert(create, candidate)
			end
		end
	end
	local destroy: { string } = {}
	for id, adornee in shown do
		local want = wantedById[id]
		if want == nil or want.Instance ~= adornee then
			table.insert(destroy, id)
		end
	end
	table.sort(destroy)
	table.sort(keep)
	return { Create = create, Destroy = destroy, Keep = keep }
end

-- Highlight 스타일 값. cfg = Config.Detection. FillColor/OutlineColor/FillTransparency/OutlineTransparency 는 cfg.Highlight 의 값 복사본,
-- DepthMode = cfg.SeeThroughWalls ? "AlwaysOnTop" : "Occluded".
function DetectionUiState.style(cfg: any): Style
	local highlight = cfg.Highlight
	if type(highlight) ~= "table" then
		error("DetectionUiState.style: cfg.Highlight 표가 없다", 2)
	end
	return {
		FillColor = table.clone(highlight.FillColor),
		OutlineColor = table.clone(highlight.OutlineColor),
		FillTransparency = highlight.FillTransparency,
		OutlineTransparency = highlight.OutlineTransparency,
		DepthMode = if cfg.SeeThroughWalls == true then "AlwaysOnTop" else "Occluded",
	}
end

-- 실제로 만들 수 있는 Highlight 최대 개수 = min(cfg.MaxHighlights, cfg.HardLimit)를 0 이상 정수로. 값이 유한한 숫자가 아니면 error.
function DetectionUiState.limit(cfg: any): number
	if not isFinite(cfg.MaxHighlights) or not isFinite(cfg.HardLimit) then
		error("DetectionUiState.limit: cfg.MaxHighlights/HardLimit 는 유한한 숫자여야 한다", 2)
	end
	return math.max(0, math.floor(math.min(cfg.MaxHighlights, cfg.HardLimit)))
end

return DetectionUiState
