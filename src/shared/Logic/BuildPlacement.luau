--!strict
-- [순수] 건설물 설치·철거 검증 규칙과 기하(10b단계 bm-logic): 요청 사전 검사·지면 평가·방향 맞춤·건설물 상자·겹침·금지 반경·철거 검사. 계약: docs/stages/stage-10b.md §3.2, 결정 D-267·D-270.
-- 사양: "건설(민간인만)", "서버 권한: 건설은 서버에서만 확정한다", "군대는 건설과 개조를 할 수 없다". 클라이언트는 종류·x·z·yaw 만 보내고 y 는 서버가 지면 Raycast 로 정한다.
-- 이 모듈은 Roblox 를 모른다(require 금지, 입력 불변·결정적). cfg = Config.Build, registry = Data/BuildKinds. 설정 오류는 error, 외부 값(리모트 인자)은 오류 없이 코드로 거절한다.
-- Yaw 규약은 StructureMelee 와 같다: CFrame.Angles(0, rad(Yaw), 0), Yaw 0 = 북(-Z). 로컬 X 축의 월드 방향 = (cos θ, -sin θ)(x, z), 로컬 Z 축 = (sin θ, cos θ), θ = rad(Yaw).
--
-- ■ Box = StructureMelee.Box 와 같은 모양 { Id, X, Z, Yaw, W, D, MinY, MaxY, Alive? }. footprint 가 만든다 → StructureMelee.select 에 그대로 넘긴다(괴수 근접).
-- ■ Code: Ok · Invalid · WrongFaction · NotAlive · NotReady · Cooldown · KindLimit · AlarmLimit · TotalLimit · TooFar · NoGround · Water · Steep · KeepOut · Blocked · Failed(서비스 전용: 모델 생성 실패 등) ·
--     (D-403 정제소) RefineryLimit · NotEnoughPoints(개수 상한 단계의 LimitCode 로 들어온다) · TooCloseBase · TooCloseRefinery · NotFlat(서비스가 부지 점검 뒤 돌려준다).
--     Strings.Build.Results 가 Ok 를 뺀 전부(+ RemoveCode 의 NotFound·NotOwner + Error)를 덮어야 한다.
-- ■ precheck(cfg, registry, input) → Code: **지면 Raycast·겹침 질의 전의 값싼 검사**. 첫 실패에서 멈춘다. 순서:
--     1) Invalid       Kind 가 문자열이 아니거나 registry.Info 에 없다, 또는 X·Z·Yaw 가 유한한 숫자가 아니다
--     2) WrongFaction  Faction ~= "Civilian"(Names.Faction.Civilian)
--     3) NotAlive      Alive ~= true
--     4) NotReady      Ready ~= true
--     5) Cooldown      LastPlaceAt ~= nil 이고 Now - LastPlaceAt < cfg.Place.Cooldown
--     6) 개수 상한     LimitCode(BuildLedger.canAdd 결과)가 "Ok" 가 아니면 그 코드(KindLimit·AlarmLimit·TotalLimit 중 하나. BadKind·BadOwner·그 밖의 값은 Invalid 로)
--     7) TooFar        Distance(플레이어 루트와 (X, Z) 의 수평 거리) 가 유한하지 않거나 > cfg.Place.MaxDistance (경계 포함 = 통과)
--   통과하면 Ok. input = { Kind: any, X: any, Z: any, Yaw: any, Faction: string?, Alive: boolean, Ready: boolean, Now: number, LastPlaceAt: number?, LimitCode: string, Distance: number }.
-- ■ evaluate(cfg, probe) → Code: **지면·겹침 평가**(precheck 가 Ok 일 때만 연결부가 Raycast·격자 질의를 한 뒤 부른다). 첫 실패에서 멈춘다: NoGround(HitGround ~= true 이거나 GroundY·NormalY 가 유한하지 않음) → Water(IsWater == true) →
--     Steep(NormalY < cfg.Place.MinNormalY) → TooFar(|GroundY - OriginFootY| > cfg.Place.MaxHeightGap, OriginFootY = 플레이어 루트 Y - cfg.Place.RootToFoot) → KeepOut(KeepOutHit == true) → Blocked(Overlaps > 0) → Ok.
--   probe = { HitGround: boolean, GroundY: number?, NormalY: number?, IsWater: boolean?, OriginFootY: number, KeepOutHit: boolean, Overlaps: number }.
-- ■ snapYaw(cfg, yaw) → number?: yaw(도)를 cfg.Place.YawStep 의 가장 가까운 배수(반올림, 0.5 는 위로)로 맞춰 [0, 360) 로 정규화. 비유한이면 nil. 클라이언트 고스트도 같은 함수로 회전 단위를 맞춘다.
-- ■ footprint(cfg, kind, x, z, yaw, groundY) → Box: cfg.Structures[kind].Footprint 로 { Id = "", X = x, Z = z, Yaw = yaw, W = w, D = d, MinY = groundY, MaxY = groundY + h }. kind 가 모르는 값이면 error(설정 오류).
-- ■ bounds(box) → { MinX, MinZ, MaxX, MaxZ }: 회전된 직사각형(W × D)의 축 정렬 경계(SpatialGrid.insert 용).
-- ■ overlaps(a, b, margin) → boolean: 두 Box 의 수평 회전 직사각형이 margin(>= 0)만큼 바깥으로 부풀린 상태에서 **엄격히** 겹치고(분리축 정리 — 투영 구간이 맞닿기만 하면 겹침 아님) 높이 구간 [MinY, MaxY] 도 엄격히 겹칠 때 true.
--     Alive == false 인 상자는 호출자가 거른다(이 함수는 보지 않는다). 비유한이 있으면 false.
-- ■ distanceToBox(box, x, z) → number: 점 (x, z) 에서 회전 직사각형까지 수평 최단 거리(안이면 0). 중화기 폭발의 구조물 거리 감쇠에 쓴다(StructureMelee 의 dist 와 같은 값).
-- ■ keepOutHit(cfg, box, bases, points) → boolean: bases = { Box }(기지 Footprint 직사각형, MinY·MaxY 는 무시) 중 하나에서 box 중심(X, Z)까지의 distanceToBox <= cfg.Place.BaseKeepOut 이거나,
--     points = { { x, z } } 중 하나가 box 중심에서 <= cfg.Place.SpawnKeepOut 이면 true(경계 포함 = 금지). 중심 기준이라 건설물 크기는 반영하지 않는다(금지 반경이 크므로 충분하다).
-- ■ wireEnds(cfg, box) → (x1, z1, x2, z2): 트립와이어 Box 의 레이저 선 양 끝점 = 로컬 (±(W/2 - cfg.Structures.Tripwire.PostInset), 0) 을 월드로 바꾼 것(AlarmTrigger 장치의 Wire).
-- ■ RemoveCode = { Ok, Invalid, WrongFaction, NotAlive, NotFound, NotOwner, Protected, TooFar }, checkRemove(cfg, input) → Code: 순서 Invalid(Id 가 길이 1.. 문자열이 아님) → WrongFaction → NotAlive → NotFound(Exists ~= true) →
--     NotOwner(OwnerKey ~= RequesterKey) → Protected(input.Protected == true: 정제소 — D-403) → TooFar(Distance 가 유한하지 않거나 > cfg.Remove.MaxDistance) → Ok. input = { Id: any, Faction: string?, Alive: boolean, Exists: boolean, OwnerKey: string?, RequesterKey: string, Distance: number }.
-- ■ placementMessage 같은 표시 문구는 이 모듈이 아니라 BuildUiState 가 한다.

