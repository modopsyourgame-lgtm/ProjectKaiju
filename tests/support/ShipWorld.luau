--!nonstrict
-- 7단계(7a) 함선(구축함·전함·항모 선체) 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다. 계약: docs/stages/stage-7a.md §9.1·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.ship 을 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 6b 투사체 부품(opts.projectile → tests/support/ProjectileWorld.luau) 위에 얹는다: opts.projectile 을 안 주면 ship 이 projectile 을 같이 켠다
-- (→ 6a 차량·5b 감지·5a 괴수·4단계 전투 부품까지 따라 켜진다. opts.projectile = false 와는 함께 못 쓴다). opts.aircraft 도 같이 켤 수 있다(7b 항모 갑판 시험용: 기지에 공군기지가 더해진다).
-- 이 모듈의 파일 하나가 맡은 일: 해군기지 ShipSpawns 플랜 · 수면 높이·항행 가능 판정(가짜 getWaterY/isNavigable/Terrain.Water) · 함선 소환·운전 도우미 · 점검 시계 · 항해 흉내 · Anchored 기록 · 클라이언트 항행 마스크 응답·제약 적분.
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "VehicleWeaponService" },
--         ship = true,   -- 또는 { vehicle = { 6a 차량 옵션(bases 를 안 주면 ShipWorld.defaultBases()) }, fakes, fakeRelation, diedMode, skipDefaultVehicles, randomSequence }
--     })
--     world.init(); world.start()
--     local player = world.addShipCaptain("Captain")                                  -- 부두 끝(PIER_STAND)에 선 군인 + 구축함·전함·항모 해금(가짜 ShopService)
--     local ok, code = world.summonVehicle(player, "Mil_Destroyer_T1")                 -- 해군기지 ShipSpawns 에서 소환(진짜 VehicleService 경로)
--     local ship = world.addShip({ VehicleId = "Mil_Destroyer_T1", Position = Vector3.new(900, y, 300), Yaw = 270 })   -- 운전자가 앉은 함선(소환 검증 없이 summonForTest + 프롬프트 탑승)
--     world.setNavigable({ minX = 500, maxX = 1400, minZ = -200, maxZ = 1400 })      -- 항행 가능한 곳(함수 | 사각형 | 사각형 목록 | 불리언 | nil = 기본 바다)
--     world.stepShip()                                                                -- 시계를 점검 간격(Config.Aircraft.Check.CheckInterval 공용)만큼 흘린다(Heartbeat 한 번 = 점검 한 틱)
--     world.sailShip(ship.Vehicle, 40, 2)                                             -- 2 초 동안 앞 방향으로 40 studs/초(표본 간격마다 이동 → 속도 기록 → 한 틱)
-- 더해지는 것(전부 opts.ship 일 때만):
--   · 가짜 계획: ShipWorld.defaultBases() = 지상 기지 GroundBase(지상 패드 2) + 해군기지 BaseNaval(지상 패드 2 + 함선 지점 ShipSpawns 3곳, Yaw 270 = 동쪽). opts.ship.vehicle.bases / plan = false 로 바꾼다.
--     opts.projectile 이나 opts.vehicle 을 직접 주면 기지(bases)도 직접 정한다. 좌표 상수: ShipWorld.PIER_STAND(부두 끝 가운데: 함선 지점 셋이 모두 소환 범위 안·기본 범위로는 안 닿음) ·
--     SOLDIER_STAND(기지 군인 스폰 패드 곁: 함선 지점에 안 닿음) · GROUND_STAND(지상 기지 패드 곁) · SEA_STAND(바다 한가운데: addShip 기본 위치, 지점들과 안 겹침).
--     좌표는 Config.Map 의 해군기지 배치와 같은 식이다(해안 + Overshoot = 부두 끝, 부두 끝 + ShipSpawnOffsets = 지점. shipworld.spec 이 Config 와 맞는지 본다).
--   · 수면·항행: 가짜 MapService.getWaterY()(= 계획 WaterY)·isNavigable(x, z)·getPlan().Terrain.Water(작은 가짜 WaterGrid: 셀 중심에서 항행 가능이면 Class 1(Sea), 아니면 0(Land) — NavPack.encode 가 읽는 필드).
--     기본 항행 가능 = 해안선(x = SEA_MIN_X) 동쪽 전부(바다). world.setNavigable(source) 가 판정과 격자를 함께 바꾼다(source = nil 기본 바다 | 불리언 | fn(x, z) | { minX, maxX, minZ, maxZ } | 그 목록).
--     셀 중심 표본이라 사각형·함수가 셀(ShipWorld.GRID.CellSize) 경계에 맞아야 "격자 = 판정" 이 모든 점에서 같다. world.setWaterY(y) = 계획의 수면 높이(WaterY)를 바꾼다. world.waterY().
--     world.hullCenterY(차량ID, 수면?) = 수면 - 흘수 + 선체 반높이(서버 소환 자세·점검이 쓰는 식, Config.Ship.Stats[ID].Draft·Assets/Vehicles 의 Size.Y).
--   · world.addShipCaptain(이름?, { position, faction, unlock = { 함선 ID... } | false }) → 플레이어, 캐릭터. 기본 위치 = PIER_STAND 에 GroundY + 1, 기본 해금 = 세 척.
--   · world.addShip({ VehicleId("Mil_Destroyer_T1" 기본), Position(차체 중심, 기본 SEA_STAND 의 hullCenterY), Yaw(도, 기본 270), Driver = false(운전자 없이 차량만), Health, VehicleHealth, MaxHealth, Faction, Player, Name })
--     → 6b addTarget 핸들(Driver = false 면 Kind "Vehicle", 아니면 "Seated"): { Model(캐릭터|차량), Vehicle, Player, Seat, health(), vehicleHealth(), lost(), alive(), History, VehicleHistory }.
--   · world.moveVehicle(모델, 위치)(6c 와 같다: 쓰기 기록에 안 남는다) · world.stepShip(초?) = 서버 시계를 흘린다(기본 한 점검 간격) ·
--     world.sailShip(모델, 속도, 초) = 속도가 숫자면 차체 앞 방향(수평)으로 그 속력, Vector3 면 그 속도로 표본 간격마다(위치 += 속도 × 간격 → AssemblyLinearVelocity = 속도 → stepShip). 돌려주는 값: 끝 위치.
--   · world.setShipSpawns(기지ID, 지점 목록) = 가짜 계획의 그 기지 ShipSpawns 를 바꾼다(VehicleWorld.shipSpawn 으로 만든다).
--   · Anchored 기록: 함선 모델(Info.Class == "Ship")의 PrimaryPart.Anchored 쓰기를 world.vehicleLog 에 Kind = "Anchored"({ Model, Value, Initial? })로 남긴다(NetworkOwner 기록과 같은 목록이라 순서 비교가 된다).
--     world.anchoredWrites(모델) = 그 모델의 기록(처음 한 줄은 추적을 시작할 때의 값 { Initial = true }). world.isAnchored(모델) = 지금 PrimaryPart.Anchored == true.
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "ShipDriveController", "ShipController" }, ship = true })     -- projectile(→ vehicle → detectflight → monster)을 같이 켠다
--     world.boot()
--     world.setMapReady(true)                                                          -- Workspace Attr MapReady = true(항행 마스크 조회가 이 신호를 기다린다)
--     local ship, seats = world.addDrivenShip("Mil_Destroyer_T1", { position = Vector3.new(900, y, 300), yaw = 270 })   -- 내 캐릭터 + 함선 모델 + 운전석에 앉기
--     world.setNavMaskResponse(nil)                                                    -- Ship.GetNavMask 응답: nil = 기본 바다 마스크 | false = nil 응답 | ShipWorld.RAISE = 오류 | Packed 표 | 함수
--     world.setThrottle(seats.SeatDriver, 1)                                            -- 6a 도우미 그대로
--     world.step(0.1); world.integrateShip(ship, 0.1)                                   -- Heartbeat → 컨트롤러가 제약을 쓴다 → 제약대로 모델을 옮기고 돌린다
-- 더해지는 것(전부 opts.ship 일 때만):
--   · 가짜 Net.invokeServer("Ship.GetNavMask"): 호출 횟수 world.navMaskCalls(). 응답 world.setNavMaskResponse(value) — nil(기본) = world.navMaskPacked() 의 기본 바다 마스크, false = nil 응답,
--     ShipWorld.RAISE = 서버 호출 오류(error), Packed 표 = 그대로, 함수 = 부를 때마다 그 반환값(함수 안에서 error 해도 된다). world.server["Ship.GetNavMask"] 에 직접 넣은 함수가 우선(기존 규약).
--     world.navMaskPacked(source?) = ShipWorld.packGrid(ShipWorld.waterGrid(source), { 1, 2 }) — 시험용 기준 인코더(NavPack 과 별개로 같은 규칙을 구현한 기준값이라 서로 맞춰 본다).
--   · world.setMapReady(on) = Workspace Attr MapReady 를 정하고 같은 프레임 갱신까지 처리한다(setWorkspaceAttr 의 단축).
--   · 가짜 ContextActionService(6c 와 같은 것, opts.aircraft 가 이미 켰으면 그대로): world.actionBindCalls 가 비어 있어야 "함선은 키를 먹지 않는다"(ContextActionService 호출 0)가 확인된다.
--   · world.addDrivenShip(함선 ID?, { position, yaw, seat, faction, ... world.addDrivenVehicle 와 같다 }) → 모델, 좌석 표(기본 Mil_Destroyer_T1·위치 = SEA_STAND 의 수면 중심 높이).
--   · world.integrateShip(모델, 초) = 차체의 살아 있는 LinearVelocity(Vector 모드)·AlignOrientation 대로 옮기고 돌린다(6c integrateAircraft 와 같은 방식). 돌려주는 값: 새 위치, 속도, 목표 자세(없으면 nil).
--   · 제약 기록(world.liveInstances("LinearVelocity")·world.lastWrite)·UserInputService·world.setThrottle/setSteer/setMoveDirection 은 이미 있는 것을 그대로 쓴다.
-- 흉내 내지 않는 것: 부력·파도·해저 접촉·함선 간 충돌·좌초 피해(7a 에 없다), 소유 기체의 복제 지연·지터, AlignOrientation 이 따라가는 빠르기, 네트워크 소유권의 실제 이전.

