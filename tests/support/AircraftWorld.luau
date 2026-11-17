--!nonstrict
-- 6단계(6c) 항공 차량(전투기·헬리콥터) 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다. 계약: docs/stages/stage-6c.md §9.1·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.aircraft 를 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 6b 투사체 부품(opts.projectile → tests/support/ProjectileWorld.luau) 위에 얹는다: opts.projectile 을 안 주면 aircraft 가 projectile 을 같이 켠다
-- (→ 6a 차량·5b 감지·5a 괴수·4단계 전투 부품까지 따라 켜진다. opts.projectile = false 와는 함께 못 쓴다).
-- 이 모듈의 파일 하나가 맡은 일: 공군기지 Air 패드 플랜 · 항공 소환·운전 도우미 · 속도·위치·충돌 주입 · 점검 시계 · 가짜 ContextActionService · 지면 Raycast 주입 · 제약 적분.
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "VehicleWeaponService" },
--         aircraft = true,   -- 또는 { vehicle = { 6a 차량 옵션(bases 를 안 주면 AircraftWorld.defaultBases()) }, fakes, fakeRelation, diedMode, skipDefaultVehicles, randomSequence }
--     })
--     world.init(); world.start()
--     local player = world.addAirPilot("Pilot")                                    -- 공군기지 가운데에 선 군인 + Mil_Fighter_T1·Mil_Heli_T1 해금
--     local ok, code = world.summonVehicle(player, "Mil_Fighter_T1")                 -- Air 패드에서 소환(진짜 VehicleService 경로)
--     local fighter = world.addAircraft({ VehicleId = "Mil_Fighter_T1", Position = Vector3.new(0, 120, 0), Yaw = 0 })   -- 운전자가 앉은 항공기(소환 검증 없이 summonForTest + 프롬프트 탑승)
--     world.setVelocity(fighter.Vehicle, Vector3.new(0, 0, -150))                    -- AssemblyLinearVelocity(기록 안 함, 5b 도우미)
--     world.moveVehicle(fighter.Vehicle, Vector3.new(0, 120, -37.5))                 -- 차체·좌석·날개를 그 위치로(기록 안 함)
--     world.stepAircraft()                                                           -- 시계를 항공 점검 간격(Config.Aircraft.Check.CheckInterval)만큼 흘린다(Heartbeat)
--     world.crashAircraft(fighter.Vehicle)                                           -- 충돌 주입: 속도를 한 번에 0 으로(다음 stepAircraft 의 표본이 급감을 본다)
--     world.flyAircraft(fighter.Vehicle, Vector3.new(0, 0, -150), 2)                 -- 2 초 동안 그 속도로 날기(표본 간격마다 이동 → 속도 기록 → 한 틱)
-- 더해지는 것(전부 opts.aircraft 일 때만):
--   · 가짜 계획: AircraftWorld.defaultBases() = 지상 기지 GroundBase(지상 패드 2) + 공군기지 AirBase(지상 패드 1 + Air 패드 4). opts.aircraft.vehicle.bases / plan = false 로 바꾼다.
--     opts.projectile 이나 opts.vehicle 을 직접 주면 기지(bases)도 직접 정한다. 패드 좌표: AircraftWorld.AIR_STAND(공군기지 가운데: 모든 Air 패드가 소환 범위 안) · GROUND_STAND(지상 기지 패드 곁).
--   · world.addAirPilot(이름?, { position, faction, unlock = { 항공기 ID... } | false }) → 플레이어, 캐릭터. 기본 위치 = AIR_STAND 에 GroundY + 1, 기본 해금 = 전투기·헬기(가짜 ShopService 가 있어야 한다).
--   · world.addAircraft({ VehicleId("Mil_Fighter_T1" 기본), Position(차체 중심, 기본 지면 + 100), Yaw(도), Driver = false(운전자 없이 차량만), Health, VehicleHealth, MaxHealth, Faction, Player, Name })
--     → 6b addTarget 핸들(Driver = false 면 Kind "Vehicle", 아니면 "Seated"): { Model(캐릭터|차량), Vehicle, Player, Seat, health(), vehicleHealth(), lost(), alive(), History, VehicleHistory }.
--   · world.setAircraftGroundY(y) = 가짜 MapService 계획의 GroundY(고도 점검의 BaseY)를 바꾼다.
--   · world.moveVehicle(모델, 위치) = world.moveCharacter(4단계)와 같지만 쓰기 기록(world.rootWrites)에 남기지 않는다(서비스가 쓴 것과 시험이 놓은 것을 구별한다). 돌려주는 값: 옮긴 뒤 피벗 위치.
--   · world.stepAircraft(초?) = 서버 시계를 흘린다(기본 한 점검 간격, 걸음 = 점검 간격이라 Heartbeat 한 번이 정확히 한 번의 점검 틱). world.crashAircraft(모델, { velocity, position }) 충돌 주입.
--     world.flyAircraft(모델, 속도, 초, { yaw }) = 표본 간격마다(위치 += 속도 × 간격 → AssemblyLinearVelocity = 속도 → stepAircraft). 돌려주는 값: 끝 위치.
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "AircraftDriveController" }, aircraft = true })     -- projectile(→ vehicle → detectflight → monster)을 같이 켠다
--     world.boot()
--     local jet, seats = world.addDrivenAircraft("Mil_Fighter_T1", { position = Vector3.new(0, 120, 0), yaw = 0 })   -- 내 캐릭터 + 항공기 모델 + 운전석에 앉기
--     world.setGround(20)                                                               -- 윗면 y = 20 인 지면(아래로 쏜 Raycast 가 닿는다)
--     world.keyDown("Space")                                                           -- UserInputService:IsKeyDown(Enum.KeyCode.Space) = true (4단계 도우미 그대로)
--     world.setThrottle(seats.SeatDriver, 1)                                            -- 6a 도우미 그대로
--     world.step(0.1); world.integrateAircraft(jet, 0.1)                                -- Heartbeat → 컨트롤러가 제약을 쓴다 → 제약대로 모델을 옮기고 돌린다
--     world.pressSunk("Space")                                                          -- 그 키가 ContextActionService 바인딩에 먹히는가(먹히면 true, 두 번째 값 = { Action, Returned, Called })
-- 더해지는 것(전부 opts.aircraft 일 때만):
--   · 가짜 game:GetService("ContextActionService")(= world.actionService): BindActionAtPriority(이름, 함수, 터치 버튼 여부, 우선순위, 키...)·UnbindAction(이름). 같은 이름을 다시 바인딩하면 바꿔 끼운다.
--     world.actionBindings() = 우선순위 높은 순(같으면 나중에 건 것 먼저) { Name, Callback, CreateTouchButton, Priority, Keys, Order }. world.actionBinding(이름). world.actionBindCalls / world.actionUnbindCalls = 호출 기록.
--     world.pressSunk(키, { state }) — 키 이름("Space") 또는 Enum 값. 바인딩을 우선순위대로 부르고 Pass 가 아닌 첫 반환(Sink 이거나 nil)에서 멈춘다(실제 엔진: 반환값이 없으면 입력을 먹는다).
--     UserInputService 에 InputBegan 을 쏘지는 않는다(게임 처리 여부 흉내는 시험이 정한다). Enum.ContextActionResult(Sink·Pass)·Enum.ContextActionPriority(Low·Medium·Default·High)는 닫힌 목록이다.
--   · world.setGround(윗면 y | nil) = 아래로 향한 workspace:Raycast 가 그 높이의 무한 평면에 닿는다(선분 안일 때). 못 닿으면 기존 박스 표적으로 계속한다. world.setRaycastHandler 로 직접 정한 핸들러가 먼저다.
--     결과 = { Instance(Part "AircraftGround"), Position, Normal(0,1,0), Distance, Material }.
--   · world.addDrivenAircraft(항공기 ID?, { position, yaw, seat, faction, ... world.addDrivenVehicle 와 같다 }) → 모델, 좌석 표(기본 Mil_Fighter_T1·위치 = 지면 + 100).
--   · world.integrateAircraft(모델, 초, { }) = 차체(PrimaryPart)에 달린 살아 있는 LinearVelocity(Vector 모드)의 VectorVelocity 대로 옮기고(제약이 없으면 안 움직인다),
--     AlignOrientation(Attachment0 가 차체)의 CFrame 방향으로 한 번에 돌리고(Responsiveness 는 무시), 실제 속도(AssemblyLinearVelocity)를 제약 속도로 둔다. 돌려주는 값: 새 위치, 속도, 목표 자세(없으면 nil).
--   · 가짜 LinearVelocity(VectorVelocity)·AlignOrientation(CFrame)은 5b 가 이미 기록한다: world.liveInstances("LinearVelocity")/("AlignOrientation")·world.lastWrite(제약, "VectorVelocity"|"CFrame").
--   · (D-371) BasePart:GetConnectedParts(recursive) = workspace 의 강체 결합(WeldConstraint·Weld·Motor6D 등 Part0·Part1)으로 이어진 파트(자기 자신 제외).
--     world.setAssemblyMass(모델, { masses = { [파트 이름] = 질량 }, massless = { [파트 이름] = true }, density }) = 파트 Mass·Massless 와 모든 파트의 AssemblyMass·AssemblyCenterOfMass
--     (Massless 가 아닌 파트의 합·가중 중심)를 둔다. 돌려주는 값: 질량, 중심(월드). 부르지 않으면 이 값들은 nil(컨트롤러는 제약 한도 하한을 쓴다).
--   · UserInputService:IsKeyDown·world.keyDown/keyUp·world.setMoveDirection·world.setThrottle/setSteer 는 이미 있는 것을 그대로 쓴다.
-- 흉내 내지 않는 것: 항공 물리(중력·양력·충돌·실속; integrateAircraft 는 제약 속도 × 시간의 단순 적분이고 서버 쪽 속도는 시험이 정한다), 클라이언트 소유 기체의 AssemblyLinearVelocity 복제 지연·지터,
--   AlignOrientation 의 따라가는 빠르기, 실제 ContextActionService 의 UserInputService.gameProcessedEvent 연동, 지면 이외의 Raycast 지형(건물·나무는 world.addPart + world.addTarget 박스).

