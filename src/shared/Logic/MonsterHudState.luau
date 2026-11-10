--!strict
-- [순수] 괴수 공격 HUD 상태·배치(5a단계). 계약: docs/stages/stage-5a.md §3.5, 결정 D-115. 클라이언트 MonsterController·MonsterHudView 가 쓴다.
-- 하는 일: (1) 4단계 전투 HUD 를 괴수에게 숨기는 규칙 (2) 공격 쿨다운 표시·가능 여부 (3) 물 밖 경고 (4) 모바일 공격 버튼 배치(다른 HUD 와 점프 영역 회피) (5) 공격 이펙트 계획.
-- 문자열은 Config.Strings, 수치는 Config.Ui.MonsterHud·Config.Monster 를 인자로 받는다. 화면 크기는 "UIScale 적용 전 px". 서버 값은 표시용이다(공격 확정은 서버).

local MonsterHudState = {}

export type Rect = { x: number, y: number, w: number, h: number }
export type Vec3 = { x: number, y: number, z: number }

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 4단계 전투 HUD(조준선·탄약·무기 버튼)를 숨겨야 하는가 = faction == monsterFaction. 괴수는 무기가 없다.
function MonsterHudState.shouldHideCombatHud(faction: string?, monsterFaction: string): boolean
	return faction ~= nil and faction == monsterFaction
end

-- 쿨다운이 끝났는가. lastAttackAt == nil(공격한 적 없음)이면 true. now - lastAttackAt >= cooldown. cooldown 이 유한한 양수가 아니면 true(표시 오류로 공격이 막히지 않게; 서버가 판정한다).
function MonsterHudState.attackReady(now: number, lastAttackAt: number?, cooldown: number): boolean
	if lastAttackAt == nil or not isFinite(cooldown) or cooldown <= 0 then
		return true
	end
	return now - lastAttackAt >= cooldown
end

export type Input = {
	Faction: string?, -- 내 Player Attribute Faction
	MonsterFaction: string, -- Names.Faction.Monster
	Phase: string?, -- 내 Player Attribute SpawnPhase (SpawnFlow.Phase 값, 살아 있음 = "Alive")
	AlivePhase: string, -- SpawnFlow.Phase.Alive 값(인자로 받는다 — require 금지)
	HasMonsterBody: boolean, -- 내 캐릭터에 Attr.MonsterId 가 있다
	Now: number, -- 로컬에서 쓰는 서버 시각(workspace:GetServerTimeNow())
	LastAttackAt: number?, -- 로컬이 마지막으로 공격 요청을 보낸 시각(또는 서버 확정 시각)
	Cooldown: number?, -- 내 캐릭터 Attr.MonsterAttackCooldown(초). nil 이면 쿨다운 표시 없음
	OffWater: boolean?, -- 내 캐릭터 Attr.MonsterOffWater
	IsTouch: boolean, -- 터치 UI 판정(D-097 과 같은 식)
	Strings: any, -- Config.Strings
}
export type ViewModel = {
	Visible: boolean, -- Faction == MonsterFaction and Phase == AlivePhase and HasMonsterBody
	AttackEnabled: boolean, -- Visible and attackReady
	CooldownFraction: number, -- 0(준비됨)~1(방금 공격): 남은 시간 / Cooldown 을 0~1 로 자른 값. Cooldown 이 없으면 0
	CooldownVisible: boolean, -- Visible and CooldownFraction > 0
	TouchButtonVisible: boolean, -- Visible and IsTouch
	ButtonText: string, -- Strings.Monster.AttackButton
	WarningVisible: boolean, -- Visible and OffWater == true
	WarningText: string, -- Strings.Monster.OffWaterWarning
}
function MonsterHudState.compute(input: Input): ViewModel
	local strings: any = input.Strings.Monster
	local visible = input.Faction ~= nil
		and input.Faction == input.MonsterFaction
		and input.Phase == input.AlivePhase
		and input.HasMonsterBody
	local cooldown = input.Cooldown
	local fraction = 0
	if cooldown ~= nil and isFinite(cooldown) and cooldown > 0 and input.LastAttackAt ~= nil then
		local remaining = cooldown - (input.Now - input.LastAttackAt)
		fraction = math.clamp(remaining / cooldown, 0, 1)
	end
	return {
		Visible = visible,
		AttackEnabled = visible and MonsterHudState.attackReady(input.Now, input.LastAttackAt, cooldown or 0),
		CooldownFraction = fraction,
		CooldownVisible = visible and fraction > 0,
		TouchButtonVisible = visible and input.IsTouch,
		ButtonText = strings.AttackButton,
		WarningVisible = visible and input.OffWater == true,
		WarningText = strings.OffWaterWarning,
	}