local MapWorld = require("./MapWorld")
local DetectFlightWorld = require("./DetectFlightWorld")
local VehicleWorld = require("./VehicleWorld")
local AircraftWorld = require("./AircraftWorld")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local ShipWorld = {}

local DESTROYER_ID = "Mil_Destroyer_T1" -- 시험 편의 값
local SHIP_IDS = table.freeze({ "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1" }) -- addShipCaptain 의 기본 해금(Data/Vehicles 의 함선 ID)
local DRIVER_SEAT = "SeatDriver" -- Assets/Vehicles 의 운전석 이름
local CAPTAIN_RISE = 1 -- 군인이 서는 높이(지면 위, 시험 편의 값. 6c PILOT_RISE 와 같다)
local DEFAULT_YAW = 270 -- addShip·addDrivenShip 기본 방향(도): BaseLayout 의 함선 지점 Yaw 와 같다(앞 = 동쪽 +X)
local TIME_EPSILON = 1e-9 -- sailShip 이 남은 시간이 0 인지 볼 때의 오차(시험 편의 값)
local DEFAULT_WATER_DROP = 4 -- 계획이 없을 때 쓰는 수면 높이 = GroundY - 이 값(Config.Map.WaterDrop 과 같은 시험 편의 값. 계획이 있으면 계획 값을 쓴다)
local NAV_SEA_CLASS = 1 -- Data/MapKinds.WaterClass.Sea
local NAV_RIVER_CLASS = 2 -- Data/MapKinds.WaterClass.RiverNavigable
local LAND_CLASS = 0 -- Data/MapKinds.WaterClass.Land
local CHAR_CHUNK = 4000 -- string.char 한 번에 넘기는 바이트 수(스택 한계 안쪽)
local BASE64_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

