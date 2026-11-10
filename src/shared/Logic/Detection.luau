--!strict
-- [순수] 감지 공유 규칙(5b단계). 계약: docs/stages/stage-5b.md §3.1, 결정 D-120·D-121. 서버 DetectionService 가 쓴다(클라이언트 표시 규칙은 Logic/DetectionUiState).
-- 사양: "어떤 괴수든 감지 범위 안에 인간이 들어오면 그 인간(차량에 타고 있으면 차량 전체)에 빨간 테두리가 생기고, 접속 중인 모든 괴수 화면에 보인다. 인간 화면에는 보이지 않는다.
--       어떤 괴수의 감지 범위에도 없게 되면 유지 시간(Config, 임시 3초) 뒤 사라진다. 반사판 개조 차량은 감지 거리 배율이 적용된다."
-- 이 모듈은 Roblox 도 Instance 도 모른다. 설정은 cfg = Config.Detection 을 인자로 받고, 위치는 { x, y, z }, 시각은 now(서버 시각, 초), 대상은 문자열 Key 로만 다룬다.
-- 상태 테이블은 호출자가 소유하고 이 모듈은 새 테이블을 돌려준다(입력 변경 없음). 외부 값(속성에서 읽은 원본)은 오류 대신 안전한 값으로 처리한다.
--
-- 용어
--   Source  = 감지하는 괴수 한 마리(살아 있는 몸). Position = 괴수 루트 위치, Range = Character Attribute DetectionRange 의 원본 값(숫자가 아니거나 유한한 양수가 아니면 그 괴수는 감지하지 않는다).
--   Subject = 감지될 수 있는 살아 있는 인간(또는 Studio 더미) 한 명. Key = 감지 대상의 식별 문자열 — 걸어 다니는 인간은 캐릭터 Key, 차량에 탄 인간은 차량 Key(같은 차량의 여러 탑승자는 같은 Key 를 가진
--           여러 Subject 로 들어온다 = "한 대상으로 합친다"). Scale = 대상(차량이면 차량 Model, 아니면 캐릭터)의 Attr.DetectionScale 원본 값(nil 이면 1).
--   "살아 있는 인간 Subject 가 하나도 없는 Key" = 대상이 사라진 것(죽음·퇴장·진영 전환·차량 파괴) → 유지 시간 없이 즉시 감지 집합에서 빠진다.

local Detection = {}

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

export type Vec3 = { x: number, y: number, z: number }
export type Source = { Position: Vec3, Range: any }
export type Subject = { Key: string, Position: Vec3, Scale: any }

-- 감지 상태. LastSeen = Key → 마지막으로 어떤 괴수의 범위 안에 있던 시각. Active = 지금 감지 중인 Key(사전순 정렬). Version = Active 집합이 바뀔 때마다 1 증가.
-- SentVersion/SentAt = 마지막으로 전송(markSent)한 Version 과 시각(보낸 적 없으면 SentVersion = 0, SentAt = nil).
export type State = {
	LastSeen: { [string]: number },
	Active: { string },
	Version: number,
	SentVersion: number,
	SentAt: number?,
}
export type StepResult = {
	Active: { string }, -- 사전순
	Added: { string }, -- 이번에 새로 감지 집합에 든 Key(사전순)
	Removed: { string }, -- 이번에 빠진 Key(사전순)
	Changed: boolean, -- Added 나 Removed 가 있다
}

-- 좌석의 조상 사슬 한 칸. Id = 호출자의 인스턴스 참조(불투명), Tagged = 그 Model 이 Tag.Vehicle 을 가졌는가.
export type Ancestor = { Id: any, Tagged: boolean }
-- 전송 후보 한 명. Id = 호출자의 Player 참조(불투명), Faction = 그 사람의 현재 진영(없으면 nil)
export type Recipient = { Id: any, Faction: string? }