local BuildPlacement = {}

export type Box = {
	Id: string,
	X: number,
	Z: number,
	Yaw: number,
	W: number,
	D: number,
	MinY: number,
	MaxY: number,
	Alive: boolean?,
}
export type Bounds = { MinX: number, MinZ: number, MaxX: number, MaxZ: number }
export type PrecheckInput = {
	Kind: any,
	X: any,
	Z: any,
	Yaw: any,
	Faction: string?,
	Alive: boolean,
	Ready: boolean,
	Now: number,
	LastPlaceAt: number?,
	LimitCode: string,
	Distance: number,
}
export type Probe = {
	HitGround: boolean,
	GroundY: number?,
	NormalY: number?,
	IsWater: boolean?,
	OriginFootY: number,
	KeepOutHit: boolean,
	Overlaps: number,
}
export type RemoveInput = {
	Id: any,
	Faction: string?,
	Alive: boolean,
	Exists: boolean,
	OwnerKey: string?,
	RequesterKey: string,
	Distance: number,
	Protected: boolean?, -- D-403 철거 금지 종류(Class Facility)
}

BuildPlacement.FACTION = "Civilian" -- Names.Faction.Civilian 과 같다(build_config.spec 가 일치를 검사)
BuildPlacement.Code = {
	Ok = "Ok",
	Invalid = "Invalid",
	WrongFaction = "WrongFaction",
	NotAlive = "NotAlive",
	NotReady = "NotReady",
	Cooldown = "Cooldown",
	KindLimit = "KindLimit",
	AlarmLimit = "AlarmLimit",
	TotalLimit = "TotalLimit",
	TooFar = "TooFar",
	NoGround = "NoGround",
	Water = "Water",
	Steep = "Steep",
	KeepOut = "KeepOut",
	Blocked = "Blocked",
	Failed = "Failed",
	-- D-403 정제소(Class Facility) 전용 코드
	RefineryLimit = "RefineryLimit", -- 서버 전체 정제소 수가 상한(Config.Refinery.Build.MaxCount)
	NotEnoughPoints = "NotEnoughPoints", -- 건설비(Config.Refinery.Build.Cost)를 낼 포인트가 모자란다
	TooCloseBase = "TooCloseBase", -- 군사기지에서 Config.Refinery.Build.MinBaseDistance 안
	TooCloseRefinery = "TooCloseRefinery", -- 다른 정제소에서 Config.Refinery.Build.MinRefinerySpacing 안
	NotFlat = "NotFlat", -- 부지가 평탄하지 않다(표본 지면 높이 차 > Config.Refinery.Build.MaxHeightDelta)
}
BuildPlacement.RemoveCode = {
	Ok = "Ok",
	Invalid = "Invalid",
	WrongFaction = "WrongFaction",
	NotAlive = "NotAlive",
	NotFound = "NotFound",
	NotOwner = "NotOwner",
	Protected = "Protected", -- D-403 정제소는 철거할 수 없다(부서져야만 사라진다)
	TooFar = "TooFar",
}

