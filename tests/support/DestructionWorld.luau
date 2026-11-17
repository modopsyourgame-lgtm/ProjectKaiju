--!nonstrict
-- 9a단계 건물 파괴(조각 분할·지지 붕괴·30분 복구·잔해) 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다.
-- 계약: docs/stages/stage-9a.md §3.7~§3.11·§9.1·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.destruction 을 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 서버: 8단계 기지 부품(opts.base → 6b 투사체 → 6a 차량 → 5b 감지 → 5a 괴수 → 4단계 전투) 위에 얹는다. opts.base 를 안 주면 destruction 옵션에서 base = true 를 같이 켠다
--       (opts.base = false 와는 함께 못 쓴다). 기지 부품을 바꾸려면 opts.destruction = { base = { 8단계 옵션 } }.
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BaseService", "DestructionService" },
--         destruction = true,   -- 또는 { buildings = { 건물 레코드... }, base = { 8단계 옵션 }, models = { [건물 종류] = 모델 이름 } }
--     })
--     world.init(); world.start()
--     world.addGround(20)                                                                -- 윗면 y = 20(= 가짜 계획 GroundY)인 바닥(선분·폭발이 닿는다. 8단계 도우미)
--     local id = world.buildingId("Mid")                                                 -- 기본 건물의 Id("House"·"Mid"·"High"·"Low")
--     world.proxy(id)                                                                    -- 프록시 파트(Tag.MapBuilding + Attr.BuildingId)
--     world.explode({ Position = world.buildingCenter(id), Radius = 16 })                -- ProjectileService.Exploded:Fire(Kind 기본 Heavy)
--     world.stepDestruction(1)                                                           -- 시계를 흘린다(Heartbeat 걸음 = Debris.FlushInterval 과 Contact.TickInterval 중 작은 값)
--     world.pieceCount(id), world.pieces(id)                                             -- Workspace.BuildingPieces/<id> 의 조각 수·이름 집합
--     world.siteInfo(id)                                                                 -- DestructionService.getSite(id)
--     world.fastForward(1800)                                                            -- 30분(걸음 = Config.Destruction.CheckInterval)
-- 더해지는 것(전부 opts.destruction 일 때만):
--   · 가짜 plan.Buildings(3a CityLayout.Building 모양: { Id, Kind, Center = { x, z }, Yaw, Size = { w, d }, Floors, FloorHeight, Height, Zone, EstParts }):
--       DestructionWorld.defaultBuildings(Config) = 서로 멀리 떨어진 4채 —
--         House(Id "TestHouse", 집 13x15, 2층 × Config.Map.Towns.HouseFloorHeight, 중심 (300, 300), Yaw 0),
--         Mid  (Id "TestMid",   CityMid 40x40, 6층 × Config.Map.Cities.FloorHeight, 중심 (-300, 300), Yaw 90),
--         High (Id "TestHigh",  CityHigh 52x52, 20층, 중심 (300, -300), Yaw 0),
--         Low  (Id "TestLow",   CityLow 24x24, 3층, 중심 (-300, -300), Yaw 90).
--       Id 는 DestructionWorld.IDS 와 world.buildingId(키). 레코드는 DestructionWorld.building({ Id, Kind, X, Z, Yaw, W, D, Floors, FloorHeight, Zone? }) 로 만들고 opts.destruction.buildings 로 주입한다.
--       가짜 MapService 의 getPlan().Buildings 가 이 목록이다(world.setBuildings(목록) 가 바꾼다. Hash 는 건드리지 않는다).
--   · 프록시 파트(진짜 MapBuilder 와 같은 모양): Workspace.Map.Buildings.<Zone> 아래 Part(이름 = Id, Size = (w, Height, d), 중심 y = GroundY + Height/2, CFrame = 위치 × Angles(0, Yaw, 0),
--       Anchored·CanCollide·CanQuery·CanTouch·CastShadow·Transparency 0, Attr BuildingId, Tag MapBuilding, 종류별 색). world.installBuildings(목록?) = (목록을 주면 계획을 바꾸고) 프록시를 다시 만든다.
--       world.regenerateBuildings(목록?) = installBuildings + MapService.setReady(true)(맵 재생성 흉내: 새 프록시 인스턴스 + Ready 재발화).
--       높이 지형(D-377 2단계): 프록시 중심 y = 가짜 MapService.getGroundYAt(건물 중심) + Height/2(기본은 평지 = GroundY). world.setRelief(함수(x, z) → GroundY 위 높이 | MapHeight 격자 | nil)(8단계 BaseWorld)가
--       지형을 바꾸고 프록시를 다시 만든다(서비스를 Start 하기 전에). opts.destruction.base = { relief = ... } 로 처음부터 줄 수도 있다. DestructionWorld.payload 의 GroundY 는 시험이 정한다.
--       world.proxy(id) · world.buildingCenter(id) = Vector3(프록시 중심) · world.buildingRecord(id) = 계획 레코드 · world.buildings = 현재 계획의 건물 목록.
--   · 읽기: world.pieces(siteId) = { [조각 이름] = true }(Workspace.BuildingPieces/<siteId> 의 자식, 폴더가 없으면 빈 표) · world.pieceCount(siteId) · world.siteInfo(siteId) = DestructionService.getSite ·
--       world.removedSignals() = DestructionService.PiecesRemoved 기록 { Index, Time, SiteId, Removed, Collapsed, Cause } · world.restoredSignals() = SiteRestored 기록 { Index, Time, SiteId } ·
--       world.debrisSent() = Destruction.Debris 발송 기록 { Index, Time, Players(수신자 목록), Payload } · world.clearDestructionLog() = 위 세 기록 비우기.
--   · 폭발: world.explode({ Position, Radius?(기본 무기 ExplosionRadius), Kind?("Heavy"), WeaponId?("VWpn_TankCannon_T1"), Attacker?(플레이어), HitInstance?, AttackerFaction? })
--       = ProjectileService.Exploded:Fire(attacker, position, radius, kind, weaponId, hitInstance, attackerFaction). opts.services 에 진짜 ProjectileService 가 없으면 Exploded 신호만 가진 가짜가 들어간다.
--   · 괴수: 기존 world.addMonster({ Position, ... })·world.monsterAttack(괴수, { ... })(8단계) + world.moveMonster(괴수, Vector3)(몸 전체를 그 위치로 옮긴다 — Model:GetBoundingBox 가 따라온다) ·
--       world.setMonsterBox(괴수, Vector3 크기)(몸의 모든 파트 크기를 바꿔 접촉 상자를 정한다).
--   · 사람: world.addPlayerAt(이름, Vector3) → 플레이어, 캐릭터(잔해 수신자 반경 시험용).
--   · 시계: world.stepDestruction(초, 걸음?) · world.fastForward(초, 걸음?)(8단계 것을 감싼다: 기본 걸음 = Config.Destruction.CheckInterval).
--   · 실제 모델 훅: world.installBuildingModel(이름, manifest 표 | JSON 문자열, o?) = ServerStorage.Models.<Data.ModelsFolder>.<이름>(Model) 에 StringValue <Data.ManifestInstanceName>(값 = JSON)와
--       manifest 의 조각마다 MeshPart(이름·크기·건물 로컬 위치, 모델 피벗 = 원점)를 둔다. o = { parts = false(조각 파트를 안 둔다) }. world.useBuildingModel(종류, 모델 이름) = Data/BuildingModels 의 그 종류를
--       { Source = "Model", ModelName } 로 바꾼다(서비스가 Init 하기 전에 부른다 — 또는 opts.destruction.models). 가짜 HttpService:JSONDecode/JSONEncode 는 항상 있다(@lune/serde).
--   · 도우미(순수): DestructionWorld.payload(o) = 유효한 Destruction.Debris 페이로드.
-- 흉내 내지 않는 것: 진짜 MapBuilder 의 이름표·모양, 엔진의 물리·충돌, 괴수의 이동·AI.
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "DebrisController" }, destruction = true })       -- 모바일: touchOnly = true
--     world.boot()
--     world.fireDebris(world.debrisPayload({ count = 5 }))                                              -- Destruction.Debris 수신
--     world.debrisParts()                                                                               -- Workspace.DebrisFx 의 잔해 파트 목록(폴더가 없으면 빈 목록)
--     world.stepClient(1)                                                                               -- 가짜 시계 + Heartbeat
-- 더해지는 것(전부 opts.destruction 일 때만): world.debrisPayload(o?) · world.fireDebris(payload) · world.debrisParts() · world.stepClient(초, 걸음?) · world.destructionOpts.
--   다른 부품을 따로 켜지 않는다(순수 클라이언트 연출 시험용).

