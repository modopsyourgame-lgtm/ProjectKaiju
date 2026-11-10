--!nonstrict
-- 8단계 시험 지원 BaseWorld 의 세계와 무관한 부분 스펙: 기본 기지(3a BaseLayout.Base 모양·Config.Map.BaseKinds 와 같은 구조물 크기·HP·방공 자리 수)·기지 로컬 → 월드 변환(yaw 0·90·180·270)·
-- 기지끼리 방공 사거리 밖으로 떨어져 있는 것·옵션 변환(projectileOptions)·상수 일치.
-- 기지 서버·클라이언트 시험이 이 기준값으로 기대값을 계산하므로 가짜 기지가 실제 계획 모양과 따로 맞는지 확인한다.
-- (계약: docs/stages/stage-8.md §9.1. 세계에 설치되는 부분은 serviceworld_base·clientworld_base 스펙.)
-- 주의: toEqual 은 가짜 Instance(빈 표)끼리 항상 같다고 보므로 인스턴스 비교는 toBe 로 한다.
return function(t)
	local BaseWorld = require("../../support/BaseWorld")
	local expect = t.expect

	local Names = t.load("shared/Names")
	local MapCfg = t.load("shared/Config/Map")
	local AntiAirCfg = t.load("shared/Config/AntiAir")

	local BASE_KEYS = {
		"Id",
		"Kind",
		"Center",
		"Yaw",
		"Footprint",
		"Structures",
		"SpawnPads",
		"SummonPads",
		"ShipSpawns",
		"AntiAirSlots",
		"Gate",
		"TotalMaxHp",
	}
	local STRUCTURE_KEYS = { "Id", "Kind", "Center", "Yaw", "Size", "MaxHp" }

	local function keysOf(record)
		local keys = {}
		for key in record do
			table.insert(keys, key)
		end
		table.sort(keys)
		return keys
	end

	local function sorted(list)
		local copy = table.clone(list)
		table.sort(copy)
		return copy
	end

	local function distance(ax, az, bx, bz)
		return math.sqrt((ax - bx) ^ 2 + (az - bz) ^ 2)
	end

	t.describe("기본 기지 셋: 3a BaseLayout.Base 모양", function()
		local bases = BaseWorld.defaultBases()

		t.test("지상·공군·해군 기지 셋이고 Id 는 BaseWorld.IDS", function()
			expect(#bases).toBe(3)
			expect(bases[1].Kind).toBe("Ground")
			expect(bases[2].Kind).toBe("Air")
			expect(bases[3].Kind).toBe("Naval")
			expect(bases[1].Id).toBe(BaseWorld.IDS.Ground)
			expect(bases[2].Id).toBe(BaseWorld.IDS.Air)
			expect(bases[3].Id).toBe(BaseWorld.IDS.Naval)
		end)

		t.test("기지·구조물 레코드의 키가 3a BaseLayout 의 Base·Structure 와 같다", function()
			for _, base in bases do
				expect(keysOf(base)).toEqual(sorted(BASE_KEYS))
				for _, structure in base.Structures do
					expect(keysOf(structure)).toEqual(sorted(STRUCTURE_KEYS))
					expect(keysOf(structure.Size)).toEqual({ "d", "h", "w" })
					expect(keysOf(structure.Center)).toEqual({ "x", "z" })
				end
				for _, slot in base.AntiAirSlots do
					expect(keysOf(slot)).toEqual({ "Center", "Id", "Yaw" })
				end
			end
		end)

		t.test("레코드는 얼려 있다(시험이 실수로 고치지 못한다)", function()
			for _, base in bases do
				expect(table.isfrozen(base)).toBe(true)
				expect(table.isfrozen(base.Structures)).toBe(true)
				expect(table.isfrozen(base.Structures[1])).toBe(true)
				expect(table.isfrozen(base.AntiAirSlots)).toBe(true)
			end
		end)

		t.test(
			"지상 기지 구조물 5·공군 기지 방공 6자리·모든 기지에 방공 자리 1개 이상",
			function()
				expect(#bases[1].Structures).toBe(5)
				expect(#bases[2].AntiAirSlots).toBe(6)
				for _, base in bases do
					expect(#base.AntiAirSlots).toBeGreaterThanOrEqual(1)
				end
			end
		)

		t.test(
			"Id 규칙: 구조물 '<BaseId>/<이름>'·방공 자리 '<BaseId>/AA<n>'·계획 전체에서 유일",
			function()
				local seen = {}
				for _, base in bases do
					for _, structure in base.Structures do
						expect(string.sub(structure.Id, 1, #base.Id + 1)).toBe(base.Id .. "/")
						expect(seen[structure.Id]).toBeNil()
						seen[structure.Id] = true
					end
					for index, slot in base.AntiAirSlots do
						expect(slot.Id).toBe(base.Id .. "/AA" .. index)
						expect(seen[slot.Id]).toBeNil()
						seen[slot.Id] = true
					end
				end
			end
		)

		t.test(
			"TotalMaxHp = 구조물 MaxHp 합, 한 구조물이 합계의 절반 미만(Config 불변식과 같다)",
			function()
				expect(bases[1].TotalMaxHp).toBe(12300)
				expect(bases[2].TotalMaxHp).toBe(18300)
				expect(bases[3].TotalMaxHp).toBe(12800)
				for _, base in bases do
					local sum = 0
					for _, structure in base.Structures do
						sum += structure.MaxHp
						expect(structure.MaxHp * 2).toBeLessThan(base.TotalMaxHp)
					end
					expect(base.TotalMaxHp).toBe(sum)
				end
			end
		)

		t.test(
			"구조물 크기·HP·방공 자리 수는 Config.Map.BaseKinds 템플릿과 같다(부두는 계산값이라 제외)",
			function()
				for _, base in bases do
					local kind = MapCfg.BaseKinds[base.Kind]
					local template = {}
					for _, spec in kind.Structures do
						template[spec.Id] = spec
					end
					for _, structure in base.Structures do
						local name = BaseWorld.localName(base.Id, structure.Id)
						local spec = template[name]
						if spec == nil then
							expect(structure.Kind).toBe("Pier")
							expect(structure.MaxHp).toBe(kind.Pier.Hp)
							continue
						end
						expect(structure.Kind).toBe(spec.Kind)
						expect(structure.Size.w).toBe(spec.W)
						expect(structure.Size.d).toBe(spec.D)
						expect(structure.Size.h).toBe(spec.H)
						expect(structure.MaxHp).toBe(spec.Hp)
					end
					expect(#base.AntiAirSlots).toBe(#kind.AntiAirSlots)
				end
			end
		)

		t.test(
			"구조물 위치 = 기지 중심 + 로컬 오프셋(Yaw 0), 방공 자리 위치 = 중심 + 로컬 오프셋",
			function()
				local ground = bases[1]
				local kind = MapCfg.BaseKinds.Ground
				for index, spec in kind.Structures do
					expect(ground.Structures[index].Center.x).toBeNear(ground.Center.x + spec.X, 1e-9)
					expect(ground.Structures[index].Center.z).toBeNear(ground.Center.z + spec.Z, 1e-9)
				end
				for index, offset in kind.AntiAirSlots do
					expect(ground.AntiAirSlots[index].Center.x).toBeNear(ground.Center.x + offset.X, 1e-9)
					expect(ground.AntiAirSlots[index].Center.z).toBeNear(ground.Center.z + offset.Z, 1e-9)
				end
			end
		)

		t.test(
			"기지끼리는 방공 사거리(+여유)보다 멀리 떨어져 있다 — 한 기지의 포탑이 다른 기지에 닿지 않는다",
			function()
				local margin = AntiAirCfg.Targeting.Range * 2
				for i = 1, #bases do
					for j = i + 1, #bases do
						for _, a in bases[i].AntiAirSlots do
							for _, b in bases[j].AntiAirSlots do
								expect(distance(a.Center.x, a.Center.z, b.Center.x, b.Center.z)).toBeGreaterThan(margin)
							end
						end
					end
				end
			end
		)

		t.test(
			"SummonPads 가 있어 6a 소환 시험과 함께 써도 된다(지상 기지는 지상 패드)",
			function()
				expect(#bases[1].SummonPads).toBeGreaterThanOrEqual(1)
				expect(bases[1].SummonPads[1].Kind).toBe("Ground")
				expect(bases[2].SummonPads[1].Kind).toBe("Air")
			end
		)

		t.test("부를 때마다 새 목록(서로 다른 표)이다", function()
			local again = BaseWorld.defaultBases()
			expect(again).never.toBe(bases)
			expect(again[1].Id).toBe(bases[1].Id)
		end)
	end)

	t.describe("기지 로컬 → 월드 변환(CFrame.Angles(0, yaw, 0) 회전과 같다)", function()
		local CASES = {
			{ yaw = 0, ox = 50, oz = 20, dx = 50, dz = 20 },
			{ yaw = 90, ox = 50, oz = 20, dx = 20, dz = -50 },
			{ yaw = 180, ox = 50, oz = 20, dx = -50, dz = -20 },
			{ yaw = 270, ox = 50, oz = 20, dx = -20, dz = 50 },
		}

		t.test("rotate: yaw 0·90·180·270 (손으로 계산한 값)", function()
			for _, case in CASES do
				local dx, dz = BaseWorld.rotate(math.rad(case.yaw), case.ox, case.oz)
				expect(dx).toBeNear(case.dx, 1e-9)
				expect(dz).toBeNear(case.dz, 1e-9)
			end
		end)

		t.test(
			"base(): 구조물·방공 자리가 기지 Yaw 로 돌아 놓이고 Yaw 가 기지 Yaw 와 같다",
			function()
				for _, case in CASES do
					local base = BaseWorld.base("T", "Ground", 100, -40, case.yaw, {
						{ Id = "A", Kind = "Hq", X = case.ox, Z = case.oz, W = 10, D = 10, H = 4, Hp = 100 },
					}, { { X = case.ox, Z = case.oz } })
					expect(base.Structures[1].Center.x).toBeNear(100 + case.dx, 1e-9)
					expect(base.Structures[1].Center.z).toBeNear(-40 + case.dz, 1e-9)
					expect(base.AntiAirSlots[1].Center.x).toBeNear(100 + case.dx, 1e-9)
					expect(base.AntiAirSlots[1].Center.z).toBeNear(-40 + case.dz, 1e-9)
					expect(base.Structures[1].Yaw).toBe(case.yaw)
					expect(base.AntiAirSlots[1].Yaw).toBe(case.yaw)
					expect(base.Yaw).toBe(case.yaw)
				end
			end
		)

		t.test(
			"base(): 구조물 Id 는 '<BaseId>/<로컬>', 방공 자리는 '<BaseId>/AA<n>', TotalMaxHp 는 합",
			function()
				local base = BaseWorld.base("Z", "Air", 0, 0, 0, {
					{ Id = "A", Kind = "Hq", X = 0, Z = 0, W = 1, D = 1, H = 1, Hp = 30 },
					{ Id = "B", Kind = "Hq", X = 0, Z = 0, W = 1, D = 1, H = 1, Hp = 70 },
				}, { { X = 1, Z = 1 }, { X = 2, Z = 2 } })
				expect(base.Structures[1].Id).toBe("Z/A")
				expect(base.Structures[2].Id).toBe("Z/B")
				expect(base.AntiAirSlots[2].Id).toBe("Z/AA2")
				expect(base.TotalMaxHp).toBe(100)
				expect(#base.SummonPads).toBe(0)
				expect(#base.ShipSpawns).toBe(0)
			end
		)

		t.test("localName: 기지 접두어만 뗀다", function()
			expect(BaseWorld.localName("BaseA", "BaseA/Hq")).toBe("Hq")
			expect(BaseWorld.localName("BaseA", "BaseA/AA1")).toBe("AA1")
			expect(BaseWorld.localName("BaseA", "Other/Hq")).toBe("Other/Hq")
			expect(BaseWorld.localName("Base", "BaseA/Hq")).toBe("BaseA/Hq") -- 접두어는 "Base/" 라서 안 떼진다
		end)

		t.test("totalMaxHp 는 빈 목록이면 0", function()
			expect(BaseWorld.totalMaxHp({})).toBe(0)
		end)
	end)

	t.describe("옵션 변환: projectileOptions", function()
		t.test("bases 를 안 주면 기본 기지를 vehicle.bases 에 채운다", function()
			local out = BaseWorld.projectileOptions({})
			expect(#out.vehicle.bases).toBe(3)
		end)

		t.test(
			"baseOpts.bases 가 있으면 그것을, vehicle.bases 가 있으면 vehicle 쪽이 우선한다",
			function()
				local mine = { BaseWorld.defaultBases()[1] }
				expect(BaseWorld.projectileOptions({ bases = mine }).vehicle.bases).toBe(mine)
				local given = { BaseWorld.defaultBases()[2] }
				expect(BaseWorld.projectileOptions({ bases = mine, vehicle = { bases = given } }).vehicle.bases).toBe(
					given
				)
			end
		)

		t.test("vehicle.plan = false 면 기지를 채우지 않는다", function()
			local out = BaseWorld.projectileOptions({ vehicle = { plan = false } })
			expect(out.vehicle.bases).toBeNil()
			expect(out.vehicle.plan).toBe(false)
		end)

		t.test(
			"6b 옵션(fakes·fakeRelation·diedMode·skipDefaultVehicles·randomSequence)은 그대로 넘기고 입력을 고치지 않는다",
			function()
				local input = {
					fakes = { "MapService" },
					fakeRelation = true,
					diedMode = "manual",
					skipDefaultVehicles = false,
					randomSequence = { 0.5 },
					vehicle = { strictNetworkOwner = false },
					queryable = false,
				}
				local out = BaseWorld.projectileOptions(input)
				expect(out.fakes).toBe(input.fakes)
				expect(out.fakeRelation).toBe(true)
				expect(out.diedMode).toBe("manual")
				expect(out.skipDefaultVehicles).toBe(false)
				expect(out.randomSequence).toBe(input.randomSequence)
				expect(out.vehicle.strictNetworkOwner).toBe(false)
				expect(out.queryable).toBeNil() -- base 전용 옵션은 넘기지 않는다
				expect(input.vehicle.bases).toBeNil() -- 입력은 그대로
			end
		)
	end)

	t.describe("상수 일치", function()
		t.test("리모트 이름은 Names.Remote.BaseStatusChanged, 괴수 진영은 Names.Faction.Monster", function()
			expect(BaseWorld.REMOTE_STATUS).toBe(Names.Remote.BaseStatusChanged)
			expect(BaseWorld.MONSTER_FACTION).toBe(Names.Faction.Monster)
		end)

		t.test("토스트 화면 이름은 계약 §3.10 의 BaseToast", function()
			expect(BaseWorld.GUI_NAME).toBe("BaseToast")
		end)

		t.test("기본 기지의 방공 자리 패드 높이 계산에 쓰는 Assets/Map 패드가 있다", function()
			local Assets = t.load("shared/Assets/Map")
			expect(type(Assets.MapPad_AntiAir.Size[2])).toBe("number")
		end)
	end)
end