local MapWorld = require("./MapWorld")
local DetectFlightWorld = require("./DetectFlightWorld")
local VehicleWorld = require("./VehicleWorld")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local AircraftWorld = {}

local FIGHTER_ID = "Mil_Fighter_T1" -- 시험 편의 값
local DRIVER_SEAT = "SeatDriver" -- Assets/Vehicles 의 운전석 이름
local DEFAULT_AIRBORNE_HEIGHT = 100 -- addAircraft/addDrivenAircraft 기본 높이(지면 위, 시험 편의 값)
local PILOT_RISE = 1 -- 군인이 서는 높이(지면 위, 시험 편의 값. 5b/6a 시험의 21 = GroundY 20 + 1 과 같다)
local GROUND_PART_SIZE = 4000 -- 지면 주입이 돌려주는 Part 의 한 변(시험 편의 값)
local GROUND_PART_THICKNESS = 4 -- 같은 Part 의 두께(시험 편의 값)
local GROUND_PART_NAME = "AircraftGround"
local DEFAULT_UNLOCK = { FIGHTER_ID, "Mil_Heli_T1" } -- addAirPilot 의 기본 해금(Data/Vehicles 의 항공기 ID)
local TIME_EPSILON = 1e-9 -- flyAircraft 가 남은 시간이 0 인지 볼 때의 오차(시험 편의 값)
local DEFAULT_DENSITY = 0.7 -- setAssemblyMass 기본 밀도(Roblox 기본 재질 Plastic 의 밀도와 같다, 시험 편의 값)
-- GetConnectedParts 가 따라가는 강체 결합 클래스(엔진 문서: Weld·Snap·ManualWeld·Motor·Motor6D·WeldConstraint)
local JOINT_CLASSES =
	{ WeldConstraint = true, Weld = true, ManualWeld = true, Snap = true, Motor = true, Motor6D = true }

