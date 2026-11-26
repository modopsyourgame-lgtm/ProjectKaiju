--!strict
-- [순수] 차량 무기 규칙(6b단계 projectile-logic): 무기 슬롯 조회·운전자 발사 게이팅·발사 번호 단조·포탑 가동 범위 안으로 조준 자르기·포구 위치·투사체 정의 만들기·각도 접근·지속 DPS.
-- 계약: docs/stages/stage-6b.md §3.2, 결정 D-142~D-155. 서버 VehicleWeaponService 와 클라이언트 VehicleWeaponController 가 같은 규칙을 쓴다(클라이언트는 포탑 즉시 회전·조준선 한계 표시에 쓴다).
-- 발사 간격·탄창·재장전 상태 기계는 4단계 Logic/WeaponRules 를 그대로 쓴다(여기서 다시 만들지 않는다 — Config.VehicleWeapons[ID] 가 WeaponRules.WeaponCfg 가 읽는 키를 가진다).
-- 벡터는 { x, y, z }. 차체 로컬 좌표: 앞 = (0, 0, -1)(Roblox LookVector), 오른쪽 = (1, 0, 0), 위 = (0, 1, 0). 각도는 도.
-- 사양 연결: "서버 권한" — 서버가 포탑 가동 범위(차체 대비 방위·고각 한계)로 조준 방향을 자른 뒤 투사체를 만든다. 승객은 사격하지 않는다(DriverOnly, 사용자가 바꿀 수 있음).
--
-- ■ 각도 규약: yaw = atan2(x, -z)(0 = 앞, 양수 = 오른쪽, 결과 -180 초과 180 이하), pitch = asin(y)(0 = 수평, 양수 = 위). dirOf(yaw, pitch) = ( sin(yaw)cos(pitch), sin(pitch), -cos(yaw)cos(pitch) ). anglesOf 와 서로 역(수직 ±90 에서는 yaw = 0).
-- ■ clampAim(mount, localDir): localDir 이 유한하고 길이 > 0 이면 정규화한 뒤 anglesOf → 한계 적용 → { Dir(단위), Yaw, Pitch, Clamped }. 아니면 nil.
--   방위: YawMax - YawMin >= 360 이면 제한 없음. 아니면 yaw 를 [YawMin, YawMax] 로 자르되, 범위 밖일 때 가까운 쪽 끝으로(각거리 = |정규화(yaw - 끝)|, 같으면 YawMax 쪽). 고각: [PitchMin, PitchMax] 로 자른다.
--   Clamped = 방위·고각 중 하나라도 잘렸는가(부동소수 오차로 거짓 양성이 나오지 않게 1e-9 도 이하 차이는 무시). 설정 오류(YawMin > YawMax, PitchMin > PitchMax, 비유한)면 error.
--   (잘리지 않았으면 Dir 은 정규화한 입력 그대로 — 삼각함수 왕복 오차를 만들지 않는다.)
-- ■ muzzleLocal(mount, localDir) = PivotOffset + localDir × MuzzleLength(localDir 은 단위 — clampAim 의 Dir). 서버는 이것을 차체 CFrame 으로 월드로 바꿔 원점으로 쓴다(클라이언트 원점은 쓰지 않는다).
-- ■ checkOperator 순서(첫 실패에서 멈춘다): SeatRole 이 nil → NotInVehicle → DriverOnly 이고 SeatRole ~= "Driver" → NotDriver → VehicleAlive 가 false → VehicleDestroyed → WeaponId 가 nil → NoWeapon → Ok.
-- ■ acceptSeq(last, seq, maxGap): seq 가 정수이고 last < seq <= last + maxGap 이면 true(last 가 nil 이면 seq >= 1 인 정수면 true). 4단계 WeaponService.noteFireSeq 와 같은 규칙의 순수판.
-- ■ projectileSpec(wcfg, origin, localOrWorldDir): wcfg = Config.VehicleWeapons[ID]. 단위 방향 dir 에 대해 { Origin = origin, Velocity = dir × Projectile.Speed, Gravity, Lifetime, MaxRange, Explosion = { Radius, FullRadius, EdgeRatio, Damage } }
--   (Logic/Projectile.Spec 와 같은 모양). dir 이 단위가 아니면 정규화, 길이 0·비유한이면 nil. 결과가 Projectile.validate 를 통과하는지는 호출자(ProjectileService.spawn)가 본다.
-- ■ approachAngle(current, target, maxStep): current 에서 target 으로 가장 짧은 호(방위 각도)로 최대 maxStep 만큼 다가간 각도(정규화). maxStep <= 0 이면 current 그대로. 남은 호 <= maxStep 이면 target 으로(정규화).
-- ■ angleChanged(a, b, epsilon): 두 방위 각도의 정규화한 호 거리 > epsilon 이면 true. Attribute 재쓰기 억제용.
-- ■ cycleDps(wcfg, damagePerHit, hitRatio): 탄창 한 바퀴 지속 DPS = damagePerHit × hitRatio × MagazineSize / ((MagazineSize - 1) × interval + ReloadTime)(interval = 60 / RoundsPerMinute). 예비 탄 무시(지속).
--   hitRatio 는 0~1 로 자른다. 비정상 입력·분모 <= 0 이면 0.
-- ■ slotView(slot): WeaponRules.Slot 의 표시·전송용 복사 { WeaponId, Mag, Reserve, ReloadEndsAt }.
--
-- ■ (6c 추가 — 위 6b 규칙은 바꾸지 않는다. 계약: docs/stages/stage-6c.md §3.5, 결정 D-165) 고정 무기 조준 원뿔·무기 슬롯 순환.
-- ■ clampFixed(mount, localDir): 고정 무기(Data/VehicleWeapons.Turret = false) 조준 방향 자르기. mount.ConeHalfAngle(0 초과 90 이하)·ConeAxisPitch(-90~90)가 있어야 한다(없거나 비유한이면 error — 설정 오류).
--   localDir 이 유한하고 길이 > 0 이면 정규화 → 원뿔 축 axis = dirOf(0, ConeAxisPitch) 와의 각도 θ = acos(clamp(dot)) 를 잰다. θ <= ConeHalfAngle 이면 잘리지 않음(Dir = 정규화한 입력 그대로, Clamped = false, 1e-9 도 이하 오차는 무시).
--   θ > ConeHalfAngle 이면 입력 방향을 "축과 입력이 이루는 평면 안에서" 축에서 정확히 ConeHalfAngle 만큼 벌어진 방향으로 옮긴다(Clamped = true. 입력이 축의 정반대(θ = 180°)면 평면이 정해지지 않으므로 위쪽(0,1,0)에 수직인 방향 중 오른쪽(1,0,0 기준)으로 옮긴다).
--   반환 { Dir(단위), Yaw, Pitch(= anglesOf(Dir)), Clamped }(clampAim 과 같은 Aim 형식). 입력이 비정상이면 nil. 포탑 무기용 clampAim 과 달리 방위·고각을 따로 자르지 않는다(원뿔 하나).
-- ■ clamp(turret, mount, localDir): turret == true 면 clampAim(mount, localDir), false 면 clampFixed(mount, localDir). VehicleWeaponService·VehicleWeaponController 가 무기 종류(Data/VehicleWeapons.Info[ID].Turret)를 넘겨 부른다.
-- ■ cycleSlot(count, current, step): 슬롯 수 count(정수 >= 0)·지금 슬롯 current(1~count 정수, 아니면 1 로 본다)에서 step(+1 다음, -1 이전)만큼 돌린 슬롯. count <= 1 이면 1(count == 0 이어도 1). step 은 정수가 아니면 +1 로 본다. 1~count 를 한 바퀴 돈다.