----------------------------------------------------------------------
-- 좌표 상수(해군기지 BaseNaval: Config.Map.BaseKinds.Naval 배치를 시험 좌표로 옮긴 것. shipworld.spec 이 Config 와 맞는지 본다)
----------------------------------------------------------------------

-- 기지 중심(Yaw 0 이라 기지 로컬 +X = 월드 +X, +Z = 월드 +Z). 지상 기지(100,100)·해안 선과 겹치지 않는 곳
ShipWorld.NAVAL_CENTER = table.freeze({ x = 300, z = 300 })
-- 해안선(항행 가능 바다가 시작되는 x). 기지 중심에서 로컬 +200
ShipWorld.SEA_MIN_X = 500
-- 부두 끝 x = 해안 + Config.Map.BaseKinds.Naval.Pier.Overshoot(150)
ShipWorld.PIER_END_X = 650
-- 함선 지점의 부두 끝 기준 오프셋(Config.Map.BaseKinds.Naval.ShipSpawnOffsets 와 같은 값)
ShipWorld.SHIP_SPAWN_OFFSETS = table.freeze({
	table.freeze({ X = 140, Z = -90 }),
	table.freeze({ X = 140, Z = 0 }),
	table.freeze({ X = 140, Z = 90 }),
})
-- 함선 지점 방향(도): (기지 Yaw 0 + 270) % 360 = 동쪽
ShipWorld.SHIP_SPAWN_YAW = 270
-- 부두 끝 가운데에 선 군인의 위치(수평)
ShipWorld.PIER_STAND = table.freeze({ x = 650, z = 300 })
-- 기지 군인 스폰 패드 곁에 선 군인의 위치(수평). Config.Map.BaseKinds.Naval.SoldierPads 의 로컬 (-60, 110) = 월드 (240, 410)
ShipWorld.SOLDIER_STAND = table.freeze({ x = 240, z = 410 })
-- 지상 기지 지상 패드 곁에 선 군인의 위치(수평, 6c GROUND_STAND 와 같다)
ShipWorld.GROUND_STAND = AircraftWorld.GROUND_STAND
-- 바다 한가운데(함선 지점·부두에서 떨어진 곳). addShip·addDrivenShip 기본 위치의 수평 좌표
ShipWorld.SEA_STAND = table.freeze({ x = 900, z = 300 })
-- 항행 격자(작은 가짜 WaterGrid): 셀 20 × 80 × 80 = x·z ∈ [-200, 1400)
ShipWorld.GRID = table.freeze({ OriginX = -200, OriginZ = -200, CellSize = 20, Cols = 80, Rows = 80 })

