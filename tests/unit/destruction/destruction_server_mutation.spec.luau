--!nonstrict
-- 9a 서버 연결부 변이 시험(계약 §9.2): 핵심 줄을 일부러 망가뜨린 DestructionService·순수 규칙(Support·RestorePlan) 사본이 "잡히는지" 확인한다.
-- 서비스는 Roblox 연결부라서 변이한 소스를 ServiceWorld 의 가짜 세계에서 world.runSource 로 실행하고(나머지는 원본), 순수 규칙은 opts.patches 로 변이 사본의 함수를 얹는다(base_server_mutation 과 같은 방식).
-- 각 변이체마다 같은 시나리오를 원본과 변이체에 돌려서 원본은 기대값과 같고 변이체는 달라야 한다.
--    1 소총(Bullet) 경로 허용(종류 거름 삭제)               → 소총 종류의 폭발이 건물을 뚫는다
--    2 방공 포탄(Explosion) 종류 허용                        → 방공 포탄이 건물을 뚫는다
--    3 지지 붕괴 삭제(직접 제거만)                           → 코어 하나를 뜯어도 위층 코어가 안 무너진다
--    4 접지 판정 반전(순수 Support)                          → 벽 조각 하나를 뜯었는데 건물 전체가 무너진다
--    5 복구 삭제(복구 틱이 아무것도 안 함)                   → 30분이 지나도 건물이 원상이 안 된다
--    6 분할 상한 삭제(Evict 무시)                            → MaxFracturedBuildings 를 넘어도 가장 오래된 건물이 그대로다
--    7 복구 타이머 연장 허용(순수 RestorePlan)               → 추가 피해가 복구 시각을 늘린다
--    8 프록시 숨김 삭제(즉시 분할)                           → 조각이 생겨도 프록시가 겹쳐 보인다
--    9 프록시 숨김 삭제(시간 분할)                           → 큰 건물이 분할돼도 프록시가 겹쳐 보인다
--   10 복구 때 Epoch 올림 삭제                               → 분할 중 복구해도 낡은 작업이 끝까지 돌아 건물이 다시 부서진 모양이 된다
--   11 분할 중 이미 죽은 조각도 만든다                       → 분할 중 추가 피해로 죽은 조각의 파트가 나타난다
--   12 이중 피해 허용(근접이 기지 구조물을 직접 부숨)        → 구조물 조각이 BaseService HP 경로 말고 근접으로도 떨어진다
--   13 기지 HP → 조각 연동 삭제                              → 구조물 HP 가 줄어도 조각이 그대로다
--   14 BaseRebuilt 복원 삭제                                 → 기지가 재건돼도 구조물 조각이 그대로다
--   15 Debug.Disabled 검사 삭제(폭발)                        → 건물 파괴 끄기를 켜도 폭발이 건물을 뚫는다
--   16 복구 때 프록시 복원 삭제                              → 원상 복구했는데 프록시가 안 보인다
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local Mutate = require("../../support/Mutate")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local Cfg = t.load("shared/Config/Destruction")
	local BaseCfg = t.load("shared/Config/Base")
	local SERVICES = {
		"FactionService",
		"RelationService",
		"CombatService",
		"VehicleService",
		"ProjectileService",
		"BaseService",
		"DestructionService",
	}
	local SERVICE_SOURCE = "src/server/Services/DestructionService.luau"
	local LOGIC = {
		Support = "src/shared/Logic/Support.luau",
		RestorePlan = "src/shared/Logic/RestorePlan.luau",
	}
	local GROUND = 20
	local HEAVY = { Kind = "Heavy" }
	local RESTORE = Cfg.RestoreSeconds

	-- mutation = { Service = true | Logic = 이름, Edits = { { 찾을 문자열, 바꿀 문자열 }, ... } } (없으면 원본). config = Destruction 섹션 수정 함수(선택)
	local function newWorld(mutation, config)
		local patches = nil
		if mutation ~= nil and mutation.Logic ~= nil then
			patches = {
				["Shared/Logic/" .. mutation.Logic] = function(module)
					local source = t.readFile(LOGIC[mutation.Logic])
					for _, edit in mutation.Edits do
						source = Mutate.source(source, edit[1], edit[2])
					end
					local luau = require("@lune/luau")
					local mutant = luau.load(source, { debugName = "@mutant:" .. mutation.Logic })()
					for key, value in mutant do
						module[key] = value
					end
				end,
			}
		end
		local world = ServiceWorld.new({
			services = SERVICES,
			destruction = true,
			config = if config ~= nil then config else nil,
			patches = patches,
			overrides = function(w)
				local overrides = {}
				if mutation ~= nil and mutation.Service then
					local source = t.readFile(SERVICE_SOURCE)
					for _, edit in mutation.Edits do
						source = Mutate.source(source, edit[1], edit[2])
					end
					overrides.DestructionService = w.runSource(source, w.servicesFolder)
				end
				return overrides
			end,
		})
		expect(world.init()).toBeNil()
		expect(world.start()).toBeNil()
		world.addGround(GROUND)
		world.D = world.Services.DestructionService
		world.Base = world.Services.BaseService
		return world
	end

	local function blastAtCenter(world, key, radius, kind)
		world.explode({ Position = world.buildingCenter(world.buildingId(key)), Radius = radius, Kind = kind })
	end

	-- 건물 로컬 점(바닥 중심 원점)에 폭발. Yaw 90 인 Mid 의 좌표 변환을 위해 계획의 Yaw 를 쓴다.
	local function blastLocal(world, id, localPoint, radius)
		local record = world.buildingRecord(id)
		local BuildingManifest = world.load("Shared/Logic/BuildingManifest")
		local pose = { X = record.Center.x, Y = GROUND, Z = record.Center.z, Yaw = record.Yaw }
		local point = BuildingManifest.toWorld(pose, localPoint)
		world.explode({ Position = Vector3.new(point.x, point.y, point.z), Radius = radius })
	end

	local function lastRemoved(world)
		local signals = world.removedSignals()
		return signals[#signals]
	end

	local function sortedCauses(world, siteId)
		local set, list = {}, {}
		for _, record in world.removedSignals() do
			if record.SiteId == siteId and not set[record.Cause] then
				set[record.Cause] = true
				table.insert(list, record.Cause)
			end
		end
		table.sort(list)
		return table.concat(list, ",")
	end

	local KIND_LINE = "if Config.Destruction.Blast.Kinds[kind] ~= true then"
	local TWO_HOUSE_LIMIT = function(section)
		section.Fracture.MaxFracturedBuildings = 1
	end

	local CASES = {
		{
			Name = "소총(Bullet) 종류 거름을 지우면 소총 폭발이 건물을 뚫는다",
			Mutation = { Service = true, Edits = { { KIND_LINE, "if false then" } } },
			Expected = "Intact",
			Run = function(world)
				blastAtCenter(world, "Low", 16, "Bullet")
				return world.siteInfo(world.buildingId("Low")).State
			end,
		},
		{
			Name = "방공 포탄(Explosion) 종류를 허용하면 방공 포탄이 건물을 뚫는다",
			Mutation = { Service = true, Edits = { { KIND_LINE, 'if kind == "Bullet" then' } } },
			Expected = "Intact",
			Run = function(world)
				blastAtCenter(world, "Low", 16, "Explosion")
				return world.siteInfo(world.buildingId("Low")).State
			end,
		},
		{
			Name = "지지 붕괴(Support.remove)를 직접 제거만 하게 바꾸면 코어를 뜯어도 위층 코어가 안 무너진다",
			Mutation = {
				Service = true,
				Edits = {
					{
						"local collapsed = Support.remove(index, alive, direct)",
						"for _, removedIndex in direct do alive[removedIndex] = false end local collapsed: { number } = {}",
					},
				},
			},
			Expected = { 5, 108 },
			Run = function(world)
				local id = world.buildingId("Mid")
				blastLocal(world, id, { x = 0, y = 6, z = 0 }, 2) -- 1층 코어
				return { lastRemoved(world).Collapsed, world.siteInfo(id).AliveCount }
			end,
		},
		{
			Name = "접지 판정을 반전하면 벽 조각 하나를 뜯었는데 서 있는 조각이 모두 무너진다",
			Mutation = {
				Logic = "Support",
				Edits = {
					{
						"for _, i in index.Grounded do\n\t\tif alive[i] == true and not visited[i] then",
						"for _, i in index.Grounded do\n\t\tif alive[i] ~= true and not visited[i] then",
					},
				},
			},
			Expected = { 1, 0 },
			Run = function(world)
				local id = world.buildingId("Mid")
				blastLocal(world, id, { x = 0, y = 6, z = -18 }, 1.5) -- 1층 북쪽 벽 한 조각
				local last = lastRemoved(world)
				return { last.Removed, last.Collapsed }
			end,
		},
		{
			Name = "복구 틱이 아무것도 안 하면 30분이 지나도 건물이 원상이 안 된다",
			Mutation = {
				Service = true,
				Edits = {
					{
						"for _, siteId in RestorePlan.due(restorePlan, restoreConfig(), serverNow()) do",
						"for _, siteId in {} :: { string } do",
					},
				},
			},
			Expected = "Intact",
			Run = function(world)
				blastAtCenter(world, "House", 2)
				world.fastForward(RESTORE)
				return world.siteInfo(world.buildingId("House")).State
			end,
		},
		{
			Name = "분할 상한 초과 처리(Evict)를 지우면 MaxFracturedBuildings 를 넘어도 가장 오래된 건물이 그대로다",
			Mutation = {
				Service = true,
				Edits = { { "for _, evictedId in mark.Evict do", "for _, evictedId in {} :: { string } do" } },
			},
			Config = TWO_HOUSE_LIMIT,
			Expected = "Intact",
			Run = function(world)
				blastAtCenter(world, "House", 2)
				world.advance(1)
				blastAtCenter(world, "Low", 2)
				return world.siteInfo(world.buildingId("House")).State
			end,
		},
		{
			Name = "복구 타이머 연장을 허용하면 추가 피해가 복구 시각을 늘린다(순수 RestorePlan)",
			Mutation = {
				Logic = "RestorePlan",
				Edits = { { "if plan.Entries[id] ~= nil or not isFinite(now) then", "if not isFinite(now) then" } },
			},
			Expected = RESTORE,
			Run = function(world)
				local id = world.buildingId("House")
				local first = world.serverTime
				blastAtCenter(world, "House", 2)
				world.fastForward(600)
				blastAtCenter(world, "House", 16) -- 600 초 뒤 또 맞는다
				return world.siteInfo(id).RestoreAt - first
			end,
		},
		{
			Name = "즉시 분할에서 프록시 숨김을 지우면 조각이 생겨도 프록시가 그대로 보인다",
			Mutation = {
				Service = true,
				Edits = { { "PieceFactory.hideProxy(site)\n\t\tsite.Folder = folder", "site.Folder = folder" } },
			},
			Expected = Cfg.Fracture.ProxyHiddenTransparency,
			Run = function(world)
				blastAtCenter(world, "House", 2)
				return world.proxy(world.buildingId("House")).Transparency
			end,
		},
		{
			Name = "시간 분할이 끝날 때 프록시 숨김을 지우면 큰 건물의 프록시가 그대로 보인다",
			Mutation = {
				Service = true,
				Edits = {
					{
						"PieceFactory.hideProxy(site) -- 마지막 조각을 만든 뒤에 프록시를 숨긴다",
						"-- (변이) 프록시 숨김 삭제",
					},
				},
			},
			Expected = Cfg.Fracture.ProxyHiddenTransparency,
			Run = function(world)
				blastAtCenter(world, "High", 2)
				world.stepDestruction(1)
				return world.proxy(world.buildingId("High")).Transparency
			end,
		},
		{
			Name = "복구 때 Epoch 를 안 올리면 분할 중 복구해도 낡은 작업이 끝까지 돌아 건물이 다시 부서진 모양이 된다",
			Mutation = {
				Service = true,
				Edits = { { "site.Epoch += 1\n\tPieceFactory.showProxy(site)", "PieceFactory.showProxy(site)" } },
			},
			Expected = { "Intact", 0 },
			Run = function(world)
				local id = world.buildingId("High")
				blastAtCenter(world, "High", 2)
				world.D.restoreSite(id)
				world.stepDestruction(2)
				return { world.siteInfo(id).State, world.proxy(id).Transparency }
			end,
		},
		{
			Name = "분할 중 이미 죽은 조각도 만들면 추가 피해로 죽은 조각의 파트가 나타난다",
			Mutation = {
				Service = true,
				Edits = {
					{
						"if alive ~= nil and alive[index] == true and site.Parts[index] == nil then",
						"if alive ~= nil and site.Parts[index] == nil then",
					},
				},
			},
			Expected = 0,
			Run = function(world)
				local id = world.buildingId("High")
				blastAtCenter(world, "High", 2) -- 분할 시작(코어 연쇄로 위쪽 코어가 먼저 죽는다)
				world.stepDestruction(1)
				return world.pieceCount(id) - world.siteInfo(id).AliveCount
			end,
		},
		{
			Name = "근접이 기지 구조물을 직접 부수게 하면(이중 피해) 구조물 조각이 Melee 로도 떨어진다",
			Mutation = {
				Service = true,
				Edits = {
					{
						"local ordered = sortByDistance(candidates, origin, false)",
						"local ordered = sortByDistance(candidates, origin, true)",
					},
				},
			},
			Expected = "BaseHp",
			Run = function(world)
				local monster = world.addMonster({
					Position = Vector3.new(1000, 40, 1045),
					MonsterId = "Bio_Land_T1",
					Health = 60000,
				})
				world.monsterAttack(
					monster,
					{ Origin = Vector3.new(1000, 30, 1045), Direction = Vector3.new(0, 0, -1), Range = 30 }
				)
				return sortedCauses(world, "BaseA/Hq")
			end,
		},
		{
			Name = "기지 HP → 조각 연동을 지우면 구조물 HP 가 줄어도 조각이 그대로다",
			Mutation = {
				Service = true,
				Edits = {
					{
						"damagePieces(site, selection.Removed, CAUSE_BASE_HP, impact)",
						"local _ = selection",
					},
				},
			},
			Expected = true,
			Run = function(world)
				world.Base.damageStructure("BaseA/Hq", 2000, HEAVY)
				return world.siteInfo("BaseA/Hq").AliveCount < 38
			end,
		},
		{
			Name = "BaseRebuilt 복원을 지우면 기지가 재건돼도 구조물 조각이 그대로다",
			Mutation = {
				Service = true,
				Edits = {
					{
						"restoreSite(site.Id) -- 별도 30분 타이머는 없다: 기지 재건 신호가 복구 시각이다",
						"local _ = site.Id",
					},
				},
			},
			Expected = "Intact",
			Run = function(world)
				world.Base.damageStructure("BaseA/Hq", 4000, HEAVY)
				world.Base.damageStructure("BaseA/BarracksA", 2000, HEAVY)
				world.Base.damageStructure("BaseA/Garage", 150, HEAVY) -- 합계 절반: 반파
				world.fastForward(BaseCfg.RebuildSeconds)
				return world.siteInfo("BaseA/Hq").State
			end,
		},
		{
			Name = "폭발 입력의 Debug.Destruction.Disabled 검사를 지우면 건물 파괴 끄기를 켜도 건물이 뚫린다",
			Mutation = {
				Service = true,
				Edits = { { "if isDisabled() then\n\t\tignoreBlast(IGNORED_DISABLED)\n\t\treturn\n\tend", "" } },
			},
			Config = nil,
			Debug = function(section)
				section.Destruction.Disabled = true
			end,
			Expected = "Intact",
			Run = function(world)
				blastAtCenter(world, "Low", 16)
				return world.siteInfo(world.buildingId("Low")).State
			end,
		},
		{
			Name = "복구 때 프록시 복원을 지우면 원상 복구했는데 프록시가 안 보인다",
			Mutation = {
				Service = true,
				Edits = { { "PieceFactory.showProxy(site)\n\tsite.Alive = nil", "site.Alive = nil" } },
			},
			Expected = 0,
			Run = function(world)
				blastAtCenter(world, "House", 2)
				world.fastForward(RESTORE)
				return world.proxy(world.buildingId("House")).Transparency
			end,
		},
	}

	-- Debug 섹션 수정이 필요한 사례는 Config 표에 Destruction·Debug 를 함께 넘긴다
	local function configOf(case)
		if case.Config == nil and case.Debug == nil then
			return nil
		end
		local config = {}
		if case.Config ~= nil then
			config.Destruction = case.Config
		end
		if case.Debug ~= nil then
			config.Debug = case.Debug
		end
		return config
	end

	t.describe("원본은 기대값과 같고 변이체는 달라진다", function()
		for _, case in CASES do
			t.test(case.Name, function()
				local originalWorld = newWorld(nil, configOf(case))
				local original = case.Run(originalWorld)
				expect(original).toEqual(case.Expected)
				expect(#originalWorld.taskErrors).toBe(0)
				local mutantWorld = newWorld(case.Mutation, configOf(case))
				local mutant = case.Run(mutantWorld)
				expect(mutant).never.toEqual(case.Expected)
				expect(#mutantWorld.taskErrors).toBe(0) -- 변이체가 오류로 다른 값을 낸 것이 아니라 규칙이 깨져서 다른 값을 냈다
			end)
		end
	end)

	t.describe("변이 도구 점검: 바꿀 문자열이 소스에 정확히 한 번 있어야 한다", function()
		t.test(
			"모든 변이의 찾을 문자열이 원본 소스에 그대로 있다(소스가 바뀌어도 조용히 무뎌지지 않는다)",
			function()
				for _, case in CASES do
					local mutation = case.Mutation
					local path = if mutation.Service then SERVICE_SOURCE else LOGIC[mutation.Logic]
					local source = t.readFile(path)
					for _, edit in mutation.Edits do
						expect(function()
							Mutate.source(source, edit[1], edit[2])
						end).never.toThrow()
					end
				end
			end
		)
	end)
end