-- ■ (10b 추가 — 위 6b·6c 규칙은 바꾸지 않는다. 계약: docs/stages/stage-10b.md §3.5, 결정 D-274) 차량 인스턴스에 거치한 무기(Mod_WeaponMount) 슬롯.
-- ■ weaponsOfMounted(registry, vehicleId, mountedWeaponId) → { WeaponSlotInfo }: weaponsOf(registry, vehicleId) 가 비어 있지 않으면 그것(거치 무기는 무기 없는 차량에만 붙는다 — 정적 무기가 우선, 같은 목록 복사본).
--     비어 있고 mountedWeaponId 가 문자열이면 { { Slot = 1, WeaponId = mountedWeaponId } }, 아니면 빈 목록. 서버 VehicleWeaponService·클라이언트 VehicleWeaponController 가 weaponsOf 대신 부른다(차량 Model 의 Attr MountedWeapon 값을 넘긴다).
-- ■ weaponAtMounted(registry, vehicleId, mountedWeaponId, slot) → string?: weaponAt 와 같은 규칙(slot 이 유한한 정수일 때만)으로 weaponsOfMounted 에서 그 슬롯의 무기 ID. 없으면 nil.

local VehicleWeapon = {}

export type Vec3 = { x: number, y: number, z: number }

export type Mount = {
	PivotOffset: { number },
	MuzzleLength: number,
	YawMin: number,
	YawMax: number,
	PitchMin: number,
	PitchMax: number,
	ConeHalfAngle: number?, -- (6c) 고정 무기만: 조준 원뿔 반각(도)
	ConeAxisPitch: number?, -- (6c) 고정 무기만: 원뿔 축 고각(도, 음수 = 아래)
}

