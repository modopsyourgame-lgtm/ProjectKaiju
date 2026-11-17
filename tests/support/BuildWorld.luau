--!nonstrict
-- 10b단계 민간인 건설·경보 장치 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다.
-- 계약: docs/stages/stage-10b.md §3.7·§3.9·§6·§9·§11(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.build 를 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 서버: 10a 파밍 부품(opts.farm → 9a 건물 파괴 → 8단계 기지 → 6b 투사체 → 6a 차량 → 5b 감지 → 5a 괴수 → 4단계 전투) 위에 얹는다. opts.farm 을 안 주면 build 가 같이 켠다
--       (opts.farm = false 와는 함께 못 쓴다). 집(plan.Buildings)·기지(구조물·Footprint)·스폰 점(plan.Spawn)·지면 Raycast 주입은 그 부품들이 이미 만든다.
-- 클라이언트: 10a 파밍 클라이언트 부품(opts.farm → 6a 차량)을 같이 켠다(opts.farm = false 와는 함께 못 쓴다).
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BuildService" },
--         build = true,   -- 또는 { ground = false | 윗면 y | 표 | 함수 (= opts.farm.ground), fakeClan = false }
--     })
--     world.init(); world.start()
--     local player = world.addBuilder("A")                                    -- 민간인 + 건설 시험 자리(BuildWorld.SITE, 집·기지·스폰 점에서 멀다) 지면 위에 선다
--     local ok, code, id = world.buildPlace(player, "Wall", x, z, yaw)        -- Build.Place (world.invoke 규약: 서버 콜백이 yield 하면 오류). 시험 도우미는 호출을 world.buildCalls() 에 남긴다
--     local ok2, id2 = world.placeAhead(player, "PressurePlate")              -- 플레이어 앞 BuildWorld.AHEAD 만큼에 설치(요청 좌표 = 루트 x, z 에서 -Z 방향)
--     world.buildRemove(player, id)                                           -- Build.Remove
--     world.setClan(player, "ClanA")                                          -- 가짜 클랜(같은 id 끼리 같은 클랜 — 진짜 RelationService.areSameClan 에 훅이 걸린다)
--     world.crossPath(walker, x1, z1, x2, z2)                                 -- (x1, z1) 에 선 채 점검 한 번 → (x2, z2) 로 순간 이동 → 점검 한 번(직전·현재 위치 선분 만들기)
--     world.buildAlarmsTo(player)                                             -- 본인에게 간 Build.Alarm 페이로드 목록(보낸 순서)
-- 더해지는 것(전부 opts.build 일 때만):
--   · 자리·캐릭터: BuildWorld.SITE = { x, z }(시험 편의 값. 집·기지·모든 스폰 점에서 BaseKeepOut/SpawnKeepOut 보다 훨씬 멀다) · world.buildSite(dx?, dz?) = Vector3(그 자리 지면 위 점) ·
--     world.buildRoot(x, z) = Vector3(그 (x, z) 의 서 있는 루트 위치: 지면 + Config.Build.Place.RootToFoot) · world.addBuilder(이름, dx?, dz?) = (플레이어, 캐릭터)(민간인, 살아 있음) ·
--     world.addSoldier(이름, dx?, dz?)(군인) · world.standAt(player, x, z, y?)(루트를 옮긴다, 조용히. y 를 안 주면 지면 높이) · world.rootXZ(player) = (x, z) ·
--     world.crossPath(player, x1, z1, x2, z2, o?) · world.addBuildMonster(x, z, o?) = (모델, Humanoid, 플레이어)(o = { rise, health, monsterId, name, flying = true → Attr MonsterFlying }, 지면 위 rise 높이).
--   · 지면: world.setBuildGround(...) = world.setFarmGround(...)(nil = 기본 평면·false = 주입 끔·윗면 y·{ Y, Normal?, Material? }·function(x, z)) · world.buildGroundY() · FarmWorld.slopeNormal(도)는 그대로 쓴다.
--     높이 지형(D-377 2단계): 가짜 MapService 에는 getGroundYAt(x, z)·getHeightGrid()(기본 평지 = GroundY·nil)가 있다(8단계 BaseWorld.ensureHeightQueries). world.setBuildRelief(함수(x, z) → GroundY 위 높이 | MapHeight 격자 | nil)이
--     그 높이와 지면 Raycast 주입을 같은 지형으로 맞춘다(서비스를 Start 하기 전에). world.buildGroundAt(x, z) = 그 자리의 지면 월드 Y. buildSite·buildRoot·addBuilder·addBuildMonster 가 그 높이를 따른다(기본 평지에서는 전과 같다).
--   · 계획 읽기: world.baseEdge(baseId, gap?, side?) = (x, z)(그 기지 Footprint 직사각형의 바깥 gap 만큼 떨어진 지면 점 — side "East"(로컬 +X, 기본)·"West"·"North"(로컬 -Z)·"South", Yaw 를 돈다) ·
--     world.spawnXZ(faction, index?) = (x, z)(가짜 계획 plan.Spawn[faction][index]) · world.buildingCenter(집Id)(9a). 기지 목록은 world.installBases(BuildWorld.simpleBase(...) 목록) 로 바꾼다.
--   · 가짜 클랜(opts.services 에 진짜 ClanService 가 없을 때만. opts.build.fakeClan = false 로 끈다): world.fakeClan(Name "ClanService", Priority 48, getActiveClanId·getClanId·getOnlineMembers(clanId, activeOnly)(Player 목록)·areSameClan) ·
--     Init 에서 RelationService.setClanResolver(areSameClan) 를 건다 · world.setClan(player, clanId | nil) · world.clanOf(player).
--   · 서비스·읽기: world.buildService() · world.buildCounters() · world.structures(owner Player?)(getStructures — 소유자 UserId 로 거른 목록) · world.buildFolder() = Workspace.PlayerBuilds(없으면 nil) ·
--     world.buildModel(id) = 그 BuildId 의 Model(없으면 nil) · world.buildModels() = PlayerBuilds 의 Model 목록(BuildId 번호순: B2 가 B10 앞) · world.buildGetState(player) = Build.GetState.
--   · 리모트 도우미(world.invoke 를 거친다): world.buildPlace(player, ...)·world.buildRemove(player, ...)·world.buildGetState(player, ...)(인자는 그대로 넘긴다. 잘못된 모양도 시험할 수 있다) ·
--     world.buildCalls(remote?) = 도우미로 부른 기록 { Index, Remote, Player, Args(table.pack), Results(table.pack), Time }(remote 는 "Build.Place" 처럼 정식 이름 또는 "BuildPlace" 키) · world.clearBuildCalls().
--   · 알림 읽기: world.buildAlarmsTo(player) = 본인에게 간 Build.Alarm 페이로드 · world.buildSends() = Build.Alarm 보낸 묶음 전부(world.fired 형식 { Index, Remote, Args, Payload, Recipients, Factions }) ·
--     world.clearBuildSends() = world.clearFired().
--   · 시계: world.stepBuild(횟수?) = Config.Build.Alarm.CheckInterval 만큼씩 횟수(기본 1)번(Heartbeat 한 번 = 경보 점검 한 번) · world.stepBuildTime(초, 걸음?)(걸음 기본 = CheckInterval).
-- 주의: 리모트 호출 제한은 진짜 Net 이 그대로 적용한다(Config.Net.RateLimitOverrides: Build.Place·Build.Remove 2/초·여유 4, Build.GetState 1/초·여유 3 — 서버 시계 기준, 넘으면 응답이 nil).
--   한 시험에서 같은 플레이어가 연달아 여러 번 부르면 world.step(초) 로 시간을 흘려 토큰을 채운다. world.invoke 는 호출이 yield 하면(동기 구간 위반) 오류를 던진다.
-- 흉내 내지 않는 것: 진짜 Raycast 의 지형(지면은 평면 하나와 주입 함수), 캐릭터의 실제 걸음(world.standAt 이 루트를 옮긴다), 소리(서버는 소리를 모른다 — 클라이언트 시험이 본다).
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "BuildController" }, build = true })   -- 모바일: touchOnly = true
--     world.boot()
--     world.addLocalHuman({ faction = "Civilian" })
--     world.fireBuildAlarm(world.buildAlarmPayload({ Kind = "Tripwire", X = 10, Z = -20 }))   -- Build.Alarm 수신
--     world.setBuildPlaceResult(false, "Blocked")                                              -- Build.Place 의 가짜 응답
-- 더해지는 것(전부 opts.build 일 때만. 10a 파밍 클라이언트 부품이 같이 켜진다):
--   · world.buildSnapshot({ Seq?(생략하면 지금까지 보낸 번호 + 1), Counts?, CooldownEndsAt? }) = Build.GetState 스냅샷 표 · world.setBuildSnapshot(표 | 함수 | false(= nil 응답) | nil(= 호출마다 새 자동 스냅샷)).
--   · Net.invokeServer 가짜 응답: Build.GetState(위) · Build.Place 기본 (true, "Ok", "B1") · Build.Remove 기본 (true, "Ok"). world.setBuildPlaceResult(ok, code, id?)·world.setBuildRemoveResult(ok, code).
--     world.server["Build.Place"] 에 직접 넣은 함수가 우선(기존 규약). 호출 기록 = world.requestsTo("Build.Place") 등(기존).
--   · world.buildAlarmPayload({ DeviceId?("B1"), Kind?("PressurePlate"), X?(0), Z?(0), ServerTime?(지금 서버 시각) }) · world.fireBuildAlarm(payload)(컨트롤러가 아직 구독하지 않았으면 시험 오류).
--   · world.addBuildModel({ id?("B1"), kind?("Wall"), owner?(UserId, 기본 내 UserId), position?(Vector3), yaw?(도), hpRatio?(1), parent? }) = 건설물 Model(Body 파트 = Config.Build.Structures 의 Footprint,
--     Attr BuildId·BuildKind·OwnerUserId·BuildHpRatio, Tag.PlayerBuild, Workspace.PlayerBuilds 아래, Body 는 Raycast 표적) · world.removeBuildModel(model).
--   · world.player.UserId 가 비어 있으면 BuildWorld.LOCAL_USER_ID(1001)로 채운다 · world.buildOpts.
-- 흉내 내지 않는 것: 서버의 판정·알림 수신자 거름(서버 시험이 본다), 실제 렌더링·소리 재생.

