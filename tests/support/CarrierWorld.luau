--!nonstrict
-- 7단계(7b) 항공모함 갑판(갑판 항공 소환·갑판 스폰 지점 선택·아군 함선 수리) 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다.
-- 계약: docs/stages/stage-7b.md §9.1·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.carrier 를 켜면 이 모듈이 7a ShipWorld 와 6c AircraftWorld 위에 아래를 더한다(켜지 않으면 기본 동작은 그대로다).
-- opts.carrier = true | { vehicle = { 6a 차량 옵션 }, fakes, fakeRelation, diedMode, skipDefaultVehicles, randomSequence } — opts.ship 과 opts.aircraft 를 (안 줬으면) 같은 옵션으로 같이 켠다
-- (→ 6b 투사체·6a 차량·5b 감지·5a 괴수·4단계 전투 부품까지 따라 켜진다). 기본 기지 = 지상 기지 + 공군기지(Air 패드 4) + 해군기지(함선 지점 3)(ShipWorld.projectileOptions 가 합성).
-- opts.ship = false 나 opts.projectile = false 와는 함께 못 쓴다.
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "VehicleService", "SpawnChoiceService" },
--         carrier = true,
--         patches = ServiceWorld.oversizedAircraft("Mil_Fighter_T1"),     -- (선택) Data/Vehicles.Info[ID].Size = "Oversized" 를 모듈을 읽을 때 주입(= CarrierWorld.oversizedAircraft)
--     })
--     world.init(); world.start()
--     local carrier = world.addCarrier({ Owner = player, Position = Vector3.new(900, y, 300), Yaw = 270, Speed = 0 })   -- 항모(빈 배). 7a addShip 핸들 + CarrierId(VehicleService.getCarriers 가 있을 때)
--     local soldier = world.addAirPilot("Soldier")                                                                      -- 6c: 군인 + 전투기·헬기 해금(가짜 ShopService)
--     world.standOnDeck(soldier, carrier, 1)                                                                            -- 갑판 패드 1 위(루트 = 갑판 윗면 + STAND_RISE)에 세운다
--     local ok, code = world.summonVehicle(soldier, "Mil_Fighter_T1")                                                    -- 진짜 VehicleService 소환 경로(갑판 패드)
--     local pad = world.deckPadWorld(carrier, 1)                                                                        -- 기준 구현으로 계산한 갑판 패드의 월드 좌표(x, z, Y, Yaw)
--     world.setCarrierSpeed(carrier, 20)                                                                                -- 이동 중 갑판(AssemblyLinearVelocity = 앞 방향 수평 속력)
--     world.stepRepair()                                                                                                -- 수리 간격(Config.Carrier.Repair.Interval)만큼 시계를 흘린다(Heartbeat 한 번 = 수리 한 틱)
-- 더해지는 것(전부 opts.carrier 일 때만):
--   · world.addCarrier({ Owner = 플레이어?, Position?, Yaw(도)?, Speed?, Health?, VehicleHealth?, MaxHealth?, Driver = false(기본: 운전자 없는 빈 배. true 면 Owner 가 운전석에 앉는다), Name?, Faction? })
--     → 7a addShip 핸들({ Model, Vehicle, Player?, Seat?, health(), vehicleHealth(), lost(), alive(), History ... }) + CarrierId(world.carrierId 의 값, 없으면 nil) + CarrierModel(차량 Model).
--     기본 위치·방향은 addShip(SEA_STAND 의 수면 중심 높이·Yaw 270). Speed 를 주면 setCarrierSpeed 와 같다.
--   · world.carrierId(핸들|모델) = VehicleService.getCarriers() 에서 그 Model 을 찾은 식별자(서비스에 getCarriers 가 없거나 살아 있는 항모가 아니면 nil). 서버 쪽 구현을 믿고 쓰는 값이라 deck-server 가 있어야 값이 나온다.
--   · world.deckPadWorld(핸들|모델, 패드 번호) → { Index, Id(로컬 "DeckPad1"), x, z, Y, Yaw(도, 0 이상 360 미만), Position = Vector3(x, Y, z) } — **CarrierDeck 와 따로 구현한 기준값**(항모의 지금 위치·방향 +
--     Data/Vehicles.Info[ID].Deck + Config.Carrier). Y = 항모 Y + TopY + PadThickness(소환한 항공기 바닥 높이의 기준), Yaw = 항모 방위 + 패드 Yaw.
--     world.deckSpawnWorld(핸들|모델, 번호) → { Index, Id, Position = Vector3(루트 높이 = 항모 Y + TopY + Spawn.HeightOffset), Yaw(라디안) }.
--   · world.standOnDeck(플레이어, 핸들|모델, 패드 번호?) → Vector3: 캐릭터 루트를 갑판 윗면 + STAND_RISE(3, 시험 편의 값) 높이로 옮긴다. 번호를 주면 그 패드의 수평 위치, 안 주면 항모 몸체 중심의 수평 위치.
--     캐릭터가 없으면 군대 캐릭터를 만든다(6c addHuman). 쓰기 기록(world.rootWrites)에 남지 않는다.
--   · world.setCarrierSpeed(핸들|모델, 속력) → 속도 벡터: AssemblyLinearVelocity = 앞 방향 수평 × 속력(기록 안 함). 서버는 이 값(수평 크기)으로 정지 여부(MaxSummonSpeed)를 판단한다.
--     (실제 엔진에서는 Anchored 인 빈 배의 속도가 0 으로 읽히지만 시험용 가짜에서는 쓴 값이 그대로 읽힌다.)
--   · world.stepRepair(초?) = 서버 시계를 흘린다(기본 Config.Carrier.Repair.Interval, 걸음 = 그 간격이라 Heartbeat 한 번이 정확히 한 번의 수리 틱). 부상 함선은 world.addShip({ Health = ... }) 로 만든다.
--   · world.oversizedAircraft(항공기 ID) = 이 세계의 Data/Vehicles.Info[ID].Size 를 "Oversized" 로 바꾼다(이미 읽은 모듈의 표를 직접 고친다. 세계마다 모듈을 따로 읽으므로 다른 세계에 번지지 않는다). 되돌리는 함수를 돌려준다.
--     세계를 만들 때 넣고 싶으면 정적 함수 CarrierWorld.oversizedAircraft(ID 또는 ID 목록)(= ServiceWorld.oversizedAircraft)가 opts.patches 값을 돌려준다.
--   · 스폰 흐름 — 두 가지 세계가 있다.
--       (가짜 SpawnService: 기본. 4단계 가짜에 registerSpawnOverride 가 없으면 이 모듈이 더한다) registerSpawnOverride(진영, fn) → 해제 함수(진영당 여러 개, 등록 순서, 해제는 자기 항목만).
--         world.spawnOverride(플레이어) = 그 플레이어 진영의 오버라이드를 등록 순서대로 불러 처음 유효한 CFrame(typeof == "CFrame" 이고 위치가 유한)을 돌려준다(nil·오류·잘못된 값은 다음으로, 모두 실패하면 nil).
--       (진짜 SpawnService: opts.combat.fakes / opts.carrier.fakes 에서 "SpawnService" 를 빼고 opts.services 에 넣는다. scheduler 가 켜져 있어야 한다 — 차량 부품이 켠다) 플레이어를 world.addPlayer 로 만들면
--         LoadCharacterAsync·RequestStreamAroundAsync·CharacterAdded 가 붙는다(spawngate_sim 의 가짜와 같은 가정: 0.5초·0.2초 대기 뒤 4단계 캐릭터를 만들어 붙인다).
--         world.spawnPlayer(플레이어, 진영 = "Military", { timeout }) = 진영 선택(이미 그 진영이면 생략) 후 Alive 가 될 때까지 시계를 흘린다. 돌려주는 값: 스폰 CFrame(캐릭터 피벗), 캐릭터.
--         world.respawn(플레이어, { timeout }) = 살아 있는 캐릭터를 죽이고(체력 0) 부활 쿨타임 후 새 캐릭터가 Alive 가 될 때까지 시계를 흘린다. 돌려주는 값: 새 스폰 CFrame(캐릭터 피벗), 캐릭터.
--         (같은 세계에서 world.addHuman 으로 캐릭터를 직접 만들면 SpawnService 상태와 어긋난다 — 진짜 SpawnService 세계의 캐릭터는 spawnPlayer/respawn 으로 만든다.)
--   · world.spawnChoiceCalls = 서비스가 SpawnService.registerSpawnOverride 로 등록한 함수가 불린 기록 { Player, Faction, Time, Ok, Result | Error }(가짜·진짜 모두. 서비스에 그 함수가 있을 때만 감싼다).
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "VehicleController", "SpawnChoiceController" }, carrier = true })   -- ship·aircraft(→ projectile → vehicle → detectflight → monster)를 같이 켠다
--     world.boot()
--     world.setChoicesResponse(world.choicesSnapshot({ Current = "C1", Carriers = { world.choiceEntry({ Id = "C1", OwnerName = "Kim", IsMine = true }) } }))    -- Spawn.GetChoices 응답
--     world.setSetChoiceResponse(function(choice) return true, "Ok", choice end)                                                                                 -- Spawn.SetChoice 응답
--     world.getChoicesCalls(); world.setChoiceCalls()                                                                                                             -- 호출 기록
--     world.fireChoiceChanged({ Seq = 3, Current = nil, Reason = "CarrierGone" })                                                                                  -- Spawn.ChoiceChanged 수신
--     world.setSnapshot(world.vehicleSnapshot({ Pads = { Air = "Ready" }, BasePads = { Air = "NoPad" }, Deck = "Ready" }))                                          -- Vehicle.GetState 응답(BasePads·Deck 포함)
-- 더해지는 것(전부 opts.carrier 일 때만):
--   · 가짜 Net.invokeServer("Spawn.GetChoices"): world.setChoicesResponse(값) — nil(기본) = world.choicesSnapshot() 의 새 번호 스냅샷(Current = nil, Carriers = {}) | false = nil 응답 | CarrierWorld.RAISE = 서버 호출 오류(error) |
--     표 = 그대로 | 함수 = 부를 때마다 그 반환값(함수 안에서 error 해도 된다. coroutine.yield(ClientWorld.PENDING) 로 응답을 미룰 수도 있다). world.getChoicesCalls() = 호출 횟수.
--   · 가짜 Net.invokeServer("Spawn.SetChoice"): world.setSetChoiceResponse(값) — nil(기본) = (true, "Ok", 받은 선택) | false = nil 응답 | RAISE = 오류 | { ok, code, current } 표 = 그대로 | 함수 = 인자를 받아 그 반환값.
--     world.setChoiceCalls() = 호출 기록 { Index, Args(table.pack), Choice(첫 인자), Time = world.now }. world.clearChoiceCalls().
--   · world.choicesSnapshot({ Seq(생략하면 지금까지 보낸 번호 + 1), Current, Carriers }) = ChoicesSnapshot 표. world.choiceEntry({ Id = "C1", OwnerName, IsMine = false, DeckUsable = true }) = 목록 항목 표.
--   · world.fireChoiceChanged(페이로드) = Spawn.ChoiceChanged 수신(world.fire 와 같다: 컨트롤러가 아직 구독하지 않았으면 시험 오류).
--   · world.vehicleSnapshot(o) 가 o.BasePads(= { [종류] = "Ready"|"NoPad"|"Busy" }, 안 준 종류는 Pads 와 같은 기본값 | true = Pads 와 같게)·o.Deck("None"|"Moving"|"Ready")를 담는다(안 주면 7a 와 같은 표).
--     Net.invokeServer 기본 응답(Vehicle.GetState)은 이 함수를 부르므로 world.setSnapshot(nil) 인 기본 응답에도 o 없이 7a 와 같은 표가 나간다.
-- 흉내 내지 않는 것: 서버의 선택 검증·폴백·알림(SpawnChoiceService 가 한다), 호출 제한, 네트워크 지연·순서 뒤집힘(시험이 PENDING 으로 만든다).

