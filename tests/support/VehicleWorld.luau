--!nonstrict
-- 6단계(6a) 차량 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다. 계약: docs/stages/stage-6a.md §9.1·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.vehicle 을 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 5b DetectFlightWorld 부품 위에 얹는다: opts.detectflight 를 안 주면 vehicle 이 detectflight 를 같이 켠다(→ 괴수·전투 부품까지 따라 켜진다).
-- 서버는 opts.scheduler 를 안 주면 true 로 켠다(기본 차량이 task.wait 로 배치마다 양보하고 잔해 제거가 task.delay 라서 가짜 시계가 필요하다).
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "VehicleService" },
--         vehicle = true,   -- 또는 { fakes = ..., fakeRelation = true, plan = false, bases = {...}, vehicles = {...}, fakeModelFactory = true,
--                           --        strictNetworkOwner = false, sitIgnoresDisabled = true, sitMovesCharacter = false, unseatOnDeath = false,
--                           --        trackRoots = false, registerRaycastTargets = false }
--     })
--     world.init(); world.start()
--     local player = world.addPlayer("A")
--     world.addHuman(player, { faction = "Military", position = Vector3.new(100, 21, 120) })      -- 5b. 진영 선택 + 인간 캐릭터
--     world.unlock(player, "Mil_Tank_T1")                                                          -- 가짜 ShopService 해금(UnlockChanged 발화)
--     local ok, code = world.summonVehicle(player, "Mil_Tank_T1")                                  -- = world.invoke(player, "Vehicle.Summon", itemId)
--     local vehicle = world.vehicles()[1]                                                          -- Tag.Vehicle 모델(등록 순서)
--     local seat = vehicle:FindFirstChild("SeatDriver")
--     world.trigger(world.seatPrompt(seat), player)                                                -- ProximityPrompt.Triggered(player) (+ 지연 큐 처리)
--     world.leaveSeat(player)                                                                      -- 점프로 내린 것처럼
--     world.step(1)                                                                                -- 서버 시계 1초(걸음마다 Heartbeat) — 5b
-- 더해지는 것(전부 opts.vehicle 일 때만):
--   · 좌석: Seat/VehicleSeat 가짜. Disabled(기본 false)·Occupant·Sit(humanoid)(Disabled 이거나 점유 중이면 아무 일도 없다 — 실제 엔진 동작은 Studio 확인 항목이라 보수적으로 막는다.
--     opts.vehicle.sitIgnoresDisabled = true 로 "Disabled 여도 Sit 는 된다" 쪽을 시험할 수 있다), 앉으면 캐릭터가 좌석 위로 옮겨지고(조용히, sitMovesCharacter) SeatWeld(Weld, Part0 = 좌석,
--     Part1 = 루트)가 자식으로 생기고 humanoid.SeatPart·humanoid.Sit(true)·좌석.Occupant 가 설정되며 Occupant 변경 시그널·humanoid.Seated(active, seat)가 발화한다.
--     내려오는 방법 = SeatWeld Destroy 또는 humanoid.Sit = false 또는 world.leaveSeat(player) 또는 캐릭터 사망(Died, unseatOnDeath)·파괴. 내려올 때 SeatPart = nil, Sit = false, SeatWeld 제거, Occupant = nil
--     순서로 일어난다. VehicleSeat 는 ThrottleFloat/SteerFloat/Throttle/Steer(기본 0). world.setThrottle(seat, t) · world.setSteer(seat, s).
--     world.touchSit(player, seat) = 걸어가다 닿아서 앉는 것(Disabled 가 아니고 비어 있을 때만 앉는다. 돌려주는 값: 앉았는가). Humanoid.RootPart 도 읽힌다(캐릭터가 만든 Humanoid 에 한해).
--   · ProximityPrompt 가짜: Enabled·HoldDuration·MaxActivationDistance·ActionText·ObjectText·KeyboardKeyCode·RequiresLineOfSight(엔진 기본값)와 Triggered·TriggerEnded 시그널.
--     world.trigger(prompt, player, { strict = true }) — strict 면 Enabled == false 인 프롬프트는 쏘지 않는다(정직한 클라이언트). 기본은 서버 신뢰 경계 시험용으로 무엇이든 쏜다.
--     핸들러가 yield 하면(동기 구간 위반) 오류. world.triggerSeat(player, seat) = world.trigger(world.seatPrompt(seat), player). 핸들러의 오류는 world.taskErrors 에 모인다.
--   · 네트워크 소유권: BasePart:SetNetworkOwner(player|nil)·GetNetworkOwner()·GetNetworkOwnershipAuto()·SetNetworkOwnershipAuto(). 실제 엔진처럼 용접(WeldConstraint)된 전체 어셈블리가 따라간다.
--     기본은 엄격하다: Player 도 nil 도 아닌 인자·workspace 밖 파트·앵커된 파트(용접된 것 포함)는 오류(strictNetworkOwner = false 면 끈다). 호출은 성공·실패 모두 world.networkOwnerCalls
--     { Part, Owner, Time, Ok, Error } 에 남고 world.networkOwnerOf(part) 로 현재 값을 읽는다.
--   · 폭발: Instance.new("Explosion") 가 엔진 기본값(BlastRadius 4·BlastPressure 500000·DestroyJointRadiusPercent 1·Visible)을 가지고, workspace 에 붙는 순간의 속성을 world.explosions() 가
--     { Instance, Position, BlastRadius, BlastPressure, DestroyJointRadiusPercent, Visible, Time } 로 기록한다("Parent 마지막" 규약 확인용). 폭발은 아무것도 밀거나 부수지 않는다.
--   · 공간 질의: workspace:GetPartBoundsInBox(cframe, size, overlapParams) — 축 정렬 박스(CFrame 의 위치만 쓴다, 회전 무시)와 CanQuery 가 false 가 아닌 workspace 파트의 겹침(면이 닿기만 하면 겹침이
--     아니다), Exclude/Include 필터 지원. 호출은 world.partBoundsBoxCalls { Index, CFrame, Size, FilterType, Filter, MaxParts, Result } 에 남는다. 차단 파트 주입: world.addBlocker(위치, 크기, 이름?)
--     (앵커된 CanCollide 파트) / world.removeBlocker(파트).
--     Model:GetBoundingBox() 는 PrimaryPart 가 회전돼 있으면 PrimaryPart 방향의 박스(실제 엔진과 같다)를, 회전이 없으면 5a 의 축 정렬 합집합을 돌려준다(그래서 패드 Yaw 로 놓인 차량의 전방 벡터를 읽을 수 있다).
--   · 조상 검색: FindFirstAncestor / FindFirstAncestorOfClass / FindFirstAncestorWhichIsA(없던 것을 vehicle 일 때만 더한다. 클라이언트에는 FindFirstChildWhichIsA 도).
--   · 순서 있는 기록: world.vehicleLog = { { Kind, Index, Time, ... } } — Kind = "Sit"·"SitRefused"·"TouchSit"·"SitSet"(humanoid.Sit 쓰기)·"Leave"·"SeatWeldRemoved"·"Pivot"(PivotTo 호출)·
--     "NetworkOwner"·"Trigger". world.vehicleLogOf(kind) · world.clearVehicleLog(). (예: 하차 = SeatWeldRemoved → SitSet(false) → Pivot 순서 확인)
--   · 차량 모델: Workspace/Vehicles 폴더(Names.Folder.Vehicles) 아래 Model 이 workspace 에 붙는 순간의 스냅샷이 world.vehicleAdds { Model, Parent, Tagged, Attrs, SeatCount, PromptCount, Pivot, Time }
--     로 남는다("태그·Attribute·프롬프트 다 붙인 뒤 Parent 마지막" 확인용). 그 모델의 PrimaryPart 는 world.trackRoot 로 쓰기 기록이 켜지고(trackRoots) 파트는 레이캐스트 표적이 된다
--     (registerRaycastTargets, 모델이 파괴되면 표적에서 빠진다). world.vehicles() = Tag.Vehicle 모델 · world.vehiclesFolder() · world.seatPrompt(seat).
--     ModelFactory.create 는 진짜 Placeholder 가 가짜 세계에서 그대로 돈다. 여기에 얹은 것: world.failVehicleCreate(true | function(id) → boolean | nil) 로 생성 실패 주입(오류를 던진다),
--     world.vehicleCreateCalls(만든 ID 목록), opts.vehicle.fakeModelFactory = true 면 차량 ID 는 Placeholder 대신 world.newVehicleModel(명세 직접 조립)을 쓴다.
--     world.newVehicleModel(차량ID, { position, yaw, parent }) = Assets/Vehicles 명세대로 Body·좌석·Muzzle(Attachment)을 조립한 Model(Attribute·태그 없음, AssetId·IsPlaceholder 만).
--   · 가짜 MapService(opts.vehicle.plan = false 가 아니면): 계획에 차량 시험용 Bases(SummonPads)·Spawn.Vehicles 가 더해진다 — VehicleWorld.defaultBases()/defaultVehiclePoints() 가 그 값이고,
--     world.fakes.MapService.setBases(기지 목록)·setSummonPads(기지ID, 패드 목록)·setVehicleSpawns(점 목록) 로 바꾼다. setReady(true) 는 Ready:Fire(true)(진짜와 같은 인자)를 쏜다.
--     높이 지형(D-377): getHeightGrid()(계획에 Terrain.Height 가 없으면 nil)·getGroundYAt(x, z)(기본 평지 = getGroundY(). setHeightField(함수 (x, z) → GroundY 위 높이 | nil)로 언덕·산·고지 기지를 흉내 낸다)·
--     setRoads(Roads 표)(다리 상판 시험: Bridges·Profiles). 진짜 MapService 와 같은 이름이라 서비스가 그대로 부른다.
--     가짜 ShopService: world.unlock(player, itemId) / world.lock(player, itemId). 가짜 SpawnService 는 5b 의 world.setPhase·setSpawnHeld 를 그대로 쓴다.
--   · 리모트 도우미: world.summonVehicle(player, itemId) · world.exitVehicle(player, ...)(Vehicle.Exit 이벤트) · world.vehicleState(player)(Vehicle.GetState).
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "VehicleDriveController" }, vehicle = true })   -- detectflight(→ monster)를 같이 켠다
--     world.boot()
--     world.addLocalHuman({ faction = "Military", position = Vector3.new(0, 5, 0) })                 -- 내 캐릭터 + Player Attribute Faction·SpawnPhase("Alive")
--     local vehicle, seats = world.addVehicleModel("Mil_Tank_T1", { position = Vector3.new(0, 3, 0), yaw = 90 })   -- Assets/Vehicles 명세 + Attribute·좌석 역할·Tag.Vehicle
--     world.seatLocal(seats.SeatDriver)                                                              -- Humanoid.SeatPart 설정 + Seated(true, seat) (world.unseatLocal() 로 내림)
--     world.setThrottle(seats.SeatDriver, 1); world.setSteer(seats.SeatDriver, -1)                    -- VehicleSeat 입력
--     world.step(0.1)                                                                                -- Heartbeat → 컨트롤러가 LinearVelocity/AngularVelocity 를 쓴다
--     world.lastWrite(constraint, "PlaneVelocity")                                                   -- (5b) 제약 속성 쓰기 기록. AngularVelocity 도 같은 도우미가 기록한다
--     world.integrateVehicle(vehicle, 0.1)                                                           -- 제약이 만든 속도·각속도대로 차량을 옮기고(단순 적분) 실제 속도를 반영한다
-- 더해지는 것:
--   · Seat·VehicleSeat 는 BasePart 계열이다(IsA("BasePart")·Position). Humanoid 에 Seated 시그널·Sit(false)·SeatPart(nil) 가 있다. 파트는 AssemblyLinearVelocity/AssemblyAngularVelocity(기본 0)를 가진다.
--     VehicleSeat 는 ThrottleFloat/SteerFloat/Throttle/Steer(기본 0), Seat 는 Disabled(false).
--   · Instance.new("AngularVelocity") 도 5b 의 LinearVelocity 처럼 기록된다: world.createdInstances/liveInstances/peakLive/liveCount("AngularVelocity"), world.writesOf/lastWrite/clearWrites(제약).
--   · world.setVehicleAttr(모델, 이름, 값) · world.setAssemblyVelocity(모델, 속도) · world.setThrottle/setSteer(좌석, 값). 서버→클라이언트 리모트는 없다(상태는 Attribute·Humanoid.SeatPart).
--   · Net.invokeServer 가짜 응답: Vehicle.GetState 기본 응답 = 새 번호(Seq 자동 증가)의 스냅샷(world.vehicleSnapshot()), Vehicle.Summon 기본 응답 = (true, "Ok").
--     world.setSnapshot(표 | 함수 | false(= nil 응답) | nil(= 자동 스냅샷)) · world.setSummonResult(ok, code) · world.vehicleSnapshot({ Seq, Pads = { Ground = "Busy" }, CooldownEndsAt, CurrentVehicleId }) 로 스냅샷 표를 만든다.
--     world.server[이름] 에 직접 함수를 넣으면 그것이 우선한다(기존 규약). 호출 기록은 world.requestsTo("Vehicle.Summon") 등(기존).
--   · 키 입력 world.key("V")·world.keyDown/keyUp(5b), 좌석 입력 world.setThrottle/setSteer, world.setMoveDirection(5b), world.killHumanoid(5b), world.setFaction/setPhase(5b).
-- ■ 6b 확장(순수 도우미 하나만 더했다. 세계 설치는 tests/support/ProjectileWorld.luau)
--   VehicleWorld.rigidMove(parts, from, to) = 파트 목록을 from 자세에서 to 자세로 강체 이동(차체 CFrame 을 정하면 포탑·좌석이 함께 따라간다 — world.setVehicleCFrame 이 쓴다).
--   차량 모델 조립(buildModel·world.newVehicleModel·world.addVehicleModel)은 Assets/Vehicles 의 Spec.Parts 를 그대로 돌기 때문에 Turret(Kind = Part) 파트도 Body 에 WeldConstraint 로 붙어 생긴다.
-- 흉내 내지 않는 것: 물리(integrateVehicle 은 제약 속도 × 시간의 단순 적분, 충돌·중력·마찰 없음), 실제 Seat 접촉 앉기·SeatWeld 물리, 회전한 파트의 정확한 충돌 상자(GetPartBoundsInBox 는 축 정렬),
--   ProximityPrompt 의 거리·시선·누르는 시간 판정(world.trigger 가 곧바로 쏜다), 네트워크 소유권의 실제 이전 지연, 폭발의 실제 효과, 엔진이 앉은 캐릭터를 자동으로 움직이는 것.