local MapWorld = require("./MapWorld")
local BaseWorld = require("./BaseWorld")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local BuildWorld = {}

BuildWorld.SITE = table.freeze({ 600, -600 }) -- 건설 시험 자리(x, z, 시험 편의 값. 기본 계획의 집·기지·스폰 점에서 모두 멀다 — buildworld.spec 이 확인한다)
BuildWorld.AHEAD = 6 -- placeAhead 기본 거리(studs, 시험 편의 값. Config.Build.Place.MaxDistance 안)
BuildWorld.MONSTER_RISE = 15 -- addBuildMonster 기본 높이(지면 위 studs, 시험 편의 값. BaseWorld addMonster 기본과 같다)
BuildWorld.SIMPLE_BASE_SIZE = table.freeze({ 100, 80 }) -- simpleBase 기본 Footprint(w, d, 시험 편의 값)
BuildWorld.EDGE_GAP = 10 -- baseEdge 기본 간격(studs, 시험 편의 값)
BuildWorld.LOCAL_USER_ID = 1001 -- 클라이언트 내 Player.UserId 기본값(가짜 Player 에 없을 때만 채운다. 시험 편의 값)

local REMOTE_GET_STATE = "Build.GetState" -- Names.Remote.BuildGetState (일치는 buildworld.spec 이 본다)
local REMOTE_PLACE = "Build.Place" -- Names.Remote.BuildPlace
local REMOTE_REMOVE = "Build.Remove" -- Names.Remote.BuildRemove
local REMOTE_ALARM = "Build.Alarm" -- Names.Remote.BuildAlarm
local DEFAULT_ALARM_KIND = "PressurePlate" -- Names.BuildKind.PressurePlate
local DEFAULT_BUILD_KIND = "Wall" -- Names.BuildKind.Wall
local DEFAULT_BUILD_ID = "B1" -- 가짜 건설물·설치 응답 기본 Id(계약: "B"..번호)
local BODY_NAME = "Body" -- Assets/Build 모델의 몸통 파트 이름
local EDGE_SIDES = table.freeze({
	East = table.freeze({ 1, 0 }),
	West = table.freeze({ -1, 0 }),
	North = table.freeze({ 0, -1 }),
	South = table.freeze({ 0, 1 }),
})

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

