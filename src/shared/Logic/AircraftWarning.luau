--!strict
-- [순수] 항공기 경고 규칙(D-395). Roblox 를 쓰지 않는다(require·전역 API 없음). 모든 수치는 Config.AircraftWarning(임시값), 문구는 Config.Strings.AircraftWarning.
-- 사용하는 곳: 서버 Services/AircraftWarningService(미사일 보고·보낼지 판단), 클라이언트 Controllers/AircraftWarningController(상태 → 경고 목록·소리 하나 고르기·지형 위협 계산).
-- 경고는 이미 있는 상태의 표시일 뿐이다(새 게임 규칙·피해를 만들지 않는다). 종류 5가지:
--   MissileApproach 기체를 쫓는 유도 미사일이 Missile.Radius 안에 있다(서버가 세어 조종석 본인에게만 알린다) · LockOn(D-400) 적 전투기가 이 기체를 공중 표적 유도탄으로 고정했다(서버 AirLockService 가 세어 알린다) · TerrainPullUp 지금 속도로 계속 날면 곧 지면에 닿는다(앞쪽 실제 지면 높이를 읽는다)
--   HullDamage 내구도가 최대의 Hull.HealthFraction 이하 · FlareEmpty 플레어가 다 떨어졌다(FlareEmpty.Mode: 소진 순간 한 번 | 소진된 동안 계속).
-- 여러 경고가 겹치면 문구는 모두 보이되(Order 순서) 소리는 하나만 낸다: 소리를 쓸 수 있는(SoundId 가 올바른) 활성 경고 중 Order 가 가장 작은 것. SoundId 가 비어 있으면 그 경고는 문구만 나오고 아무 오류도 없다.
--
-- step(cfg, state, input) → (새 상태, 결과): 상태는 바뀌지 않고 새 표를 돌려준다. 시각(Now)은 호출한 쪽이 같은 시계로 넣는다.
--   input = { Now, FlightModel?, FlareSupported?, MissileCount?, MissileAt?, LockCount?, LockAt?, TerrainThreat?, Health?, MaxHealth?, FlareCount? }
--     LockCount·LockAt = 서버가 마지막으로 보낸 고정 경고(나를 고정한 상대 수 · 받은 시각). Now - LockAt 이 Lock.ExpireSeconds 이하이고 수가 1 이상이면 켜진다(미사일과 같은 규칙).
--     MissileCount·MissileAt = 서버가 마지막으로 보낸 보고(개수 · 받은 시각). Now - MissileAt 이 Missile.ExpireSeconds 이하이고 개수가 1 이상이면 켜진다.
--     TerrainThreat = 이번에 지형 위협이 있다고 읽었는가(nil = 이번에는 읽지 않았다 — 이전 값을 Terrain.HoldSeconds 동안 유지). true 가 들어오면 HoldSeconds 동안 켜진 채로 둔다.
--     FlareCount = 서버가 알린 남은 플레어(nil = 아직 모른다). FlareSupported = 이 기체가 플레어를 쓰는 기종인가(Logic/Flare.supports 를 호출한 쪽이 계산해 넘긴다).
--   결과 = { Active = { [종류] = true }, Lines = { { Kind, TextId } }(Order 순서), Owner = 소리를 내는 종류 | nil, Play = 지금 소리를 낼 종류 | nil, Stop = 지금 소리를 멈출 종류 | nil }.
--     소리는 한 번에 하나다: 소유자가 바뀌면 Stop(이전)·Play(새로)가 함께 오고, 같은 소유자는 RepeatSeconds 마다 Play 가 다시 온다(RepeatSeconds <= 0 이면 켜질 때 한 번만, 꺼졌다 다시 켜지면 또 한 번).
--     Looped(연속음) 종류는 RepeatSeconds 가 없고(0) 소리를 다시 맡을 때마다 Play 가 한 번 온다(다른 경고가 소리를 잠깐 가져갔다 돌려줘도 연속음이 이어진다) — 끊는 것은 Stop 뿐이다(화면이 Looped 로 이어 낸다).

local AircraftWarning = {}

