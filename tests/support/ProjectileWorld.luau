--!nonstrict
-- 6단계(6b) 투사체·차량 무기 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다. 계약: docs/stages/stage-6b.md §9.1·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.projectile 을 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 차량 부품(opts.vehicle → tests/support/VehicleWorld.luau) 위에 얹는다: opts.vehicle 을 안 주면 projectile 이 차량 부품을 같이 켠다
-- (→ 5b 감지·5a 괴수·4단계 전투 부품까지 따라 켜진다. opts.vehicle = false 와는 함께 못 쓴다).
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "VehicleWeaponService" },
--         projectile = true,   -- 또는 { vehicle = { ... 6a 차량 옵션 ... }, fakes, fakeRelation, diedMode, skipDefaultVehicles = true, randomSequence = { 0.5, ... } }
--     })
--     world.init(); world.start()
--     world.addGround(0)                                                                         -- 윗면 y = 0 인 큰 바닥(앵커 파트, 투사체가 닿는다)
--     local victim = world.addTarget({ Kind = "Character", Faction = "Civilian", Position = Vector3.new(0, 4, -50) })
--     local driven = world.addDrivenVehicle({ Position = Vector3.new(0, 22, 0), Yaw = 0 })        -- 운전석에 사람이 앉은 전차(진짜 VehicleService 경로)
--     world.fireVehicle(driven.Player, 1, Vector3.new(0, 0, -1))                                  -- Vehicle.Fire (seq·시각 자동)
--     world.stepFrames(30, 1 / 60)                                                               -- Heartbeat 30 번, 한 번에 1/60 초
--     victim.lost()                                                                              -- 체력이 얼마나 줄었나
--     world.fireClientLog("Projectile.Ended")                                                    -- 서버→클라이언트 발송 기록(수신자·페이로드·시각)
-- 더해지는 것(전부 opts.projectile 일 때만):
--   · 선분 Raycast: workspace:Raycast(원점, 방향, params) 는 방향 벡터 전체가 선분이다(길이 = 최대 거리). 4단계 가짜 Raycast(world.setRaycastHandler·world.raycastCalls)를 그대로 쓰되,
--     표적을 "등록된 파트" 가 아니라 workspace 아래 CanQuery ~= false 인 모든 BasePart 로 보고 **회전한 파트도 방향 있는 상자로** 맞힌다(진짜 엔진과 같다: 시작점이 상자 안이면 그 상자는
--     안 맞는다, Exclude/Include 필터는 후손까지, Terrain 은 건너뜀). 주입 핸들러가 nil 을 돌려주면 이 기본 판정으로 계속한다. world.raycastSegments() = 호출마다
--     { Index, From, To, Length, Filter, IgnoreWater, Hit }. 결과 = { Instance, Position, Normal, Distance, Material }.
--   · 공간 질의: workspace:GetPartBoundsInRadius(위치, 반경, OverlapParams) = 구와 **방향 있는 상자**(part.CFrame:PointToObjectSpace 기준)가 닿는(경계 포함) CanQuery ~= false 파트.
--     OverlapParams(MaxParts·FilterType·FilterDescendantsInstances)를 지키고(MaxParts 는 workspace 순회 순서의 앞에서 자른다) 호출은 world.partBoundsCalls
--     { Index, Position, Radius, FilterType, Filter, MaxParts, Result } 에 남는다(5a 와 같은 모양·같은 목록).
--   · 폭발 대상: world.addTarget(spec) — **인자가 Instance(파트)면 기존 4단계 동작(Raycast 표적 등록)** 이고, 표(spec)면 아래 대상을 만든다(world.addBlastTarget 은 같은 것의 별칭).
--       spec.Kind = "Character"(인간 캐릭터: Faction "Military"|"Civilian", Rig, Health, Player, Name, Position) | "Dummy"(Tag.CombatDummy, Health) |
--                   "Monster"(괴수: MonsterId, BodySize = {x,y,z}, Health, Player, Notify = false(몸만), Parts = { { Size = Vector3, Offset = Vector3 }, ... } 큰 몸을 이루는 여분 파트(MonsterBody 태그)) |
--                   "Vehicle"(VehicleId 기본 Mil_Tank_T1, Position = 차체 중심, Yaw(도), Owner, Health, MaxHealth — 진짜 VehicleService 가 있으면 summonForTest 로, 없으면 Placeholder 와 같은 명세
--                   모델에 Tag.Vehicle·Attribute 를 붙여 Workspace/Vehicles 에 둔다. Turret 파트 포함) |
--                   "Seated"(좌석에 앉은 캐릭터: Vehicle(핸들 또는 Model) 또는 VehicleId/Position/Yaw, Seat 기본 "SeatP1", Faction, Player, Health — 진짜 VehicleService 가 있으면 프롬프트 경로로 앉는다)
--       돌려주는 값 = 핸들 { Kind, Model, Humanoid?, Player?, Vehicle?, Seat?, Seated?, Parts, InitialHealth, History(체력 변화 { Time, Health } 목록), VehicleHistory?,
--                         health(), lost(), alive(), vehicleHealth() }. Model = 캐릭터·괴수·더미·(Vehicle 이면 차량 Model). health() 는 사람·괴수·더미면 Humanoid.Health, 차량이면 VehicleHealth.
--     Health 를 주면 스폰 알림(가짜 SpawnService → CombatService)이 체력을 규칙 값으로 되돌린 **뒤에** 적용한다(필요하면 MaxHealth 도 올린다).
--     world.blastTargets = 만든 핸들 목록. world.addDrivenVehicle(o) = addTarget({ Kind = "Seated", Seat = "SeatDriver", ... })(운전자가 앉은 차량, 기본 Faction Military).
--     world.boardVehicle(player, vehicle, seatName?, { force = true }) = 캐릭터를 좌석 옆으로 옮기고 앉힌다(프롬프트가 있고 VehicleService 가 있으면 진짜 탑승 경로, 아니면 접촉 앉기). 돌려주는 값: 앉았는가.
--     world.setVehicleCFrame(차량 Model, cframe) = 차체(PrimaryPart)를 그 CFrame 으로 두고 모든 파트(포탑·좌석)를 같은 변환으로 옮긴다(기록하지 않는다). 앉은 사람은 따라가지 않으니 앉기 전에 쓴다.
--     world.addGround(윗면 y, 한 변?) = 앵커 CanQuery 바닥 파트. 4단계 world.addPart/addDummy/addCharacter/addMonster/addHuman 도 그대로 쓴다.
--   · 시계: world.stepFrames(횟수, dt) = Heartbeat 를 dt 초 걸음으로 횟수만큼(시계도 같이). world.step(초, 걸음?) 은 5b 것 그대로.
--   · 발송 기록: world.fireClientLog(리모트?) = 서버→클라이언트 발송 목록 { Index, Remote, Players(= Recipients), Recipients, Factions, Payload, Args, All, Time }(5b world.fired 와 같은 목록에 Time 을 더했다).
--     리모트는 이름("Projectile.Spawned") 도 Names.Remote 키("ProjectileSpawned") 도 된다. world.spawnedSends() / world.endedSends() / world.weaponStateSends(player?) 는 그 리모트의 목록.
--   · 고정 수열 Random: world.setRandomSequence({ 0.1, 0.9, ... }, 출처?) — 서비스의 Random.new() 가 돌려준 객체의 NextNumber()/NextNumber(a, b)/NextInteger(a, b) 가 이 수열(순환)을 순서대로 쓴다.
--     출처 = 그 Random 을 만든 모듈 이름("VehicleWeaponService"), 생략하면 수열을 따로 정하지 않은 모든 모듈. 수열이 없으면 원래 가짜 Random(시드 결정적)과 똑같이 동작한다.
--     world.clearRandomSequence(출처?) · world.randomLog = 뽑은 값 { Source, Value } 목록.
--   · 차량 무기 리모트 도우미(서비스가 리모트를 만든 뒤): world.fireVehicle(player, slot?, direction, { time, seq }) → seq(플레이어별 자동 증가) / world.aimVehicle(player, direction) /
--     world.reloadVehicle(player, slot?) / world.weaponState(player)(Vehicle.WeaponGetState 응답).
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "ProjectileController", "VehicleWeaponController" }, projectile = true })   -- vehicle(→ detectflight → monster)을 같이 켠다
--     world.boot()
--     local tank, seats = world.addDrivenVehicle("Mil_Tank_T1", { position = Vector3.new(0, 3, 0), yaw = 0 })   -- 내 캐릭터 + 차량(Turret 포함) + 운전석에 앉기
--     world.addGround(0); world.aimCameraAt(Vector3.new(0, 1, -80), Vector3.new(0, 8, 0))                      -- 화면 가운데가 목표를 향한다
--     world.mouse1Down(); world.stepFrames(3, 0.1); world.mouse1Up()                                          -- 5a 마우스 도우미 그대로
--     world.firedServer("Vehicle.Fire")                                                                         -- Net.fireServer 기록(4단계)
-- 더해지는 것(전부 opts.projectile 일 때만):
--   · GuiObject 이벤트: InputBegan/InputEnded/MouseButton1Down/MouseButton1Up 이 읽힌다(가짜 시그널). world.pressButton(버튼, { position }) → 입력 객체(터치 Begin; 버튼 InputBegan·MouseButton1Down 과
--     UserInputService.InputBegan(gameProcessed = true)) / world.releaseButton(버튼, 입력 객체) (같은 객체를 End 로 바꿔 버튼 InputEnded·MouseButton1Up·UserInputService.InputEnded 를 쏜다) /
--     world.tapButton(버튼) = 누르고 떼고 Activated.
--   · 카메라: world.aimCameraAt(목표, 카메라 위치?) = 그 위치에서 목표를 본다(화면 가운데 ViewportPointToRay 가 목표를 지난다). world.screenCenterRay() = 지금 화면 가운데 레이.
--     world.addGround(윗면 y, 한 변?) = 조준 레이가 닿는 큰 바닥. world.stepFrames(횟수, dt) = world.step 을 dt 걸음으로 횟수만큼.
--   · Motor6D·WeldConstraint 가짜: 기본값(Motor6D: C0·C1·Transform = 항등, Enabled = true; WeldConstraint: Enabled = true), 만든 목록(world.createdInstances/liveInstances/liveCount/peakLive("Motor6D"))과
--     속성 쓰기 기록(world.writesOf/lastWrite). Motor6D 는 Part0·Part1 이 있을 때 쓰기마다 **Part1.CFrame = Part0.CFrame × C0 × Transform × C1⁻¹** 로 Part1 을 옮긴다(엔진과 같은 식 —
--     포탑이 실제로 어느 쪽을 보는지 CFrame.LookVector 로 확인한다). Part0 이 움직인 뒤에는 world.solveMotors() 로 다시 푼다. world.motorFrame(motor) = 그 식의 값.
--   · 차량: world.addDrivenVehicle(차량ID?, o) = 내 캐릭터(없으면 world.addLocalHuman) + world.addVehicleModel(차량ID, o) + 좌석(o.seat, 기본 SeatDriver)에 앉기. 돌려주는 값: 모델, 좌석 표.
--     world.setVehicleCFrame(모델, cframe) = 차체와 모든 파트를 그 CFrame 으로(기록하지 않는다).
--   · 서버 흉내 기본 응답: Vehicle.WeaponGetState = world.weaponSnapshot() 의 새 번호 스냅샷(world.setWeaponSnapshot(표 | 함수 | false(= nil 응답) | nil(자동)) 로 바꾼다. world.server 에 직접 넣은 함수가 우선).
--     world.weaponSnapshot({ Seq, VehicleId, LastFireSeq, Slots = { { Mag, Reserve, ReloadEndsAt } ... }, ServerTime }) = WeaponSnapshot 표(슬롯은 Config.VehicleWeapons 기본 탄창·예비탄에서 시작해 o.Slots[i] 가 덮는다).
--     world.sendWeaponState(스냅샷) = Vehicle.WeaponState 수신. world.sendProjectileSpawned({ Id, WeaponId, Origin, Direction | Velocity, Gravity, Lifetime, ServerTime }) → 페이로드,
--     world.sendProjectileEnded({ Id, Position, Radius, WeaponId, FireSeq }) → 페이로드(빠진 값은 Config.VehicleWeapons 의 그 무기 투사체 값).
-- 흉내 내지 않는 것: 물리·충돌(투사체 이동은 서비스가 계산), 파트 모양(구·원기둥도 상자로 본다), 클라이언트 Raycast 의 회전(클라이언트는 4단계 축 정렬 표적 그대로), 앉은 캐릭터가 차량을 따라 움직이는 것,
--   Motor6D 가 Part0 이동을 자동으로 따라가는 것(world.solveMotors), Terrain 물·지형 높이.

