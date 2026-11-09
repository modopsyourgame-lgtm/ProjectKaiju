--!strict
-- [순수] 플레이어 한 명의 스폰 상태 기계. 불변 값: 모든 함수는 새 State 를 돌려주고 입력을 바꾸지 않는다.
-- 계약: docs/stages/stage-1.md §3.4. SpawnService 가 Roblox 사건(진영 변경, 사망, 생성 완료)을 이 함수들로 번역한다.
--
-- 단계(Phase):
--   Unselected  진영 미선택(접속 직후, 또는 이탈)
--   Joining     최초 선택 후 첫 스폰 대기(FirstSpawnDelay)
--   Switching   진영 전환 후 새 진영 스폰 대기(SwitchDelay). 사망 중에 전환했다면 남은 부활 시각이 하한이라서 이어받는다(D-012)
--   Dead        사망 후 부활 대기(RespawnCooldown) — 생성 실패 후 재시도 대기에도 쓴다
--   Spawning    스폰 진행 중(캐릭터 생성은 yield 가 있어서 중간에 상태가 바뀔 수 있다)
--   Alive       살아 있는 캐릭터가 있다
-- Gen(세대): 상태가 바뀔 때마다 증가. 지연된 사건(생성 완료, 사망 알림)이 낡은 세대면 무시하기 위한 값.
--
-- 상태 전이:
--   Unselected --선택(최초)--> Joining --(SpawnAt 도달, beginSpawn)--> Spawning --completeSpawn--> Alive
--   Alive --사망(onDeath)--> Dead --(SpawnAt 도달, beginSpawn)--> Spawning
--   Alive/Dead/Spawning/Joining/Switching --진영 전환--> Switching --(SpawnAt 도달, beginSpawn)--> Spawning
--     (Dead/Switching 에서 전환하면 SpawnAt = max(기존 SpawnAt, 지금 + SwitchDelay): 사망 중 거듭 전환해도 쿨타임이 줄지 않는다)
--   Spawning --failSpawn--> Dead(재시도 대기)
--   임의 --이탈(newFaction = nil)--> Unselected
--
-- Gen 사용법: beginSpawn 이 돌려준 State 의 Gen 을 doSpawn 이 기억했다가 completeSpawn/failSpawn 과 캐릭터 Died
-- 핸들러(onDeath)에 넘긴다. 그 사이에 진영 전환·이탈·재시도가 있었다면 Gen 이 달라서 nil 이 돌아온다(= 낡은 사건).

local SpawnFlow = {}

export type Phase = "Unselected" | "Joining" | "Switching" | "Dead" | "Spawning" | "Alive"

export type State = {
	Faction: string?, -- 확정된 진영(자리를 차지한 진영). Unselected 에서만 nil
	Phase: Phase,
	SpawnAt: number, -- 대기 단계에서 스폰 가능 시각(서버 시간). 그 외 0
	Gen: number,
}

-- Config.Faction 에서 쓰는 키
export type Config = {
	RespawnCooldown: number,
	SwitchDelay: number,
	FirstSpawnDelay: number,
	SpawnRetryDelay: number,
}

export type Effects = { RemoveCharacter: boolean } -- 진영 변경이 호출자에게 요구하는 부수 효과

-- Phase 값 상수(문자열은 Names.Attr.SpawnPhase Attribute 로 복제된다)
SpawnFlow.Phase = {
	Unselected = "Unselected",
	Joining = "Joining",
	Switching = "Switching",
	Dead = "Dead",
	Spawning = "Spawning",
	Alive = "Alive",
}

-- 모든 전이가 State 를 만드는 유일한 곳. 항상 새 테이블이라서 입력 State 를 공유하거나 바꾸는 일이 없다.
local function make(faction: string?, phase: Phase, spawnAt: number, gen: number): State
	return { Faction = faction, Phase = phase, SpawnAt = spawnAt, Gen = gen }
end

-- 접속 직후 상태: { Faction = nil, Phase = "Unselected", SpawnAt = 0, Gen = 0 }
function SpawnFlow.new(): State
	return make(nil, "Unselected", 0, 0)
end

