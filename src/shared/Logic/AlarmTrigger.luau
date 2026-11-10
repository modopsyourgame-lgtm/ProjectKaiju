--!strict
-- [순수] 경보 장치 발동 판정(10b단계 bm-logic): 직전·현재 위치를 이은 선분(swept)이 감압판 발판을 지나거나 트립와이어 선을 가로질렀는가, 장치 재발동 쿨다운, 후보 격자 질의 점검, 수신자·알림 간격. 계약: docs/stages/stage-10b.md §3.3, 결정 D-271·D-272.
-- 사양: "경보 장치 2종(밟으면 울리는 감압판, 지나가면 울리는 레이저 트립와이어). 경보가 울리면 설치자와 같은 클랜원에게 알림과 소리를 보낸다." 서버는 낮은 빈도(Config.Build.Alarm.CheckInterval)로 점검하므로 두 틱 사이를 달려 지나가도 놓치지 않게 **선분 판정**을 쓴다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). 좌표는 { x, y, z } 순수 테이블·월드 studs, 수평 = (x, z). 격자 질의(SpatialGrid)는 연결부가 만들어 Query 함수로 주입한다(순수 모듈끼리 require 하지 않는다).
-- cfg = Config.Build(Alarm.*). 설정 오류(비유한)는 error, 외부 값(후보·장치)이 이상하면 그 항목을 건너뛴다(오류 없음).
-- Yaw·로컬 축 규약은 BuildPlacement 와 같다(Yaw 0 = 북(-Z), 로컬 X 의 월드 방향 = (cos θ, -sin θ)).
--
-- ■ Device = { Id: string, Mode: "Plate"|"Wire"(Data/BuildKinds.Info[종류].Alarm), X, Z, Yaw, W, D, MinY, MaxY (BuildPlacement.Box 와 같은 뜻 — 발판 영역 = 중심 (X, Z), 로컬 W × D), Wire: { x1, z1, x2, z2 }? (Mode "Wire" 일 때 레이저 선 양 끝 = BuildPlacement.wireEnds) }.
-- ■ Candidate = { Key: string, From: Vec3, To: Vec3, Radius: number, ReachAbove: number, ReachBelow: number }. From = 직전 점검 때 위치, To = 지금 위치(둘 다 캐릭터 루트). Radius·Reach* = Config.Build.Alarm.Candidates[Human|Monster].
--     높이 판정: 접촉 지점의 y(선분을 접촉 매개변수로 보간)가 [Device.MinY - ReachBelow, Device.MaxY + ReachAbove] 안이어야 한다(경계 포함).
-- ■ plateHit(device, cand) → boolean: Mode "Plate". 선분 From→To 의 수평 투영이 발판 직사각형(로컬 W × D 를 cand.Radius 만큼 사방으로 부풀린 것)과 만나면(경계 포함) 접촉이다. 접촉 매개변수 t 는 선분이 부풀린 직사각형에 처음 들어가는 지점(From 이 이미 안이면 t = 0).
--     From == To(정지)여도 그 점이 안이면 접촉이다(발판 위에 서 있다). 접촉 지점 높이가 위 범위 안이면 true. Mode 가 "Plate" 가 아니거나 비유한이 있으면 false.
-- ■ wireHit(device, cand) → boolean: Mode "Wire". 레이저 선분(Wire 의 두 끝)을 **가로질렀을 때만** true: From·To 가 선의 서로 반대편이거나(부호 있는 거리 s0·s1 에서 s0 < 0 <= s1 또는 s0 > 0 >= s1) To 가 정확히 선 위(s1 == 0 이고 s0 ~= 0)이고,
--     가로지른 지점(From→To 와 선의 직선의 교점)이 선분 위(양 끝에서 cand.Radius 만큼 연장한 범위 포함)이며 그 지점 높이가 위 범위 안이다. 선 위에 정지해 있거나(s0 == s1 == 0) 한쪽 편에만 머무르면 false(서 있다고 다시 울리지 않는다). 선의 길이가 0 이면 false.
-- ■ hit(device, cand) → boolean: Device.Mode 에 따라 plateHit/wireHit.
-- ■ deviceBounds(device, maxRadius) → { MinX, MinZ, MaxX, MaxZ }: 격자 질의 범위. 발판은 회전된 직사각형의 축 정렬 경계, 선은 두 끝점의 경계. maxRadius(> 0, 후보 중 가장 큰 Radius)만큼 사방으로 넓힌다.
-- ■ candidateBounds(cand) → { MinX, MinZ, MaxX, MaxZ }: 선분 From→To 의 축 정렬 경계를 cand.Radius 만큼 넓힌 것(후보 격자 삽입용).
-- ■ scan(cfg, input) → ScanResult: 장치 목록 × 후보(격자 질의로 좁힌 근처만) 점검.
--     input = { Devices: { Device }, Candidates: { [key]: Candidate }, Query: (minX, minZ, maxX, maxZ) -> { string }(그 범위와 겹치는 후보 Key 목록 — 연결부가 SpatialGrid.queryBox 로 만든다), Excluded: (deviceId, candidateKey) -> boolean(설치자·같은 클랜원), Now: number, LastTriggerAt: { [deviceId]: number }, Cooldown: number(= Config.Build.Alarm.DeviceCooldown × Debug 배율) }.
--     장치마다(Id 오름차순): 쿨다운 중(LastTriggerAt[Id] ~= nil 이고 Now - 그 값 < Cooldown)이면 건너뛴다(Checked 에 세지 않는다). 아니면 Query(deviceBounds(device, maxRadius))(maxRadius = cfg.Alarm.Candidates 의 Radius 최댓값) 의 Key 를 사전순으로 보며 Candidates[Key] 가 있고 Excluded(Id, Key) 가 false 이고 hit 이면
--     그 장치는 **한 번만** 발동한다(첫 후보 Key 가 Trigger { DeviceId, CandidateKey }, 같은 틱에 같은 장치는 더 보지 않는다). Checked = hit 을 부른 (장치, 후보) 쌍의 수(비용 카운터 — 전수 비교가 아니라 근처 후보만이다).
--     ScanResult = { Triggers: { Trigger }(DeviceId 오름차순), Checked: number, Skipped: number(쿨다운으로 건너뛴 장치 수) }. 입력 표는 바꾸지 않는다.
-- ■ teleported(from, to, maxStep) → boolean: 수평 거리 > maxStep(= Config.Build.Alarm.TeleportDistance)이면 true(부활·전송으로 점프한 것 — 연결부는 선분을 잇지 않고 From = To 로 둔다). 비유한이면 true.
-- ■ recipients(ownerKey, memberKeys) → { string }: 알림 수신자 = 설치자 + 같은 클랜 온라인 멤버(ClanService.getOnlineMembers 의 UserId 문자열). 설치자가 맨 앞, 나머지는 사전순, 중복 제거, 비어 있지 않은 문자열만. memberKeys 가 nil 이면 설치자만.
-- ■ notifyDue(lastAt, now, minInterval) → boolean: lastAt == nil 이거나 now - lastAt >= minInterval(= Config.Build.Alarm.NotifyMinInterval)이면 true(수신자별 도배 방지). 시계가 되감기면(now < lastAt) true.
-- ■ candidateClass(isMonster, isFlying, ignoreFlying) → string?: "Monster"|"Human". isMonster 이고 isFlying 이고 ignoreFlying(Config.Build.Alarm.IgnoreFlyingMonsters)이면 nil(후보가 아니다).

