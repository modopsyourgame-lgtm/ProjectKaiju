--!strict
-- [순수] 전차·자주포 포신 방향 표시와 자유 시점 규칙(D-393). Roblox 를 쓰지 않는다(require·전역 API 없음). 화면 좌표는 { x, y } 표, 월드 점·방향은 호출한 쪽이 정한 값(Vector3 도 그대로 통과).
-- 사용하는 곳: Controllers/VehicleWeaponController(입력·레이캐스트·화면 투영) → 이 모듈(판단) → Ui/GunReticleView(그리기). 모든 수치는 Config.GunReticle(임시값).
--
-- 화면 구성(World of Tanks 식 두 원):
--   큰 원 = 카메라 조준 방향(조준 좌표 = Target). 작은 원 = 포신이 지금 실제로 향한 곳(Barrel). 작은 원이 큰 원에서 AlignTolerance px 이내이면 겹친 것 = 조준 완료(Aligned).
--   포신이 회전·고저 한도에 걸려 더 못 돌면(요청한 조준이 한계로 잘렸고 포신이 그 한계 방향에 닿음) 작은 원이 한계 색(Limited). 조준 완료보다 한계가 우선한다(목표에 닿을 수 없으므로).
--   작은 원이 화면 밖(카메라 뒤 포함)이면 가장자리 안쪽(EdgeMargin)에 붙이고 조준 완료로 보지 않는다.
-- 포신이 향한 곳 = 포구에서 포신 방향으로 탄도를 따라 쏜 레이캐스트의 첫 충돌점(impactPoint). 중력이 있는 포(전차포·곡사포)는 조준이 고각 보정을 하므로 직선이 아니라 탄도로 쏴야
--   포신이 조준 방향에 닿았을 때 두 원이 겹친다. 맞은 것이 없으면 비행이 끝난 점.
--
-- 자유 시점(FreeLook): 누르는 동안(PC 우클릭 / 모바일 '자유 시점' 버튼) 카메라만 돌고 포탑·포신은 "마지막 목표 방향"을 유지한다. 떼면 다시 카메라를 따라간다.
--   '조준 시선'(Sight)은 호출한 쪽이 만드는 불투명 값(카메라 시선 방향·맞은 점·맞았는지). 이 모듈은 누른 순간 직전 프레임의 시선을 붙잡아 두고 누르는 동안 그것을 돌려줄 뿐이다.
--   서버는 이 기능을 모른다: 얼린 시선으로 만든 조준 방향도 기존 Vehicle.Aim·Vehicle.Fire 경로(방향 검사·포탑 한계 자르기·회전 속도 한도)를 그대로 지난다.

local GunReticle = {}

export type Point = { x: number, y: number }
export type Barrel = { x: number, y: number, Behind: boolean? }
export type Screen = { w: number, h: number }

export type Input = {
	Active: boolean, -- 전차·자주포 좌석에서 쓸 수 있는 상태인가(컨트롤러가 정한다)
	Target: Point?, -- 큰 원 중심(화면 px)
	Barrel: Barrel?, -- 포신이 향한 점을 화면에 옮긴 것(Behind = 카메라 뒤)
	Screen: Screen,
	Limited: boolean, -- GunReticle.limited 의 결과
	FreeLook: boolean,
	Cfg: any, -- Config.GunReticle
}

export type ViewModel = {
	Visible: boolean,
	TargetX: number,
	TargetY: number,
	TargetDiameter: number,
	BarrelVisible: boolean,
	BarrelX: number,
	BarrelY: number,
	BarrelDiameter: number,
	BarrelColor: string, -- "Normal" | "Limited" | "Aligned"
	BarrelPinned: boolean, -- 화면 밖이라 가장자리에 붙였다
	Aligned: boolean,
	Limited: boolean,
	Distance: number?, -- 두 원 중심 사이(px). 작은 원이 없으면 nil
	FreeLook: boolean,
}

export type FreeLook = { Frozen: any?, Last: any? }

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

-- 방위 차이를 (-180, 180] 로
local function wrapDegrees(degrees: number): number
	local wrapped = degrees % 360
	if wrapped > 180 then
		wrapped -= 360
	end
	return wrapped
end

----------------------------------------------------------------------
-- 대상 차량
----------------------------------------------------------------------

-- 이 차량이 포신 표시·자유 시점 대상(전차·자주포)인가. vehicleId 의 장비 기본 ID(equipmentBase)가 있으면 그 값으로 본다.
function GunReticle.supports(cfg: any, vehicleId: string?, equipmentBase: string?): boolean
	if type(cfg) ~= "table" or cfg.Enabled ~= true or type(cfg.Bases) ~= "table" then
		return false
	end
	local base = equipmentBase or vehicleId
	return type(base) == "string" and cfg.Bases[base] == true