-- 부동소수 비교 여유(맞닿음이 계산 오차로 겹침으로 뒤집히지 않게 하는 수치 안정용 상수, 게임플레이 수치 아님)
local EPSILON = 1e-9

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- cfg[section][key] 가 유한한 수가 아니면 설정 오류
local function numberOf(cfg: any, section: string, key: string): number
	local tbl = if type(cfg) == "table" then cfg[section] else nil
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error("BuildPlacement: cfg." .. section .. "." .. key .. " 는 유한한 수여야 한다", 3)
	end
	return value
end

local function boxFinite(box: any): boolean
	return type(box) == "table"
		and isFinite(box.X)
		and isFinite(box.Z)
		and isFinite(box.Yaw)
		and isFinite(box.W)
		and isFinite(box.D)
		and isFinite(box.MinY)
		and isFinite(box.MaxY)
end

function BuildPlacement.precheck(cfg: any, registry: any, input: PrecheckInput): string
	local code = BuildPlacement.Code
	local kind = input.Kind
	if
		type(kind) ~= "string"
		or type(registry.Info[kind]) ~= "table"
		or not isFinite(input.X)
		or not isFinite(input.Z)
		or not isFinite(input.Yaw)
	then
		return code.Invalid
	end
	if input.Faction ~= BuildPlacement.FACTION then
		return code.WrongFaction
	end
	if input.Alive ~= true then
		return code.NotAlive
	end
	if input.Ready ~= true then
		return code.NotReady
	end
	if input.LastPlaceAt ~= nil and input.Now - input.LastPlaceAt < numberOf(cfg, "Place", "Cooldown") then
		return code.Cooldown
	end
	local limit = input.LimitCode
	if limit ~= "Ok" then
		if
			limit == code.KindLimit
			or limit == code.AlarmLimit
			or limit == code.TotalLimit
			or limit == code.RefineryLimit
			or limit == code.NotEnoughPoints
		then
			return limit
		end
		return code.Invalid
	end
	local distance = input.Distance
	if not isFinite(distance) or distance > numberOf(cfg, "Place", "MaxDistance") then
		return code.TooFar
	end
	return code.Ok