local MapWorld = require("./MapWorld")
local DetectFlightWorld = require("./DetectFlightWorld")
local VehicleWorld = require("./VehicleWorld")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local ProjectileWorld = {}

local INFINITY = math.huge
local PARALLEL_EPSILON = 1e-12 -- 선분이 축과 평행하다고 보는 한계(수치 안정용 상수)
local AXES = { "X", "Y", "Z" }
local DEFAULT_VEHICLE_ID = "Mil_Tank_T1" -- 시험 편의 값
local DEFAULT_WEAPON_ID = "VWpn_TankCannon_T1" -- 시험 편의 값
local DEFAULT_PASSENGER_SEAT = "SeatP1" -- 시험 편의 값(Assets/Vehicles 의 승객석 이름)
local DRIVER_SEAT = "SeatDriver" -- Assets/Vehicles 의 운전석 이름
local DEFAULT_TARGET_POSITION = { 0, 5, 0 } -- 시험 편의 값
local BOARD_RISE = 2 -- 탑승 전에 캐릭터를 좌석 위로 옮기는 높이(시험 편의 값)
local GROUND_SIZE = 4000 -- addGround 기본 한 변(시험 편의 값)
local GROUND_THICKNESS = 4 -- addGround 두께(시험 편의 값)
local TRACKED_CLIENT_CLASSES = { Motor6D = true, WeldConstraint = true }
local GUI_EVENTS = { "InputBegan", "InputEnded", "MouseButton1Down", "MouseButton1Up" }
local REMOTE_SPAWNED = "Projectile.Spawned" -- Names.Remote.ProjectileSpawned
local REMOTE_ENDED = "Projectile.Ended" -- Names.Remote.ProjectileEnded
local REMOTE_STATE = "Vehicle.WeaponState" -- Names.Remote.VehicleWeaponState
local REMOTE_GET_STATE = "Vehicle.WeaponGetState" -- Names.Remote.VehicleWeaponGetState

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= INFINITY and value ~= -INFINITY
end

