--!strict
-- [순수] 진영 인원 상한·집계·선택 판정. 계약: docs/stages/stage-1.md §3.1
-- 의존성(진영 레지스트리, 설정, 최대 인원)은 전부 인자로 받는다. require 금지, Roblox 전역 금지.
-- 잘못된 외부 입력(진영 문자열 등)은 오류를 던지지 않고 결과 코드/false 로 돌려준다.
-- error 는 레지스트리 누락 같은 내부 불변식 위반에만 쓴다(정적 데이터라서 stage1_consistency.spec 가 먼저 잡는다).

local FactionRules = {}

-- Data/Factions 의 모양
export type Registry = {
	List: { string },
	Info: { [string]: { Group: string, SpawnPadAssetId: string } },
}

-- 판정에 필요한 설정 묶음. Config: Config.Faction 섹션, MaxPlayers: Config.Game.MaxPlayers
export type Env = {
	Registry: Registry,
	Config: { MonsterCap: number },
	MaxPlayers: number,
}

export type Counts = { [string]: number } -- 진영 → 현재 인원
export type Caps = { [string]: number } -- 진영 → 상한
export type Entry = { Count: number, Cap: number, Full: boolean }
export type Summary = { [string]: Entry }

-- 선택 판정 결과. Kind 는 Ok 일 때만 있다("Initial" = 최초 선택, "Switch" = 진영 변경)
export type Decision = { Ok: boolean, Code: string, Kind: string? }

-- 판정 코드(= Config.Strings.SelectResult 의 키). 클라이언트도 같은 값을 받는다.
FactionRules.Code = {
	Ok = "Ok",
	Invalid = "Invalid", -- 알 수 없는 진영 값
	Same = "Same", -- 이미 그 진영(무시)
	Full = "Full", -- 상한에 도달
}

FactionRules.Kind = {
	Initial = "Initial",
	Switch = "Switch",
}

-- Data/Factions.Info[진영].Group 값. 상한 계산이 그룹 단위라서 로직과 데이터가 같은 문자열을 쓴다.
FactionRules.Group = {
	Monster = "Monster", -- 상한 = 괴수 상한(Config.Faction.MonsterCap)
	Human = "Human", -- 상한 = 괴수 상한을 뺀 나머지 인원을 인간 진영 수로 나눈 몫(내림)
}

-- value 가 registry.List 에 있는 진영 식별자인가(문자열이 아니면 false)
function FactionRules.isFaction(registry: Registry, value: any): boolean
	if type(value) ~= "string" then
		return false
	end
	return table.find(registry.List, value) ~= nil
end

-- 진영별 상한. 괴수 그룹 = clamp(MonsterCap, 0, MaxPlayers), 인간 그룹 = max(0, floor((MaxPlayers - 괴수상한) / 인간 진영 수)). D-010
-- 결과 키는 registry.List 전부. 나누어떨어지지 않는 나머지 자리는 쓰지 않는다(내림).
function FactionRules.caps(env: Env): Caps
	local registry = env.Registry
	-- 설정 실수(음수)로 math.clamp 의 "min <= max" 조건이 깨져 오류가 나지 않게 최대 인원은 0 이상으로 본다
	local maxPlayers = math.max(0, env.MaxPlayers)
	local monsterCap = math.clamp(env.Config.MonsterCap, 0, maxPlayers)

	local humanFactionCount = 0
	for _, info in registry.Info do
		if info.Group == FactionRules.Group.Human then
			humanFactionCount += 1
		end
	end

	-- 인간 진영이 하나도 없으면 나눌 대상이 없다(0 으로 나누지 않고 인간 상한도 만들지 않는다)
	local humanCap = 0
	if humanFactionCount > 0 then
		humanCap = math.max(0, math.floor((maxPlayers - monsterCap) / humanFactionCount))
	end

	local caps: Caps = {}
	for _, faction in registry.List do
		local info = registry.Info[faction]
		if info == nil then
			error(string.format("FactionRules.caps: Registry.Info 에 진영 '%s' 가 없다", faction), 2)
		end
		if info.Group == FactionRules.Group.Monster then
			caps[faction] = monsterCap
		elseif info.Group == FactionRules.Group.Human then
			caps[faction] = humanCap
		else
			error(
				string.format(
					"FactionRules.caps: 진영 '%s' 의 Group '%s' 을 알 수 없다",
					faction,
					tostring(info.Group)
				),
				2
			)
		end
	end
	return caps
end

-- 모든 진영이 0 인 집계(호출할 때마다 새 테이블)
function FactionRules.emptyCounts(registry: Registry): Counts
	local counts: Counts = {}
	for _, faction in registry.List do
		counts[faction] = 0
	end
	return counts
end

-- assignments(키 = 플레이어 등 임의, 값 = 진영) 에서 진영별 인원을 센다. 레지스트리에 없는 값은 무시한다.
-- 결과 키는 항상 registry.List 전부(0 포함)라서 호출자가 nil 검사를 하지 않아도 된다.
function FactionRules.tally(registry: Registry, assignments: { [any]: any }): Counts
	local counts = FactionRules.emptyCounts(registry)
	for _, faction in assignments do
		-- counts 의 키가 곧 registry.List 이므로 "키가 있다" = "알려진 진영이다"
		if type(faction) == "string" and counts[faction] ~= nil then
			counts[faction] += 1
		end
	end
	return counts
end

-- 진영별 { Count, Cap, Full }. 키는 registry.List 전부. Full = Count >= Cap
-- counts/caps 에 항목이 없으면 0 으로 본다(상한 0 = 자리가 없으므로 비어 있어도 Full).
function FactionRules.summarize(registry: Registry, caps: Caps, counts: Counts): Summary
	local summary: Summary = {}
	for _, faction in registry.List do
		local count = counts[faction] or 0
		local cap = caps[faction] or 0
		summary[faction] = { Count = count, Cap = cap, Full = count >= cap }
	end
	return summary
end

-- 그 진영에 자리가 남았는가(Count < Cap). 상한이 없는(알 수 없는) 진영이면 false
function FactionRules.canJoin(caps: Caps, counts: Counts, faction: string): boolean
	local cap = caps[faction]
	if cap == nil then
		return false
	end
	return (counts[faction] or 0) < cap
end

-- 선택/전환 요청 판정. counts 에는 요청자 본인의 현재 자리(current)가 이미 포함되어 있다.
-- 순서: 알 수 없는 값 → Invalid / current 와 같음 → Same / 자리 없음 → Full / 그 외 Ok(Kind = current 가 nil 이면 Initial, 아니면 Switch)
-- 목표 진영은 항상 current 와 다르므로 counts 에서 본인 자리를 따로 빼지 않아도 결과가 같다.
-- Same 이 Full 보다 먼저라서, 자기 진영이 가득 차 있어도 같은 진영 재선택은 Full 이 아니라 Same(무시)이다.
function FactionRules.decideSelection(
	registry: Registry,
	caps: Caps,
	counts: Counts,
	current: string?,
	requested: any
): Decision
	if not FactionRules.isFaction(registry, requested) then
		return { Ok = false, Code = FactionRules.Code.Invalid }
	end
	if requested == current then
		return { Ok = false, Code = FactionRules.Code.Same }
	end
	if not FactionRules.canJoin(caps, counts, requested) then
		return { Ok = false, Code = FactionRules.Code.Full }
	end
	return {
		Ok = true,
		Code = FactionRules.Code.Ok,
		Kind = if current == nil then FactionRules.Kind.Initial else FactionRules.Kind.Switch,
	}
end

return FactionRules