export type Vec3 = { x: number, y: number, z: number }
export type State = {
	TerrainUntil: number, -- 지형 위협을 이 시각까지 켜 둔다
	FlareLast: number?, -- 마지막으로 본 남은 플레어(소진 순간 검출용)
	FlareShownUntil: number, -- Once 모드: 소진 문구를 이 시각까지 보인다
	SoundKind: string?, -- 지금 소리를 맡은 종류
	SoundNextAt: number, -- 같은 종류의 다음 소리 시각(반복 안 하면 math.huge)
	Announced: { [string]: boolean }, -- 켜진 동안 소리를 이미 낸 종류(한 번만 내는 종류가 다시 내지 않게)
}
export type Input = {
	Now: number,
	FlightModel: string?,
	FlareSupported: boolean?,
	MissileCount: number?,
	MissileAt: number?,
	LockCount: number?,
	LockAt: number?,
	TerrainThreat: boolean?,
	Health: number?,
	MaxHealth: number?,
	FlareCount: number?,
}
export type Line = { Kind: string, TextId: string }
export type Result = {
	Active: { [string]: boolean },
	Lines: { Line },
	Owner: string?,
	Play: string?,
	Stop: string?,
}
export type Report = { Active: boolean, Count: number, Nearest: number? }
export type LastSent = { Active: boolean, Count: number, SentAt: number }
export type Sample = { T: number, X: number, Y: number, Z: number }
export type GroundSample = { T: number, Y: number, Ground: number? }

AircraftWarning.Kind = {
	MissileApproach = "MissileApproach",
	LockOn = "LockOn",
	TerrainPullUp = "TerrainPullUp",
	HullDamage = "HullDamage",
	FlareEmpty = "FlareEmpty",
}
AircraftWarning.FlareMode = { Once = "Once", Sustained = "Sustained" }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function numberOf(tbl: any, key: string, where: string): number
	local value = if type(tbl) == "table" then tbl[key] else nil
	if not isFinite(value) then
		error(where .. "." .. key .. " 는 유한한 숫자여야 한다", 3)
	end
	return value
end

local function tableOf(tbl: any, key: string, where: string): any
	local value = if type(tbl) == "table" then tbl[key] else nil
	if type(value) ~= "table" then
		error(where .. "." .. key .. " 표가 없다", 3)
	end
	return value
end