----------------------------------------------------------------------
-- 순수 도우미: 가짜 계획(공군기지·지상 기지)
----------------------------------------------------------------------

-- 공군기지 가운데에 선 군인의 위치(수평). 모든 Air 패드가 Config.Vehicle.Summon.Range(90) 안이다.
AircraftWorld.AIR_STAND = table.freeze({ x = -100, z = -100 })
-- 지상 기지 지상 패드 곁에 선 군인의 위치(수평). 이 기지에는 Air 패드가 없다.
AircraftWorld.GROUND_STAND = table.freeze({ x = 100, z = 120 })

-- 공군기지: 지상 패드 1(SM01) + Air 패드 4(SM02~SM05, 40x40, 50 간격이라 겹치지 않는다). 계약: 공군기지 Air 패드 4곳(+ 지상 패드)
function AircraftWorld.airBase()
	return VehicleWorld.base("AirBase", "Air", -100, -100, 90, {
		VehicleWorld.pad("AirBase/SM01", "Ground", -100, -130, 180),
		VehicleWorld.pad("AirBase/SM02", "Air", -175, -60, 0),
		VehicleWorld.pad("AirBase/SM03", "Air", -125, -60, 0),
		VehicleWorld.pad("AirBase/SM04", "Air", -75, -60, 0),
		VehicleWorld.pad("AirBase/SM05", "Air", -25, -60, 0),
	})