export type Aim = { Dir: Vec3, Yaw: number, Pitch: number, Clamped: boolean }

export type WeaponSlotInfo = { Slot: number, WeaponId: string }

export type OperatorInput = {
	SeatRole: string?, -- 내가 앉은 좌석의 Attr VehicleSeatRole("Driver" | "Passenger"), 차량 좌석이 아니면 nil
	VehicleAlive: boolean,
	WeaponId: string?, -- 요청한 슬롯의 무기 ID(그 슬롯이 없으면 nil)
	DriverOnly: boolean, -- Config.Projectile.Vehicle.DriverOnly
}

export type SlotView = { WeaponId: string, Mag: number, Reserve: number, ReloadEndsAt: number? }

-- checkOperator 결과
VehicleWeapon.Code = {
	Ok = "Ok",
	NotInVehicle = "NotInVehicle",
	NotDriver = "NotDriver",
	VehicleDestroyed = "VehicleDestroyed",
	NoWeapon = "NoWeapon",
}

-- 방위 각도 비교의 부동소수 오차 허용(도): Clamped 거짓 양성을 막는다(계산 안정성용 알고리즘 상수)
local CLAMP_EPSILON = 1e-9
-- 수직(위·아래)으로 보는 수평 성분 제곱 한계 — 이보다 작으면 방위 = 0(알고리즘 상수)
local VERTICAL_EPSILON = 1e-18
-- 원뿔 축과 입력의 수직 성분 길이가 이보다 작으면 정반대로 본다(알고리즘 상수, 6c)
local PERPENDICULAR_EPSILON = 1e-9

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function finiteVec(value: any): boolean
	return type(value) == "table" and isFinite(value.x) and isFinite(value.y) and isFinite(value.z)
end

-- 차량의 무기 슬롯 목록(Data/Vehicles.Info[차량 ID].Weapons 순서 그대로, 새 표). 모르는 차량·무기 없음이면 빈 목록. registry = Data/Vehicles.
function VehicleWeapon.weaponsOf(registry: any, vehicleId: any): { WeaponSlotInfo }
	local result: { WeaponSlotInfo } = {}
	if type(registry) ~= "table" or type(registry.Info) ~= "table" or type(vehicleId) ~= "string" then
		return result
	end
	local info = registry.Info[vehicleId]
	if type(info) ~= "table" or type(info.Weapons) ~= "table" then
		return result
	end
	for _, entry in info.Weapons do
		if type(entry) == "table" and isFinite(entry.Slot) and type(entry.WeaponId) == "string" then
			table.insert(result, { Slot = entry.Slot, WeaponId = entry.WeaponId })
		end
	end
	return result
end

-- 그 슬롯(정수)의 무기 ID. 없으면 nil.
function VehicleWeapon.weaponAt(registry: any, vehicleId: any, slot: any): string?
	if not isFinite(slot) or slot ~= math.floor(slot) then
		return nil
	end
	for _, entry in VehicleWeapon.weaponsOf(registry, vehicleId) do
		if entry.Slot == slot then
			return entry.WeaponId
		end
	end
	return nil
end

function VehicleWeapon.checkOperator(input: OperatorInput): string
	if input.SeatRole == nil then
		return VehicleWeapon.Code.NotInVehicle
	end
	if input.DriverOnly and input.SeatRole ~= "Driver" then
		return VehicleWeapon.Code.NotDriver
	end
	if not input.VehicleAlive then
		return VehicleWeapon.Code.VehicleDestroyed
	end
	if input.WeaponId == nil then
		return VehicleWeapon.Code.NoWeapon
	end
	return VehicleWeapon.Code.Ok
end