local MapWorld = require("./MapWorld")
local DetectFlightWorld = require("./DetectFlightWorld") -- CFrame.Rotation·CFrame.lookAt 보강이 이 모듈을 읽을 때 일어난다

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local VehicleWorld = {}

local EPSILON = 1e-6 -- 박스 겹침·회전 판정의 오차(시험 편의 값)
local SIT_RISE = 2 -- 앉으면 캐릭터 루트를 좌석 위로 올리는 높이(시험 편의 값, DetectFlightWorld.seat 의 move 와 같다)
local PAD_SIZE_GROUND = 20 -- 가짜 지상 패드 한 변(Assets/Map 의 지상 패드 20x20 에 맞춘 시험 편의 값)
local PAD_SIZE_AIR = 40 -- 가짜 항공 패드 한 변(항공 패드 40x40)
local BLOCKER_SIZE = { 4, 6, 4 } -- addBlocker 기본 크기(시험 편의 값)
local BASE_PART_CLASSES = {
	Part = true,
	MeshPart = true,
	WedgePart = true,
	CornerWedgePart = true,
	TrussPart = true,
	Seat = true,
	VehicleSeat = true,
	SpawnLocation = true,
}
local SEAT_CLASSES = { Seat = true, VehicleSeat = true }

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

----------------------------------------------------------------------
-- 순수 도우미: 계획(패드·기본 차량 점)
----------------------------------------------------------------------

-- 3b 계획의 소환 패드 모양({ Id, Kind, Center = { x, z }, Yaw, Size = { w, d } })을 얼려서 만든다.
function VehicleWorld.pad(id, kind, x, z, yaw)
	local side = kind == "Air" and PAD_SIZE_AIR or PAD_SIZE_GROUND
	return table.freeze({
		Id = id,
		Kind = kind,
		Center = table.freeze({ x = x, z = z }),
		Yaw = yaw or 0,
		Size = table.freeze({ w = side, d = side }),
	})
end

-- 7a: 3a BaseLayout 의 함선 소환 지점 모양({ Id, Center = { x, z }, Yaw })을 얼려서 만든다.
function VehicleWorld.shipSpawn(id, x, z, yaw)
	return table.freeze({
		Id = id,
		Center = table.freeze({ x = x, z = z }),
		Yaw = yaw or 0,
	})
end

-- 3a BaseLayout.Base 의 차량 시험에 필요한 부분({ Id, Kind, Center, Yaw, SpawnPads, SummonPads, ShipSpawns })
-- 7a: shipSpawns(선택, VehicleWorld.shipSpawn 목록)를 주면 ShipSpawns 에 넣는다(안 주면 빈 목록 — 기존 동작 그대로).
function VehicleWorld.base(id, kind, x, z, yaw, summonPads, shipSpawns)
	return table.freeze({
		Id = id,
		Kind = kind,
		Center = table.freeze({ x = x, z = z }),
		Yaw = yaw or 0,
		SpawnPads = table.freeze({}),
		SummonPads = table.freeze(table.clone(summonPads or {})),
		ShipSpawns = table.freeze(table.clone(shipSpawns or {})),
	})
