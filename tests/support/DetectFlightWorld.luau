--!nonstrict
-- 5단계(5b) 감지 공유·항공형 비행 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다. 계약: docs/stages/stage-5b.md §9.1·§12(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.detectflight 를 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 괴수 부품(opts.monster → tests/support/MonsterWorld.luau) 위에 얹는다: opts.monster 를 안 주면 detectflight 가 괴수 부품을 같이 켠다.
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "MonsterService", "DetectionService", "FlightService" },
--         detectflight = true,    -- 또는 { fakes = 이름 목록 | "all", diedMode = ..., spawnPoints = ..., fakeRelation = true }
--     })
--     world.init(); world.start()
--     local monsterModel = world.spawnMonster(monsterPlayer, { monsterId = "Bio_Land_T1", detectionRange = 100, position = Vector3.new(0, 20, 0) })
--     local humanModel, humanoid = world.addHuman(humanPlayer, { faction = "Military", position = Vector3.new(50, 20, 0) })   -- 진영 선택 + 가짜 인간 캐릭터 + 가짜 SpawnService 알림
--     local vehicle, seats = world.addVehicle({ position = Vector3.new(0, 20, 60), scale = 0.5, seats = 2 })                  -- Model + Tag.Vehicle + Seat 파트
--     world.seat(humanPlayer, seats[1])                                                                                         -- Humanoid.SeatPart = seat (unseat(player) 로 해제)
--     world.step(1)                                                                                                             -- 서버 시계를 1초 흘린다(걸음마다 Heartbeat)
--     world.fired("DetectionState")                                                                                            -- 서버→클라이언트 이벤트 기록(보낸 번호별 수신자·진영·페이로드)
--     world.rootWrites(monsterModel, "CFrame")                                                                                  -- 서비스가 루트 CFrame 에 쓴 기록(시험 쪽 이동 도우미는 기록하지 않는다)
-- 추가로 있는 것
--   · 진영: world.addHuman 은 FactionService 가 있으면 Faction.Select 로 진영을 고르고, 없으면 Player Attribute Faction 만 쓴다. o.faction 은 "Military"(기본) | "Civilian".
--     o = { faction, position, health, rig, diedMode, notify = false(가짜 SpawnService 에 알리지 않는다), skipSelect }.
--   · 차량: world.addVehicle(o) → 모델, 좌석 목록. o = { name, position, scale(Attr.DetectionScale), seats(기본 1), seatClass("Seat"|"VehicleSeat"), nested(좌석을 Chassis 하위 모델에 둔다),
--     tagged = false(차량 태그 없음), parent }. 차 몸통 Body 가 PrimaryPart. world.addSeat(position, { class, parent }) = 차량이 아닌 독립 좌석.
--     world.seat(player, seat, { move = true }) · world.unseat(player) · world.destroyVehicle(model, { keepSeated = true }).
--   · 값 도우미: world.setDetectionScale(인스턴스, 값) · world.setDetectionRange(괴수 모델, 값) · world.setPhase(player, 단계) · world.setSpawnHeld(true|false) · world.toggleFlight(player, ...).
--   · 이동·속도: world.moveCharacter/teleport(모델, 위치)·world.setVelocity(모델, 속도)는 "시험 쪽" 쓰기라서 기록하지 않는다. 서비스가 쓴 것만 world.rootWrites(모델, 이름?) 에 남는다
--     { Name = "CFrame" | "Position" | "AssemblyLinearVelocity", Value, Time }. world.lastRootWrite(모델, 이름) · world.clearRootWrites(모델). 캐릭터·괴수 생성 도우미는 루트를 자동으로 추적한다(그 밖은 world.trackRoot(모델)).
--   · 이벤트 기록: world.fired(리모트) = 보낸 번호별 목록 { Index, Remote, Args, Payload, Recipients(플레이어 목록), Factions(같은 순서, 보낸 순간의 진영), FactionSet, All }.
--     리모트는 이름("Detection.State") 도 Names.Remote 키("DetectionState") 도 된다. 같은 페이로드 표를 이어서 FireClient 한 것은 한 번 보낸 것으로 묶는다(Net.fireClients).
--     world.fired 는 원래 FireClient/FireAllClients 기록 목록(표)이기도 하다(기존 world.firedTo 그대로). world.clearFired().
--   · 시계: world.step(초, 걸음?) — 서버 시계를 걸음(기본 world.stepSize)씩 흘리며 Heartbeat 를 쏜다(원래 world.step 은 걸음 크기 숫자였고 world.stepSize 로 남는다).
--   · 가짜 RelationService: detectflight = { fakeRelation = true } 이면 진짜 Logic/Relation·Config.Relation.Matrix 로 isEnemyFaction 만 답하는 가짜(FactionService 필요 없음).
--   · CFrame: MapWorld 의 CFrame 에 .Rotation 과 CFrame.lookAt 이 없어서 이 모듈을 읽을 때 덧붙인다(추가만 하고 기존 동작은 그대로다).
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "DetectionController", "FlightController" }, detectflight = true })   -- monster = true 를 같이 켠다
--     world.boot()
--     world.setFaction("Monster")                                                  -- Player Attribute Faction (같은 프레임 갱신까지)
--     local human = world.addTargetModel({ name = "H1", position = Vector3.new(10, 5, 0) })
--     world.sendDetection({ { Id = "P1", Instance = human, IsVehicle = false } })  -- Detection.State 수신(Seq 는 자동 증가, 두 번째 인자로 지정 가능)
--     world.liveInstances("Highlight") · world.createdInstances("Highlight") · world.peakLive("Highlight")   -- Instance.new 로 만든 것(Highlight·LinearVelocity·AlignOrientation·Attachment·Humanoid)
--     world.writesOf(constraint) · world.lastWrite(constraint, "VectorVelocity") · world.clearWrites(inst)   -- 속성 쓰기 기록 { Name, Value, Time }(Parent 쓰기 포함, 시험 쪽 쓰기는 world.silently)
--     world.keyDown("Space") · world.keyUp("Space") · world.key("F")               -- UserInputService 키 입력(= world.input.press/release/tap)
--     world.setMoveDirection(Vector3.new(0, 0, -1))                                -- 내 Humanoid.MoveDirection(기록하지 않는다)
--     world.setFlight(model, { flying = true, speed = 100, baseY = 20 })           -- 서버가 쓰는 순서(속도 → 기준 높이 → 비행 비트)로 Attribute 를 쓴다
--     world.killHumanoid(humanoid) · world.moveModel(model, 위치) · world.streamOut(model)/streamIn(model) · world.integrateFlight(model, 초)
-- 가짜 Enum: HighlightDepthMode·ActuatorRelativeTo·VelocityConstraintMode·ForceLimitMode·OrientationAlignmentMode 는 닫힌 목록이다(없는 이름이면 오류, 값은 "열거형.항목" 문자열).
-- 흉내 내지 않는 것: 물리(LinearVelocity 가 몸을 실제로 움직이지 않는다 — world.integrateFlight 가 속도 × 시간만큼 옮기는 단순 적분), Highlight 의 렌더링·31개 한도 자체(생성 수만 센다),
--   Humanoid.MoveDirection 이 PlatformStand 중에도 갱신되는지, 스트리밍 반경.