function VehicleWeapon.acceptSeq(last: number?, seq: any, maxGap: number): boolean
	if not isFinite(seq) or seq ~= math.floor(seq) then
		return false
	end
	if last == nil then
		return seq >= 1
	end
	if maxGap ~= maxGap then
		return false
	end
	return seq > last and seq <= last + maxGap
end

-- 방위 각도를 (-180, 180] 로 정규화
function VehicleWeapon.normalizeYaw(degrees: number): number
	if not isFinite(degrees) then
		return 0
	end
	local wrapped = degrees % 360
	if wrapped > 180 then
		wrapped -= 360
	end
	return wrapped
end

function VehicleWeapon.anglesOf(dir: Vec3): (number, number)
	-- + 0 : -0 을 +0 으로 바꾼다(atan2(-0, 음수) 가 180° 가 되어 방위가 뒤집히는 것을 막는다)
	local x, z = dir.x + 0, dir.z + 0
	local yaw = 0
	if x * x + z * z > VERTICAL_EPSILON then
		yaw = VehicleWeapon.normalizeYaw(math.deg(math.atan2(x, -z)))
	end
	local pitch = math.deg(math.asin(math.clamp(dir.y, -1, 1)))
	return yaw, pitch
end

function VehicleWeapon.dirOf(yaw: number, pitch: number): Vec3
	local yawRad, pitchRad = math.rad(yaw), math.rad(pitch)
	local horizontal = math.cos(pitchRad)
	return {
		x = math.sin(yawRad) * horizontal,
		y = math.sin(pitchRad),
		z = -math.cos(yawRad) * horizontal,
	}
end

local function checkMount(mount: Mount)
	for _, key in { "YawMin", "YawMax", "PitchMin", "PitchMax" } do
		if not isFinite((mount :: any)[key]) then
			error("VehicleWeapon.clampAim: Mount." .. key .. " 가 유한한 수가 아니다", 3)
		end
	end
	if mount.YawMin > mount.YawMax then
		error("VehicleWeapon.clampAim: Mount.YawMin 이 YawMax 보다 크다", 3)
	end
	if mount.PitchMin > mount.PitchMax then
		error("VehicleWeapon.clampAim: Mount.PitchMin 이 PitchMax 보다 크다", 3)
	end
end

function VehicleWeapon.clampAim(mount: Mount, localDir: Vec3): Aim?
	checkMount(mount)
	if not finiteVec(localDir) then
		return nil
	end
	local length = math.sqrt(localDir.x * localDir.x + localDir.y * localDir.y + localDir.z * localDir.z)
	if not (length > 0) then
		return nil
	end
	local unit: Vec3 = { x = localDir.x / length, y = localDir.y / length, z = localDir.z / length }
	local yaw, pitch = VehicleWeapon.anglesOf(unit)

	local clampedYaw = yaw
	local width = mount.YawMax - mount.YawMin
	if width < 360 then
		-- 범위 안인가: YawMin 에서 잰 각이 폭 이내
		local inside = (yaw - mount.YawMin) % 360 <= width
		if not inside then
			local toMin = math.abs(VehicleWeapon.normalizeYaw(yaw - mount.YawMin))
			local toMax = math.abs(VehicleWeapon.normalizeYaw(yaw - mount.YawMax))
			clampedYaw = VehicleWeapon.normalizeYaw(if toMin < toMax then mount.YawMin else mount.YawMax)
		end
	end
	local clampedPitch = math.clamp(pitch, mount.PitchMin, mount.PitchMax)

	local yawCut = math.abs(VehicleWeapon.normalizeYaw(clampedYaw - yaw)) > CLAMP_EPSILON
	local pitchCut = math.abs(clampedPitch - pitch) > CLAMP_EPSILON
	if not yawCut and not pitchCut then
		return { Dir = unit, Yaw = yaw, Pitch = pitch, Clamped = false }
	end
	local finalYaw = if yawCut then clampedYaw else yaw
	return { Dir = VehicleWeapon.dirOf(finalYaw, clampedPitch), Yaw = finalYaw, Pitch = clampedPitch, Clamped = true }
end

function VehicleWeapon.muzzleLocal(mount: Mount, localDir: Vec3): Vec3
	local pivot = mount.PivotOffset
	local length = mount.MuzzleLength
	return {
		x = pivot[1] + localDir.x * length,
		y = pivot[2] + localDir.y * length,
		z = pivot[3] + localDir.z * length,
	}
