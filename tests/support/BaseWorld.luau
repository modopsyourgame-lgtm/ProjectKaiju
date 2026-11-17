--!nonstrict
-- 8단계 기지 방공(자동 포탑)·기지 구조물 HP·반파·재건 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다.
-- 계약: docs/stages/stage-8.md §9.1·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.base 를 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 서버: 6b 투사체 부품(opts.projectile → 6a 차량 → 5b 감지 → 5a 괴수 → 4단계 전투) 위에 얹는다. opts.projectile 을 안 주면 base 옵션에서 같이 켠다(opts.projectile = false 와는 함께 못 쓴다).
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BaseService", "AntiAirService" },
--         base = true,   -- 또는 { bases = { 기지... }, vehicle = { 6a 차량 옵션 }, fakes, fakeRelation, diedMode, skipDefaultVehicles, randomSequence, queryable = false, fakeMonster = false }
--     })
--     world.init(); world.start()
--     world.addGround(20)                                                                 -- 윗면 y = 20(= 가짜 계획 GroundY)인 바닥(선분·폭발이 닿는다)
--     local monster = world.addMonster({ Position = Vector3.new(1000, 40, 700), Health = 60000, MonsterId = "Bio_Land_T1" })   -- 괴수 몸(Tag.Monster) + 그 플레이어(world.monsterPlayer(monster))
--     world.monsterAttack(monster, { Origin = world.structureCenter("BaseA/Hq") + Vector3.new(0, 0, 40), Direction = Vector3.new(0, 0, -1), Range = 30 })   -- MonsterService.Attacked 발화
--     world.structureHp("BaseA/Hq")                                                       -- 장부의 (현재, 최대)
--     world.stepBase()                                                                    -- 시계를 Config.Base.CheckInterval 만큼(Heartbeat 한 번 = 장부 틱 한 번)
--     world.fastForward(1800)                                                             -- 30분(걸음 = CheckInterval)
--     world.stepAntiAir()                                                                 -- 시계를 Config.AntiAir.TickInterval 만큼(Heartbeat 한 번 = 포탑 틱 한 번)
--     world.shots()[1].AttackerFaction                                                    -- ProjectileService.spawn 호출 기록
-- 더해지는 것(전부 opts.base 일 때만):
--   · 가짜 기지(3a BaseLayout.Base 모양): BaseWorld.defaultBases() = 서로 멀리 떨어진 기지 3곳 —
--       BaseA(Ground, 중심 (1000,1000): 구조물 5 = Hq 4000·BarracksA 2000·BarracksB 2000·Garage 2500·Depot 1800 = TotalMaxHp 12300, 방공 자리 4),
--       BaseB(Air, 중심 (-3000,1000): 구조물 6(활주로 포함) = 18300, 방공 자리 6), BaseC(Naval, 중심 (1000,4000): 구조물 5(부두 포함) = 12800, 방공 자리 4).
--     구조물 { Id("<BaseId>/<이름>"), Kind, Center = { x, z }, Yaw, Size = { w, d, h }, MaxHp }·방공 자리 { Id("<BaseId>/AA<n>"), Center, Yaw }·TotalMaxHp·Footprint·Gate·SpawnPads/SummonPads/ShipSpawns(차량 시험용 SummonPads 포함).
--     기지 모양은 BaseWorld.structure/slot/base 로 직접 만든다(opts.base.bases 로 주입, 또는 world.installBases(기지 목록)).
--   · 가짜 MapService(기존 가짜 확장): getPlan() = { Bases, GroundY, WaterY, Hash, Spawn, ... }(Hash 는 계획이 바뀔 때마다 달라진다 — setBases/setSummonPads/setVehicleSpawns/world.installBases 가 새 Hash 를 준다),
--     getBase·getGroundY·isReady·hasFailed·Ready 신호·setReady(true) = Ready:Fire(true). 가짜 목록에 MapService 가 있어야 한다(없으면 오류).
--     높이 지형(D-377 2단계): getGroundYAt(x, z)·getHeightGrid() 가 붙는다(BaseWorld.ensureHeightQueries. 기본 평지 = GroundY·nil). world.setRelief(함수(x, z) → GroundY 위 높이(studs) | MapHeight 격자 | nil(평지))가 지형을 바꾸고
--     구조물·방공 패드(와 9a 프록시) 인스턴스를 그 높이로 다시 만든다 — 서비스를 Start 하기 전에 부른다. opts.base.relief 로 처음부터 줄 수도 있다. world.mapGroundYAt(x, z) = 가짜 getGroundYAt.
--   · 가짜 인스턴스(world.installBases 가 만들고 world.new 끝에서 한 번 부른다): Workspace.Map.Bases.<BaseId> 폴더, 그 안에 구조물 파트(Tag.BaseStructure + Attr.BaseId·StructureId, 이름 = 구조물 로컬 이름,
--     앵커·CanCollide, 중심 y = 자리 지면(getGroundYAt) + h/2(기본 평지 = GroundY + h/2), CFrame = 위치 × Angles(0, 기지 Yaw, 0), Size = (w, h, d))와 방공 패드 파트(Tag.BasePad + Attr.BaseId·PadId, 이름 = 자리 로컬 이름, Size = Assets/Map MapPad_AntiAir,
--     중심 y = 자리 지면 + 패드 높이/2). 진짜 MapBuilder 와 같은 모양이다. opts.base.queryable = false 면 이 파트들은 CanQuery = false(선분·폭발 질의에 안 걸린다).
--     world.baseFolder(baseId)·world.structurePart(구조물Id)·world.padPart(패드Id)·world.structureCenter(구조물Id) = Vector3(상자 중심)·world.padTop(패드Id) = Vector3(패드 윗면 중심).
--     world.installBases(기지 목록?) = (목록을 주면 가짜 계획의 Bases 를 바꾸고) 기지 폴더를 비우고 다시 만든다. world.regenerateMap(기지 목록?) = installBases + MapService.setReady(true)(맵 재생성 흉내).
--   · 가짜 괴수: world.addMonster({ Position, Velocity, Health, MonsterId, Name, Player, AttackDamage }) → 모델, Humanoid, 플레이어. **첫 인자가 표(Instance 아님)일 때만** 이 동작이다(Instance 가 첫 인자면 5a 의
--     world.addMonster(player, o) 그대로). Tag.Monster(Model)·Attr.Faction = Monster·Humanoid·루트 AssemblyLinearVelocity = Velocity. 플레이어를 안 주면 새 플레이어(world.addPlayer)를 만들고
--     FactionService 가 있으면 괴수 진영을 고른다(실패해도 무시). world.monsterPlayer(모델) = 그 괴수의 플레이어. 괴수 몸은 레이캐스트 표적이 된다(5a addMonster 와 같다).
--   · 가짜 MonsterService(opts.base.fakeMonster = false 면 안 만든다. world.fakes.MonsterService, Priority 70, opts.services 에 "MonsterService" 가 있어도 이 가짜가 우선):
--     Attacked 신호·isMonster(모델 + Tag.Monster)·getStats(플레이어) = 능력치 복사본(없으면 nil)·getMonsterId·getCounters. 능력치 기본값 = AttackDamage 는 Config.Monster.Family[계열].AttackDamage,
--     AttackRange 는 Config.Monster.Melee.Range. world.setMonsterStats(괴수|플레이어, 표 | nil) = 능력치를 덮어쓰거나(표는 합침) 지운다(nil → getStats 가 nil).
--   · world.monsterAttack(괴수|플레이어, { Origin?(기본 괴수 루트 위치), Direction?(기본 앞 -Z), Range?(기본 능력치 AttackRange), AngleDegrees?(기본 Config.Monster.Melee.AngleDegrees),
--     VerticalReach?(기본 Config.Monster.Melee.VerticalReach), AttackDamage?(주면 능력치에 먼저 반영), MonsterId? }) = MonsterService.Attacked:Fire(player, origin, 수평 단위 방향(y = 0), range, info) 를 쏜다.
--     실제 MonsterService 처럼 방향의 수평 성분이 0 이면 오류. 돌려주는 값: 보낸 인자 표 { Player, Origin, Direction, Range, Info }.
--   · 시계: world.advance(초)(기존, 걸음 = world.stepSize) · world.stepBase(횟수?)(= world.step(CheckInterval, CheckInterval) 를 횟수만큼) · world.stepAntiAir(횟수?)(= TickInterval 로) ·
--     world.fastForward(초, 걸음?)(기본 걸음 = CheckInterval. 30분 같은 긴 시간용).
--   · 읽기: world.structureHp(구조물Id) = BaseService.getStructureHp 의 (현재, 최대)(서비스가 없으면 nil) · world.baseFolderAttrs(baseId) = 기지 폴더 Attribute 표 사본 ·
--     world.structureAttr(구조물Id, 이름) · world.statusEvents() = Base.StatusChanged 발화 기록 { Index, Players(수신자 목록), Payload, Time, Factions }(Net.fireClients 의 같은 페이로드는 한 줄) ·
--     world.shots() = ProjectileService.spawn 호출 기록 { Index, Time, Request(요청 표 그대로), Id(성공이면 숫자, 아니면 nil), Code, + 요청 필드를 그대로 복사한 값(AttackerFaction·OwnerKey·WeaponId·Kind·Origin·Velocity·
--     Gravity·Lifetime·MaxRange·Explosion·TargetFactions·IgnoreInstances·Attacker ...) } · world.damageLog() = CombatService.Damaged 기록 { Index, Time, Attacker, Victim(플레이어 몸이면 Player, 더미·차량이면 Model), Amount, Effective, Kind, Info } ·
--     world.clearShots() · world.clearDamageLog() · world.clearStatusEvents() = world.clearFired().
--   · 서비스를 올린 뒤(진짜 ProjectileService·CombatService 가 있으면) spawn 을 감싸 기록하고(결과는 그대로 돌려준다) Damaged 를 구독한다.
-- 흉내 내지 않는 것: 진짜 MapBuilder 의 이름표·조각, 구조물이 무너지는 모습(9단계), 괴수의 이동·AI·진짜 근접 판정(world.monsterAttack 은 발화만 한다. 부채꼴 판정은 BaseService 가 한다).
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "BaseController" }, base = true })
--     world.boot()
--     world.setFaction("Military")                                                          -- 내 Player Attribute Faction (같은 프레임 갱신까지)
--     world.fireBaseStatus({ BaseId = "BaseA", Event = "HalfDestroyed", RebuildAt = world.serverTime() + 1800, ServerTime = world.serverTime() })   -- Base.StatusChanged 수신
--     world.setBaseFolder("BaseA", { BaseState = "HalfDestroyed", BaseRebuildAt = world.serverTime() + 600 })   -- 가짜 Workspace.Map.Bases.BaseA 의 Attribute(접속 동기화 흉내)
--     world.stepClient(1)                                                                   -- 가짜 시계 + Heartbeat
--     world.toastRows()                                                                     -- 뷰(ScreenGui "BaseToast")에 보이는 줄 { Text, Frame, Label, Position, Size, BackgroundColor3, BackgroundTransparency, TextTransparency }
-- 더해지는 것(전부 opts.base 일 때만): world.baseStatusPayload(o) · world.fireBaseStatus(payload) · world.setBaseFolder(baseId, 속성 표) · world.setFaction(f)(5b 가 이미 켜졌으면 그것 그대로) ·
--     world.toastRows(o?)(o.includeHidden = true 면 Visible = false 인 줄도) · world.stepClient(초, 걸음?).
-- 흉내 내지 않는 것: 서버의 판정·알림 대상 거름(서버 시험이 본다), 실제 렌더링.