local AlarmTrigger = {}

export type Vec3 = { x: number, y: number, z: number }
export type Wire = { x1: number, z1: number, x2: number, z2: number }
export type Device = {
	Id: string,
	Mode: string,
	X: number,
	Z: number,
	Yaw: number,
	W: number,
	D: number,
	MinY: number,
	MaxY: number,
	Wire: Wire?,
}
export type Candidate = {
	Key: string,
	From: Vec3,
	To: Vec3,
	Radius: number,
	ReachAbove: number,
	ReachBelow: number,
}
export type Bounds = { MinX: number, MinZ: number, MaxX: number, MaxZ: number }
export type Trigger = { DeviceId: string, CandidateKey: string }
export type ScanInput = {
	Devices: { Device },
	Candidates: { [string]: Candidate },
	Query: (minX: number, minZ: number, maxX: number, maxZ: number) -> { string },
	Excluded: (deviceId: string, candidateKey: string) -> boolean,
	Now: number,
	LastTriggerAt: { [string]: number },
	Cooldown: number,
}
export type ScanResult = { Triggers: { Trigger }, Checked: number, Skipped: number }

-- Data/BuildKinds.Info[종류].Alarm 과 같은 문자열(build_config.spec 가 일치를 검사)
AlarmTrigger.Mode = { Plate = "Plate", Wire = "Wire" }
AlarmTrigger.CandidateClass = { Human = "Human", Monster = "Monster" }