local MapWorld = require("./MapWorld")

local Vector3 = MapWorld.Vector3

local CarrierWorld = {}

local CARRIER_ID = "Mil_Carrier_T1" -- Data/Vehicles 의 항모 ID
local STAND_RISE = 3 -- standOnDeck: 캐릭터 루트 높이 = 갑판 윗면 + 이 값(시험 편의 값. 서 있는 높이에 가깝고 MaxVerticalGap 안이다)
local LOAD_DELAY = 0.5 -- 진짜 SpawnService 세계의 가짜 LoadCharacterAsync 가 기다리는 시간(초, spawngate_sim 의 가짜와 같은 시험 편의 값)
local STREAM_DELAY = 0.2 -- 가짜 RequestStreamAroundAsync 가 기다리는 시간(초, 같은 시험 편의 값)
local LOAD_HEIGHT = 5 -- 가짜 LoadCharacterAsync 가 캐릭터를 처음 두는 높이(SpawnService 가 곧 옮긴다. 시험 편의 값)
local SPAWN_TIMEOUT = 120 -- spawnPlayer/respawn 이 Alive 를 기다리는 최대 시간(초, 시험 편의 값)
local PHASE_ALIVE = "Alive"
local DEFAULT_SPAWN_FACTION = "Military"
local REMOTE_GET_CHOICES = "Spawn.GetChoices" -- Names.Remote.SpawnGetChoices (일치는 carrierworld.spec 이 본다)
local REMOTE_SET_CHOICE = "Spawn.SetChoice" -- Names.Remote.SpawnSetChoice
local DEFAULT_ENTRY_ID = "C1"