local MapWorld = require("./MapWorld")
local CombatWorld = require("./CombatWorld")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local DetectFlightWorld = {}

local DEFAULT_HUMAN_FACTION = "Military" -- 시험 편의 값
local DEFAULT_FAKES = { "SpawnService", "ShopService", "PointsService", "MapService" } -- detectflight 만 켰을 때의 가짜 서비스(시험 편의 값)
local DEFAULT_POSITION = { 0, 5, 0 } -- 차량·좌석·표적의 기본 위치(시험 편의 값)
local VEHICLE_BODY_SIZE = { 8, 3, 14 } -- 가짜 차량 몸통 크기(시험 편의 값, 게임 수치 아님)
local SEAT_SIZE = { 2, 1, 2 } -- 가짜 좌석 크기(시험 편의 값)
local SEAT_SPACING = 3 -- 좌석 사이 간격(시험 편의 값)
local SEAT_RISE = 1 -- 좌석이 몸통 위로 올라간 높이(시험 편의 값)
local TARGET_SIZE = { 4, 5, 2 } -- 클라이언트 가짜 표적 모델의 루트 크기(시험 편의 값)
local SEATED_RISE = 2 -- world.seat 의 move 옵션: 앉은 캐릭터 루트를 좌석 위로 올리는 높이(시험 편의 값)

DetectFlightWorld.HOLD_KEY = "DetectFlightWorld" -- world.setSpawnHeld 가 가짜 SpawnService 에 거는 보류 키

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

----------------------------------------------------------------------
-- MapWorld CFrame 보강: .Rotation(위치만 0 으로 한 같은 회전), CFrame.lookAt(at, target) (롤 없음). 이미 있으면 건드리지 않는다.
----------------------------------------------------------------------
do
	local meta = getmetatable(CFrame.identity)
	if meta ~= nil and meta.__detectFlightPatched ~= true then
		local original = meta.__index
		meta.__index = function(self, key)
			if key == "Rotation" then
				return self - self.Position
			end
			return original(self, key)
		end
		meta.__detectFlightPatched = true
	end
	if CFrame.lookAt == nil then
		function CFrame.lookAt(at, target, _up)
			return CombatWorld.lookCFrame(at, target - at)
		end
	end