-- 서버 호출 오류 응답(setNavMaskResponse 에 넘기는 표지)
ShipWorld.RAISE = table.freeze({ Raise = true })

local function isFiniteNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

----------------------------------------------------------------------
-- 순수 도우미: 가짜 계획(해군기지·지상 기지)
----------------------------------------------------------------------

-- 해군기지: 지상 패드 2(SM01·SM02 = 로컬 (-170, 20)·(-170, 70)) + 함선 지점 3(SH01~SH03, 부두 끝 + 오프셋, Yaw 270)
function ShipWorld.navalBase()
	local center = ShipWorld.NAVAL_CENTER
	local spawns = {}
	for index, offset in ShipWorld.SHIP_SPAWN_OFFSETS do
		table.insert(
			spawns,
			VehicleWorld.shipSpawn(
				string.format("BaseNaval/SH%02d", index),
				ShipWorld.PIER_END_X + offset.X,
				center.z + offset.Z,
				ShipWorld.SHIP_SPAWN_YAW
			)
		)
	end
	return VehicleWorld.base("BaseNaval", "Naval", center.x, center.z, 0, {
		VehicleWorld.pad("BaseNaval/SM01", "Ground", center.x - 170, center.z + 20, 0),
		VehicleWorld.pad("BaseNaval/SM02", "Ground", center.x - 170, center.z + 70, 0),
	}, spawns)
end

-- 기본 기지: 지상 기지(6c 와 같다) + 해군기지
function ShipWorld.defaultBases()
	return { AircraftWorld.groundBase(), ShipWorld.navalBase() }
end

-- opts.ship 에서 opts.projectile 옵션을 만든다(opts.projectile 을 안 줬을 때). ship 의 fakes·fakeRelation·diedMode·skipDefaultVehicles·randomSequence 는 그대로 넘기고,
-- vehicle 옵션은 복사해서 bases 를 안 줬으면(plan = false 가 아니면) 기본 기지를 채운다. aircraftOpts 가 있으면(함께 켠 경우) 공군기지도 더한다.
function ShipWorld.projectileOptions(shipOpts, aircraftOpts)
	local out = table.clone(shipOpts)
	local sourceVehicle = shipOpts.vehicle
	if sourceVehicle == nil and aircraftOpts ~= nil then
		sourceVehicle = aircraftOpts.vehicle
	end
	local vehicle = table.clone(type(sourceVehicle) == "table" and sourceVehicle or {})
	if vehicle.plan ~= false and vehicle.bases == nil then
		local bases = { AircraftWorld.groundBase() }
		if aircraftOpts ~= nil then
			table.insert(bases, AircraftWorld.airBase())
		end
		table.insert(bases, ShipWorld.navalBase())
		vehicle.bases = bases
	end
	out.vehicle = vehicle
	return out
end

----------------------------------------------------------------------
-- 순수 도우미: 항행 판정·격자·기준 인코더
----------------------------------------------------------------------

local function inRect(rect, x, z)
	return x >= rect.minX and x <= rect.maxX and z >= rect.minZ and z <= rect.maxZ
end

-- 기본 항행 가능 사각형: 해안선 동쪽 전부(격자 끝까지)
local function defaultRect()
	local grid = ShipWorld.GRID
	return {
		minX = ShipWorld.SEA_MIN_X,
		maxX = grid.OriginX + grid.Cols * grid.CellSize,
		minZ = grid.OriginZ,
		maxZ = grid.OriginZ + grid.Rows * grid.CellSize,
	}
end

-- source → fn(x, z) → boolean. source = nil(기본 바다) | 불리언(전부 그 값) | 함수 | { minX, maxX, minZ, maxZ } | 그 목록(하나라도 안이면 true). 그 밖은 오류.
function ShipWorld.navigableFn(source)
	if source == nil then
		source = defaultRect()
	end
	if type(source) == "function" then
		return function(x, z)
			return source(x, z) == true
		end
	elseif type(source) == "boolean" then
		return function()
			return source
		end
	elseif type(source) == "table" then
		local rects = source
		if source.minX ~= nil then
			rects = { source }
		end
		for _, rect in rects do
			if type(rect) ~= "table" then
				error(
					"ShipWorld.navigableFn: 사각형 { minX, maxX, minZ, maxZ } 또는 그 목록이어야 한다",
					2
				)
			end
			for _, key in { "minX", "maxX", "minZ", "maxZ" } do
				if not isFiniteNumber(rect[key]) then
					error("ShipWorld.navigableFn: 사각형의 " .. key .. " 는 유한한 숫자여야 한다", 2)
				end
			end
		end
		return function(x, z)
			for _, rect in rects do
				if inRect(rect, x, z) then
					return true
				end
			end
			return false
		end
	end
	error("ShipWorld.navigableFn: 불리언·함수·사각형(목록)·nil 만 받는다", 2)
