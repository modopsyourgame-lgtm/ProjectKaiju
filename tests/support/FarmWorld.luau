--!nonstrict
-- 10a단계 민간인 파밍·민간 차량 소환 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다.
-- 계약: docs/stages/stage-10a.md §3.6·§3.7·§3.8·§9·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.farm 을 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 서버: 9a 건물 파괴 부품(opts.destruction → 8단계 기지 → 6b 투사체 → 6a 차량 → 5b 감지 → 5a 괴수 → 4단계 전투) 위에 얹는다. opts.destruction 을 안 주면 farm 이 같이 켠다
--       (opts.destruction = false 와는 함께 못 쓴다). 소환 차량·민간 진영·상점 해금은 6a 부품(world.unlock 등)이 그대로 있다.
-- 클라이언트: 6a 차량 부품(opts.vehicle → 5b → 괴수)을 같이 켠다(opts.vehicle = false 와는 함께 못 쓴다). Vehicle.Summon 기본 응답이 거기서 온다.
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" },
--         farm = true,   -- 또는 { buildings = { 건물 레코드... }, fakeDestruction = false, ground = false | 윗면 y | 표 | 함수 }
--     })
--     world.init(); world.start()
--     local player = world.addCivilianAt("A", world.farmHouseId("A"))   -- 민간인 + 그 집 곁(수평 FarmWorld.NEAR_OFFSET) 지면 위에 선다
--     world.setFarmRandom({ world.farmRandomFor("Wpn_Pistol_T1") })      -- FarmService.setRandom 주입(난수 열). 굴림은 한 번에 난수 하나를 쓴다
--     world.triggerFarm(player, world.farmHouseId("A"))                  -- 집 프록시의 FarmPrompt.Triggered(player) (+ 지연 큐 처리)
--     world.farmResultsTo(player)                                        -- 본인에게 간 Farm.Result 페이로드 목록(보낸 순서)
-- 더해지는 것(전부 opts.farm 일 때만):
--   · 가짜 plan.Buildings: FarmWorld.defaultBuildings(Config) = House 셋("FarmHouseA"·"FarmHouseB"·"FarmHouseC", 서로 60 떨어진 한 줄)와 CityMid 하나("FarmMid" — 지점이 아닌 건물).
--       opts.farm.buildings 가 opts.destruction.buildings 보다, 그것이 기본보다 앞선다. 프록시 파트(Tag.MapBuilding + Attr.BuildingId)는 9a 부품이 만든다(world.proxy(id)·regenerateBuildings(목록?)).
--       world.farmHouseId("A"|"B"|"C"|"Mid") = 기본 건물 Id.
--   · 가짜 DestructionService(opts.services 에 진짜가 없고 opts.farm.fakeDestruction ~= false 일 때만. 진짜가 있으면 world.explode 로 부순다): getSite(id)(계획에 있는 건물이면
--       { Id, Kind, IsBase = false, State("Intact" 기본), PieceCount, AliveCount, StandingRatio, RestoreAt }, 없거나 world.farmForgetSite(id) 한 건물은 nil)·PiecesRemoved·SiteRestored(9a 부품이 기록).
--       world.farmBreak(id, state?) = 상태를 state(기본 "Fractured")로 바꾸고 PiecesRemoved(id, 1, 0, "Blast") 발화 · world.farmRestore(id) = "Intact" 로 되돌리고 SiteRestored(id) 발화 ·
--       world.farmForgetSite(id) = getSite 가 nil 을 돌려주게 한다(모르는 건물 → 규칙은 Intact 로 본다).
--   · 지면 Raycast 주입: 아래로 향한 workspace:Raycast 만 본다(다른 방향은 기존 박스 표적으로 계속). 기본 = 가짜 계획의 GroundY 인 무한 평면(법선 위, 재질 Plastic), 시작점이 그 위에 있고 선분 안이어야 맞는다.
--       world.setFarmGround(nil | false | 윗면 y | { Y, Normal?(Vector3), Material?(Enum 항목 또는 이름, 예 "Water") } | function(x, z) → nil(기존 박스 표적으로 계속) | false(맞는 것 없음) | y | 표)
--       nil = 기본 평면으로 되돌림, false = 지면 주입 끄기. 결과 = { Instance(Part "FarmGround", CanQuery·CanCollide 꺼짐), Position, Normal, Distance, Material }.
--       FarmWorld.slopeNormal(도) = x 방향으로 기운 단위 법선(0 도 = 위). world.setRaycastHandler 로 정한 핸들러가 먼저다(4단계 규약).
--   · 난수: world.setFarmRandom(nil | 숫자 | 숫자 목록 | 함수) = FarmService.setRandom 주입(nil = 기본으로 되돌림). 목록은 한 번에 하나씩 쓰고 다 쓴 뒤에 부르면 시험 오류, 숫자·함수 반환은 [0, 1) 이어야 한다.
--       world.farmRandomCalls() = 지금까지 불린 횟수 · world.farmRandomFor(상품 ID, 제외 표?) = 그 상품이 뽑히는 난수(FarmLoot.entries 순서·누적 규칙, 칸의 한가운데. 제외 표 = { [ID] = true }).
--   · 파밍 도우미: world.farmPrompt(siteId)(프롬프트 FarmPrompt, 없으면 오류) · world.triggerFarm(player, siteId, { strict }?)(= world.trigger) · world.nearHouse(id, offset?)(그 집 곁의 서 있는 위치 Vector3) ·
--       (nearHouse 의 높이 = 서 있는 자리의 지면 높이(가짜 MapService.getGroundYAt: 높이 지형 D-377, 기본 평지) + RootToFoot) ·
--       world.addCivilian(이름, 위치?) · world.addCivilianAt(이름, 집 Id, 오프셋?)(플레이어, 캐릭터) · world.stepFarm(초, 걸음?)(서버 시계, 걸음 기본 = Config.Farm.Refill.CheckInterval) ·
--       world.farmService() · world.farmSites() · world.farmCounters() · world.farmInventory(player) · world.grantFarm(player, kind, itemId)(FarmService.grantForTest) ·
--       world.farmGetState(player) · world.farmResultsTo(player)·world.farmStatesTo(player)(본인에게 간 페이로드 목록) · world.clearFarmSends() · world.farmGroundY() · world.farmOpts.
-- 흉내 내지 않는 것: 진짜 ProximityPrompt 의 거리·누르는 시간·시선 판정(world.trigger 가 곧바로 쏜다), 지형 모양(지면은 평면 하나와 주입 함수), 점검 상자의 회전·CanCollide 판정(9a 가짜 상자 질의 그대로 — 축 정렬·CanQuery).
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "FarmController" }, farm = true })   -- 모바일: touchOnly = true
--     world.boot()
--     world.addLocalHuman({ faction = "Civilian" })
--     world.fireFarmResult(world.farmResultPayload({ Kind = "Vehicle", ItemId = "Civ_Vehicle_1" }))    -- Farm.Result 수신
--     world.fireFarmState(world.farmSnapshot({ Vehicles = { Civ_Vehicle_1 = 1 } }))                   -- Farm.State 수신
--     world.stepClient(1)
-- 더해지는 것(전부 opts.farm 일 때만):
--   · world.farmSnapshot({ Seq?(생략하면 지금까지 보낸 번호 + 1), Vehicles?, Mods?, CooldownEndsAt?, CurrentVehicleId? }) = Farm.GetState·Farm.State 스냅샷 표.
--   · Net.invokeServer 가짜 응답 Farm.GetState: world.setFarmSnapshot(표 | 함수 | false(= nil 응답) | nil(= 호출마다 새 자동 스냅샷)). world.server["Farm.GetState"] 에 직접 넣은 함수가 우선(기존 규약).
--     Vehicle.Summon 의 기본 응답 (true, "Ok")·world.setSummonResult(ok, code) 는 6a 부품 것 그대로. 호출 기록 = world.requestsTo("Farm.GetState") 등(기존).
--   · world.farmResultPayload({ Kind?("Weapon"), ItemId?, Code?("Ok") }) · world.fireFarmResult(payload) · world.fireFarmState(snapshot)(컨트롤러가 아직 구독하지 않았으면 시험 오류) · world.stepClient(초, 걸음?)(없을 때만).
--   · 가짜 DataController(world.controllers.DataController 가 비어 있고 진짜 DataController 를 컨트롤러 목록에 두지 않았을 때만. opts.farm.dataController = false 로 끈다): getProfile() = { Unlocked } (opts.farm.noProfile = true 면 nil)·ProfileChanged 시그널.
--     world.setFarmUnlocked(표) = 해금 표를 바꾸고 ProfileChanged 를 쏜다(world.farmProfile = 프로필 표).
--   · world.farmOpts.