end

----------------------------------------------------------------------
-- 순수 도우미
----------------------------------------------------------------------

-- 닫힌 열거형: 값은 "이름.항목" 문자열(ClientWorld 의 열린 가짜 Enum 과 같은 규약). 없는 항목을 읽으면 오류(오타를 잡는다).
function DetectFlightWorld.closedEnum(enumName, items)
	local known = {}
	for _, item in items do
		known[item] = enumName .. "." .. item
	end
	return setmetatable({}, {
		__index = function(_, item)
			local value = known[item]
			if value == nil then
				error(string.format("가짜 Enum.%s 에 없는 항목: %s", enumName, tostring(item)), 2)
			end
			return value
		end,
	})
end

-- 5b 클라이언트 코드가 쓰는 열거형(공식 문서의 항목 목록)
DetectFlightWorld.ClientEnums = {
	HighlightDepthMode = { "AlwaysOnTop", "Occluded" },
	ActuatorRelativeTo = { "World", "Attachment0", "Attachment1" },
	VelocityConstraintMode = { "Line", "Plane", "Vector" },
	ForceLimitMode = { "Magnitude", "PerAxis" },
	OrientationAlignmentMode = { "OneAttachment", "TwoAttachment" },
}

-- 속성 쓰기 기록(서버 루트·클라이언트 제약 공용). silently(fn) 안의 쓰기는 기록하지 않는다(시험 쪽 이동).
function DetectFlightWorld.newWriteLog()
	local log = { byInstance = setmetatable({}, { __mode = "k" }), silent = 0 }

	function log.record(instance, name, value, time)
		if log.silent > 0 then
			return
		end
		local list = log.byInstance[instance]
		if list == nil then
			list = {}
			log.byInstance[instance] = list
		end
		table.insert(list, { Name = name, Value = value, Time = time })
	end

	-- 사본(쓴 순서). name 을 주면 그 이름만
	function log.list(instance, name)
		local out = {}
		for _, entry in log.byInstance[instance] or {} do
			if name == nil or entry.Name == name then
				table.insert(out, entry)
			end
		end
		return out
	end

	-- 가장 최근에 쓴 값(없으면 nil)
	function log.last(instance, name)
		local list = log.byInstance[instance] or {}
		for index = #list, 1, -1 do
			if list[index].Name == name then
				return list[index].Value
			end
		end
		return nil
	end

	function log.clear(instance)
		log.byInstance[instance] = nil
	end

	-- fn(...) 를 부르는 동안 기록을 끈다. 오류가 나도 다시 켠다(오류는 그대로 던진다).
	function log.silently(fn, ...)
		log.silent += 1
		local packed = table.pack(pcall(fn, ...))
		log.silent -= 1
		if not packed[1] then
			error(packed[2], 0)
		end
		return table.unpack(packed, 2, packed.n)
	end

	return log
end