end

-- 3a SpawnPlan.SpawnPoint 의 차량 지점({ Id, Zone, x, z, Yaw, Surface })
function VehicleWorld.vehiclePoint(id, x, z, yaw, surface, zone)
	return table.freeze({
		Id = id,
		Zone = zone or "CS:Z1-1",
		x = x,
		z = z,
		Yaw = yaw or 0,
		Surface = surface or "Road",
	})
end

-- 기본 시험 기지 둘(좌표는 시험용). BaseA: 지상 패드 SM01 (100,130)·SM02 (130,130, Yaw 90)·항공 패드 SM03 (100,200). BaseB: 지상 패드 SM01 (-100,-130, Yaw 180).
function VehicleWorld.defaultBases()
	return {
		VehicleWorld.base("BaseA", "Ground", 100, 100, 0, {
			VehicleWorld.pad("BaseA/SM01", "Ground", 100, 130, 0),
			VehicleWorld.pad("BaseA/SM02", "Ground", 130, 130, 90),
			VehicleWorld.pad("BaseA/SM03", "Air", 100, 200, 0),
		}),
		VehicleWorld.base("BaseB", "Air", -100, -100, 90, {
			VehicleWorld.pad("BaseB/SM01", "Ground", -100, -130, 180),
		}),
	}
end

-- 기본 차량 스폰 지점 6개(도로 4 + 육지 2, 시험용 좌표)
function VehicleWorld.defaultVehiclePoints()
	return {
		VehicleWorld.vehiclePoint("V:0001", 20, 10, 0, "Road"),
		VehicleWorld.vehiclePoint("V:0002", 50, 10, 90, "Road"),
		VehicleWorld.vehiclePoint("V:0003", -20, 10, 180, "Land"),
		VehicleWorld.vehiclePoint("V:0004", -50, 10, 270, "Road"),
		VehicleWorld.vehiclePoint("V:0005", 20, -40, 0, "Road"),
		VehicleWorld.vehiclePoint("V:0006", 50, -40, 90, "Land"),
	}
end

-- 계획의 얕은 복사본(얼림). o.bases 가 있으면 Bases 를, o.vehicles 가 있으면 Spawn.Vehicles 를 바꾼다. 원본은 그대로다.
function VehicleWorld.withVehicles(plan, o)
	local spawn = table.clone(plan.Spawn)
	if o.vehicles ~= nil then
		spawn.Vehicles = table.freeze(table.clone(o.vehicles))
	end
	local out = table.clone(plan)
	out.Spawn = table.freeze(spawn)
	if o.bases ~= nil then
		out.Bases = table.freeze(table.clone(o.bases))
	end
	return table.freeze(out)
end

-- vehicle 옵션에서 5b detectflight 옵션을 만든다(opts.detectflight 를 안 줬을 때). fakes 가 nil 이면 5b 의 기본 가짜 서비스를 쓴다.
function VehicleWorld.detectflightOptions(vehicleOpts)
	return {
		fakes = vehicleOpts.fakes,
		diedMode = vehicleOpts.diedMode,
		spawnPoints = vehicleOpts.spawnPoints,
		fakeRelation = vehicleOpts.fakeRelation,
	}
end

----------------------------------------------------------------------
-- 순수 도우미: 상자 겹침·방향 있는 경계 상자
----------------------------------------------------------------------

-- 축 정렬 상자 두 개가 겹치는가. 면이 닿기만 하면(겹친 깊이 <= 오차) 겹침이 아니다. 중심은 Vector3, 크기는 Vector3.
function VehicleWorld.boxesOverlap(centerA, sizeA, centerB, sizeB)
	for _, axis in { "X", "Y", "Z" } do
		local reach = (sizeA[axis] + sizeB[axis]) / 2
		if math.abs(centerA[axis] - centerB[axis]) >= reach - EPSILON then
			return false
		end
	end
	return true
end

-- 회전이 없는(항등) CFrame 인가
function VehicleWorld.isUnrotated(frame)
	return math.abs(frame.RightVector.X - 1) < EPSILON
		and math.abs(frame.UpVector.Y - 1) < EPSILON
		and math.abs(frame.LookVector.Z + 1) < EPSILON
end

-- frame(기준 방향·위치) 방향으로 정렬한 parts({ Size, CFrame }) 의 경계 상자. 돌려주는 값: CFrame(방향 = frame 의 회전), Vector3(크기). 파트가 없으면 (frame, 0 벡터).
-- 파트가 회전돼 있으면 여덟 꼭짓점을 frame 좌표로 옮겨 잰다.
function VehicleWorld.orientedBounds(frame, parts)
	if #parts == 0 then
		return frame, Vector3.zero
	end
	local minX, minY, minZ = math.huge, math.huge, math.huge
	local maxX, maxY, maxZ = -math.huge, -math.huge, -math.huge
	for _, part in parts do
		local size = part.Size
		for _, sx in { -0.5, 0.5 } do
			for _, sy in { -0.5, 0.5 } do
				for _, sz in { -0.5, 0.5 } do
					local corner = part.CFrame * Vector3.new(size.X * sx, size.Y * sy, size.Z * sz)
					local local3 = frame:PointToObjectSpace(corner)
					minX, maxX = math.min(minX, local3.X), math.max(maxX, local3.X)
					minY, maxY = math.min(minY, local3.Y), math.max(maxY, local3.Y)
					minZ, maxZ = math.min(minZ, local3.Z), math.max(maxZ, local3.Z)
				end
			end
		end
	end
	local center = Vector3.new((minX + maxX) / 2, (minY + maxY) / 2, (minZ + maxZ) / 2)
	return frame * CFrame.new(center), Vector3.new(maxX - minX, maxY - minY, maxZ - minZ)
end

-- 6b: parts(Size·CFrame 를 가진 가짜 파트 목록)를 from 자세에서 to 자세로 같은 변환으로 옮긴다(강체 이동: 파트들 사이의 상대 자세는 그대로).
-- 예) 차체 Body 의 CFrame 을 from, 새로 두고 싶은 CFrame 을 to 로 주면 포탑·좌석이 함께 옮겨진다. 돌려주는 값: 없음(파트의 CFrame 을 제자리에서 바꾼다)
function VehicleWorld.rigidMove(parts, from, to)
	local delta = to * from:Inverse()
	for _, part in parts do
		part.CFrame = delta * part.CFrame
	end
end

----------------------------------------------------------------------
-- 순수 도우미: Assets/Vehicles 명세로 차량 모델 조립
-- env = { new(className, name) → 인스턴스, assets(Assets/Vehicles 표), data(Data/Vehicles 표) }, o = { position, yaw(도) }
-- 돌려주는 값: Model(PrimaryPart = Body), 좌석 표 { [파트 이름] = 좌석 }, Body. Attribute 는 AssetId·IsPlaceholder 뿐이다(ModelFactory 와 같다).
----------------------------------------------------------------------
function VehicleWorld.buildModel(env, vehicleId, o)
	o = o or {}
	local spec = env.assets[vehicleId]
	if spec == nil then
		error("VehicleWorld.buildModel: Assets/Vehicles 에 없는 차량 ID: " .. tostring(vehicleId), 2)
	end
	local frame = CFrame.new(o.position or Vector3.zero) * CFrame.Angles(0, math.rad(o.yaw or 0), 0)
	local model = env.new("Model", vehicleId)
	local body = env.new("Part", "Body")
	body.Size = Vector3.new(spec.Size[1], spec.Size[2], spec.Size[3])
	body.CFrame = frame
	body.Anchored = false
	body.Parent = model
	model.PrimaryPart = body
	local seats = {}
	for _, partSpec in spec.Parts or {} do
		local offset = Vector3.new(partSpec.Offset[1], partSpec.Offset[2], partSpec.Offset[3])
		if partSpec.Kind == "Attachment" then
			local attachment = env.new("Attachment", partSpec.Name)
			attachment.CFrame = CFrame.new(offset)
			attachment.Parent = body
		else
			local part = env.new(partSpec.Kind, partSpec.Name)
			local size = partSpec.Size or { 2, 1, 2 }
			part.Size = Vector3.new(size[1], size[2], size[3])
			part.CFrame = frame * CFrame.new(offset)
			part.Anchored = false
			part.Parent = model
			local weld = env.new("WeldConstraint", "WeldConstraint")
			weld.Part0 = body
			weld.Part1 = part
			weld.Parent = part
			if SEAT_CLASSES[partSpec.Kind] then
				seats[partSpec.Name] = part
			end
		end
	end
	model:SetAttribute("AssetId", vehicleId)
	model:SetAttribute("IsPlaceholder", true)
	return model, seats, body
