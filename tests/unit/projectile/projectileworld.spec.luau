--!nonstrict
-- 6b 시험 지원 ProjectileWorld 의 세계와 무관한 부분 스펙: 방향 있는 상자 선분·점·구 판정, Motor6D 식, 고정 수열, 클라이언트 페이로드·스냅샷 만들기, 옵션 변환, 강체 이동.
-- 서버·클라이언트 투사체 시험(projectileservice_*·vehicleweaponservice_*·client_*)이 이 부품을 믿고 쓰므로 약속대로(그리고 실제 엔진과 어긋나지 않게) 도는지 확인한다.
-- (계약: docs/stages/stage-6b.md §9.1. 세계에 설치되는 부분은 serviceworld_projectile·clientworld_projectile 스펙.)
return function(t)
	local ProjectileWorld = require("../../support/ProjectileWorld")
	local VehicleWorld = require("../../support/VehicleWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local VehicleData = t.load("shared/Data/Vehicles")
	local WeaponConfig = t.load("shared/Config/VehicleWeapons")
	local deps = { vehicles = VehicleData, weapons = WeaponConfig }

	local function near(vector, x, y, z)
		t.expect(vector.X).toBeNear(x, 1e-6)
		t.expect(vector.Y).toBeNear(y, 1e-6)
		t.expect(vector.Z).toBeNear(z, 1e-6)
	end

	local YAW_90 = CFrame.Angles(0, math.rad(90), 0)
	local BOX = Vector3.new(2, 2, 2)

	t.describe("segmentBox: 선분과 방향 있는 상자", function()
		t.test("앞 면에서 맞고 t·법선(월드)을 돌려준다", function()
			local at, normal =
				ProjectileWorld.segmentBox(Vector3.new(0, 0, 10), Vector3.new(0, 0, -20), CFrame.new(0, 0, 0), BOX)
			t.expect(at).toBeNear(9 / 20, 1e-9)
			near(normal, 0, 0, 1)
			local atSide, sideNormal =
				ProjectileWorld.segmentBox(Vector3.new(10, 0, 0), Vector3.new(-20, 0, 0), CFrame.new(0, 0, 0), BOX)
			t.expect(atSide).toBeNear(9 / 20, 1e-9)
			near(sideNormal, 1, 0, 0)
		end)

		t.test("선분 끝(t = 1)이 면에 닿으면 맞고, 조금 모자라면 못 맞힌다", function()
			t.expect(ProjectileWorld.segmentBox(Vector3.new(0, 0, 10), Vector3.new(0, 0, -9), CFrame.new(0, 0, 0), BOX))
				.toBeNear(1, 1e-9)
			t.expect(
				ProjectileWorld.segmentBox(Vector3.new(0, 0, 10), Vector3.new(0, 0, -8.9), CFrame.new(0, 0, 0), BOX)
			)
				.toBeNil()
		end)

		t.test("시작점이 상자 안이면 그 상자는 맞지 않는다(진짜 Raycast 와 같다)", function()
			t.expect(
				ProjectileWorld.segmentBox(Vector3.new(0, 0, 0.5), Vector3.new(0, 0, -20), CFrame.new(0, 0, 0), BOX)
			)
				.toBeNil()
		end)

		t.test(
			"뒤쪽·옆으로 빗나간 선분·축과 평행하게 바깥을 지나는 선분은 못 맞힌다",
			function()
				local frame = CFrame.new(0, 0, 0)
				t.expect(ProjectileWorld.segmentBox(Vector3.new(0, 0, 10), Vector3.new(0, 0, 20), frame, BOX)).toBeNil()
				t.expect(ProjectileWorld.segmentBox(Vector3.new(3, 0, 10), Vector3.new(0, 0, -20), frame, BOX))
					.toBeNil()
				t.expect(ProjectileWorld.segmentBox(Vector3.new(0, 0, 0), Vector3.zero, frame, BOX)).toBeNil()
			end
		)

		t.test(
			"회전한 상자는 방향 있는 상자로 맞힌다(축 정렬로 보면 빗나가거나 다른 면에서 맞는다)",
			function()
				-- 크기 (2, 2, 10) 인 상자를 Y 로 90° 돌리면 월드에서는 X 로 길다(x ±5, z ±1)
				local frame = CFrame.new(0, 0, 0) * YAW_90
				local size = Vector3.new(2, 2, 10)
				local at, normal =
					ProjectileWorld.segmentBox(Vector3.new(4, 0, 10), Vector3.new(0, 0, -20), frame, size)
				t.expect(at).toBeNear(9 / 20, 1e-9)
				near(normal, 0, 0, 1)
				t.expect(
					ProjectileWorld.segmentBox(Vector3.new(4, 0, 10), Vector3.new(0, 0, -20), CFrame.new(0, 0, 0), size)
				)
					.toBeNil()
				local atEnd = ProjectileWorld.segmentBox(Vector3.new(20, 0, 0), Vector3.new(-30, 0, 0), frame, size)
				t.expect(atEnd).toBeNear(15 / 30, 1e-9)
			end
		)
	end)

	t.describe("pointBoxDistance·sphereTouchesBox", function()
		t.test(
			"안은 0, 면·모서리까지는 최단 거리(Logic/Projectile.boxDistance 와 같은 값)",
			function()
				local frame = CFrame.new(10, 0, 0)
				t.expect(ProjectileWorld.pointBoxDistance(Vector3.new(10.5, 0.5, 0), frame, BOX)).toBe(0)
				t.expect(ProjectileWorld.pointBoxDistance(Vector3.new(0, 0, 0), frame, BOX)).toBeNear(9, 1e-9)
				t.expect(ProjectileWorld.pointBoxDistance(Vector3.new(8, 3, 0), frame, BOX))
					.toBeNear(math.sqrt(1 + 4), 1e-9)
			end
		)

		t.test("회전한 상자까지의 거리는 로컬 좌표로 잰다", function()
			local frame = CFrame.new(8, 0, 0) * YAW_90 -- 크기 (10, 2, 2) → 월드에서 x 7~9, z ±5
			local size = Vector3.new(10, 2, 2)
			t.expect(ProjectileWorld.pointBoxDistance(Vector3.new(0, 0, 0), frame, size)).toBeNear(7, 1e-9)
			t.expect(ProjectileWorld.pointBoxDistance(Vector3.new(8, 0, 6), frame, size)).toBeNear(1, 1e-9)
		end)

		t.test("구가 상자에 닿는 판정은 경계를 포함한다", function()
			local frame = CFrame.new(10, 0, 0)
			t.expect(ProjectileWorld.sphereTouchesBox(Vector3.zero, 9, frame, BOX)).toBe(true)
			t.expect(ProjectileWorld.sphereTouchesBox(Vector3.zero, 8.99, frame, BOX)).toBe(false)
		end)
	end)

	t.describe("motorFrame: Part0 × C0 × Transform × C1⁻¹", function()
		t.test("Transform = Angles(0, -yaw, 0) 이면 방위 양수가 오른쪽(+X)을 본다", function()
			local c0 = CFrame.new(0, 2.5, -0.5)
			local result = ProjectileWorld.motorFrame(
				CFrame.new(10, 0, 0),
				c0,
				CFrame.Angles(0, -math.rad(90), 0),
				CFrame.identity
			)
			near(result.Position, 10, 2.5, -0.5)
			near(result.LookVector, 1, 0, 0)
			local flat = ProjectileWorld.motorFrame(CFrame.new(10, 0, 0), c0, CFrame.identity, CFrame.identity)
			near(flat.LookVector, 0, 0, -1)
		end)

		t.test("C1 은 역으로 곱해진다", function()
			local result =
				ProjectileWorld.motorFrame(CFrame.identity, CFrame.identity, CFrame.identity, CFrame.new(0, 1, 0))
			near(result.Position, 0, -1, 0)
		end)
	end)

	t.describe("고정 수열", function()
		t.test("값이 순환하고 사본을 쓴다", function()
			local values = { 0.25, 0.75 }
			local sequence = ProjectileWorld.newSequence(values)
			values[1] = 0.9 -- 원본을 고쳐도 수열은 그대로
			local drawn = {}
			for _ = 1, 5 do
				table.insert(drawn, ProjectileWorld.takeNext(sequence))
			end
			t.expect(drawn).toEqual({ 0.25, 0.75, 0.25, 0.75, 0.25 })
			t.expect(sequence.Draws).toBe(5)
		end)

		t.test("비었거나 [0, 1) 밖이거나 숫자가 아니거나 NaN 이면 오류", function()
			t.expect(function()
				ProjectileWorld.newSequence({})
			end).toThrow("값이 하나 이상")
			for _, bad in { { 0.5, 1 }, { -0.1 }, { 0 / 0 }, { math.huge }, { "0.5" } } do
				t.expect(function()
					ProjectileWorld.newSequence(bad)
				end).toThrow("[0, 1)")
			end
			t.expect(ProjectileWorld.newSequence({ 0 }).Values[1]).toBe(0) -- 0 은 허용(경계)
		end)
	end)

	t.describe("클라이언트 페이로드·스냅샷 만들기", function()
		t.test(
			"buildWeaponSnapshot: 슬롯은 그 무기의 탄창·예비탄에서 시작하고 o.Slots[i] 가 덮는다",
			function()
				local snapshot = ProjectileWorld.buildWeaponSnapshot(deps, { VehicleId = "Mil_Tank_T1" })
				local cannon = WeaponConfig.VWpn_TankCannon_T1
				t.expect(snapshot.Seq).toBe(1)
				t.expect(snapshot.LastFireSeq).toBe(0)
				t.expect(snapshot.Slots).toEqual({
					{ WeaponId = "VWpn_TankCannon_T1", Mag = cannon.MagazineSize, Reserve = cannon.ReserveAmmo },
				})
				local custom = ProjectileWorld.buildWeaponSnapshot(deps, {
					VehicleId = "Mil_MissileLauncher_T1",
					Seq = 7,
					LastFireSeq = 3,
					ServerTime = 12.5,
					Slots = { { Mag = 2, ReloadEndsAt = 99 } },
				})
				t.expect(custom.Seq).toBe(7)
				t.expect(custom.LastFireSeq).toBe(3)
				t.expect(custom.ServerTime).toBe(12.5)
				t.expect(custom.Slots[1].Mag).toBe(2)
				t.expect(custom.Slots[1].ReloadEndsAt).toBe(99)
				t.expect(custom.Slots[1].Reserve).toBe(WeaponConfig.VWpn_Missile_T1.ReserveAmmo) -- 안 덮은 값은 기본
			end
		)

		t.test("buildWeaponSnapshot: 무기 없는 차량·모르는 차량은 오류", function()
			for _, id in { "Civ_Vehicle_1", "Nope" } do
				t.expect(function()
					ProjectileWorld.buildWeaponSnapshot(deps, { VehicleId = id })
				end).toThrow("무기가 있는 차량")
			end
		end)

		t.test(
			"buildSpawned: 속도 = 방향 단위벡터 × 그 무기 탄속, 중력·수명은 Config, Velocity 를 주면 그대로",
			function()
				local cfg = WeaponConfig.VWpn_TankCannon_T1.Projectile
				local payload = ProjectileWorld.buildSpawned(
					deps,
					{ Direction = Vector3.new(0, 0, -5), Origin = Vector3.new(1, 2, 3), ServerTime = 9 }
				)
				t.expect(payload.WeaponId).toBe("VWpn_TankCannon_T1")
				t.expect(payload.Id).toBe(1)
				t.expect(payload.Velocity.Magnitude).toBeNear(cfg.Speed, 1e-6)
				near(payload.Velocity.Unit, 0, 0, -1)
				t.expect(payload.Gravity).toBe(cfg.Gravity)
				t.expect(payload.Lifetime).toBe(cfg.Lifetime)
				t.expect(payload.ServerTime).toBe(9)
				near(payload.Origin, 1, 2, 3)
				local explicit =
					ProjectileWorld.buildSpawned(deps, { Velocity = Vector3.new(0, 7, 0), Id = 42, Gravity = 0 })
				near(explicit.Velocity, 0, 7, 0)
				t.expect(explicit.Id).toBe(42)
				t.expect(explicit.Gravity).toBe(0)
			end
		)

		t.test(
			"buildSpawned·buildEnded: 모르는 무기 ID 는 오류, Id 는 nextId 가 있으면 그것",
			function()
				t.expect(function()
					ProjectileWorld.buildSpawned(deps, { WeaponId = "Nope" })
				end).toThrow("Config.VehicleWeapons 에 없는")
				t.expect(function()
					ProjectileWorld.buildEnded(deps, { WeaponId = "Nope" })
				end).toThrow("Config.VehicleWeapons 에 없는")
				local count = 0
				local counted = {
					vehicles = VehicleData,
					weapons = WeaponConfig,
					nextId = function()
						count += 1
						return count + 100
					end,
				}
				t.expect(ProjectileWorld.buildSpawned(counted, {}).Id).toBe(101)
				t.expect(ProjectileWorld.buildEnded(counted, {}).Id).toBe(102)
			end
		)

		t.test("buildEnded: 반경 기본 = 그 무기 폭발 반경, FireSeq 는 그대로(없으면 nil)", function()
			local ended = ProjectileWorld.buildEnded(
				deps,
				{ WeaponId = "VWpn_Missile_T1", Position = Vector3.new(5, 0, 0), FireSeq = 4 }
			)
			t.expect(ended.Radius).toBe(WeaponConfig.VWpn_Missile_T1.Projectile.ExplosionRadius)
			t.expect(ended.FireSeq).toBe(4)
			t.expect(ended.WeaponId).toBe("VWpn_Missile_T1")
			t.expect(ProjectileWorld.buildEnded(deps, { Radius = 3 }).Radius).toBe(3)
			t.expect(ProjectileWorld.buildEnded(deps, {}).FireSeq).toBeNil()
		end)
	end)

	t.describe("옵션 변환", function()
		t.test(
			"vehicleOptions: projectile.vehicle 이 바탕이고 최상위 fakes·diedMode 는 빈 칸만 채운다",
			function()
				local out = ProjectileWorld.vehicleOptions({
					fakes = { "SpawnService" },
					diedMode = "manual",
					vehicle = { plan = false, fakes = "all" },
				})
				t.expect(out.plan).toBe(false)
				t.expect(out.fakes).toBe("all") -- vehicle 쪽이 우선
				t.expect(out.diedMode).toBe("manual")
				local plain = ProjectileWorld.vehicleOptions({ fakeRelation = true })
				t.expect(plain.fakeRelation).toBe(true)
				t.expect(plain.fakes).toBeNil()
			end
		)

		t.test(
			"withSkipDefaultVehicles: 원래 Debug 함수를 먼저 부르고 원본 표는 안 건드린다",
			function()
				local calls = {}
				local original = {
					Debug = function(section)
						table.insert(calls, "prev")
						section.Marker = true
					end,
					Other = function() end,
				}
				local out = ProjectileWorld.withSkipDefaultVehicles(original)
				local section = { Vehicle = { SkipDefaultVehicles = false } }
				out.Debug(section)
				t.expect(calls).toEqual({ "prev" })
				t.expect(section.Marker).toBe(true)
				t.expect(section.Vehicle.SkipDefaultVehicles).toBe(true)
				t.expect(out.Other).toBe(original.Other)
				t.expect(original.Debug).never.toBe(out.Debug)
				local bare = ProjectileWorld.withSkipDefaultVehicles(nil)
				local bareSection = { Vehicle = { SkipDefaultVehicles = false } }
				bare.Debug(bareSection)
				t.expect(bareSection.Vehicle.SkipDefaultVehicles).toBe(true)
			end
		)
	end)

	t.describe("VehicleWorld.rigidMove", function()
		t.test("차체를 돌려 옮기면 포탑·좌석이 상대 자세 그대로 따라간다", function()
			local body = { Size = Vector3.new(10, 4, 16), CFrame = CFrame.new(0, 0, 0) }
			local turret = { Size = Vector3.new(4, 1, 5), CFrame = CFrame.new(0, 2.5, -0.5) }
			local target = CFrame.new(100, 0, 50) * YAW_90
			VehicleWorld.rigidMove({ body, turret }, body.CFrame, target)
			near(body.CFrame.Position, 100, 0, 50)
			near(body.CFrame.LookVector, -1, 0, 0)
			-- 포탑: 차체 로컬 (0, 2.5, -0.5) → 월드(Y 90°): x = 100 + (-0.5 × -1)... 로컬 앞(-Z)이 월드 -X 이므로 앞 0.5 → x = 99.5
			near(turret.CFrame.Position, 99.5, 2.5, 50)
			near(turret.CFrame.LookVector, -1, 0, 0)
		end)
	end)
end