end

local function overlapArea(a: Rect, b: Rect): number
	local width = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
	local height = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
	if width <= 0 or height <= 0 then
		return 0
	end
	return width * height
end

-- 격자 탐색 간격(px): 빈 자리를 찾는 배치 해상도(게임플레이 수치가 아니라 계산 정밀도)
local SCAN_STEP = 8

local function pairOf(ui: any, key: string): (number, number)
	local value = ui[key]
	if type(value) ~= "table" or not isFinite(value[1]) or not isFinite(value[2]) then
		error("MonsterHudState: Config.Ui.MonsterHud." .. key .. " 는 { 너비, 높이 } 여야 한다", 3)
	end
	return value[1], value[2]
end

local function numberOf(ui: any, key: string): number
	local value = ui[key]
	if not isFinite(value) then
		error("MonsterHudState: Config.Ui.MonsterHud." .. key .. " 는 숫자여야 한다", 3)
	end
	return value
end

-- 모바일 공격 버튼 영역. ui = Config.Ui.MonsterHud, jump = Roblox 점프 버튼 추정 영역 크기(Config.Ui.Combat.JumpReserve 를 호출자가 넘긴다), avoid = 겹치지 않을 다른 HUD 영역 목록(nil = 없음).
-- 기본 자리 = 점프 영역의 왼쪽(오른쪽 아래, 가장자리 TouchMargin, 점프와 TouchGap). 크기는 AttackButtonSize(높이 100 이상).
-- 기본 자리가 avoid 와 겹치면 점프 영역에 가까운 빈 자리를 격자로 찾아 덜 겹치는 자리를 쓴다. 결과는 항상 화면 안이고 점프 영역과 겹치지 않는다.
function MonsterHudState.attackButtonRect(
	ui: any,
	screen: { w: number, h: number },
	jump: { number },
	avoid: { Rect }?
): Rect
	local width, height = pairOf(ui, "AttackButtonSize")
	local margin = numberOf(ui, "TouchMargin")
	local gap = numberOf(ui, "TouchGap")
	local jumpRect: Rect = {
		x = screen.w - jump[1],
		y = screen.h - jump[2],
		w = jump[1],
		h = jump[2],
	}
	local maxX = math.max(0, screen.w - width)
	local maxY = math.max(0, screen.h - height)
	local default: Rect = {
		x = math.clamp(jumpRect.x - gap - width, 0, maxX),
		y = math.clamp(screen.h - margin - height, 0, maxY),
		w = width,
		h = height,
	}

	local function score(candidate: Rect): number
		local total = 0
		if avoid ~= nil then
			for _, blocker in avoid do
				total += overlapArea(candidate, blocker)
			end
		end
		return total
	end
	local bestScore = score(default)
	if bestScore <= 0 then
		return default
	end

	-- 기본 자리가 다른 HUD 와 겹친다: 점프 영역 중심에 가까운 순으로 격자를 훑어 겹침이 가장 적은 자리를 쓴다
	local jumpCenterX, jumpCenterY = jumpRect.x + jumpRect.w / 2, jumpRect.y + jumpRect.h / 2
	local function distanceOf(candidate: Rect): number
		local dx = candidate.x + width / 2 - jumpCenterX
		local dy = candidate.y + height / 2 - jumpCenterY
		return dx * dx + dy * dy
	end
	local best = default
	local bestDistance = distanceOf(default)
	local y = 0
	while y <= maxY + 1e-9 do
		local x = 0
		while x <= maxX + 1e-9 do
			local candidate: Rect = { x = x, y = y, w = width, h = height }
			if overlapArea(candidate, jumpRect) <= 0 then
				local candidateScore = score(candidate)
				local distance = distanceOf(candidate)
				if candidateScore < bestScore or (candidateScore == bestScore and distance < bestDistance) then
					best, bestScore, bestDistance = candidate, candidateScore, distance
				end
			end
			x += SCAN_STEP
		end
		y += SCAN_STEP
	end
	return best
