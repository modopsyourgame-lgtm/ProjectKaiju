--!nonstrict
-- VehicleService 민간 소환 배치 시뮬레이션 스펙(실제 VehicleService·FarmPlacement 소스를 ServiceWorld 의 가짜 세계에서 실행, D-020). 계약: docs/stages/stage-10a.md §3.7 ② 배치·§9, 결정 D-252.
-- 사양 문장: "소환은 서버에서만 확정한다." / "3D 디자인 추측 금지." — 민간 차량은 기지 패드가 없어서 소환자 앞 지면의 첫 빈 후보 자리에 놓는다(후보 = Config.Farm.Summon.Candidates, 차량 방향 = 소환자 시선).
--   후보마다 아래로 Raycast(차량 폴더·소환자 캐릭터 제외, 물 포함) → 지면 판정(NoGround → Water → Steep → StepUp → StepDown) → 통과하면 점검 상자(GetPartBoundsInBox, 소환자 캐릭터 제외)의 충돌 파트 수 → Blocked.
--   모두 실패하면 NoSpace(쿨다운·이전 차량은 그대로). 후보 순서·경계의 순수 규칙은 farmsummon.spec 이 본다. 여기서는 연결부가 질의를 어떻게 부르고 결과를 규칙에 어떻게 넘기는지 본다.
-- 가짜 세계: 지면 = 평면(world.setFarmGround 로 높이·법선·물·함수를 주입), 점검 상자는 축 정렬(9a 가짜 상자 질의). 플레이어는 원점(집·기지와 먼 빈 평지)에서 -Z 를 본다.
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local FarmWorld = require("../../support/FarmWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	local FarmCfg = t.load("shared/Config/Farm")
	local FarmSummon = t.load("shared/Logic/FarmSummon")
	local SERVICES =
		{ "FactionService", "RelationService", "CombatService", "WeaponService", "VehicleService", "FarmService" }
	local CAR1 = "Civ_Vehicle_1"
	local SUMMON = FarmCfg.Summon

	local function newWorld(config)
		local world = ServiceWorld.new({ services = SERVICES, farm = true, config = config })
		expect(world.init()).toBeNil()
		world.start()
		world.Vehicle = world.Services.VehicleService
		return world
	end

	local function noCooldown(section)
		section.Summon.Cooldown = 0
	end

	-- 해금한 민간인(집 A 곁)과 소환 결과
	local function civilian(world, name)
		local player, model = world.addCivilian(name or "A", Vector3.new(0, world.farmGroundY() + SUMMON.RootToFoot, 0))
		world.unlock(player, CAR1)
		return player, model
	end

	local function summon(world, player, itemId)
		return world.Vehicle.summon(player, itemId or CAR1)
	end

	local function pivotOf(world, player)
		return world.Vehicle.getOwnedVehicles(player)[1]:GetPivot().Position
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	-- 지금 루트에서 계산한 후보 목록(순수 규칙)
	local function candidatesOf(model)
		local root = model.PrimaryPart
		local look = root.CFrame.LookVector
		local origin = root.Position
		return FarmSummon.candidates(SUMMON, { x = origin.X, y = origin.Y, z = origin.Z }, { x = look.X, z = look.Z })
	end

	-- 후보 n 번 위치에 충돌하는 작은 파트를 둔다(그 후보의 점검 상자만 막는다)
	local function blockCandidate(world, model, index, canCollide)
		local candidate = candidatesOf(model)[index]
		local ground = world.farmGroundY()
		local part =
			world.addPart(Vector3.new(candidate.x, ground + 2, candidate.z), Vector3.new(2, 4, 2), "Blocker" .. index)
		part.CanCollide = canCollide ~= false
		return part
	end

	-- 지면에서 Y 위, 후보 어디든 덮는 큰 벽(모든 점검 상자를 막는다)
	local function wallOverEverything(world, model)
		local at = model.PrimaryPart.Position
		local wall = world.addPart(Vector3.new(at.X, world.farmGroundY() + 5, at.Z), Vector3.new(400, 12, 400), "Wall")
		wall.CanCollide = true
		return wall
	end

	t.describe("첫 후보: 플레이어 앞 지면", function()
		t.test(
			"앞(시선 방향) Forward 만큼 떨어진 지면에 놓고 높이 = 지면 + 몸체 반높이 + SpawnClearance",
			function()
				local world = newWorld()
				local player, model = civilian(world)
				local root = model.PrimaryPart.Position
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				local first = SUMMON.Candidates[1]
				local ground = world.farmGroundY()
				-- Civ_Vehicle_1 몸체 높이 3 → 반높이 1.5
				near(
					pivotOf(world, player),
					root.X,
					ground + 1.5 + world.Config.Vehicle.Summon.SpawnClearance,
					root.Z - first.Forward
				)
				expect(first.Right).toBe(0)
			end
		)

		t.test("차량 방향 = 소환자 루트의 수평 시선(서버가 아는 LookVector)", function()
			local world = newWorld()
			local player, model = civilian(world)
			local root = model.PrimaryPart
			root.CFrame = CFrame.new(root.Position) * CFrame.Angles(0, math.rad(90), 0)
			local look = root.CFrame.LookVector
			expect({ summon(world, player) }).toEqual({ true, "Ok" })
			local vehicle = world.Vehicle.getOwnedVehicles(player)[1]
			local forward = vehicle:GetPivot().LookVector
			expect(forward.X).toBeNear(look.X, 1e-6)
			expect(forward.Z).toBeNear(look.Z, 1e-6)
			-- 위치도 그 방향으로 Forward 만큼
			local first = SUMMON.Candidates[1]
			expect(vehicle:GetPivot().Position.X).toBeNear(root.Position.X + look.X * first.Forward, 1e-6)
			expect(vehicle:GetPivot().Position.Z).toBeNear(root.Position.Z + look.Z * first.Forward, 1e-6)
		end)

		t.test(
			"질의는 후보당 Raycast 1회(아래로, 지면 위 RayStartHeight 에서 RayLength)이고 첫 후보가 통과하면 상자 질의도 1회",
			function()
				local world = newWorld()
				local player, model = civilian(world)
				table.clear(world.raycastCalls)
				world.clearPartBoundsBoxCalls()
				summon(world, player)
				expect(#world.raycastCalls).toBe(1)
				expect(#world.partBoundsBoxCalls).toBe(1)
				local call = world.raycastCalls[1]
				local candidate = candidatesOf(model)[1]
				near(call.Origin, candidate.x, model.PrimaryPart.Position.Y + SUMMON.RayStartHeight, candidate.z)
				near(call.Direction, 0, -SUMMON.RayLength, 0)
			end
		)

		t.test(
			"Raycast 는 소환자 캐릭터와 차량 폴더를 빼고 물도 맞는다(IgnoreWater = false), 상자 질의는 소환자만 뺀다",
			function()
				local world = newWorld({ Vehicle = noCooldown })
				local player, model = civilian(world)
				summon(world, player) -- 차량 폴더가 생긴다
				local previous = world.Vehicle.getOwnedVehicles(player)[1] -- 두 번째 소환이 대체할 이전 차량
				table.clear(world.raycastCalls)
				world.clearPartBoundsBoxCalls()
				summon(world, player)
				local ray = world.raycastCalls[1]
				expect(ray.FilterType).toBe(world.Enum.RaycastFilterType.Exclude)
				expect(table.find(ray.Filter, model)).never.toBeNil()
				expect(table.find(ray.Filter, world.vehiclesFolder())).never.toBeNil()
				expect(ray.IgnoreWater).toBe(false)
				local box = world.partBoundsBoxCalls[1]
				expect(box.FilterType).toBe(world.Enum.RaycastFilterType.Exclude)
				expect(#box.Filter).toBe(2)
				expect(box.Filter[1]).toBe(model)
				expect(box.Filter[2]).toBe(previous) -- 곧 디스폰될 이전 소환 차량도 뺀다
			end
		)

		t.test(
			"점검 상자 크기 = 몸체 + 2 × BoxClearance(수평)·+ BoxExtraHeight(높이), 중심 = 지면 + BoxLift + 높이/2",
			function()
				local world = newWorld()
				local player = civilian(world)
				world.clearPartBoundsBoxCalls()
				summon(world, player)
				local box = world.partBoundsBoxCalls[1]
				expect(box.Size.X).toBeNear(7 + 2 * SUMMON.BoxClearance, 1e-9)
				expect(box.Size.Y).toBeNear(3 + SUMMON.BoxExtraHeight, 1e-9)
				expect(box.Size.Z).toBeNear(14 + 2 * SUMMON.BoxClearance, 1e-9)
				expect(box.CFrame.Position.Y).toBeNear(world.farmGroundY() + SUMMON.BoxLift + box.Size.Y / 2, 1e-9)
			end
		)
	end)

	-- D-377 2단계(높이 지형): 배치는 소환자 발밑·후보 지면 Raycast 의 "상대 높이"로만 판정한다. 평지 GroundY 를 가정하면 산지·고지 기지(지면 GroundY + 150~375)에서는 전부 거절된다.
	t.describe("높이 지형: 고지·비탈에서도 소환자 발밑 기준으로 판정한다", function()
		local HIGH = 320 -- 산 중턱 높이(GroundY 20 보다 300 높다)

		t.test(
			"평평한 고지(지면 y = 320): 평지 GroundY 와 무관하게 그 지면 위에 놓는다",
			function()
				local world = newWorld()
				world.setFarmGround(HIGH)
				local player, model = world.addCivilian("A", Vector3.new(0, HIGH + SUMMON.RootToFoot, 0))
				world.unlock(player, CAR1)
				local root = model.PrimaryPart.Position
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				near(
					pivotOf(world, player),
					root.X,
					HIGH + 1.5 + world.Config.Vehicle.Summon.SpawnClearance,
					root.Z - SUMMON.Candidates[1].Forward
				)
				-- Raycast 시작점도 소환자 발밑(루트 높이) 기준이라 고지에서 지면 아래에서 쏘지 않는다
				expect(world.raycastCalls[1].Origin.Y).toBeNear(HIGH + SUMMON.RootToFoot + SUMMON.RayStartHeight, 1e-9)
			end
		)

		t.test(
			"오르막 비탈: 앞 후보 자리의 지면 높이(발밑보다 StepUp 이내로 높다)에 놓는다",
			function()
				local world = newWorld()
				local slopeRise = 0.2 -- 앞(-Z)으로 1 studs 가면 0.2 오른다(Forward 12 면 2.4: StepUp 안)
				world.setFarmGround(function(_, z)
					return HIGH + slopeRise * math.max(0, -z)
				end)
				local player, model = world.addCivilian("A", Vector3.new(0, HIGH + SUMMON.RootToFoot, 0))
				world.unlock(player, CAR1)
				local root = model.PrimaryPart.Position
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				local forward = SUMMON.Candidates[1].Forward
				expect(slopeRise * forward <= SUMMON.MaxStepUp).toBe(true)
				near(
					pivotOf(world, player),
					root.X,
					HIGH + slopeRise * forward + 1.5 + world.Config.Vehicle.Summon.SpawnClearance,
					root.Z - forward
				)
			end
		)

		t.test(
			"가파른 절벽(앞 지면이 MaxStepUp 보다 높다)은 고지에서도 StepUp 으로 거절한다",
			function()
				local world = newWorld()
				world.setFarmGround(function(_, z)
					return HIGH + (if z < -1 then SUMMON.MaxStepUp + 3 else 0)
				end)
				local player = world.addCivilian("A", Vector3.new(0, HIGH + SUMMON.RootToFoot, 0))
				world.unlock(player, CAR1)
				expect({ summon(world, player) }).toEqual({ false, "NoSpace" })
			end
		)
	end)

	t.describe("앞이 막히면 다음 후보·모두 막히면 NoSpace", function()
		t.test("첫 후보가 충돌 파트로 막히면 두 번째 후보(앞 + 오른쪽)에 놓는다", function()
			local world = newWorld()
			local player, model = civilian(world)
			local expected = candidatesOf(model)[2]
			blockCandidate(world, model, 1)
			table.clear(world.raycastCalls)
			expect({ summon(world, player) }).toEqual({ true, "Ok" })
			near(pivotOf(world, player), expected.x, world.farmGroundY() + 1.5 + 0.5, expected.z)
			expect(#world.raycastCalls).toBe(2) -- 후보마다 Raycast 한 번
			expect(expected.x > model.PrimaryPart.Position.X).toBe(true) -- 시선 -Z 일 때 오른쪽 = +X
		end)

		t.test("충돌하지 않는 파트(CanCollide = false)는 자리를 막지 않는다", function()
			local world = newWorld()
			local player, model = civilian(world)
			blockCandidate(world, model, 1, false)
			expect({ summon(world, player) }).toEqual({ true, "Ok" })
			local first = candidatesOf(model)[1]
			near(pivotOf(world, player), first.x, world.farmGroundY() + 2, first.z)
		end)

		t.test(
			"앞의 후보를 차례로 막으면 그 순서대로 다음 후보를 쓴다(첫 빈자리 우선)",
			function()
				local world = newWorld()
				local player, model = civilian(world)
				local list = candidatesOf(model)
				for index = 1, 3 do
					blockCandidate(world, model, index)
				end
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				near(pivotOf(world, player), list[4].x, world.farmGroundY() + 2, list[4].z)
			end
		)

		t.test(
			"모든 후보가 막히면 NoSpace: 차량·쿨다운·이전 차량은 그대로이고 카운터가 센다",
			function()
				local world = newWorld({ Vehicle = noCooldown })
				local player, model = civilian(world)
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				local before = world.Vehicle.getOwnedVehicles(player)[1]
				local wall = wallOverEverything(world, model)
				table.clear(world.raycastCalls)
				world.clearPartBoundsBoxCalls()
				expect({ summon(world, player) }).toEqual({ false, "NoSpace" })
				expect(#world.raycastCalls).toBe(#SUMMON.Candidates) -- 소환 1회당 최대 #Candidates 회
				expect(#world.partBoundsBoxCalls).toBe(#SUMMON.Candidates)
				expect(world.Vehicle.getCounters().SummonRejected.NoSpace).toBe(1)
				expect(world.Vehicle.getCounters().Summons).toBe(1)
				expect(world.Vehicle.getOwnedVehicles(player)[1]).toBe(before)
				expect(world.isDestroyed(before)).toBe(false)
				wall:Destroy()
				expect({ summon(world, player) }).toEqual({ true, "Ok" }) -- 거절은 쿨다운을 쓰지 않았다
			end
		)

		t.test(
			"소환자 본인 캐릭터는 점검에서 빠진다(자기 몸이 자기 차량 자리를 막지 않는다)",
			function()
				local world = newWorld({
					Farm = function(section)
						section.Summon.Candidates = { { Forward = 0, Right = 0 } } -- 자기 발밑 자리
					end,
				})
				local player, model = civilian(world)
				local root = model.PrimaryPart.Position
				-- 필터가 없으면 자기 캐릭터 파트가 상자에 걸린다
				local found = world.workspace:GetPartBoundsInBox(
					CFrame.new(root.X, world.farmGroundY() + 4, root.Z),
					Vector3.new(9, 5, 16),
					world.OverlapParams.new()
				)
				local mine = 0
				for _, part in found do
					if part:IsDescendantOf(model) then
						mine += 1
					end
				end
				expect(mine).toBeGreaterThan(0)
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				near(pivotOf(world, player), root.X, world.farmGroundY() + 2, root.Z)
			end
		)

		t.test(
			"대체될 이전 소환 차량은 자리를 막지 않는다(같은 자리에서 같은 차를 다시 꺼내도 첫 후보에 놓는다)",
			function()
				local world = newWorld({ Vehicle = noCooldown })
				local player, model = civilian(world)
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				local first = candidatesOf(model)[1]
				local old = world.Vehicle.getOwnedVehicles(player)[1]
				near(old:GetPivot().Position, first.x, world.farmGroundY() + 2, first.z)
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				expect(world.isDestroyed(old)).toBe(true) -- 이전 차량은 성공 직후 디스폰
				local now = world.Vehicle.getOwnedVehicles(player)[1]
				expect(now == old).toBe(false)
				near(now:GetPivot().Position, first.x, world.farmGroundY() + 2, first.z) -- 옛 차량 때문에 옆 후보로 밀리지 않았다
			end
		)

		t.test("다른 사람의 차량은 대체 대상이 아니므로 자리를 막는다", function()
			local world = newWorld({
				Vehicle = noCooldown,
				Farm = function(section)
					section.Summon.Candidates = { { Forward = SUMMON.Candidates[1].Forward, Right = 0 } }
				end,
			})
			local player = civilian(world, "A")
			local other = civilian(world, "B")
			expect({ summon(world, other) }).toEqual({ true, "Ok" }) -- B 의 차량이 A 의 유일한 후보 자리에 있다(B 의 몸은 후보 밖)
			expect({ summon(world, player) }).toEqual({ false, "NoSpace" })
		end)

		t.test("다른 사람의 캐릭터·차량은 자리를 막는다(소환자만 뺀다)", function()
			local world = newWorld({
				Farm = function(section)
					section.Summon.Candidates = { { Forward = 0, Right = 0 } }
				end,
			})
			local player = civilian(world, "A")
			local other, otherModel = world.addCivilian("B", Vector3.new(0, world.farmGroundY() + SUMMON.RootToFoot, 0)) -- 같은 자리의 다른 사람
			otherModel.PrimaryPart.CanCollide = true
			for _, part in otherModel:GetDescendants() do
				if part.Size ~= nil then
					part.CanCollide = true
				end
			end
			expect({ summon(world, player) }).toEqual({ false, "NoSpace" })
			expect(other.Name).toBe("B")
		end)
	end)

	t.describe("지면 판정: 지면 없음·물·급경사·계단", function()
		-- 후보 하나(첫 후보)만 나쁜 지면이고 나머지는 평지인 세계(x 로 가른다: 첫 후보 x = 플레이어 x, 오른쪽 후보는 더 크다)
		local function badFirstCandidate(world, model, bad)
			local x = model.PrimaryPart.Position.X
			local ground = world.farmGroundY()
			world.setFarmGround(function(rayX)
				if rayX <= x + 5 then
					return bad
				end
				return ground
			end)
			return candidatesOf(model)
		end

		t.test(
			"지면이 없으면(Raycast 가 못 맞춤) 후보를 건너뛰고 모두 없으면 NoSpace(상자 질의는 하지 않는다)",
			function()
				local world = newWorld()
				local player = civilian(world)
				world.setFarmGround(false)
				world.clearPartBoundsBoxCalls()
				expect({ summon(world, player) }).toEqual({ false, "NoSpace" })
				expect(#world.partBoundsBoxCalls).toBe(0) -- 앞 단계(지면)에서 걸리면 비싼 상자 질의는 건너뛴다
			end
		)

		t.test("물(재질 Water) 위는 거절하고 다른 후보의 마른 땅에 놓는다", function()
			local world = newWorld()
			local player, model = civilian(world)
			local list = badFirstCandidate(world, model, { Y = world.farmGroundY(), Material = "Water" })
			expect({ summon(world, player) }).toEqual({ true, "Ok" })
			local chosen = pivotOf(world, player)
			expect(chosen.X > model.PrimaryPart.Position.X + 5).toBe(true)
			expect(list[1].x <= model.PrimaryPart.Position.X + 5).toBe(true)
		end)

		t.test("모든 후보가 물이면 NoSpace", function()
			local world = newWorld()
			local player = civilian(world)
			world.setFarmGround({ Y = world.farmGroundY(), Material = "Water" })
			expect({ summon(world, player) }).toEqual({ false, "NoSpace" })
		end)

		t.test("급경사(법선 Y < MinNormalY)는 거절·경계(법선 Y = MinNormalY)는 통과", function()
			local world = newWorld({ Vehicle = noCooldown })
			local player = civilian(world)
			local ground = world.farmGroundY()
			world.setFarmGround({ Y = ground, Normal = FarmWorld.slopeNormal(40) }) -- cos 40° = 0.766 < 0.8
			expect({ summon(world, player) }).toEqual({ false, "NoSpace" })
			world.setFarmGround({ Y = ground, Normal = Vector3.new(0.6, SUMMON.MinNormalY, 0) })
			expect({ summon(world, player) }).toEqual({ true, "Ok" })
			world.setFarmGround({ Y = ground, Normal = FarmWorld.slopeNormal(30) }) -- cos 30° = 0.866
			expect({ summon(world, player) }).toEqual({ true, "Ok" })
		end)

		t.test(
			"발밑보다 MaxStepUp 넘게 높은 지면은 거절(StepUp)·정확히 MaxStepUp 는 통과, 높이가 차량 바닥이 된다",
			function()
				local world = newWorld({ Vehicle = noCooldown })
				local player, model = civilian(world)
				local ground = world.farmGroundY()
				badFirstCandidate(world, model, ground + SUMMON.MaxStepUp + 0.01)
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				expect(pivotOf(world, player).X > model.PrimaryPart.Position.X + 5).toBe(true) -- 첫 후보(턱 위)는 건너뛰었다
				badFirstCandidate(world, model, ground + SUMMON.MaxStepUp)
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				near(
					pivotOf(world, player),
					model.PrimaryPart.Position.X,
					ground + SUMMON.MaxStepUp + 1.5 + 0.5,
					model.PrimaryPart.Position.Z - SUMMON.Candidates[1].Forward
				)
			end
		)

		t.test(
			"발밑보다 MaxStepDown 넘게 낮은 지면은 거절(StepDown)·정확히 MaxStepDown 는 통과",
			function()
				local world = newWorld({ Vehicle = noCooldown })
				local player, model = civilian(world)
				local ground = world.farmGroundY()
				badFirstCandidate(world, model, ground - SUMMON.MaxStepDown - 0.01)
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				expect(pivotOf(world, player).X > model.PrimaryPart.Position.X + 5).toBe(true)
				badFirstCandidate(world, model, ground - SUMMON.MaxStepDown)
				expect({ summon(world, player) }).toEqual({ true, "Ok" })
				expect(pivotOf(world, player).X).toBeNear(model.PrimaryPart.Position.X, 1e-6)
			end
		)
	end)
end