local MapWorld = require("./MapWorld")
local VehicleWorld = require("./VehicleWorld")
local MapHeight = require("../../src/shared/Logic/MapHeight")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local BaseWorld = {}

-- 기본 기지 Id(시험 편의 값. 실제 기지 Id 는 Config.Map.Bases)
BaseWorld.IDS = table.freeze({ Ground = "BaseA", Air = "BaseB", Naval = "BaseC" })

local REMOTE_STATUS = "Base.StatusChanged" -- Names.Remote.BaseStatusChanged (일치는 baseworld.spec 이 본다)
local GUI_NAME = "BaseToast" -- Ui/BaseToastView 의 ScreenGui 이름(계약 §3.10)
local MONSTER_FACTION = "Monster" -- Names.Faction.Monster
local DEFAULT_GRID_MONSTER_RISE = 15 -- addMonster 기본 위치 = 지면 + 이 값(시험 편의 값)
local DEFAULT_FAMILY = "Bio" -- 능력치 기본 계열(시험 편의 값)
local GATE_OUTSET = 20 -- 가짜 정문 점이 변 바깥으로 나가는 거리(시험 편의 값)
local EPSILON = 1e-9

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isInstance(value)
	return MapWorld.typeof(value) == "Instance"
end

----------------------------------------------------------------------
-- 순수 도우미: 가짜 기지(3a BaseLayout.Base 모양)
----------------------------------------------------------------------