local function isInstance(value)
	return MapWorld.typeof(value) == "Instance"
end

----------------------------------------------------------------------
-- 순수 도우미: 방향 있는 상자와 선분·점·구
----------------------------------------------------------------------

-- 선분 origin + direction × t (t ∈ [0, 1]) 와 방향 있는 상자(frame, size)의 첫 교차.
-- 못 맞으면 nil. 시작점이 상자 안이면 맞지 않는다(진짜 Raycast 와 같다). 돌려주는 값: t, 월드 법선(Vector3)
function ProjectileWorld.segmentBox(origin, direction, frame, size)
	local o = frame:PointToObjectSpace(origin)
	local d = frame:VectorToObjectSpace(direction)
	local tMin, tMax = -INFINITY, INFINITY
	local normalAxis, normalSign = nil, 0
	for _, axis in AXES do
		local start, step, half = o[axis], d[axis], size[axis] / 2
		if math.abs(step) < PARALLEL_EPSILON then
			if math.abs(start) > half then
				return nil
			end
		else
			local t1 = (-half - start) / step
			local t2 = (half - start) / step
			local sign = step > 0 and -1 or 1 -- 들어가는 면의 바깥쪽 방향
			if t1 > t2 then
				t1, t2 = t2, t1
			end
			if t1 > tMin then
				tMin = t1
				normalAxis = axis
				normalSign = sign
			end
			if t2 < tMax then
				tMax = t2
			end
			if tMin > tMax then
				return nil
			end
		end
	end
	if normalAxis == nil or tMin < 0 or tMin > 1 then
		return nil
	end
	local localNormal = Vector3.new(
		normalAxis == "X" and normalSign or 0,
		normalAxis == "Y" and normalSign or 0,
		normalAxis == "Z" and normalSign or 0
	)
	return tMin, frame:VectorToWorldSpace(localNormal)
end

-- 월드 점에서 방향 있는 상자(frame, size)까지의 최단 거리(안이면 0). Logic/Projectile.boxDistance(파트 로컬 점, 반 크기)와 같은 값이다.
function ProjectileWorld.pointBoxDistance(point, frame, size)
	local p = frame:PointToObjectSpace(point)
	local sum = 0
	for _, axis in AXES do
		local gap = math.abs(p[axis]) - size[axis] / 2
		if gap > 0 then
			sum += gap * gap
		end
	end
	return math.sqrt(sum)
end

-- 구(center, radius)가 방향 있는 상자와 닿는가(경계 포함)
function ProjectileWorld.sphereTouchesBox(center, radius, frame, size)
	local distance = ProjectileWorld.pointBoxDistance(center, frame, size)
	return distance <= radius
end

-- Motor6D 가 Part1 을 두는 식: Part0 × C0 × Transform × C1⁻¹
function ProjectileWorld.motorFrame(part0Frame, c0, transform, c1)
	return part0Frame * c0 * transform * c1:Inverse()
end

----------------------------------------------------------------------
-- 순수 도우미: 고정 수열
----------------------------------------------------------------------

-- values = { 0 이상 1 미만의 수... }(비어 있지 않아야 한다). 돌려주는 값: { Values, Index, Draws }
function ProjectileWorld.newSequence(values)
	if type(values) ~= "table" or #values == 0 then
		error("ProjectileWorld.newSequence: 값이 하나 이상 있는 목록이어야 한다", 2)
	end
	for index, value in values do
		if not isFinite(value) or value < 0 or value >= 1 then
			error(
				string.format(
					"ProjectileWorld.newSequence: %d 번째 값이 [0, 1) 이 아니다: %s",
					index,
					tostring(value)
				),
				2
			)
		end
	end
	return { Values = table.clone(values), Index = 0, Draws = 0 }
end

-- 수열에서 다음 값(끝에 닿으면 처음부터 순환)
function ProjectileWorld.takeNext(sequence)
	sequence.Index = sequence.Index % #sequence.Values + 1
	sequence.Draws += 1
	return sequence.Values[sequence.Index]
end

----------------------------------------------------------------------
-- 순수 도우미: 클라이언트가 받는 페이로드·스냅샷 만들기
-- deps = { vehicles = Data/Vehicles, weapons = Config.VehicleWeapons, nextId = function()? }
----------------------------------------------------------------------

-- WeaponSnapshot = { Seq, VehicleId, LastFireSeq, Slots = { { WeaponId, Mag, Reserve, ReloadEndsAt? } }, ServerTime }
function ProjectileWorld.buildWeaponSnapshot(deps, o)
	o = o or {}
	local vehicleId = o.VehicleId or DEFAULT_VEHICLE_ID
	local info = deps.vehicles.Info[vehicleId]
	if info == nil or info.Weapons == nil then
		error(
			"ProjectileWorld.buildWeaponSnapshot: 무기가 있는 차량 ID 가 아니다: " .. tostring(vehicleId),
			2
		)
	end
	local slots = {}
	for index, entry in info.Weapons do
		local cfg = deps.weapons[entry.WeaponId]
		local slot = { WeaponId = entry.WeaponId, Mag = cfg.MagazineSize, Reserve = cfg.ReserveAmmo }
		local override = o.Slots ~= nil and o.Slots[index] or nil
		for key, value in override or {} do
			slot[key] = value
		end
		slots[index] = slot
	end
	return {
		Seq = o.Seq or 1,
		VehicleId = vehicleId,
		LastFireSeq = o.LastFireSeq or 0,
		Slots = slots,
		ServerTime = o.ServerTime or 0,
	}