-- 서버→클라이언트 이벤트 기록. FireClient 를 플레이어마다 부르는 Net.fireClients 를 "한 번 보낸 것"으로 묶는다:
-- 같은 리모트·같은 인자(표는 같은 객체)를 이어서, 같은 플레이어가 아직 없는 묶음에 붙인다.
function DetectFlightWorld.newSendLog()
	local log = { sends = {} }

	local function sameArgs(a, b)
		if a.n ~= b.n then
			return false
		end
		for index = 1, a.n do
			if not rawequal(a[index], b[index]) then
				return false
			end
		end
		return true
	end

	local function newSend(remote, args, all)
		local send = {
			Index = #log.sends + 1,
			Remote = remote,
			Args = args,
			Payload = args[1],
			Recipients = {},
			Factions = {},
			FactionSet = {},
			All = all == true,
		}
		table.insert(log.sends, send)
		return send
	end

	local function addRecipient(send, player, faction)
		table.insert(send.Recipients, player)
		table.insert(send.Factions, faction or false) -- 진영이 없으면 false(표의 구멍을 피한다)
		local key = faction or "None"
		send.FactionSet[key] = (send.FactionSet[key] or 0) + 1
	end

	-- FireClient(player, ...) 한 번
	function log.recordClient(remote, player, faction, args)
		local last = log.sends[#log.sends]
		if
			last ~= nil
			and not last.All
			and last.Remote == remote
			and sameArgs(last.Args, args)
			and table.find(last.Recipients, player) == nil
		then
			addRecipient(last, player, faction)
			return last
		end
		local send = newSend(remote, args, false)
		addRecipient(send, player, faction)
		return send
	end

	-- FireAllClients(...) 한 번. players/factions = 그 순간의 접속자와 진영(같은 순서)
	function log.recordAll(remote, args, players, factions)
		local send = newSend(remote, args, true)
		for index, player in players do
			addRecipient(send, player, factions[index])
		end
		return send
	end

	-- 보낸 순서의 사본. remote 를 주면 그 리모트만
	function log.list(remote)
		local out = {}
		for _, send in log.sends do
			if remote == nil or send.Remote == remote then
				table.insert(out, send)
			end
		end
		return out
	end

	function log.clear()
		table.clear(log.sends)
	end

	return log
end

-- 가짜 RelationService: 진영끼리 적인가만 답한다(진짜 Logic/Relation 과 Config.Relation.Matrix 를 쓴다). world = ServiceWorld 의 world
function DetectFlightWorld.newRelationService(world)
	local fake = { Name = "RelationService", Priority = 25 }

	function fake.isEnemyFaction(attackerFaction, victimFaction)
		local logic = world.load("Shared/Logic/Relation")
		return logic.isEnemy(world.Config.Relation.Matrix, attackerFaction, victimFaction)
	end

	return fake
end

----------------------------------------------------------------------
-- 서버 설치. ServiceWorld.new 가 괴수 부품 설치 직후(서비스를 읽기 전) 한 번 부른다. hooks = { stepAll(worlds, 초, 걸음) }
----------------------------------------------------------------------
function DetectFlightWorld.installServer(world, detectOpts, hooks)
	world.detectOpts = detectOpts
	local function names()
		return world.load("Shared/Names")
	end

	local function factionOf(player)
		local service = world.Services ~= nil and world.Services.FactionService or nil
		if service ~= nil and type(service.getFaction) == "function" then
			return service.getFaction(player)
		end
		return player:GetAttribute(names().Attr.Faction)
	end

	----- 서버→클라이언트 이벤트 기록(보낸 순간의 진영) -----
	local sendLog = DetectFlightWorld.newSendLog()
	world.sendLog = sendLog

	local baseNew = world.InstanceLib.new
	function world.InstanceLib.new(className, parent)
		local instance = baseNew(className, parent)
		if className == "RemoteEvent" then
			local baseFireClient, baseFireAll = instance.FireClient, instance.FireAllClients
			instance.FireClient = function(self, player, ...)
				baseFireClient(self, player, ...)
				sendLog.recordClient(instance.Name, player, factionOf(player), table.pack(...))
			end
			instance.FireAllClients = function(self, ...)
				baseFireAll(self, ...)
				local players, factions = world.Players:GetPlayers(), {}
				for index, player in players do
					factions[index] = factionOf(player)
				end
				sendLog.recordAll(instance.Name, table.pack(...), players, factions)
			end
		end
		return instance
	end

	-- world.fired 는 원래 표(기록 목록)이고, 호출하면 보낸 번호별 목록을 준다
	setmetatable(world.fired, {
		-- __call 이 있는 표는 for-in 이 호출 함수로 취급하므로, 기록 순회(for _, record in world.fired)를 위해 __iter 를 둔다
		__iter = function(self)
			return next, self
		end,
		__call = function(_self, remote)
			if remote ~= nil then
				remote = names().Remote[remote] or remote
			end
			return sendLog.list(remote)
		end,
	})

	function world.clearFired()
		table.clear(world.fired)
		sendLog.clear()
	end

	----- 서버 시계 -----
	world.step = function(total, tick)
		if type(total) ~= "number" or total ~= total or total < 0 then
			error("world.step: 시간은 0 이상의 숫자여야 한다", 2)
		end
		hooks.stepAll({ world }, total, tick or world.stepSize)
	end

	----- 쓰기 기록(루트 CFrame·Position·AssemblyLinearVelocity) -----
	local rootLog = DetectFlightWorld.newWriteLog()
	local tracked = setmetatable({}, { __mode = "k" })
	local TRACKED_NAMES = { "CFrame", "Position", "AssemblyLinearVelocity" }

	function world.silently(fn, ...)
		return rootLog.silently(fn, ...)
	end

	local function rootOf(model)
		return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	end

	-- 그 모델의 루트 파트에 쓴 것을 기록하기 시작한다(이미 하고 있으면 그대로). 값은 그대로 저장되고 읽기·GetPivot 도 같다.
	function world.trackRoot(model)
		local root = rootOf(model)
		if root == nil then
			error("world.trackRoot: 루트(HumanoidRootPart 또는 PrimaryPart)가 없다: " .. tostring(model.Name), 2)
		end
		if tracked[root] then
			return root
		end
		tracked[root] = true
		if root.AssemblyLinearVelocity == nil then
			root.AssemblyLinearVelocity = Vector3.zero
		end
		for _, name in TRACKED_NAMES do
			local function install()
				world.defineSetter(root, name, function(value)
					world.defineSetter(root, name, nil) -- 값을 저장하려고 잠깐 뗀다
					root[name] = value
					install()
					rootLog.record(root, name, value, world.serverTime)
				end)
			end
			install()
		end
		return root
	end

	function world.rootWrites(model, name)
		return rootLog.list(rootOf(model), name)
	end

	function world.lastRootWrite(model, name)
		return rootLog.last(rootOf(model), name)
	end

	function world.clearRootWrites(model)
		rootLog.clear(rootOf(model))
	end

	local function wrapCreator(key)
		local base = world[key]
		world[key] = function(...)
			local model, humanoid = base(...)
			if rootOf(model) ~= nil then
				world.trackRoot(model)
			end
			return model, humanoid
		end
	end
	wrapCreator("addCharacter")
	wrapCreator("addMonster")

	-- 시험 쪽 이동·속도는 기록하지 않는다
	for _, key in { "moveCharacter", "setVelocity" } do
		local base = world[key]
		world[key] = function(...)
			return rootLog.silently(base, ...)
		end
	end
	world.teleport = world.moveCharacter

	----- 값 도우미 -----
	function world.setDetectionScale(instance, value)
		instance:SetAttribute(names().Attr.DetectionScale, value)
	end

	function world.setDetectionRange(model, value)
		model:SetAttribute(names().Attr.DetectionRange, value)
	end

	local function spawnFake()
		local fake = world.Services.SpawnService
		if fake == nil then
			error("가짜 SpawnService 가 없다(detectflight.fakes 에 SpawnService 를 넣는다)", 3)
		end
		return fake
	end

	function world.setPhase(player, phase)
		spawnFake().setPhase(player, phase)
	end

	function world.setSpawnHeld(on)
		if on then
			spawnFake().holdSpawns(DetectFlightWorld.HOLD_KEY)
		else
			spawnFake().releaseSpawns(DetectFlightWorld.HOLD_KEY)
		end
	end

	-- Monster.ToggleFlight 요청(인자 없음이 정상. 인자를 주면 Net 이 버리는지 시험할 수 있다)
	function world.toggleFlight(player, ...)
		world.fireEvent(player, names().Remote.MonsterToggleFlight, ...)
	end

	----- 인간·차량·좌석 -----
	local HUMAN_FACTIONS = { Military = true, Civilian = true }

	-- 가짜 인간 캐릭터(진영 선택 + 캐릭터 + 가짜 SpawnService 에 스폰 알림). 돌려주는 값: 모델, Humanoid
	function world.addHuman(player, o)
		o = o or {}
		local faction = o.faction or DEFAULT_HUMAN_FACTION
		if HUMAN_FACTIONS[faction] ~= true then
			error("world.addHuman: faction 은 Military 또는 Civilian 이어야 한다: " .. tostring(faction), 2)
		end
		if world.Services.FactionService == nil then
			player:SetAttribute(names().Attr.Faction, faction)
		end
		local options = {
			position = o.position,
			health = o.health,
			rig = o.rig,
			diedMode = o.diedMode,
			skipSelect = o.skipSelect,
		}
		if o.notify == false then
			if player.Character ~= nil then
				world.removeCharacter(player)
			end
			local model, humanoid = world.addCharacter(player, options)
			model:SetAttribute(names().Attr.Faction, faction)
			return model, humanoid
		end
		return world.spawnCharacter(player, faction, options)
	end

	local function newBasePart(className, name, size, position)
		local part = world.newInstance(className, name)
		part.Size = Vector3.new(size[1], size[2], size[3])
		part.CFrame = CFrame.new(position)
		part.Anchored = false
		part.CanQuery = true
		return part
	end

	local function positionOf(o)
		return o.position or Vector3.new(DEFAULT_POSITION[1], DEFAULT_POSITION[2], DEFAULT_POSITION[3])
	end

	-- 가짜 차량: Model + 몸통 Body(PrimaryPart) + 좌석들 + Tag.Vehicle. 돌려주는 값: 모델, 좌석 목록
	function world.addVehicle(o)
		o = o or {}
		local position = positionOf(o)
		local model = world.newInstance("Model", o.name or "Vehicle")
		local body = newBasePart("Part", "Body", VEHICLE_BODY_SIZE, position)
		body.Parent = model
		model.PrimaryPart = body
		local container = model
		if o.nested then
			container = world.newInstance("Model", "Chassis")
			container.Parent = model
		end
		local seatClass = o.seatClass or "Seat"
		if seatClass ~= "Seat" and seatClass ~= "VehicleSeat" then
			error("world.addVehicle: seatClass 는 Seat 또는 VehicleSeat 여야 한다: " .. tostring(seatClass), 2)
		end
		local seats = {}
		for index = 1, o.seats or 1 do
			local offset = Vector3.new((index - 1) * SEAT_SPACING, VEHICLE_BODY_SIZE[2] / 2 + SEAT_RISE, 0)
			local seat = newBasePart(seatClass, "Seat" .. index, SEAT_SIZE, position + offset)
			seat.Parent = container
			table.insert(seats, seat)
		end
		if o.tagged ~= false then
			world.CollectionService:AddTag(model, names().Tag.Vehicle)
		end
		if o.scale ~= nil then
			model:SetAttribute(names().Attr.DetectionScale, o.scale)
		end
		model.Parent = o.parent or world.workspace
		return model, seats
	end

	-- 차량이 아닌 독립 좌석(조상 Model 에 차량 태그가 없다)
	function world.addSeat(position, o)
		o = o or {}
		local seatClass = o.class or "Seat"
		local seat = newBasePart(seatClass, "LooseSeat", SEAT_SIZE, position or positionOf({}))
		seat.Parent = o.parent or world.workspace
		return seat
	end

	local function humanoidOf(player)
		local character = player.Character
		local humanoid = character ~= nil and character:FindFirstChildOfClass("Humanoid") or nil
		if humanoid == nil then
			error("플레이어에게 Humanoid 가 있는 캐릭터가 없다: " .. tostring(player.Name), 3)
		end
		return humanoid, character
	end

	-- Humanoid.SeatPart = seat(Seat.Occupant 도). o.move = true 면 캐릭터 루트를 좌석 위로 옮긴다(기록하지 않는다)
	function world.seat(player, seat, o)
		o = o or {}
		local humanoid, character = humanoidOf(player)
		if humanoid.SeatPart ~= nil then
			humanoid.SeatPart.Occupant = nil
		end
		humanoid.SeatPart = seat
		seat.Occupant = humanoid
		if o.move then
			world.moveCharacter(character, seat.Position + Vector3.new(0, SEATED_RISE, 0))
		end
		return humanoid
	end

	function world.unseat(player)
		local humanoid = humanoidOf(player)
		if humanoid.SeatPart ~= nil then
			humanoid.SeatPart.Occupant = nil
		end
		humanoid.SeatPart = nil
		return humanoid
	end

	-- 차량을 없앤다. 탑승자는 먼저 내린다(실제 엔진처럼). o.keepSeated = true 면 내리지 않는다(깨진 상태 시험).
	function world.destroyVehicle(model, o)
		o = o or {}
		if not o.keepSeated then
			for _, player in world.Players:GetPlayers() do
				local character = player.Character
				local humanoid = character ~= nil and character:FindFirstChildOfClass("Humanoid") or nil
				local seat = humanoid ~= nil and humanoid.SeatPart or nil
				if seat ~= nil and seat:IsDescendantOf(model) then
					world.unseat(player)
				end
			end
		end
		model:Destroy()
	end
end

-- 가짜 서비스 확장(ServiceWorld 가 world.fakes 를 만든 직후 부른다). detectOpts.fakeRelation 이면 가짜 RelationService 를 더한다.
function DetectFlightWorld.extendFakes(world, fakes, detectOpts)
	if detectOpts.fakeRelation == true and fakes.RelationService == nil then
		fakes.RelationService = DetectFlightWorld.newRelationService(world)
	end
end

-- detectflight 옵션에서 괴수 부품 옵션을 만든다(opts.monster 를 안 줬을 때)
function DetectFlightWorld.monsterOptions(detectOpts)
	return {
		fakes = detectOpts.fakes or DEFAULT_FAKES,
		diedMode = detectOpts.diedMode,
		spawnPoints = detectOpts.spawnPoints or "default",
	}
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 괴수 부품 설치 직후 한 번 부른다).
-- hooks = { newInstance, newSignal, flush, workspace, instanceMethods, classDefaults, Enum, uis, player, isDestroyed(instance), loadShared(name), now() }
----------------------------------------------------------------------
local TRACKED_CLASSES =
	{ Highlight = true, LinearVelocity = true, AlignOrientation = true, Attachment = true, Humanoid = true }