-- 부동소수 비교 여유(경계가 계산 오차로 한 끗 차이로 뒤집히지 않게 하는 수치 안정용 상수, 게임플레이 수치 아님)
local EPSILON = 1e-9

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function vecFinite(vec: any): boolean
	return type(vec) == "table" and isFinite(vec.x) and isFinite(vec.y) and isFinite(vec.z)
end

local function deviceBase(device: any): boolean
	return type(device) == "table"
		and type(device.Id) == "string"
		and isFinite(device.X)
		and isFinite(device.Z)
		and isFinite(device.Yaw)
		and isFinite(device.W)
		and isFinite(device.D)
		and isFinite(device.MinY)
		and isFinite(device.MaxY)
end

local function candidateValid(cand: any): boolean
	return type(cand) == "table"
		and vecFinite(cand.From)
		and vecFinite(cand.To)
		and isFinite(cand.Radius)
		and isFinite(cand.ReachAbove)
		and isFinite(cand.ReachBelow)
end

local function heightOk(device: Device, cand: Candidate, t: number): boolean
	local y = cand.From.y + (cand.To.y - cand.From.y) * t
	return y >= device.MinY - cand.ReachBelow - EPSILON and y <= device.MaxY + cand.ReachAbove + EPSILON
end

-- 선분(원점 기준 o + d × t, t ∈ [0, 1])이 [-hw, hw] × [-hd, hd] 에 처음 들어가는 t. 안 만나면 nil(경계 포함, slab 방식)
local function firstEntry(ox: number, oz: number, dx: number, dz: number, hw: number, hd: number): number?
	local tMin, tMax = 0, 1
	for _, axis in { { ox, dx, hw }, { oz, dz, hd } } do
		local origin, dir, half = axis[1], axis[2], axis[3]
		if math.abs(dir) < EPSILON then
			if math.abs(origin) > half + EPSILON then
				return nil
			end
		else
			local t1 = (-half - origin) / dir
			local t2 = (half - origin) / dir
			if t1 > t2 then
				t1, t2 = t2, t1
			end
			tMin = math.max(tMin, t1)
			tMax = math.min(tMax, t2)
			if tMin > tMax + EPSILON then
				return nil
			end
		end
	end
	return tMin
end

function AlarmTrigger.plateHit(device: Device, cand: Candidate): boolean
	if not deviceBase(device) or device.Mode ~= AlarmTrigger.Mode.Plate or not candidateValid(cand) then
		return false
	end
	-- 후보 위치를 발판 로컬 좌표(원점 = 발판 중심)로 옮긴다. 로컬 X 의 월드 방향 = (cos, -sin)
	local theta = math.rad(device.Yaw)
	local cosA, sinA = math.cos(theta), math.sin(theta)
	local function toLocal(point: Vec3): (number, number)
		local dx, dz = point.x - device.X, point.z - device.Z
		return dx * cosA - dz * sinA, dx * sinA + dz * cosA
	end
	local fromX, fromZ = toLocal(cand.From)
	local toX, toZ = toLocal(cand.To)
	local t = firstEntry(fromX, fromZ, toX - fromX, toZ - fromZ, device.W / 2 + cand.Radius, device.D / 2 + cand.Radius)
	if t == nil then
		return false
	end
	return heightOk(device, cand, t)
