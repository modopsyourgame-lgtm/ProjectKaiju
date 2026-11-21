--!strict
-- [순수] 공중 표적 고정 규칙(D-400). Roblox 를 쓰지 않는다(require·전역 API 없음). 모든 수치는 Config.AirLock(임시값).
-- 사용하는 곳: 서버 Services/AirLockService(조종사마다 한 걸음씩 계산해 고정 상태를 정한다). 표적 후보(적 항공기·항공형 괴수)·피아·생존은 호출한 쪽이 이미 걸러서 넘긴다(기존 피아 규칙 RelationService.canDamage).
--
-- 규칙: 전투기가 공중 표적 유도탄을 고른(Selected) 동안, 기수(Forward) 방향에서 ConeHalfAngle 이내이고 Range 이내인 후보가 LockSeconds 동안 계속 머물면 고정된다.
--   · 후보가 여럿이면 기수와 이루는 각이 가장 작은 것(같으면 가까운 것, 그래도 같으면 Id 사전순)을 새 표적으로 잡는다. 이미 잡은 표적이 있으면 더 좋은 후보가 나타나도 바꾸지 않는다(깜박임 방지) — 잡은 표적이 사라지거나 놓쳐야 바뀐다.
--   · 고정 중(Acquiring)에는 ConeHalfAngle·Range 안이어야 하고, 이미 고정된(Locked) 표적은 더 넓은 KeepConeHalfAngle·KeepRange 안이면 유지한다(고정을 얻은 뒤 조종이 흔들려도 놓치지 않게).
--   · 표적이 조건을 벗어나면 LossGraceSeconds 동안은 상태를 유지하고(그 안에 돌아오면 이어 간다), 넘으면 놓는다(처음부터). 표적이 후보 목록에서 사라지면(죽음·내림·진영 변경) 바로 놓는다.
--   · Selected 가 아니거나 Enabled 가 아니거나 시각·위치·기수 방향이 비정상(NaN·길이 0)이면 모두 놓는다. 경계는 포함이고 부동소수 오차 1e-9 를 허용한다.
--
-- ■ newState() → State = { TargetId = nil, Since = 0, Locked = false, LostAt = nil }.
-- ■ geometry(origin, forward, position) → (각도(도), 거리) | nil: origin 에서 position 까지의 방향이 forward 와 이루는 각(0~180)과 거리. 입력이 비정상이거나 거리가 0 이면 nil.
-- ■ eligible(cfg, origin, forward, candidate, keep) → boolean: keep 이면 Keep* 한계, 아니면 Range·ConeHalfAngle 한계(경계 포함).
-- ■ hud(cfg, input) → { Visible, Kind = "Searching" | "Acquiring" | "Locked", Percent(0~99, Acquiring 만), Marker(표적 위 사각 표시를 그릴지) }: 클라이언트 화면의 한 줄 안내·표시를 정한다.
--     input = { Selected, Phase?, Since?, LockSeconds?, ReceivedAt?, Now }. 선택하지 않았으면 안 보인다. 서버 알림이 없거나 Ui.ExpireSeconds 넘게 오래됐으면 "탐색 중".
-- ■ step(cfg, state, input) → (새 상태, 결과). input = { Now, Selected, Origin, Forward, Candidates = { { Id, Position } } }.
--     결과 = { Phase = "None" | "Acquiring" | "Locked", TargetId, Progress(0~1, Locked 는 1), Changed(Phase 나 TargetId 가 이전 상태와 다르다), Lost(이번에 놓았다) }.
--   상태는 바뀌지 않고 새 표를 돌려준다. 시각(Now)은 호출한 쪽이 같은 시계로 넣는다.

local AirLock = {}

export type Vec3 = { x: number, y: number, z: number }
export type Candidate = { Id: any, Position: Vec3 }
export type State = { TargetId: any?, Since: number, Locked: boolean, LostAt: number? }
export type Input = {
	Now: number,
	Selected: boolean,
	Origin: Vec3,
	Forward: Vec3,
	Candidates: { Candidate },
}
export type Result = { Phase: string, TargetId: any?, Progress: number, Changed: boolean, Lost: boolean }

AirLock.Phase = { None = "None", Acquiring = "Acquiring", Locked = "Locked" }

