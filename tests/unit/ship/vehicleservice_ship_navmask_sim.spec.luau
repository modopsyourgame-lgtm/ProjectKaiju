--!nonstrict
-- VehicleService 항행 마스크 제공(Ship.GetNavMask) 시뮬레이션 스펙(실제 VehicleService·Net 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-7a.md §3.6·§6, D-175.
-- 사양 문장: "함선은 기준 미만 구간에 진입할 수 없다." 클라이언트가 해안 앞에서 막으려면 3a 항행 마스크가 필요하다 → 서버가 맵 계획의 항행 격자를 NavPack(1비트/셀 base64)으로 한 번 만들어 캐시해 보낸다.
--   인자는 무시하고(응답에 클라이언트 값 없음) 맵 계획이 없으면 nil, 응답은 NavPack.decode 를 통과하고 모든 셀이 서버 판정(isNavigable)과 같으며, 호출 제한(1/2)과 Init 재호출에도 핸들러는 하나다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local ShipWorld = require("../../support/ShipWorld")
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService" }
	local REMOTE = "Ship.GetNavMask"
	local GRID = ShipWorld.GRID

	local function newWorld()
		local world = ServiceWorld.new({ services = SERVICES, ship = true })
		expect(world.init()).toBeNil()
		world.start()
		world.NavPack = world.load("Shared/Logic/NavPack")
		world.player = world.addShipCaptain("C")
		return world
	end

	local function request(world, ...)
		return world.invoke(world.player, REMOTE, ...)
	end

	-- 격자의 모든 셀 중심(과 셀 안쪽 두 점)에서 마스크가 서버 판정과 같은가
	local function expectMatchesServer(world, mask)
		local map = world.fakes.MapService
		for row = 0, GRID.Rows - 1 do
			for col = 0, GRID.Cols - 1 do
				local x = GRID.OriginX + (col + 0.5) * GRID.CellSize
				local z = GRID.OriginZ + (row + 0.5) * GRID.CellSize
				for _, offset in { { 0, 0 }, { -4, 3 }, { 5, -6 } } do
					local px, pz = x + offset[1], z + offset[2]
					if world.NavPack.isNavigable(mask, px, pz) ~= map.isNavigable(px, pz) then
						expect("셀 불일치 (" .. px .. ", " .. pz .. ")").toBe("일치")
					end
				end
			end
		end
	end

	t.describe("응답 내용", function()
		t.test(
			"NavPack.decode 를 통과하고 격자 정보가 계획과 같으며 모든 셀이 서버 isNavigable 과 일치한다",
			function()
				local world = newWorld()
				world.setNavigable({
					{ minX = 400, maxX = 1000, minZ = 100, maxZ = 600 },
					{ minX = 1100, maxX = 1300, minZ = 700, maxZ = 800 },
				})
				local packed = request(world)
				expect(packed).never.toBeNil()
				expect(packed.Version).toBe(1)
				expect(packed.OriginX).toBe(GRID.OriginX)
				expect(packed.OriginZ).toBe(GRID.OriginZ)
				expect(packed.CellSize).toBe(GRID.CellSize)
				expect(packed.Cols).toBe(GRID.Cols)
				expect(packed.Rows).toBe(GRID.Rows)
				local mask = world.NavPack.decode(packed, world.Config.Ship.NavMaskNet.MaxPayloadChars)
				expect(mask).never.toBeNil()
				expectMatchesServer(world, mask)
				-- 바다·강 클래스만 항행 가능으로 압축한다(육지 0·좁은 강 3 은 아님): 기준 인코더와 같은 문자열
				expect(packed.Data).toBe(
					ShipWorld.packGrid(world.fakes.MapService.getPlan().Terrain.Water, { 1, 2 }).Data
				)
				expect(#packed.Data).toBeLessThan(world.Config.Ship.NavMaskNet.MaxPayloadChars)
			end
		)

		t.test(
			"항행 가능 클래스는 바다(1)와 폭이 충분한 강(2)뿐이다: 좁은 강(3)과 육지(0)는 막힌다",
			function()
				local world = newWorld()
				local plan = world.fakes.MapService.plan
				local classes = table.create(GRID.Cols * GRID.Rows, 0)
				classes[1], classes[2], classes[3], classes[4] = 0, 1, 2, 3
				local bytes = {}
				for index = 1, #classes do
					bytes[index] = string.char(classes[index])
				end
				local water = table.clone(plan.Terrain.Water)
				water.Class = table.concat(bytes)
				local terrain = table.clone(plan.Terrain)
				terrain.Water = table.freeze(water)
				local changed = table.clone(plan)
				changed.Terrain = table.freeze(terrain)
				world.fakes.MapService.plan = table.freeze(changed)
				local mask = world.NavPack.decode(request(world), world.Config.Ship.NavMaskNet.MaxPayloadChars)
				local function at(col)
					return world.NavPack.isNavigable(
						mask,
						GRID.OriginX + (col + 0.5) * GRID.CellSize,
						GRID.OriginZ + GRID.CellSize / 2
					)
				end
				expect({ at(0), at(1), at(2), at(3) }).toEqual({ false, true, true, false })
			end
		)

		t.test(
			"인자는 무시한다(응답에 클라이언트 값이 없다): 이상한 인자를 보내도 같은 응답이다",
			function()
				local world = newWorld()
				local plain = request(world)
				expect(request(world, "아무거나", { Cols = 1 }, 0 / 0)).toBe(plain)
			end
		)
	end)

	t.describe("맵 계획이 없으면 nil", function()
		t.test("계획이 없으면 nil 이고 생기면 응답한다", function()
			local world = newWorld()
			local plan = world.fakes.MapService.plan
			world.fakes.MapService.plan = nil
			expect(request(world)).toBeNil()
			world.fakes.MapService.plan = plan
			expect(request(world)).never.toBeNil()
		end)

		t.test("항행 격자(Terrain.Water)가 없는 계획도 nil 이다(오류로 죽지 않는다)", function()
			local world = newWorld()
			local bare = table.clone(world.fakes.MapService.plan)
			bare.Terrain = nil
			world.fakes.MapService.plan = table.freeze(bare)
			expect(request(world)).toBeNil()
		end)
	end)

	t.describe("캐시", function()
		t.test("두 번째 호출은 같은 캐시(같은 표)이고 계획이 바뀌면 다시 만든다", function()
			local world = newWorld()
			local first = request(world)
			world.advance(2)
			local second = request(world)
			expect(second).toBe(first)
			world.setNavigable({ minX = 700, maxX = 1000, minZ = 100, maxZ = 600 }) -- 계획 참조가 바뀐다
			world.advance(2)
			local third = request(world)
			expect(third).never.toBe(first)
			expect(third.Data).never.toBe(first.Data)
			expectMatchesServer(world, world.NavPack.decode(third))
			world.advance(2)
			expect(request(world)).toBe(third)
		end)
	end)

	t.describe("호출 제한과 수명주기", function()
		t.test(
			"호출 제한 설정은 1초당 1회·연속 2회(Config.Net.RateLimitOverrides)이고 실제로 3 번째 연속 호출은 nil 이다",
			function()
				local world = newWorld()
				expect(world.Config.Net.RateLimitOverrides[REMOTE]).toEqual({ PerSecond = 1, Burst = 2 })
				expect(request(world)).never.toBeNil()
				expect(request(world)).never.toBeNil()
				expect(request(world)).toBeNil() -- 한도 초과
				world.advance(1.5)
				expect(request(world)).never.toBeNil()
			end
		)

		t.test(
			"Init 을 다시 불러도 리모트는 하나이고 핸들러도 하나라 응답이 겹치지 않는다",
			function()
				local world = newWorld()
				local before = request(world)
				world.Services.VehicleService.Init(world.ctx)
				world.advance(2)
				local count = 0
				for _, child in world.ReplicatedStorage:FindFirstChild("Remotes"):GetChildren() do
					if child.Name == REMOTE then
						count += 1
					end
				end
				expect(count).toBe(1)
				local after = request(world)
				expect(after).never.toBeNil()
				expect(after.Data).toBe(before.Data)
			end
		)
	end)
end