end

local function weaponCfgOf(deps, weaponId)
	local cfg = deps.weapons[weaponId]
	if cfg == nil then
		error("ProjectileWorld: Config.VehicleWeapons 에 없는 무기 ID: " .. tostring(weaponId), 3)
	end
	return cfg
end

-- Projectile.Spawned 페이로드 { Id, WeaponId, Origin, Velocity, Gravity, Lifetime, ServerTime }. Velocity 를 안 주면 Direction(기본 앞 -Z) × Speed(기본 그 무기 탄속).
function ProjectileWorld.buildSpawned(deps, o)
	o = o or {}
	local weaponId = o.WeaponId or DEFAULT_WEAPON_ID
	local cfg = weaponCfgOf(deps, weaponId)
	local velocity = o.Velocity
	if velocity == nil then
		local direction = o.Direction or Vector3.new(0, 0, -1)
		velocity = direction.Unit * (o.Speed or cfg.Projectile.Speed)
	end
	local id = o.Id
	if id == nil then
		id = deps.nextId ~= nil and deps.nextId() or 1
	end
	return {
		Id = id,
		WeaponId = weaponId,
		Origin = o.Origin or Vector3.zero,
		Velocity = velocity,
		Gravity = o.Gravity or cfg.Projectile.Gravity,
		Lifetime = o.Lifetime or cfg.Projectile.Lifetime,
		ServerTime = o.ServerTime or 0,
	}
end

-- Projectile.Ended 페이로드 { Id, Position, Radius, WeaponId, FireSeq? }
function ProjectileWorld.buildEnded(deps, o)
	o = o or {}
	local weaponId = o.WeaponId or DEFAULT_WEAPON_ID
	local cfg = weaponCfgOf(deps, weaponId)
	local id = o.Id
	if id == nil then
		id = deps.nextId ~= nil and deps.nextId() or 1
	end
	return {
		Id = id,
		Position = o.Position or Vector3.zero,
		Radius = o.Radius or cfg.Projectile.ExplosionRadius,
		WeaponId = weaponId,
		FireSeq = o.FireSeq,
	}
end

----------------------------------------------------------------------
-- 옵션 변환(ServiceWorld.new 가 부른다)
----------------------------------------------------------------------

-- projectile 옵션에서 6a 차량 옵션을 만든다(opts.vehicle 을 안 줬을 때). projectile.vehicle 이 표면 그것이 바탕이고, 최상위의 fakes·fakeRelation·diedMode·spawnPoints 는 빈 칸만 채운다.
function ProjectileWorld.vehicleOptions(projectileOpts)
	local out = {}
	if type(projectileOpts.vehicle) == "table" then
		out = table.clone(projectileOpts.vehicle)
	end
	for _, key in { "fakes", "fakeRelation", "diedMode", "spawnPoints" } do
		if out[key] == nil then
			out[key] = projectileOpts[key]
		end
	end
	return out
end

-- opts.config 에 "기본 차량 스폰 건너뛰기"(Config.Debug.Vehicle.SkipDefaultVehicles = true)를 더한 새 표. 원래 Debug 함수가 있으면 그것을 먼저 부른다.
function ProjectileWorld.withSkipDefaultVehicles(config)
	local out = table.clone(config or {})
	local previous = out.Debug
	out.Debug = function(section)
		if previous ~= nil then
			previous(section)
		end
		section.Vehicle.SkipDefaultVehicles = true
	end
	return out
end

-- GetPartBoundsInRadius / Raycast 가 같이 쓰는 workspace 아래 파트 수집(Terrain 제외, 순회 순서 = 부모 먼저 자식 순)
local function collectQueryParts(root, out)
	for _, child in root:GetChildren() do
		if child.ClassName ~= "Terrain" and child.Size ~= nil and child.CFrame ~= nil then
			table.insert(out, child)
		end
		collectQueryParts(child, out)
	end
end

local function isUnder(instance, root)
	local current = instance
	local guard = 0
	while current ~= nil do
		if current == root then
			return true
		end
		current = current.Parent
		guard += 1
		if guard > 1000 then
			error("ProjectileWorld: 부모 사슬이 너무 길다(순환?)")
		end
	end
	return false
end

local function matchesFilter(part, list)
	for _, entry in list do
		if isUnder(part, entry) then
			return true
		end
	end
	return false
end

