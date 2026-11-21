--!nonstrict
-- 탄도 규칙표(D-397, Config.Ballistics + Logic/BallisticRules) 시험. 사용자 규칙(2026-11-21 C 요청 1단계):
--   직선(중력 낙하 없음) = 총탄·기관포·전차포·보병 로켓 / 포물선 = 미사일(유도·좌표 사격 포함)·좌표 사격(자주포·함포 포함) / 규칙에 없는 탄(무유도 로켓·폭탄·방공포탄)은 현행 유지.
-- 구조 시험: 모든 무기(장비 확장 ID `<기본 ID>_<그룹>_<단계>` 포함)가 군을 가지고, 군의 규칙대로 중력이 설정돼 있다. 새 무기를 데이터 한 줄로 더하면 표·시험이 따라간다.
-- 변이 시험: 분류 뒤집기·직선 규칙 삭제·포물선 중력 검사 삭제 등을 일부러 넣은 사본을 아래 점검 묶음이 잡는다.
local BallisticsData = require("../../support/BallisticsData")
local Mutate = require("../../support/Mutate")

return function(t)
	local expect = t.expect
	local Projectile = t.load("shared/Logic/Projectile")
	local Rules = t.load("shared/Logic/BallisticRules")
	local data = BallisticsData.new(t)
	local cfg = data.Config.Ballistics

	-- 사용자 규칙을 그대로 적은 표(군 → 규칙). 설정(Config.Ballistics)이 이것과 다르면 사용자 규칙이 바뀐 것이다.
	local FAMILY_RULE = {
		Bullet = "Straight",
		AutoCannon = "Straight",
		TankGun = "Straight",
		InfantryRocket = "Straight",
		Missile = "Arc",
		Artillery = "Arc",
		NavalGun = "Arc",
		Rocket = "Unruled",
		Bomb = "Unruled",
		AntiAirGun = "Unruled",
	}
	-- 무기 → 군(게임에 있는 모든 기본 무기)
	local WEAPON_FAMILY = {
		VWpn_MachineGun_T1 = "Bullet",
		VWpn_MountPistol_T1 = "Bullet",
		VWpn_MountSmg_T1 = "Bullet",
		VWpn_MountShotgun_T1 = "Bullet",
		VWpn_MountRifle_T1 = "Bullet",
		Wpn_Pistol_T1 = "Bullet",
		Wpn_Smg_T1 = "Bullet",
		Wpn_Shotgun_T1 = "Bullet",
		Wpn_Rifle_T1 = "Bullet",
		Wpn_Rocket_T1 = "InfantryRocket", -- D-399
		VWpn_AutoCannon_T1 = "AutoCannon",
		VWpn_ChainGun_T1 = "AutoCannon",
		VWpn_TankCannon_T1 = "TankGun",
		VWpn_Missile_T1 = "Missile",
		VWpn_AirMissile_T1 = "Missile",
		VWpn_AirToAir_T1 = "Missile", -- D-400
		VWpn_SurfaceToAir_T1 = "Missile", -- D-401
		VWpn_ShipMissile_T1 = "Missile",
		VWpn_Artillery_T1 = "Artillery",
		VWpn_NavalGun_T1 = "NavalGun",
		VWpn_HeavyNavalGun_T1 = "NavalGun",
		VWpn_RocketPod_T1 = "Rocket",
		VWpn_Bomb_T1 = "Bomb",
		AntiAir_Shell_T1 = "AntiAirGun",
	}
	-- '규칙에 없음 — 현행 유지' 탄의 D-397 이전 중력(바꾸지 않았다)
	local UNRULED_GRAVITY = { VWpn_RocketPod_T1 = 12, VWpn_Bomb_T1 = 100, AntiAir_Shell_T1 = 40 }

	local function byId(rows)
		local map = {}
		for _, row in rows do
			map[row.Id] = row
		end
		return map
	end

	-- 장비 확장 ID 의 기본 무기 ID: 차량 무기는 `<기본>_<그룹>_<단계>`, 휴대 총기(Eq_Rifle_NN)는 장비 표(EquipmentRoster)의 Base
	local rosterBase = {}
	for _, entry in data.Roster do
		rosterBase[entry.Id] = entry.Base
	end
	local function baseOf(id)
		return rosterBase[id] or string.match(id, "^(.+)_[^_]+_%d+$")
	end

	t.describe("규칙 함수(Logic/BallisticRules)", function()
		t.test("ruleOf: 군의 규칙을 돌려주고, 군이 없거나 모르는 군이면 nil", function()
			expect(Rules.ruleOf(cfg, { Family = "TankGun" })).toBe("Straight")
			expect(Rules.ruleOf(cfg, { Family = "Missile" })).toBe("Arc")
			expect(Rules.ruleOf(cfg, { Family = "Bomb" })).toBe("Unruled")
			expect(Rules.ruleOf(cfg, { Family = "NoSuchFamily" })).toBeNil()
			expect(Rules.ruleOf(cfg, {})).toBeNil()
			expect(Rules.ruleOf(cfg, nil)).toBeNil()
			expect(Rules.ruleOf(nil, { Family = "TankGun" })).toBeNil()
		end)

		t.test(
			"shotGravity: 직선은 설정 중력과 상관없이 0, 포물선·규칙 없음은 설정 값, 비정상 값은 0",
			function()
				expect(Rules.shotGravity("Straight", 50)).toBe(0)
				expect(Rules.shotGravity("Straight", 0)).toBe(0)
				expect(Rules.shotGravity("Arc", 8)).toBe(8)
				expect(Rules.shotGravity("Unruled", 12)).toBe(12)
				expect(Rules.shotGravity(nil, 12)).toBe(12)
				expect(Rules.shotGravity("Arc", -1)).toBe(0)
				expect(Rules.shotGravity("Arc", 0 / 0)).toBe(0)
				expect(Rules.shotGravity("Arc", math.huge)).toBe(0)
			end
		)

		t.test(
			"checkGravity: 직선 = 정확히 0, 포물선 = MinArcGravity 이상, 규칙 없음 = 0 이상, 규칙이 nil 이면 실패",
			function()
				local minimum = cfg.MinArcGravity
				expect((Rules.checkGravity(cfg, "Straight", 0))).toBe(true)
				expect((Rules.checkGravity(cfg, "Straight", 0.001))).toBe(false)
				expect((Rules.checkGravity(cfg, "Arc", minimum))).toBe(true)
				expect((Rules.checkGravity(cfg, "Arc", minimum - 0.001))).toBe(false)
				expect((Rules.checkGravity(cfg, "Arc", 0))).toBe(false)
				expect((Rules.checkGravity(cfg, "Unruled", 0))).toBe(true)
				expect((Rules.checkGravity(cfg, "Unruled", 100))).toBe(true)
				expect((Rules.checkGravity(cfg, "Unruled", -1))).toBe(false)
				expect((Rules.checkGravity(cfg, nil, 0))).toBe(false)
				expect((Rules.checkGravity(cfg, "Weird", 0))).toBe(false)
				expect((Rules.checkGravity(cfg, "Straight", 0 / 0))).toBe(false)
			end
		)
	end)

	t.describe("규칙표 설정(Config.Ballistics)", function()
		t.test(
			"군 → 규칙이 사용자 규칙과 같다(직선: 총탄·기관포·전차포·보병 로켓 / 포물선: 미사일·자주포·함포)",
			function()
				local seen = 0
				for family, entry in cfg.Families do
					seen += 1
					expect(entry.Rule).toBe(FAMILY_RULE[family])
					expect(type(entry.Label)).toBe("string")
					expect(cfg.RuleLabels[entry.Rule] ~= nil).toBe(true)
				end
				local expected = 0
				for _ in FAMILY_RULE do
					expected += 1
				end
				expect(seen).toBe(expected)
			end
		)

		t.test(
			"보병 로켓 군은 직선이고 군인 로켓 발사기(D-399)가 이 군이다: 투사체로 쏘고 중력 0",
			function()
				expect(cfg.Families.InfantryRocket.Rule).toBe("Straight")
				local row = byId(data.BaseRows())["Wpn_Rocket_T1"]
				expect(row ~= nil).toBe(true)
				expect(row.Family).toBe("InfantryRocket")
				expect(row.Rule).toBe("Straight")
				expect(row.Source).toBe("Infantry")
				expect(row.Delivery).toBe("Projectile") -- 즉시 명중이 아니라 투사체
				expect(row.Gravity).toBe(0)
				expect(row.Effective).toBe(0)
				expect(row.GravityField).toBe("Config.Weapons.Wpn_Rocket_T1.Projectile.Gravity")
				expect(table.find(Rules.emptyFamilies(data.BaseEnv, data.BaseRows()), "InfantryRocket")).toBeNil()
			end
		)

		t.test(
			"휴대 무기에 Projectile 설정이 없으면 즉시 명중(낙하 없음), 있으면 투사체로 열거된다",
			function()
				local rows = byId(data.BaseRows())
				for _, id in { "Wpn_Pistol_T1", "Wpn_Smg_T1", "Wpn_Shotgun_T1", "Wpn_Rifle_T1" } do
					expect(rows[id].Delivery).toBe("Hitscan")
				end
				expect(rows.Wpn_Rocket_T1.Delivery).toBe("Projectile")
				-- 설정 중력이 남아 있어도 직선 군의 발사 중력은 0
				local base = data.BaseEnv
				local config = table.clone(base.InfantryConfig)
				local rocket = table.clone(config.Wpn_Rocket_T1)
				rocket.Projectile = table.clone(rocket.Projectile)
				rocket.Projectile.Gravity = 30
				config.Wpn_Rocket_T1 = rocket
				local env = table.clone(base)
				env.InfantryConfig = config
				local row = byId(Rules.rows(env)).Wpn_Rocket_T1
				expect(row.Gravity).toBe(30)
				expect(row.Effective).toBe(0)
				expect((Rules.checkGravity(cfg, row.Rule, row.Gravity))).toBe(false) -- 설정 검사는 잡는다
			end
		)
	end)

	t.describe("모든 발사체 열거 — 군·규칙·중력 구조", function()
		t.test(
			"기본 무기 목록 = 사용자가 아는 24개이고 각자 기대한 군이다(하드코딩 목록이 아니라 데이터에서 열거)",
			function()
				local rows = byId(data.BaseRows())
				local count = 0
				for id, row in rows do
					count += 1
					expect(row.Family).toBe(WEAPON_FAMILY[id])
				end
				for id in WEAPON_FAMILY do
					expect(rows[id] ~= nil).toBe(true)
				end
				expect(count).toBe(24)
			end
		)

		t.test(
			"장비 확장 무기 ID(<기본>_<그룹>_<단계>)까지 전부 군을 가지고 기본 무기와 같은 군·규칙이다",
			function()
				local all = data.AllRows()
				local baseRows = byId(data.BaseRows())
				expect(#all).toBeGreaterThan(#data.BaseRows())
				local extended, straight, arc = 0, 0, 0
				for _, row in all do
					expect(row.Family ~= nil).toBe(true)
					expect(row.Rule ~= nil).toBe(true)
					local base = baseOf(row.Id)
					if baseRows[row.Id] == nil then
						extended += 1
						expect(base ~= nil and baseRows[base] ~= nil).toBe(true)
						expect(row.Family).toBe(baseRows[base].Family)
						expect(row.Rule).toBe(baseRows[base].Rule)
						if row.Rule == "Straight" then
							straight += 1
						elseif row.Rule == "Arc" then
							arc += 1
						end
					end
				end
				expect(extended).toBeGreaterThan(0)
				expect(straight).toBeGreaterThan(0)
				expect(arc).toBeGreaterThan(0)
			end
		)

		t.test(
			"Config.VehicleWeapons 의 모든 무기가 군을 가진 Info 와 짝이다(빠진 무기가 없다)",
			function()
				local rows = byId(data.AllRows())
				for id in data.Config.VehicleWeapons do
					expect(rows[id] ~= nil).toBe(true)
					expect(rows[id].Family ~= nil).toBe(true)
				end
			end
		)

		t.test(
			"모든 무기(확장 ID 포함)의 설정 중력이 군의 규칙대로다: 직선 = 0, 포물선 = MinArcGravity 이상, 규칙 없음 = 현행",
			function()
				for _, row in data.AllRows() do
					local ok, reason = Rules.checkGravity(cfg, row.Rule, row.Gravity)
					if not ok then
						error(row.Id .. ": " .. tostring(reason), 0)
					end
					expect(row.Effective).toBe(if row.Rule == "Straight" then 0 else row.Gravity)
				end
			end
		)

		t.test(
			"직선 군(총탄·기관포·전차포): 낙하 없음 — 설정 중력도 실제 발사 중력도 0",
			function()
				local seen = 0
				for _, row in data.AllRows() do
					if row.Rule == "Straight" then
						seen += 1
						expect(row.Gravity).toBe(0)
						expect(row.Effective).toBe(0)
					end
				end
				expect(seen).toBeGreaterThan(10)
				local rows = byId(data.BaseRows())
				expect(rows.VWpn_TankCannon_T1.Gravity).toBe(0) -- 전에는 50
				expect(rows.VWpn_AutoCannon_T1.Gravity).toBe(0)
				expect(rows.VWpn_MachineGun_T1.Gravity).toBe(0)
			end
		)

		t.test(
			"포물선 군(미사일·자주포·함포): 중력이 있다 — 공대공 미사일은 0 에서 올렸다",
			function()
				local rows = byId(data.BaseRows())
				for _, id in
					{
						"VWpn_Missile_T1",
						"VWpn_AirMissile_T1",
						"VWpn_ShipMissile_T1",
						"VWpn_Artillery_T1",
						"VWpn_NavalGun_T1",
						"VWpn_HeavyNavalGun_T1",
					}
				do
					expect(rows[id].Rule).toBe("Arc")
					expect(rows[id].Effective).toBeGreaterThan(cfg.MinArcGravity - 1e-9)
				end
				expect(rows.VWpn_AirMissile_T1.Gravity).toBe(8)
			end
		)

		t.test(
			"규칙에 없는 탄(무유도 로켓·폭탄·방공포탄)은 D-397 이 바꾸지 않았다(현행 유지)",
			function()
				local rows = byId(data.BaseRows())
				for id, gravity in UNRULED_GRAVITY do
					expect(rows[id].Rule).toBe("Unruled")
					expect(rows[id].Gravity).toBe(gravity)
					expect(rows[id].Effective).toBe(gravity)
				end
			end
		)

		t.test(
			"포물선 무기는 사거리 끝에서도 낮은 호가 존재한다(닿지 못해 45° 대체 고각이 되지 않는다)",
			function()
				for _, row in data.AllRows() do
					if row.Rule == "Arc" and row.Source == "Vehicle" then
						local wcfg = data.Config.VehicleWeapons[row.Id]
						local range = if wcfg.Targeting ~= nil then wcfg.Targeting.Range else row.Range
						local _, reachable = Projectile.launchDirection(
							row.Speed,
							row.Effective,
							{ x = 0, y = 0, z = 0 },
							{ x = range, y = 0, z = 0 }
						)
						if not reachable then
							error(row.Id .. ": 사거리 " .. range .. " 에 낮은 호가 닿지 않는다", 0)
						end
					end
				end
			end
		)

		t.test("고정 무장·포탑·투하·즉시 명중이 맞게 분류된다(방향 결정 열)", function()
			local rows = byId(data.BaseRows())
			expect(rows.VWpn_TankCannon_T1.Aim).toBe("Turret")
			expect(rows.VWpn_AutoCannon_T1.Aim).toBe("FixedCone")
			expect(rows.VWpn_Bomb_T1.Aim).toBe("Drop")
			expect(rows.Wpn_Rifle_T1.Aim).toBe("Hitscan")
			expect(rows.AntiAir_Shell_T1.Aim).toBe("Auto")
			expect(rows.VWpn_TankCannon_T1.PitchMin).toBe(-8)
			expect(rows.VWpn_TankCannon_T1.PitchMax).toBe(35)
			expect(rows.VWpn_AutoCannon_T1.PitchMin).toBe(-6)
			expect(rows.VWpn_AutoCannon_T1.PitchMax).toBe(6)
		end)
	end)

	t.describe("새 무기를 데이터 한 줄로 더하면 표·시험이 따라간다", function()
		-- 기본 환경 사본에 시험용 차량 무기 한 줄(Data/VehicleWeapons.Info + Config.VehicleWeapons)을 더한다
		local function withVehicleProbe(family, gravity)
			local base = data.BaseEnv
			local vehicle = table.clone(base.Vehicle)
			vehicle.List = table.clone(base.Vehicle.List)
			table.insert(vehicle.List, "VWpn_Probe_T1")
			vehicle.Info = table.clone(base.Vehicle.Info)
			vehicle.Info.VWpn_Probe_T1 =
				{ Class = "RocketLauncher", Family = family, Kind = "Explosion", Turret = true, Ammo = "Rocket" }
			local wconfig = table.clone(base.VehicleConfig)
			local probe = table.clone(base.VehicleConfig.VWpn_TankCannon_T1)
			probe.Projectile = table.clone(probe.Projectile)
			probe.Projectile.Gravity = gravity
			wconfig.VWpn_Probe_T1 = probe
			local env = table.clone(base)
			env.Vehicle, env.VehicleConfig = vehicle, wconfig
			return env
		end

		t.test(
			"보병 로켓 군의 새 차량 무기 한 줄 → 표에 한 줄이 늘고 직선 규칙이 적용된다(중력 0 이어야 통과)",
			function()
				local env = withVehicleProbe("InfantryRocket", 0)
				local rows = byId(Rules.rows(env))
				expect(rows.VWpn_Probe_T1.Rule).toBe("Straight")
				expect(rows.VWpn_Probe_T1.Effective).toBe(0)
				expect((Rules.checkGravity(cfg, rows.VWpn_Probe_T1.Rule, rows.VWpn_Probe_T1.Gravity))).toBe(true)
				expect(table.find(Rules.emptyFamilies(env, Rules.rows(env)), "InfantryRocket")).toBeNil()
				local markdown = data.Markdown(env)
				expect(string.find(markdown, "`VWpn_Probe_T1`", 1, true) ~= nil).toBe(true)
				expect(string.find(markdown, "무기가 아직 없는 군: `InfantryRocket`", 1, true)).toBeNil()
				expect(#Rules.rows(env)).toBe(#data.BaseRows() + 1)
			end
		)

		t.test(
			"직선 군인데 중력을 준 새 무기는 설정 검사가 잡고, 발사 중력은 그래도 0 이다",
			function()
				local rows = byId(Rules.rows(withVehicleProbe("TankGun", 25)))
				expect((Rules.checkGravity(cfg, rows.VWpn_Probe_T1.Rule, rows.VWpn_Probe_T1.Gravity))).toBe(false)
				expect(rows.VWpn_Probe_T1.Effective).toBe(0)
			end
		)

		t.test(
			"포물선 군인데 중력이 없는 새 무기·군을 정하지 않은 새 무기는 설정 검사가 잡는다",
			function()
				local arc = byId(Rules.rows(withVehicleProbe("Missile", 0))).VWpn_Probe_T1
				expect((Rules.checkGravity(cfg, arc.Rule, arc.Gravity))).toBe(false)
				local none = byId(Rules.rows(withVehicleProbe(nil, 5))).VWpn_Probe_T1
				expect(none.Rule).toBeNil()
				expect((Rules.checkGravity(cfg, none.Rule, none.Gravity))).toBe(false)
			end
		)

		t.test("휴대 무기(Data/Weapons.Info) 한 줄도 같은 규칙으로 표에 들어온다", function()
			local base = data.BaseEnv
			local infantry = table.clone(base.Infantry)
			infantry.List = table.clone(base.Infantry.List)
			table.insert(infantry.List, "Wpn_Probe_T1")
			infantry.Info = table.clone(base.Infantry.Info)
			infantry.Info.Wpn_Probe_T1 = { Class = "Launcher", Family = "InfantryRocket" }
			local env = table.clone(base)
			env.Infantry = infantry
			local row = byId(Rules.rows(env)).Wpn_Probe_T1
			expect(row.Rule).toBe("Straight")
			expect(row.Source).toBe("Infantry")
			expect(string.find(data.Markdown(env), "`Wpn_Probe_T1`", 1, true) ~= nil).toBe(true)
		end)
	end)

	----------------------------------------------------------------------
	-- 변이 시험: 점검 묶음이 핵심 줄을 망가뜨린 사본을 잡는다
	----------------------------------------------------------------------
	local PATH = "src/shared/Logic/BallisticRules.luau"

	-- 실패한 점검 이름 목록(빈 목록 = 통과)
	local function battery(module)
		local failures = {}
		local function check(name, condition)
			if not condition then
				table.insert(failures, name)
			end
		end
		local ok, err = pcall(function()
			check("직선 중력 0", module.shotGravity("Straight", 50) == 0)
			check("포물선 중력 유지", module.shotGravity("Arc", 8) == 8)
			check("전차포 = 직선", module.ruleOf(cfg, { Family = "TankGun" }) == "Straight")
			check("미사일 = 포물선", module.ruleOf(cfg, { Family = "Missile" }) == "Arc")
			check("직선인데 중력이 있으면 실패", (module.checkGravity(cfg, "Straight", 5)) == false)
			check("포물선인데 중력이 작으면 실패", (module.checkGravity(cfg, "Arc", 0.5)) == false)
			check("군이 없으면 실패", (module.checkGravity(cfg, nil, 0)) == false)
			local rows = byId(module.rows(data.BaseEnv))
			for id, family in WEAPON_FAMILY do
				check("열거: " .. id, rows[id] ~= nil and rows[id].Family == family)
			end
			check("열거: 거치 총기", rows.VWpn_MountRifle_T1 ~= nil)
			check("열거: 방공포", rows.AntiAir_Shell_T1 ~= nil and rows.AntiAir_Shell_T1.Gravity == 40)
		end)
		if not ok then
			table.insert(failures, "오류: " .. string.sub(tostring(err), 1, 80))
		end
		return failures
	end

	t.describe("변이 시험(BallisticRules)", function()
		t.test("원본은 모든 점검을 통과한다", function()
			expect(battery(Rules)).toEqual({})
		end)

		for _, case in
			{
				{
					"직선 규칙 삭제(직선 무기가 설정 중력을 그대로 쓴다)",
					"if rule == BallisticRules.Rule.Straight then\n\t\treturn 0",
					"if false then\n\t\treturn 0",
				},
				{
					"분류 뒤집기(직선 ↔ 포물선)",
					"\treturn entry.Rule\nend",
					'\treturn if entry.Rule == "Straight" then "Arc" elseif entry.Rule == "Arc" then "Straight" else entry.Rule\nend',
				},
				{
					"직선 중력 검사 삭제",
					"if gravity ~= 0 then",
					"if false then",
				},
				{
					"포물선 최소 중력 검사 삭제",
					"if gravity < minimum then",
					"if false then",
				},
				{
					"군 없는 무기를 통과시킴",
					'return false, "탄도 규칙이 없다(군이 정해지지 않았거나 모르는 군이다)"',
					"return true, nil",
				},
				{
					"거치 총기 열거 누락",
					'for _, listName in { "List", "MountList" } do',
					'for _, listName in { "List" } do',
				},
				{
					"방공포 등 그 밖의 투사체 열거 누락",
					"for id in env.Cfg.Others or {} do",
					"for id in {} do",
				},
			}
		do
			t.test("변이를 잡는다: " .. case[1], function()
				local module = Mutate.load(PATH, case[2], case[3])
				expect(#battery(module)).toBeGreaterThan(0)
			end)
		end
	end)
end