end

-- 지상 기지: 지상 패드 2(SM01·SM02). Air 패드가 없어서 거기서는 항공기를 못 소환한다(NoPad).
function AircraftWorld.groundBase()
	return VehicleWorld.base("GroundBase", "Ground", 100, 100, 0, {
		VehicleWorld.pad("GroundBase/SM01", "Ground", 100, 130, 0),
		VehicleWorld.pad("GroundBase/SM02", "Ground", 130, 130, 90),
	})
end

function AircraftWorld.defaultBases()
	return { AircraftWorld.groundBase(), AircraftWorld.airBase() }
end

-- opts.aircraft 에서 opts.projectile 옵션을 만든다(opts.projectile 을 안 줬을 때). aircraft 의 fakes·fakeRelation·diedMode·skipDefaultVehicles·randomSequence 는 그대로 넘기고,
-- vehicle 옵션은 복사해서 bases 를 안 줬으면(plan = false 가 아니면) AircraftWorld.defaultBases() 를 채운다.
function AircraftWorld.projectileOptions(aircraftOpts)
	local out = table.clone(aircraftOpts)
	local vehicle = table.clone(type(aircraftOpts.vehicle) == "table" and aircraftOpts.vehicle or {})
	if vehicle.plan ~= false and vehicle.bases == nil then
		vehicle.bases = AircraftWorld.defaultBases()
	end
	out.vehicle = vehicle
	return out
end

----------------------------------------------------------------------
-- 순수 도우미: 지면 Raycast
----------------------------------------------------------------------

-- 선분 origin + direction × t (t ∈ [0, 1]) 가 윗면 y = topY 인 무한 평면에 닿는 곳. 아래로 향하고(direction.Y < 0) 시작점이 윗면 위(같아도 된다, 아래면 t < 0)이고 선분 안이어야 한다.
-- 돌려주는 값: { Position, Normal, Distance, T } 또는 nil(못 닿음).
function AircraftWorld.groundHit(origin, direction, topY)
	if direction.Y >= 0 then
		return nil
	end
	local t = (topY - origin.Y) / direction.Y
	if t < 0 or t > 1 then
		return nil
	end
	return {
		Position = origin + direction * t,
		Normal = Vector3.new(0, 1, 0),
		Distance = t * direction.Magnitude,
		T = t,
	}
end

----------------------------------------------------------------------
-- 순수 도우미: 가짜 ContextActionService
----------------------------------------------------------------------

-- 이름.항목 문자열 값을 돌려주는 열린 가짜 Enum(순수 시험용). 가짜 클라이언트 세계에는 ClientWorld 의 것이 있다.
function AircraftWorld.openEnum()
	return setmetatable({}, {
		__index = function(_, enumName)
			return setmetatable({}, {
				__index = function(_, itemName)
					return enumName .. "." .. itemName
				end,
			})
		end,
	})
end