-- 기지 로컬 오프셋(오른쪽 ox, 아래(+Z) oz)을 yaw(라디안) 만큼 돌린 월드 수평 변위. CFrame.Angles(0, yaw, 0) 회전과 같다.
function BaseWorld.rotate(yaw, ox, oz)
	local sin, cos = math.sin(yaw), math.cos(yaw)
	return ox * cos + oz * sin, -ox * sin + oz * cos
end

-- "<BaseId>/<이름>" → 이름(MapBuildPlan 의 stripBasePrefix 와 같다)
function BaseWorld.localName(baseId, id)
	local prefix = baseId .. "/"
	if string.sub(id, 1, #prefix) == prefix then
		return string.sub(id, #prefix + 1)
	end
	return id
end

-- 구조물 레코드(얼림). id 는 계획 전체에서 유일한 "<BaseId>/<이름>". 크기는 회전 전 로컬(w = 로컬 X, d = 로컬 Z, h = 높이).
function BaseWorld.structure(id, kind, x, z, yaw, w, d, h, maxHp)
	return table.freeze({
		Id = id,
		Kind = kind,
		Center = table.freeze({ x = x, z = z }),
		Yaw = yaw or 0,
		Size = table.freeze({ w = w, d = d, h = h }),
		MaxHp = maxHp,
	})
end

-- 방공 자리 레코드(얼림)
function BaseWorld.slot(id, x, z, yaw)
	return table.freeze({
		Id = id,
		Center = table.freeze({ x = x, z = z }),
		Yaw = yaw or 0,
	})
end

-- 구조물 목록의 MaxHp 합
function BaseWorld.totalMaxHp(structures)
	local sum = 0
	for _, structure in structures do
		sum += structure.MaxHp
	end
	return sum
end

-- 기지 레코드(얼림). specs = { { Id(로컬 이름), Kind, X, Z, W, D, H, Hp } ... }(기지 로컬 오프셋, 기지 Yaw 로 돌려 월드에 놓는다),
-- slotOffsets = { { X, Z } ... }(방공 자리, 로컬). extra = { SummonPads?, ShipSpawns?, Footprint = { w, d }?, GateOutset? }
function BaseWorld.base(id, kind, x, z, yawDegrees, specs, slotOffsets, extra)
	extra = extra or {}
	local yaw = math.rad(yawDegrees or 0)
	local structures = {}
	for _, spec in specs do
		local dx, dz = BaseWorld.rotate(yaw, spec.X, spec.Z)
		table.insert(
			structures,
			BaseWorld.structure(
				id .. "/" .. spec.Id,
				spec.Kind,
				x + dx,
				z + dz,
				yawDegrees or 0,
				spec.W,
				spec.D,
				spec.H,
				spec.Hp
			)
		)
	end
	local slots = {}
	for index, offset in slotOffsets or {} do
		local dx, dz = BaseWorld.rotate(yaw, offset.X, offset.Z)
		table.insert(slots, BaseWorld.slot(id .. "/AA" .. index, x + dx, z + dz, yawDegrees or 0))
	end
	local footprint = extra.Footprint or { w = 420, d = 360 }
	local gx, gz = BaseWorld.rotate(yaw, 0, footprint.d / 2 + (extra.GateOutset or GATE_OUTSET))
	return table.freeze({
		Id = id,
		Kind = kind,
		Center = table.freeze({ x = x, z = z }),
		Yaw = yawDegrees or 0,
		Footprint = table.freeze({ w = footprint.w, d = footprint.d }),
		Structures = table.freeze(structures),
		SpawnPads = table.freeze({}),
		SummonPads = table.freeze(table.clone(extra.SummonPads or {})),
		ShipSpawns = table.freeze(table.clone(extra.ShipSpawns or {})),
		AntiAirSlots = table.freeze(slots),
		Gate = table.freeze({ x = x + gx, z = z + gz, Yaw = ((yawDegrees or 0) + 180) % 360 }),
		TotalMaxHp = BaseWorld.totalMaxHp(structures),
	})
end

-- 기본 시험 기지 셋(좌표는 시험용. 서로 멀리 떨어져 한 기지의 포탑이 다른 기지에 닿지 않는다. 구조물 크기·HP 는 Config.Map.BaseKinds 와 같은 임시값)
function BaseWorld.defaultBases()
	local ground = BaseWorld.base(BaseWorld.IDS.Ground, "Ground", 1000, 1000, 0, {
		{ Id = "Hq", Kind = "Hq", X = 0, Z = 0, W = 40, D = 40, H = 16, Hp = 4000 },
		{ Id = "BarracksA", Kind = "Barracks", X = -110, Z = -80, W = 50, D = 24, H = 10, Hp = 2000 },
		{ Id = "BarracksB", Kind = "Barracks", X = 110, Z = -80, W = 50, D = 24, H = 10, Hp = 2000 },
		{ Id = "Garage", Kind = "Garage", X = -110, Z = 70, W = 60, D = 36, H = 12, Hp = 2500 },
		{ Id = "Depot", Kind = "Depot", X = 110, Z = 70, W = 44, D = 36, H = 12, Hp = 1800 },
	}, {
		{ X = -190, Z = -150 },
		{ X = 190, Z = -150 },
		{ X = -190, Z = 150 },
		{ X = 190, Z = 150 },
	}, {
		SummonPads = {
			VehicleWorld.pad(BaseWorld.IDS.Ground .. "/SM01", "Ground", 830, 1020, 0),
			VehicleWorld.pad(BaseWorld.IDS.Ground .. "/SM02", "Ground", 830, 1070, 0),
			VehicleWorld.pad(BaseWorld.IDS.Ground .. "/SM03", "Ground", 1170, 1020, 0),
		},
	})
	local air = BaseWorld.base(BaseWorld.IDS.Air, "Air", -3000, 1000, 0, {
		{ Id = "Runway", Kind = "Runway", X = 0, Z = 120, W = 1200, D = 60, H = 2, Hp = 3000 },
		{ Id = "HangarA", Kind = "Hangar", X = -250, Z = -120, W = 120, D = 60, H = 24, Hp = 3500 },
		{ Id = "HangarB", Kind = "Hangar", X = 250, Z = -120, W = 120, D = 60, H = 24, Hp = 3500 },
		{ Id = "Tower", Kind = "Tower", X = 0, Z = -120, W = 24, D = 24, H = 40, Hp = 2500 },
		{ Id = "Hq", Kind = "Hq", X = -520, Z = -100, W = 40, D = 40, H = 16, Hp = 4000 },
		{ Id = "Depot", Kind = "Depot", X = 520, Z = -100, W = 44, D = 36, H = 12, Hp = 1800 },
	}, {
		{ X = -600, Z = -180 },
		{ X = 600, Z = -180 },
		{ X = -600, Z = 180 },
		{ X = 600, Z = 180 },
		{ X = 0, Z = -190 },
		{ X = 0, Z = 190 },
	}, {
		Footprint = { w = 1300, d = 420 },
		SummonPads = {
			VehicleWorld.pad(BaseWorld.IDS.Air .. "/SM01", "Air", -3150, 1040, 0),
			VehicleWorld.pad(BaseWorld.IDS.Air .. "/SM02", "Air", -3050, 1040, 0),
			VehicleWorld.pad(BaseWorld.IDS.Air .. "/SM03", "Ground", -3430, 960, 0),
		},
	})
	local naval = BaseWorld.base(BaseWorld.IDS.Naval, "Naval", 1000, 4000, 0, {
		{ Id = "Hq", Kind = "Hq", X = -60, Z = 0, W = 40, D = 40, H = 16, Hp = 4000 },
		{ Id = "Barracks", Kind = "Barracks", X = -120, Z = -90, W = 50, D = 24, H = 10, Hp = 2000 },
		{ Id = "Depot", Kind = "Depot", X = -120, Z = 90, W = 44, D = 36, H = 12, Hp = 1800 },
		{ Id = "Garage", Kind = "Garage", X = 40, Z = -100, W = 60, D = 36, H = 12, Hp = 2500 },
		{ Id = "Pier", Kind = "Pier", X = 250, Z = 0, W = 200, D = 28, H = 2, Hp = 2500 },
	}, {
		{ X = -190, Z = -150 },
		{ X = -190, Z = 150 },
		{ X = 100, Z = -150 },
		{ X = 100, Z = 150 },
	}, {
		SummonPads = {
			VehicleWorld.pad(BaseWorld.IDS.Naval .. "/SM01", "Ground", 830, 4020, 0),
			VehicleWorld.pad(BaseWorld.IDS.Naval .. "/SM02", "Ground", 830, 4070, 0),
		},
	})
	return { ground, air, naval }
end

-- opts.base 에서 opts.projectile 옵션을 만든다(opts.projectile 을 안 줬을 때). 6b 옵션(fakes·fakeRelation·diedMode·skipDefaultVehicles·randomSequence)은 그대로 넘기고,
-- vehicle 옵션은 복사해서 bases 를 안 줬으면(plan = false 가 아니면) baseOpts.bases(없으면 defaultBases())를 채운다.
function BaseWorld.projectileOptions(baseOpts)
	local out = {}
	for _, key in { "fakes", "fakeRelation", "diedMode", "skipDefaultVehicles", "randomSequence" } do
		out[key] = baseOpts[key]
	end
	local vehicle = table.clone(type(baseOpts.vehicle) == "table" and baseOpts.vehicle or {})
	if vehicle.plan ~= false and vehicle.bases == nil then
		vehicle.bases = baseOpts.bases or BaseWorld.defaultBases()
	end
	out.vehicle = vehicle
	return out
end

----------------------------------------------------------------------
-- 가짜 MapService 의 높이 지형 조회(D-377 2단계). 기지·건물·건설 시험 세계(8·9a·10a·10b)가 모두 이 부품을 거치므로 여기서 한 번 붙인다.
----------------------------------------------------------------------

-- 가짜 MapService 에 getGroundYAt(x, z)·getHeightGrid() 와 setRelief(값)을 붙인다. 이미 붙어 있으면(heightQueries) 그대로 둔다. 기본은 **평지**:
--   getGroundYAt(x, z) = 계획 GroundY(계획이 없으면 Config.Map.GroundY) · getHeightGrid() = nil.
-- setRelief(값): nil = 평지로 · function(x, z) → GroundY 위 높이(studs, 0 이상) · 표 = MapHeight.Grid(진짜 MapHeight.at 으로 질의, getHeightGrid 가 그 표를 준다).
-- 이미 가짜에 getGroundYAt 가 있었다면(다른 부품이 붙였다면) 기복이 없을 때는 그것을 그대로 쓴다.
function BaseWorld.ensureHeightQueries(world, mapFake)
	if mapFake.heightQueries == true then
		return
	end
	mapFake.heightQueries = true
	local innerAt, innerGrid = mapFake.getGroundYAt, mapFake.getHeightGrid
	local relief = nil

	local function flatY()
		if mapFake.plan ~= nil then
			return mapFake.plan.GroundY
		end
		return world.Config.Map.GroundY
	end

	function mapFake.getGroundYAt(x, z)
		if type(relief) == "function" then
			return flatY() + relief(x, z)
		elseif type(relief) == "table" then
			return flatY() + MapHeight.at(relief, x, z)
		elseif innerAt ~= nil then
			return innerAt(x, z)
		end
		return flatY()
	end

	function mapFake.getHeightGrid()
		if type(relief) == "table" then
			return relief
		elseif innerGrid ~= nil then
			return innerGrid()
		end
		return nil
	end

	function mapFake.setRelief(value)
		if value ~= nil and type(value) ~= "function" and type(value) ~= "table" then
			error("setRelief: nil·함수(x, z)·MapHeight 격자 표 중 하나여야 한다", 2)
		end
		relief = value
	end
end

----------------------------------------------------------------------
-- 서버 가짜 서비스 확장(ServiceWorld 가 world.fakes 를 만든 직후, 서비스를 읽기 전에 부른다)
----------------------------------------------------------------------
function BaseWorld.extendFakes(world, fakes, baseOpts)
	local mapFake = fakes.MapService
	if mapFake == nil then
		error(
			"opts.base: 가짜 MapService 가 필요하다(opts.base.fakes 또는 하위 부품의 가짜 목록에 MapService 를 넣는다)",
			3
		)
	end
	if mapFake.plan == nil then
		error(
			"opts.base: 가짜 MapService 에 계획이 없다(opts.base.vehicle.plan = false 와는 함께 못 쓴다)",
			3
		)
	end

	-- 높이 지형 조회(기본 평지). opts.base.relief(함수·격자)를 주면 처음부터 그 지형이다(구조물·패드 인스턴스가 그 높이에 만들어진다)
	BaseWorld.ensureHeightQueries(world, mapFake)
	if baseOpts.relief ~= nil then
		mapFake.setRelief(baseOpts.relief)
	end
	-- world.setRelief(값) = 가짜 지형을 바꾸고 기지 구조물·방공 패드(와 9a 건물 프록시) 인스턴스를 그 높이로 다시 만든다. 서비스가 Start 하기 전에 부른다(서비스는 Start/Ready 때 인스턴스를 읽는다).
	-- world.mapGroundYAt(x, z) = 가짜 MapService.getGroundYAt.
	function world.setRelief(value)
		mapFake.setRelief(value)
		if world.installBases ~= nil then
			world.installBases()
		end
		if world.installBuildings ~= nil then
			world.installBuildings()
		end
	end
	function world.mapGroundYAt(x, z)
		return mapFake.getGroundYAt(x, z)
	end

	-- 계획이 바뀔 때마다 새 Hash(BaseService.build 가 같은 계획이면 건너뛸 수 있게 계획 단위로 구별된다)
	local hashCount = 0
	local function rehash()
		hashCount += 1
		local plan = table.clone(mapFake.plan)
		plan.Hash = "BaseWorld:" .. hashCount
		mapFake.plan = table.freeze(plan)
	end
	rehash()
	for _, name in { "setBases", "setSummonPads", "setVehicleSpawns" } do
		local inner = mapFake[name]
		if inner ~= nil then
			mapFake[name] = function(...)
				inner(...)
				rehash()
			end
		end
	end
	world.rehashPlan = rehash

	if baseOpts.fakeMonster == false then
		return
	end

	-- 가짜 MonsterService: Attacked·isMonster·getStats·getMonsterId·getCounters
	local fake = {
		Name = "MonsterService",
		Priority = 70,
		Selected = world.newSignal(),
		Spawned = world.newSignal(),
		Attacked = world.newSignal(),
		stats = {}, -- 플레이어 → 능력치 표
		monsterIds = {}, -- 플레이어 → 괴수 ID
	}
	function fake.isMonster(instance)
		if not isInstance(instance) or not instance:IsA("Model") then
			return false
		end
		return world.CollectionService:HasTag(instance, "Monster") -- Names.Tag.Monster
	end
	function fake.getStats(player)
		local stats = fake.stats[player]
		if stats == nil then
			return nil
		end
		return table.clone(stats)
	end
	function fake.getMonsterId(player)
		if fake.stats[player] == nil then
			return nil
		end
		return fake.monsterIds[player]
	end
	function fake.getCounters()
		return { Attacks = 0, Rejected = {} }
	end
	fakes.MonsterService = fake
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.base 일 때 하위 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다)
----------------------------------------------------------------------
function BaseWorld.installServer(world, baseOpts)
	world.baseOpts = baseOpts
	if world.addMonster == nil or world.addTarget == nil or world.fired == nil then
		error(
			"opts.base: 6b 투사체 부품(→ 괴수·전투)이 필요하다(opts.projectile = false 와는 함께 못 쓴다)",
			3
		)
	end

	-- 모듈은 여기서 미리 읽어 둔다(처음 읽는 require 는 yield 하는데 서버 콜백 안에서 불리는 훅이 있다)
	local Names = world.load("Shared/Names")
	local AssetsMap = world.load("Shared/Assets/Map")
	local padHeight = AssetsMap.MapPad_AntiAir.Size[2]
	local padSizeX, padSizeZ = AssetsMap.MapPad_AntiAir.Size[1], AssetsMap.MapPad_AntiAir.Size[3]

	local state = { structures = {}, pads = {}, folders = {}, monsters = {}, shots = {}, damage = {} }
	world.baseState = state

	local function plan()
		local map = world.fakes ~= nil and world.fakes.MapService or nil
		if map == nil or map.plan == nil then
			error("가짜 MapService 계획이 없다", 3)
		end
		return map.plan
	end

	----- 기지 인스턴스 -----
	local function ensureFolder(parent, name)
		local found = parent:FindFirstChild(name)
		if found == nil then
			found = world.newInstance("Folder", name)
			found.Parent = parent
		end
		return found
	end

	local function tagged(part, tag)
		world.CollectionService:AddTag(part, tag)
	end

	local function newPart(name, size, center, yawDegrees, anchoredCollide)
		local part = world.newInstance("Part", name)
		part.Size = size
		part.CFrame = CFrame.new(center.X, center.Y, center.Z) * CFrame.Angles(0, math.rad(yawDegrees), 0)
		part.Anchored = true
		part.CanCollide = anchoredCollide
		part.CanQuery = baseOpts.queryable ~= false
		return part
	end

	-- (목록을 주면 가짜 계획의 Bases 를 바꾸고) 기지 폴더를 비우고 다시 만든다
	function world.installBases(bases)
		local mapFake = world.fakes ~= nil and world.fakes.MapService or nil
		if bases ~= nil then
			if mapFake == nil or type(mapFake.setBases) ~= "function" then
				error("world.installBases: 가짜 MapService.setBases 가 없다", 2)
			end
			mapFake.setBases(bases)
		end
		local current = plan()
		-- 구조물·패드는 자기 자리의 지면 높이 위에 선다(진짜 MapBuildPlan: GroundY + 높이(중심) + h/2). 기본은 평지라 GroundY.
		local function groundAt(x, z)
			return mapFake ~= nil and mapFake.getGroundYAt(x, z) or current.GroundY
		end
		local map = ensureFolder(world.workspace, Names.Folder.Map)
		local basesFolder = ensureFolder(map, Names.Folder.MapBases)
		basesFolder:ClearAllChildren()
		state.structures, state.pads, state.folders = {}, {}, {}
		for _, base in current.Bases do
			local folder = world.newInstance("Folder", base.Id)
			for _, structure in base.Structures or {} do
				local size = Vector3.new(structure.Size.w, structure.Size.h, structure.Size.d)
				local center = Vector3.new(
					structure.Center.x,
					groundAt(structure.Center.x, structure.Center.z) + structure.Size.h / 2,
					structure.Center.z
				)
				local part = newPart(BaseWorld.localName(base.Id, structure.Id), size, center, structure.Yaw, true)
				part:SetAttribute(Names.Attr.BaseId, base.Id)
				part:SetAttribute(Names.Attr.StructureId, structure.Id)
				tagged(part, Names.Tag.BaseStructure)
				part.Parent = folder
				state.structures[structure.Id] = part
			end
			for _, slot in base.AntiAirSlots or {} do
				local size = Vector3.new(padSizeX, padHeight, padSizeZ)
				local center =
					Vector3.new(slot.Center.x, groundAt(slot.Center.x, slot.Center.z) + padHeight / 2, slot.Center.z)
				local part = newPart(BaseWorld.localName(base.Id, slot.Id), size, center, slot.Yaw, true)
				part:SetAttribute(Names.Attr.BaseId, base.Id)
				part:SetAttribute(Names.Attr.PadId, slot.Id)
				tagged(part, Names.Tag.BasePad)
				part.Parent = folder
				state.pads[slot.Id] = part
			end
			folder.Parent = basesFolder
			state.folders[base.Id] = folder
		end
	end

	function world.regenerateMap(bases)
		world.installBases(bases)
		world.fakes.MapService.setReady(true)
	end

	local function need(map, key, label)
		local found = map[key]
		if found == nil then
			error(string.format("%s 가 없다: %s", label, tostring(key)), 3)
		end
		return found
	end

	function world.baseFolder(baseId)
		return need(state.folders, baseId, "기지 폴더")
	end

	function world.structurePart(structureId)
		return need(state.structures, structureId, "구조물 파트")
	end

	function world.padPart(padId)
		return need(state.pads, padId, "방공 패드 파트")
	end

	function world.structureCenter(structureId)
		return world.structurePart(structureId).CFrame.Position
	end

	function world.padTop(padId)
		local pad = world.padPart(padId)
		local position = pad.CFrame.Position
		return Vector3.new(position.X, position.Y + padHeight / 2, position.Z)
	end

	----- 시계 -----
	local function repeatStep(count, interval)
		count = count or 1
		if type(count) ~= "number" or count ~= count or count < 0 or count % 1 ~= 0 then
			error("횟수는 0 이상의 정수여야 한다", 3)
		end
		for _ = 1, count do
			world.step(interval, interval)
		end
	end

	function world.stepBase(count)
		repeatStep(count, world.Config.Base.CheckInterval)
	end

	function world.stepAntiAir(count)
		repeatStep(count, world.Config.AntiAir.TickInterval)
	end

	function world.fastForward(seconds, tick)
		if not isFinite(seconds) or seconds < 0 then
			error("world.fastForward: 시간은 0 이상의 유한한 숫자여야 한다", 2)
		end
		world.step(seconds, tick or world.Config.Base.CheckInterval)
	end

	----- 읽기 -----
	function world.structureHp(structureId)
		local service = world.Services ~= nil and world.Services.BaseService or nil
		if service == nil or type(service.getStructureHp) ~= "function" then
			return nil
		end
		return service.getStructureHp(structureId)
	end

	function world.baseFolderAttrs(baseId)
		return table.clone(world.baseFolder(baseId):GetAttributes())
	end

	function world.structureAttr(structureId, name)
		return world.structurePart(structureId):GetAttribute(name)
	end

	function world.statusEvents()
		local out = {}
		for _, send in world.fired(REMOTE_STATUS) do
			table.insert(out, {
				Index = #out + 1,
				Players = send.Recipients,
				Payload = send.Payload,
				Time = send.Time,
				Factions = send.Factions,
			})
		end
		return out
	end

	function world.clearStatusEvents()
		world.clearFired()
	end

	function world.shots()
		return table.clone(state.shots)
	end

	function world.clearShots()
		table.clear(state.shots)
	end

	function world.damageLog()
		return table.clone(state.damage)
	end

	function world.clearDamageLog()
		table.clear(state.damage)
	end

	----- 가짜 괴수 -----
	local previousAddMonster = world.addMonster
	local monsterCount = 0

	local function monsterRoot(model)
		return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	end

	local function fakeMonsterService()
		return world.fakes ~= nil and world.fakes.MonsterService or nil
	end

	local function defaultStats(monsterId, attackDamage)
		local config = world.Config.Monster
		local family = DEFAULT_FAMILY
		local dataModule = world.load("Shared/Data/Unlocks/Monsters")
		if dataModule[monsterId] ~= nil and dataModule[monsterId].Family ~= nil then
			family = dataModule[monsterId].Family
		end
		local familyRow = config.Family[family] or config.Family[DEFAULT_FAMILY]
		return {
			MaxHealth = familyRow.MaxHealth,
			WalkSpeed = familyRow.WalkSpeed,
			RegenPerSecond = familyRow.RegenPerSecond,
			DetectionRange = familyRow.DetectionRange,
			AttackDamage = attackDamage or familyRow.AttackDamage,
			AttackRate = 1,
			AttackCooldown = familyRow.AttackCooldown,
			AttackRange = config.Melee.Range,
			JumpPower = config.Body.JumpPower,
		}
	end

	function world.addMonster(first, second)
		if isInstance(first) or type(first) ~= "table" then
			return previousAddMonster(first, second)
		end
		local spec = first
		monsterCount += 1
		local monsterId = spec.MonsterId
		local player = spec.Player
		if player == nil then
			player = world.addPlayer(spec.Name or ("BaseMonster" .. monsterCount))
			if world.Services ~= nil and world.Services.FactionService ~= nil then
				pcall(world.select, player, Names.Faction.Monster)
			else
				player:SetAttribute(Names.Attr.Faction, Names.Faction.Monster)
			end
		end
		local position = spec.Position or Vector3.new(0, plan().GroundY + DEFAULT_GRID_MONSTER_RISE, 0)
		local model, humanoid = previousAddMonster(player, {
			monsterId = monsterId,
			position = position,
			health = spec.Health,
		})
		if spec.Velocity ~= nil then
			world.setVelocity(model, spec.Velocity)
		end
		local fake = fakeMonsterService()
		if fake ~= nil then
			fake.monsterIds[player] = model:GetAttribute(Names.Attr.MonsterId) or monsterId
			fake.stats[player] = defaultStats(fake.monsterIds[player], spec.AttackDamage)
		end
		state.monsters[model] = player
		return model, humanoid, player
	end

	function world.monsterPlayer(model)
		local player = state.monsters[model]
		if player == nil then
			error("world.monsterPlayer: world.addMonster({...}) 로 만든 괴수가 아니다", 2)
		end
		return player
	end

	local function resolvePlayer(target, label)
		if isInstance(target) then
			if target:IsA("Model") then
				local player = state.monsters[target]
				if player ~= nil then
					return player, target
				end
				error(label .. ": world.addMonster({...}) 로 만든 괴수 Model 이 아니다", 3)
			end
			local character = target.Character
			return target, character
		end
		error(label .. ": 괴수 Model 또는 플레이어여야 한다", 3)
	end

	function world.setMonsterStats(target, stats)
		local fake = fakeMonsterService()
		if fake == nil then
			error("world.setMonsterStats: 가짜 MonsterService 가 없다(opts.base.fakeMonster = false)", 2)
		end
		local player = resolvePlayer(target, "world.setMonsterStats")
		if stats == nil then
			fake.stats[player] = nil
			return
		end
		local merged = fake.stats[player] or defaultStats(fake.monsterIds[player], nil)
		for key, value in stats do
			merged[key] = value
		end
		fake.stats[player] = merged
	end

	function world.monsterAttack(target, o)
		o = o or {}
		local fake = fakeMonsterService()
		if fake == nil then
			error("world.monsterAttack: 가짜 MonsterService 가 없다(opts.base.fakeMonster = false)", 2)
		end
		local player, model = resolvePlayer(target, "world.monsterAttack")
		if o.AttackDamage ~= nil then
			world.setMonsterStats(player, { AttackDamage = o.AttackDamage })
		end
		local stats = fake.stats[player]
		local config = world.Config.Monster.Melee
		local origin = o.Origin
		if origin == nil then
			local root = model ~= nil and monsterRoot(model) or nil
			if root == nil then
				error("world.monsterAttack: Origin 을 주거나 몸이 있는 괴수여야 한다", 2)
			end
			origin = root.CFrame.Position
		end
		local direction = o.Direction or Vector3.new(0, 0, -1)
		local length = math.sqrt(direction.X * direction.X + direction.Z * direction.Z)
		if length < EPSILON then
			error("world.monsterAttack: 방향의 수평 성분이 0 이다", 2)
		end
		local flat = Vector3.new(direction.X / length, 0, direction.Z / length)
		local range = o.Range or (stats ~= nil and stats.AttackRange) or config.Range
		local info = {
			MonsterId = o.MonsterId or fake.monsterIds[player] or "Bio_Land_T1",
			AngleDegrees = o.AngleDegrees or config.AngleDegrees,
			VerticalReach = o.VerticalReach or config.VerticalReach,
			Hits = {},
		}
		fake.Attacked:Fire(player, origin, flat, range, info)
		world.flush()
		return { Player = player, Origin = origin, Direction = flat, Range = range, Info = info }
	end
end

----------------------------------------------------------------------
-- 서버: 서비스를 올린 뒤(world.Services 가 채워진 뒤, ctx 를 만들기 전) 부른다.
-- ProjectileService.spawn 을 감싸 호출 기록을 남기고(결과는 그대로), CombatService.Damaged 를 구독한다.
----------------------------------------------------------------------
function BaseWorld.attachServices(world, _baseOpts)
	local state = world.baseState
	local projectile = world.Services.ProjectileService
	if projectile ~= nil and type(projectile.spawn) == "function" then
		local inner = projectile.spawn
		projectile.spawn = function(request, ...)
			local result = table.pack(inner(request, ...))
			local record = {}
			if type(request) == "table" then
				for key, value in request do
					record[key] = value
				end
			end
			record.Index = #state.shots + 1
			record.Time = world.serverTime
			record.Request = request
			record.Id = result[1]
			record.Code = result[2]
			table.insert(state.shots, record)
			return table.unpack(result, 1, result.n)
		end
	end
	local combat = world.Services.CombatService
	if combat ~= nil and type(combat.Damaged) == "table" and type(combat.Damaged.Connect) == "function" then
		combat.Damaged:Connect(function(attacker, victim, amount, effective, kind, info)
			table.insert(state.damage, {
				Index = #state.damage + 1,
				Time = world.serverTime,
				Attacker = attacker,
				Victim = victim,
				Amount = amount,
				Effective = effective,
				Kind = kind,
				Info = info,
			})
		end)
	end
end

----------------------------------------------------------------------
-- 서버: world 가 다 만들어진 뒤 부른다. 가짜 기지 인스턴스를 만든다.
----------------------------------------------------------------------
function BaseWorld.finish(world, _baseOpts)
	world.installBases()
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.base 일 때 하위 부품 설치 직후 한 번 부른다).
-- hooks = { newInstance, flush, workspace, services, Enum, isDestroyed(instance), loadShared(name) }
----------------------------------------------------------------------
function BaseWorld.installClient(world, baseOpts, hooks)
	world.baseOpts = baseOpts
	local function names()
		return hooks.loadShared("Names")
	end

	function world.baseStatusPayload(o)
		o = o or {}
		return {
			BaseId = o.BaseId or BaseWorld.IDS.Ground,
			Event = o.Event or "HalfDestroyed",
			RebuildAt = o.RebuildAt or 0,
			ServerTime = o.ServerTime or world.serverTime(),
		}
	end

	-- Base.StatusChanged 수신(컨트롤러가 아직 구독하지 않았으면 시험 오류)
	function world.fireBaseStatus(payload)
		world.fire(REMOTE_STATUS, payload)
	end

	-- 가짜 Workspace.Map.Bases.<BaseId> 폴더를 (없으면 만들고) attrs(Attribute 이름 → 값)를 쓴 뒤 같은 프레임 갱신까지 처리한다
	function world.setBaseFolder(baseId, attrs)
		local Names = names()
		local function ensure(parent, name)
			local found = parent:FindFirstChild(name)
			if found == nil then
				found = hooks.newInstance("Folder")
				found.Name = name
				found.Parent = parent
			end
			return found
		end
		local map = ensure(hooks.workspace, Names.Folder.Map)
		local folder = ensure(ensure(map, Names.Folder.MapBases), baseId)
		for name, value in attrs or {} do
			folder:SetAttribute(name, value)
		end
		hooks.flush()
		return folder
	end

	if world.setFaction == nil then
		function world.setFaction(faction)
			world.setAttr(names().Attr.Faction, faction)
		end
	end

	-- 뷰(ScreenGui "BaseToast")에 보이는 줄: TextLabel 을 가진 Frame 마다 한 줄(그려진 순서)
	function world.toastRows(o)
		local includeHidden = o ~= nil and o.includeHidden == true
		local gui = world.playerGui:FindFirstChild(GUI_NAME)
		local rows = {}
		if gui == nil then
			return rows
		end
		for _, frame in gui:GetDescendants() do
			if frame.ClassName == "Frame" then
				local label = frame:FindFirstChildOfClass("TextLabel")
				if label ~= nil and (includeHidden or (frame.Visible ~= false and label.Visible ~= false)) then
					table.insert(rows, {
						Text = label.Text,
						Frame = frame,
						Label = label,
						Position = frame.Position,
						Size = frame.Size,
						BackgroundColor3 = frame.BackgroundColor3,
						BackgroundTransparency = frame.BackgroundTransparency,
						TextTransparency = label.TextTransparency,
					})
				end
			end
		end
		return rows
	end

	function world.stepClient(seconds, tick)
		world.step(seconds, tick)
		world.flush()
	end
end

BaseWorld.MONSTER_FACTION = MONSTER_FACTION
BaseWorld.REMOTE_STATUS = REMOTE_STATUS
BaseWorld.GUI_NAME = GUI_NAME

return BaseWorld
