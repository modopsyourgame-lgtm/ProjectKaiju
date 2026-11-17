--!strict
-- [순수] 잔해 연출 계획(9a destruct-logic): 서버의 연출 이벤트 묶음(개수 상한·근처 수신자)과 클라이언트의 잔해 낙하 계산·개수 예산·형식 검증. 계약: docs/stages/stage-9a.md §3.6·§6, 결정 D-222.
-- 사양: "잔해는 일정 시간 뒤 제거한다." 서버는 물리 잔해를 만들지 않는다(제거한 조각은 즉시 삭제). 이 모듈은 Roblox 를 모른다(require 금지, 결정적 — 난수는 rand 함수를 주입, 시간은 now/age 인자). 좌표 { x, y, z } 월드 studs.
-- cfg = Config.Destruction.Debris(서버 항목) 또는 그 Client 표(클라이언트 항목, 각 함수에 명시). 설정 오류(비유한·음수)는 error, 외부 값(이벤트 페이로드)이 이상하면 오류 대신 nil/빈 결과. 클라이언트 연출은 서버 상태를 확정하지 않는다.
--
-- ■ 서버 ----------------------------------------------------------------
-- Item = { SiteId: string, Yaw: number(건물 Yaw 도), Color: { r, g, b }(0~255), Dir: Vec3(수평 충격 방향, 길이 0 도 허용), Pieces: { { Pos: Vec3, Size: Vec3 } }(월드 중심·크기) }
-- ■ newQueue() → Queue = { Pending: { Item }, PendingPieces: number, LastFlushAt: number? }.
-- ■ push(queue, cfg, item) → accepted: number: 대기열 조각 합계가 cfg.MaxPendingPieces 를 넘지 않는 만큼만 받는다(앞 조각부터, 남는 자리가 0 이면 0 — 연출만 버린다). 같은 SiteId 가 이미 대기 중이면 그 항목에 조각을 이어 붙인다(Dir 은 처음 길이가 0 이 아닌 값 유지). item 은 바꾸지 않는다(복사).
-- ■ flush(queue, cfg, now) → { Event }: LastFlushAt 이 있고 now - LastFlushAt < cfg.FlushInterval 이면 빈 목록. 대기 항목을 조각 수 내림차순(같으면 SiteId)으로 최대 cfg.MaxEventsPerFlush 개 꺼내 이벤트로 만든다(나머지는 대기 유지, 보냈으면 LastFlushAt = now).
--     Event = { SiteId, Yaw, Color, Dir, Total: number(원래 조각 수), Pieces: { { Pos, Size } }(cfg.MaxPiecesPerEvent 개 이하 — 넘으면 고르게 솎는다: 번호 floor((k - 1) × n / m) + 1, k = 1..m), Center: Vec3(원래 모든 조각 위치의 평균) }. now 가 비유한이면 빈 목록.
-- ■ recipients(cfg, event, players: { { Key: any, Position: Vec3 } }) → { any }: Center 에서 거리 <= cfg.RecipientRadius(경계 포함)인 플레이어 Key, 가까운 순(같으면 입력 순), 최대 cfg.MaxRecipientsPerEvent 명. 비정상 위치는 건너뛴다.
-- ■ payload(event, groundY, seq) → table(groundY = 그 건물이 선 자리의 지면 월드 Y — 서버가 사이트별로 정한다. 높이 지형에서는 지역마다 다르다. 클라이언트 잔해가 이 높이에 착지한다): 전송 형식(Names.Remote.DestructionDebris 주석과 같다): { Seq = seq, Yaw, GroundY = groundY, Color = { r, g, b }, Dir = { x, y, z }, Total, Pieces = { x, y, z, sx, sy, sz, … }(조각당 6개, 평평한 배열) }. 순수 숫자·표만(Vector3 없음).
--
-- ■ 클라이언트 ------------------------------------------------------------
-- ■ parsePayload(cfg(= Config.Destruction.Debris), payload: any) → Parsed?: 형식 검증. nil 이면 이벤트 전체 무시. 규칙: 표 / Seq 유한한 정수 >= 0 / Yaw·GroundY 유한 / Color 세 값이 0~255 / Dir 세 값 유한 / Total 유한한 정수 >= 조각 수 /
--     Pieces 길이가 6의 배수이고 조각 수 1..cfg.MaxPiecesPerEvent / 모든 값 유한 / 크기 세 값이 0 초과 cfg.Client.MaxPieceSize 이하. Parsed = { Seq, Yaw, GroundY, Color, Dir: Vec3, Total, Pieces: { { Pos: Vec3, Size: Vec3 } } }.
-- ■ budget(cfg, scale, live, requested) → number: 이번 이벤트에서 실제로 띄울 잔해 수. want = min(requested, ceil(requested × scale)), room = max(0, floor(cfg.Client.MaxLiveParts × scale) - live), 결과 = min(want, room)(음수 없음). scale = Config.Platform 의 DebrisScale(PC 1·모바일 0.5). 비정상 입력이면 0.
-- ■ launch(cfg, dir, rand) → Launch = { V: Vec3, SpinAxis: Vec3(단위), SpinRate: number(도/초, 부호 있음) }: rand() 는 [0,1) 를 돌려주는 주입 함수, **정확히 5번 이 순서로** 부른다: ① 속도 배율 = cfg.Client.SpeedScaleMin + r1 × (SpeedScaleMax - SpeedScaleMin)(Max < Min 이면 error) ②흩어짐 각 = r2 × 2π ③ 흩어짐 크기 = r3 × cfg.Client.SpreadSpeed ④ 회전 크기 배율 r4 ⑤ 회전 방향 r5(< 0.5 면 음수).
--     수평 방향 h = dir 의 수평 단위(길이 0 이면 (0, 0)). V = (h.x × ImpulseSpeed × 배율 + cos(각) × 크기, UpSpeed, h.z × ImpulseSpeed × 배율 + sin(각) × 크기). SpinAxis = V 의 수평 성분에 수직인 수평 단위(수평 성분이 0 이면 (1, 0, 0)), SpinRate = SpinDegPerSecond × r4 × (r5 < 0.5 ? -1 : 1).
-- ■ state(cfg, launch, pos0, size, groundY, age) → { Pos: Vec3, AngleDegrees: number, Landed: boolean }: 해석적 낙하(물리 엔진 없음). 착지 높이 floorY = groundY + size.y / 2. y(t) = pos0.y + V.y t - Gravity t² / 2(Gravity = cfg.Client.Gravity), x·z 는 등속.
--     pos0.y <= floorY 이면 처음부터 착지. 아니면 y(t) = floorY 가 되는 가장 이른 t(>= 0) 를 tLand 로 둔다. age >= tLand 이면 착지: Pos = (tLand 의 x, floorY, tLand 의 z), AngleDegrees = SpinRate × tLand 에서 멈춤, Landed = true(이후 위치·각도 불변). age < 0 은 0 으로.
--     AngleDegrees = SpinRate × min(age, tLand)(회전 축 SpinAxis 는 연결부가 CFrame.fromAxisAngle 에 쓴다). 비정상 입력이면 pos0 그대로·Landed = true.
-- ■ transparency(cfg, age) → number?: 잔해 표시 투명도. age < 0 은 0, age >= cfg.Seconds 면 nil(제거), cfg.Seconds - cfg.Client.FadeSeconds 이전은 0, 그 뒤는 0 에서 1 로 선형(age = Seconds 에 1).