----------------------------------------------------------------------
-- 순수 도우미
----------------------------------------------------------------------

-- 건설 시험용 단순 기지(3a BaseLayout.Base 모양, 구조물·방공 자리 없음). o = { kind("Ground"), yaw(도, 0), w, d(Footprint) }.
function BuildWorld.simpleBase(id, x, z, o)
	o = o or {}
	local size = BuildWorld.SIMPLE_BASE_SIZE
	return BaseWorld.base(id, o.kind or "Ground", x, z, o.yaw or 0, {}, nil, {
		Footprint = { w = o.w or size[1], d = o.d or size[2] },
	})
end

-- 기지 Footprint 직사각형의 side 변 바깥 gap 만큼 떨어진 수평 점(x, z). base = 계획의 기지 레코드(Center·Yaw·Footprint).
function BuildWorld.edgePoint(base, gap, side)
	local direction = EDGE_SIDES[side or "East"]
	if direction == nil then
		error("BuildWorld.edgePoint: side 는 East·West·North·South 중 하나여야 한다: " .. tostring(side), 2)
	end
	local footprint = base.Footprint
	if footprint == nil or not isFinite(gap) then
		error("BuildWorld.edgePoint: Footprint 가 있는 기지와 유한한 gap 이 필요하다", 2)
	end
	local localX = direction[1] * (footprint.w / 2 + gap)
	local localZ = direction[2] * (footprint.d / 2 + gap)
	local dx, dz = BaseWorld.rotate(math.rad(base.Yaw or 0), localX, localZ)
	return base.Center.x + dx, base.Center.z + dz