end

local function packBytes(bytes, count)
	local parts = {}
	local first = 1
	while first <= count do
		local last = math.min(count, first + CHAR_CHUNK - 1)
		table.insert(parts, string.char(table.unpack(bytes, first, last)))
		first = last + 1
	end
	return table.concat(parts)
end

-- 가짜 WaterGrid({ OriginX, OriginZ, CellSize, Cols, Rows, Class }). 셀 중심 표본이 항행 가능이면 Class 1(Sea), 아니면 0(Land). 행 = z(북→남), 열 = x(서→동).
function ShipWorld.waterGrid(source)
	local grid = ShipWorld.GRID
	local fn = ShipWorld.navigableFn(source)
	local bytes = table.create(grid.Cols * grid.Rows, LAND_CLASS)
	for row = 0, grid.Rows - 1 do
		local z = grid.OriginZ + (row + 0.5) * grid.CellSize
		for col = 0, grid.Cols - 1 do
			local x = grid.OriginX + (col + 0.5) * grid.CellSize
			if fn(x, z) then
				bytes[row * grid.Cols + col + 1] = NAV_SEA_CLASS
			end
		end
	end
	return {
		OriginX = grid.OriginX,
		OriginZ = grid.OriginZ,
		CellSize = grid.CellSize,
		Cols = grid.Cols,
		Rows = grid.Rows,
		Class = packBytes(bytes, grid.Cols * grid.Rows),
	}
end