-- 서버 호출 오류 응답(setChoicesResponse·setSetChoiceResponse 에 넘기는 표지)
CarrierWorld.RAISE = table.freeze({ Raise = true })
CarrierWorld.STAND_RISE = STAND_RISE
CarrierWorld.CARRIER_ID = CARRIER_ID

local function isFiniteNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isInstance(value)
	return MapWorld.typeof(value) == "Instance"
end

----------------------------------------------------------------------
-- 순수 도우미: 기준 구현(CarrierDeck 와 따로 쓴 같은 규칙 — carrierworld.spec 이 둘을 맞춰 본다)
----------------------------------------------------------------------

-- 로컬 오프셋(오른쪽 ox, 앞(-Z 쪽) 기준 z = oz) → 월드 수평 변위. CFrame.Angles(0, yaw, 0) 회전과 같다.
function CarrierWorld.rotate(yaw, ox, oz)
	local sin, cos = math.sin(yaw), math.cos(yaw)
	return ox * cos + oz * sin, -ox * sin + oz * cos
end

-- CFrame 의 방위(라디안): 앞 = LookVector 의 수평 성분이 (-sin yaw, -cos yaw) 가 되는 값
function CarrierWorld.yawOf(cframe)
	local look = cframe.LookVector
	return math.atan2(-look.X, -look.Z)