local DebrisPlan = {}

export type Vec3 = { x: number, y: number, z: number }
export type PiecePose = { Pos: Vec3, Size: Vec3 }
export type Item = { SiteId: string, Yaw: number, Color: { number }, Dir: Vec3, Pieces: { PiecePose } }
export type Queue = { Pending: { Item }, PendingPieces: number, LastFlushAt: number? }
export type Event = {
	SiteId: string,
	Yaw: number,
	Color: { number },
	Dir: Vec3,
	Total: number,
	Pieces: { PiecePose },
	Center: Vec3,
}
export type Player = { Key: any, Position: Vec3 }
export type Parsed = {
	Seq: number,
	Yaw: number,
	GroundY: number,
	Color: { number },
	Dir: Vec3,
	Total: number,
	Pieces: { PiecePose },
}
export type Launch = { V: Vec3, SpinAxis: Vec3, SpinRate: number }
export type State = { Pos: Vec3, AngleDegrees: number, Landed: boolean }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isInteger(value: any): boolean
	return isFinite(value) and value == math.floor(value)
end

local function isVec3(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

local function cfgNumber(cfg: any, key: string): number
	local value = if type(cfg) == "table" then cfg[key] else nil
	if not isFinite(value) or value < 0 then
		error("DebrisPlan: cfg." .. key .. " 는 0 이상의 유한한 수여야 한다")
	end
	return value
end

local function clientNumber(cfg: any, key: string): number
	local client = if type(cfg) == "table" then cfg.Client else nil
	local value = if type(client) == "table" then client[key] else nil
	if not isFinite(value) or value < 0 then
		error("DebrisPlan: cfg.Client." .. key .. " 는 0 이상의 유한한 수여야 한다")
	end
	return value
end

----------------------------------------------------------------------
-- 서버
----------------------------------------------------------------------

function DebrisPlan.newQueue(): Queue
	return { Pending = {}, PendingPieces = 0, LastFlushAt = nil }
end

local function copyPose(piece: PiecePose): PiecePose
	return {
		Pos = { x = piece.Pos.x, y = piece.Pos.y, z = piece.Pos.z },
		Size = { x = piece.Size.x, y = piece.Size.y, z = piece.Size.z },
	}
end

local function horizontalLength(dir: Vec3): number
	return math.sqrt(dir.x * dir.x + dir.z * dir.z)
end

function DebrisPlan.push(queue: Queue, cfg: any, item: Item): number
	local capacity = cfgNumber(cfg, "MaxPendingPieces")
	if
		type(item) ~= "table"
		or type(item.SiteId) ~= "string"
		or type(item.Pieces) ~= "table"
		or type(item.Color) ~= "table"
		or not isVec3(item.Dir)
	then
		return 0
	end
	local room = capacity - queue.PendingPieces
	local accepted = math.min(#item.Pieces, room)
	if accepted < 1 then
		return 0
	end
	local pieces: { PiecePose } = {}
	for k = 1, accepted do
		table.insert(pieces, copyPose(item.Pieces[k]))
	end
	local target: Item? = nil
	for _, pending in queue.Pending do
		if pending.SiteId == item.SiteId then
			target = pending
			break
		end
	end
	if target == nil then
		local color = item.Color
		table.insert(queue.Pending, {
			SiteId = item.SiteId,
			Yaw = item.Yaw,
			Color = { color[1], color[2], color[3] },
			Dir = { x = item.Dir.x, y = item.Dir.y, z = item.Dir.z },
			Pieces = pieces,
		})
	else
		for _, piece in pieces do
			table.insert(target.Pieces, piece)
		end
		if horizontalLength(target.Dir) == 0 and horizontalLength(item.Dir) > 0 then
			target.Dir = { x = item.Dir.x, y = item.Dir.y, z = item.Dir.z }
		end
	end
	queue.PendingPieces += accepted
	return accepted
end

function DebrisPlan.flush(queue: Queue, cfg: any, now: number): { Event }
	local interval = cfgNumber(cfg, "FlushInterval")
	local maxEvents = cfgNumber(cfg, "MaxEventsPerFlush")
	local maxPieces = cfgNumber(cfg, "MaxPiecesPerEvent")
	local events: { Event } = {}
	if not isFinite(now) then
		return events
	end
	if queue.LastFlushAt ~= nil and now - queue.LastFlushAt < interval then
		return events
	end
	if #queue.Pending == 0 or maxEvents < 1 or maxPieces < 1 then
		return events
	end
	local order: { Item } = {}
	for _, item in queue.Pending do
		table.insert(order, item)
	end
	table.sort(order, function(a, b)
		if #a.Pieces ~= #b.Pieces then
			return #a.Pieces > #b.Pieces
		end
		return a.SiteId < b.SiteId
	end)
	local sent: { [Item]: boolean } = {}
	for k = 1, math.min(#order, math.floor(maxEvents)) do
		local item = order[k]
		sent[item] = true
		local total = #item.Pieces
		local take = math.min(total, math.floor(maxPieces))
		local picked: { PiecePose } = {}
		for j = 1, take do
			table.insert(picked, item.Pieces[math.floor((j - 1) * total / take) + 1])
		end
		local sumX, sumY, sumZ = 0, 0, 0
		for _, piece in item.Pieces do
			sumX += piece.Pos.x
			sumY += piece.Pos.y
			sumZ += piece.Pos.z
		end
		table.insert(events, {
			SiteId = item.SiteId,
			Yaw = item.Yaw,
			Color = { item.Color[1], item.Color[2], item.Color[3] },
			Dir = { x = item.Dir.x, y = item.Dir.y, z = item.Dir.z },
			Total = total,
			Pieces = picked,
			Center = { x = sumX / total, y = sumY / total, z = sumZ / total },
		})
		queue.PendingPieces -= total
	end
	local rest: { Item } = {}
	for _, item in queue.Pending do
		if not sent[item] then
			table.insert(rest, item)
		end
	end
	queue.Pending = rest
	queue.LastFlushAt = now
	return events
end

function DebrisPlan.recipients(cfg: any, event: Event, players: { Player }): { any }
	local radius = cfgNumber(cfg, "RecipientRadius")
	local maxRecipients = cfgNumber(cfg, "MaxRecipientsPerEvent")
	local candidates: { { Key: any, Distance: number, Order: number } } = {}
	local center = event.Center
	for order, player in players do
		if type(player) == "table" and isVec3(player.Position) then
			local dx, dy, dz = player.Position.x - center.x, player.Position.y - center.y, player.Position.z - center.z
			local distSq = dx * dx + dy * dy + dz * dz
			if distSq <= radius * radius then
				table.insert(candidates, { Key = player.Key, Distance = distSq, Order = order })
			end
		end
	end
	table.sort(candidates, function(a, b)
		if a.Distance ~= b.Distance then
			return a.Distance < b.Distance
		end
		return a.Order < b.Order
	end)
	local keys: { any } = {}
	for k = 1, math.min(#candidates, math.floor(maxRecipients)) do
		table.insert(keys, candidates[k].Key)
	end
	return keys
end

function DebrisPlan.payload(event: Event, groundY: number, seq: number): { [string]: any }
	local flat: { number } = {}
	for _, piece in event.Pieces do
		table.insert(flat, piece.Pos.x)
		table.insert(flat, piece.Pos.y)
		table.insert(flat, piece.Pos.z)
		table.insert(flat, piece.Size.x)
		table.insert(flat, piece.Size.y)
		table.insert(flat, piece.Size.z)
	end
	return {
		Seq = seq,
		Yaw = event.Yaw,
		GroundY = groundY,
		Color = { event.Color[1], event.Color[2], event.Color[3] },
		Dir = { x = event.Dir.x, y = event.Dir.y, z = event.Dir.z },
		Total = event.Total,
		Pieces = flat,
	}
end

----------------------------------------------------------------------
-- 클라이언트
----------------------------------------------------------------------

local PIECE_VALUES = 6 -- 조각 하나의 평평한 값 개수(x, y, z, sx, sy, sz — 형식 상수)

function DebrisPlan.parsePayload(cfg: any, payload: any): Parsed?
	local maxPieces = cfgNumber(cfg, "MaxPiecesPerEvent")
	local maxSize = clientNumber(cfg, "MaxPieceSize")
	if type(payload) ~= "table" then
		return nil
	end
	if not (isInteger(payload.Seq) and payload.Seq >= 0) then
		return nil
	end
	if not (isFinite(payload.Yaw) and isFinite(payload.GroundY)) then
		return nil
	end
	local color = payload.Color
	if type(color) ~= "table" then
		return nil
	end
	for k = 1, 3 do
		if not (isFinite(color[k]) and color[k] >= 0 and color[k] <= 255) then
			return nil
		end
	end
	if not isVec3(payload.Dir) then
		return nil
	end
	local flat = payload.Pieces
	if type(flat) ~= "table" then
		return nil
	end
	local length = #flat
	if length < PIECE_VALUES or length % PIECE_VALUES ~= 0 or length > maxPieces * PIECE_VALUES then
		return nil
	end
	local keys = 0
	for _ in flat do
		keys += 1
	end
	if keys ~= length then
		return nil -- 배열이 아닌 키가 섞였다
	end
	local pieceCount = length // PIECE_VALUES
	if not (isInteger(payload.Total) and payload.Total >= pieceCount) then
		return nil
	end
	local pieces: { PiecePose } = {}
	for k = 0, pieceCount - 1 do
		local base = k * PIECE_VALUES
		for j = 1, PIECE_VALUES do
			if not isFinite(flat[base + j]) then
				return nil
			end
		end
		local sx, sy, sz = flat[base + 4], flat[base + 5], flat[base + 6]
		if not (sx > 0 and sy > 0 and sz > 0 and sx <= maxSize and sy <= maxSize and sz <= maxSize) then
			return nil
		end
		table.insert(pieces, {
			Pos = { x = flat[base + 1], y = flat[base + 2], z = flat[base + 3] },
			Size = { x = sx, y = sy, z = sz },
		})
	end
	return {
		Seq = payload.Seq,
		Yaw = payload.Yaw,
		GroundY = payload.GroundY,
		Color = { color[1], color[2], color[3] },
		Dir = { x = payload.Dir.x, y = payload.Dir.y, z = payload.Dir.z },
		Total = payload.Total,
		Pieces = pieces,
	}
end

function DebrisPlan.budget(cfg: any, scale: number, live: number, requested: number): number
	local maxLive = clientNumber(cfg, "MaxLiveParts")
	if not (isFinite(scale) and isFinite(live) and isFinite(requested)) or scale <= 0 or requested <= 0 then
		return 0
	end
	local want = math.min(requested, math.ceil(requested * scale))
	local room = math.max(0, math.floor(maxLive * scale) - live)
	return math.floor(math.max(0, math.min(want, room)))
end

function DebrisPlan.launch(cfg: any, dir: Vec3, rand: () -> number): Launch
	local impulse = clientNumber(cfg, "ImpulseSpeed")
	local up = clientNumber(cfg, "UpSpeed")
	local spreadSpeed = clientNumber(cfg, "SpreadSpeed")
	local spinSpeed = clientNumber(cfg, "SpinDegPerSecond")
	local scaleMin = clientNumber(cfg, "SpeedScaleMin")
	local scaleMax = clientNumber(cfg, "SpeedScaleMax")
	if scaleMax < scaleMin then
		error("DebrisPlan: cfg.Client.SpeedScaleMax 는 SpeedScaleMin 이상이어야 한다")
	end
	local speedScale = scaleMin + rand() * (scaleMax - scaleMin) -- ① 속도 배율 SpeedScaleMin~SpeedScaleMax
	local spreadAngle = rand() * 2 * math.pi -- ② 흩어짐 각
	local spread = rand() * spreadSpeed -- ③ 흩어짐 크기
	local spinScale = rand() -- ④ 회전 크기 배율
	local spinSign = if rand() < 0.5 then -1 else 1 -- ⑤ 회전 방향(구조 상수: 반반 동전 던지기라 튜닝 값이 아니다)
	local length = math.sqrt(dir.x * dir.x + dir.z * dir.z)
	local hx = if length > 0 then dir.x / length else 0
	local hz = if length > 0 then dir.z / length else 0
	local vx = hx * impulse * speedScale + math.cos(spreadAngle) * spread
	local vz = hz * impulse * speedScale + math.sin(spreadAngle) * spread
	local horizontal = math.sqrt(vx * vx + vz * vz)
	local axis = if horizontal > 0
		then { x = -vz / horizontal, y = 0, z = vx / horizontal }
		else { x = 1, y = 0, z = 0 }
	return { V = { x = vx, y = up, z = vz }, SpinAxis = axis, SpinRate = spinSpeed * spinScale * spinSign }
end

function DebrisPlan.state(cfg: any, launch: Launch, pos0: Vec3, size: Vec3, groundY: number, age: number): State
	local gravity = clientNumber(cfg, "Gravity")
	local fallback: State = { Pos = { x = pos0.x, y = pos0.y, z = pos0.z }, AngleDegrees = 0, Landed = true }
	if
		gravity <= 0
		or not (isVec3(pos0) and isVec3(size) and isFinite(groundY) and isFinite(age))
		or type(launch) ~= "table"
		or not isVec3(launch.V)
		or not isFinite(launch.SpinRate)
	then
		return fallback
	end
	local t = math.max(age, 0)
	local floorY = groundY + size.y / 2
	local tLand = 0
	if pos0.y > floorY then
		tLand = (launch.V.y + math.sqrt(launch.V.y * launch.V.y + 2 * gravity * (pos0.y - floorY))) / gravity
	end
	local landed = t >= tLand
	local flight = math.min(t, tLand)
	local y = if landed then floorY else pos0.y + launch.V.y * flight - gravity * flight * flight / 2
	return {
		Pos = { x = pos0.x + launch.V.x * flight, y = y, z = pos0.z + launch.V.z * flight },
		AngleDegrees = launch.SpinRate * flight,
		Landed = landed,
	}
end

function DebrisPlan.transparency(cfg: any, age: number): number?
	local seconds = cfgNumber(cfg, "Seconds")
	local fade = clientNumber(cfg, "FadeSeconds")
	if not isFinite(age) then
		return nil
	end
	local t = math.max(age, 0)
	if t >= seconds then
		return nil
	end
	local fadeStart = seconds - fade
	if t <= fadeStart then
		return 0
	end
	return math.clamp((t - fadeStart) / fade, 0, 1)
end

return DebrisPlan