local function isVec(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

----------------------------------------------------------------------
-- 설정 읽기: 종류 목록·소리 ID
----------------------------------------------------------------------

-- 켜진 종류 이름들(Order 오름차순, 같으면 이름 순서). cfg.Enabled 가 꺼져 있으면 빈 목록.
function AircraftWarning.orderedKinds(cfg: any): { string }
	local list: { string } = {}
	if type(cfg) ~= "table" or cfg.Enabled ~= true then
		return list
	end
	local kinds = tableOf(cfg, "Kinds", "Config.AircraftWarning")
	for kind, entry in kinds do
		if type(entry) == "table" and entry.Enabled == true then
			table.insert(list, kind)
		end
	end
	table.sort(list, function(a: string, b: string): boolean
		local orderA = numberOf(kinds[a], "Order", "Config.AircraftWarning.Kinds." .. a)
		local orderB = numberOf(kinds[b], "Order", "Config.AircraftWarning.Kinds." .. b)
		if orderA ~= orderB then
			return orderA < orderB
		end
		return a < b
	end)
	return list
end

-- 소리 ID 칸을 Sound.SoundId 에 넣을 주소로 바꾼다. 숫자만("12345") → "rbxassetid://12345", 이미 "rbxassetid://숫자"이거나 엔진 내장 "rbxasset://경로"이면 그대로.
-- 빈 칸·공백뿐·문자열이 아님·그 밖의 모양(임의 주소)은 nil = 소리 없음(문구만). 오류를 내지 않는다.
function AircraftWarning.soundUri(id: any): string?
	if type(id) ~= "string" then
		return nil
	end
	local trimmed = string.match(id, "^%s*(.-)%s*$") :: string
	if trimmed == "" then
		return nil
	end
	if string.match(trimmed, "^%d+$") ~= nil then
		return "rbxassetid://" .. trimmed
	end
	if
		string.match(trimmed, "^rbxassetid://%d+$") ~= nil
		or string.match(trimmed, "^rbxasset://[%w_%./%-]+$") ~= nil
	then
		return trimmed
	end
	return nil
end

-- 이 기체에 그 종류의 경고가 해당하는가(종류가 켜져 있고 기종 조건이 맞는가). aircraft = { FlightModel: string?, FlareSupported: boolean? }
function AircraftWarning.appliesTo(
	cfg: any,
	kind: string,
	aircraft: { FlightModel: string?, FlareSupported: boolean? }
): boolean
	if type(cfg) ~= "table" or cfg.Enabled ~= true then
		return false
	end
	local entry: any = if type(cfg.Kinds) == "table" then cfg.Kinds[kind] else nil
	if type(entry) ~= "table" or entry.Enabled ~= true then
		return false
	end
	if kind == AircraftWarning.Kind.TerrainPullUp then
		local models: any = if type(cfg.Terrain) == "table" then cfg.Terrain.FlightModels else nil
		return type(models) == "table" and aircraft.FlightModel ~= nil and models[aircraft.FlightModel] == true
	elseif kind == AircraftWarning.Kind.FlareEmpty then
		return aircraft.FlareSupported == true
	end
	return kind == AircraftWarning.Kind.MissileApproach
		or kind == AircraftWarning.Kind.LockOn
		or kind == AircraftWarning.Kind.HullDamage
end

----------------------------------------------------------------------
-- 상태·한 걸음
----------------------------------------------------------------------

function AircraftWarning.newState(): State
	return {
		TerrainUntil = -math.huge,
		FlareLast = nil,
		FlareShownUntil = -math.huge,
		SoundKind = nil,
		SoundNextAt = math.huge,
		Announced = {},
	}
end

local function copyState(state: State): State
	return {
		TerrainUntil = state.TerrainUntil,
		FlareLast = state.FlareLast,
		FlareShownUntil = state.FlareShownUntil,
		SoundKind = state.SoundKind,
		SoundNextAt = state.SoundNextAt,
		Announced = table.clone(state.Announced),
	}
end

local function emptyResult(): Result
	return { Active = {}, Lines = {}, Owner = nil, Play = nil, Stop = nil }
end

function AircraftWarning.step(cfg: any, state: State, input: Input): (State, Result)
	local nextState = copyState(state)
	local now = input.Now
	if not isFinite(now) then
		return nextState, emptyResult()
	end
	local kinds = AircraftWarning.orderedKinds(cfg)
	local entries: any = if type(cfg) == "table" then cfg.Kinds else {}
	local aircraft = { FlightModel = input.FlightModel, FlareSupported = input.FlareSupported }
	local active: { [string]: boolean } = {}

	for _, kind in kinds do
		if not AircraftWarning.appliesTo(cfg, kind, aircraft) then
			continue
		end
		if kind == AircraftWarning.Kind.MissileApproach then
			local expire = numberOf(cfg.Missile, "ExpireSeconds", "Config.AircraftWarning.Missile")
			local count, at = input.MissileCount, input.MissileAt
			if isFinite(count) and isFinite(at) and (count :: number) >= 1 and now - (at :: number) <= expire then
				active[kind] = true
			end
		elseif kind == AircraftWarning.Kind.LockOn then
			local expire = numberOf(cfg.Lock, "ExpireSeconds", "Config.AircraftWarning.Lock")
			local count, at = input.LockCount, input.LockAt
			if isFinite(count) and isFinite(at) and (count :: number) >= 1 and now - (at :: number) <= expire then
				active[kind] = true
			end
		elseif kind == AircraftWarning.Kind.TerrainPullUp then
			if input.TerrainThreat == true then
				local hold = math.max(0, numberOf(cfg.Terrain, "HoldSeconds", "Config.AircraftWarning.Terrain"))
				nextState.TerrainUntil = now + hold
			end
			if now < nextState.TerrainUntil or input.TerrainThreat == true then
				active[kind] = true
			end
		elseif kind == AircraftWarning.Kind.HullDamage then
			local health, maxHealth = input.Health, input.MaxHealth
			local fraction = numberOf(cfg.Hull, "HealthFraction", "Config.AircraftWarning.Hull")
			if
				isFinite(health)
				and isFinite(maxHealth)
				and (maxHealth :: number) > 0
				and (health :: number) > 0
				and (health :: number) <= (maxHealth :: number) * fraction
			then
				active[kind] = true
			end
		elseif kind == AircraftWarning.Kind.FlareEmpty then
			local count = input.FlareCount
			if isFinite(count) then
				local remaining = count :: number
				if cfg.FlareEmpty.Mode == AircraftWarning.FlareMode.Sustained then
					if remaining <= 0 then
						active[kind] = true
					end
				else
					local last = nextState.FlareLast
					if last ~= nil and last > 0 and remaining <= 0 then
						local seconds =
							math.max(0, numberOf(cfg.FlareEmpty, "OnceSeconds", "Config.AircraftWarning.FlareEmpty"))
						nextState.FlareShownUntil = now + seconds
					end
					if remaining <= 0 and now < nextState.FlareShownUntil then
						active[kind] = true
					end
				end
				nextState.FlareLast = remaining
			end
		end
	end
	if not AircraftWarning.appliesTo(cfg, AircraftWarning.Kind.TerrainPullUp, aircraft) then
		nextState.TerrainUntil = -math.huge -- 해당 없는 기종(헬기 등)이 된 뒤 낡은 위협이 남지 않게
	end
	if not AircraftWarning.appliesTo(cfg, AircraftWarning.Kind.FlareEmpty, aircraft) then
		nextState.FlareLast = nil
		nextState.FlareShownUntil = -math.huge
	end

	-- 문구 줄: Order 순서
	local lines: { Line } = {}
	for _, kind in kinds do
		if active[kind] then
			table.insert(lines, { Kind = kind, TextId = entries[kind].TextId })
		end
	end

	-- 소리 하나: 소리를 쓸 수 있는 활성 경고 중 Order 가 가장 작은 것
	local owner: string? = nil
	for _, kind in kinds do
		if active[kind] and AircraftWarning.soundUri(entries[kind].SoundId) ~= nil then
			owner = kind
			break
		end
	end
	for kind in nextState.Announced do
		if not active[kind] then
			nextState.Announced[kind] = nil -- 꺼졌다 다시 켜지면 한 번 더 낼 수 있다
		end
	end
	local play: string? = nil
	local stop: string? = nil
	local previous = state.SoundKind
	if owner == nil then
		if previous ~= nil then
			stop = previous
		end
		nextState.SoundKind = nil
		nextState.SoundNextAt = math.huge
	elseif owner ~= previous then
		if previous ~= nil then
			stop = previous
		end
		local repeatSeconds = numberOf(entries[owner], "RepeatSeconds", "Config.AircraftWarning.Kinds." .. owner)
		nextState.SoundKind = owner
		if repeatSeconds <= 0 and nextState.Announced[owner] == true and entries[owner].Looped ~= true then
			nextState.SoundNextAt = math.huge -- 한 번만 내는 경고는 이번 켜짐에서 이미 냈다
		else
			play = owner
			nextState.Announced[owner] = true
			nextState.SoundNextAt = if repeatSeconds > 0 then now + repeatSeconds else math.huge
		end
	else
		local repeatSeconds = numberOf(entries[owner], "RepeatSeconds", "Config.AircraftWarning.Kinds." .. owner)
		if repeatSeconds > 0 and now >= state.SoundNextAt then
			play = owner
			nextState.SoundNextAt = now + repeatSeconds
		end
	end

	return nextState, { Active = active, Lines = lines, Owner = owner, Play = play, Stop = stop }
end

----------------------------------------------------------------------
-- 미사일 접근(서버): 쫓는 미사일 세기 → 보낼지 판단 → 클라이언트가 받은 값 검증
----------------------------------------------------------------------

-- 기체 위치(origin)에서 Missile.Radius(경계 포함) 안에 있는 쫓는 미사일을 센다. missiles = { { Position = { x, y, z } } }. 위치가 이상한 미사일은 세지 않는다.
function AircraftWarning.missileReport(cfg: any, origin: Vec3, missiles: { { Position: Vec3 } }): Report
	local radius =
		numberOf(tableOf(cfg, "Missile", "Config.AircraftWarning"), "Radius", "Config.AircraftWarning.Missile")
	local report: Report = { Active = false, Count = 0, Nearest = nil }
	if not isVec(origin) then
		return report
	end
	local nearest: number? = nil
	for _, missile in missiles do
		local position = missile.Position
		if isVec(position) then
			local dx, dy, dz = position.x - origin.x, position.y - origin.y, position.z - origin.z
			local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
			if distance <= radius then
				report.Count += 1
				if nearest == nil or distance < nearest then
					nearest = distance
				end
			end
		end
	end
	report.Active = report.Count > 0
	report.Nearest = nearest
	return report
end

-- 이 보고를 지금 조종사에게 보낼지. last = 마지막으로 보낸 것(없으면 nil).
--   · 처음 보내는 것은 경고가 켜졌을 때만(꺼진 채 시작하면 보낼 것이 없다). · 켜짐/꺼짐이 바뀌면 보낸다(꺼짐은 바로). · 켜진 채 개수가 바뀌면 보낸다.
--   · 켜진 채 ResendSeconds 가 지나면 다시 보낸다(클라이언트가 ExpireSeconds 로 만료시키므로 끊기지 않게).
function AircraftWarning.shouldSend(cfg: any, last: LastSent?, report: Report, now: number): boolean
	local resend =
		numberOf(tableOf(cfg, "Missile", "Config.AircraftWarning"), "ResendSeconds", "Config.AircraftWarning.Missile")
	if last == nil then
		return report.Active
	end
	if report.Active ~= last.Active then
		return true
	end
	if not report.Active then
		return false
	end
	if report.Count ~= last.Count then
		return true
	end
	return now - last.SentAt >= resend
end

-- 서버가 보내는 값. Count 0 = 해제.
function AircraftWarning.missilePayload(
	report: Report,
	serverTime: number
): { Count: number, Nearest: number?, ServerTime: number }
	return { Count = report.Count, Nearest = report.Nearest, ServerTime = serverTime }
end

-- 클라이언트가 받은 값 검증(서버가 보낸 것이라도 모양이 틀리면 버린다). 돌려주는 값: 개수(0 이상 정수, MaxCount 로 자름) · 가장 가까운 거리(없으면 nil). 틀리면 nil.
function AircraftWarning.parseMissile(cfg: any, payload: any): (number?, number?)
	if type(payload) ~= "table" or not isFinite(payload.Count) or payload.Count < 0 then
		return nil, nil
	end
	local maxCount =
		numberOf(tableOf(cfg, "Missile", "Config.AircraftWarning"), "MaxCount", "Config.AircraftWarning.Missile")
	local count = math.min(math.floor(payload.Count), maxCount)
	local nearest: number? = if isFinite(payload.Nearest) and payload.Nearest >= 0 then payload.Nearest else nil
	return count, nearest
end

----------------------------------------------------------------------
-- 고정 경고(서버, D-400): 나를 고정한 상대 수 → 보낼지 판단 → 클라이언트가 받은 값 검증. 미사일 접근과 같은 모양(수가 1 이상이면 켜짐, 0 = 해제).
----------------------------------------------------------------------

-- 이 수(나를 고정한 적 조종사·괴수 수)를 경고 보고로 바꾼다. 수가 이상하면(NaN·음수·무한) 0 으로 본다.
function AircraftWarning.lockReport(count: number): Report
	local safe = if isFinite(count) and count > 0 then math.floor(count) else 0
	return { Active = safe > 0, Count = safe, Nearest = nil }
end

-- 이 보고를 지금 조종사에게 보낼지(shouldSend 와 같은 규칙, 다시 알리는 간격만 Lock.ResendSeconds).
function AircraftWarning.shouldSendLock(cfg: any, last: LastSent?, report: Report, now: number): boolean
	local resend =
		numberOf(tableOf(cfg, "Lock", "Config.AircraftWarning"), "ResendSeconds", "Config.AircraftWarning.Lock")
	if last == nil then
		return report.Active
	end
	if report.Active ~= last.Active then
		return true
	end
	if not report.Active then
		return false
	end
	if report.Count ~= last.Count then
		return true
	end
	return now - last.SentAt >= resend
end

-- 서버가 보내는 값. Count 0 = 해제.
function AircraftWarning.lockPayload(report: Report, serverTime: number): { Count: number, ServerTime: number }
	return { Count = report.Count, ServerTime = serverTime }
end

-- 클라이언트가 받은 값 검증. 돌려주는 값: 수(0 이상 정수, MaxCount 로 자름). 틀리면 nil.
function AircraftWarning.parseLock(cfg: any, payload: any): number?
	if type(payload) ~= "table" or not isFinite(payload.Count) or payload.Count < 0 then
		return nil
	end
	local maxCount = numberOf(tableOf(cfg, "Lock", "Config.AircraftWarning"), "MaxCount", "Config.AircraftWarning.Lock")
	return math.min(math.floor(payload.Count), maxCount)
end

----------------------------------------------------------------------
-- 지형 접근(클라이언트): 어디를 읽을지 → 읽은 지면 높이로 위험 판단
----------------------------------------------------------------------

-- 이 기체에 지금 지형 검사를 해도 되는가. input = { FlightModel, Grounded: boolean?, Speed: number?, GearDown: boolean? }
--   종류가 켜져 있고 기종(Terrain.FlightModels)이 맞고, 지상이 아니고, 속력이 Terrain.MinSpeed 이상이고, 착륙장치를 직접 내린 착륙 접근이 아니어야 한다.
function AircraftWarning.terrainEligible(
	cfg: any,
	input: {
		FlightModel: string?,
		Grounded: boolean?,
		Speed: number?,
		GearDown: boolean?,
	}
): boolean
	if not AircraftWarning.appliesTo(cfg, AircraftWarning.Kind.TerrainPullUp, { FlightModel = input.FlightModel }) then
		return false
	end
	local terrain = tableOf(cfg, "Terrain", "Config.AircraftWarning")
	if input.Grounded == true then
		return false
	end
	if
		not isFinite(input.Speed)
		or (input.Speed :: number) < numberOf(terrain, "MinSpeed", "Config.AircraftWarning.Terrain")
	then
		return false
	end
	if terrain.InhibitWhenGearDown == true and input.GearDown == true then
		return false
	end
	return true
end

-- 지면 높이를 읽을 지점들: 지금 위치(T = 0)와 속도 벡터대로 SampleStep 간격으로 LookAheadSeconds 앞까지의 예상 위치. 예상 거리가 MaxLookAheadStuds 를 넘는 지점은 뺀다.
-- 위치·속도가 이상하면 빈 목록. Y 는 기체 중심의 예상 높이다.
function AircraftWarning.terrainSamples(cfg: any, position: Vec3, velocity: Vec3): { Sample }
	local samples: { Sample } = {}
	if not isVec(position) or not isVec(velocity) then
		return samples
	end
	local terrain = tableOf(cfg, "Terrain", "Config.AircraftWarning")
	local lookAhead = numberOf(terrain, "LookAheadSeconds", "Config.AircraftWarning.Terrain")
	local step = numberOf(terrain, "SampleStep", "Config.AircraftWarning.Terrain")
	local maxDistance = numberOf(terrain, "MaxLookAheadStuds", "Config.AircraftWarning.Terrain")
	if step <= 0 then
		error("Config.AircraftWarning.Terrain.SampleStep 은 0 보다 커야 한다", 2)
	end
	local speed = math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y + velocity.z * velocity.z)
	table.insert(samples, { T = 0, X = position.x, Y = position.y, Z = position.z })
	local index = 1
	while index * step <= lookAhead + 1e-9 do
		local t = index * step
		if speed * t > maxDistance then
			break
		end
		table.insert(
			samples,
			{ T = t, X = position.x + velocity.x * t, Y = position.y + velocity.y * t, Z = position.z + velocity.z * t }
		)
		index += 1
	end
	return samples