-- 진영이 확정/변경/이탈했다(FactionChanged). newFaction 이 nil 이면 이탈(Unselected, RemoveCharacter).
--  - state.Faction == newFaction 이면 아무것도 바꾸지 않는다(같은 State 값, 효과 없음)
--  - 최초(state.Faction == nil): Joining, SpawnAt = now + FirstSpawnDelay
--  - 전환: Switching, SpawnAt = now + SwitchDelay. 단 Dead 또는 Switching(사망 중 전환한 뒤 대기 중)이었다면
--    max(기존 SpawnAt, now + SwitchDelay) — 사망 중 몇 번을 전환해도 남은 부활 시각보다 일찍 스폰하지 못한다 (D-012)
--  - 바뀌면 Gen + 1, 전환/이탈이면 RemoveCharacter = true (살아 있든 죽어 있든 현재 캐릭터를 제거)
function SpawnFlow.onFactionChanged(cfg: Config, state: State, newFaction: string?, now: number): (State, Effects)
	-- 같은 진영(또는 미선택에서 또 미선택)은 사건이 아니다. 같은 State 를 그대로 돌려줘서 Gen 이 오르지 않는다.
	if newFaction == state.Faction then
		return state, { RemoveCharacter = false }
	end

	-- 이탈: 진행 중이던 생성·사망 사건이 모두 낡은 것이 되도록 Gen 을 올리고, 캐릭터를 치운다.
	if newFaction == nil then
		return make(nil, "Unselected", 0, state.Gen + 1), { RemoveCharacter = true }
	end

	-- 최초 선택: 아직 캐릭터가 없으므로 치울 것이 없다. 대기 시간(기본 0)이 지나면 곧바로 스폰한다.
	if state.Faction == nil then
		return make(newFaction, "Joining", now + cfg.FirstSpawnDelay, state.Gen + 1), { RemoveCharacter = false }
	end

	-- 전환: 사망이 아니라 제거이므로 부활 쿨타임(RespawnCooldown)이 아니라 전환 대기(SwitchDelay)를 쓴다(D-013).
	-- 사망 중에 전환해도 남은 부활 시간보다 일찍 스폰하지는 못한다 — 전환으로 쿨타임을 줄이는 악용 방지(D-012).
	-- 남은 시각을 이어받는 단계는 Dead 뿐 아니라 Switching 도 있다: 사망 중 첫 전환의 결과가 Switching 이라서, 그 대기 중에
	-- 다시 전환할 때 now + SwitchDelay 로 덮어쓰면 전환 두 번으로 부활 쿨타임이 사라진다(SwitchDelay 가 쿨타임보다 짧거나 0 일 때).
	-- Alive 에서 온 Switching 은 SpawnAt 이 이전 전환 시각 + SwitchDelay 라서 max 가 지금 + SwitchDelay 와 같다(영향 없음).
	-- Joining(최초 선택 대기)·Spawning(쿨타임을 이미 채우고 시작)·Alive 에는 이어받을 부활 시각이 없다.
	local spawnAt = now + cfg.SwitchDelay
	if state.Phase == "Dead" or state.Phase == "Switching" then
		spawnAt = math.max(state.SpawnAt, spawnAt)
	end
	return make(newFaction, "Switching", spawnAt, state.Gen + 1), { RemoveCharacter = true }
end

-- 대기 단계(Joining/Switching/Dead)인가
function SpawnFlow.isWaiting(state: State): boolean
	local phase = state.Phase
	return phase == "Joining" or phase == "Switching" or phase == "Dead"
end

-- 대기 단계이고 now >= SpawnAt 인가(RespawnTimer.isReady 와 같은 판정: 경계 시각 포함)
function SpawnFlow.isReady(state: State, now: number): boolean
	return SpawnFlow.isWaiting(state) and now >= state.SpawnAt
end

-- 준비되었으면 Spawning 으로(SpawnAt = 0, Gen + 1). 준비되지 않았으면 nil
-- 결과 State 는 더 이상 대기 단계가 아니므로 같은 대기에서 beginSpawn 이 두 번 성공하는 일은 없다.
function SpawnFlow.beginSpawn(state: State, now: number): State?
	if not SpawnFlow.isReady(state, now) then
		return nil
	end
	return make(state.Faction, "Spawning", 0, state.Gen + 1)
end

-- 캐릭터 생성이 끝났다. Spawning 이고 Gen 이 같을 때만 Alive 로. 아니면 nil(= 낡은 결과이므로 캐릭터를 버려야 한다)
-- Gen 은 올리지 않는다: doSpawn 이 기억한 Gen 으로 이어서 Died 핸들러(onDeath)가 같은 세대임을 확인한다.
function SpawnFlow.completeSpawn(state: State, gen: number): State?
	if state.Phase ~= "Spawning" or state.Gen ~= gen then
		return nil
	end
	return make(state.Faction, "Alive", 0, state.Gen)
end

-- 캐릭터 생성이 실패했다. Spawning 이고 Gen 이 같을 때만 Dead, SpawnAt = now + SpawnRetryDelay(Gen + 1). 아니면 nil
function SpawnFlow.failSpawn(cfg: Config, state: State, gen: number, now: number): State?
	if state.Phase ~= "Spawning" or state.Gen ~= gen then
		return nil
	end
	return make(state.Faction, "Dead", now + cfg.SpawnRetryDelay, state.Gen + 1)
end

-- 캐릭터가 죽었다(또는 예기치 않게 사라졌다). Alive 이고 Gen 이 같을 때만 Dead, SpawnAt = now + RespawnCooldown(Gen + 1).
-- 그 외(이미 전환으로 제거됨 등)는 nil = 무시. 사망 페널티는 없다.
function SpawnFlow.onDeath(cfg: Config, state: State, gen: number, now: number): State?
	if state.Phase ~= "Alive" or state.Gen ~= gen then
		return nil
	end
	return make(state.Faction, "Dead", now + cfg.RespawnCooldown, state.Gen + 1)
end

return SpawnFlow