local serde = require("@lune/serde")
local MapWorld = require("./MapWorld")
local BuildingManifest = require("../../src/shared/Logic/BuildingManifest")

local Vector3, CFrame, Color3 = MapWorld.Vector3, MapWorld.CFrame, MapWorld.Color3

local DestructionWorld = {}

-- 기본 건물 Id(시험 편의 값. 실제 건물 Id 는 계획이 정한다)
DestructionWorld.IDS = table.freeze({ House = "TestHouse", Mid = "TestMid", High = "TestHigh", Low = "TestLow" })

local REMOTE_DEBRIS = "Destruction.Debris" -- Names.Remote.DestructionDebris (일치는 destructionworld.spec 이 본다)
local DEFAULT_ZONE = "TestZone" -- 프록시 폴더 이름(시험 편의 값)
local DEFAULT_WEAPON = "VWpn_TankCannon_T1" -- world.explode 기본 무기(Config.VehicleWeapons 의 중화기)
local DEFAULT_PLAYER_POSITION = { 0, 5, 0 } -- addPlayerAt 기본 위치(시험 편의 값)
local DEFAULT_PIECE_COUNT = 3 -- debrisPayload 기본 조각 수(시험 편의 값)
local DEFAULT_PIECE_SIZE = { 4, 6, 3 } -- debrisPayload 기본 조각 크기(시험 편의 값)
local DEFAULT_COLOR = { 128, 128, 128 } -- debrisPayload 기본 색(0~255 배열 = 서버 DebrisPlan.payload 형식, 시험 편의 값)
local PROXY_COLORS =
	{ -- 프록시 색(종류별로 달라서 조각 색이 프록시 색을 따르는지 볼 수 있다. 시험 편의 값)
		House = { 180, 120, 90 },
		CityLow = { 110, 130, 150 },
		CityMid = { 120, 140, 110 },
		CityHigh = { 150, 150, 170 },
	}
