--!nonstrict
-- 6a 시험 지원 VehicleWorld 의 세계와 무관한 부분 스펙: 가짜 계획(패드·기본 차량 점)·상자 겹침·방향 있는 경계 상자·옵션 변환.
-- 서버·클라이언트 시험(vehicleservice_*·client_vehicle_*·combatservice_vehicle_sim)이 이 부품을 믿고 쓰므로 약속대로 도는지 확인한다.
-- (계약: docs/stages/stage-6a.md §9.1. 세계에 설치되는 부분은 serviceworld_vehicle·clientworld_vehicle 스펙.)
return function(t)
	local VehicleWorld = require("../../support/VehicleWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local Data = t.load("shared/Data/Vehicles")

	local function near(vector, x, y, z)
		t.expect(vector.X).toBeNear(x, 1e-6)
		t.expect(vector.Y).toBeNear(y, 1e-6)
		t.expect(vector.Z).toBeNear(z, 1e-6)
	end

	-- { Size, CFrame } 모양의 가짜 파트
	local function part(x, y, z, sx, sy, sz, frame)
		return { Size = Vector3.new(sx, sy, sz), CFrame = frame or CFrame.new(x, y, z) }
	end

	t.describe("가짜 계획: 패드·기지·기본 차량 점", function()
		t.test("pad 는 3b 패드 모양이고 종류별 크기(지상 20·항공 40)이며 얼어 있다", function()
			local ground = VehicleWorld.pad("B/SM01", "Ground", 10, 20, 90)
			t.expect(ground.Id).toBe("B/SM01")
			t.expect(ground.Kind).toBe("Ground")
			t.expect(ground.Center).toEqual({ x = 10, z = 20 })
			t.expect(ground.Yaw).toBe(90)
			t.expect(ground.Size).toEqual({ w = 20, d = 20 })
			t.expect(VehicleWorld.pad("B/SM02", "Air", 0, 0).Size).toEqual({ w = 40, d = 40 })
			t.expect(VehicleWorld.pad("B/SM02", "Air", 0, 0).Yaw).toBe(0) -- 생략하면 0
			t.expect(table.isfrozen(ground)).toBe(true)
			t.expect(table.isfrozen(ground.Center)).toBe(true)
		end)

		t.test("base 는 패드 목록을 복사해 얼리고 SpawnPads·ShipSpawns 는 비어 있다", function()
			local pads = { VehicleWorld.pad("B/SM01", "Ground", 0, 0) }
			local base = VehicleWorld.base("B", "Ground", 5, 6, 180, pads)
			table.insert(pads, VehicleWorld.pad("B/SM02", "Air", 0, 0)) -- 만든 뒤에 원본을 고쳐도 base 는 그대로
			t.expect(#base.SummonPads).toBe(1)
			t.expect(base.Center).toEqual({ x = 5, z = 6 })
			t.expect(base.Yaw).toBe(180)
			t.expect(#base.SpawnPads).toBe(0)
			t.expect(#base.ShipSpawns).toBe(0)
			t.expect(table.isfrozen(base)).toBe(true)
			t.expect(table.isfrozen(base.SummonPads)).toBe(true)
			t.expect(#VehicleWorld.base("B", "Ground", 0, 0).SummonPads).toBe(0) -- 패드를 안 주면 빈 목록
		end)

		t.test("vehiclePoint 의 기본은 도로 표면·구역 CS:Z1-1·Yaw 0 이다", function()
			local point = VehicleWorld.vehiclePoint("V:0001", 3, 4)
			t.expect(point).toEqual({ Id = "V:0001", Zone = "CS:Z1-1", x = 3, z = 4, Yaw = 0, Surface = "Road" })
			t.expect(VehicleWorld.vehiclePoint("V:0002", 0, 0, 90, "Land", "TS:T1")).toEqual({
				Id = "V:0002",
				Zone = "TS:T1",
				x = 0,
				z = 0,
				Yaw = 90,
				Surface = "Land",
			})
		end)

		t.test(
			"기본 기지: Id 가 겹치지 않고 패드는 <기지>/SMnn 이름·알려진 종류이며 지상·항공이 둘 다 있다",
			function()
				local bases = VehicleWorld.defaultBases()
				t.expect(#bases).toBe(2)
				local seenPads, kinds = {}, {}
				for _, base in bases do
					t.expect(#base.SummonPads).toBeGreaterThan(0)
					for _, pad in base.SummonPads do
						t.expect(string.match(pad.Id, "^" .. base.Id .. "/SM%d%d$")).never.toBeNil()
						t.expect(seenPads[pad.Id]).toBeNil()
						seenPads[pad.Id] = true
						kinds[pad.Kind] = true
						t.expect(table.find(Data.PadKinds, pad.Kind)).never.toBeNil()
					end
				end
				t.expect(kinds.Ground).toBe(true)
				t.expect(kinds.Air).toBe(true)
				t.expect(bases[1].Id).never.toBe(bases[2].Id)
			end
		)

		t.test(
			"기본 차량 점 6개: Id 가 겹치지 않고 표면은 Land/Road, 좌표·Yaw 는 유한한 숫자",
			function()
				local points = VehicleWorld.defaultVehiclePoints()
				t.expect(#points).toBe(6)
				local seen = {}
				for _, point in points do
					t.expect(seen[point.Id]).toBeNil()
					seen[point.Id] = true
					t.expect(point.Surface == "Land" or point.Surface == "Road").toBe(true)
					for _, key in { "x", "z", "Yaw" } do
						t.expect(VehicleWorld.isFinite(point[key])).toBe(true)
					end
				end
			end
		)

		t.test(
			"withVehicles 는 바꾼 것만 새 계획에 넣고 원본은 그대로이며 결과는 얼어 있다",
			function()
				local plan = table.freeze({
					GroundY = 20,
					Bases = table.freeze({ table.freeze({ Id = "Old" }) }),
					Spawn = table.freeze({ Military = table.freeze({ 1 }), Vehicles = table.freeze({ "old" }) }),
				})
				local both =
					VehicleWorld.withVehicles(plan, { bases = VehicleWorld.defaultBases(), vehicles = { "v1", "v2" } })
				t.expect(#both.Bases).toBe(2)
				t.expect(both.Spawn.Vehicles).toEqual({ "v1", "v2" })
				t.expect(both.Spawn.Military).toEqual({ 1 }) -- 안 바꾼 진영 점은 그대로
				t.expect(both.GroundY).toBe(20)
				t.expect(table.isfrozen(both)).toBe(true)
				t.expect(table.isfrozen(both.Spawn)).toBe(true)
				t.expect(table.isfrozen(both.Bases)).toBe(true)
				t.expect(table.isfrozen(both.Spawn.Vehicles)).toBe(true)
				-- 원본
				t.expect(plan.Bases[1].Id).toBe("Old")
				t.expect(plan.Spawn.Vehicles).toEqual({ "old" })
				-- 한쪽만
				local onlyBases = VehicleWorld.withVehicles(plan, { bases = {} })
				t.expect(onlyBases.Bases).toEqual({})
				t.expect(onlyBases.Spawn.Vehicles).toEqual({ "old" })
				local onlyVehicles = VehicleWorld.withVehicles(plan, { vehicles = {} })
				t.expect(onlyVehicles.Bases[1].Id).toBe("Old")
				t.expect(onlyVehicles.Spawn.Vehicles).toEqual({})
			end
		)

		t.test(
			"detectflightOptions 는 vehicle 옵션의 가짜·사망 방식·스폰 점·가짜 관계만 5b 로 넘긴다",
			function()
				local options = VehicleWorld.detectflightOptions({
					fakes = { "SpawnService" },
					diedMode = "manual",
					spawnPoints = "default",
					fakeRelation = true,
					plan = false,
				})
				t.expect(options).toEqual({
					fakes = { "SpawnService" },
					diedMode = "manual",
					spawnPoints = "default",
					fakeRelation = true,
				})
				t.expect(VehicleWorld.detectflightOptions({})).toEqual({}) -- 아무것도 안 주면 5b 기본값이 쓰인다
			end
		)
	end)

	t.describe("축 정렬 상자 겹침(boxesOverlap)", function()
		local center, size = Vector3.new(0, 0, 0), Vector3.new(4, 4, 4)

		t.test("겹치면 참, 떨어져 있으면 거짓", function()
			t.expect(VehicleWorld.boxesOverlap(center, size, Vector3.new(3, 0, 0), size)).toBe(true)
			t.expect(VehicleWorld.boxesOverlap(center, size, Vector3.new(5, 0, 0), size)).toBe(false)
			t.expect(VehicleWorld.boxesOverlap(center, size, Vector3.new(0, 0, -9), size)).toBe(false)
		end)

		t.test(
			"면이 닿기만 하면 겹침이 아니고 조금이라도 파고들면 겹침이다(바닥 위에 선 후보를 막지 않는다)",
			function()
				t.expect(VehicleWorld.boxesOverlap(center, size, Vector3.new(4, 0, 0), size)).toBe(false)
				t.expect(VehicleWorld.boxesOverlap(center, size, Vector3.new(3.99, 0, 0), size)).toBe(true)
				t.expect(VehicleWorld.boxesOverlap(center, size, Vector3.new(0, 4, 0), size)).toBe(false)
				t.expect(VehicleWorld.boxesOverlap(center, size, Vector3.new(0, 3.99, 0), size)).toBe(true)
			end
		)

		t.test(
			"세 축 모두 겹쳐야 한다(한 축만 떨어져도 거짓), 큰 상자가 작은 상자를 품으면 참",
			function()
				for _, axis in { "X", "Y", "Z" } do
					local offset = { X = 0, Y = 0, Z = 0 }
					offset[axis] = 10
					t.expect(
						VehicleWorld.boxesOverlap(center, size, Vector3.new(offset.X, offset.Y, offset.Z), Vector3.one)
					)
						.toBe(false)
				end
				t.expect(
					VehicleWorld.boxesOverlap(center, Vector3.new(100, 100, 100), Vector3.new(7, 8, 9), Vector3.one)
				)
					.toBe(true)
			end
		)
	end)

	t.describe("방향 있는 경계 상자(orientedBounds)", function()
		t.test("파트가 없으면 (frame, 0 벡터)", function()
			local frame = CFrame.new(1, 2, 3)
			local box, boxSize = VehicleWorld.orientedBounds(frame, {})
			t.expect(box).toBe(frame)
			near(boxSize, 0, 0, 0)
		end)

		t.test("회전이 없으면 축 정렬 합집합이다(중심·크기)", function()
			local box, boxSize = VehicleWorld.orientedBounds(CFrame.new(0, 0, 0), {
				part(0, 0, 0, 10, 4, 16),
				part(0, 2.5, -4, 2, 1, 2),
			})
			near(boxSize, 10, 5, 16)
			near(box.Position, 0, 0.5, 0)
			t.expect(VehicleWorld.isUnrotated(box)).toBe(true)
		end)

		t.test(
			"frame 을 90도 돌리고 파트도 같이 돌려 놓으면 frame 방향의 크기(폭·길이)가 그대로 나온다",
			function()
				local frame = CFrame.new(10, 20, 30) * CFrame.Angles(0, math.rad(90), 0)
				-- 길이 16 이 frame 의 로컬 Z 축에 놓인 몸체와, 로컬 위쪽·앞(-Z)으로 얹은 좌석
				local box, boxSize = VehicleWorld.orientedBounds(frame, {
					part(0, 0, 0, 10, 4, 16, frame),
					part(0, 0, 0, 2, 1, 2, frame * CFrame.new(0, 2.5, -4)),
				})
				near(boxSize, 10, 5, 16) -- 월드 축 정렬이었다면 (16, 5, 10)
				near(box.Position, 10, 20.5, 30)
				-- 상자의 전방(-Z 로컬)이 frame 의 전방과 같다: Yaw 90 = 서(-X)
				near(box.LookVector, -1, 0, 0)
			end
		)

		t.test("isUnrotated: 항등만 참이고 Yaw·피치는 거짓", function()
			t.expect(VehicleWorld.isUnrotated(CFrame.new(5, 6, 7))).toBe(true)
			t.expect(VehicleWorld.isUnrotated(CFrame.Angles(0, math.rad(90), 0))).toBe(false)
			t.expect(VehicleWorld.isUnrotated(CFrame.Angles(math.rad(5), 0, 0))).toBe(false)
			t.expect(VehicleWorld.isUnrotated(CFrame.Angles(0, math.rad(180), 0))).toBe(false)
		end)
	end)

	t.describe("isFinite", function()
		t.test("유한한 숫자만 참", function()
			t.expect(VehicleWorld.isFinite(1)).toBe(true)
			t.expect(VehicleWorld.isFinite(0)).toBe(true)
			t.expect(VehicleWorld.isFinite(math.huge)).toBe(false)
			t.expect(VehicleWorld.isFinite(-math.huge)).toBe(false)
			t.expect(VehicleWorld.isFinite(0 / 0)).toBe(false)
			t.expect(VehicleWorld.isFinite("1")).toBe(false)
			t.expect(VehicleWorld.isFinite(nil)).toBe(false)
		end)
	end)
end