local function isFiniteNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Enum: Enum.ContextActionResult·UserInputState·UserInputType·KeyCode 를 가진 표. 돌려주는 값: service(game:GetService 가 돌려줄 객체), control(시험용 조회·입력)
function AircraftWorld.newActionService(Enum)
	local state = { list = {}, nextOrder = 0, bindCalls = {}, unbindCalls = {} }
	local service = {}

	function service.BindActionAtPriority(_self, name, handler, createTouchButton, priority, ...)
		if type(name) ~= "string" or name == "" then
			error(
				"가짜 ContextActionService:BindActionAtPriority: 이름은 빈 문자열이 아닌 string 이어야 한다",
				2
			)
		end
		if type(handler) ~= "function" then
			error("가짜 ContextActionService:BindActionAtPriority: 핸들러는 function 이어야 한다", 2)
		end
		if type(createTouchButton) ~= "boolean" then
			error("가짜 ContextActionService:BindActionAtPriority: createTouchButton 은 boolean 이어야 한다", 2)
		end
		if not isFiniteNumber(priority) then
			error("가짜 ContextActionService:BindActionAtPriority: 우선순위는 유한한 number 여야 한다", 2)
		end
		local keys = table.pack(...)
		for index = 1, keys.n do
			if keys[index] == nil then
				error("가짜 ContextActionService:BindActionAtPriority: 키가 nil 이다(" .. index .. "번째)", 2)
			end
		end
		state.nextOrder += 1
		local binding = {
			Name = name,
			Callback = handler,
			CreateTouchButton = createTouchButton,
			Priority = priority,
			Keys = table.move(keys, 1, keys.n, 1, {}),
			Order = state.nextOrder,
		}
		table.insert(state.bindCalls, { Name = name, Priority = priority, Keys = table.clone(binding.Keys) })
		for index, existing in state.list do
			if existing.Name == name then
				table.remove(state.list, index) -- 같은 이름은 바꿔 끼운다
				break
			end
		end
		table.insert(state.list, binding)
	end

	function service.UnbindAction(_self, name)
		if type(name) ~= "string" then
			error("가짜 ContextActionService:UnbindAction: 이름은 string 이어야 한다", 2)
		end
		local found = false
		for index, existing in state.list do
			if existing.Name == name then
				table.remove(state.list, index)
				found = true
				break
			end
		end
		table.insert(state.unbindCalls, { Name = name, Found = found })
	end

	local control = { bindCalls = state.bindCalls, unbindCalls = state.unbindCalls }

	-- 우선순위 높은 순(같으면 나중에 건 것 먼저)의 바인딩 사본
	function control.bindings()
		local out = table.clone(state.list)
		table.sort(out, function(a, b)
			if a.Priority ~= b.Priority then
				return a.Priority > b.Priority
			end
			return a.Order > b.Order
		end)
		return out
	end

	function control.binding(name)
		for _, binding in state.list do
			if binding.Name == name then
				return binding
			end
		end
		return nil
	end

	-- 키(이름 "Space" 또는 Enum 값)를 눌렀을 때 바인딩에 먹히는가. 돌려주는 값: 먹혔는가, { Action(먹은 바인딩 이름|nil), Returned(그 핸들러 반환값), Called(불린 이름들) }
	function control.pressSunk(key, o)
		o = o or {}
		local keyValue = key
		if type(key) == "string" and string.find(key, ".", 1, true) == nil then
			keyValue = Enum.KeyCode[key]
		end
		local inputState = o.state or "Begin"
		if string.find(inputState, ".", 1, true) == nil then
			inputState = Enum.UserInputState[inputState]
		end
		local input = {
			UserInputType = Enum.UserInputType.Keyboard,
			KeyCode = keyValue,
			UserInputState = inputState,
			Position = Vector3.zero,
			Delta = Vector3.zero,
		}
		local called = {}
		for _, binding in control.bindings() do
			if table.find(binding.Keys, keyValue) ~= nil then
				table.insert(called, binding.Name)
				local returned = binding.Callback(binding.Name, inputState, input)
				if returned ~= Enum.ContextActionResult.Pass then
					return true, { Action = binding.Name, Returned = returned, Called = called }
				end
			end
		end
		return false, { Called = called }
	end

	return service, control
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.aircraft 일 때 6b 투사체 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다)
----------------------------------------------------------------------
function AircraftWorld.installServer(world, aircraftOpts)
	world.aircraftOpts = aircraftOpts

	-- 모듈은 여기서 미리 읽어 둔다(처음 읽는 require 는 yield 하는데 서버 콜백 안에서 불리는 훅이 있다)
	world.load("Shared/Config/Aircraft")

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

	----- 지면 높이 -----
	function world.setAircraftGroundY(y)
		if not isFiniteNumber(y) then
			error("world.setAircraftGroundY: y 는 유한한 숫자여야 한다", 2)
		end
		local map = world.fakes ~= nil and world.fakes.MapService or nil
		if map == nil or map.plan == nil then
			error("world.setAircraftGroundY: 가짜 MapService 계획이 없다", 2)
		end
		local plan = table.clone(map.plan)
		plan.GroundY = y
		plan.WaterY = y - world.Config.Map.WaterDrop
		map.plan = table.freeze(plan)
	end

	----- 이동·속도·시계 -----
	function world.moveVehicle(model, position)
		world.silently(function()
			world.moveCharacter(model, position) -- 4단계 도우미: 모델의 모든 파트를 같은 변위로 옮긴다(이름과 달리 캐릭터가 아니어도 된다)
		end)
		return model:GetPivot().Position
	end

	function world.stepAircraft(seconds)
		local interval = checkInterval()
		if seconds == nil then
			seconds = interval
		end
		if not isFiniteNumber(seconds) or seconds < 0 then
			error("world.stepAircraft: 시간은 0 이상의 유한한 숫자여야 한다", 2)
		end
		world.step(seconds, interval)
	end

	-- 충돌 주입. o = { velocity(기본 0 벡터), position(주면 그 위치로 옮긴다) }. 기록하지 않는다.
	function world.crashAircraft(model, o)
		o = o or {}
		if o.position ~= nil then
			world.moveVehicle(model, o.position)
		end
		world.setVelocity(model, o.velocity or Vector3.zero)
	end

	-- 정상 비행 흉내: 표본 간격마다 (위치 += 속도 × 간격 → AssemblyLinearVelocity = 속도 → 점검 한 틱). 돌려주는 값: 끝 위치
	function world.flyAircraft(model, velocity, seconds)
		if not isFiniteNumber(seconds) or seconds < 0 then
			error("world.flyAircraft: 시간은 0 이상의 유한한 숫자여야 한다", 2)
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

	----- 조종사·항공기 -----
	function world.addAirPilot(name, o)
		o = o or {}
		local player = world.addPlayer(name or "Pilot")
		local stand = o.position
			or Vector3.new(AircraftWorld.AIR_STAND.x, groundY() + PILOT_RISE, AircraftWorld.AIR_STAND.z)
		local model = world.addHuman(player, { faction = o.faction or "Military", position = stand })
		if o.unlock ~= false then
			for _, itemId in o.unlock or DEFAULT_UNLOCK do
				world.unlock(player, itemId)
			end
		end
		return player, model
	end

	function world.addAircraft(o)
		local options = table.clone(o or {})
		options.VehicleId = options.VehicleId or FIGHTER_ID
		options.Position = options.Position or Vector3.new(0, groundY() + DEFAULT_AIRBORNE_HEIGHT, 0)
		if options.Driver == false then
			options.Driver = nil
			options.Kind = "Vehicle"
			return world.addTarget(options)
		end
		options.Seat = options.Seat or DRIVER_SEAT
		return world.addDrivenVehicle(options)
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.aircraft 일 때 6b 투사체 부품 설치 직후 한 번 부른다).
-- hooks = { newInstance, flush, workspace, services, instanceMethods, Enum, isDestroyed(instance), loadShared(name) }
----------------------------------------------------------------------
function AircraftWorld.installClient(world, aircraftOpts, hooks)
	world.aircraftOpts = aircraftOpts
	local Enum = hooks.Enum

	----- 닫힌 열거형(오타를 잡는다) -----
	rawset(Enum, "ContextActionResult", DetectFlightWorld.closedEnum("ContextActionResult", { "Sink", "Pass" }))
	rawset(
		Enum,
		"ContextActionPriority",
		DetectFlightWorld.closedEnum("ContextActionPriority", { "Low", "Medium", "Default", "High" })
	)

	----- 가짜 ContextActionService -----
	local service, control = AircraftWorld.newActionService(Enum)
	hooks.services.ContextActionService = service
	world.actionService = service
	world.actionBindCalls = control.bindCalls
	world.actionUnbindCalls = control.unbindCalls
	world.actionBindings = control.bindings
	world.actionBinding = control.binding
	world.pressSunk = control.pressSunk

	----- 지면 Raycast 주입(world.setRaycastHandler 로 정한 핸들러가 먼저, 그다음 지면, 그다음 박스 표적) -----
	local ground = { top = nil, part = nil }
	local userHandler = nil
	local baseSetHandler = world.setRaycastHandler

	function world.setRaycastHandler(fn)
		userHandler = fn
	end

	local function groundPart(top)
		if ground.part == nil then
			local part = hooks.newInstance("Part")
			part.Name = GROUND_PART_NAME
			part.Size = Vector3.new(GROUND_PART_SIZE, GROUND_PART_THICKNESS, GROUND_PART_SIZE)
			part.Anchored = true
			part.Parent = hooks.workspace
			ground.part = part
		end
		ground.part.CFrame = CFrame.new(0, top - GROUND_PART_THICKNESS / 2, 0)
		return ground.part
	end

	baseSetHandler(function(origin, direction, params, index)
		if userHandler ~= nil then
			local answer = userHandler(origin, direction, params, index)
			if answer ~= nil then
				return answer
			end
		end
		if ground.top ~= nil then
			local hit = AircraftWorld.groundHit(origin, direction, ground.top)
			if hit ~= nil then
				return {
					Instance = groundPart(ground.top),
					Position = hit.Position,
					Normal = hit.Normal,
					Distance = hit.Distance,
					Material = Enum.Material.Plastic,
				}
			end
		end
		return nil
	end)

	-- 윗면 y 를 정한다(nil 이면 지면 주입을 끈다)
	function world.setGround(topY)
		if topY ~= nil and not isFiniteNumber(topY) then
			error("world.setGround: 윗면 y 는 유한한 숫자 또는 nil 이어야 한다", 2)
		end
		ground.top = topY
	end

	local function groundTop()
		return world.config.Map.GroundY
	end

	----- 어셈블리 질량 흉내(D-371: 컨트롤러가 질량·관성으로 제약 한도를 정한다) -----
	local methods = hooks.instanceMethods

	-- BasePart:GetConnectedParts(recursive): 강체 결합(JOINT_CLASSES 의 Part0·Part1, Enabled ~= false)으로 이어진 파트. 결합은 workspace 전체에서 찾는다.
	-- recursive 면 어셈블리 전체, 아니면 바로 붙은 파트만. 자기 자신은 넣지 않는다(엔진 문서가 정하지 않아 컨트롤러가 직접 넣는다 — 빠뜨리면 시험이 잡는다).
	function methods.GetConnectedParts(self, recursive)
		local neighbours = {}
		for _, joint in hooks.workspace:GetDescendants() do
			if JOINT_CLASSES[joint.ClassName] and joint.Enabled ~= false then
				local a, b = joint.Part0, joint.Part1
				if a ~= nil and b ~= nil and a ~= b then
					neighbours[a] = neighbours[a] or {}
					neighbours[b] = neighbours[b] or {}
					table.insert(neighbours[a], b)
					table.insert(neighbours[b], a)
				end
			end
		end
		local seen, out, queue = { [self] = true }, {}, { self }
		while #queue > 0 do
			local current = table.remove(queue, 1)
			for _, other in neighbours[current] or {} do
				if not seen[other] then
					seen[other] = true
					table.insert(out, other)
					if recursive == true then
						table.insert(queue, other)
					end
				end
			end
		end
		return out
	end

	-- 엔진이 계산하는 질량 값을 둔다: 모델의 BasePart 마다 Mass(o.masses[이름], 없으면 부피 × o.density(기본 DEFAULT_DENSITY)), o.massless[이름] = true 면 Massless,
	-- Massless 가 아닌 파트의 합·가중 중심을 모든 파트의 AssemblyMass·AssemblyCenterOfMass 로(쓰기 기록 없음). 부르지 않으면 이 값들은 nil 이다. 돌려주는 값: 질량, 중심(월드)
	function world.setAssemblyMass(model, o)
		o = o or {}
		local density = o.density or DEFAULT_DENSITY
		local parts = {}
		for _, descendant in model:GetDescendants() do
			if descendant:IsA("BasePart") then
				table.insert(parts, descendant)
			end
		end
		local total, weighted = 0, Vector3.zero
		world.silently(function()
			for _, part in parts do
				local size = part.Size
				local mass = (o.masses ~= nil and o.masses[part.Name]) or size.X * size.Y * size.Z * density
				part.Mass = mass
				if o.massless ~= nil and o.massless[part.Name] then
					part.Massless = true
				end
				if part.Massless ~= true then
					total += mass
					weighted += part.CFrame.Position * mass
				end
			end
		end)
		local center = if total > 0 then weighted / total else model.PrimaryPart.CFrame.Position
		world.silently(function()
			for _, part in parts do
				part.AssemblyMass = total
				part.AssemblyCenterOfMass = center
			end
		end)
		return total, center
	end

	----- 항공기 모델·운전석 -----
	function world.addDrivenAircraft(vehicleId, o)
		local options = table.clone(o or {})
		options.position = options.position or Vector3.new(0, groundTop() + DEFAULT_AIRBORNE_HEIGHT, 0)
		return world.addDrivenVehicle(vehicleId or FIGHTER_ID, options)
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
	function world.integrateAircraft(model, seconds, _o)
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

return AircraftWorld