local DEFAULT_PROXY_COLOR = { 128, 128, 128 }

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isInstance(value)
	return MapWorld.typeof(value) == "Instance"
end

----------------------------------------------------------------------
-- 순수 도우미: 가짜 건물 레코드(3a CityLayout.Building 모양)
----------------------------------------------------------------------

-- 건물 레코드(얼림). spec = { Id, Kind, X, Z, Yaw?, W, D, Floors, FloorHeight, Zone? }. pieceWidth = 예상 파트 수 계산용(Config.Map.Budget.PieceWidth).
function DestructionWorld.building(spec, pieceWidth)
	local height = spec.Floors * spec.FloorHeight
	local ring = math.ceil(2 * (spec.W + spec.D) / (pieceWidth or 1))
	return table.freeze({
		Id = spec.Id,
		Kind = spec.Kind,
		Center = table.freeze({ x = spec.X, z = spec.Z }),
		Yaw = spec.Yaw or 0,
		Size = table.freeze({ w = spec.W, d = spec.D }),
		Floors = spec.Floors,
		FloorHeight = spec.FloorHeight,
		Height = height,
		Zone = spec.Zone or DEFAULT_ZONE,
		EstParts = spec.Floors * (ring + 1),
	})
end

-- 기본 시험 건물 4채(좌표는 시험용. 서로 600 이상 떨어지고 기지(1000, 1000)·(-3000, 1000)·(1000, 4000)와도 멀다)
function DestructionWorld.defaultBuildings(config)
	local pieceWidth = config.Map.Budget.PieceWidth
	local cityFloor = config.Map.Cities.FloorHeight
	local houseFloor = config.Map.Towns.HouseFloorHeight
	return {
		DestructionWorld.building({
			Id = DestructionWorld.IDS.House,
			Kind = "House",
			X = 300,
			Z = 300,
			Yaw = 0,
			W = 13,
			D = 15,
			Floors = 2,
			FloorHeight = houseFloor,
		}, pieceWidth),
		DestructionWorld.building({
			Id = DestructionWorld.IDS.Mid,
			Kind = "CityMid",
			X = -300,
			Z = 300,
			Yaw = 90,
			W = 40,
			D = 40,
			Floors = 6,
			FloorHeight = cityFloor,
		}, pieceWidth),
		DestructionWorld.building({
			Id = DestructionWorld.IDS.High,
			Kind = "CityHigh",
			X = 300,
			Z = -300,
			Yaw = 0,
			W = 52,
			D = 52,
			Floors = 20,
			FloorHeight = cityFloor,
		}, pieceWidth),
		DestructionWorld.building({
			Id = DestructionWorld.IDS.Low,
			Kind = "CityLow",
			X = -300,
			Z = -300,
			Yaw = 90,
			W = 24,
			D = 24,
			Floors = 3,
			FloorHeight = cityFloor,
		}, pieceWidth),
	}