end

-- 지면 높이를 레이로 읽을 때의 범위. 시작 높이(TopY) = 고도 기준면 GroundY + 비행 최고 고도 + RayTopMargin(비행 한계보다 위에서 쏴야 시작점이 지형 속에 묻히지 않는다),
-- 바닥(FloorY) = GroundY + 비행 최저 고도(Altitude.MinHeight — 이 아래로는 서버가 어차피 위반으로 멈춘다. 레이가 못 맞춘 곳(스트리밍 밖·바다)은 이 높이를 지면으로 본다), 길이 = TopY - FloorY + RayBottomMargin.
function AircraftWarning.rayExtent(
	cfg: any,
	altitude: any,
	groundY: number
): { TopY: number, FloorY: number, Length: number }
	local terrain = tableOf(cfg, "Terrain", "Config.AircraftWarning")
	local maxHeight = numberOf(altitude, "MaxHeight", "Config.Aircraft.Altitude")
	local minHeight = numberOf(altitude, "MinHeight", "Config.Aircraft.Altitude")
	if not isFinite(groundY) then
		error("rayExtent: groundY 는 유한한 숫자여야 한다", 2)
	end
	local topY = groundY + maxHeight + numberOf(terrain, "RayTopMargin", "Config.AircraftWarning.Terrain")
	local floorY = groundY + minHeight
	return {
		TopY = topY,
		FloorY = floorY,
		Length = topY - floorY + numberOf(terrain, "RayBottomMargin", "Config.AircraftWarning.Terrain"),
	}