end

function AlarmTrigger.wireHit(device: Device, cand: Candidate): boolean
	if not deviceBase(device) or device.Mode ~= AlarmTrigger.Mode.Wire or not candidateValid(cand) then
		return false
	end
	local wire = device.Wire
	if
		type(wire) ~= "table"
		or not isFinite(wire.x1)
		or not isFinite(wire.z1)
		or not isFinite(wire.x2)
		or not isFinite(wire.z2)
	then
		return false
	end
	local lineX, lineZ = wire.x2 - wire.x1, wire.z2 - wire.z1
	local length = math.sqrt(lineX * lineX + lineZ * lineZ)
	if length <= 0 then
		return false
	end
	-- 부호 있는 거리: 선의 한쪽은 +, 반대쪽은 -
	local function side(point: Vec3): number
		return (lineX * (point.z - wire.z1) - lineZ * (point.x - wire.x1)) / length
	end
	local s0, s1 = side(cand.From), side(cand.To)
	if not ((s0 < 0 and s1 >= 0) or (s0 > 0 and s1 <= 0)) then
		return false
	end
	local t = s0 / (s0 - s1)
	local crossX = cand.From.x + (cand.To.x - cand.From.x) * t
	local crossZ = cand.From.z + (cand.To.z - cand.From.z) * t
	local along = ((crossX - wire.x1) * lineX + (crossZ - wire.z1) * lineZ) / length
	if along < -cand.Radius - EPSILON or along > length + cand.Radius + EPSILON then
		return false
	end
	return heightOk(device, cand, t)
end

function AlarmTrigger.hit(device: Device, cand: Candidate): boolean
	if type(device) ~= "table" then
		return false
	end
	if device.Mode == AlarmTrigger.Mode.Plate then
		return AlarmTrigger.plateHit(device, cand)
	elseif device.Mode == AlarmTrigger.Mode.Wire then
		return AlarmTrigger.wireHit(device, cand)
	end
	return false
end

function AlarmTrigger.deviceBounds(device: Device, maxRadius: number): Bounds
	if not isFinite(maxRadius) or maxRadius <= 0 then
		error("AlarmTrigger: maxRadius 는 양수여야 한다", 2)
	end
	local minX, minZ, maxX, maxZ
	local wire = device.Wire
	if device.Mode == AlarmTrigger.Mode.Wire and type(wire) == "table" then
		minX, maxX = math.min(wire.x1, wire.x2), math.max(wire.x1, wire.x2)
		minZ, maxZ = math.min(wire.z1, wire.z2), math.max(wire.z1, wire.z2)
	else
		local theta = math.rad(device.Yaw)
		local cosA, sinA = math.abs(math.cos(theta)), math.abs(math.sin(theta))
		local halfX = device.W / 2 * cosA + device.D / 2 * sinA
		local halfZ = device.W / 2 * sinA + device.D / 2 * cosA
		minX, maxX = device.X - halfX, device.X + halfX
		minZ, maxZ = device.Z - halfZ, device.Z + halfZ
	end
	return { MinX = minX - maxRadius, MinZ = minZ - maxRadius, MaxX = maxX + maxRadius, MaxZ = maxZ + maxRadius }
end

function AlarmTrigger.candidateBounds(cand: Candidate): Bounds
	local from, to = cand.From, cand.To
	return {
		MinX = math.min(from.x, to.x) - cand.Radius,
		MinZ = math.min(from.z, to.z) - cand.Radius,
		MaxX = math.max(from.x, to.x) + cand.Radius,
		MaxZ = math.max(from.z, to.z) + cand.Radius,
	}
end