-- 대상의 감지 거리 배율. raw 가 숫자이고 유한하면 [cfg.ScaleMin, cfg.ScaleMax] 로 자른 값, 아니면(nil·문자열·NaN·무한) 1.
-- 1 이 [ScaleMin, ScaleMax] 밖이어도(설정 오류가 아닌 한) 기본값은 1 이다(없음 = 배율 없음). cfg 에 ScaleMin/ScaleMax 가 유한한 숫자가 아니거나 ScaleMin > ScaleMax 면 error.
function Detection.scale(cfg: any, raw: any): number
	local minScale, maxScale = cfg.ScaleMin, cfg.ScaleMax
	if not isFinite(minScale) or not isFinite(maxScale) or minScale > maxScale then
		error("Detection.scale: cfg.ScaleMin/ScaleMax 는 유한한 숫자이고 ScaleMin <= ScaleMax 여야 한다", 2)
	end
	if not isFinite(raw) then
		return 1
	end
	return math.clamp(raw, minScale, maxScale)
end

-- source 의 범위 안에 subject 가 있는가 = (3차원 거리) <= Range × scale(cfg, subject.Scale) (경계 포함).
-- Range 가 유한한 양수가 아니거나 위치 값(x·y·z)이 유한하지 않으면 false(오류 아님).
function Detection.inRange(cfg: any, source: Source, subject: Subject): boolean
	local range = source.Range
	if not isFinite(range) or range <= 0 then
		return false
	end
	local a, b = source.Position, subject.Position
	if
		not (isFinite(a.x) and isFinite(a.y) and isFinite(a.z) and isFinite(b.x) and isFinite(b.y) and isFinite(b.z))
	then
		return false
	end
	local reach = range * Detection.scale(cfg, subject.Scale)
	local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
	-- 제곱끼리 비교한다(제곱근 반올림 오차 없이 경계 포함이 정확하다)
	return dx * dx + dy * dy + dz * dz <= reach * reach
end

function Detection.newState(): State
	return { LastSeen = {}, Active = {}, Version = 0, SentVersion = 0, SentAt = nil }
end

-- 한 번의 감지 갱신(서버 TickInterval 마다). 규칙(이 순서):
--   1) subjects 의 Key 집합이 "존재하는 대상"이다. LastSeen 에서 존재하지 않는 Key 는 즉시 지운다(유지 시간 없음).
--   2) 어떤 source 의 inRange 가 true 인 Subject 가 하나라도 있는 Key 는 LastSeen[Key] = now(같은 Key 의 여러 Subject = 한 대상, 하나만 걸려도 대상 전체).
--   3) now - LastSeen[Key] >= cfg.Linger 이면 지운다(마지막으로 범위 안에 있던 뒤 Linger 초가 지나는 순간 사라진다. now < LastSeen 이면 경과 0). 한 번도 범위 안에 든 적 없는 Key 는 LastSeen 에 없다.
--   4) Active = LastSeen 의 Key 사전순. 이전 Active 와 집합이 다르면 Changed = true·Version + 1·Added/Removed 계산.
-- sources 가 비어도(괴수가 한 마리도 없음) 갱신은 정상으로 진행한다(남은 대상은 유지 시간 뒤 빠진다). cfg.Linger 가 유한한 0 이상 숫자가 아니면 error.
function Detection.step(
	cfg: any,
	state: State,
	now: number,
	sources: { Source },
	subjects: { Subject }
): (State, StepResult)
	local linger = cfg.Linger
	if not isFinite(linger) or linger < 0 then
		error("Detection.step: cfg.Linger 는 유한한 0 이상 숫자여야 한다", 2)
	end

	-- 1) 존재하는 대상만 남긴다(없어진 대상은 유지 시간 없이 즉시 삭제)
	local exists: { [string]: boolean } = {}
	for _, subject in subjects do
		exists[subject.Key] = true
	end
	local lastSeen: { [string]: number } = {}
	for key, at in state.LastSeen do
		if exists[key] then
			lastSeen[key] = at
		end
	end

	-- 2) 어떤 괴수의 범위 안에 한 명이라도 있는 대상은 지금 보였다
	local seenNow: { [string]: boolean } = {}
	for _, subject in subjects do
		if not seenNow[subject.Key] then
			for _, source in sources do
				if Detection.inRange(cfg, source, subject) then
					seenNow[subject.Key] = true
					lastSeen[subject.Key] = now
					break
				end
			end
		end
	end

	-- 3) 지금 안 보이는 대상은 마지막으로 보인 뒤 Linger 가 지나는 순간 삭제(now < LastSeen 이면 경과 0)
	for key, at in lastSeen do
		if not seenNow[key] and math.max(0, now - at) >= linger then
			lastSeen[key] = nil
		end
	end

	-- 4) 사전순 Active 와 변경 계산
	local active: { string } = {}
	for key in lastSeen do
		table.insert(active, key)
	end
	table.sort(active)
	local before: { [string]: boolean } = {}
	for _, key in state.Active do
		before[key] = true
	end
	local after: { [string]: boolean } = {}
	local added: { string } = {}
	for _, key in active do
		after[key] = true
		if not before[key] then
			table.insert(added, key)
		end
	end
	local removed: { string } = {}
	for _, key in state.Active do
		if not after[key] then
			table.insert(removed, key)
		end
	end
	table.sort(removed)
	local changed = #added > 0 or #removed > 0

	local nextState: State = {
		LastSeen = lastSeen,
		Active = active,
		Version = if changed then state.Version + 1 else state.Version,
		SentVersion = state.SentVersion,
		SentAt = state.SentAt,
	}
	return nextState, { Active = table.clone(active), Added = added, Removed = removed, Changed = changed }