local EPSILON = 1e-9

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isVec(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

local function numberOf(cfg: any, key: string): number
	local value = if type(cfg) == "table" then cfg[key] else nil
	assert(isFinite(value), "AirLock: Config.AirLock." .. key .. " 는 유한한 숫자여야 한다")
	return value
end

-- D-401: 무기별 고정 조건. 기본 표(Config.AirLock)를 복사하고, 무기 설정의 AirLock 표(override)에 있는 고정 조건 칸만 덮어쓴 새 표를 돌려준다(덮어쓰는 칸은 유한한 숫자일 때만).
-- 전투기 무기는 덮어쓰는 칸이 없어 기본 표와 같고, 지상 발사차 무기(VWpn_SurfaceToAir_T1)는 고정 거리·유지 거리 등을 자기 값으로 쓴다.
AirLock.OverrideKeys = { "Range", "KeepRange", "ConeHalfAngle", "KeepConeHalfAngle", "LockSeconds", "LossGraceSeconds" }

function AirLock.configFor(base: any, override: any): any
	local merged = table.clone(base)
	if type(override) == "table" then
		for _, key in AirLock.OverrideKeys do
			local value = override[key]
			if isFinite(value) then
				merged[key] = value
			end
		end
	end
	return merged
end

function AirLock.newState(): State
	return { TargetId = nil, Since = 0, Locked = false, LostAt = nil }
end

function AirLock.geometry(origin: Vec3, forward: Vec3, position: Vec3): (number?, number?)
	if not isVec(origin) or not isVec(forward) or not isVec(position) then
		return nil, nil
	end
	local fx, fy, fz = forward.x, forward.y, forward.z
	local flen = math.sqrt(fx * fx + fy * fy + fz * fz)
	local dx, dy, dz = position.x - origin.x, position.y - origin.y, position.z - origin.z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
	if flen < EPSILON or distance < EPSILON then
		return nil, nil
	end
	local cosine = (fx * dx + fy * dy + fz * dz) / (flen * distance)
	return math.deg(math.acos(math.clamp(cosine, -1, 1))), distance
end

function AirLock.eligible(cfg: any, origin: Vec3, forward: Vec3, candidate: Candidate, keep: boolean): boolean
	local angle, distance = AirLock.geometry(origin, forward, candidate.Position)
	if angle == nil or distance == nil then
		return false
	end
	local range = numberOf(cfg, if keep then "KeepRange" else "Range")
	local cone = numberOf(cfg, if keep then "KeepConeHalfAngle" else "ConeHalfAngle")
	return distance <= range + EPSILON and angle <= cone + EPSILON
end

local function copyState(state: State): State
	return { TargetId = state.TargetId, Since = state.Since, Locked = state.Locked, LostAt = state.LostAt }
end

local function phaseOf(state: State): string
	if state.TargetId == nil then
		return AirLock.Phase.None
	end
	return if state.Locked then AirLock.Phase.Locked else AirLock.Phase.Acquiring
end

local function resultOf(cfg: any, state: State, now: number, previous: State, lost: boolean): Result
	local phase = phaseOf(state)
	local progress = 0
	if phase == AirLock.Phase.Locked then
		progress = 1
	elseif phase == AirLock.Phase.Acquiring then
		local seconds = numberOf(cfg, "LockSeconds")
		progress = if seconds <= 0 then 1 else math.clamp((now - state.Since) / seconds, 0, 1)
	end
	return {
		Phase = phase,
		TargetId = state.TargetId,
		Progress = progress,
		Changed = phase ~= phaseOf(previous) or state.TargetId ~= previous.TargetId,
		Lost = lost,
	}
end

export type HudInput = {
	Selected: boolean,
	Phase: string?,
	Since: number?,
	LockSeconds: number?,
	ReceivedAt: number?,
	Now: number,
}
export type Hud = { Visible: boolean, Kind: string, Percent: number, Marker: boolean }

AirLock.HudKind = { Searching = "Searching", Acquiring = "Acquiring", Locked = "Locked" }

function AirLock.hud(cfg: any, input: HudInput): Hud
	local hidden: Hud = { Visible = false, Kind = AirLock.HudKind.Searching, Percent = 0, Marker = false }
	if input.Selected ~= true or type(cfg) ~= "table" or cfg.Enabled ~= true or not isFinite(input.Now) then
		return hidden
	end
	local searching: Hud = { Visible = true, Kind = AirLock.HudKind.Searching, Percent = 0, Marker = false }
	local expire = numberOf(cfg.Ui, "ExpireSeconds")
	local phase, receivedAt = input.Phase, input.ReceivedAt
	if
		phase == nil
		or phase == AirLock.Phase.None
		or not isFinite(receivedAt)
		or input.Now - (receivedAt :: number) > expire
	then
		return searching
	end
	if phase == AirLock.Phase.Locked then
		return { Visible = true, Kind = AirLock.HudKind.Locked, Percent = 100, Marker = true }
	end
	if phase ~= AirLock.Phase.Acquiring then
		return searching
	end
	local seconds, since = input.LockSeconds, input.Since
	local fraction = 0
	if isFinite(seconds) and isFinite(since) and (seconds :: number) > 0 then
		fraction = math.clamp((input.Now - (since :: number)) / (seconds :: number), 0, 1)
	end
	return {
		Visible = true,
		Kind = AirLock.HudKind.Acquiring,
		Percent = math.min(99, math.floor(fraction * 100)), -- 100 은 "고정됨"이 알려진 뒤에만
		Marker = true,
	}
end

-- 이번 걸음의 고정 상태. 위 머리말의 규칙 그대로.
function AirLock.step(cfg: any, state: State, input: Input): (State, Result)
	local now = input.Now
	local nextState = copyState(state)
	local hadTarget = state.TargetId ~= nil
	if not isFinite(now) or type(cfg) ~= "table" or cfg.Enabled ~= true or input.Selected ~= true then
		nextState = AirLock.newState()
		return nextState, resultOf(cfg, nextState, 0, state, hadTarget)
	end
	local forward = input.Forward
	if
		not isVec(input.Origin)
		or not isVec(forward)
		or forward.x * forward.x + forward.y * forward.y + forward.z * forward.z < EPSILON
	then
		nextState = AirLock.newState()
		return nextState, resultOf(cfg, nextState, now, state, hadTarget)
	end

	local candidates = input.Candidates
	local current: Candidate? = nil
	if state.TargetId ~= nil then
		for _, candidate in candidates do
			if candidate.Id == state.TargetId then
				current = candidate
				break
			end
		end
	end

	local lost = false
	if state.TargetId ~= nil then
		if current == nil then
			nextState = AirLock.newState() -- 후보에서 사라졌다(죽음·내림·진영 변경): 바로 놓는다
			lost = true
		else
			local keep = state.Locked
			if AirLock.eligible(cfg, input.Origin, input.Forward, current, keep) then
				nextState.LostAt = nil
			else
				if nextState.LostAt == nil then
					nextState.LostAt = now
				end
				local grace = numberOf(cfg, "LossGraceSeconds")
				if now - (nextState.LostAt :: number) > grace then
					nextState = AirLock.newState()
					lost = true
				end
			end
		end
	end

	-- 잡은 표적이 없으면 가장 좋은 후보를 새로 잡는다(각도 → 거리 → Id 사전순)
	if nextState.TargetId == nil then
		local best: Candidate? = nil
		local bestAngle, bestDistance = math.huge, math.huge
		for _, candidate in candidates do
			if AirLock.eligible(cfg, input.Origin, input.Forward, candidate, false) then
				local angle, distance = AirLock.geometry(input.Origin, input.Forward, candidate.Position)
				if angle ~= nil and distance ~= nil then
					local better = angle < bestAngle - EPSILON
						or (math.abs(angle - bestAngle) <= EPSILON and distance < bestDistance - EPSILON)
						or (
							math.abs(angle - bestAngle) <= EPSILON
							and math.abs(distance - bestDistance) <= EPSILON
							and best ~= nil
							and tostring(candidate.Id) < tostring(best.Id)
						)
					if best == nil or better then
						best, bestAngle, bestDistance = candidate, angle, distance
					end
				end
			end
		end
		if best ~= nil then
			nextState = { TargetId = best.Id, Since = now, Locked = false, LostAt = nil }
		end
	end

	if nextState.TargetId ~= nil and not nextState.Locked then
		if now - nextState.Since >= numberOf(cfg, "LockSeconds") then
			nextState.Locked = true
		end
	end
	return nextState, resultOf(cfg, nextState, now, state, lost)
end

return AirLock
