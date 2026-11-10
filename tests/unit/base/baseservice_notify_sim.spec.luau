--!nonstrict
-- BaseService 알림 시뮬레이션 스펙(실제 BaseService·FactionService 소스를 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-8.md §3.8(알림)·§6, 결정 D-207.
-- 사양 문장: "군대는 기지에서 스폰한다 … 기지 구조물 HP 합계가 50% 이하가 되면 반파로 판정하고, 30분 뒤 기지 전체를 원상 재건한다." — 그 소식을 군인에게 알린다.
--   반파·재건 때 군인에게만 Base.StatusChanged(Config.Base.Notify.Factions)·민간인·괴수·진영 미선택에게 안 감·접속자가 없으면 보내지 않음·페이로드 형식·
--   기지 폴더 Attribute 가 이벤트와 일치·늦게 들어온 사람에게 지난 이벤트는 다시 안 감(Attribute 로 동기화)·Init 재호출에 연결 하나.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect

	local Names = t.load("shared/Names")
	local BaseCfg = t.load("shared/Config/Base")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "VehicleService", "ProjectileService", "BaseService" }
	local SOURCE = { Kind = "Melee" }
	local REBUILD = BaseCfg.RebuildSeconds

	local function newWorld(config)
		local world = ServiceWorld.new({ services = SERVICES, base = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.Base = world.Services.BaseService
		return world
	end

	-- 접속해서 진영을 고른다(괴수는 addMonster 가 고른다)
	local function join(world, name, faction)
		local player = world.addPlayer(name)
		if faction ~= nil then
			local ok = world.select(player, faction)
			expect(ok).toBe(true)
		end
		return player
	end

	-- 기지 A 를 정확히 절반(6150/12300)까지 깎아 반파로 만든다
	local function halfDestroy(world, baseId)
		local prefix = baseId .. "/"
		if baseId == "BaseA" then
			world.Base.damageStructure(prefix .. "Hq", 4000, SOURCE)
			world.Base.damageStructure(prefix .. "BarracksA", 2000, SOURCE)
			world.Base.damageStructure(prefix .. "Garage", 150, SOURCE)
		else
			world.Base.damageStructure(prefix .. "Hq", 4000, SOURCE)
			world.Base.damageStructure(prefix .. "Barracks", 2000, SOURCE)
			world.Base.damageStructure(prefix .. "Depot", 1800, SOURCE)
		end
	end

	local function recipientNames(event)
		local names = {}
		for _, player in event.Players do
			table.insert(names, player.Name)
		end
		table.sort(names)
		return names
	end

	t.describe("반파 알림", function()
		t.test("군인에게만 간다: 민간인·괴수·진영 미선택은 받지 않는다", function()
			local world = newWorld()
			join(world, "Soldier1", "Military")
			join(world, "Soldier2", "Military")
			join(world, "Civ", "Civilian")
			join(world, "NoFaction", nil)
			world.addMonster({ Name = "Kaiju" })
			halfDestroy(world, "BaseA")
			local events = world.statusEvents()
			expect(#events).toBe(1) -- 같은 페이로드를 여러 사람에게 한 번에 보낸다
			expect(recipientNames(events[1])).toEqual({ "Soldier1", "Soldier2" })
			expect(world.Base.getCounters().Notified).toBe(1)
		end)

		t.test("페이로드 모양: { BaseId, Event, RebuildAt, ServerTime }", function()
			local world = newWorld()
			join(world, "Soldier", "Military")
			halfDestroy(world, "BaseA")
			local payload = world.statusEvents()[1].Payload
			expect(payload).toEqual({
				BaseId = "BaseA",
				Event = Names.BaseEvent.HalfDestroyed,
				RebuildAt = world.Base.getBaseStatus("BaseA").RebuildAt,
				ServerTime = world.serverTime,
			})
			expect(payload.RebuildAt).toBe(world.serverTime + REBUILD)
		end)

		t.test("접속자가 없으면 보내지 않는다", function()
			local world = newWorld()
			halfDestroy(world, "BaseA")
			expect(#world.statusEvents()).toBe(0)
			expect(world.Base.getCounters().Notified).toBe(0)
			expect(world.Base.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed) -- 상태는 그대로 반파
		end)

		t.test("받을 진영이 아닌 사람만 있어도 보내지 않는다", function()
			local world = newWorld()
			join(world, "Civ", "Civilian")
			halfDestroy(world, "BaseA")
			expect(#world.statusEvents()).toBe(0)
		end)

		t.test("받을 진영은 Config.Base.Notify.Factions 가 정한다(민간인도 켜면 받는다)", function()
			local world = newWorld({
				Base = function(section)
					section.Notify.Factions.Civilian = true
				end,
			})
			join(world, "Soldier", "Military")
			join(world, "Civ", "Civilian")
			halfDestroy(world, "BaseA")
			expect(recipientNames(world.statusEvents()[1])).toEqual({ "Civ", "Soldier" })
		end)

		t.test("나간 사람은 받지 않는다", function()
			local world = newWorld()
			local leaver = join(world, "Leaver", "Military")
			join(world, "Stayer", "Military")
			world.removePlayer(leaver)
			halfDestroy(world, "BaseA")
			expect(recipientNames(world.statusEvents()[1])).toEqual({ "Stayer" })
		end)

		t.test(
			"반파 한 번에 알림 한 번(추가 피해로 다시 나오지 않는다)·기지마다 따로",
			function()
				local world = newWorld()
				join(world, "Soldier", "Military")
				halfDestroy(world, "BaseA")
				world.Base.damageStructure("BaseA/Depot", 1800, SOURCE)
				world.Base.damageStructure("BaseA/Garage", 2350, SOURCE)
				halfDestroy(world, "BaseC")
				local events = world.statusEvents()
				expect(#events).toBe(2)
				expect(events[1].Payload.BaseId).toBe("BaseA")
				expect(events[2].Payload.BaseId).toBe("BaseC")
			end
		)
	end)

	t.describe("재건 알림", function()
		t.test("재건 때 군인에게 Rebuilt(RebuildAt = 0)가 간다", function()
			local world = newWorld()
			join(world, "Soldier", "Military")
			join(world, "Civ", "Civilian")
			halfDestroy(world, "BaseA")
			world.clearStatusEvents()
			world.fastForward(REBUILD)
			local events = world.statusEvents()
			expect(#events).toBe(1)
			expect(recipientNames(events[1])).toEqual({ "Soldier" })
			expect(events[1].Payload).toEqual({
				BaseId = "BaseA",
				Event = Names.BaseEvent.Rebuilt,
				RebuildAt = 0,
				ServerTime = world.serverTime,
			})
		end)

		t.test(
			"반파 중에 들어온 군인은 지난 반파 이벤트를 받지 않고 재건 이벤트만 받는다",
			function()
				local world = newWorld()
				join(world, "Early", "Military")
				halfDestroy(world, "BaseA")
				world.advance(60)
				join(world, "Late", "Military")
				expect(#world.statusEvents()).toBe(1) -- 반파 알림은 이미 지나갔다(늦은 사람은 폴더 Attribute 로 동기화)
				world.fastForward(REBUILD)
				local events = world.statusEvents()
				expect(#events).toBe(2)
				expect(recipientNames(events[2])).toEqual({ "Early", "Late" })
			end
		)
	end)

	t.describe("기지 폴더 Attribute 는 이벤트와 일치한다(접속 늦은 군인의 동기화용)", function()
		t.test("반파: BaseState = HalfDestroyed·BaseRebuildAt = 이벤트의 RebuildAt", function()
			local world = newWorld()
			join(world, "Soldier", "Military")
			halfDestroy(world, "BaseA")
			local payload = world.statusEvents()[1].Payload
			local attrs = world.baseFolderAttrs("BaseA")
			expect(attrs[Names.Attr.BaseState]).toBe(payload.Event)
			expect(attrs[Names.Attr.BaseRebuildAt]).toBe(payload.RebuildAt)
			-- 반파가 아닌 기지는 그대로
			expect(world.baseFolderAttrs("BaseB")[Names.Attr.BaseState]).toBe(Names.BaseState.Intact)
			expect(world.baseFolderAttrs("BaseB")[Names.Attr.BaseRebuildAt]).toBe(0)
		end)

		t.test("재건: BaseState = Intact·BaseRebuildAt = 0 (이벤트와 같은 틱)", function()
			local world = newWorld()
			join(world, "Soldier", "Military")
			halfDestroy(world, "BaseA")
			world.fastForward(REBUILD)
			local events = world.statusEvents()
			expect(events[#events].Payload.Event).toBe(Names.BaseEvent.Rebuilt)
			local attrs = world.baseFolderAttrs("BaseA")
			expect(attrs[Names.Attr.BaseState]).toBe(Names.BaseState.Intact)
			expect(attrs[Names.Attr.BaseRebuildAt]).toBe(0)
		end)

		t.test("알림 대상이 없어도 Attribute 는 쓴다(알림과 무관)", function()
			local world = newWorld()
			halfDestroy(world, "BaseA")
			expect(world.baseFolderAttrs("BaseA")[Names.Attr.BaseState]).toBe(Names.BaseState.HalfDestroyed)
		end)
	end)

	t.describe("연결", function()
		t.test("Init 을 다시 불러도 알림이 중복되지 않는다", function()
			local world = newWorld()
			join(world, "Soldier", "Military")
			world.Base.Init(world.ctx)
			world.Base.Init(world.ctx)
			halfDestroy(world, "BaseA")
			expect(#world.statusEvents()).toBe(1)
			world.fastForward(REBUILD)
			expect(#world.statusEvents()).toBe(2)
		end)

		t.test(
			"Base.StatusChanged 리모트는 Init 에서 미리 만든다(클라이언트가 WaitForChild 한다)",
			function()
				local world = ServiceWorld.new({ services = SERVICES, base = true })
				expect(world.init()).toBeNil()
				expect(world.remote(Names.Remote.BaseStatusChanged)).never.toBeNil()
			end
		)

		t.test(
			"FactionService 가 없으면 알림을 건너뛰고(오류 없음) 상태는 그대로 진행한다",
			function()
				local world = ServiceWorld.new({ services = { "BaseService" }, base = true })
				expect(world.init()).toBeNil()
				world.start()
				world.Services.BaseService.damageStructure("BaseA/Hq", 4000, SOURCE)
				world.Services.BaseService.damageStructure("BaseA/BarracksA", 2000, SOURCE)
				world.Services.BaseService.damageStructure("BaseA/Garage", 150, SOURCE)
				expect(world.Services.BaseService.getBaseStatus("BaseA").State).toBe(Names.BaseState.HalfDestroyed)
				expect(#world.statusEvents()).toBe(0)
			end
		)
	end)
end