end

-- 투사체 정의(머리말). 반환 Logic/Projectile.Spec 모양의 표 또는 nil
function VehicleWeapon.projectileSpec(wcfg: any, origin: Vec3, dir: Vec3, inheritedVelocity: Vec3?): any?
	if type(wcfg) ~= "table" or type(wcfg.Projectile) ~= "table" then
		error("VehicleWeapon.projectileSpec: 무기 설정에 Projectile 표가 없다")
	end
	if not finiteVec(dir) then
		return nil
	end
	local length = math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z)
	if not (length > 0) then
		return nil
	end
	local p = wcfg.Projectile
	local speed = p.Speed
	local velocity = { x = dir.x / length * speed, y = dir.y / length * speed, z = dir.z / length * speed }
	if inheritedVelocity ~= nil then
		velocity.x += inheritedVelocity.x
		velocity.y += inheritedVelocity.y
		velocity.z += inheritedVelocity.z
	end
	return {
		Origin = { x = origin.x, y = origin.y, z = origin.z },
		Velocity = velocity,
		Gravity = p.Gravity,
		Lifetime = p.Lifetime,
		MaxRange = p.MaxRange,
		Explosion = {
			Radius = p.ExplosionRadius,
			FullRadius = p.ExplosionFullRadius,
			EdgeRatio = p.ExplosionEdgeRatio,
			Damage = p.ExplosionDamage,
		},
	}
end

function VehicleWeapon.approachAngle(current: number, target: number, maxStep: number): number
	if not isFinite(current) then
		return 0
	end
	if not isFinite(target) or not isFinite(maxStep) or maxStep <= 0 then
		return current
	end
	local diff = VehicleWeapon.normalizeYaw(target - current)
	if math.abs(diff) <= maxStep then
		return VehicleWeapon.normalizeYaw(target)
	end
	return VehicleWeapon.normalizeYaw(current + (if diff > 0 then maxStep else -maxStep))
end

-- A limited turret traverses within its mechanical arc, including arcs that cross ±180°.
function VehicleWeapon.approachAim(mount: Mount, yaw: number, pitch: number, target: Aim, step: number): Aim
	local nextYaw = VehicleWeapon.approachAngle(yaw, target.Yaw, step)
	local width = mount.YawMax - mount.YawMin
	if width < 360 then
		local offset = (yaw - mount.YawMin) % 360
		if offset > width then
			offset = if 360 - offset < offset - width then 0 else width
		end
		local targetOffset = math.min(width, (target.Yaw - mount.YawMin) % 360)
		nextYaw = VehicleWeapon.normalizeYaw(mount.YawMin + offset + math.clamp(targetOffset - offset, -step, step))
	end
	local nextPitch = pitch + math.clamp(target.Pitch - pitch, -step, step)
	return { Dir = VehicleWeapon.dirOf(nextYaw, nextPitch), Yaw = nextYaw, Pitch = nextPitch, Clamped = target.Clamped }
end

function VehicleWeapon.angleChanged(a: number, b: number, epsilon: number): boolean
	if not isFinite(a) or not isFinite(b) then
		return false
	end
	local limit = if isFinite(epsilon) then math.max(0, epsilon) else 0
	return math.abs(VehicleWeapon.normalizeYaw(a - b)) > limit
end

function VehicleWeapon.cycleDps(wcfg: any, damagePerHit: number, hitRatio: number): number
	if type(wcfg) ~= "table" then
		return 0
	end
	local rpm, magazine, reload = wcfg.RoundsPerMinute, wcfg.MagazineSize, wcfg.ReloadTime
	if
		not isFinite(rpm)
		or rpm <= 0
		or not isFinite(magazine)
		or magazine <= 0
		or not isFinite(reload)
		or not isFinite(damagePerHit)
		or not isFinite(hitRatio)
	then
		return 0
	end
	local cycle = (magazine - 1) * (60 / rpm) + reload
	if not (cycle > 0) then
		return 0
	end
	return damagePerHit * math.clamp(hitRatio, 0, 1) * magazine / cycle
end