end

-- 읽은 지면 높이로 위험을 판단한다. input = { HalfHeight: 기체 몸체 반높이, FloorY: rayExtent 의 바닥, Samples: { { T, Y(예상 중심 높이), Ground(읽은 지면 높이, 못 읽었으면 nil) } } }(T 오름차순, 첫 줄이 T = 0).
--   지면 높이 = max(읽은 값, FloorY). 여유 = (예상 중심 높이 - HalfHeight) - 지면 높이.
--   지금 여유가 GroundedClearance 이하면 이착륙·활주로 보고 위험 없음. 그 뒤 첫 예상 지점 중 여유 < MinClearance 이고 여유 < 지금 여유 - MinClosure 인 것이 있으면 위험(그 T 가 충돌 예상 시간).
export type ThreatInput = { HalfHeight: number, FloorY: number, Samples: { GroundSample } }
export type Threat = { Threat: boolean, TimeToImpact: number?, ClearanceNow: number? }

function AircraftWarning.terrainThreat(cfg: any, input: ThreatInput): Threat
	local terrain = tableOf(cfg, "Terrain", "Config.AircraftWarning")
	local minClearance = numberOf(terrain, "MinClearance", "Config.AircraftWarning.Terrain")
	local minClosure = numberOf(terrain, "MinClosure", "Config.AircraftWarning.Terrain")
	local grounded = numberOf(terrain, "GroundedClearance", "Config.AircraftWarning.Terrain")
	local samples = input.Samples
	local first = samples[1]
	if first == nil or not isFinite(input.HalfHeight) or not isFinite(input.FloorY) or not isFinite(first.Y) then
		return { Threat = false, TimeToImpact = nil, ClearanceNow = nil }
	end
	local function clearanceOf(sample: GroundSample): number?
		if not isFinite(sample.Y) then
			return nil
		end
		local ground = if isFinite(sample.Ground) then math.max(sample.Ground :: number, input.FloorY) else input.FloorY
		return (sample.Y - input.HalfHeight) - ground
	end
	local now = clearanceOf(first) :: number
	if now <= grounded then
		return { Threat = false, TimeToImpact = nil, ClearanceNow = now }
	end
	for index = 2, #samples do
		local sample = samples[index]
		local clearance = clearanceOf(sample)
		if clearance ~= nil and clearance < minClearance and clearance < now - minClosure then
			return { Threat = true, TimeToImpact = sample.T, ClearanceNow = now }
		end
	end
	return { Threat = false, TimeToImpact = nil, ClearanceNow = now }
end

return AircraftWarning