-- cfg.Alarm.Candidates 중 가장 큰 Radius(설정 오류는 error)
local function maxCandidateRadius(cfg: any): number
	local alarm = if type(cfg) == "table" then cfg.Alarm else nil
	local candidates = if type(alarm) == "table" then alarm.Candidates else nil
	if type(candidates) ~= "table" then
		error("AlarmTrigger: cfg.Alarm.Candidates 가 없다", 3)
	end
	local largest = 0
	for _, info in candidates do
		if type(info) == "table" and isFinite(info.Radius) and info.Radius > largest then
			largest = info.Radius
		end
	end
	if largest <= 0 then
		error("AlarmTrigger: cfg.Alarm.Candidates 의 Radius 가 양수가 아니다", 3)
	end
	return largest
end

function AlarmTrigger.scan(cfg: any, input: ScanInput): ScanResult
	local maxRadius = maxCandidateRadius(cfg)
	if not isFinite(input.Cooldown) or not isFinite(input.Now) then
		error("AlarmTrigger: input.Cooldown·Now 는 유한한 수여야 한다", 2)
	end
	local devices: { Device } = {}
	for _, device in input.Devices do
		if deviceBase(device) then
			table.insert(devices, device)
		end
	end
	table.sort(devices, function(a, b)
		return a.Id < b.Id
	end)

	local triggers: { Trigger } = {}
	local checked, skipped = 0, 0
	for _, device in devices do
		local lastAt = input.LastTriggerAt[device.Id]
		if lastAt ~= nil and input.Now - lastAt < input.Cooldown then
			skipped += 1
			continue
		end
		local bounds = AlarmTrigger.deviceBounds(device, maxRadius)
		local keys: { string } = {}
		local seen: { [string]: boolean } = {}
		for _, key in input.Query(bounds.MinX, bounds.MinZ, bounds.MaxX, bounds.MaxZ) do
			if type(key) == "string" and not seen[key] then
				seen[key] = true
				table.insert(keys, key)
			end
		end
		table.sort(keys)
		for _, key in keys do
			local cand = input.Candidates[key]
			if cand == nil or input.Excluded(device.Id, key) then
				continue
			end
			checked += 1
			if AlarmTrigger.hit(device, cand) then
				table.insert(triggers, { DeviceId = device.Id, CandidateKey = key })
				break
			end
		end
	end
	return { Triggers = triggers, Checked = checked, Skipped = skipped }
end

function AlarmTrigger.teleported(from: Vec3, to: Vec3, maxStep: number): boolean
	if not vecFinite(from) or not vecFinite(to) or not isFinite(maxStep) then
		return true
	end
	local dx, dz = to.x - from.x, to.z - from.z
	return math.sqrt(dx * dx + dz * dz) > maxStep
end

function AlarmTrigger.recipients(ownerKey: any, memberKeys: { any }?): { string }
	local result: { string } = {}
	local seen: { [string]: boolean } = {}
	if type(ownerKey) == "string" and #ownerKey >= 1 then
		table.insert(result, ownerKey)
		seen[ownerKey] = true
	end
	local others: { string } = {}
	if type(memberKeys) == "table" then
		for _, key in memberKeys do
			if type(key) == "string" and #key >= 1 and not seen[key] then
				seen[key] = true
				table.insert(others, key)
			end
		end
	end
	table.sort(others)
	for _, key in others do
		table.insert(result, key)
	end
	return result
end

function AlarmTrigger.notifyDue(lastAt: number?, now: number, minInterval: number): boolean
	if lastAt == nil or now < lastAt then
		return true
	end
	return now - lastAt >= minInterval
end

function AlarmTrigger.candidateClass(isMonster: boolean, isFlying: boolean, ignoreFlying: boolean): string?
	if isMonster then
		if isFlying and ignoreFlying then
			return nil
		end
		return AlarmTrigger.CandidateClass.Monster
	end
	return AlarmTrigger.CandidateClass.Human
end

return AlarmTrigger