-- 표준 base64(RFC 4648, '=' 패딩)
function ShipWorld.base64(binary)
	local out = {}
	for index = 1, #binary, 3 do
		local a, b, c = string.byte(binary, index, index + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		local i1 = math.floor(n / 262144) % 64
		local i2 = math.floor(n / 4096) % 64
		local i3 = math.floor(n / 64) % 64
		local i4 = n % 64
		table.insert(out, string.sub(BASE64_ALPHABET, i1 + 1, i1 + 1))
		table.insert(out, string.sub(BASE64_ALPHABET, i2 + 1, i2 + 1))
		table.insert(out, b ~= nil and string.sub(BASE64_ALPHABET, i3 + 1, i3 + 1) or "=")
		table.insert(out, c ~= nil and string.sub(BASE64_ALPHABET, i4 + 1, i4 + 1) or "=")
	end
	return table.concat(out)
end

-- 기준 인코더(NavPack.encode 와 같은 규칙: 셀 n = row × Cols + col → 바이트 floor(n / 8), 비트 n % 8(최하위 먼저), 1 = 항행 가능). 돌려주는 값: Packed
function ShipWorld.packGrid(grid, navigableClasses)
	local count = grid.Cols * grid.Rows
	if #grid.Class ~= count then
		error("ShipWorld.packGrid: Class 길이가 Cols × Rows 와 다르다", 2)
	end
	local navigable = {}
	for _, class in navigableClasses do
		navigable[class] = true
	end
	local byteCount = math.ceil(count / 8)
	local bytes = table.create(byteCount, 0)
	for n = 0, count - 1 do
		if navigable[string.byte(grid.Class, n + 1)] then
			local at = math.floor(n / 8) + 1
			bytes[at] += 2 ^ (n % 8)
		end
	end
	return {
		Version = 1,
		OriginX = grid.OriginX,
		OriginZ = grid.OriginZ,
		CellSize = grid.CellSize,
		Cols = grid.Cols,
		Rows = grid.Rows,
		Data = ShipWorld.base64(packBytes(bytes, byteCount)),
	}
end

----------------------------------------------------------------------
-- 서버: 가짜 서비스 확장(ServiceWorld 가 world.fakes 를 만든 직후, 6a VehicleWorld.extendFakes 뒤에 부른다)
----------------------------------------------------------------------
function ShipWorld.extendFakes(world, fakes, _shipOpts)
	local mapFake = fakes.MapService
	if mapFake == nil then
		return
	end

	-- 가짜 계획의 Terrain.Water 를 현재 항행 판정으로 다시 만든다(계획이 없으면 아무 일도 없다)
	function mapFake.rebuildShipTerrain()
		if mapFake.plan == nil then
			return
		end
		local plan = table.clone(mapFake.plan)
		local terrain = table.clone(plan.Terrain or {})
		terrain.Water = table.freeze(ShipWorld.waterGrid(world.shipNavSource))
		plan.Terrain = table.freeze(terrain)
		mapFake.plan = table.freeze(plan)
	end

	world.setNavigable(nil) -- 기본 바다
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.ship 일 때 6b·6c 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다)
----------------------------------------------------------------------
function ShipWorld.installServer(world, shipOpts)
	world.shipOpts = shipOpts

	-- 모듈은 여기서 미리 읽어 둔다(처음 읽는 require 는 yield 하는데 서버 콜백 안에서 불리는 훅이 있다)
	local namesModule = world.load("Shared/Names")
	world.load("Shared/Config/Ship")
	world.load("Shared/Config/Aircraft")
	local vehiclesData = world.load("Shared/Data/Vehicles")
	local assets = world.load("Shared/Assets/Vehicles")

	local function mapFake()
		local fake = world.fakes ~= nil and world.fakes.MapService or nil
		if fake == nil then
			error("opts.ship: 가짜 MapService 가 없다(opts.combat.fakes 에 MapService 가 필요하다)", 3)
		end
		return fake
	end

	local function groundY()
		local map = world.Services ~= nil and world.Services.MapService or nil
		if map ~= nil and type(map.getGroundY) == "function" then
			return map.getGroundY()
		end
		return world.Config.Map.GroundY
	end

	local function checkInterval()
		return world.Config.Aircraft.Check.CheckInterval
	end

	----- 수면·항행 -----
	function world.waterY()
		local fake = mapFake()
		if fake.plan ~= nil then
			return fake.plan.WaterY
		end
		return groundY() - DEFAULT_WATER_DROP
	end

	function world.setWaterY(y)
		if not isFiniteNumber(y) then
			error("world.setWaterY: y 는 유한한 숫자여야 한다", 2)
		end
		local fake = mapFake()
		if fake.plan == nil then
			error("world.setWaterY: 가짜 MapService 계획이 없다", 2)
		end
		local plan = table.clone(fake.plan)
		plan.WaterY = y
		fake.plan = table.freeze(plan)
	end

	-- 항행 가능한 곳을 정한다(판정 fn 과 계획의 Terrain.Water 를 함께 바꾼다). source: ShipWorld.navigableFn 참고(nil = 기본 바다).
	world.shipNavSource = nil
	function world.setNavigable(source)
		local fn = ShipWorld.navigableFn(source) -- 잘못된 입력은 여기서 오류
		local fake = mapFake()
		world.shipNavSource = source
		fake.setNavigable(fn)
		fake.rebuildShipTerrain()
	end

	-- 선체 중심 높이 = 수면 - 흘수 + 선체 반높이
	function world.hullCenterY(vehicleId, waterY)
		local stats = world.Config.Ship.Stats[vehicleId]
		local spec = assets[vehicleId]
		if stats == nil or spec == nil then
			error("world.hullCenterY: 함선이 아니다: " .. tostring(vehicleId), 2)
		end
		return (waterY or world.waterY()) - stats.Draft + spec.Size[2] / 2
	end

	function world.setShipSpawns(baseId, spawns)
		local fake = mapFake()
		if fake.plan == nil then
			error("world.setShipSpawns: 가짜 MapService 계획이 없다", 2)
		end
		local bases, found = {}, false
		for _, base in fake.plan.Bases do
			if base.Id == baseId then
				local copy = table.clone(base)
				copy.ShipSpawns = table.freeze(table.clone(spawns))
				table.insert(bases, table.freeze(copy))
				found = true
			else
				table.insert(bases, base)
			end
		end
		if not found then
			error("world.setShipSpawns: 계획에 없는 기지: " .. tostring(baseId), 2)
		end
		fake.setBases(bases)
	end

	----- 이동·시계 -----
	-- 6c 가 이미 놓았으면 그대로 쓴다(같은 정의다)
	if world.moveVehicle == nil then
		function world.moveVehicle(model, position)
			world.silently(function()
				world.moveCharacter(model, position) -- 4단계 도우미: 모델의 모든 파트를 같은 변위로 옮긴다
			end)
			return model:GetPivot().Position
		end
	end

	function world.stepShip(seconds)
		local interval = checkInterval()
		if seconds == nil then
			seconds = interval
		end
		if not isFiniteNumber(seconds) or seconds < 0 then
			error("world.stepShip: 시간은 0 이상의 유한한 숫자여야 한다", 2)
		end
		world.step(seconds, interval)
	end

	-- 정상 항해 흉내. speed = 숫자(차체 앞 방향 수평 속력) | Vector3(그대로의 속도). 돌려주는 값: 끝 위치
	function world.sailShip(model, speed, seconds)
		if not isFiniteNumber(seconds) or seconds < 0 then
			error("world.sailShip: 시간은 0 이상의 유한한 숫자여야 한다", 2)
		end
		local velocity = speed
		if type(speed) == "number" then
			if not isFiniteNumber(speed) then
				error("world.sailShip: 속력은 유한한 숫자여야 한다", 2)
			end
			local look = model.PrimaryPart.CFrame.LookVector
			local horizontal = Vector3.new(look.X, 0, look.Z)
			if horizontal.Magnitude < TIME_EPSILON then
				error("world.sailShip: 차체가 수평 방향을 향하지 않는다", 2)
			end
			velocity = horizontal.Unit * speed
		end
		local interval = checkInterval()
		local position = model:GetPivot().Position
		local remaining = seconds
		while remaining > TIME_EPSILON do
			local dt = math.min(interval, remaining)
			remaining -= dt
			position = position + velocity * dt
			world.moveVehicle(model, position)
			world.setVelocity(model, velocity)
			world.step(dt, dt)
		end
		return position
	end

	----- 선장·함선 -----
	function world.addShipCaptain(name, o)
		o = o or {}
		local player = world.addPlayer(name or "Captain")
		local stand = o.position
			or Vector3.new(ShipWorld.PIER_STAND.x, groundY() + CAPTAIN_RISE, ShipWorld.PIER_STAND.z)
		local model = world.addHuman(player, { faction = o.faction or "Military", position = stand })
		if o.unlock ~= false then
			for _, itemId in o.unlock or SHIP_IDS do
				world.unlock(player, itemId)
			end
		end
		return player, model
	end

	function world.addShip(o)
		local options = table.clone(o or {})
		options.VehicleId = options.VehicleId or DESTROYER_ID
		options.Yaw = options.Yaw or DEFAULT_YAW
		options.Position = options.Position
			or Vector3.new(ShipWorld.SEA_STAND.x, world.hullCenterY(options.VehicleId), ShipWorld.SEA_STAND.z)
		if options.Driver == false then
			options.Driver = nil
			options.Kind = "Vehicle"
			return world.addTarget(options)
		end
		options.Seat = options.Seat or DRIVER_SEAT
		return world.addDrivenVehicle(options)
	end

	----- Anchored 기록(함선 모델 PrimaryPart) -----
	local function isShipModel(model)
		local id = model:GetAttribute("AssetId") or model:GetAttribute(namesModule.Attr.VehicleId) or model.Name
		local info = vehiclesData.Info[id]
		return info ~= nil and info.Class == "Ship"
	end

	local function appendAnchored(model, value, initial)
		local entry = {
			Kind = "Anchored",
			Index = #world.vehicleLog + 1,
			Time = world.serverTime,
			Model = model,
			Value = value,
			Initial = initial,
		}
		table.insert(world.vehicleLog, entry)
	end

	local baseTrackRoot = world.trackRoot
	world.trackRoot = function(model)
		local root = baseTrackRoot(model)
		if root ~= nil and root == model.PrimaryPart and isShipModel(model) and not world.shipAnchorTracked[root] then
			world.shipAnchorTracked[root] = true
			appendAnchored(model, root.Anchored == true, true)
			local function install()
				world.defineSetter(root, "Anchored", function(value)
					world.defineSetter(root, "Anchored", nil) -- 값을 저장하려고 잠깐 뗀다
					root.Anchored = value
					install()
					appendAnchored(model, value, nil)
				end)
			end
			install()
		end
		return root
	end
	world.shipAnchorTracked = setmetatable({}, { __mode = "k" })

	function world.anchoredWrites(model)
		local out = {}
		for _, entry in world.vehicleLog do
			if entry.Kind == "Anchored" and entry.Model == model then
				table.insert(out, entry)
			end
		end
		return out
	end

	function world.isAnchored(model)
		return model.PrimaryPart ~= nil and model.PrimaryPart.Anchored == true
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.ship 일 때 6b 투사체 부품 설치 직후 한 번 부른다).
-- hooks = { newInstance, flush, workspace, services, Enum, isDestroyed(instance), loadShared(name) }
----------------------------------------------------------------------
function ShipWorld.installClient(world, shipOpts, hooks)
	world.shipOpts = shipOpts
	local Enum = hooks.Enum
	local REMOTE = "Ship.GetNavMask" -- Names.Remote.ShipGetNavMask(리모트 이름은 계약 고정값이다. 일치는 shipworld.spec 이 본다)

	----- 가짜 ContextActionService(6c 가 이미 놓았으면 그대로) -----
	if world.actionBindCalls == nil then
		rawset(Enum, "ContextActionResult", DetectFlightWorld.closedEnum("ContextActionResult", { "Sink", "Pass" }))
		rawset(
			Enum,
			"ContextActionPriority",
			DetectFlightWorld.closedEnum("ContextActionPriority", { "Low", "Medium", "Default", "High" })
		)
		local service, control = AircraftWorld.newActionService(Enum)
		hooks.services.ContextActionService = service
		world.actionService = service
		world.actionBindCalls = control.bindCalls
		world.actionUnbindCalls = control.unbindCalls
		world.actionBindings = control.bindings
		world.actionBinding = control.binding
		world.pressSunk = control.pressSunk
	end

	----- MapReady -----
	function world.setMapReady(on)
		world.setWorkspaceAttr(hooks.loadShared("Names").Attr.MapReady, on)
	end

	----- Ship.GetNavMask 가짜 응답 -----
	local state = { response = nil, calls = 0 }

	function world.navMaskPacked(source)
		return ShipWorld.packGrid(ShipWorld.waterGrid(source), { NAV_SEA_CLASS, NAV_RIVER_CLASS })
	end

	-- 응답: nil = 기본 바다 마스크 | false = nil 응답 | ShipWorld.RAISE = 오류 | Packed 표(그대로) | 함수(부를 때마다)
	function world.setNavMaskResponse(value)
		state.response = value
	end

	function world.navMaskCalls()
		return state.calls
	end

	local function respond()
		state.calls += 1
		local value = state.response
		if value == nil then
			return world.navMaskPacked(nil)
		elseif value == false then
			return nil
		elseif value == ShipWorld.RAISE then
			error("가짜 Ship.GetNavMask: 서버 호출 오류")
		elseif type(value) == "function" then
			return value()
		end
		return value
	end

	local priorMeta = getmetatable(world.server)
	local priorIndex = priorMeta ~= nil and priorMeta.__index or nil
	setmetatable(world.server, {
		__index = function(self, name)
			if name == REMOTE then
				return respond
			end
			if type(priorIndex) == "function" then
				return priorIndex(self, name)
			elseif type(priorIndex) == "table" then
				return priorIndex[name]
			end
			return nil
		end,
	})

	----- 함선 모델·운전석 -----
	local function hullCenterY(vehicleId)
		local config = world.config
		local stats = config.Ship.Stats[vehicleId]
		local spec = hooks.loadShared("Assets/Vehicles")[vehicleId]
		if stats == nil or spec == nil then
			error("world.addDrivenShip: 함선이 아니다: " .. tostring(vehicleId), 3)
		end
		local waterY = config.Map.GroundY - config.Map.WaterDrop
		return waterY - stats.Draft + spec.Size[2] / 2
	end

	function world.addDrivenShip(vehicleId, o)
		local options = table.clone(o or {})
		local id = vehicleId or DESTROYER_ID
		options.position = options.position
			or Vector3.new(ShipWorld.SEA_STAND.x, hullCenterY(id), ShipWorld.SEA_STAND.z)
		options.yaw = options.yaw or DEFAULT_YAW
		return world.addDrivenVehicle(id, options)
	end

	----- 제약 적분 -----
	local function partsOf(model)
		local out = {}
		for _, descendant in model:GetDescendants() do
			if descendant.Size ~= nil and descendant.CFrame ~= nil then
				table.insert(out, descendant)
			end
		end
		return out
	end

	local function constraintOf(className, root)
		local found = nil
		for _, constraint in world.liveInstances(className) do
			local attachment = constraint.Attachment0
			if attachment ~= nil and attachment.Parent == root and constraint.Enabled ~= false then
				found = constraint
			end
		end
		return found
	end

	-- 차체의 LinearVelocity(Vector 모드)·AlignOrientation 이 만든 값대로 seconds 만큼 옮기고 돌린다. 돌려주는 값: 새 위치, 속도, 목표 자세(없으면 nil)
	function world.integrateShip(model, seconds, _o)
		local root = model.PrimaryPart
		local velocity, orientation = Vector3.zero, nil
		local linear = constraintOf("LinearVelocity", root)
		if linear ~= nil and linear.VelocityConstraintMode == Enum.VelocityConstraintMode.Vector then
			velocity = linear.VectorVelocity or Vector3.zero
		end
		local align = constraintOf("AlignOrientation", root)
		if align ~= nil then
			orientation = align.CFrame
		end
		world.silently(function()
			local from = root.CFrame
			local position = from.Position + velocity * seconds
			local rotation = orientation ~= nil and (orientation - orientation.Position) or (from - from.Position)
			VehicleWorld.rigidMove(partsOf(model), from, CFrame.new(position) * rotation)
			root.AssemblyLinearVelocity = velocity
		end)
		return root.CFrame.Position, velocity, orientation
	end
end

return ShipWorld