local MapWorld = require("./MapWorld")
local DestructionWorld = require("./DestructionWorld")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local FarmWorld = {}

-- 기본 건물 Id(시험 편의 값. 지점 Id 는 계획이 정한다)
FarmWorld.IDS = table.freeze({ A = "FarmHouseA", B = "FarmHouseB", C = "FarmHouseC", Mid = "FarmMid" })
FarmWorld.PROMPT_NAME = "FarmPrompt" -- 집 프록시에 붙는 프롬프트 이름(계약 §3.6)
FarmWorld.NEAR_OFFSET = table.freeze({ 10, 0 }) -- nearHouse 기본 오프셋(수평 x, z). 집 한 변 15 의 절반 + 여유라 벽 바로 바깥이다(시험 편의 값)

local REMOTE_GET_STATE = "Farm.GetState" -- Names.Remote.FarmGetState (일치는 farmworld.spec 이 본다)
local REMOTE_STATE = "Farm.State" -- Names.Remote.FarmState
local REMOTE_RESULT = "Farm.Result" -- Names.Remote.FarmResult
local GROUND_PART_NAME = "FarmGround" -- 지면 Raycast 결과 Instance 이름(시험 편의 값)
local GROUND_PART_SIZE = 4096 -- 지면 파트 가로·세로(시험 편의 값)
local GROUND_PART_THICKNESS = 1 -- 지면 파트 두께(시험 편의 값)
local DEFAULT_RESULT_KIND = "Weapon" -- farmResultPayload 기본 종류(Names.FarmResult.Weapon)
local DEFAULT_RESULT_CODE = "Ok" -- farmResultPayload 기본 코드
local BROKEN_STATE = "Fractured" -- farmBreak 기본 상태(DestructionService 의 STATE_FRACTURED 와 같은 문자열)
local INTACT_STATE = "Intact"
local HOUSE_SPACING = 60 -- 기본 집 사이 거리(시험 편의 값. 집 곁에 선 사람에게 다른 집이 MaxDistance 밖이 되도록 크게)
local HOUSE_Z = 300 -- 기본 집 줄의 z(시험 편의 값. 기지 좌표와 멀다)
local HOUSE_X0 = 300 -- 기본 첫 집의 x(시험 편의 값)
local MID_X, MID_Z = -300, 300 -- CityMid 위치(시험 편의 값)

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isInstance(value)
	return MapWorld.typeof(value) == "Instance"