function DetectFlightWorld.installClient(world, hooks)
	local workspaceInstance = hooks.workspace
	local player = hooks.player
	local methods = hooks.instanceMethods
	world.Enum = hooks.Enum

	local function names()
		return hooks.loadShared("Names")
	end

	----- 닫힌 열거형 -----
	for enumName, items in DetectFlightWorld.ClientEnums do
		rawset(hooks.Enum, enumName, DetectFlightWorld.closedEnum(enumName, items))
	end

	----- Humanoid 기본값(엔진 기본: 체력 100·PlatformStand 꺼짐·AutoRotate 켜짐·MoveDirection 0, Died/HealthChanged 이벤트) -----
	hooks.classDefaults.Humanoid = function()
		return {
			Health = 100,
			MaxHealth = 100,
			PlatformStand = false,
			AutoRotate = true,
			MoveDirection = Vector3.zero,
			Died = hooks.newSignal(),
			HealthChanged = hooks.newSignal(),
		}
	end

	----- 만든 인스턴스·속성 쓰기 기록·동시에 존재한 최대 수 -----
	local writeLog = DetectFlightWorld.newWriteLog()
	local classOf = setmetatable({}, { __mode = "k" })
	local created, live, peak = {}, {}, {}

	world.createHook = function(instance, className)
		if TRACKED_CLASSES[className] ~= true then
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
		if classOf[instance] ~= nil then
			writeLog.record(instance, key, value, world.now)
		end
	end

	function world.silently(fn, ...)
		return writeLog.silently(fn, ...)
	end

	-- 만든 순서의 사본(파괴된 것 포함)
	function world.createdInstances(className)
		return table.clone(created[className] or {})
	end

	-- 파괴되지 않은 것(만든 순서)
	function world.liveInstances(className)
		local out = {}
		for _, instance in created[className] or {} do
			if not hooks.isDestroyed(instance) then
				table.insert(out, instance)
			end
		end
		return out
	end

	function world.liveCount(className)
		return live[className] or 0
	end

	-- 같은 순간에 존재(파괴되지 않음)한 가장 많은 수
	function world.peakLive(className)
		return peak[className] or 0
	end

	function world.writesOf(instance, name)
		return writeLog.list(instance, name)
	end

	function world.lastWrite(instance, name)
		return writeLog.last(instance, name)
	end

	function world.clearWrites(instance)
		writeLog.clear(instance)
	end

	function world.liveHighlights()
		return world.liveInstances("Highlight")
	end

	-- 클라이언트 로컬 폴더(Workspace/DetectionHighlights). 아직 없으면 nil
	function world.highlightFolder()
		return workspaceInstance:FindFirstChild("DetectionHighlights")
	end

	-- 생성 도우미가 만든 Humanoid 의 초기 쓰기(체력·부모)는 기록에서 뺀다
	local function forgetHumanoidWrites(model)
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil then
			writeLog.clear(humanoid)
		end
		return model
	end
	for _, key in { "addMonster", "addLocalCharacter" } do
		local base = world[key]
		world[key] = function(...)
			return forgetHumanoidWrites(base(...))
		end
	end

	----- Model:GetPivot -----
	function methods.GetPivot(self)
		local className = self.ClassName
		if className == "Part" or className == "MeshPart" or className == "WedgePart" then
			return self.CFrame or CFrame.identity
		end
		local primary = self.PrimaryPart
		if primary ~= nil then
			return methods.GetPivot(primary)
		end
		return (methods.GetBoundingBox(self))
	end

	----- 입력(UserInputService:IsKeyDown 은 4단계 부품) -----
	function world.keyDown(name, gameProcessed)
		world.input.press(name, gameProcessed)
	end

	function world.keyUp(name, gameProcessed)
		world.input.release(name, gameProcessed)
	end

	function world.key(name, gameProcessed)
		world.input.tap(name, gameProcessed)
	end

	----- 내 캐릭터 -----
	function world.localHumanoid()
		local character = player.Character
		return character ~= nil and character:FindFirstChildOfClass("Humanoid") or nil
	end

	function world.localRoot()
		local character = player.Character
		return character ~= nil and (character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart) or nil
	end

	-- Humanoid.MoveDirection 을 바꾼다(엔진이 입력에서 계산하는 값. 기록하지 않는다). humanoid 를 생략하면 내 캐릭터
	function world.setMoveDirection(direction, humanoid)
		humanoid = humanoid or world.localHumanoid()
		if humanoid == nil then
			error("world.setMoveDirection: Humanoid 가 없다", 2)
		end
		writeLog.silently(function()
			humanoid.MoveDirection = direction
		end)
	end

	-- 체력을 0 으로 하고 Died 를 쏜다(같은 프레임의 갱신까지)
	function world.killHumanoid(humanoid)
		writeLog.silently(function()
			humanoid.Health = 0
		end)
		humanoid.HealthChanged:Fire(0)
		humanoid.Died:Fire()
		world.flush()
	end

	-- 서버가 이륙·착륙한 것처럼 Attribute 를 서버 순서대로 쓴다(속도 → 기준 높이 → 비행 비트). o = { flying, speed, baseY }
	function world.setFlight(model, o)
		local attr = names().Attr
		if o.speed ~= nil then
			model:SetAttribute(attr.MonsterFlightSpeed, o.speed)
		end
		if o.baseY ~= nil then
			model:SetAttribute(attr.MonsterFlightBaseY, o.baseY)
		end
		model:SetAttribute(attr.MonsterFlying, o.flying)
		world.flush()
	end

	function world.setFaction(faction)
		world.setAttr(names().Attr.Faction, faction)
	end

	function world.setPhase(phase)
		world.setAttr(names().Attr.SpawnPhase, phase)
	end

	----- 표적 모델·스트리밍 -----
	-- 가짜 인간 표적: Model + 루트 Part(PrimaryPart). o = { name, position, parent(기본 workspace, false 면 부모 없음), noPrimary }. 돌려주는 값: 모델
	function world.addTargetModel(o)
		o = o or {}
		local position = o.position or Vector3.new(DEFAULT_POSITION[1], DEFAULT_POSITION[2], DEFAULT_POSITION[3])
		local model = hooks.newInstance("Model")
		model.Name = o.name or "Target"
		local root = hooks.newInstance("Part")
		root.Name = "HumanoidRootPart"
		root.Size = Vector3.new(TARGET_SIZE[1], TARGET_SIZE[2], TARGET_SIZE[3])
		root.CFrame = CFrame.new(position)
		root.Anchored = false
		root.Parent = model
		if not o.noPrimary then
			model.PrimaryPart = root
		end
		if o.parent ~= false then
			model.Parent = o.parent or workspaceInstance
		end
		hooks.flush()
		return model
	end

	-- 모델(또는 파트)을 그 위치로 옮긴다(자손 파트 전부 같은 변위). 돌려주는 값: 옮긴 뒤 피벗 위치
	function world.moveModel(model, position)
		local delta = position - methods.GetPivot(model).Position
		local function shift(part)
			part.CFrame = (part.CFrame or CFrame.identity) + delta
		end
		local className = model.ClassName
		if className == "Part" or className == "MeshPart" or className == "WedgePart" then
			shift(model)
		end
		for _, descendant in model:GetDescendants() do
			if descendant.Size ~= nil then
				shift(descendant)
			end
		end
		return methods.GetPivot(model).Position
	end

	-- 스트리밍에서 빠진 것처럼(부모를 비운다 — IsDescendantOf(workspace) 가 거짓이 된다) / 다시 들어온 것처럼
	function world.streamOut(instance)
		instance.Parent = nil
		hooks.flush()
	end

	function world.streamIn(instance)
		instance.Parent = workspaceInstance
		hooks.flush()
	end

	-- 비행 제약이 만든 속도(LinearVelocity.VectorVelocity, 월드 기준)대로 모델을 seconds 만큼 옮긴다(물리가 아니라 단순 적분). 돌려주는 값: 새 위치
	function world.integrateFlight(model, seconds)
		local root = model.PrimaryPart
		for _, constraint in world.liveInstances("LinearVelocity") do
			local attachment = constraint.Attachment0
			if attachment ~= nil and attachment.Parent == root then
				local velocity = constraint.VectorVelocity or Vector3.zero
				return world.moveModel(model, methods.GetPivot(model).Position + velocity * seconds)
			end
		end
		return methods.GetPivot(model).Position
	end

	----- Detection.State 수신 -----
	world.detectionSeq = 0

	-- 서버가 감지 목록을 보낸 것처럼. targets = { { Id, Instance, IsVehicle }, ... }, seq 를 생략하면 지금까지 보낸 번호 + 1. 돌려주는 값: 보낸 페이로드
	function world.sendDetection(targets, seq)
		if seq == nil then
			seq = world.detectionSeq + 1
		end
		world.detectionSeq = math.max(world.detectionSeq, isFinite(seq) and seq or 0)
		local payload = { Seq = seq, Targets = targets }
		world.fire(names().Remote.DetectionState, payload)
		return payload
	end
end

DetectFlightWorld.isFinite = isFinite

return DetectFlightWorld