end

-- 유효한 Destruction.Debris 페이로드(계약 §6). o = { count = 조각 수, pieces = { { x, y, z, sx, sy, sz }... }(주면 count 무시), Seq, Yaw, GroundY, Color = { r, g, b }(0~255, 결과는 배열 [1]~[3]), Dir = { x, y, z }, Total }
function DestructionWorld.payload(o)
	o = o or {}
	local flat = {}
	if o.pieces ~= nil then
		for _, piece in o.pieces do
			for index = 1, 6 do
				table.insert(flat, piece[index])
			end
		end
	else
		for index = 1, o.count or DEFAULT_PIECE_COUNT do
			table.insert(flat, index * 10) -- x(시험 편의 값: 조각마다 다른 위치)
			table.insert(flat, 30)
			table.insert(flat, 0)
			table.insert(flat, DEFAULT_PIECE_SIZE[1])
			table.insert(flat, DEFAULT_PIECE_SIZE[2])
			table.insert(flat, DEFAULT_PIECE_SIZE[3])
		end
	end
	local color = o.Color or DEFAULT_COLOR
	local dir = o.Dir or { 1, 0, 0 }
	return {
		Seq = o.Seq or 1,
		Yaw = o.Yaw or 0,
		GroundY = o.GroundY or 20,
		Color = { color.r or color[1], color.g or color[2], color.b or color[3] }, -- 배열 [1]~[3], 0~255(DebrisPlan.parsePayload 가 받는 형식)
		Dir = { x = dir.x or dir[1], y = dir.y or dir[2], z = dir.z or dir[3] },
		Total = o.Total or #flat // 6,
		Pieces = flat,
	}
end

-- opts.destruction 에서 opts.base 를 만든다(opts.base 를 안 줬을 때)
function DestructionWorld.baseOptions(destructionOpts)
	if type(destructionOpts.base) == "table" then
		return destructionOpts.base
	end
	return true
end

