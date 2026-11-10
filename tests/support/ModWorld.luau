--!nonstrict
-- 10b단계 민간 차량 개조 시험용 가짜 세계 부품(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다.
-- 계약: docs/stages/stage-10b.md §3.8·§3.9·§6·§9·§11(test-support).
--
-- ServiceWorld(서버)와 ClientWorld(클라이언트)가 opts.mod 를 켜면 이 모듈이 그 세계에 아래를 설치한다(켜지 않으면 기본 동작은 그대로다).
-- 서버: 10a 파밍 부품(opts.farm → 9a 건물 파괴 → 8단계 기지 → 6b 투사체 → 6a 차량 → 5b 감지 → 5a 괴수 → 4단계 전투) 위에 얹는다. opts.farm 을 안 주면 mod 가 같이 켠다
--       (opts.farm = false 와는 함께 못 쓴다). 소환 차량·맵 기본 차량 생성(VehicleService.summonForTest)·가짜 ShopService 해금(world.unlock)·파밍 부품(world.grantFarm)·
--       차량 무기 발사(world.fireVehicle)·투사체 기록(world.shots)은 그 부품들이 이미 만든다. 이 모듈은 그것을 개조 시험 규약으로 묶는다.
-- 클라이언트: 10a 파밍 클라이언트 부품(opts.farm → 6a 차량)을 같이 켠다(opts.farm = false 와는 함께 못 쓴다). 개조 탭이 차고 창(FarmController) 안에 있기 때문이다.
--
-- ■ 서버 사용(ServiceWorld.new 옵션)
--     local world = ServiceWorld.new({
--         services = { "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "VehicleWeaponService", "ProjectileService", "FarmService", "ModService" },
--         mod = true,   -- 또는 { camoGround = nil | { Y?, Color?, Material?, Terrain? } | function(x, z) | false }
--     })
--     world.init(); world.start()
--     local player = world.addModder("A")                                     -- 민간인 + 개조 시험 자리(ModWorld.SITE) 지면 위에 선다
--     local car = world.addModVehicle("Civ_Vehicle_1", { owner = player })    -- 내가 소환한 차량(summonForTest) — 플레이어 곁 ModWorld.NEAR_OFFSET 에 선다(Install.Range 안)
--     local free = world.addDefaultVehicle("Civ_Vehicle_2", { near = player })  -- 맵 기본 차량(Default = true, 소유자 없음)
--     world.grantMod(player, "Mod_Health")                                    -- 파밍 부품 1개(FarmService.grantForTest). 해금은 world.unlockMod(player, "Mod_Health")
--     local ok, code = world.modInstall(player, car, "Mod_Health")            -- Mod.Install (world.invoke 규약: 서버 콜백이 yield 하면 오류). 호출은 world.modCalls() 에 남는다
--     world.modsOf(car)                                                       -- Attr VehicleMods 를 목록으로
-- 더해지는 것(전부 opts.mod 일 때만):
--   · 자리·캐릭터: ModWorld.SITE = { x, z }(시험 편의 값, 집·기지·스폰 점에서 멀다) · world.modSite(dx?, dz?) = Vector3(그 자리 지면 위 점) · world.addModder(이름, dx?, dz?) = (플레이어, 캐릭터)(민간인) ·
--     world.addModSoldier(이름, dx?, dz?)(군인) · world.standAt 은 10b 건설 부품(opts.build)의 것이라 여기에는 없다 — 캐릭터는 world.moveCharacter(model, Vector3) 로 옮긴다.
--   · 차량: world.addModVehicle(차량ID?("Civ_Vehicle_1"), o?) = Model. o = { owner = Player(소유자, 소환 차량), default = true(맵 기본 차량), near = Player(그 플레이어 루트 곁, 없으면 modSite), offset = { dx, dz }(기본 ModWorld.NEAR_OFFSET),
--     position = Vector3(직접), yaw = 도 }. 서비스 목록에 진짜 VehicleService 가 있어야 한다(없으면 시험 오류) · world.addDefaultVehicle(차량ID?, o?)(= default = true) ·
--     world.moveVehicleTo(차량, Vector3)(자세는 그대로, 조용히) · world.boardDriver(player, 차량) / world.boardPassenger(player, 차량, 번호?) = 앉았는가(world.boardVehicle) ·
--     world.despawnModVehicle(차량, reason?("Server")) = VehicleService.despawn · world.wreckVehicle(차량) = 환경 피해로 파괴(VehicleService.damage 1e9) → Destroyed 신호.
--   · 부품·해금: world.grantMod(player, modId, 개수?) = 준 개수 · world.modParts(player, modId?) = 그 부품의 개수(modId 를 빼면 { [id] = 개수 } 표) · world.unlockMod(player, modId)·world.unlockWeapon(player, 무기 상품 ID)(= world.unlock, 가짜 ShopService) ·
--     world.giveLoadoutWeapon(player, 무기 ID, source?("Farmed")) = WeaponService.giveWeapon(실패하면 시험 오류) — 소지품(로드아웃)에 무기를 준다.
--   · 리모트 도우미(world.invoke 를 거친다): world.modInstall(player, ...)·world.modGetState(player, ...)(인자는 그대로 넘긴다. 잘못된 모양도 시험할 수 있다) ·
--     world.modCalls(remote?) = 도우미로 부른 기록 { Index, Remote, Player, Args(table.pack), Results(table.pack), Time }("Mod.Install" 또는 "ModInstall" 키) · world.clearModCalls().
--   · 읽기: world.modService() · world.modCounters() · world.modsOf(차량) = { modId... }(Attr VehicleMods 쉼표 문자열을 나눈 목록, 없으면 빈 목록) · world.mountedWeapon(차량) = Attr MountedWeapon ·
--     world.camoOf(차량) = (Attr CamoColor, Attr CamoMaterial) · world.mountVisuals(차량) = 거치대 Model 목록(Attr AssetId == Config.Mod.WeaponMount.VisualAsset).
--   · 거치 무기 발사: world.fireMounted(player, 방향?(기본 앞 -Z), 슬롯?(1)) = Vehicle.Fire(world.fireVehicle) · world.mountedShots() = world.shots()(ProjectileService.spawn 호출 기록, 진짜 ProjectileService 가 있을 때).
--   · 위장막 지면: world.setCamoSurface(nil | false | { Y?, Color?(Color3), Material?(Enum.Material 이름), Terrain?(true 면 Terrain 이 맞는다) } | function(x, z) → 같은 것 | nil(계속) | false)
--     = 아래로 향한 Raycast 가 맞는 면을 정한다(nil = 주입 안 함 → 10a 기본 평면(Plastic, Part)으로 계속). 결과 Instance = Terrain 이거나 Part "CamoGround"(Color = 주어진 색), Material = Enum.Material 항목.
--     world.setRaycastHandler 로 정한 핸들러가 먼저다 · world.setTerrainColor(재질 이름, Color3) = Terrain:GetMaterialColor 가 돌려줄 색(기본은 ModWorld.TERRAIN_COLORS, 없는 재질은 회색).
--   · 시계: world.stepCamo(횟수?) = Config.Mod.Camo.TickInterval 만큼씩 횟수(기본 1)번(Heartbeat 한 번 = 샘플링 누적기 한 번) · world.stepModTime(초, 걸음?)(걸음 기본 = TickInterval).
-- 주의: 리모트 호출 제한은 진짜 Net 이 그대로 적용한다(Config.Net.RateLimitOverrides: Mod.Install 1/초·여유 3, Mod.GetState 1/초·여유 3 — 서버 시계 기준, 넘으면 응답이 nil).
--   한 시험에서 같은 플레이어가 연달아 여러 번 부르면 world.step(초) 로 시간을 흘려 토큰을 채운다. world.invoke 는 호출이 yield 하면(동기 구간 위반) 오류를 던진다.
-- 흉내 내지 않는 것: 진짜 Raycast 의 지형(지면은 평면 하나와 주입 함수), 차량 물리(world.moveVehicleTo 가 파트를 옮길 뿐), 렌더링.
--
-- ■ 클라이언트 사용(ClientWorld.new 옵션)
--     local world = ClientWorld.new({ controllers = { "FarmController", "CamoController" }, mod = true })   -- 모바일: touchOnly = true
--     world.boot()
--     world.addLocalHuman({ faction = "Civilian" })
--     local car = world.addModVehicleModel("Civ_Vehicle_1", { position = Vector3.new(0, 5, 0), owner = world.player.UserId })
--     world.setModSnapshot(world.modSnapshot({ Target = car, TargetVehicleId = "Civ_Vehicle_1", Installed = { Mod_Health = true } }))
--     world.setVehicleMods(car, { "Mod_Camo" }); world.setCamo(car, Color3.fromRGB(10, 120, 10), "Grass")
-- 더해지는 것(전부 opts.mod 일 때만. 10a 파밍 클라이언트 부품이 같이 켜진다):
--   · world.modSnapshot({ Seq?(생략하면 지금까지 보낸 번호 + 1), Target?, TargetVehicleId?, Installed?, CooldownEndsAt?, OwnedWeapons? }) = Mod.GetState 스냅샷 표 · world.setModSnapshot(표 | 함수 | false(= nil 응답) | nil(= 호출마다 새 자동 스냅샷)).
--   · Net.invokeServer 가짜 응답: Mod.GetState(위) · Mod.Install 기본 (true, "Ok") — world.setModInstallResult(ok, code). world.server["Mod.Install"] 에 직접 넣은 함수가 우선(기존 규약). 호출 기록 = world.requestsTo("Mod.Install") 등(기존).
--   · 가짜 차량 Attribute: world.addModVehicleModel(차량ID?("Civ_Vehicle_1"), o?) = (모델, 좌석 표)(world.addVehicleModel + 개조 Attribute. o = { position, yaw, owner = UserId(Attr OwnerUserId), default, mods = { modId... }, mounted = 차량 무기 ID,
--     camoColor = Color3, camoMaterial = 이름, attrs }) · world.setVehicleMods(차량, { modId... } | nil)(Data/Mods.List 순서로 쉼표 문자열) · world.setMountedWeapon(차량, 차량 무기 ID | nil) · world.setCamo(차량, Color3 | nil, 재질 이름 | nil) =
--     서버가 바꾼 것처럼 Attribute 를 쓰고 같은 프레임의 갱신까지 처리한다.
--   · world.player.UserId 가 비어 있으면 BuildWorld.LOCAL_USER_ID(1001)로 채운다 · world.modOpts.
-- 흉내 내지 않는 것: 서버의 검증·부품 소모(서버 시험이 본다), 실제 렌더링.

local MapWorld = require("./MapWorld")
local BuildWorld = require("./BuildWorld")

local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame

local ModWorld = {}

ModWorld.SITE = table.freeze({ -600, -600 }) -- 개조 시험 자리(x, z, 시험 편의 값. 기본 계획의 집·기지·스폰 점·건설 시험 자리와 모두 멀다 — modworld.spec 이 확인한다)
ModWorld.NEAR_OFFSET = table.freeze({ 8, 0 }) -- addModVehicle(near) 기본 오프셋(수평 x, z. Config.Mod.Install.Range 안이고 캐릭터와 겹치지 않는다, 시험 편의 값)
ModWorld.VEHICLE_RISE = 5 -- 차량 기본 높이(지면 위 studs, 10a 시험과 같다, 시험 편의 값)
ModWorld.DEFAULT_VEHICLE = "Civ_Vehicle_1" -- 기본 차량 ID(Names.Item.Civ_Vehicle_1)
ModWorld.TERRAIN_COLORS =
	table.freeze({ -- 가짜 Terrain:GetMaterialColor 기본 색(0~255 RGB, 시험 편의 값. 게임 수치 아님)
		Grass = table.freeze({ 40, 130, 40 }),
		Sand = table.freeze({ 200, 180, 120 }),
		Rock = table.freeze({ 100, 100, 100 }),
	})
ModWorld.FALLBACK_TERRAIN_COLOR = table.freeze({ 128, 128, 128 }) -- 표에 없는 재질의 Terrain 색(시험 편의 값)

local REMOTE_GET_STATE = "Mod.GetState" -- Names.Remote.ModGetState (일치는 modworld.spec 이 본다)
local REMOTE_INSTALL = "Mod.Install" -- Names.Remote.ModInstall
local GROUND_PART_NAME = "CamoGround" -- 위장막 지면 Raycast 결과 Instance 이름(시험 편의 값)
local DEFAULT_FARMED_SOURCE = "Farmed" -- giveLoadoutWeapon 기본 출처(Names.WeaponSource.Farmed)
local DEFAULT_CAMO_COLOR = table.freeze({ 90, 160, 60 }) -- 위장막 지면 파트 기본 색(0~255 RGB, 시험 편의 값)

local function isFinite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

----------------------------------------------------------------------
-- 순수 도우미
----------------------------------------------------------------------

-- Mod.GetState 스냅샷 표(클라이언트가 받는 모양). o = { Seq, Target, TargetVehicleId, Installed, CooldownEndsAt, OwnedWeapons }. Seq 를 생략하면 1.
function ModWorld.snapshot(o)
	o = o or {}
	return {
		Seq = o.Seq or 1,
		Target = o.Target,
		TargetVehicleId = o.TargetVehicleId,
		Installed = o.Installed ~= nil and table.clone(o.Installed) or {},
		CooldownEndsAt = o.CooldownEndsAt or 0,
		OwnedWeapons = o.OwnedWeapons ~= nil and table.clone(o.OwnedWeapons) or {},
	}
end

-- modIds 를 order(Data/Mods.List) 순서의 쉼표 문자열로(없는 ID 는 버리고 중복은 한 번). 하나도 없으면 nil(= Attribute 를 지운다).
function ModWorld.modsString(order, modIds)
	local present = {}
	for _, id in modIds or {} do
		present[id] = true
	end
	local out = {}
	for _, id in order do
		if present[id] then
			table.insert(out, id)
		end
	end
	if #out == 0 then
		return nil
	end
	return table.concat(out, ",")
end

-- Attr VehicleMods 문자열 → 목록(없거나 빈 문자열이면 빈 목록)
function ModWorld.splitMods(value)
	local out = {}
	if type(value) ~= "string" or value == "" then
		return out
	end
	for _, id in string.split(value, ",") do
		if id ~= "" then
			table.insert(out, id)
		end
	end
	return out
end

----------------------------------------------------------------------
-- 서버 설치(ServiceWorld.new 가 opts.mod 일 때 10a 파밍 부품 설치 직후, 모듈을 읽기 전에 한 번 부른다)
----------------------------------------------------------------------
function ModWorld.installServer(world, modOpts)
	world.modOpts = modOpts
	if world.farmGroundY == nil or world.setRaycastHandler == nil or world.addCivilian == nil then
		error(
			"opts.mod: 10a 파밍 부품(→ 6b 투사체 → 6a 차량)이 필요하다(opts.farm = false 와는 함께 못 쓴다)",
			3
		)
	end
	local Enum = world.Enum

	-- 모듈은 여기서 미리 읽어 둔다(처음 읽는 require 는 yield 하는데 서버 콜백 안에서 불리는 훅이 있다)
	local Names = world.load("Shared/Names")
	local ModsData = world.load("Shared/Data/Mods")
	local VehiclesData = world.load("Shared/Data/Vehicles")
	world.load("Shared/Assets/Build")

	local calls = {}
	local state = { surface = modOpts.camoGround, part = nil, userHandler = nil, terrainColors = {} }

	local function config()
		return world.Config.Mod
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

	function world.modCalls(remote)
		local want = resolve(remote)
		local out = {}
		for _, call in calls do
			if want == nil or call.Remote == want then
				table.insert(out, call)
			end
		end
		return out
	end

	function world.clearModCalls()
		table.clear(calls)
	end

	----- 위장막 지면(아래로 향한 Raycast) -----
	local terrain = world.workspace:FindFirstChild("Terrain")

	local function terrainColor(material)
		local name = material.Name
		local override = state.terrainColors[name]
		if override ~= nil then
			return override
		end
		local rgb = ModWorld.TERRAIN_COLORS[name] or ModWorld.FALLBACK_TERRAIN_COLOR
		return MapWorld.Color3.fromRGB(rgb[1], rgb[2], rgb[3])
	end

	if terrain ~= nil and terrain.GetMaterialColor == nil then
		terrain.GetMaterialColor = function(_self, material)
			return terrainColor(material)
		end
	end

	function world.setTerrainColor(materialName, color)
		if type(materialName) ~= "string" then
			error("world.setTerrainColor: 재질 이름(문자열)이 필요하다", 2)
		end
		state.terrainColors[materialName] = color
	end

	function world.setCamoSurface(value)
		if value ~= nil and value ~= false and type(value) ~= "table" and type(value) ~= "function" then
			error("world.setCamoSurface: nil | false | 표 | 함수 여야 한다", 2)
		end
		state.surface = value
	end

	local function surfacePart()
		if state.part == nil then
			local part = world.newInstance("Part", GROUND_PART_NAME)
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.Parent = world.workspace
			state.part = part
		end
		return state.part
	end

	local function colorOf(setting)
		if setting.Color ~= nil then
			return setting.Color
		end
		return MapWorld.Color3.fromRGB(DEFAULT_CAMO_COLOR[1], DEFAULT_CAMO_COLOR[2], DEFAULT_CAMO_COLOR[3])
	end

	local function surfaceAnswer(origin, direction)
		local setting = state.surface
		if setting == nil or direction.Y >= 0 then
			return nil
		end
		if type(setting) == "function" then
			setting = setting(origin.X, origin.Z)
			if setting == nil then
				return nil
			end
		end
		if setting == false then
			return false
		end
		local top = setting.Y or world.farmGroundY()
		local t = (top - origin.Y) / direction.Y
		if t < 0 or t > 1 then
			return nil
		end
		local material = setting.Material
		if type(material) == "string" then
			material = Enum.Material[material]
		end
		material = material or Enum.Material.Plastic
		local instance
		if setting.Terrain == true then
			if terrain == nil then
				error("setCamoSurface: 가짜 workspace 에 Terrain 이 없다", 2)
			end
			instance = terrain
		else
			instance = surfacePart()
			instance.Color = colorOf(setting)
			instance.Material = material
			instance.CFrame = CFrame.new(0, top - 0.5, 0)
		end
		return {
			Instance = instance,
			Position = origin + direction * t,
			Normal = Vector3.new(0, 1, 0),
			Distance = t * direction.Magnitude,
			Material = material,
		}
	end

	-- 10a 지면 주입 핸들러보다 앞에 끼운다(farm 의 userHandler 자리). 시험이 world.setRaycastHandler 로 정한 핸들러가 이 층보다 먼저다.
	local farmSetHandler = world.setRaycastHandler
	farmSetHandler(function(origin, direction, params, index)
		if state.userHandler ~= nil then
			local answer = state.userHandler(origin, direction, params, index)
			if answer ~= nil then
				return answer
			end
		end
		return surfaceAnswer(origin, direction)
	end)
	function world.setRaycastHandler(fn)
		state.userHandler = fn
	end

	----- 자리·캐릭터 -----
	function world.modSite(dx, dz)
		return Vector3.new(ModWorld.SITE[1] + (dx or 0), world.farmGroundY(), ModWorld.SITE[2] + (dz or 0))
	end

	local function rootAt(x, z)
		return Vector3.new(x, world.farmGroundY() + world.Config.Farm.Summon.RootToFoot, z)
	end

	function world.addModder(name, dx, dz)
		local site = world.modSite(dx, dz)
		return world.addCivilian(name, rootAt(site.X, site.Z))
	end

	function world.addModSoldier(name, dx, dz)
		local site = world.modSite(dx, dz)
		local player = world.addPlayer(name)
		local model = world.addHuman(player, { faction = "Military", position = rootAt(site.X, site.Z) })
		return player, model
	end

	----- 차량 -----
	local function vehicleService()
		local service = world.Services ~= nil and world.Services.VehicleService or nil
		if service == nil or type(service.summonForTest) ~= "function" then
			error("진짜 VehicleService 가 없다(opts.services 에 VehicleService 를 넣는다)", 3)
		end
		return service
	end

	function world.addModVehicle(vehicleId, o)
		o = o or {}
		local service = vehicleService()
		local id = vehicleId or ModWorld.DEFAULT_VEHICLE
		local position = o.position
		if position == nil then
			local base
			if o.near ~= nil then
				if o.near.Character == nil or o.near.Character.PrimaryPart == nil then
					error(
						"world.addModVehicle: near 플레이어에게 캐릭터가 없다: " .. tostring(o.near.Name),
						2
					)
				end
				base = o.near.Character.PrimaryPart.Position
			else
				base = world.modSite()
			end
			local offset = o.offset or ModWorld.NEAR_OFFSET
			position = Vector3.new(base.X + offset[1], world.farmGroundY() + ModWorld.VEHICLE_RISE, base.Z + offset[2])
		end
		local cframe = CFrame.new(position) * CFrame.Angles(0, math.rad(o.yaw or 0), 0)
		local model = service.summonForTest(id, cframe, { Owner = o.owner, Default = o.default })
		if model == nil then
			error("world.addModVehicle: 차량을 만들지 못했다: " .. tostring(id), 2)
		end
		return model
	end

	function world.addDefaultVehicle(vehicleId, o)
		local options = table.clone(o or {})
		options.default = true
		return world.addModVehicle(vehicleId, options)
	end

	function world.moveVehicleTo(vehicle, position)
		local primary = vehicle.PrimaryPart
		world.setVehicleCFrame(vehicle, CFrame.new(position) * primary.CFrame.Rotation)
	end

	local function seatNames(vehicle)
		local id = vehicle:GetAttribute(Names.Attr.VehicleId)
		local info = VehiclesData.Info[id]
		if info == nil then
			error("world.boardDriver: 차량 ID 를 알 수 없다: " .. tostring(id), 3)
		end
		return info.Seats
	end

	function world.boardDriver(player, vehicle)
		return world.boardVehicle(player, vehicle, seatNames(vehicle).Driver)
	end

	function world.boardPassenger(player, vehicle, index)
		local seats = seatNames(vehicle)
		local name = seats.Passengers[index or 1]
		if name == nil then
			error("world.boardPassenger: 그 번호의 승객석이 없다: " .. tostring(index or 1), 2)
		end
		return world.boardVehicle(player, vehicle, name)
	end

	function world.despawnModVehicle(vehicle, reason)
		return vehicleService().despawn(vehicle, reason or "Server")
	end

	function world.wreckVehicle(vehicle)
		return vehicleService().damage(vehicle, 1e9, { Kind = "Environment" })
	end

	----- 부품·해금 -----
	function world.grantMod(player, modId, count)
		local granted = 0
		for _ = 1, count or 1 do
			local ok = world.grantFarm(player, "Mod", modId)
			if not ok then
				break
			end
			granted += 1
		end
		return granted
	end

	function world.modParts(player, modId)
		local mods = world.farmInventory(player).Mods
		if modId == nil then
			return table.clone(mods)
		end
		return mods[modId] or 0
	end

	function world.unlockMod(player, modId)
		world.unlock(player, modId)
	end

	function world.unlockWeapon(player, weaponId)
		world.unlock(player, weaponId)
	end

	function world.giveLoadoutWeapon(player, weaponId, source)
		local service = world.Services ~= nil and world.Services.WeaponService or nil
		if service == nil then
			error("WeaponService 가 없다(opts.services 에 WeaponService 를 넣는다)", 2)
		end
		local ok, code = service.giveWeapon(player, weaponId, source or DEFAULT_FARMED_SOURCE)
		if not ok then
			error("world.giveLoadoutWeapon: 무기를 못 줬다: " .. tostring(code), 2)
		end
	end

	----- 서비스·읽기 -----
	function world.modService()
		local service = world.Services ~= nil and world.Services.ModService or nil
		if service == nil then
			error("ModService 가 없다(opts.services 에 ModService 를 넣는다)", 3)
		end
		return service
	end

	function world.modCounters()
		return world.modService().getCounters()
	end

	function world.modsOf(vehicle)
		return ModWorld.splitMods(vehicle:GetAttribute(Names.Attr.VehicleMods))
	end

	function world.mountedWeapon(vehicle)
		return vehicle:GetAttribute(Names.Attr.MountedWeapon)
	end

	function world.camoOf(vehicle)
		return vehicle:GetAttribute(Names.Attr.CamoColor), vehicle:GetAttribute(Names.Attr.CamoMaterial)
	end

	function world.mountVisuals(vehicle)
		local out = {}
		local asset = config().WeaponMount.VisualAsset
		for _, descendant in vehicle:GetDescendants() do
			if descendant:IsA("Model") and descendant:GetAttribute("AssetId") == asset then
				table.insert(out, descendant)
			end
		end
		return out
	end

	----- 리모트 도우미 -----
	function world.modInstall(player, ...)
		return invoke(player, REMOTE_INSTALL, ...)
	end

	function world.modGetState(player, ...)
		return invoke(player, REMOTE_GET_STATE, ...)
	end

	----- 거치 무기 발사 -----
	function world.fireMounted(player, direction, slot)
		return world.fireVehicle(player, slot or 1, direction or Vector3.new(0, 0, -1))
	end

	function world.mountedShots()
		return world.shots()
	end

	----- 시계 -----
	function world.stepModTime(seconds, tick)
		if not isFinite(seconds) or seconds < 0 then
			error("world.stepModTime: 시간은 0 이상의 유한한 숫자여야 한다", 2)
		end
		world.step(seconds, tick or config().Camo.TickInterval)
	end

	function world.stepCamo(count)
		local interval = config().Camo.TickInterval
		for _ = 1, count or 1 do
			world.step(interval, interval)
		end
	end

	-- 모드 목록 순서(Data/Mods.List)는 ModsData 가 정한다. 시험이 읽을 수 있게 노출한다.
	world.modList = ModsData.List
end

----------------------------------------------------------------------
-- 클라이언트 설치(ClientWorld.new 가 opts.mod 일 때 10a 파밍 클라이언트 부품 설치 뒤 한 번 부른다).
-- hooks = { newSignal, flush, workspace, loadShared(name), controllers(opts.controllers 목록) }
----------------------------------------------------------------------
function ModWorld.installClient(world, modOpts, hooks)
	world.modOpts = modOpts
	if world.player.UserId == nil then
		world.player.UserId = BuildWorld.LOCAL_USER_ID -- 내 소환 차량 판별(Attr OwnerUserId 비교)용. 건설 부품과 같은 값
	end
	local state = { snapshot = nil, seq = 0, install = { true, "Ok" } }

	function world.modSnapshot(o)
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
		return ModWorld.snapshot(copy)
	end

	-- Mod.GetState 의 응답: 표(그대로) | 함수(부를 때마다) | false(= nil 응답: 민간인·살아 있음이 아님) | nil(= 호출마다 새 스냅샷)
	function world.setModSnapshot(value)
		state.snapshot = value
	end

	function world.setModInstallResult(ok, code)
		state.install = { ok, code }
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
					return world.modSnapshot()
				end
			elseif name == REMOTE_INSTALL then
				return function()
					return state.install[1], state.install[2]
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

	----- 가짜 차량 Attribute -----
	local function names()
		return hooks.loadShared("Names")
	end

	-- 서버가 바꾼 것처럼 쓴다(같은 프레임의 갱신까지 처리)
	function world.setVehicleMods(vehicle, modIds)
		local order = hooks.loadShared("Data/Mods").List
		vehicle:SetAttribute(names().Attr.VehicleMods, ModWorld.modsString(order, modIds))
		hooks.flush()
	end

	function world.setMountedWeapon(vehicle, vehicleWeaponId)
		vehicle:SetAttribute(names().Attr.MountedWeapon, vehicleWeaponId)
		hooks.flush()
	end

	function world.setCamo(vehicle, color, material)
		vehicle:SetAttribute(names().Attr.CamoColor, color)
		vehicle:SetAttribute(names().Attr.CamoMaterial, material)
		hooks.flush()
	end

	function world.addModVehicleModel(vehicleId, o)
		o = o or {}
		local attr = names().Attr
		local attrs = table.clone(o.attrs or {})
		if o.owner ~= nil then
			attrs[attr.OwnerUserId] = o.owner
		end
		if o.mods ~= nil then
			attrs[attr.VehicleMods] = ModWorld.modsString(hooks.loadShared("Data/Mods").List, o.mods)
		end
		if o.mounted ~= nil then
			attrs[attr.MountedWeapon] = o.mounted
		end
		if o.camoColor ~= nil then
			attrs[attr.CamoColor] = o.camoColor
		end
		if o.camoMaterial ~= nil then
			attrs[attr.CamoMaterial] = o.camoMaterial
		end
		return world.addVehicleModel(vehicleId or ModWorld.DEFAULT_VEHICLE, {
			position = o.position,
			yaw = o.yaw,
			default = o.default,
			parent = o.parent,
			tagged = o.tagged,
			attrs = attrs,
		})
	end
end

ModWorld.REMOTE_GET_STATE = REMOTE_GET_STATE
ModWorld.REMOTE_INSTALL = REMOTE_INSTALL
ModWorld.isFinite = isFinite

return ModWorld