end

-- Build.GetState 스냅샷 표(클라이언트가 받는 모양). o = { Seq, Counts, CooldownEndsAt }. Seq 를 생략하면 1.
function BuildWorld.snapshot(o)
	o = o or {}
	return {
		Seq = o.Seq or 1,
		Counts = o.Counts ~= nil and table.clone(o.Counts) or {},
		CooldownEndsAt = o.CooldownEndsAt or 0,
	}
end

-- Build.Alarm 페이로드 { DeviceId, Kind, X, Z, ServerTime }. serverTime = 기본 ServerTime(호출자가 정한다, 없으면 0)
function BuildWorld.alarmPayload(o, serverTime)
	o = o or {}
	return {
		DeviceId = o.DeviceId or DEFAULT_BUILD_ID,
		Kind = o.Kind or DEFAULT_ALARM_KIND,
		X = o.X or 0,
		Z = o.Z or 0,
		ServerTime = o.ServerTime or serverTime or 0,
	}
end

-- 가짜 ClanService(진짜 RelationService 에 같은 클랜 훅을 건다). world = ServiceWorld 의 world
function BuildWorld.newClanService(world)
	local clans = setmetatable({}, { __mode = "k" }) -- Player → clanId
	local fake = { Name = "ClanService", Priority = 48, clans = clans }

	function fake.getActiveClanId(player)
		return clans[player]
	end

	function fake.getClanId(player, _faction)
		return clans[player]
	end

	-- 접속 중인 그 클랜의 Player 목록(접속 순서). 진짜 ClanService.getOnlineMembers 와 같은 모양(activeOnly 는 무시 — 가짜는 클랜을 하나만 가진다)
	function fake.getOnlineMembers(clanId, _activeOnly)
		local out = {}
		if clanId == nil then
			return out
		end
		for _, player in world.Players:GetPlayers() do
			if clans[player] == clanId then
				table.insert(out, player)
			end
		end
		return out
	end

	function fake.areSameClan(a, b)
		local clanA = clans[a]
		return clanA ~= nil and clanA == clans[b]
	end

	function fake.setClan(player, clanId)
		clans[player] = clanId
	end

	function fake.Init(ctx)
		local relation = ctx.Services ~= nil and ctx.Services.RelationService or nil
		if relation ~= nil and type(relation.setClanResolver) == "function" then
			relation.setClanResolver(fake.areSameClan)
		end
	end

	return fake