----------------------------------------------------------------------
-- 서버 가짜 서비스 확장(ServiceWorld 가 8단계 확장을 마친 직후, 서비스를 읽기 전에 부른다)
-- listed = opts.services 에 이름이 올라 있는 서비스 집합({ [이름] = true })
----------------------------------------------------------------------
function DestructionWorld.extendFakes(world, fakes, destructionOpts, listed)
	local mapFake = fakes.MapService
	if mapFake == nil or mapFake.plan == nil then
		error(
			"opts.destruction: 계획이 있는 가짜 MapService 가 필요하다(8단계 기지 부품이 만든다)",
			3
		)
	end
	local state = world.destructionState

	-- 가짜 계획의 Buildings 를 바꾼다(다른 필드·Hash 는 그대로. 8단계 rehash·6a withVehicles 는 계획을 복사하므로 Buildings 가 유지된다)
	function world.setBuildings(list)
		if type(list) ~= "table" then
			error("world.setBuildings: 건물 목록(표)이어야 한다", 2)
		end
		local plan = table.clone(mapFake.plan)
		plan.Buildings = table.freeze(table.clone(list))
		mapFake.plan = table.freeze(plan)
		world.buildings = plan.Buildings
	end
	world.setBuildings(destructionOpts.buildings or DestructionWorld.defaultBuildings(world.Config))

	-- 진짜 ProjectileService 가 없으면 Exploded 신호만 가진 가짜를 둔다(world.explode 가 쏜다)
	if not listed.ProjectileService and fakes.ProjectileService == nil then
		fakes.ProjectileService = {
			Name = "ProjectileService",
			Priority = 77,
			Exploded = world.newSignal(),
		}
		state.fakeProjectile = true
	end
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.destruction 일 때 8단계 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다)
----------------------------------------------------------------------
function DestructionWorld.installServer(world, destructionOpts)
	world.destructionOpts = destructionOpts
	if world.installBases == nil or world.addMonster == nil or world.fired == nil or world.step == nil then
		error(
			"opts.destruction: 8단계 기지 부품(→ 6b 투사체·괴수·전투)이 필요하다(opts.base = false 와는 함께 못 쓴다)",
			3
		)
	end
	local state = { proxies = {}, removed = {}, restored = {}, models = {}, fakeProjectile = false, recording = false }
	world.destructionState = state
	world.buildings = {}

	-- 모듈은 여기서 미리 읽어 둔다(처음 읽는 require 는 yield 하는데 서버 콜백 안에서 불리는 훅이 있다)
	local Names = world.load("Shared/Names")
	local ModelsData = world.load("Shared/Data/BuildingModels")

	-- 가짜 HttpService:JSONDecode/JSONEncode(@lune/serde). 진짜는 잘못된 JSON 이면 오류를 던진다.
	function world.HttpService.JSONDecode(_self, text)
		if type(text) ~= "string" then
			error("JSONDecode: 문자열이어야 한다", 2)
		end
		return serde.decode("json", text)
	end
	function world.HttpService.JSONEncode(_self, value)
		return serde.encode("json", value)
	end

	for kind, modelName in destructionOpts.models or {} do
		ModelsData.Buildings[kind] = { Source = ModelsData.Sources.Model, ModelName = modelName }
	end

	local function plan()
		local map = world.fakes ~= nil and world.fakes.MapService or nil
		if map == nil or map.plan == nil then
			error("가짜 MapService 계획이 없다", 3)
		end
		return map.plan
	end

	local function need(map, key, label)
		local found = map[key]
		if found == nil then
			error(string.format("%s 가 없다: %s", label, tostring(key)), 3)
		end
		return found
	end

	local function ensureFolder(parent, name)
		local found = parent:FindFirstChild(name)
		if found == nil then
			found = world.newInstance("Folder", name)
			found.Parent = parent
		end
		return found
	end

	----- 프록시 파트 -----
	local function makeProxy(record, groundY)
		local part = world.newInstance("Part", record.Id)
		part.Size = Vector3.new(record.Size.w, record.Height, record.Size.d)
		part.CFrame = CFrame.new(record.Center.x, groundY + record.Height / 2, record.Center.z)
			* CFrame.Angles(0, math.rad(record.Yaw), 0)
		part.Anchored = true
		part.CanCollide = true
		part.CanQuery = true
		part.CanTouch = true
		part.CastShadow = true
		part.Transparency = 0
		local rgb = PROXY_COLORS[record.Kind] or DEFAULT_PROXY_COLOR
		part.Color = Color3.fromRGB(rgb[1], rgb[2], rgb[3])
		part:SetAttribute(Names.Attr.BuildingId, record.Id)
		world.CollectionService:AddTag(part, Names.Tag.MapBuilding)
		return part
	end

	-- (목록을 주면 가짜 계획의 Buildings 를 바꾸고) 프록시를 비우고 다시 만든다
	function world.installBuildings(list)
		if list ~= nil then
			world.setBuildings(list)
		end
		local current = plan()
		local mapFake = world.fakes ~= nil and world.fakes.MapService or nil
		local map = ensureFolder(world.workspace, Names.Folder.Map)
		local root = ensureFolder(map, Names.Folder.MapBuildings)
		root:ClearAllChildren()
		state.proxies = {}
		for _, record in current.Buildings or {} do
			-- 건물은 자기 자리의 지면 높이 위에 선다(진짜 MapBuildPlan: GroundY + 높이(중심) + Height/2). 기본은 평지라 GroundY.
			local groundY = if mapFake ~= nil and mapFake.getGroundYAt ~= nil
				then mapFake.getGroundYAt(record.Center.x, record.Center.z)
				else current.GroundY
			local part = makeProxy(record, groundY)
			part.Parent = ensureFolder(root, record.Zone)
			state.proxies[record.Id] = part
		end
	end

	function world.regenerateBuildings(list)
		world.installBuildings(list)
		world.fakes.MapService.setReady(true)
	end

	function world.proxy(id)
		return need(state.proxies, id, "건물 프록시")
	end

	function world.buildingRecord(id)
		for _, record in plan().Buildings or {} do
			if record.Id == id then
				return record
			end
		end
		error("계획에 없는 건물: " .. tostring(id), 2)
	end

	function world.buildingCenter(id)
		return world.proxy(id).CFrame.Position
	end

	function world.buildingId(key)
		return need(DestructionWorld.IDS, key, "기본 건물 키")
	end

	----- 읽기 -----
	local function piecesFolder(siteId)
		local root = world.workspace:FindFirstChild(Names.Folder.BuildingPieces)
		if root == nil then
			return nil
		end
		return root:FindFirstChild(siteId)
	end

	function world.pieces(siteId)
		local out = {}
		local folder = piecesFolder(siteId)
		if folder ~= nil then
			for _, child in folder:GetChildren() do
				out[child.Name] = true
			end
		end
		return out
	end

	function world.pieceCount(siteId)
		local folder = piecesFolder(siteId)
		if folder == nil then
			return 0
		end
		return #folder:GetChildren()
	end

	-- 물리 파트의 이름과 실제 높이에서 그 파트가 나타내는 원래 격자 조각을 읽는다.
	function world.representedPieces(siteId, manifest)
		local folder = piecesFolder(siteId)
		local result = {}
		if folder == nil then
			return result
		end
		manifest = manifest
			or BuildingManifest.generateBox(
				world.Config.Destruction.Grid,
				BuildingManifest.specOfBuilding(world.buildingRecord(siteId))
			)
		local indices = {}
		for i, piece in manifest.Pieces do
			indices[piece.Name] = i
		end
		local perFloor = #manifest.Pieces / manifest.Floors
		for _, part in folder:GetChildren() do
			local i = need(indices, part.Name, "조각 번호")
			result[part.Name] = true
			if part.Size.Y > manifest.Pieces[i].Size.y * 1.5 then
				result[manifest.Pieces[i + perFloor].Name] = true
			end
		end
		return result
	end

	function world.representedPieceCount(siteId, manifest)
		local count = 0
		for _ in world.representedPieces(siteId, manifest) do
			count += 1
		end
		return count
	end

	function world.siteInfo(siteId)
		local service = world.Services ~= nil and world.Services.DestructionService or nil
		if service == nil or type(service.getSite) ~= "function" then
			return nil
		end
		return service.getSite(siteId)
	end

	function world.removedSignals()
		return table.clone(state.removed)
	end

	function world.restoredSignals()
		return table.clone(state.restored)
	end

	function world.debrisSent()
		local out = {}
		for _, send in world.fired(REMOTE_DEBRIS) do
			table.insert(out, { Index = #out + 1, Time = send.Time, Players = send.Recipients, Payload = send.Payload })
		end
		return out
	end

	function world.clearDestructionLog()
		table.clear(state.removed)
		table.clear(state.restored)
		world.clearFired()
	end

	----- 폭발 -----
	function world.explode(o)
		if type(o) ~= "table" or o.Position == nil then
			error("world.explode: { Position = Vector3, ... } 가 필요하다", 2)
		end
		local projectile = world.Services ~= nil and world.Services.ProjectileService or nil
		if projectile == nil or projectile.Exploded == nil then
			error("world.explode: ProjectileService.Exploded 가 없다", 2)
		end
		local weaponId = o.WeaponId or DEFAULT_WEAPON
		local radius = o.Radius
		if radius == nil then
			local weapon = world.Config.VehicleWeapons[weaponId]
			if weapon == nil then
				error(
					"world.explode: Radius 를 주거나 Config.VehicleWeapons 에 있는 WeaponId 여야 한다: "
						.. weaponId,
					2
				)
			end
			radius = weapon.Projectile.ExplosionRadius
		end
		local kind = o.Kind or "Heavy"
		local faction = o.AttackerFaction
		if faction == nil and o.Attacker ~= nil then
			faction = o.Attacker:GetAttribute(Names.Attr.Faction)
		end
		projectile.Exploded:Fire(o.Attacker, o.Position, radius, kind, weaponId, o.HitInstance, faction)
		world.flush()
		return { Position = o.Position, Radius = radius, Kind = kind, WeaponId = weaponId, Attacker = o.Attacker }
	end

	----- 괴수·사람 -----
	local function bodyParts(model)
		local out = {}
		for _, descendant in model:GetDescendants() do
			if descendant:IsA("BasePart") then
				table.insert(out, descendant)
			end
		end
		return out
	end

	function world.moveMonster(monster, position)
		if not isInstance(monster) or not monster:IsA("Model") then
			error("world.moveMonster: 괴수 Model 이어야 한다", 2)
		end
		if not MapWorld.isVector3(position) then
			error("world.moveMonster: 위치는 Vector3 여야 한다", 2)
		end
		monster:PivotTo(CFrame.new(position))
		world.flush()
	end

	function world.setMonsterBox(monster, size)
		if not isInstance(monster) or not monster:IsA("Model") then
			error("world.setMonsterBox: 괴수 Model 이어야 한다", 2)
		end
		if not MapWorld.isVector3(size) then
			error("world.setMonsterBox: 크기는 Vector3 여야 한다", 2)
		end
		for _, part in bodyParts(monster) do
			part.Size = size
		end
	end

	function world.addPlayerAt(name, position)
		local player = world.addPlayer(name)
		local at = position
			or Vector3.new(DEFAULT_PLAYER_POSITION[1], DEFAULT_PLAYER_POSITION[2], DEFAULT_PLAYER_POSITION[3])
		local model = world.addCharacter(player, { position = at })
		return player, model
	end

	----- 시계 -----
	function world.stepDestruction(seconds, tick)
		if not isFinite(seconds) or seconds < 0 then
			error("world.stepDestruction: 시간은 0 이상의 유한한 숫자여야 한다", 2)
		end
		local config = world.Config.Destruction
		world.step(seconds, tick or math.min(config.Debris.FlushInterval, config.Contact.TickInterval))
	end

	local baseFastForward = world.fastForward
	function world.fastForward(seconds, tick)
		return baseFastForward(seconds, tick or world.Config.Destruction.CheckInterval)
	end

	----- 실제 모델 훅 -----
	function world.useBuildingModel(kind, modelName)
		if ModelsData.Buildings[kind] == nil then
			error("world.useBuildingModel: Data/BuildingModels 에 없는 건물 종류: " .. tostring(kind), 2)
		end
		ModelsData.Buildings[kind] = { Source = ModelsData.Sources.Model, ModelName = modelName }
	end

	function world.installBuildingModel(name, manifest, o)
		o = o or {}
		local models = ensureFolder(world.ServerStorage, "Models")
		local folder = ensureFolder(models, ModelsData.ModelsFolder)
		local existing = folder:FindFirstChild(name)
		if existing ~= nil then
			existing:Destroy()
		end
		local model = world.newInstance("Model", name)
		local value = world.newInstance("StringValue", ModelsData.ManifestInstanceName)
		if type(manifest) == "string" then
			value.Value = manifest
		else
			value.Value = world.HttpService:JSONEncode(manifest)
		end
		value.Parent = model
		if o.parts ~= false and type(manifest) == "table" and type(manifest.Pieces) == "table" then
			for _, piece in manifest.Pieces do
				local part = world.newInstance("MeshPart", piece.Name)
				part.Size = Vector3.new(piece.Size.x, piece.Size.y, piece.Size.z)
				part.CFrame = CFrame.new(piece.Center.x, piece.Center.y, piece.Center.z)
				part.Anchored = true
				part.Parent = model
			end
		end
		model.Parent = folder
		state.models[name] = model
		return model
	end
end

----------------------------------------------------------------------
-- 서버: 서비스를 올린 뒤(world.Services 가 채워진 뒤, ctx 를 만들기 전) 부른다.
-- DestructionService.PiecesRemoved·SiteRestored 를 구독해 기록한다.
----------------------------------------------------------------------
function DestructionWorld.attachServices(world, _destructionOpts)
	local state = world.destructionState
	local service = world.Services.DestructionService
	if service == nil then
		return
	end
	local function connect(signal, record)
		if type(signal) == "table" and type(signal.Connect) == "function" then
			signal:Connect(function(...)
				record(...)
			end)
		end
	end
	connect(service.PiecesRemoved, function(siteId, removed, collapsed, cause)
		table.insert(state.removed, {
			Index = #state.removed + 1,
			Time = world.serverTime,
			SiteId = siteId,
			Removed = removed,
			Collapsed = collapsed,
			Cause = cause,
		})
	end)
	connect(service.SiteRestored, function(siteId)
		table.insert(state.restored, { Index = #state.restored + 1, Time = world.serverTime, SiteId = siteId })
	end)
end

----------------------------------------------------------------------
-- 서버: world 가 다 만들어진 뒤(8단계 finish 뒤) 부른다. 가짜 건물 프록시를 만든다.
----------------------------------------------------------------------
function DestructionWorld.finish(world, _destructionOpts)
	world.installBuildings()
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.destruction 일 때 한 번 부른다).
-- hooks = { newInstance, flush, workspace, services, Enum, isDestroyed(instance), loadShared(name) }
----------------------------------------------------------------------
function DestructionWorld.installClient(world, destructionOpts, hooks)
	world.destructionOpts = destructionOpts
	local function names()
		return hooks.loadShared("Names")
	end

	function world.debrisPayload(o)
		return DestructionWorld.payload(o)
	end

	-- Destruction.Debris 수신(컨트롤러가 아직 구독하지 않았으면 시험 오류)
	function world.fireDebris(payload)
		world.fire(names().Remote.DestructionDebris, payload)
	end

	-- Workspace.DebrisFx(클라이언트 로컬 폴더)의 잔해 파트들(폴더가 없으면 빈 목록)
	function world.debrisParts()
		local folder = hooks.workspace:FindFirstChild(names().Folder.DebrisFx)
		if folder == nil then
			return {}
		end
		return folder:GetChildren()
	end

	if world.stepClient == nil then
		function world.stepClient(seconds, tick)
			world.step(seconds, tick)
			world.flush()
		end
	end
end

DestructionWorld.REMOTE_DEBRIS = REMOTE_DEBRIS

return DestructionWorld