end

-- 갑판 패드의 월드 값. cfg = Config.Carrier, deck = Data/Vehicles.Info[ID].Deck, position = Vector3(몸체 중심), yaw = 라디안
function CarrierWorld.padWorld(cfg, deck, position, yaw, index)
	local pad = deck.Pads[index]
	if pad == nil then
		error("CarrierWorld.padWorld: 그런 갑판 패드가 없다: " .. tostring(index), 2)
	end
	local dx, dz = CarrierWorld.rotate(yaw, pad.Offset[1], pad.Offset[3])
	local x, z = position.X + dx, position.Z + dz
	local y = position.Y + deck.TopY + cfg.Deck.PadThickness
	return {
		Index = index,
		Id = pad.Id,
		x = x,
		z = z,
		Y = y,
		Yaw = (math.deg(yaw) + pad.Yaw) % 360,
		Position = Vector3.new(x, y, z),
	}
end

-- 갑판 부활 지점의 월드 값(루트 높이)
function CarrierWorld.spawnWorld(cfg, deck, position, yaw, index)
	local spawn = deck.Spawns[index]
	if spawn == nil then
		error("CarrierWorld.spawnWorld: 그런 갑판 부활 지점이 없다: " .. tostring(index), 2)
	end
	local dx, dz = CarrierWorld.rotate(yaw, spawn.Offset[1], spawn.Offset[3])
	return {
		Index = index,
		Id = spawn.Id,
		Position = Vector3.new(position.X + dx, position.Y + deck.TopY + cfg.Spawn.HeightOffset, position.Z + dz),
		Yaw = yaw + math.rad(spawn.Yaw),
	}
end

-- opts.patches 값: Data/Vehicles.Info[ID].Size = "Oversized". ids = ID 문자열 또는 ID 목록. 키는 모듈 경로("Shared/Data/Vehicles")다.
function CarrierWorld.oversizedAircraft(ids)
	local list = type(ids) == "table" and ids or { ids }
	if #list == 0 then
		error("CarrierWorld.oversizedAircraft: 항공기 ID 가 하나 이상 필요하다", 2)
	end
	return {
		["Shared/Data/Vehicles"] = function(module)
			for _, id in list do
				local info = module.Info[id]
				if info == nil then
					error("CarrierWorld.oversizedAircraft: Data/Vehicles 에 없는 ID: " .. tostring(id), 0)
				end
				info.Size = "Oversized"
			end
		end,
	}
end

-- opts.carrier 에서 opts.ship·opts.aircraft 에 넘길 공통 옵션(6a 차량 옵션·가짜 서비스·사망 방식·기본 차량 건너뛰기·고정 수열)을 복사한다
local SHARED_KEYS = { "vehicle", "fakes", "fakeRelation", "diedMode", "skipDefaultVehicles", "randomSequence" }
function CarrierWorld.commonOptions(carrierOpts)
	local out = {}
	for _, key in SHARED_KEYS do
		out[key] = carrierOpts[key]
	end
	return out
end

-- Spawn.GetChoices 응답의 항목 표
function CarrierWorld.choiceEntry(o)
	o = o or {}
	return {
		Id = o.Id or DEFAULT_ENTRY_ID,
		OwnerName = o.OwnerName,
		IsMine = o.IsMine == true,
		DeckUsable = o.DeckUsable ~= false,
	}
end