end

----------------------------------------------------------------------
-- 서버 가짜 서비스 확장(ServiceWorld 가 world.fakes 를 만든 직후, 서비스를 읽기 전에 부른다). listed = opts.services 에 올라 있는 서비스 집합
----------------------------------------------------------------------
function BuildWorld.extendFakes(world, fakes, buildOpts, listed)
	if fakes.MapService == nil or fakes.MapService.plan == nil then
		error("opts.build: 계획이 있는 가짜 MapService 가 필요하다(10a 파밍 부품과 함께 켠다)", 3)
	end
	if buildOpts.fakeClan ~= false and not listed.ClanService and fakes.ClanService == nil then
		fakes.ClanService = BuildWorld.newClanService(world)
		world.fakeClan = fakes.ClanService
	end
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.build 일 때 10a 파밍 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다)
----------------------------------------------------------------------
function BuildWorld.installServer(world, buildOpts)
	world.buildOpts = buildOpts
	if world.setFarmGround == nil or world.farmGroundY == nil or world.addCivilian == nil then
		error(
			"opts.build: 10a 파밍 부품(→ 9a 건물 파괴 → 8단계 기지)이 필요하다(opts.farm = false 와는 함께 못 쓴다)",
			3
		)
	end
	if buildOpts.ground ~= nil and world.farmOpts ~= nil and world.farmOpts.ground == nil then
		world.setFarmGround(buildOpts.ground)
	end

	-- 모듈은 여기서 미리 읽어 둔다(처음 읽는 require 는 yield 하는데 서버 콜백 안에서 불리는 훅이 있다)
	local Names = world.load("Shared/Names")
	world.load("Shared/Assets/Build")
	world.load("Shared/Data/BuildKinds")

	local calls = {}

	local function config()
		return world.Config.Build
	end

	local function resolve(remote)
		if remote ~= nil and world.resolveRemoteName ~= nil then
			return world.resolveRemoteName(remote)
		end
		return remote
	end

	-- 도우미를 거친 리모트 호출 기록
	local function invoke(player, remote, ...)
		local packed = table.pack(world.invoke(player, remote, ...))
		table.insert(calls, {
			Index = #calls + 1,
			Remote = remote,
			Player = player,
			Args = table.pack(...),
			Results = packed,
			Time = world.serverTime,
		})
		return table.unpack(packed, 1, packed.n)
	end

	function world.buildCalls(remote)
		local want = resolve(remote)
		local out = {}
		for _, call in calls do
			if want == nil or call.Remote == want then
				table.insert(out, call)
			end
		end
		return out
	end

	function world.clearBuildCalls()
		table.clear(calls)
	end

	----- 지면 -----
	function world.setBuildGround(value)
		world.setFarmGround(value)
	end

	function world.buildGroundY()
		return world.farmGroundY()
	end

	-- 높이 지형(D-377 2단계): 가짜 MapService 의 높이(기본 평지)와 지면 Raycast 주입을 같은 지형으로 맞춘다.
	-- relief = function(x, z) → GroundY 위 높이(studs) | MapHeight 격자 | nil(평지로 되돌림). 서비스를 Start 하기 전에 부른다.
	-- 캐릭터 자리(buildSite·buildRoot·addBuilder)와 Raycast 지면이 모두 그 높이를 따른다. 법선은 위쪽(0, 1, 0)(기울기는 setBuildGround 로 따로 준다).
	function world.setBuildRelief(relief)
		world.setRelief(relief)
		if relief == nil then
			world.setFarmGround(nil)
		else
			world.setFarmGround(function(x, z)
				return { Y = world.mapGroundYAt(x, z) }
			end)
		end
	end

	-- (x, z) 의 지면 윗면 월드 Y(= 가짜 MapService.getGroundYAt. 기본 평지라 GroundY)
	function world.buildGroundAt(x, z)
		return world.mapGroundYAt(x, z)
	end

	----- 자리·캐릭터 -----
	function world.buildSite(dx, dz)
		local x, z = BuildWorld.SITE[1] + (dx or 0), BuildWorld.SITE[2] + (dz or 0)
		return Vector3.new(x, world.mapGroundYAt(x, z), z)
	end

	function world.buildRoot(x, z)
		return Vector3.new(x, world.mapGroundYAt(x, z) + config().Place.RootToFoot, z)
	end

	function world.addBuilder(name, dx, dz)
		local site = world.buildSite(dx, dz)
		return world.addCivilian(name, world.buildRoot(site.X, site.Z))
	end

	function world.addSoldier(name, dx, dz)
		local site = world.buildSite(dx, dz)
		local player = world.addPlayer(name)
		local model = world.addHuman(player, { faction = "Military", position = world.buildRoot(site.X, site.Z) })
		return player, model
	end

	local function characterOf(player, label)
		local character = player.Character
		if character == nil or character.PrimaryPart == nil then
			error(label .. ": 플레이어에게 캐릭터가 없다: " .. tostring(player.Name), 3)
		end
		return character
	end

	function world.standAt(player, x, z, y)
		local character = characterOf(player, "world.standAt")
		local position = y ~= nil and Vector3.new(x, y, z) or world.buildRoot(x, z)
		world.moveCharacter(character, position)
		return position
	end

	function world.rootXZ(player)
		local position = characterOf(player, "world.rootXZ").PrimaryPart.Position
		return position.X, position.Z
	end

	function world.addBuildMonster(x, z, o)
		o = o or {}
		local position = Vector3.new(x, world.mapGroundYAt(x, z) + (o.rise or BuildWorld.MONSTER_RISE), z)
		local model, humanoid, player = world.addMonster({
			Position = position,
			Health = o.health,
			MonsterId = o.monsterId,
			Name = o.name,
		})
		if o.flying == true then
			model:SetAttribute(Names.Attr.MonsterFlying, true)
		end
		return model, humanoid, player
	end

	----- 계획 읽기 -----
	local function plan()
		local map = world.fakes ~= nil and world.fakes.MapService or nil
		if map == nil or map.plan == nil then
			error("가짜 MapService 계획이 없다", 3)
		end
		return map.plan
	end

	function world.baseEdge(baseId, gap, side)
		for _, base in plan().Bases do
			if base.Id == baseId then
				return BuildWorld.edgePoint(base, gap or BuildWorld.EDGE_GAP, side)
			end
		end
		error("world.baseEdge: 계획에 없는 기지: " .. tostring(baseId), 2)
	end

	function world.spawnXZ(faction, index)
		local points = plan().Spawn[faction]
		local point = points ~= nil and points[index or 1] or nil
		if point == nil then
			error(
				string.format(
					"world.spawnXZ: 계획에 그 스폰 점이 없다: %s #%s",
					tostring(faction),
					tostring(index or 1)
				),
				2
			)
		end
		return point.x, point.z
	end

	----- 가짜 클랜 -----
	local function clan()
		local fake = world.fakeClan
		if fake == nil then
			error("가짜 ClanService 가 없다(진짜 ClanService 를 올렸거나 opts.build.fakeClan = false)", 3)
		end
		return fake
	end

	function world.setClan(player, clanId)
		clan().setClan(player, clanId)
	end

	function world.clanOf(player)
		return clan().getActiveClanId(player)
	end

	----- 서비스·읽기 -----
	function world.buildService()
		local service = world.Services ~= nil and world.Services.BuildService or nil
		if service == nil then
			error("BuildService 가 없다(opts.services 에 BuildService 를 넣는다)", 3)
		end
		return service
	end

	function world.buildCounters()
		return world.buildService().getCounters()
	end

	function world.structures(owner)
		local service = world.buildService()
		return service.getStructures(owner ~= nil and owner.UserId or nil)
	end

	function world.buildFolder()
		return world.workspace:FindFirstChild(Names.Folder.PlayerBuilds)
	end

	function world.buildModels()
		local folder = world.buildFolder()
		local out = {}
		if folder ~= nil then
			for _, child in folder:GetChildren() do
				if child:IsA("Model") then
					table.insert(out, child)
				end
			end
		end
		-- BuildId 의 번호("B"..번호) 순(B2 가 B10 앞). 번호가 없는 값은 뒤에 문자열 순
		local function sortKey(model)
			local id = tostring(model:GetAttribute(Names.Attr.BuildId))
			return tonumber(string.match(id, "^B(%d+)$")) or math.huge, id
		end
		table.sort(out, function(a, b)
			local numberA, idA = sortKey(a)
			local numberB, idB = sortKey(b)
			if numberA ~= numberB then
				return numberA < numberB
			end
			return idA < idB
		end)
		return out
	end

	function world.buildModel(id)
		for _, model in world.buildModels() do
			if model:GetAttribute(Names.Attr.BuildId) == id then
				return model
			end
		end
		return nil
	end

	----- 리모트 도우미 -----
	function world.buildPlace(player, ...)
		return invoke(player, REMOTE_PLACE, ...)
	end

	function world.buildRemove(player, ...)
		return invoke(player, REMOTE_REMOVE, ...)
	end

	function world.buildGetState(player, ...)
		return invoke(player, REMOTE_GET_STATE, ...)
	end

	-- 플레이어 앞(루트 x, z 에서 -Z 방향) distance 만큼에 설치한다. 돌려주는 값: Build.Place 의 (ok, code, id)
	function world.placeAhead(player, kind, distance, yaw)
		local x, z = world.rootXZ(player)
		return world.buildPlace(player, kind, x, z - (distance or BuildWorld.AHEAD), yaw or 0)
	end

	----- 알림 읽기 -----
	function world.buildSends()
		return world.fired(REMOTE_ALARM)
	end

	function world.buildAlarmsTo(player)
		local out = {}
		for _, send in world.fired(REMOTE_ALARM) do
			if table.find(send.Recipients, player) ~= nil then
				table.insert(out, send.Payload)
			end
		end
		return out
	end

	function world.clearBuildSends()
		world.clearFired()
	end

	----- 시계 -----
	function world.stepBuildTime(seconds, tick)
		if not isFinite(seconds) or seconds < 0 then
			error("world.stepBuildTime: 시간은 0 이상의 유한한 숫자여야 한다", 2)
		end
		world.step(seconds, tick or config().Alarm.CheckInterval)
	end

	function world.stepBuild(count)
		local interval = config().Alarm.CheckInterval
		for _ = 1, count or 1 do
			world.step(interval, interval)
		end
	end

	-- (x1, z1) 에 선 채 점검 한 번 → (x2, z2) 로 옮겨 점검 한 번. 서비스는 점검마다 직전 위치를 기억하므로 두 점을 잇는 선분이 만들어진다.
	-- o.steps = 중간 점검 횟수 없이 점검 횟수를 늘리고 싶을 때(각 위치에서 이만큼, 기본 1). 돌려주는 값: 없음
	function world.crossPath(player, x1, z1, x2, z2, o)
		local steps = (o ~= nil and o.steps) or 1
		world.standAt(player, x1, z1)
		world.stepBuild(steps)
		world.standAt(player, x2, z2)
		world.stepBuild(steps)
	end
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.build 일 때 10a 파밍 클라이언트 부품 설치 뒤 한 번 부른다).
-- hooks = { newInstance, newSignal, flush, workspace, loadShared(name), Enum?, controllers(opts.controllers 목록) }
----------------------------------------------------------------------
function BuildWorld.installClient(world, buildOpts, hooks)
	world.buildOpts = buildOpts
	if world.player.UserId == nil then
		world.player.UserId = BuildWorld.LOCAL_USER_ID -- 내 건설물 판별(Attr OwnerUserId 비교)용
	end
	local state = { snapshot = nil, seq = 0, place = { true, "Ok", DEFAULT_BUILD_ID }, remove = { true, "Ok" } }

	function world.buildSnapshot(o)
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
		return BuildWorld.snapshot(copy)
	end

	-- Build.GetState 의 응답: 표(그대로) | 함수(부를 때마다) | false(= nil 응답: 민간인·살아 있음이 아님) | nil(= 호출마다 새 스냅샷)
	function world.setBuildSnapshot(value)
		state.snapshot = value
	end

	function world.setBuildPlaceResult(ok, code, id)
		state.place = { ok, code, id }
	end

	function world.setBuildRemoveResult(ok, code)
		state.remove = { ok, code }
	end

	function world.buildAlarmPayload(o)
		return BuildWorld.alarmPayload(o, world.serverTime())
	end

	-- 서버→클라이언트 수신(컨트롤러가 아직 구독하지 않았으면 시험 오류)
	function world.fireBuildAlarm(payload)
		world.fire(REMOTE_ALARM, payload)
	end

	-- world.server 에 직접 넣은 함수가 우선하고(기존 규약), 없는 이름은 앞 단계 부품의 기본 응답에 이어 이 기본 응답이 채운다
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
					return world.buildSnapshot()
				end
			elseif name == REMOTE_PLACE then
				return function()
					return state.place[1], state.place[2], state.place[3]
				end
			elseif name == REMOTE_REMOVE then
				return function()
					return state.remove[1], state.remove[2]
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

	----- 가짜 건설물 Model -----
	local function names()
		return hooks.loadShared("Names")
	end

	function world.addBuildModel(o)
		o = o or {}
		local kind = o.kind or DEFAULT_BUILD_KIND
		local info = world.config.Build.Structures[kind]
		if info == nil then
			error("world.addBuildModel: Config.Build.Structures 에 없는 종류: " .. tostring(kind), 2)
		end
		local attr = names().Attr
		local footprint = info.Footprint
		local position = o.position or Vector3.zero
		local model = hooks.newInstance("Model")
		model.Name = kind
		local body = hooks.newInstance("Part")
		body.Name = BODY_NAME
		body.Size = Vector3.new(footprint.w, footprint.h, footprint.d)
		body.CFrame = CFrame.new(position) * CFrame.Angles(0, math.rad(o.yaw or 0), 0)
		body.Anchored = true
		body.Parent = model
		model.PrimaryPart = body
		model:SetAttribute(attr.BuildId, o.id or DEFAULT_BUILD_ID)
		model:SetAttribute(attr.BuildKind, kind)
		model:SetAttribute(attr.OwnerUserId, o.owner or world.player.UserId)
		model:SetAttribute(attr.BuildHpRatio, o.hpRatio or 1)
		world.CollectionService:AddTag(model, names().Tag.PlayerBuild)
		local parent = o.parent
		if parent == nil then
			parent = hooks.workspace:FindFirstChild(names().Folder.PlayerBuilds)
			if parent == nil then
				parent = hooks.newInstance("Folder")
				parent.Name = names().Folder.PlayerBuilds
				parent.Parent = hooks.workspace
			end
		end
		model.Parent = parent
		world.addTarget(body)
		hooks.flush()
		return model
	end

	function world.removeBuildModel(model)
		model:Destroy()
		hooks.flush()
	end
end

BuildWorld.REMOTE_GET_STATE = REMOTE_GET_STATE
BuildWorld.REMOTE_PLACE = REMOTE_PLACE
BuildWorld.REMOTE_REMOVE = REMOTE_REMOVE
BuildWorld.REMOTE_ALARM = REMOTE_ALARM
BuildWorld.isFinite = isFinite

return BuildWorld