end

----------------------------------------------------------------------
-- 순수 도우미
----------------------------------------------------------------------

-- 기본 건물: House 셋(한 줄, 60 간격)과 CityMid 하나. Config 의 층 높이·파트 폭을 쓴다.
function FarmWorld.defaultBuildings(config)
	local pieceWidth = config.Map.Budget.PieceWidth
	local houseFloor = config.Map.Towns.HouseFloorHeight
	local out = {}
	for index, key in { "A", "B", "C" } do
		table.insert(
			out,
			DestructionWorld.building({
				Id = FarmWorld.IDS[key],
				Kind = "House",
				X = HOUSE_X0 + (index - 1) * HOUSE_SPACING,
				Z = HOUSE_Z,
				Yaw = 0,
				W = 13,
				D = 15,
				Floors = 2,
				FloorHeight = houseFloor,
			}, pieceWidth)
		)
	end
	table.insert(
		out,
		DestructionWorld.building({
			Id = FarmWorld.IDS.Mid,
			Kind = "CityMid",
			X = MID_X,
			Z = MID_Z,
			Yaw = 90,
			W = 40,
			D = 40,
			Floors = 6,
			FloorHeight = config.Map.Cities.FloorHeight,
		}, pieceWidth)
	)
	return out
end

-- x 방향으로 degrees 도 기운 지면의 단위 법선(0 도 = (0, 1, 0)). 음수·90 이상도 그대로 계산한다(급경사 시험용)
function FarmWorld.slopeNormal(degrees)
	if not isFinite(degrees) then
		error("FarmWorld.slopeNormal: 각도는 유한한 숫자여야 한다", 2)
	end
	local radians = math.rad(degrees)
	return Vector3.new(math.sin(radians), math.cos(radians), 0)