-- 모델의 모든 BasePart(후손 포함)
local function partsOf(model)
	local out = {}
	for _, descendant in model:GetDescendants() do
		if descendant.Size ~= nil and descendant.CFrame ~= nil and descendant.ClassName ~= "Terrain" then
			table.insert(out, descendant)
		end
	end
	return out
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.projectile 일 때 6a 차량 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다).
-- hooks = { newFakeRandom(seed) }
----------------------------------------------------------------------
function ProjectileWorld.installServer(world, projectileOpts, hooks)
	world.projectileOpts = projectileOpts
	local Enum = world.Enum

	-- 모듈은 여기서 미리 읽어 둔다(처음 읽는 require 는 yield 하는데 아래 훅 일부는 서버 콜백 안에서 불린다)
	local namesModule = world.load("Shared/Names")
	world.load("Shared/Assets/Vehicles")
	world.load("Shared/Data/Vehicles")
	local function names()
		return namesModule
	end

	----- 선분 Raycast: 회전한 파트도 방향 있는 상자로 맞힌다 -----
	local userHandler = nil
	local baseSetHandler = world.setRaycastHandler

	function world.setRaycastHandler(fn)
		userHandler = fn
	end

	local function orientedHit(origin, direction, params)
		local length = direction.Magnitude
		if length <= 0 then
			return false
		end
		local list = params.FilterDescendantsInstances or {}
		local includeMode = params.FilterType == Enum.RaycastFilterType.Include
		local candidates = {}
		collectQueryParts(world.workspace, candidates)
		local best, bestT, bestNormal = nil, INFINITY, nil
		for _, part in candidates do
			if
				part.CanQuery ~= false
				and matchesFilter(part, list) == includeMode
				and (part.CollisionGroup ~= "VehicleWindow" or params.CollisionGroup == "VehicleBullet")
			then
				local t, normal = ProjectileWorld.segmentBox(origin, direction, part.CFrame, part.Size)
				if t ~= nil and t < bestT then
					best, bestT, bestNormal = part, t, normal
				end
			end
		end
		if best == nil then
			return false
		end
		return {
			Instance = best,
			Position = origin + direction * bestT,
			Normal = bestNormal,
			Distance = bestT * length,
			Material = Enum.Material.Plastic,
		}
	end

	baseSetHandler(function(origin, direction, params, index)
		if userHandler ~= nil then
			local answer = userHandler(origin, direction, params, index)
			if answer ~= nil then
				return answer
			end
		end
		return orientedHit(origin, direction, params)
	end)

	-- Raycast 호출을 선분으로 본 기록
	function world.raycastSegments()
		local out = {}
		for _, call in world.raycastCalls do
			table.insert(out, {
				Index = call.Index,
				From = call.Origin,
				To = call.Origin + call.Direction,
				Length = call.Direction.Magnitude,
				Filter = call.Filter,
				IgnoreWater = call.IgnoreWater,
				Hit = call.Hit,
			})
		end
		return out
	end

	----- 공간 질의: 구 × 방향 있는 상자 -----
	world.workspace.GetPartBoundsInRadius = function(_self, position, radius, params)
		if not MapWorld.isVector3(position) then
			error("가짜 GetPartBoundsInRadius: position 은 Vector3 여야 한다", 2)
		end
		if type(radius) ~= "number" or radius ~= radius or radius < 0 then
			error("가짜 GetPartBoundsInRadius: radius 는 0 이상의 숫자여야 한다", 2)
		end
		params = params or world.OverlapParams.new()
		local list = params.FilterDescendantsInstances or {}
		local includeMode = params.FilterType == Enum.RaycastFilterType.Include
		local candidates = {}
		collectQueryParts(world.workspace, candidates)
		local found = {}
		for _, part in candidates do
			if
				part.CanQuery ~= false
				and part.CollisionGroup ~= "VehicleWindow"
				and matchesFilter(part, list) == includeMode
				and ProjectileWorld.sphereTouchesBox(position, radius, part.CFrame, part.Size)
			then
				table.insert(found, part)
			end
		end
		local maxParts = params.MaxParts
		if type(maxParts) == "number" and maxParts > 0 and #found > maxParts then
			found = table.move(found, 1, maxParts, 1, {})
		end
		table.insert(world.partBoundsCalls, {
			Index = #world.partBoundsCalls + 1,
			Position = position,
			Radius = radius,
			FilterType = params.FilterType,
			Filter = list,
			MaxParts = maxParts,
			Result = table.clone(found),
		})
		return found
	end

	----- 시계 -----
	function world.stepFrames(count, dt)
		for _ = 1, count do
			world.step(dt, dt)
		end
	end

	----- 바닥 -----
	function world.addGround(topY, size)
		local side = size or GROUND_SIZE
		return world.addPart(
			Vector3.new(0, (topY or 0) - GROUND_THICKNESS / 2, 0),
			Vector3.new(side, GROUND_THICKNESS, side),
			"Ground"
		)
	end

	----- 서버→클라이언트 발송 기록(5b world.sendLog 에 시각을 더한다) -----
	local sendLog = world.sendLog
	local function stamp(send)
		if send.Time == nil then
			send.Time = world.serverTime
			send.Players = send.Recipients
		end
		return send
	end
	local baseRecordClient, baseRecordAll = sendLog.recordClient, sendLog.recordAll
	sendLog.recordClient = function(...)
		return stamp(baseRecordClient(...))
	end
	sendLog.recordAll = function(...)
		return stamp(baseRecordAll(...))
	end

	function world.fireClientLog(remote)
		return world.fired(remote)
	end

	function world.spawnedSends()
		return world.fired(names().Remote.ProjectileSpawned)
	end

	function world.endedSends()
		return world.fired(names().Remote.ProjectileEnded)
	end

	-- Vehicle.WeaponState 발송 목록. player 를 주면 그 사람이 받은 것만
	function world.weaponStateSends(player)
		local out = {}
		for _, send in world.fired(names().Remote.VehicleWeaponState) do
			if player == nil or table.find(send.Recipients, player) ~= nil then
				table.insert(out, send)
			end
		end
		return out
	end

	----- 고정 수열 Random -----
	local sequences = {} -- 출처 이름("*" = 기본) → 수열
	world.randomLog = {}

	local function sequenceFor(source)
		return sequences[source] or sequences["*"]
	end

	world.randomHook = function(seed, scriptInstance)
		local source = scriptInstance ~= nil and scriptInstance.Name or "?"
		local inner = hooks.newFakeRandom(seed)
		local random = {}
		local function unit()
			local sequence = sequenceFor(source)
			local value
			if sequence ~= nil then
				value = ProjectileWorld.takeNext(sequence)
			else
				value = inner:NextNumber()
			end
			table.insert(world.randomLog, { Source = source, Value = value })
			return value
		end
		function random.NextNumber(_self, minimum, maximum)
			local value = unit()
			if minimum == nil then
				return value
			end
			return minimum + (maximum - minimum) * value
		end
		function random.NextInteger(_self, minimum, maximum)
			return minimum + math.floor(unit() * (maximum - minimum + 1))
		end
		return random
	end

	function world.setRandomSequence(values, source)
		sequences[source or "*"] = ProjectileWorld.newSequence(values)
	end

	function world.clearRandomSequence(source)
		sequences[source or "*"] = nil
	end

	if projectileOpts.randomSequence ~= nil then
		world.setRandomSequence(projectileOpts.randomSequence)
	end

	----- 좌석·차량 도우미 -----
	function world.setVehicleCFrame(model, cframe)
		local from = model.PrimaryPart.CFrame
		world.silently(function()
			VehicleWorld.rigidMove(partsOf(model), from, cframe)
		end)
	end

	-- 캐릭터를 좌석 옆으로 옮기고 앉힌다. 돌려주는 값: 앉았는가
	function world.boardVehicle(player, vehicle, seatName, o)
		o = o or {}
		local seat = vehicle:FindFirstChild(seatName or DEFAULT_PASSENGER_SEAT)
		if seat == nil then
			error("world.boardVehicle: 차량에 그 좌석이 없다: " .. tostring(seatName), 2)
		end
		local character = player.Character
		local humanoid = character ~= nil and character:FindFirstChildOfClass("Humanoid") or nil
		if humanoid == nil then
			error(
				"world.boardVehicle: 플레이어에게 Humanoid 가 있는 캐릭터가 없다: "
					.. tostring(player.Name),
				2
			)
		end
		world.moveCharacter(character, seat.Position + Vector3.new(0, BOARD_RISE, 0))
		local service = world.Services.VehicleService
		if service ~= nil and o.force ~= true and service.getVehicleInfo(seat.Parent) ~= nil then
			world.triggerSeat(player, seat)
		else
			world.touchSit(player, seat)
		end
		world.flush()
		return humanoid.SeatPart == seat
	end

	----- 폭발 대상 -----
	world.blastTargets = {}
	local baseAddTarget = world.addTarget
	local counter = 0

	local function nextName(prefix)
		counter += 1
		return prefix .. counter
	end

	local function positionOf(o)
		return o.Position
			or Vector3.new(DEFAULT_TARGET_POSITION[1], DEFAULT_TARGET_POSITION[2], DEFAULT_TARGET_POSITION[3])
	end

	-- 스폰 알림(가짜 SpawnService → CombatService)이 체력을 규칙 값으로 되돌리므로, 지정 체력은 그 뒤에 적용한다(최대 체력도 필요하면 올린다)
	local function applyHealth(humanoid, health)
		if health == nil then
			return
		end
		humanoid.MaxHealth = math.max(humanoid.MaxHealth, health)
		humanoid.Health = health
	end

	-- 사람·괴수·더미: Humanoid 체력 기록
	local function trackHumanoid(target, humanoid)
		target.Humanoid = humanoid
		table.insert(target.History, { Time = world.serverTime, Health = humanoid.Health })
		humanoid.HealthChanged:Connect(function(health)
			table.insert(target.History, { Time = world.serverTime, Health = health })
		end)
	end

	local function trackVehicle(target, vehicle, history)
		target.Vehicle = vehicle
		local attr = names().Attr.VehicleHealth
		table.insert(history, { Time = world.serverTime, Health = vehicle:GetAttribute(attr) })
		vehicle:GetAttributeChangedSignal(attr):Connect(function()
			table.insert(history, { Time = world.serverTime, Health = vehicle:GetAttribute(attr) })
		end)
	end

	local function finish(target)
		target.Parts = partsOf(target.Model)
		function target.vehicleHealth()
			if target.Vehicle == nil then
				return nil
			end
			return target.Vehicle:GetAttribute(names().Attr.VehicleHealth)
		end
		function target.health()
			if target.Humanoid ~= nil then
				return target.Humanoid.Health
			end
			return target.vehicleHealth()
		end
		target.InitialHealth = target.health()
		function target.lost()
			return target.InitialHealth - target.health()
		end
		function target.alive()
			local health = target.health()
			return health ~= nil and health > 0
		end
		table.insert(world.blastTargets, target)
		return target
	end

	local function newTarget(kind)
		return { Kind = kind, History = {} }
	end

	local function makeCharacter(o)
		local player = o.Player or world.addPlayer(o.Name or nextName("Target"))
		local model, humanoid = world.addHuman(player, {
			faction = o.Faction,
			position = positionOf(o),
			health = o.Health,
			rig = o.Rig,
			diedMode = o.DiedMode,
		})
		applyHealth(humanoid, o.Health)
		local target = newTarget("Character")
		target.Player, target.Model = player, model
		trackHumanoid(target, humanoid)
		return finish(target)
	end

	local function makeDummy(o)
		local model, humanoid = world.addDummy(positionOf(o), o.Health, { name = o.Name, diedMode = o.DiedMode })
		local target = newTarget("Dummy")
		target.Model = model
		trackHumanoid(target, humanoid)
		return finish(target)
	end

	local function makeMonster(o)
		local player = o.Player or world.addPlayer(o.Name or nextName("Monster"))
		local options = {
			monsterId = o.MonsterId,
			position = positionOf(o),
			health = o.Health,
			bodySize = o.BodySize,
			diedMode = o.DiedMode,
		}
		local model, humanoid
		if o.Notify == false then
			model, humanoid = world.addMonster(player, options)
		else
			model, humanoid = world.spawnMonster(player, options)
		end
		local tag = names().Tag.MonsterBody
		for index, extra in o.Parts or {} do
			local part = world.newInstance("Part", "BodyExtra" .. index)
			part.Size = extra.Size
			part.CFrame = CFrame.new(positionOf(o) + (extra.Offset or Vector3.zero))
			part.Anchored = false
			part.CanQuery = true
			world.CollectionService:AddTag(part, tag)
			part.Parent = model
		end
		local target = newTarget("Monster")
		target.Player, target.Model = player, model
		trackHumanoid(target, humanoid)
		return finish(target)
	end

	-- 차량 Model 만들기(진짜 VehicleService 가 있으면 소환 경로, 없으면 명세 모델 + 태그·Attribute)
	local function makeVehicleModel(o)
		local id = o.VehicleId or DEFAULT_VEHICLE_ID
		local pivot = CFrame.new(positionOf(o)) * CFrame.Angles(0, math.rad(o.Yaw or 0), 0)
		local service = world.Services.VehicleService
		local model
		if service ~= nil and type(service.summonForTest) == "function" then
			model = service.summonForTest(id, pivot, { Owner = o.Owner })
			if model == nil then
				error("addTarget: VehicleService 가 차량을 만들지 못했다: " .. tostring(id), 3)
			end
		else
			model = world.newVehicleModel(id, { position = positionOf(o), yaw = o.Yaw })
			local attr = names().Attr
			local stats = world.Config.Vehicle.Stats[id]
			model:SetAttribute(attr.VehicleId, id)
			model:SetAttribute(attr.VehicleMaxHealth, stats.MaxHealth)
			model:SetAttribute(attr.VehicleHealth, stats.MaxHealth)
			world.CollectionService:AddTag(model, names().Tag.Vehicle)
			local folder = world.vehiclesFolder()
			if folder == nil then
				folder = world.newInstance("Folder", names().Folder.Vehicles)
				folder.Parent = world.workspace
			end
			model.Parent = folder
		end
		if o.MaxHealth ~= nil then
			model:SetAttribute(names().Attr.VehicleMaxHealth, o.MaxHealth)
		end
		if o.Health ~= nil then
			model:SetAttribute(names().Attr.VehicleHealth, o.Health)
		end
		world.flush()
		return model
	end

	local function makeVehicle(o)
		local model = makeVehicleModel(o)
		local target = newTarget("Vehicle")
		target.Model = model
		trackVehicle(target, model, target.History)
		return finish(target)
	end

	local function makeSeated(o)
		local vehicle = o.Vehicle
		local vehicleHandle = nil
		if vehicle == nil then
			vehicleHandle = makeVehicle({
				VehicleId = o.VehicleId,
				Position = o.Position,
				Yaw = o.Yaw,
				Owner = o.Owner,
				Health = o.VehicleHealth,
				MaxHealth = o.MaxHealth,
			})
			vehicle = vehicleHandle.Model
		elseif not isInstance(vehicle) then
			vehicleHandle = vehicle
			vehicle = vehicle.Vehicle or vehicle.Model
		end
		local seatName = o.Seat or DEFAULT_PASSENGER_SEAT
		local seat = vehicle:FindFirstChild(seatName)
		if seat == nil then
			error("addTarget: 차량에 그 좌석이 없다: " .. tostring(seatName), 3)
		end
		local player = o.Player or world.addPlayer(o.Name or nextName("Rider"))
		local model, humanoid = world.addHuman(player, {
			faction = o.Faction,
			position = seat.Position + Vector3.new(0, BOARD_RISE, 0),
			health = o.Health,
			rig = o.Rig,
			diedMode = o.DiedMode,
		})
		applyHealth(humanoid, o.Health)
		local target = newTarget("Seated")
		target.Player, target.Model, target.Seat, target.VehicleHandle = player, model, seat, vehicleHandle
		target.VehicleHistory = vehicleHandle ~= nil and vehicleHandle.History or {}
		trackHumanoid(target, humanoid)
		if vehicleHandle == nil then
			trackVehicle(target, vehicle, target.VehicleHistory)
		else
			target.Vehicle = vehicle
		end
		target.Seated = world.boardVehicle(player, vehicle, seatName, { force = o.Force })
		-- 이 핸들의 Model 은 캐릭터(사람), Vehicle 은 차량. 차량 파트까지 Parts 에 넣어 거리 계산에 쓰게 한다
		finish(target)
		for _, part in partsOf(vehicle) do
			table.insert(target.Parts, part)
		end
		return target
	end

	local makers = {
		Character = makeCharacter,
		Dummy = makeDummy,
		Monster = makeMonster,
		Vehicle = makeVehicle,
		Seated = makeSeated,
	}

	function world.addBlastTarget(spec)
		local maker = type(spec) == "table" and makers[spec.Kind] or nil
		if maker == nil then
			error(
				"world.addTarget: Kind 는 Character·Dummy·Monster·Vehicle·Seated 중 하나여야 한다: "
					.. tostring(type(spec) == "table" and spec.Kind or spec),
				2
			)
		end
		return maker(spec)
	end

	function world.addTarget(spec)
		if isInstance(spec) then
			return baseAddTarget(spec) -- 4단계: Raycast 표적 등록
		end
		return world.addBlastTarget(spec)
	end

	-- 운전석에 사람이 앉은 차량(기본 군대·전차). o = Seated 대상의 옵션
	function world.addDrivenVehicle(o)
		local options = table.clone(o or {})
		options.Kind = "Seated"
		options.Seat = options.Seat or DRIVER_SEAT
		options.Faction = options.Faction or "Military"
		return world.addBlastTarget(options)
	end

	----- 차량 무기 리모트 도우미 -----
	local fireSeqs = setmetatable({}, { __mode = "k" })

	-- Vehicle.Fire. o = { time(기본 서버 시각), seq(기본 그 플레이어의 지난 번호 + 1) }. 돌려주는 값: 보낸 seq
	function world.fireVehicle(player, slot, direction, o)
		o = o or {}
		local seq = o.seq or ((fireSeqs[player] or 0) + 1)
		fireSeqs[player] = math.max(fireSeqs[player] or 0, seq)
		world.fireEvent(player, names().Remote.VehicleFire, slot or 1, direction, o.time or world.serverTime, seq)
		return seq
	end

	function world.aimVehicle(player, direction)
		world.fireEvent(player, names().Remote.VehicleAim, direction)
	end

	function world.reloadVehicle(player, slot)
		world.fireEvent(player, names().Remote.VehicleReload, slot or 1)
	end

	function world.weaponState(player)
		return world.invoke(player, names().Remote.VehicleWeaponGetState)
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.projectile 일 때 6a 차량 부품 설치 직후 한 번 부른다).
-- hooks = { newInstance, newSignal, flush, workspace, instanceMethods, classDefaults, eventNames, Enum, uis, player, isDestroyed(instance), loadShared(name) }
----------------------------------------------------------------------
function ProjectileWorld.installClient(world, hooks)
	local Enum = hooks.Enum
	local uis = hooks.uis

	----- GuiObject 입력 이벤트(가짜 시그널) -----
	for _, name in GUI_EVENTS do
		hooks.eventNames[name] = true
	end

	----- Motor6D·WeldConstraint 기본값 -----
	local function extendDefaults(className, extra)
		local base = hooks.classDefaults[className]
		hooks.classDefaults[className] = function()
			local props = base ~= nil and base() or {}
			for key, value in extra() do
				props[key] = value
			end
			return props
		end
	end
	extendDefaults("Motor6D", function()
		return { C0 = CFrame.identity, C1 = CFrame.identity, Transform = CFrame.identity, Enabled = true }
	end)
	extendDefaults("WeldConstraint", function()
		return { Enabled = true }
	end)

	----- 만든 인스턴스·쓰기 기록(6a AngularVelocity 와 같은 방식으로 앞 단계 훅 위에 얹는다) -----
	local log = DetectFlightWorld.newWriteLog()
	local classOf = setmetatable({}, { __mode = "k" })
	local created, live, peak = {}, {}, {}

	local function solve(motor)
		local part0, part1 = motor.Part0, motor.Part1
		if part0 == nil or part1 == nil or motor.Enabled == false then
			return
		end
		part1.CFrame = ProjectileWorld.motorFrame(part0.CFrame or CFrame.identity, motor.C0, motor.Transform, motor.C1)
	end

	local baseCreateHook, baseWriteHook = world.createHook, world.writeHook
	world.createHook = function(instance, className)
		baseCreateHook(instance, className)
		if TRACKED_CLIENT_CLASSES[className] ~= true then
			return
		end
		classOf[instance] = className
		created[className] = created[className] or {}
		table.insert(created[className], instance)
		live[className] = (live[className] or 0) + 1
		peak[className] = math.max(peak[className] or 0, live[className])
		instance.Destroying:Connect(function()
			live[className] -= 1
		end)
	end
	world.writeHook = function(instance, key, value)
		baseWriteHook(instance, key, value)
		local className = classOf[instance]
		if className == nil then
			return
		end
		log.record(instance, key, value, world.now)
		if className == "Motor6D" and key ~= "Parent" then
			solve(instance)
		end
	end

	local baseCreated, baseLive, baseLiveCount, basePeak =
		world.createdInstances, world.liveInstances, world.liveCount, world.peakLive
	function world.createdInstances(className)
		if TRACKED_CLIENT_CLASSES[className] then
			return table.clone(created[className] or {})
		end
		return baseCreated(className)
	end
	function world.liveInstances(className)
		if TRACKED_CLIENT_CLASSES[className] then
			local out = {}
			for _, instance in created[className] or {} do
				if not hooks.isDestroyed(instance) then
					table.insert(out, instance)
				end
			end
			return out
		end
		return baseLive(className)
	end
	function world.liveCount(className)
		if TRACKED_CLIENT_CLASSES[className] then
			return live[className] or 0
		end
		return baseLiveCount(className)
	end
	function world.peakLive(className)
		if TRACKED_CLIENT_CLASSES[className] then
			return peak[className] or 0
		end
		return basePeak(className)
	end

	local baseWritesOf, baseLastWrite, baseClearWrites = world.writesOf, world.lastWrite, world.clearWrites
	function world.writesOf(instance, name)
		if classOf[instance] ~= nil then
			return log.list(instance, name)
		end
		return baseWritesOf(instance, name)
	end
	function world.lastWrite(instance, name)
		if classOf[instance] ~= nil then
			return log.last(instance, name)
		end
		return baseLastWrite(instance, name)
	end
	function world.clearWrites(instance)
		if classOf[instance] ~= nil then
			log.clear(instance)
			return
		end
		baseClearWrites(instance)
	end

	local baseSilently = world.silently
	function world.silently(fn, ...)
		return baseSilently(log.silently, fn, ...)
	end

	-- 그 Motor6D 가 Part1 을 두는 CFrame(Part0 × C0 × Transform × C1⁻¹)
	function world.motorFrame(motor)
		return ProjectileWorld.motorFrame(motor.Part0.CFrame or CFrame.identity, motor.C0, motor.Transform, motor.C1)
	end

	-- 살아 있는 Motor6D 전부를 다시 푼다(Part0 을 시험이 옮긴 뒤)
	function world.solveMotors()
		world.silently(function()
			for _, motor in world.liveInstances("Motor6D") do
				solve(motor)
			end
		end)
	end

	----- 시계·바닥·조준 -----
	function world.stepFrames(count, dt)
		for _ = 1, count do
			world.step(dt, dt)
		end
	end

	function world.addGround(topY, size)
		local side = size or GROUND_SIZE
		return world.addPart(
			Vector3.new(0, (topY or 0) - GROUND_THICKNESS / 2, 0),
			Vector3.new(side, GROUND_THICKNESS, side),
			"Ground"
		)
	end

	function world.aimCameraAt(target, from)
		world.lookCamera(from or world.camera.CFrame.Position, target)
	end

	function world.screenCenterRay()
		local size = world.camera.ViewportSize
		return world.camera:ViewportPointToRay(size.X / 2, size.Y / 2)
	end

	----- 차량 -----
	function world.setVehicleCFrame(model, cframe)
		local from = model.PrimaryPart.CFrame
		world.silently(function()
			VehicleWorld.rigidMove(partsOf(model), from, cframe)
		end)
	end

	-- 내 캐릭터(없으면 만든다) + 차량 모델 + 좌석에 앉기. 돌려주는 값: 모델, 좌석 표
	function world.addDrivenVehicle(vehicleId, o)
		o = o or {}
		if world.localHumanoid() == nil then
			world.addLocalHuman({ faction = o.faction or "Military", position = o.position })
		end
		local model, seats = world.addVehicleModel(vehicleId or DEFAULT_VEHICLE_ID, o)
		local seat = seats[o.seat or DRIVER_SEAT]
		if seat == nil then
			error("world.addDrivenVehicle: 차량에 그 좌석이 없다: " .. tostring(o.seat), 2)
		end
		world.seatLocal(seat)
		return model, seats
	end

	----- 버튼 입력(터치 발사 버튼 등) -----
	local function centerOf(button)
		local position, size = button.AbsolutePosition, button.AbsoluteSize
		if position ~= nil and size ~= nil then
			return position.X + size.X / 2, position.Y + size.Y / 2
		end
		return 0, 0
	end

	function world.pressButton(button, o)
		o = o or {}
		local x, y = centerOf(button)
		if o.position ~= nil then
			x, y = o.position[1], o.position[2]
		end
		local input = {
			UserInputType = Enum.UserInputType.Touch,
			KeyCode = Enum.KeyCode.Unknown,
			UserInputState = Enum.UserInputState.Begin,
			Position = Vector3.new(x, y, 0),
			Delta = Vector3.zero,
		}
		button.InputBegan:Fire(input)
		button.MouseButton1Down:Fire(x, y)
		uis.InputBegan:Fire(input, true)
		hooks.flush()
		return input
	end

	function world.releaseButton(button, input)
		input.UserInputState = Enum.UserInputState.End
		button.InputEnded:Fire(input)
		button.MouseButton1Up:Fire(input.Position.X, input.Position.Y)
		uis.InputEnded:Fire(input, true)
		hooks.flush()
	end

	function world.tapButton(button, o)
		local input = world.pressButton(button, o)
		world.releaseButton(button, input)
		button.Activated:Fire()
		hooks.flush()
	end

	----- 서버 흉내: 무기 상태·투사체 -----
	local state = { snapshot = nil, seq = 0, projectileId = 0 }

	local function deps()
		return {
			vehicles = hooks.loadShared("Data/Vehicles"),
			weapons = world.config.VehicleWeapons,
			nextId = function()
				state.projectileId += 1
				return state.projectileId
			end,
		}
	end

	function world.weaponSnapshot(o)
		o = table.clone(o or {})
		if o.Seq == nil then
			o.Seq = state.seq + 1
		end
		if isFinite(o.Seq) then
			state.seq = math.max(state.seq, o.Seq)
		end
		if o.ServerTime == nil then
			o.ServerTime = world.serverTime()
		end
		return ProjectileWorld.buildWeaponSnapshot(deps(), o)
	end

	-- Vehicle.WeaponGetState 의 응답: 표(그대로) | 함수(부를 때마다) | false(= nil 응답: 운전 중이 아님) | nil(= 호출마다 새 스냅샷)
	function world.setWeaponSnapshot(value)
		state.snapshot = value
	end

	local priorMeta = getmetatable(world.server)
	local priorIndex = priorMeta ~= nil and priorMeta.__index or nil
	local weaponDefault = function()
		local value = state.snapshot
		if value == false then
			return nil
		elseif type(value) == "function" then
			return value()
		elseif value ~= nil then
			return value
		end
		return world.weaponSnapshot()
	end
	setmetatable(world.server, {
		__index = function(self, name)
			if name == REMOTE_GET_STATE then
				return weaponDefault
			end
			if type(priorIndex) == "function" then
				return priorIndex(self, name)
			end
			return nil
		end,
	})

	function world.sendWeaponState(snapshot)
		world.fire(REMOTE_STATE, snapshot)
		return snapshot
	end

	function world.sendProjectileSpawned(o)
		o = table.clone(o or {})
		if o.ServerTime == nil then
			o.ServerTime = world.serverTime()
		end
		local payload = ProjectileWorld.buildSpawned(deps(), o)
		world.fire(REMOTE_SPAWNED, payload)
		return payload
	end

	function world.sendProjectileEnded(o)
		local payload = ProjectileWorld.buildEnded(deps(), o)
		world.fire(REMOTE_ENDED, payload)
		return payload
	end
end

return ProjectileWorld