end

function BuildPlacement.evaluate(cfg: any, probe: Probe): string
	local code = BuildPlacement.Code
	if probe.HitGround ~= true or not isFinite(probe.GroundY) or not isFinite(probe.NormalY) then
		return code.NoGround
	end
	if probe.IsWater == true then
		return code.Water
	end
	if (probe.NormalY :: number) < numberOf(cfg, "Place", "MinNormalY") then
		return code.Steep
	end
	local gap = math.abs((probe.GroundY :: number) - probe.OriginFootY)
	if not (gap <= numberOf(cfg, "Place", "MaxHeightGap")) then
		return code.TooFar
	end
	if probe.KeepOutHit == true then
		return code.KeepOut
	end
	if probe.Overlaps > 0 then
		return code.Blocked
	end
	return code.Ok
end

function BuildPlacement.snapYaw(cfg: any, yaw: any): number?
	if not isFinite(yaw) then
		return nil
	end
	local step = numberOf(cfg, "Place", "YawStep")
	if step <= 0 then
		error("BuildPlacement: cfg.Place.YawStep 는 양수여야 한다", 2)
	end
	return (math.floor(yaw / step + 0.5) * step) % 360
end

function BuildPlacement.footprint(cfg: any, kind: string, x: number, z: number, yaw: number, groundY: number): Box
	local structures = if type(cfg) == "table" then cfg.Structures else nil
	local info = if type(structures) == "table" then structures[kind] else nil
	local size = if type(info) == "table" then info.Footprint else nil
	if type(size) ~= "table" or not isFinite(size.w) or not isFinite(size.d) or not isFinite(size.h) then
		error("BuildPlacement: cfg.Structures." .. tostring(kind) .. ".Footprint 가 없다(설정 오류)", 2)
	end
	return { Id = "", X = x, Z = z, Yaw = yaw, W = size.w, D = size.d, MinY = groundY, MaxY = groundY + size.h }
end

function BuildPlacement.bounds(box: Box): Bounds
	local theta = math.rad(box.Yaw)
	local cosA, sinA = math.abs(math.cos(theta)), math.abs(math.sin(theta))
	local halfX = box.W / 2 * cosA + box.D / 2 * sinA
	local halfZ = box.W / 2 * sinA + box.D / 2 * cosA
	return { MinX = box.X - halfX, MinZ = box.Z - halfZ, MaxX = box.X + halfX, MaxZ = box.Z + halfZ }
end