end

-- 난수 열 함수: 부를 때마다 다음 값. 값은 [0, 1) 이어야 하고 다 쓴 뒤에 부르면 시험 오류. 돌려주는 값: 함수, 불린 횟수를 읽는 함수
function FarmWorld.sequence(values)
	if type(values) ~= "table" then
		error("FarmWorld.sequence: 숫자 목록이어야 한다", 2)
	end
	for index, value in values do
		if not isFinite(value) or value < 0 or value >= 1 then
			error(
				string.format(
					"FarmWorld.sequence: %d 번째 값이 [0, 1) 의 숫자가 아니다: %s",
					index,
					tostring(value)
				),
				2
			)
		end
	end
	local copy = table.clone(values)
	local calls = 0
	local function rand()
		calls += 1
		local value = copy[calls]
		if value == nil then
			error(string.format("가짜 난수 열을 다 썼다(%d 번째 호출, 값 %d 개)", calls, #copy), 2)
		end
		return value
	end
	return rand, function()
		return calls
	end
end

-- 가중 추첨(앞에서부터 누적, 값이 누적합과 정확히 같으면 다음 칸 — FarmLoot.roll 규칙)에서 itemId 가 뽑히는 난수(그 칸의 한가운데).
-- entries = { { Id, Weight }... } 롤 순서대로, excluded = { [Id] = true }? 제외 항목은 칸이 없다. 항목이 없거나 제외됐으면 오류.
function FarmWorld.randomFor(entries, itemId, excluded)
	local total = 0
	for _, entry in entries do
		if not (excluded ~= nil and excluded[entry.Id] == true) then
			total += entry.Weight
		end
	end
	local before = 0
	for _, entry in entries do
		if not (excluded ~= nil and excluded[entry.Id] == true) then
			if entry.Id == itemId then
				return (before + entry.Weight / 2) / total
			end
			before += entry.Weight
		end
	end
	error("FarmWorld.randomFor: 굴림에 없거나 제외된 상품: " .. tostring(itemId), 2)
end

-- Farm.GetState·Farm.State 스냅샷 표(클라이언트가 받는 모양). o = { Seq, Vehicles, Mods, CooldownEndsAt, CurrentVehicleId }. Seq 는 호출자가 정한다(생략 시 1).
function FarmWorld.snapshot(o)
	o = o or {}
	return {
		Seq = o.Seq or 1,
		Vehicles = o.Vehicles ~= nil and table.clone(o.Vehicles) or {},
		Mods = o.Mods ~= nil and table.clone(o.Mods) or {},
		CooldownEndsAt = o.CooldownEndsAt or 0,
		CurrentVehicleId = o.CurrentVehicleId,
	}
end

-- Farm.Result 페이로드 { Kind, ItemId?, Code }
function FarmWorld.resultPayload(o)
	o = o or {}
	return {
		Kind = o.Kind or DEFAULT_RESULT_KIND,
		ItemId = o.ItemId,
		Code = o.Code or DEFAULT_RESULT_CODE,
	}
end

----------------------------------------------------------------------
-- 서버 가짜 서비스 확장(ServiceWorld 가 9a 확장을 마친 직후, 서비스를 읽기 전에 부른다)
-- listed = opts.services 에 이름이 올라 있는 서비스 집합({ [이름] = true })
----------------------------------------------------------------------
function FarmWorld.extendFakes(world, fakes, farmOpts, listed)
	local mapFake = fakes.MapService
	if mapFake == nil or mapFake.plan == nil or world.setBuildings == nil then
		error("opts.farm: 계획이 있는 가짜 MapService 와 9a 건물 부품(opts.destruction)이 필요하다", 3)
	end

	-- 건물 목록: farm.buildings > destruction.buildings > 기본 집 셋 + CityMid
	if farmOpts.buildings ~= nil then
		world.setBuildings(farmOpts.buildings)
	elseif world.destructionOpts == nil or world.destructionOpts.buildings == nil then
		world.setBuildings(FarmWorld.defaultBuildings(world.Config))
	end

	local state = world.farmState

	-- 가짜 DestructionService(진짜가 목록에 있거나 fakeDestruction = false 면 두지 않는다)
	if not listed.DestructionService and fakes.DestructionService == nil and farmOpts.fakeDestruction ~= false then
		local fake = {
			Name = "DestructionService",
			Priority = 85,
			PiecesRemoved = world.newSignal(),
			SiteRestored = world.newSignal(),
		}
		function fake.getSite(siteId)
			if state.forgotten[siteId] then
				return nil
			end
			local record = nil
			for _, building in mapFake.plan.Buildings or {} do
				if building.Id == siteId then
					record = building
					break
				end
			end
			if record == nil then
				return nil
			end
			return {
				Id = siteId,
				Kind = record.Kind,
				IsBase = false,
				BaseId = nil,
				State = state.states[siteId] or INTACT_STATE,
				PieceCount = record.EstParts,
				AliveCount = record.EstParts,
				StandingRatio = 1,
				RestoreAt = nil,
			}
		end
		fakes.DestructionService = fake
		state.fakeDestruction = fake
	end
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.farm 일 때 9a 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다)
----------------------------------------------------------------------
function FarmWorld.installServer(world, farmOpts)
	world.farmOpts = farmOpts
	local Enum = world.Enum
	if world.installBuildings == nil or world.setRaycastHandler == nil or world.trigger == nil then
		error(
			"opts.farm: 9a 건물 부품(→ 6a 차량 부품)이 필요하다(opts.destruction = false 와는 함께 못 쓴다)",
			3
		)
	end
	local state = { states = {}, forgotten = {}, fakeDestruction = nil, ground = nil, groundPart = nil, random = nil }
	world.farmState = state

	-- 모듈은 여기서 미리 읽어 둔다(처음 읽는 require 는 yield 하는데 서버 콜백 안에서 불리는 훅이 있다)
	local Names = world.load("Shared/Names")
	world.load("Shared/UnlockCatalog")

	----- 지면 Raycast 주입 -----
	if farmOpts.ground ~= nil then
		state.ground = farmOpts.ground
	end
	local userHandler = nil
	local baseSetHandler = world.setRaycastHandler

	function world.setRaycastHandler(fn)
		userHandler = fn
	end

	function world.farmGroundY()
		local map = world.fakes ~= nil and world.fakes.MapService or nil
		if map == nil then
			error("world.farmGroundY: 가짜 MapService 가 없다", 2)
		end
		return map.getGroundY()
	end

	function world.setFarmGround(value)
		if
			value ~= nil
			and value ~= false
			and type(value) ~= "number"
			and type(value) ~= "table"
			and type(value) ~= "function"
		then
			error("world.setFarmGround: nil | false | 숫자 | 표 | 함수 여야 한다", 2)
		end
		if type(value) == "number" and not isFinite(value) then
			error("world.setFarmGround: 높이는 유한한 숫자여야 한다", 2)
		end
		state.ground = value
	end

	-- 현재 지면 설정을 (x, z) 에서 푼다: false = 맞는 것 없음 · nil = 주입 안 함 · 표 { Y, Normal, Material }
	local function resolveGround(x, z)
		local setting = state.ground
		if setting == false then
			return nil
		end
		if setting == nil then
			return { Y = world.farmGroundY() }
		end
		if type(setting) == "function" then
			setting = setting(x, z)
			if setting == false then
				return false
			end
			if setting == nil then
				return nil
			end
		end
		if type(setting) == "number" then
			return { Y = setting }
		end
		return setting
	end

	local function groundPart(top)
		if state.groundPart == nil then
			local part = world.newInstance("Part", GROUND_PART_NAME)
			part.Size = Vector3.new(GROUND_PART_SIZE, GROUND_PART_THICKNESS, GROUND_PART_SIZE)
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.Parent = world.workspace
			state.groundPart = part
		end
		state.groundPart.CFrame = CFrame.new(0, top - GROUND_PART_THICKNESS / 2, 0)
		return state.groundPart
	end

	local function materialOf(value)
		if value == nil then
			return Enum.Material.Plastic
		end
		if type(value) == "string" then
			return Enum.Material[value]
		end
		return value
	end

	baseSetHandler(function(origin, direction, params, index)
		if userHandler ~= nil then
			local answer = userHandler(origin, direction, params, index)
			if answer ~= nil then
				return answer
			end
		end
		if direction.Y >= 0 then
			return nil -- 아래로 향한 선분만 지면 판정
		end
		local ground = resolveGround(origin.X, origin.Z)
		if ground == nil then
			return nil
		end
		if ground == false then
			return false
		end
		local top = ground.Y
		local t = (top - origin.Y) / direction.Y
		if t < 0 or t > 1 then
			return nil -- 시작점이 지면 아래이거나 선분이 닿지 않는다
		end
		return {
			Instance = groundPart(top),
			Position = origin + direction * t,
			Normal = ground.Normal or Vector3.new(0, 1, 0),
			Distance = t * direction.Magnitude,
			Material = materialOf(ground.Material),
		}
	end)

	----- 서비스·플레이어 도우미 -----
	function world.farmService()
		local service = world.Services ~= nil and world.Services.FarmService or nil
		if service == nil then
			error("FarmService 가 없다(opts.services 에 FarmService 를 넣는다)", 3)
		end
		return service
	end

	function world.farmSites()
		return world.farmService().getSites()
	end

	function world.farmCounters()
		return world.farmService().getCounters()
	end

	function world.farmInventory(player)
		return world.farmService().getInventory(player)
	end

	function world.grantFarm(player, kind, itemId)
		return world.farmService().grantForTest(player, kind, itemId)
	end

	function world.farmHouseId(key)
		local id = FarmWorld.IDS[key]
		if id == nil then
			error("world.farmHouseId: 기본 건물 키는 A·B·C·Mid 중 하나여야 한다: " .. tostring(key), 2)
		end
		return id
	end

	function world.farmPrompt(siteId)
		local prompt = world.proxy(siteId):FindFirstChild(FarmWorld.PROMPT_NAME)
		if prompt == nil then
			error("집 프록시에 " .. FarmWorld.PROMPT_NAME .. " 가 없다: " .. tostring(siteId), 2)
		end
		return prompt
	end

	function world.triggerFarm(player, siteId, o)
		return world.trigger(world.farmPrompt(siteId), player, o)
	end

	-- 그 집 곁에 서 있는 루트 위치: 프록시 중심의 수평 + offset({ x, z } 또는 Vector3), 높이 = 지면 + 루트에서 발밑까지
	function world.nearHouse(houseId, offset)
		local center = world.buildingCenter(houseId)
		local dx, dz = FarmWorld.NEAR_OFFSET[1], FarmWorld.NEAR_OFFSET[2]
		if offset ~= nil then
			if MapWorld.isVector3(offset) then
				dx, dz = offset.X, offset.Z
			else
				dx, dz = offset[1], offset[2]
			end
		end
		-- 서 있는 자리의 지면 높이(높이 지형 D-377: 가짜 MapService.getGroundYAt. 기본 평지라 farmGroundY 와 같다) + 루트에서 발밑까지
		local x, z = center.X + dx, center.Z + dz
		local map = world.fakes.MapService
		local ground = if map.getGroundYAt ~= nil then map.getGroundYAt(x, z) else world.farmGroundY()
		return Vector3.new(x, ground + world.Config.Farm.Summon.RootToFoot, z)
	end

	function world.addCivilian(name, position)
		local player = world.addPlayer(name)
		local model = world.addHuman(player, {
			faction = "Civilian",
			position = position or world.nearHouse(FarmWorld.IDS.A),
		})
		return player, model
	end

	function world.addCivilianAt(name, houseId, offset)
		return world.addCivilian(name, world.nearHouse(houseId, offset))
	end

	function world.stepFarm(seconds, tick)
		if not isFinite(seconds) or seconds < 0 then
			error("world.stepFarm: 시간은 0 이상의 유한한 숫자여야 한다", 2)
		end
		world.step(seconds, tick or world.Config.Farm.Refill.CheckInterval)
	end

	----- 난수 주입 -----
	function world.setFarmRandom(source)
		local service = world.farmService()
		if source == nil then
			state.random = nil
			service.setRandom(nil)
			return
		end
		local rand, calls
		if type(source) == "number" then
			if not isFinite(source) or source < 0 or source >= 1 then
				error("world.setFarmRandom: 숫자는 [0, 1) 여야 한다: " .. tostring(source), 2)
			end
			local value = source
			local count = 0
			rand = function()
				count += 1
				return value
			end
			calls = function()
				return count
			end
		elseif type(source) == "table" then
			rand, calls = FarmWorld.sequence(source)
		elseif type(source) == "function" then
			local count = 0
			rand = function()
				count += 1
				local value = source()
				if not isFinite(value) or value < 0 or value >= 1 then
					error("가짜 난수 함수가 [0, 1) 밖의 값을 돌려줬다: " .. tostring(value), 2)
				end
				return value
			end
			calls = function()
				return count
			end
		else
			error("world.setFarmRandom: nil | 숫자 | 숫자 목록 | 함수 여야 한다", 2)
		end
		state.random = { calls = calls }
		service.setRandom(rand)
	end

	function world.farmRandomCalls()
		if state.random == nil then
			return 0
		end
		return state.random.calls()
	end

	-- 그 상품이 뽑히는 난수(굴림표 = FarmLoot.entries 순서). excluded = { [ID] = true }?
	function world.farmRandomFor(itemId, excluded)
		local FarmLoot = world.load("Shared/Logic/FarmLoot")
		local Catalog = world.load("Shared/UnlockCatalog")
		local entries = FarmLoot.entries(world.Config.Farm.Loot, Catalog.Items)
		return FarmWorld.randomFor(entries, itemId, excluded)
	end

	----- 가짜 DestructionService 조작 -----
	local function fakeDestruction()
		local fake = state.fakeDestruction
		if fake == nil then
			error(
				"가짜 DestructionService 가 없다(진짜 DestructionService 가 있으면 world.explode 로 부순다)",
				3
			)
		end
		return fake
	end

	function world.farmBreak(siteId, newState)
		local fake = fakeDestruction()
		state.states[siteId] = newState or BROKEN_STATE
		state.forgotten[siteId] = nil
		fake.PiecesRemoved:Fire(siteId, 1, 0, "Blast")
		world.flush()
	end

	function world.farmRestore(siteId)
		local fake = fakeDestruction()
		state.states[siteId] = nil
		state.forgotten[siteId] = nil
		fake.SiteRestored:Fire(siteId)
		world.flush()
	end

	function world.farmForgetSite(siteId)
		fakeDestruction()
		state.forgotten[siteId] = true
	end

	----- 리모트 도우미 -----
	function world.farmGetState(player, ...)
		return world.invoke(player, Names.Remote.FarmGetState, ...)
	end

	local function sentTo(remote, player)
		local out = {}
		for _, send in world.fired(remote) do
			if table.find(send.Recipients, player) ~= nil then
				table.insert(out, send.Payload)
			end
		end
		return out
	end

	function world.farmResultsTo(player)
		return sentTo(Names.Remote.FarmResult, player)
	end

	function world.farmStatesTo(player)
		return sentTo(Names.Remote.FarmState, player)
	end

	function world.clearFarmSends()
		world.clearFired()
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.farm 일 때 6a 차량 부품 설치 뒤 한 번 부른다).
-- hooks = { newSignal, flush, workspace, loadShared(name), controllers(opts.controllers 목록) }
----------------------------------------------------------------------
function FarmWorld.installClient(world, farmOpts, hooks)
	world.farmOpts = farmOpts
	local state = { snapshot = nil, seq = 0 }

	-- 스냅샷 표를 만든다. Seq 를 생략하면 지금까지 보낸 번호 + 1.
	function world.farmSnapshot(o)
		o = o or {}
		local seq = o.Seq
		if seq == nil then
			seq = state.seq + 1
		end
		if isFinite(seq) then
			state.seq = math.max(state.seq, seq)
		end
		local copy = table.clone(o)
		copy.Seq = seq
		return FarmWorld.snapshot(copy)
	end

	function world.farmResultPayload(o)
		return FarmWorld.resultPayload(o)
	end

	-- Farm.GetState 의 응답: 표(그대로) | 함수(부를 때마다) | false(= nil 응답: 민간인·살아 있음이 아님) | nil(= 호출마다 새 스냅샷)
	function world.setFarmSnapshot(value)
		state.snapshot = value
	end

	-- 서버→클라이언트 수신(컨트롤러가 아직 구독하지 않았으면 시험 오류)
	function world.fireFarmResult(payload)
		world.fire(REMOTE_RESULT, payload)
	end

	function world.fireFarmState(snapshot)
		world.fire(REMOTE_STATE, snapshot)
	end

	if world.stepClient == nil then
		function world.stepClient(seconds, tick)
			world.step(seconds, tick)
			world.flush()
		end
	end

	-- world.server 에 직접 넣은 함수가 우선하고(기존 규약), 없는 이름은 6a 부품 기본 응답에 이어 이 기본 응답이 채운다
	local previous = getmetatable(world.server)
	local previousIndex = previous ~= nil and previous.__index or nil
	setmetatable(world.server, {
		__index = function(self, name)
			if name == REMOTE_GET_STATE then
				return function()
					local value = state.snapshot
					if value == false then
						return nil
					elseif type(value) == "function" then
						return value()
					elseif value ~= nil then
						return value
					end
					return world.farmSnapshot()
				end
			end
			if type(previousIndex) == "function" then
				return previousIndex(self, name)
			elseif type(previousIndex) == "table" then
				return previousIndex[name]
			end
			return nil
		end,
	})

	-- 가짜 DataController: 해금 표(Unlocked)만 준다
	local realListed = table.find(hooks.controllers or {}, "DataController") ~= nil -- 진짜 DataController 를 컨트롤러 목록에 둔 세계는 가짜를 만들지 않는다
	if farmOpts.dataController ~= false and not realListed and world.controllers.DataController == nil then
		local profile = { Unlocked = {} }
		local changed = hooks.newSignal()
		world.farmProfile = profile
		world.farmProfileChanged = changed
		world.controllers.DataController = {
			getProfile = function()
				if farmOpts.noProfile == true then
					return nil
				end
				return profile
			end,
			ProfileChanged = changed,
		}
	end

	function world.setFarmUnlocked(unlocked)
		if world.farmProfile == nil then
			error("world.setFarmUnlocked: 가짜 DataController 가 없다", 2)
		end
		world.farmProfile.Unlocked = table.clone(unlocked or {})
		world.farmProfileChanged:Fire(world.farmProfile)
		hooks.flush()
	end
end

FarmWorld.REMOTE_GET_STATE = REMOTE_GET_STATE
FarmWorld.REMOTE_STATE = REMOTE_STATE
FarmWorld.REMOTE_RESULT = REMOTE_RESULT
FarmWorld.isInstance = isInstance

return FarmWorld