-- 고정 무기 조준 원뿔 설정 읽기(없거나 범위 밖이면 설정 오류 → error)
local function checkCone(mount: Mount): (number, number)
	local half: any = if type(mount) == "table" then mount.ConeHalfAngle else nil
	local axisPitch: any = if type(mount) == "table" then mount.ConeAxisPitch else nil
	if not isFinite(half) or half <= 0 or half > 90 then
		error("VehicleWeapon.clampFixed: Mount.ConeHalfAngle 는 0 초과 90 이하의 수여야 한다", 3)
	end
	if not isFinite(axisPitch) or axisPitch < -90 or axisPitch > 90 then
		error("VehicleWeapon.clampFixed: Mount.ConeAxisPitch 는 -90~90 의 수여야 한다", 3)
	end
	return half, axisPitch
end

function VehicleWeapon.clampFixed(mount: Mount, localDir: Vec3): Aim?
	local half, axisPitch = checkCone(mount)
	if not finiteVec(localDir) then
		return nil
	end
	local length = math.sqrt(localDir.x * localDir.x + localDir.y * localDir.y + localDir.z * localDir.z)
	if not (length > 0) then
		return nil
	end
	local unit: Vec3 = { x = localDir.x / length, y = localDir.y / length, z = localDir.z / length }
	local axis = VehicleWeapon.dirOf(0, axisPitch)
	local dot = math.clamp(unit.x * axis.x + unit.y * axis.y + unit.z * axis.z, -1, 1)
	local theta = math.deg(math.acos(dot))
	if theta <= half + CLAMP_EPSILON then
		local yaw, pitch = VehicleWeapon.anglesOf(unit)
		return { Dir = unit, Yaw = yaw, Pitch = pitch, Clamped = false }
	end
	-- 축과 입력이 이루는 평면 안에서 축에서 정확히 half 만큼 벌어진 방향. 축에 수직인 성분 = 입력 - 축 × dot
	local px, py, pz = unit.x - axis.x * dot, unit.y - axis.y * dot, unit.z - axis.z * dot
	local perpLength = math.sqrt(px * px + py * py + pz * pz)
	if perpLength < PERPENDICULAR_EPSILON then
		-- 축의 정반대: 평면이 정해지지 않으므로 오른쪽(1, 0, 0 — 축은 항상 x = 0 이라 수직이다)으로
		px, py, pz, perpLength = 1, 0, 0, 1
	end
	local cosHalf, sinHalf = math.cos(math.rad(half)), math.sin(math.rad(half))
	local dir: Vec3 = {
		x = axis.x * cosHalf + px / perpLength * sinHalf,
		y = axis.y * cosHalf + py / perpLength * sinHalf,
		z = axis.z * cosHalf + pz / perpLength * sinHalf,
	}
	local yaw, pitch = VehicleWeapon.anglesOf(dir)
	return { Dir = dir, Yaw = yaw, Pitch = pitch, Clamped = true }
end

function VehicleWeapon.clamp(turret: boolean, mount: Mount, localDir: Vec3): Aim?
	if turret == true then
		return VehicleWeapon.clampAim(mount, localDir)
	end
	return VehicleWeapon.clampFixed(mount, localDir)
end

function VehicleWeapon.cycleSlot(count: number, current: number, step: number): number
	if not isFinite(count) or count <= 1 then
		return 1
	end
	local total = math.floor(count)
	local from = if isFinite(current)
			and current == math.floor(current)
			and current >= 1
			and current <= total
		then current
		else 1
	local delta = if isFinite(step) and step == math.floor(step) then step else 1
	return (from - 1 + delta) % total + 1
end

function VehicleWeapon.slotView(slot: any): SlotView
	return { WeaponId = slot.WeaponId, Mag = slot.Mag, Reserve = slot.Reserve, ReloadEndsAt = slot.ReloadEndsAt }
end

function VehicleWeapon.weaponsOfMounted(registry: any, vehicleId: any, mountedWeaponId: any): { WeaponSlotInfo }
	local fixed = VehicleWeapon.weaponsOf(registry, vehicleId)
	if #fixed > 0 then
		return fixed
	end
	if type(mountedWeaponId) == "string" then
		return { { Slot = 1, WeaponId = mountedWeaponId } }
	end
	return {}
end

function VehicleWeapon.weaponAtMounted(registry: any, vehicleId: any, mountedWeaponId: any, slot: any): string?
	if not isFinite(slot) or slot ~= math.floor(slot) then
		return nil
	end
	for _, entry in VehicleWeapon.weaponsOfMounted(registry, vehicleId, mountedWeaponId) do
		if entry.Slot == slot then
			return entry.WeaponId
		end
	end
	return nil
end

return VehicleWeapon