end

-- 물 밖 경고 알약 영역. ui = Config.Ui.MonsterHud(WarningSize · WarningAnchorY · WarningGap), screen = 화면 크기, avoid = 겹치면 안 되는 위쪽 가운데 HUD 영역들(진영 변경 버튼·카운트다운·괴수 선택 버튼. nil = 없음).
-- 가로는 가운데(좁은 화면에서는 너비를 화면에 맞춘다). 세로 시작점 = 화면 높이 × WarningAnchorY − 높이 / 2 (알약 중심이 WarningAnchorY).
-- 그 자리가 avoid 와 세로·가로로 겹치면 겹친 영역 바로 아래(WarningGap 간격)로 밀어낸다(밀린 뒤 다른 영역과 또 겹치면 다시 민다). 결과는 항상 화면 안(아래로 더 못 밀면 화면 아래 끝).
function MonsterHudState.warningRect(ui: any, screen: { w: number, h: number }, avoid: { Rect }?): Rect
	local warnWidth, warnHeight = pairOf(ui, "WarningSize")
	local width = math.max(0, math.min(warnWidth, screen.w))
	local x = (screen.w - width) / 2
	local gap = math.max(0, numberOf(ui, "WarningGap"))
	local y = screen.h * numberOf(ui, "WarningAnchorY") - warnHeight / 2

	if avoid ~= nil then
		-- 밀려 내려갈 때마다 y 는 커지기만 하므로 영역 수만큼만 되풀이하면 끝난다
		for _ = 1, #avoid do
			local moved = false
			for _, blocker in avoid do
				local overlapsX = x < blocker.x + blocker.w and blocker.x < x + width
				local overlapsY = y < blocker.y + blocker.h and blocker.y < y + warnHeight
				if overlapsX and overlapsY then
					y = blocker.y + blocker.h + gap
					moved = true
				end
			end
			if not moved then
				break
			end
		end
	end

	y = math.max(0, math.min(y, screen.h - warnHeight))
	return { x = x, y = y, w = width, h = warnHeight }
end

-- 공격 이펙트 계획. 괴수 루트 위치·수평 공격 방향(단위)·서식지로 { Position = 루트 위치, Radius = Config.Monster.Melee.Range × Habitat[서식지].AttackRange, Yaw = 방향을 바라보는 각도(도) = deg(atan2(-dx, -dz)) — CFrame.Angles(0, rad(Yaw), 0) 가 -Z(앞)를 그 방향으로 돌린다 }.
-- 모르는 서식지는 배율 1.0. 방향이 0 벡터면 Yaw 0.
function MonsterHudState.attackFx(
	monsterConfig: any,
	habitat: string,
	origin: Vec3,
	direction: Vec3
): { Position: Vec3, Radius: number, Yaw: number }
	local row = monsterConfig.Habitat[habitat]
	local multiplier = if type(row) == "table" and isFinite(row.AttackRange) then row.AttackRange else 1
	local dx, dz = direction.x, direction.z
	local yaw = 0
	if isFinite(dx) and isFinite(dz) and (dx ~= 0 or dz ~= 0) then
		yaw = math.deg(math.atan2(-dx, -dz))
	end
	return {
		Position = { x = origin.x, y = origin.y, z = origin.z },
		Radius = monsterConfig.Melee.Range * multiplier,
		Yaw = yaw,
	}
end

return MonsterHudState