----------------------------------------------------------------------
-- 서버: 가짜 서비스 확장(ServiceWorld 가 world.fakes 를 만든 직후, ShipWorld.extendFakes 뒤에 부른다)
----------------------------------------------------------------------
function CarrierWorld.extendFakes(world, fakes, _carrierOpts)
	local fake = fakes.SpawnService
	if fake == nil or fake.registerSpawnOverride ~= nil then
		return
	end
	local factions = world.load("Shared/Data/Factions")
	local known = {}
	for _, name in factions.List do
		known[name] = true
	end
	fake.spawnOverrides = {} -- 진영 → { { Fn } ... }(등록 순서)

	-- 실제 SpawnService.registerSpawnOverride 와 같은 규칙: 진영당 여러 개·등록 순서·알 수 없는 진영·함수 아님은 error·해제는 자기 항목만
	function fake.registerSpawnOverride(faction, fn)
		if not known[faction] then
			error(
				string.format(
					"SpawnService: 알 수 없는 진영 '%s' (스폰 위치 오버라이드 등록)",
					tostring(faction)
				),
				2
			)
		end
		if type(fn) ~= "function" then
			error(
				string.format("SpawnService: 스폰 위치 오버라이드는 함수여야 한다(진영 %s)", faction),
				2
			)
		end
		local list = fake.spawnOverrides[faction]
		if list == nil then
			list = {}
			fake.spawnOverrides[faction] = list
		end
		local entry = { Fn = fn }
		table.insert(list, entry)
		return function()
			local index = table.find(list, entry)
			if index ~= nil then
				table.remove(list, index)
			end
		end
	end
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.carrier 일 때 7a 함선 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다)
----------------------------------------------------------------------
function CarrierWorld.installServer(world, carrierOpts)
	world.carrierOpts = carrierOpts
	if world.addShip == nil or world.addAirPilot == nil then
		error("opts.carrier: 7a 함선 부품(opts.ship)과 6c 항공 부품(opts.aircraft)이 필요하다", 3)
	end

	-- 모듈은 여기서 미리 읽어 둔다(처음 읽는 require 는 yield 하는데 서버 콜백 안에서 불리는 훅이 있다)
	local namesModule = world.load("Shared/Names")
	world.load("Shared/Config/Carrier")
	local vehiclesData = world.load("Shared/Data/Vehicles")
	world.load("Shared/Data/Factions")

	world.spawnChoiceCalls = {}

	----- 항모 모델·자세 -----
	local function modelOf(carrier, level)
		if type(carrier) == "table" and not isInstance(carrier) then
			local model = carrier.CarrierModel or carrier.Vehicle or carrier.Model
			if model ~= nil then
				return model
			end
		elseif isInstance(carrier) then
			return carrier
		end
		error(
			"항모 핸들(addCarrier 의 반환값) 또는 차량 Model 이어야 한다: " .. tostring(carrier),
			level or 3
		)
	end

	local function poseOf(model)
		local root = model.PrimaryPart
		if root == nil then
			error("항모 Model 에 PrimaryPart 가 없다", 3)
		end
		local cframe = root.CFrame
		return cframe.Position, CarrierWorld.yawOf(cframe)
	end

	local function deckOf(model)
		local id = model:GetAttribute(namesModule.Attr.VehicleId) or CARRIER_ID
		local info = vehiclesData.Info[id]
		if info == nil or info.Deck == nil then
			error("갑판(Data/Vehicles.Info[ID].Deck)이 없는 차량이다: " .. tostring(id), 3)
		end
		return info.Deck
	end

	function world.carrierId(carrier)
		local model = modelOf(carrier, 2)
		local service = world.Services ~= nil and world.Services.VehicleService or nil
		if service == nil or type(service.getCarriers) ~= "function" then
			return nil
		end
		for _, info in service.getCarriers() do
			if info.Model == model then
				return info.Id
			end
		end
		return nil
	end

	function world.deckPadWorld(carrier, index)
		local model = modelOf(carrier, 2)
		local position, yaw = poseOf(model)
		return CarrierWorld.padWorld(world.Config.Carrier, deckOf(model), position, yaw, index or 1)
	end

	function world.deckSpawnWorld(carrier, index)
		local model = modelOf(carrier, 2)
		local position, yaw = poseOf(model)
		return CarrierWorld.spawnWorld(world.Config.Carrier, deckOf(model), position, yaw, index or 1)
	end

	function world.setCarrierSpeed(carrier, speed)
		if not isFiniteNumber(speed) or speed < 0 then
			error("world.setCarrierSpeed: 속력은 0 이상의 유한한 숫자여야 한다", 2)
		end
		local model = modelOf(carrier, 2)
		local look = model.PrimaryPart.CFrame.LookVector
		local horizontal = Vector3.new(look.X, 0, look.Z)
		local velocity = Vector3.zero
		if speed > 0 then
			if horizontal.Magnitude < 1e-9 then
				error("world.setCarrierSpeed: 항모가 수평 방향을 향하지 않는다", 2)
			end
			velocity = horizontal.Unit * speed
		end
		world.setVelocity(model, velocity)
		return velocity
	end

	function world.addCarrier(o)
		local given = o or {}
		local options = table.clone(given)
		options.VehicleId = CARRIER_ID
		local owner = options.Owner
		options.Speed = nil
		if options.Driver == true then
			if owner == nil then
				error("world.addCarrier: Driver = true 는 Owner(운전자)가 필요하다", 2)
			end
			options.Driver = nil
			options.Player = owner
			options.VehicleHealth, options.Health = options.VehicleHealth or options.Health, nil
		else
			options.Driver = false
		end
		local handle = world.addShip(options)
		handle.CarrierModel = handle.Vehicle or handle.Model
		if given.Speed ~= nil then
			world.setCarrierSpeed(handle, given.Speed)
		end
		handle.CarrierId = world.carrierId(handle.CarrierModel)
		return handle
	end

	function world.standOnDeck(player, carrier, padIndex)
		local model = modelOf(carrier, 2)
		local position, yaw = poseOf(model)
		local deck = deckOf(model)
		local x, z = position.X, position.Z
		if padIndex ~= nil then
			local pad = CarrierWorld.padWorld(world.Config.Carrier, deck, position, yaw, padIndex)
			x, z = pad.x, pad.z
		end
		local target = Vector3.new(x, position.Y + deck.TopY + STAND_RISE, z)
		if player.Character == nil then
			world.addHuman(player, { faction = "Military", position = target })
		else
			world.moveVehicle(player.Character, target)
		end
		return target
	end

	function world.stepRepair(seconds)
		local interval = world.Config.Carrier.Repair.Interval
		if seconds == nil then
			seconds = interval
		end
		if not isFiniteNumber(seconds) or seconds < 0 then
			error("world.stepRepair: 시간은 0 이상의 유한한 숫자여야 한다", 2)
		end
		world.step(seconds, interval)
	end

	function world.oversizedAircraft(vehicleId)
		local info = vehiclesData.Info[vehicleId]
		if info == nil then
			error("world.oversizedAircraft: Data/Vehicles 에 없는 ID: " .. tostring(vehicleId), 2)
		end
		local before = info.Size
		info.Size = "Oversized"
		return function()
			info.Size = before
		end
	end

	----- 스폰 흐름 -----
	-- 진짜 SpawnService 가 올라와 있으면 그 서비스, 아니면(가짜·없음) nil
	local function realSpawn()
		local service = world.Services ~= nil and world.Services.SpawnService or nil
		if service == nil or (world.fakes ~= nil and world.fakes.SpawnService == service) then
			return nil
		end
		return service
	end

	local function requireReal(label)
		local service = realSpawn()
		if service == nil then
			error(
				label
					.. ": 진짜 SpawnService 가 필요하다(opts.services 에 SpawnService 를 넣고 가짜 목록에서는 뺀다)",
				3
			)
		end
		if not world.scheduler then
			error(label .. ": scheduler 모드가 필요하다(차량 부품이 켠다)", 3)
		end
		return service
	end

	local function factionOf(player)
		local factionService = world.Services.FactionService
		if factionService ~= nil then
			return factionService.getFaction(player)
		end
		return player:GetAttribute(namesModule.Attr.Faction)
	end

	-- 가짜 SpawnService 의 등록된 오버라이드를 등록 순서대로 부른다
	function world.spawnOverride(player)
		local fake = world.fakes ~= nil and world.fakes.SpawnService or nil
		if fake == nil or realSpawn() ~= nil then
			error("world.spawnOverride: 가짜 SpawnService 가 필요하다(진짜는 world.respawn 을 쓴다)", 2)
		end
		if fake.spawnOverrides == nil then
			error(
				"world.spawnOverride: 가짜 SpawnService 에 이 모듈이 더한 오버라이드 목록이 없다",
				2
			)
		end
		local list = fake.spawnOverrides[factionOf(player)]
		if list == nil then
			return nil
		end
		for _, entry in table.clone(list) do
			local ok, result = pcall(entry.Fn, player)
			if ok and MapWorld.typeof(result) == "CFrame" then
				local position = result.Position
				if isFiniteNumber(position.X) and isFiniteNumber(position.Y) and isFiniteNumber(position.Z) then
					return result
				end
			end
		end
		return nil
	end

	-- 진짜 SpawnService 세계의 플레이어(LoadCharacterAsync·RequestStreamAroundAsync·CharacterAdded). PlayerAdded 를 쏘기 전에 붙여야 한다(서비스가 CharacterAdded 를 구독한다)
	local function installSpawnPlayer(player)
		player.CharacterAdded = world.newSignal()
		player.loadCalls = 0
		player.RequestStreamAroundAsync = function()
			world.task.wait(STREAM_DELAY)
		end
		player.LoadCharacterAsync = function(self)
			self.loadCalls += 1
			world.task.wait(LOAD_DELAY)
			local previous = self.Character
			local model = world.addCharacter(self, { position = Vector3.new(0, LOAD_HEIGHT, 0) }) -- self.Character = model
			model.AncestryChanged = world.newSignal() -- 서비스의 사망 감지가 구독한다
			if previous ~= nil and previous ~= model then
				previous:Destroy()
			end
			self.CharacterAdded:Fire(model)
		end
	end
	world.installSpawnPlayer = installSpawnPlayer

	local function phaseOf(player)
		return player:GetAttribute(namesModule.Attr.SpawnPhase)
	end

	-- 새 캐릭터(old 와 다른)가 Alive 가 될 때까지 시계를 흘린다. 돌려주는 값: 스폰 CFrame(캐릭터 피벗), 캐릭터
	local function awaitAlive(player, old, timeout, label)
		local limit = timeout or SPAWN_TIMEOUT
		local waited = 0
		while waited < limit do
			local character = player.Character
			if phaseOf(player) == PHASE_ALIVE and character ~= nil and character ~= old then
				return character:GetPivot(), character
			end
			world.advance(world.stepSize)
			waited += world.stepSize
		end
		error(
			string.format(
				"%s: %s 초 안에 Alive 가 되지 않았다(단계 %s)",
				label,
				tostring(limit),
				tostring(phaseOf(player))
			),
			3
		)
	end

	function world.spawnPlayer(player, faction, o)
		requireReal("world.spawnPlayer")
		o = o or {}
		local wanted = faction or DEFAULT_SPAWN_FACTION
		if factionOf(player) ~= wanted then
			local ok, code = world.select(player, wanted)
			if not ok then
				error("world.spawnPlayer: 진영 선택 실패: " .. tostring(code), 2)
			end
		end
		return awaitAlive(player, player.Character, o.timeout, "world.spawnPlayer")
	end

	function world.respawn(player, o)
		requireReal("world.respawn")
		o = o or {}
		local old = player.Character
		if old ~= nil and phaseOf(player) == PHASE_ALIVE then
			local humanoid = old:FindFirstChildOfClass("Humanoid")
			if humanoid == nil then
				error("world.respawn: 캐릭터에 Humanoid 가 없다", 2)
			end
			humanoid.Health = 0
			world.flush()
			if humanoid.state ~= nil and not humanoid.state.signaled then
				humanoid.fireDiedNow() -- diedMode = "manual"
				world.flush()
			end
		end
		return awaitAlive(player, old, o.timeout, "world.respawn")
	end