end

----------------------------------------------------------------------
-- 한계
----------------------------------------------------------------------

-- 포신이 회전·고저 한도에 걸려 더 못 도는가: 요청한 조준이 한계로 잘렸고(clamped), 포신이 잘린 방향(aimYaw·aimPitch, 도)에 tolerance(도) 이내로 닿았다.
-- 아직 한계를 향해 도는 중이면 false(보통 색).
function GunReticle.limited(
	clamped: boolean,
	barrelYaw: number,
	barrelPitch: number,
	aimYaw: number,
	aimPitch: number,
	tolerance: number
): boolean
	if not clamped then
		return false
	end
	if not (isFinite(barrelYaw) and isFinite(barrelPitch) and isFinite(aimYaw) and isFinite(aimPitch)) then
		return false
	end
	local limit = if isFinite(tolerance) then math.max(0, tolerance) else 0
	return math.abs(wrapDegrees(barrelYaw - aimYaw)) <= limit and math.abs(barrelPitch - aimPitch) <= limit
end

----------------------------------------------------------------------
-- 화면 판단
----------------------------------------------------------------------

local BLANK: ViewModel = {
	Visible = false,
	TargetX = 0,
	TargetY = 0,
	TargetDiameter = 0,
	BarrelVisible = false,
	BarrelX = 0,
	BarrelY = 0,
	BarrelDiameter = 0,
	BarrelColor = "Normal",
	BarrelPinned = false,
	Aligned = false,
	Limited = false,
	Distance = nil,
	FreeLook = false,
}

function GunReticle.blank(): ViewModel
	return table.clone(BLANK)
end

-- 두 원을 어디에 어떤 색으로 그릴지 정한다. 보이지 않을 때(Active 아님·큰 원 위치 모름·화면 크기 이상)는 Visible = false.
function GunReticle.compute(input: Input): ViewModel
	local screen = input.Screen
	local target = input.Target
	if
		input.Active ~= true
		or target == nil
		or not (isFinite(target.x) and isFinite(target.y))
		or type(screen) ~= "table"
		or not (isFinite(screen.w) and isFinite(screen.h) and screen.w > 0 and screen.h > 0)
	then
		return table.clone(BLANK)
	end
	local cfg = input.Cfg
	local tolerance = numberOf(cfg, "AlignTolerance", "Config.GunReticle")
	local margin = numberOf(cfg, "EdgeMargin", "Config.GunReticle")
	local targetDiameter = numberOf(cfg.TargetCircle, "Diameter", "Config.GunReticle.TargetCircle")
	local barrelDiameter = numberOf(cfg.BarrelCircle, "Diameter", "Config.GunReticle.BarrelCircle")

	local view = table.clone(BLANK)
	view.Visible = true
	view.TargetX, view.TargetY = target.x, target.y
	view.TargetDiameter = targetDiameter
	view.BarrelDiameter = barrelDiameter
	view.FreeLook = input.FreeLook == true
	view.Limited = input.Limited == true

	local barrel = input.Barrel
	if barrel == nil or not (isFinite(barrel.x) and isFinite(barrel.y)) then
		view.BarrelColor = if view.Limited then "Limited" else "Normal"
		return view -- 포신 방향을 모른다: 큰 원만
	end
	local x, y = barrel.x, barrel.y
	local behind = barrel.Behind == true
	local minX, maxX = math.min(margin, screen.w / 2), math.max(screen.w - margin, screen.w / 2)
	local minY, maxY = math.min(margin, screen.h / 2), math.max(screen.h - margin, screen.h / 2)
	if behind then
		-- 카메라 뒤의 점은 투영 좌표가 화면 가운데를 중심으로 뒤집혀 나온다: 되돌려서 그 방향의 가장자리까지 밀어낸다(화면 안에 있는 것처럼 보이지 않게)
		local centerX, centerY = screen.w / 2, screen.h / 2
		local dx, dy = (screen.w - x) - centerX, (screen.h - y) - centerY
		if dx == 0 and dy == 0 then
			dy = 1
		end
		local reachX = if dx == 0 then math.huge else (if dx > 0 then maxX - centerX else centerX - minX) / math.abs(dx)
		local reachY = if dy == 0 then math.huge else (if dy > 0 then maxY - centerY else centerY - minY) / math.abs(dy)
		local reach = math.min(reachX, reachY)
		x, y = centerX + dx * reach, centerY + dy * reach
	end
	local px, py = math.clamp(x, minX, maxX), math.clamp(y, minY, maxY)
	local pinned = behind or px ~= x or py ~= y
	local dx, dy = px - target.x, py - target.y
	local distance = math.sqrt(dx * dx + dy * dy)

	view.BarrelVisible = true
	view.BarrelX, view.BarrelY = px, py
	view.BarrelPinned = pinned
	view.Distance = distance
	view.Aligned = not pinned and not view.Limited and distance <= tolerance
	view.BarrelColor = if view.Limited then "Limited" elseif view.Aligned then "Aligned" else "Normal"
	return view