end

-- 지금 전송해야 하는가(전송 자체는 호출자가 한다).
--   · Active 집합이 마지막 전송 이후 바뀌었다(Version ~= SentVersion)이고 (보낸 적 없거나 now - SentAt >= cfg.SendInterval), 또는
--   · 바뀐 것이 없어도 Active 가 비어 있지 않고 now - SentAt >= cfg.ResendInterval(늦게 스트리밍된 대상 보완). 보낸 적이 없고 Active 가 비었으면 false.
function Detection.dueToSend(cfg: any, state: State, now: number): boolean
	local sentAt = state.SentAt
	if sentAt == nil and #state.Active == 0 then
		return false
	end
	if state.Version ~= state.SentVersion and (sentAt == nil or now - sentAt >= cfg.SendInterval) then
		return true
	end
	return #state.Active > 0 and sentAt ~= nil and now - sentAt >= cfg.ResendInterval
end

-- 전송했음을 기록한 새 상태(SentVersion = Version, SentAt = now)
function Detection.markSent(state: State, now: number): State
	return {
		LastSeen = table.clone(state.LastSeen),
		Active = table.clone(state.Active),
		Version = state.Version,
		SentVersion = state.Version,
		SentAt = now,
	}
end

-- 좌석에서 바깥쪽으로 올라가는 조상 사슬(가까운 것부터)에서 Tagged 인 첫 칸의 Id. 없거나 chain 이 nil 이면 nil.
-- 서버가 Humanoid.SeatPart 의 조상 Model 목록을 만들어 넘기면 "차량 전체가 대상"인지 판정한다(좌석이 없으면 chain = nil → 캐릭터가 대상).
function Detection.firstTagged(chain: { Ancestor }?): any?
	if chain == nil then
		return nil
	end
	for _, ancestor in chain do
		if ancestor.Tagged == true then
			return ancestor.Id
		end
	end
	return nil
end

-- 전송 수신자: entries 중 Faction == monsterFaction 인 칸의 Id 를 입력 순서대로. 인간 진영·진영 없음(nil)은 절대 넣지 않는다("인간 화면에는 보이지 않는다").
-- 서버는 entries 를 만들 때와 전송 직전에 각각 최신 진영으로 다시 만든다.
function Detection.recipients(entries: { Recipient }, monsterFaction: string): { any }
	local result: { any } = {}
	for _, entry in entries do
		if entry.Faction ~= nil and entry.Faction == monsterFaction then
			table.insert(result, entry.Id)
		end
	end
	return result
end

return Detection