end

-- 조상 사슬 검색(FindFirstAncestor / FindFirstAncestorOfClass / FindFirstAncestorWhichIsA). 기존 가짜 Instance 에는 없어서 vehicle 일 때만 더한다.
-- "좌석의 조상 Model 에서 차량 찾기"(VehicleService.getVehicleOf·클라이언트 HUD)가 쓸 수 있다. 이미 있으면 덮어쓰지 않는다.
local function installAncestorMethods(methods)
	local function search(self, matches)
		local current = self.Parent
		while current ~= nil do
			if matches(current) then
				return current
			end
			current = current.Parent
		end
		return nil
	end
	if methods.FindFirstAncestor == nil then
		function methods.FindFirstAncestor(self, name)
			return search(self, function(candidate)
				return candidate.Name == name
			end)
		end
	end
	if methods.FindFirstAncestorOfClass == nil then
		function methods.FindFirstAncestorOfClass(self, className)
			return search(self, function(candidate)
				return candidate.ClassName == className
			end)
		end
	end
	if methods.FindFirstAncestorWhichIsA == nil then
		function methods.FindFirstAncestorWhichIsA(self, className)
			return search(self, function(candidate)
				return candidate:IsA(className)
			end)
		end
	end
end

----------------------------------------------------------------------
-- 서버 가짜 서비스 확장(ServiceWorld 가 world.fakes 를 만든 직후, 서비스를 읽기 전에 부른다)
----------------------------------------------------------------------
function VehicleWorld.extendFakes(world, fakes, vehicleOpts, mockData)
	if mockData then
		local profiles = {}
		local function profileOf(player)
			if profiles[player] == nil then
				profiles[player] = { Points = 100000, Stats = { PointsSpent = 0 } }
			end
			return profiles[player]
		end
		fakes.DataService = {
			query = function(player, fn)
				return true, fn(profileOf(player))
			end,
			mutate = function(player, fn)
				return true, fn(profileOf(player))
			end,
		}
		function world.setSummonPoints(player, points)
			profileOf(player).Points = points
		end
		function world.getSummonPoints(player)
			return profileOf(player).Points
		end
	end
	local mapFake = fakes.MapService
	if mapFake ~= nil then
		if vehicleOpts.plan ~= false and mapFake.plan ~= nil then
			mapFake.plan = VehicleWorld.withVehicles(mapFake.plan, {
				bases = vehicleOpts.bases or VehicleWorld.defaultBases(),
				vehicles = vehicleOpts.vehicles or VehicleWorld.defaultVehiclePoints(),
			})
		end

		local function needPlan()
			if mapFake.plan == nil then
				error("가짜 MapService 에 계획이 없다", 3)
			end
		end

		-- 기지 목록을 통째로 바꾼다
		function mapFake.setBases(bases)
			needPlan()
			mapFake.plan = VehicleWorld.withVehicles(mapFake.plan, { bases = bases })
		end

		-- 기지 하나의 SummonPads 를 바꾼다(없는 기지면 오류)
		function mapFake.setSummonPads(baseId, pads)
			needPlan()
			local bases, found = {}, false
			for _, base in mapFake.plan.Bases do
				if base.Id == baseId then
					local copy = table.clone(base)
					copy.SummonPads = table.freeze(table.clone(pads))
					table.insert(bases, table.freeze(copy))
					found = true
				else
					table.insert(bases, base)
				end
			end
			if not found then
				error("setSummonPads: 계획에 없는 기지: " .. tostring(baseId), 2)
			end
			mapFake.plan = VehicleWorld.withVehicles(mapFake.plan, { bases = bases })
		end

		-- plan.Spawn.Vehicles 를 바꾼다
		function mapFake.setVehicleSpawns(points)
			needPlan()
			mapFake.plan = VehicleWorld.withVehicles(mapFake.plan, { vehicles = points })
		end

		-- 진짜 MapService.Ready 는 Ready:Fire(true) 로 쏜다(성공 여부 인자)
		function mapFake.setReady(on)
			mapFake.ready = on ~= false
			if mapFake.ready then
				mapFake.Ready:Fire(true)
			end
		end

		-- 높이 지형(D-377 2단계) 조회: 진짜 MapService.getHeightGrid / getGroundYAt 와 같은 이름. 기본은 평지(높이 0)라 getGroundYAt(x, z) = getGroundY() 이다.
		--   mapFake.setHeightField(함수 또는 nil): 함수(x, z) → "GroundY 위 높이"로 언덕·산·고지 기지를 흉내 낸다(순수 시험 입력. 계획의 격자 대신). nil 이면 평지로 되돌린다.
		--   mapFake.setRoads(roads): 계획의 Roads(Bridges·Profiles)를 바꾼다(다리 상판 시험).
		if mapFake.getHeightGrid == nil then
			function mapFake.getHeightGrid()
				local plan = mapFake.plan
				if plan ~= nil and plan.Terrain ~= nil then
					return plan.Terrain.Height
				end
				return nil
			end
		end
		local inheritedGroundYAt = mapFake.getGroundYAt
		mapFake.heightField = nil
		function mapFake.getGroundYAt(x, z)
			local field = mapFake.heightField
			if field ~= nil then
				return mapFake.getGroundY() + field(x, z)
			end
			if inheritedGroundYAt ~= nil then
				return inheritedGroundYAt(x, z)
			end
			return mapFake.getGroundY()
		end
		function mapFake.setHeightField(field)
			mapFake.heightField = field
		end
		function mapFake.setRoads(roads)
			needPlan()
			local out = table.clone(mapFake.plan)
			out.Roads = table.freeze(roads)
			mapFake.plan = table.freeze(out)
		end
	end

	-- ModelFactory.create 를 감싼다: 호출 기록·실패 주입·(옵션) 명세 직접 조립. 모듈 표를 제자리에서 고치므로 서비스가 같은 표를 쓴다.
	local factory = world.load("Shared/ModelFactory")
	local baseCreate = factory.create
	world.vehicleCreateFailure = nil
	world.vehicleCreateCalls = {}
	factory.create = function(id)
		table.insert(world.vehicleCreateCalls, id)
		local failure = world.vehicleCreateFailure
		if failure ~= nil then
			local fail = failure
			if type(failure) == "function" then
				fail = failure(id)
			end
			if fail == true then
				error("가짜 ModelFactory 생성 실패: " .. tostring(id), 2)
			end
		end
		if vehicleOpts.fakeModelFactory == true and world.load("Shared/Data/Vehicles").Info[id] ~= nil then
			return (world.newVehicleModel(id))
		end
		return baseCreate(id)
	end
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.vehicle 일 때 5b 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다). hooks = { methods, isLive }
----------------------------------------------------------------------
function VehicleWorld.installServer(world, vehicleOpts, hooks)
	local methods = hooks.methods
	local isLive = hooks.isLive
	world.vehicleOpts = vehicleOpts
	installAncestorMethods(methods)
	local strictOwner = vehicleOpts.strictNetworkOwner ~= false
	local sitIgnoresDisabled = vehicleOpts.sitIgnoresDisabled == true
	local sitMoves = vehicleOpts.sitMovesCharacter ~= false
	local unseatOnDeath = vehicleOpts.unseatOnDeath ~= false

	-- 모듈은 여기서 미리 읽어 둔다: 처음 읽는 require 는 fs.readFile(yield)을 부르는데, 아래 훅은 Parent 쓰기(메타메서드)·서버 콜백 안에서 불려서 그때는 yield 할 수 없다.
	local namesModule = world.load("Shared/Names")
	world.load("Shared/Assets/Vehicles")
	world.load("Shared/Data/Vehicles")
	local function names()
		return namesModule
	end

	----- 순서 있는 기록 -----
	world.vehicleLog = {}

	local function log(kind, fields)
		fields = fields or {}
		fields.Kind = kind
		fields.Index = #world.vehicleLog + 1
		fields.Time = world.serverTime
		table.insert(world.vehicleLog, fields)
		return fields
	end

	-- 그 종류의 기록(쓴 순서의 사본)
	function world.vehicleLogOf(kind)
		local out = {}
		for _, entry in world.vehicleLog do
			if entry.Kind == kind then
				table.insert(out, entry)
			end
		end
		return out
	end

	function world.clearVehicleLog()
		table.clear(world.vehicleLog)
	end

	----- 가짜 Humanoid 보강: Sit·RootPart·Seated, 내려오기 -----
	local leaving = setmetatable({}, { __mode = "k" }) -- 좌석 → 내려오는 중(재진입 방지)
	local bound = setmetatable({}, { __mode = "k" }) -- Humanoid → { Sit = boolean }

	local function rootOfHumanoid(humanoid)
		local character = humanoid.Parent
		if character == nil then
			return nil
		end
		return character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
	end

	-- 좌석에서 내려오게 한다: SeatPart = nil → Sit = false → SeatWeld 제거 → Occupant = nil → Seated(false). 돌려주는 값: 내려왔는가
	local function doLeave(seat, humanoid, why)
		if leaving[seat] then
			return false
		end
		leaving[seat] = true
		local state = bound[humanoid]
		humanoid.SeatPart = nil
		if state ~= nil then
			state.Sit = false
		end
		log("Leave", { Seat = seat, Humanoid = humanoid, Why = why })
		local weld = seat:FindFirstChild("SeatWeld")
		if weld ~= nil then
			weld:Destroy()
		end
		seat.Occupant = nil
		local seated = humanoid.Seated
		if seated ~= nil then
			seated:Fire(false, nil)
		end
		leaving[seat] = nil
		return true
	end

	local function bindHumanoid(humanoid)
		local existing = bound[humanoid]
		if existing ~= nil then
			return existing
		end
		local state = { Sit = false }
		bound[humanoid] = state
		world.defineGetter(humanoid, "Sit", function()
			return state.Sit
		end)
		world.defineSetter(humanoid, "Sit", function(value)
			log("SitSet", { Humanoid = humanoid, Value = value })
			state.Sit = value
			if value == false and humanoid.SeatPart ~= nil then
				doLeave(humanoid.SeatPart, humanoid, "SitFalse")
			end
		end)
		world.defineGetter(humanoid, "RootPart", function()
			return rootOfHumanoid(humanoid)
		end)
		if humanoid.Seated == nil then
			humanoid.Seated = world.newSignal()
		end
		if unseatOnDeath and humanoid.Died ~= nil then
			humanoid.Died:Connect(function()
				if humanoid.SeatPart ~= nil then
					doLeave(humanoid.SeatPart, humanoid, "Died")
				end
			end)
		end
		humanoid.Destroying:Connect(function()
			if humanoid.SeatPart ~= nil then
				doLeave(humanoid.SeatPart, humanoid, "Destroyed")
			end
		end)
		return state
	end

	-- 앉힌다(검사 없음): 캐릭터를 좌석 위로 옮기고 SeatWeld·SeatPart·Sit·Occupant 를 정한다
	local function sitOn(seat, humanoid)
		local state = bindHumanoid(humanoid)
		local root = rootOfHumanoid(humanoid)
		local weld = world.newInstance("Weld", "SeatWeld")
		weld.Part0 = seat
		weld.Part1 = root
		weld.Parent = seat
		local character = humanoid.Parent
		if sitMoves and character ~= nil and character.PrimaryPart ~= nil then
			world.moveCharacter(character, seat.Position + Vector3.new(0, SIT_RISE, 0))
		end
		humanoid.SeatPart = seat
		state.Sit = true
		log("Sit", { Seat = seat, Humanoid = humanoid })
		seat.Occupant = humanoid
		local seated = humanoid.Seated
		if seated ~= nil then
			seated:Fire(true, seat)
		end
	end

	-- Seat:Sit(humanoid) / VehicleSeat:Sit(humanoid)
	local function seatSit(self, humanoid)
		if humanoid == nil or humanoid.ClassName ~= "Humanoid" then
			error("Seat:Sit 의 인자는 Humanoid 여야 한다", 2)
		end
		if self.Disabled == true and not sitIgnoresDisabled then
			log("SitRefused", { Seat = self, Humanoid = humanoid, Reason = "Disabled" })
			return
		end
		if self.Occupant ~= nil then
			log("SitRefused", { Seat = self, Humanoid = humanoid, Reason = "Occupied" })
			return
		end
		if humanoid.SeatPart ~= nil then
			doLeave(humanoid.SeatPart, humanoid, "Resit")
		end
		sitOn(self, humanoid)
	end

	----- 네트워크 소유권 -----
	world.networkOwnerCalls = {}
	local ownerState = setmetatable({}, { __mode = "k" }) -- 파트 → { Owner = Player?, Auto = boolean }

	-- part 와 WeldConstraint 로 이어진 파트 전부(part 포함). 맨 위(폴더·workspace 바로 아래) 조상 아래의 용접만 본다.
	local function weldedAssembly(part)
		local top = part
		while top.Parent ~= nil and top.Parent ~= world.workspace and top.Parent.ClassName ~= "Folder" do
			top = top.Parent
		end
		local welds = {}
		for _, descendant in top:GetDescendants() do
			if descendant.ClassName == "WeldConstraint" then
				table.insert(welds, descendant)
			end
		end
		local seen = { [part] = true }
		local queue = { part }
		local head = 1
		while head <= #queue do
			local current = queue[head]
			head += 1
			for _, weld in welds do
				local other = nil
				if weld.Part0 == current then
					other = weld.Part1
				elseif weld.Part1 == current then
					other = weld.Part0
				end
				if other ~= nil and not seen[other] then
					seen[other] = true
					table.insert(queue, other)
				end
			end
		end
		return queue
	end

	local function setNetworkOwner(self, player)
		local entry = { Part = self, Owner = player, Time = world.serverTime, Ok = true }
		if player ~= nil and (type(player) ~= "table" or player.ClassName ~= "Player") then
			entry.Ok, entry.Error = false, "SetNetworkOwner: 인자는 Player 또는 nil 이어야 한다"
		elseif strictOwner then
			if not self:IsDescendantOf(world.workspace) then
				entry.Ok, entry.Error =
					false, "SetNetworkOwner: workspace 밖의 파트에는 쓸 수 없다(실제 엔진은 오류)"
			else
				for _, member in weldedAssembly(self) do
					if member.Anchored == true then
						entry.Ok, entry.Error =
							false,
							"SetNetworkOwner: 앵커된 파트(또는 앵커된 파트와 용접된 파트)에는 쓸 수 없다(실제 엔진은 오류)"
						break
					end
				end
			end
		end
		table.insert(world.networkOwnerCalls, entry)
		log("NetworkOwner", { Part = self, Owner = player, Ok = entry.Ok })
		if not entry.Ok then
			error(entry.Error, 2)
		end
		for _, member in weldedAssembly(self) do
			ownerState[member] = { Owner = player, Auto = false }
		end
	end

	local function getNetworkOwner(self)
		local entry = ownerState[self]
		if entry == nil then
			return nil
		end
		return entry.Owner
	end

	local function getNetworkOwnershipAuto(self)
		local entry = ownerState[self]
		return entry == nil or entry.Auto
	end

	local function setNetworkOwnershipAuto(self)
		for _, member in weldedAssembly(self) do
			ownerState[member] = nil
		end
	end

	-- 파트의 현재 소유자(nil = 서버)
	function world.networkOwnerOf(part)
		return getNetworkOwner(part)
	end

	----- 인스턴스 생성 보강: 클래스마다 엔진 기본값·메서드를 붙인다 -----
	local baseNewInstance = world.newInstance

	local function setupInstance(instance, className)
		if BASE_PART_CLASSES[className] then
			instance.AssemblyLinearVelocity = Vector3.zero
			instance.AssemblyAngularVelocity = Vector3.zero
			instance.SetNetworkOwner = setNetworkOwner
			instance.GetNetworkOwner = getNetworkOwner
			instance.GetNetworkOwnershipAuto = getNetworkOwnershipAuto
			instance.SetNetworkOwnershipAuto = setNetworkOwnershipAuto
		end
		if SEAT_CLASSES[className] then
			instance.Disabled = false
			instance.Sit = seatSit
			if className == "VehicleSeat" then
				instance.ThrottleFloat = 0
				instance.SteerFloat = 0
				instance.Throttle = 0
				instance.Steer = 0
			end
			instance.ChildRemoved:Connect(function(child)
				if child.Name == "SeatWeld" then
					log("SeatWeldRemoved", { Seat = instance })
					local occupant = instance.Occupant
					if occupant ~= nil and not leaving[instance] then
						doLeave(instance, occupant, "WeldRemoved")
					end
				end
			end)
		elseif className == "ProximityPrompt" then
			instance.Enabled = true
			instance.HoldDuration = 0
			instance.MaxActivationDistance = 10
			instance.ActionText = ""
			instance.ObjectText = ""
			instance.RequiresLineOfSight = true
			instance.KeyboardKeyCode = world.Enum.KeyCode.E
			instance.Triggered = world.newSignal()
			instance.TriggerEnded = world.newSignal()
		elseif className == "Explosion" then
			instance.BlastRadius = 4
			instance.BlastPressure = 500000
			instance.DestroyJointRadiusPercent = 1
			instance.Position = Vector3.zero
			instance.Visible = true
			instance.Hit = world.newSignal()
		end
	end

	function world.newInstance(className, name)
		local instance = baseNewInstance(className, name)
		setupInstance(instance, className)
		return instance
	end

	----- 부모가 바뀔 때: 폭발 기록·차량 모델 스냅샷 -----
	world.vehicleAdds = {}
	local explosionLog = {}
	local seenExplosion = setmetatable({}, { __mode = "k" })

	local function countByClass(model, className)
		local count = 0
		for _, descendant in model:GetDescendants() do
			if descendant.ClassName == className then
				count += 1
			end
		end
		return count
	end

	local function onVehicleModel(model)
		local seatCount = 0
		for _, descendant in model:GetDescendants() do
			if SEAT_CLASSES[descendant.ClassName] then
				seatCount += 1
			end
		end
		local primary = model.PrimaryPart
		table.insert(world.vehicleAdds, {
			Model = model,
			Parent = model.Parent,
			Tagged = world.CollectionService:HasTag(model, names().Tag.Vehicle),
			Attrs = model:GetAttributes(),
			SeatCount = seatCount,
			PromptCount = countByClass(model, "ProximityPrompt"),
			Pivot = primary ~= nil and model:GetPivot().Position or nil,
			Time = world.serverTime,
		})
		if primary ~= nil and vehicleOpts.trackRoots ~= false then
			world.trackRoot(model)
		end
		if vehicleOpts.registerRaycastTargets ~= false then
			local registered = {}
			for _, descendant in model:GetDescendants() do
				if descendant.Size ~= nil and descendant.CFrame ~= nil then
					world.addTarget(descendant)
					table.insert(registered, descendant)
				end
			end
			model.Destroying:Connect(function()
				for _, part in registered do
					world.removeTarget(part)
				end
			end)
		end
	end

	local baseParentHook = world.parentHook
	world.parentHook = function(instance)
		if baseParentHook ~= nil then
			baseParentHook(instance)
		end
		local parent = instance.Parent
		if parent == nil then
			return
		end
		local className = instance.ClassName
		if className == "Explosion" and not seenExplosion[instance] and isLive(instance) then
			seenExplosion[instance] = true
			table.insert(explosionLog, {
				Instance = instance,
				Position = instance.Position,
				BlastRadius = instance.BlastRadius,
				BlastPressure = instance.BlastPressure,
				DestroyJointRadiusPercent = instance.DestroyJointRadiusPercent,
				Visible = instance.Visible,
				Time = world.serverTime,
			})
		elseif className == "Model" and parent.Name == names().Folder.Vehicles and isLive(instance) then
			onVehicleModel(instance)
		end
	end

	-- 폭발 기록(workspace 에 붙은 순서의 사본)
	function world.explosions()
		return table.clone(explosionLog)
	end

	function world.clearExplosions()
		table.clear(explosionLog)
	end

	----- PivotTo 기록 -----
	local basePivotTo = methods.PivotTo
	function methods.PivotTo(self, target)
		log("Pivot", { Instance = self, Target = target })
		return basePivotTo(self, target)
	end

	----- Model:GetBoundingBox: PrimaryPart 가 회전돼 있으면 그 방향의 상자 -----
	local baseBoundingBox = methods.GetBoundingBox
	function methods.GetBoundingBox(self)
		local primary = self.PrimaryPart
		if primary == nil or primary.CFrame == nil or VehicleWorld.isUnrotated(primary.CFrame) then
			return baseBoundingBox(self)
		end
		local parts = {}
		for _, descendant in self:GetDescendants() do
			if descendant.Size ~= nil and descendant.CFrame ~= nil and descendant.ClassName ~= "Terrain" then
				table.insert(parts, descendant)
			end
		end
		return VehicleWorld.orientedBounds(primary.CFrame, parts)
	end

	----- workspace:GetPartBoundsInBox -----
	world.partBoundsBoxCalls = {}

	local function matchesFilter(part, list)
		for _, entry in list do
			local current = part
			while current ~= nil do
				if current == entry then
					return true
				end
				current = current.Parent
			end
		end
		return false
	end

	local function collectQueryParts(root, out)
		for _, child in root:GetChildren() do
			if child.ClassName ~= "Terrain" and child.Size ~= nil and child.CFrame ~= nil then
				table.insert(out, child)
			end
			collectQueryParts(child, out)
		end
	end

	world.workspace.GetPartBoundsInBox = function(_self, cframe, size, params)
		if MapWorld.typeof(cframe) ~= "CFrame" then
			error("가짜 GetPartBoundsInBox: cframe 은 CFrame 이어야 한다", 2)
		end
		if not MapWorld.isVector3(size) then
			error("가짜 GetPartBoundsInBox: size 는 Vector3 여야 한다", 2)
		end
		params = params or world.OverlapParams.new()
		local list = params.FilterDescendantsInstances or {}
		local includeMode = params.FilterType == world.Enum.RaycastFilterType.Include
		local candidates = {}
		collectQueryParts(world.workspace, candidates)
		local found = {}
		for _, part in candidates do
			if part.CanQuery ~= false and matchesFilter(part, list) == includeMode then
				if VehicleWorld.boxesOverlap(cframe.Position, size, part.CFrame.Position, part.Size) then
					table.insert(found, part)
				end
			end
		end
		local maxParts = params.MaxParts
		if type(maxParts) == "number" and maxParts > 0 and #found > maxParts then
			found = table.move(found, 1, maxParts, 1, {})
		end
		table.insert(world.partBoundsBoxCalls, {
			Index = #world.partBoundsBoxCalls + 1,
			CFrame = cframe,
			Size = size,
			FilterType = params.FilterType,
			Filter = list,
			MaxParts = maxParts,
			Result = table.clone(found),
		})
		return found
	end

	function world.clearPartBoundsBoxCalls()
		table.clear(world.partBoundsBoxCalls)
	end

	-- 차단 파트(앵커·CanCollide·CanQuery): 하차 후보 위치를 막는 시험용
	function world.addBlocker(position, size, name)
		local part = world.newInstance("Part", name or "Blocker")
		part.Size = size or Vector3.new(BLOCKER_SIZE[1], BLOCKER_SIZE[2], BLOCKER_SIZE[3])
		part.CFrame = CFrame.new(position)
		part.Anchored = true
		part.CanCollide = true
		part.CanQuery = true
		part.Parent = world.workspace
		return part
	end

	function world.removeBlocker(part)
		part:Destroy()
	end

	----- 좌석·프롬프트 도우미 -----
	local function humanoidOf(player)
		local character = player.Character
		local humanoid = character ~= nil and character:FindFirstChildOfClass("Humanoid") or nil
		if humanoid == nil then
			error("플레이어에게 Humanoid 가 있는 캐릭터가 없다: " .. tostring(player.Name), 3)
		end
		return humanoid
	end

	-- 캐릭터가 앉아 있는 좌석(없으면 nil)
	function world.seatOf(player)
		local character = player.Character
		local humanoid = character ~= nil and character:FindFirstChildOfClass("Humanoid") or nil
		return humanoid ~= nil and humanoid.SeatPart or nil
	end

	-- 점프로 내린 것처럼. 돌려주는 값: 앉아 있었는가
	function world.leaveSeat(player)
		local humanoid = humanoidOf(player)
		local seat = humanoid.SeatPart
		if seat == nil then
			return false
		end
		bindHumanoid(humanoid)
		return doLeave(seat, humanoid, "LeaveSeat")
	end

	-- 걸어가다 닿아서 앉는 것(실제 엔진은 Disabled 가 아닌 빈 좌석에 닿으면 앉힌다). 돌려주는 값: 앉았는가
	function world.touchSit(player, seat)
		local humanoid = humanoidOf(player)
		if seat.Disabled == true or seat.Occupant ~= nil or humanoid.SeatPart ~= nil then
			return false
		end
		log("TouchSit", { Seat = seat, Humanoid = humanoid })
		sitOn(seat, humanoid)
		return true
	end

	function world.setThrottle(seat, value)
		seat.ThrottleFloat = value
		seat.Throttle = value > 0 and 1 or (value < 0 and -1 or 0)
	end

	function world.setSteer(seat, value)
		seat.SteerFloat = value
		seat.Steer = value > 0 and 1 or (value < 0 and -1 or 0)
	end

	function world.seatPrompt(seat)
		return seat:FindFirstChild("SeatPrompt")
	end

	function world.trigger(prompt, player, o)
		o = o or {}
		if prompt == nil or prompt.ClassName ~= "ProximityPrompt" then
			error("world.trigger: ProximityPrompt 가 아니다: " .. tostring(prompt), 2)
		end
		if o.strict and prompt.Enabled == false then
			return false
		end
		local yieldsBefore = world.yieldAttempts
		log("Trigger", { Prompt = prompt, Player = player })
		prompt.Triggered:Fire(player)
		world.flush()
		if world.yieldAttempts ~= yieldsBefore then
			error("프롬프트 Triggered 핸들러가 yield 했다(동기 구간 위반)", 2)
		end
		return true
	end

	function world.triggerSeat(player, seat)
		local accepted, code = world.Services.VehicleService.boardSeat(player, seat.Parent, seat.Name)
		world.flush()
		return accepted, code
	end

	----- 차량 도우미 -----
	function world.vehicles()
		return world.CollectionService:GetTagged(names().Tag.Vehicle)
	end

	function world.vehiclesFolder()
		return world.workspace:FindFirstChild(names().Folder.Vehicles)
	end

	function world.failVehicleCreate(failure)
		world.vehicleCreateFailure = failure
	end

	-- Assets/Vehicles 명세대로 조립한 모델(부모 없음, o.parent 를 주면 붙인다). 돌려주는 값: 모델, 좌석 표, Body
	function world.newVehicleModel(vehicleId, o)
		o = o or {}
		local model, seats, body = VehicleWorld.buildModel({
			new = function(className, name)
				return world.newInstance(className, name)
			end,
			assets = { [vehicleId] = world.load("Shared/Assets").get(vehicleId) },
			data = world.load("Shared/Data/Vehicles"),
		}, vehicleId, o)
		if o.parent ~= nil then
			model.Parent = o.parent
		end
		return model, seats, body
	end

	----- 가짜 ShopService 해금 -----
	local function shop()
		local service = world.Services ~= nil and world.Services.ShopService or nil
		if service == nil or type(service.unlock) ~= "function" then
			error("가짜 ShopService 가 없다(vehicle.fakes 에 ShopService 를 넣는다)", 3)
		end
		return service
	end

	function world.unlock(player, itemId)
		shop().unlock(player, itemId)
	end

	function world.lock(player, itemId)
		shop().setUnlocked(player, itemId, false)
	end

	----- 리모트 도우미 -----
	function world.summonVehicle(player, itemId)
		return world.invoke(player, names().Remote.VehicleSummon, itemId)
	end

	function world.exitVehicle(player, ...)
		world.fireEvent(player, names().Remote.VehicleExit, ...)
	end

	function world.vehicleState(player)
		return world.invoke(player, names().Remote.VehicleGetState)
	end

	----- 캐릭터가 만들어질 때 Humanoid 를 보강한다(addCharacter 는 5b 가 이미 한 번 감쌌다) -----
	local baseAddCharacter = world.addCharacter
	world.addCharacter = function(...)
		local model, humanoid = baseAddCharacter(...)
		bindHumanoid(humanoid)
		return model, humanoid
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.vehicle 일 때 5b 부품 설치 직후 한 번 부른다).
-- hooks = { newInstance, newSignal, flush, workspace, instanceMethods, classDefaults, basePartClasses, player, isDestroyed(instance), loadShared(name) }
----------------------------------------------------------------------
local ANGULAR_CLASSES = { AngularVelocity = true }
local REMOTE_GET_STATE = "Vehicle.GetState" -- Names.Remote.VehicleGetState
local REMOTE_SUMMON = "Vehicle.Summon" -- Names.Remote.VehicleSummon