end

----------------------------------------------------------------------
-- 서버: 서비스를 올린 뒤(world.Services 가 채워진 뒤, ctx 를 만들기 전) 부른다. SpawnService(진짜·가짜)의 registerSpawnOverride 를 감싸 호출 기록을 남긴다.
----------------------------------------------------------------------
function CarrierWorld.attachServices(world, _carrierOpts)
	local service = world.Services.SpawnService
	if service == nil or type(service.registerSpawnOverride) ~= "function" then
		return
	end
	local register = service.registerSpawnOverride
	service.registerSpawnOverride = function(faction, fn)
		local wrapped = fn
		if type(fn) == "function" then
			wrapped = function(player)
				local entry = { Player = player, Faction = faction, Time = world.serverTime }
				table.insert(world.spawnChoiceCalls, entry)
				local ok, result = pcall(fn, player)
				entry.Ok = ok
				if ok then
					entry.Result = result
					return result
				end
				entry.Error = result
				error(result, 0)
			end
		end
		return register(faction, wrapped)
	end
end

----------------------------------------------------------------------
-- 서버: world 가 다 만들어진 뒤(addPlayer 가 정의된 뒤) 부른다. 진짜 SpawnService 가 있으면 addPlayer 가 스폰용 플레이어를 만든다.
----------------------------------------------------------------------
function CarrierWorld.finish(world, _carrierOpts)
	local baseAddPlayer = world.addPlayer
	function world.addPlayer(name, userId)
		local service = world.Services.SpawnService
		if service == nil or (world.fakes ~= nil and world.fakes.SpawnService == service) then
			return baseAddPlayer(name, userId)
		end
		local player = world.newInstance("Player", name)
		if userId == nil then
			world.nextUserId += 1
			userId = world.nextUserId
		end
		player.UserId = userId
		world.installSpawnPlayer(player)
		player.Parent = world.Players
		world.Players.PlayerAdded:Fire(player)
		return player
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.carrier 일 때 7a 함선 부품 설치 직후 한 번 부른다).
-- hooks = { newInstance, flush, workspace, services, Enum, isDestroyed(instance), loadShared(name) }
----------------------------------------------------------------------
function CarrierWorld.installClient(world, carrierOpts, hooks)
	world.carrierOpts = carrierOpts
	local state = { seq = 0, getResponse = nil, getCalls = 0, setResponse = nil, setCalls = {} }

	-- 응답 표(선택 가능한 항목)
	function world.choiceEntry(o)
		return CarrierWorld.choiceEntry(o)
	end

	-- ChoicesSnapshot 표. o = { Seq(생략하면 지금까지 보낸 번호 + 1), Current, Carriers }
	function world.choicesSnapshot(o)
		o = o or {}
		local seq = o.Seq
		if seq == nil then
			seq = state.seq + 1
		end
		if isFiniteNumber(seq) then
			state.seq = math.max(state.seq, seq)
		end
		return { Seq = seq, Current = o.Current, Carriers = table.clone(o.Carriers or {}) }
	end

	function world.setChoicesResponse(value)
		state.getResponse = value
	end

	function world.setSetChoiceResponse(value)
		state.setResponse = value
	end

	function world.getChoicesCalls()
		return state.getCalls
	end

	function world.setChoiceCalls()
		return table.clone(state.setCalls)
	end

	function world.clearChoiceCalls()
		state.getCalls = 0
		table.clear(state.setCalls)
	end

	function world.fireChoiceChanged(payload)
		world.fire("Spawn.ChoiceChanged", payload)
	end

	local function respondGet()
		state.getCalls += 1
		local value = state.getResponse
		if value == nil then
			return world.choicesSnapshot()
		elseif value == false then
			return nil
		elseif value == CarrierWorld.RAISE then
			error("가짜 Spawn.GetChoices: 서버 호출 오류")
		elseif type(value) == "function" then
			return value()
		end
		return value
	end

	local function respondSet(...)
		local args = table.pack(...)
		table.insert(state.setCalls, { Index = #state.setCalls + 1, Args = args, Choice = args[1], Time = world.now })
		local value = state.setResponse
		if value == nil then
			return true, "Ok", args[1]
		elseif value == false then
			return nil
		elseif value == CarrierWorld.RAISE then
			error("가짜 Spawn.SetChoice: 서버 호출 오류")
		elseif type(value) == "function" then
			return value(...)
		end
		return table.unpack(value, 1, value.n or 3)
	end

	-- world.server 에 직접 넣은 함수가 우선하고(기존 규약), 없는 이름만 이 기본 응답이 채운다(앞 단계의 __index 위에 얹는다)
	local priorMeta = getmetatable(world.server)
	local priorIndex = priorMeta ~= nil and priorMeta.__index or nil
	setmetatable(world.server, {
		__index = function(self, name)
			if name == REMOTE_GET_CHOICES then
				return respondGet
			elseif name == REMOTE_SET_CHOICE then
				return respondSet
			end
			if type(priorIndex) == "function" then
				return priorIndex(self, name)
			elseif type(priorIndex) == "table" then
				return priorIndex[name]
			end
			return nil
		end,
	})

	-- Vehicle.GetState 스냅샷에 BasePads·Deck 을 실을 수 있게(안 주면 7a 와 같은 표)
	local baseSnapshot = world.vehicleSnapshot
	function world.vehicleSnapshot(o)
		local snapshot = baseSnapshot(o)
		if o == nil then
			return snapshot
		end
		if o.BasePads ~= nil then
			if o.BasePads == true then
				snapshot.BasePads = table.clone(snapshot.Pads)
			else
				local pads = {}
				for _, kind in hooks.loadShared("Data/Vehicles").PadKinds do
					pads[kind] = o.BasePads[kind] or ((kind == "Ground" or kind == "Air") and "Ready" or "NoPad")
				end
				snapshot.BasePads = pads
			end
		end
		if o.Deck ~= nil then
			snapshot.Deck = o.Deck
		end
		return snapshot
	end
end

return CarrierWorld