end

----------------------------------------------------------------------
-- 포신이 향한 곳(탄도 레이캐스트)
----------------------------------------------------------------------

-- 탄도(spec: Logic/Projectile.Spec 모양)를 선분 maxSegments 개 이내로 나눠 cast(시작, 끝) → 충돌점|nil 로 검사해 첫 충돌점을 돌려준다.
-- 거친 선분(큰 시간 간격)의 현은 곡선과 어긋나 얕은 각으로 땅에 닿을 때 착탄점이 몇 studs 밀린다 → 맞은 선분만 refine 등분해서 곡선 위의 점으로 다시 검사한다(없으면 거친 결과).
-- 반환 (점, 충돌했는가). 맞은 것이 없으면 비행이 끝난 점(수명·사거리). 시간 진행은 physics(= Logic/Projectile 의 newState·advance·positionAt)를 인자로 받는다.
function GunReticle.impactPoint(
	physics: any,
	spec: any,
	step: number,
	maxSegments: number,
	refine: number,
	cast: (any, any) -> any?
): (any, boolean)
	local segments = math.max(1, math.floor(maxSegments))
	local lifetime = spec.Lifetime
	local usedStep = math.max(if isFinite(step) and step > 0 then step else 0.1, lifetime / segments)
	local state = physics.newState()
	local last = spec.Origin
	for _ = 1, segments + 2 do -- 부동소수 나머지 한두 선분을 허용한다
		local nextState, start, finish, ended = physics.advance(spec, state, usedStep, usedStep)
		local hit = cast(start, finish)
		if hit ~= nil then
			local pieces = if isFinite(refine) then math.floor(refine) else 1
			if pieces > 1 then
				local from, to = state.Age, nextState.Age
				local previous = start
				for index = 1, pieces do
					local point = if index == pieces
						then finish
						else physics.positionAt(spec, from + (to - from) * index / pieces)
					local fine = cast(previous, point)
					if fine ~= nil then
						return fine, true
					end
					previous = point
				end
			end
			return hit, true
		end
		last = finish
		if ended ~= nil then
			return finish, false
		end
		state = nextState
	end
	return last, false
end

----------------------------------------------------------------------
-- 자유 시점 상태기계
----------------------------------------------------------------------

function GunReticle.newFreeLook(): FreeLook
	return { Frozen = nil, Last = nil }
end

-- 처음 상태로(좌석·차량·무기가 바뀌거나 대상이 아니게 될 때)
function GunReticle.resetFreeLook(state: FreeLook)
	state.Frozen, state.Last = nil, nil
end

-- 지금 얼려 있는가(누르는 동안 붙잡아 둔 시선이 있다)
function GunReticle.isFrozen(state: FreeLook): boolean
	return state.Frozen ~= nil
end

-- 이번 프레임에 새 시선(카메라 레이캐스트)을 만들어야 하는가: 자유 시점 중이고 붙잡을 시선이 이미 있으면 필요 없다(불필요한 레이캐스트를 아낀다).
function GunReticle.needsFresh(state: FreeLook, held: boolean): boolean
	return not (held and (state.Frozen ~= nil or state.Last ~= nil))
end

-- 한 프레임을 처리한다. held = 자유 시점 입력을 누르고 있는가, fresh = 이번 프레임 카메라가 만든 시선(없으면 nil). 반환 (이번에 쓸 시선, 얼려 있는가).
--   뗀 상태: 시선 = fresh(카메라를 따라간다). fresh 를 마지막 시선으로 기억한다(fresh 가 nil 이면 그대로 둔다).
--   누른 순간: 직전 프레임의 시선(없으면 이번 fresh)을 붙잡는다. 누르는 동안: 붙잡은 시선을 그대로 돌려준다(카메라가 돌아도 변하지 않는다).
--   뗀 순간: 붙잡은 시선을 버리고 fresh 로 돌아간다.
function GunReticle.stepFreeLook(state: FreeLook, held: boolean, fresh: any?): (any?, boolean)
	if not held then
		state.Frozen = nil
		if fresh ~= nil then
			state.Last = fresh
		end
		return fresh, false
	end
	if state.Frozen == nil then
		state.Frozen = if state.Last ~= nil then state.Last else fresh
	end
	return state.Frozen, state.Frozen ~= nil
end

return GunReticle