function VehicleWorld.installClient(world, hooks)
	local workspaceInstance = hooks.workspace
	local methods = hooks.instanceMethods

	local function names()
		return hooks.loadShared("Names")
	end

	----- 조상 사슬 검색·FindFirstChildWhichIsA -----
	installAncestorMethods(methods)
	if methods.FindFirstChildWhichIsA == nil then
		function methods.FindFirstChildWhichIsA(self, className)
			for _, child in self:GetChildren() do
				if child:IsA(className) then
					return child
				end
			end
			return nil
		end
	end

	----- Seat·VehicleSeat 는 BasePart 계열 -----
	hooks.basePartClasses.Seat = true
	hooks.basePartClasses.VehicleSeat = true

	----- 클래스 기본값(엔진이 채워 주는 값) -----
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

	extendDefaults("Humanoid", function()
		return { Seated = hooks.newSignal(), Sit = false }
	end)
	for _, className in { "Part", "MeshPart", "Seat", "VehicleSeat" } do
		extendDefaults(className, function()
			return { AssemblyLinearVelocity = Vector3.zero, AssemblyAngularVelocity = Vector3.zero }
		end)
	end
	extendDefaults("Seat", function()
		return { Disabled = false }
	end)
	extendDefaults("VehicleSeat", function()
		return { Disabled = false, ThrottleFloat = 0, SteerFloat = 0, Throttle = 0, Steer = 0 }
	end)

	----- Model:GetPivot 이 좌석도 읽는다 -----
	local baseGetPivot = methods.GetPivot
	function methods.GetPivot(self)
		local className = self.ClassName
		if className == "Seat" or className == "VehicleSeat" then
			return self.CFrame or CFrame.identity
		end
		return baseGetPivot(self)
	end

	----- AngularVelocity 기록(5b 는 LinearVelocity 등만 기록한다. 같은 도우미 이름으로 같이 묻는다) -----
	local extraLog = DetectFlightWorld.newWriteLog()
	local extraClassOf = setmetatable({}, { __mode = "k" })
	local created, live, peak = {}, {}, {}

	local baseCreateHook, baseWriteHook = world.createHook, world.writeHook
	world.createHook = function(instance, className)
		baseCreateHook(instance, className)
		if ANGULAR_CLASSES[className] ~= true then
			return
		end
		extraClassOf[instance] = className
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
		if extraClassOf[instance] ~= nil then
			extraLog.record(instance, key, value, world.now)
		end
	end

	local baseCreated, baseLive, baseLiveCount, basePeak =
		world.createdInstances, world.liveInstances, world.liveCount, world.peakLive
	function world.createdInstances(className)
		if ANGULAR_CLASSES[className] then
			return table.clone(created[className] or {})
		end
		return baseCreated(className)
	end
	function world.liveInstances(className)
		if ANGULAR_CLASSES[className] then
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
		if ANGULAR_CLASSES[className] then
			return live[className] or 0
		end
		return baseLiveCount(className)
	end
	function world.peakLive(className)
		if ANGULAR_CLASSES[className] then
			return peak[className] or 0
		end
		return basePeak(className)
	end

	local baseWritesOf, baseLastWrite, baseClearWrites = world.writesOf, world.lastWrite, world.clearWrites
	function world.writesOf(instance, name)
		if extraClassOf[instance] ~= nil then
			return extraLog.list(instance, name)
		end
		return baseWritesOf(instance, name)
	end
	function world.lastWrite(instance, name)
		if extraClassOf[instance] ~= nil then
			return extraLog.last(instance, name)
		end
		return baseLastWrite(instance, name)
	end
	function world.clearWrites(instance)
		if extraClassOf[instance] ~= nil then
			extraLog.clear(instance)
			return
		end
		baseClearWrites(instance)
	end

	local baseSilently = world.silently
	function world.silently(fn, ...)
		return baseSilently(extraLog.silently, fn, ...)
	end

	----- 내 캐릭터 -----
	-- 군인·민간인 내 캐릭터 + Player Attribute Faction·SpawnPhase("Alive"). o = { faction("Military" 기본), position, health, rig }. 돌려주는 값: 캐릭터 모델
	function world.addLocalHuman(o)
		o = o or {}
		local model = world.addLocalCharacter({ position = o.position, health = o.health, rig = o.rig })
		world.setFaction(o.faction or "Military")
		world.setAlive(true)
		return model
	end

	-- Humanoid.SeatPart = 좌석(Seated(true, 좌석)·Occupant 도). 서버가 앉힌 것처럼 속성 쓰기 기록에는 남기지 않는다.
	function world.seatLocal(seat)
		local humanoid = world.localHumanoid()
		if humanoid == nil then
			error("world.seatLocal: 내 Humanoid 가 없다(world.addLocalHuman 먼저)", 2)
		end
		world.silently(function()
			if humanoid.SeatPart ~= nil then
				humanoid.SeatPart.Occupant = nil
			end
			humanoid.SeatPart = seat
			humanoid.Sit = true
			seat.Occupant = humanoid
		end)
		humanoid.Seated:Fire(true, seat)
		world.flush()
		return humanoid
	end

	-- 내려온 것처럼(SeatPart = nil · Sit = false · Seated(false)). 앉아 있지 않으면 아무 일도 없다.
	function world.unseatLocal()
		local humanoid = world.localHumanoid()
		if humanoid == nil or humanoid.SeatPart == nil then
			return false
		end
		world.silently(function()
			humanoid.SeatPart.Occupant = nil
			humanoid.SeatPart = nil
			humanoid.Sit = false
		end)
		humanoid.Seated:Fire(false, nil)
		world.flush()
		return true
	end

	----- 좌석 입력·차량 값 -----
	function world.setThrottle(seat, value)
		seat.ThrottleFloat = value
		seat.Throttle = value > 0 and 1 or (value < 0 and -1 or 0)
	end

	function world.setSteer(seat, value)
		seat.SteerFloat = value
		seat.Steer = value > 0 and 1 or (value < 0 and -1 or 0)
	end

	-- 서버가 차량 Attribute 를 바꾼 것처럼(같은 프레임의 갱신까지 처리한다)
	function world.setVehicleAttr(model, name, value)
		model:SetAttribute(name, value)
		world.flush()
	end

	-- 차량 PrimaryPart 의 실제 속도를 정한다(엔진이 계산하는 값. 기록하지 않는다)
	function world.setAssemblyVelocity(model, velocity)
		model.PrimaryPart.AssemblyLinearVelocity = velocity
	end

	----- 차량 모델(Assets/Vehicles 명세 + 서버가 붙이는 Attribute·좌석 역할·태그) -----
	-- o = { position, yaw(도), health, maxHealth, speedScale, default, driver(UserId), tagged = false, parent(false 면 부모 없음), attrs = { [이름] = 값 } }
	-- 돌려주는 값: 모델, 좌석 표 { [파트 이름] = 좌석 }
	function world.addVehicleModel(vehicleId, o)
		o = o or {}
		local assets = table.clone(hooks.loadShared("Assets/Vehicles"))
		for id, spec in hooks.loadShared("Config/MilitaryVehiclePlaceholders") do
			assets[id] = spec
		end
		local data = hooks.loadShared("Data/Vehicles")
		local info = data.Info[vehicleId]
		local stats = world.config.Vehicle.Stats[vehicleId]
		if info == nil or stats == nil then
			error("world.addVehicleModel: 알려지지 않은 차량 ID: " .. tostring(vehicleId), 2)
		end
		local model, seats = VehicleWorld.buildModel({
			new = function(className, name)
				local instance = hooks.newInstance(className)
				instance.Name = name
				return instance
			end,
			assets = assets,
			data = data,
		}, vehicleId, { position = o.position, yaw = o.yaw })
		local attr = names().Attr
		local maxHealth = o.maxHealth or stats.MaxHealth
		model:SetAttribute(attr.VehicleId, vehicleId)
		model:SetAttribute(attr.VehicleMaxHealth, maxHealth)
		model:SetAttribute(attr.VehicleHealth, o.health or maxHealth)
		if o.speedScale ~= nil then
			model:SetAttribute(attr.VehicleSpeedScale, o.speedScale)
		end
		if o.default then
			model:SetAttribute(attr.VehicleDefault, true)
		end
		if o.driver ~= nil then
			model:SetAttribute(attr.VehicleDriver, o.driver)
		end
		for name, value in o.attrs or {} do
			model:SetAttribute(name, value)
		end
		for seatName, seat in seats do
			seat:SetAttribute(attr.VehicleSeatRole, seatName == info.Seats.Driver and "Driver" or "Passenger")
		end
		if o.tagged ~= false then
			world.CollectionService:AddTag(model, names().Tag.Vehicle)
		end
		if o.parent ~= false then
			model.Parent = o.parent or workspaceInstance
		end
		hooks.flush()
		return model, seats
	end

	----- 주행 제약을 단순 적분한다 -----
	-- 차량 PrimaryPart 의 로컬 제약이 만든 속도(LinearVelocity: Plane 은 PlaneVelocity 를 접선 축에 펼친 값, Vector 는 VectorVelocity)와 각속도(AngularVelocity.Y 가 요 각속도)대로
	-- seconds 만큼 모델을 옮기고 돌린 뒤, 실제 속도(AssemblyLinearVelocity)를 제약 속도로 반영한다. o.blocked = true 면 벽에 막힌 것처럼 옮기지 않고 실제 수평 속도를 0 으로 둔다.
	-- 돌려주는 값: 새 피벗 위치, 이번에 적용한 수평 속도(Vector3)
	function world.integrateVehicle(model, seconds, o)
		o = o or {}
		local root = model.PrimaryPart
		local velocity, yawRate = Vector3.zero, 0
		for _, constraint in world.liveInstances("LinearVelocity") do
			local attachment = constraint.Attachment0
			if attachment ~= nil and attachment.Parent == root and constraint.Enabled ~= false then
				if constraint.VelocityConstraintMode == hooks.Enum.VelocityConstraintMode.Plane then
					local plane = constraint.PlaneVelocity or { X = 0, Y = 0 }
					local primary = constraint.PrimaryTangentAxis or Vector3.xAxis
					local secondary = constraint.SecondaryTangentAxis or Vector3.zAxis
					velocity = primary * plane.X + secondary * plane.Y
				else
					velocity = constraint.VectorVelocity or Vector3.zero
				end
			end
		end
		for _, constraint in world.liveInstances("AngularVelocity") do
			local attachment = constraint.Attachment0
			if attachment ~= nil and attachment.Parent == root and constraint.Enabled ~= false then
				yawRate = (constraint.AngularVelocity or Vector3.zero).Y
			end
		end
		local blocked = o.blocked == true
		world.silently(function()
			if not blocked then
				world.moveModel(model, methods.GetPivot(model).Position + velocity * seconds)
			end
			if yawRate ~= 0 then
				local pivot = methods.GetPivot(model).Position -- 옮긴 뒤의 중심 둘레로 돈다
				local spin = CFrame.new(pivot) * CFrame.Angles(0, yawRate * seconds, 0) * CFrame.new(-pivot)
				for _, descendant in model:GetDescendants() do
					if descendant.Size ~= nil and descendant.CFrame ~= nil then
						descendant.CFrame = spin * descendant.CFrame
					end
				end
			end
			root.AssemblyLinearVelocity = blocked and Vector3.zero or velocity
		end)
		return methods.GetPivot(model).Position, velocity
	end

	----- Net.invokeServer 가짜 응답 -----
	-- 리모트 이름은 계약 고정값이다(Names.Remote 와 같은지는 스펙이 본다). Names 는 이 시점에 아직 읽을 수 없어서 문자열로 둔다.
	local state = { snapshot = nil, summonOk = true, summonCode = "Ok", seq = 0 }

	-- 스냅샷 표를 만든다. o = { Seq(생략하면 지금까지 보낸 번호 + 1), Pads = { [종류] = "Ready"|"NoPad"|"Busy" }, CooldownEndsAt, CurrentVehicleId }
	-- Pads 에 없는 종류는 Ground·Air = "Ready", 그 밖(Ship) = "NoPad". 돌려주는 값: 스냅샷 표
	function world.vehicleSnapshot(o)
		o = o or {}
		local seq = o.Seq
		if seq == nil then
			seq = state.seq + 1
		end
		if isFinite(seq) then
			state.seq = math.max(state.seq, seq)
		end
		local pads = {}
		for _, kind in hooks.loadShared("Data/Vehicles").PadKinds do
			local given = o.Pads ~= nil and o.Pads[kind] or nil
			pads[kind] = given or ((kind == "Ground" or kind == "Air") and "Ready" or "NoPad")
		end
		return {
			Seq = seq,
			Pads = pads,
			CooldownEndsAt = o.CooldownEndsAt or 0,
			CurrentVehicleId = o.CurrentVehicleId,
		}
	end

	-- Vehicle.GetState 의 응답: 표(그대로) | 함수(부를 때마다) | false(= nil 응답: 군대·살아 있음이 아님) | nil(= 호출마다 새 스냅샷)
	function world.setSnapshot(value)
		state.snapshot = value
	end

	-- Vehicle.Summon 의 응답
	function world.setSummonResult(ok, code)
		state.summonOk, state.summonCode = ok, code
	end

	-- world.server 에 직접 넣은 함수가 우선하고(기존 규약), 없는 이름만 이 기본 응답이 채운다
	local defaults = {
		[REMOTE_GET_STATE] = function()
			local value = state.snapshot
			if value == false then
				return nil
			elseif type(value) == "function" then
				return value()
			elseif value ~= nil then
				return value
			end
			return world.vehicleSnapshot()
		end,
		[REMOTE_SUMMON] = function()
			return state.summonOk, state.summonCode
		end,
	}
	setmetatable(world.server, {
		__index = function(_, name)
			return defaults[name]
		end,
	})
end

VehicleWorld.isFinite = isFinite

return VehicleWorld