-- 두 직사각형(각각 margin 만큼 부풀림)의 분리축 정리. 투영 구간이 맞닿기만 하면 분리(겹침 아님)
local function rectsOverlap(a: Box, b: Box, margin: number): boolean
	local ta, tb = math.rad(a.Yaw), math.rad(b.Yaw)
	local axes = {
		{ math.cos(ta), -math.sin(ta) },
		{ math.sin(ta), math.cos(ta) },
		{ math.cos(tb), -math.sin(tb) },
		{ math.sin(tb), math.cos(tb) },
	}
	local exA, ezA = axes[1], axes[2]
	local exB, ezB = axes[3], axes[4]
	local halfAx, halfAz = a.W / 2 + margin, a.D / 2 + margin
	local halfBx, halfBz = b.W / 2 + margin, b.D / 2 + margin
	local dx, dz = b.X - a.X, b.Z - a.Z
	for _, axis in axes do
		local ux, uz = axis[1], axis[2]
		local radiusA = halfAx * math.abs(ux * exA[1] + uz * exA[2]) + halfAz * math.abs(ux * ezA[1] + uz * ezA[2])
		local radiusB = halfBx * math.abs(ux * exB[1] + uz * exB[2]) + halfBz * math.abs(ux * ezB[1] + uz * ezB[2])
		if math.abs(dx * ux + dz * uz) >= radiusA + radiusB - EPSILON then
			return false
		end
	end
	return true
end

function BuildPlacement.overlaps(a: Box, b: Box, margin: number): boolean
	if not boxFinite(a) or not boxFinite(b) or not isFinite(margin) or margin < 0 then
		return false
	end
	if not (a.MinY < b.MaxY and b.MinY < a.MaxY) then
		return false
	end
	return rectsOverlap(a, b, margin)
end

function BuildPlacement.distanceToBox(box: Box, x: number, z: number): number
	local theta = math.rad(box.Yaw)
	local cosA, sinA = math.cos(theta), math.sin(theta)
	local dx, dz = x - box.X, z - box.Z
	local localX = dx * cosA - dz * sinA
	local localZ = dx * sinA + dz * cosA
	local outX = math.max(math.abs(localX) - box.W / 2, 0)
	local outZ = math.max(math.abs(localZ) - box.D / 2, 0)
	return math.sqrt(outX * outX + outZ * outZ)
end

function BuildPlacement.keepOutHit(cfg: any, box: Box, bases: { Box }, points: { { x: number, z: number } }): boolean
	local baseRadius = numberOf(cfg, "Place", "BaseKeepOut")
	local spawnRadius = numberOf(cfg, "Place", "SpawnKeepOut")
	for _, base in bases do
		if BuildPlacement.distanceToBox(base, box.X, box.Z) <= baseRadius then
			return true
		end
	end
	for _, point in points do
		local dx, dz = point.x - box.X, point.z - box.Z
		if math.sqrt(dx * dx + dz * dz) <= spawnRadius then
			return true
		end
	end
	return false
end

function BuildPlacement.wireEnds(cfg: any, box: Box): (number, number, number, number)
	local tripwire = if type(cfg) == "table" and type(cfg.Structures) == "table" then cfg.Structures.Tripwire else nil
	local inset = if type(tripwire) == "table" then tripwire.PostInset else nil
	if not isFinite(inset) then
		error("BuildPlacement: cfg.Structures.Tripwire.PostInset 은 유한한 수여야 한다", 2)
	end
	local half = box.W / 2 - inset
	local theta = math.rad(box.Yaw)
	local cosA, sinA = math.cos(theta), math.sin(theta)
	-- 로컬 X 축의 월드 방향 = (cos, -sin). 첫 점 = 로컬 -X 끝, 둘째 점 = 로컬 +X 끝
	return box.X - half * cosA, box.Z + half * sinA, box.X + half * cosA, box.Z - half * sinA
end

function BuildPlacement.checkRemove(cfg: any, input: RemoveInput): string
	local code = BuildPlacement.RemoveCode
	if type(input.Id) ~= "string" or #input.Id < 1 then
		return code.Invalid
	end
	if input.Faction ~= BuildPlacement.FACTION then
		return code.WrongFaction
	end
	if input.Alive ~= true then
		return code.NotAlive
	end
	if input.Exists ~= true then
		return code.NotFound
	end
	if input.OwnerKey ~= input.RequesterKey then
		return code.NotOwner
	end
	if input.Protected == true then
		return code.Protected
	end
	if not isFinite(input.Distance) or input.Distance > numberOf(cfg, "Remove", "MaxDistance") then
		return code.TooFar
	end
	return code.Ok
end

return BuildPlacement
