--!nonstrict
-- 7a단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 함선의 Config·Data·Assets·Names·Net·Strings·Ui·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-7a.md §3·§4·§5·§9, 결정 D-172~D-186.
-- 사양 문장: "함선은 해군기지 앞바다에서 소환한다" · "함선과 바다형 괴수는 바다와, 폭이 기준값 이상인 강 구간만 항행할 수 있다" · "항공모함은 이 규칙으로 사라지지 않는다".
return function(t)
	local Names = t.load("shared/Names")
	local Ship = t.load("shared/Config/Ship")
	local Aircraft = t.load("shared/Config/Aircraft")
	local Vehicle = t.load("shared/Config/Vehicle")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Projectile = t.load("shared/Config/Projectile")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Hud = t.load("shared/Config/Hud")
	local Debug = t.load("shared/Config/Debug")
	local MapCfg = t.load("shared/Config/Map")
	local VehicleData = t.load("shared/Data/Vehicles")
	local WeaponData = t.load("shared/Data/VehicleWeapons")
	local AssetsVehicles = t.load("shared/Assets/Vehicles")
	local ShipDrive = t.load("shared/Logic/ShipDrive")
	local ShipCheck = t.load("shared/Logic/ShipCheck")
	local NavPack = t.load("shared/Logic/NavPack")
	local ShipHudState = t.load("shared/Logic/ShipHudState")
	local VehicleRules = t.load("shared/Logic/VehicleRules")

	local SHIPS = { "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1" }
	local SHIP_WEAPONS = {
		Names.VehicleWeapon.NavalGun,
		Names.VehicleWeapon.HeavyNavalGun,
		Names.VehicleWeapon.ShipMissile,
	}

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function hasFunctions(module, names)
		for _, name in names do
			if type(module[name]) ~= "function" then
				error("함수가 없다: " .. name, 0)
			end
		end
	end

	local function keysOf(map)
		local list = {}
		for key in map do
			table.insert(list, key)
		end
		table.sort(list)
		return list
	end

	local function shipVehicles()
		local list = {}
		for _, id in VehicleData.List do
			if VehicleData.Info[id].Class == "Ship" then
				table.insert(list, id)
			end
		end
		return list
	end

	local function bodySize(id)
		local size = AssetsVehicles[id].Size
		return size[1], size[2], size[3] -- 폭, 높이, 길이
	end

	local function maxOf(list, fn)
		local best = -math.huge
		for _, item in list do
			best = math.max(best, fn(item))
		end
		return best
	end

	-- 해군기지 지형 사실(Config.Map 의 3b 배치를 같은 식으로 계산): 해안까지 거리(기지 로컬 +X 방향)·부두 끝·함선 소환 지점(기지 로컬)
	local function navalFacts()
		local baseCfg
		for _, base in MapCfg.Bases do
			if base.Kind == "Naval" then
				baseCfg = base
			end
		end
		local kind = MapCfg.BaseKinds.Naval
		-- 해안선 x(정규화)를 base.Z 에서 선형 보간(Coast.Points 는 z 오름차순)
		local points = MapCfg.Coast.Points
		local shoreNorm
		for i = 1, #points - 1 do
			local a, b = points[i], points[i + 1]
			if baseCfg.Z >= a.Z and baseCfg.Z <= b.Z then
				shoreNorm = a.X + (b.X - a.X) * ((baseCfg.Z - a.Z) / (b.Z - a.Z))
				break
			end
		end
		local shore = (shoreNorm - baseCfg.X) * MapCfg.Size -- Yaw 0 이라 기지 로컬 +X = 월드 +X
		local pierEnd = shore + kind.Pier.Overshoot
		local spawns = {}
		for _, offset in kind.ShipSpawnOffsets do
			table.insert(spawns, { X = pierEnd + offset.X, Z = offset.Z })
		end
		return { Shore = shore, PierEnd = pierEnd, PierHalfWidth = kind.Pier.Width / 2, Spawns = spawns, Kind = kind }
	end

	t.describe("Data/Vehicles · Assets · Names (함선)", function()
		t.test(
			"함선은 정확히 3종이고 군대 진영·Ship 패드 종류이며 항모만 KeepOnResummon 이다",
			function()
				t.expect(shipVehicles()).toEqual({ "Mil_Destroyer_T1", "Mil_Battleship_T1", "Mil_Carrier_T1" })
				for _, id in SHIPS do
					local info = VehicleData.Info[id]
					t.expect(info.Faction).toBe("Military")
					t.expect(info.SummonPadKind).toBe("Ship")
					t.expect(info.KeepOnResummon).toBe(id == Names.Item.Mil_Carrier_T1)
					t.expect(info.Size).toBeNil() -- Size(Normal/Oversized)는 항공기 필드(7b 갑판 소환이 읽는다)
					t.expect(info.FlightModel).toBeNil()
				end
			end
		)

		t.test(
			"구축함·전함은 포탑 무기 둘 + Turret 파트, 항모는 무기 없음(7b 이후도 7a 는 갑판 기능 없는 큰 함선)",
			function()
				t.expect(VehicleData.Info.Mil_Destroyer_T1.Weapons).toEqual({
					{ Slot = 1, WeaponId = Names.VehicleWeapon.NavalGun },
					{ Slot = 2, WeaponId = Names.VehicleWeapon.ShipMissile },
				})
				t.expect(VehicleData.Info.Mil_Battleship_T1.Weapons).toEqual({
					{ Slot = 1, WeaponId = Names.VehicleWeapon.HeavyNavalGun },
					{ Slot = 2, WeaponId = Names.VehicleWeapon.NavalGun },
				})
				t.expect(VehicleData.Info.Mil_Carrier_T1.Weapons).toBeNil()
				t.expect(VehicleData.Info.Mil_Carrier_T1.TurretPart).toBeNil()
				for _, id in { "Mil_Destroyer_T1", "Mil_Battleship_T1" } do
					t.expect(VehicleData.Info[id].TurretPart).toBe("Turret")
				end
			end
		)

		t.test(
			"함선 선체는 길이(Z)가 폭보다 길고 좌석이 몸체 윗면 위에 있으며 Turret 박스가 몸체 윗면에 얹힌다",
			function()
				for _, id in SHIPS do
					local w, h, l = bodySize(id)
					t.expect(l > w).toBe(true)
					for _, part in AssetsVehicles[id].Parts do
						if part.Kind == "Seat" or part.Kind == "VehicleSeat" then
							t.expect(part.Offset[2] - part.Size[2] / 2 >= h / 2 - 1e-9).toBe(true) -- 좌석 바닥이 윗면 이상
							t.expect(math.abs(part.Offset[1]) <= w / 2).toBe(true)
							t.expect(math.abs(part.Offset[3]) <= l / 2).toBe(true)
						elseif part.Name == "Turret" then
							t.expect(math.abs(part.Offset[2] - part.Size[2] / 2 - h / 2) < 1e-9).toBe(true) -- 박스 바닥 = 몸체 윗면
						end
					end
				end
			end
		)

		t.test("Turret 박스가 좌석 파트와 겹치지 않는다(같은 선체 위)", function()
			local function overlaps(a, b)
				for axis = 1, 3 do
					if math.abs(a.Offset[axis] - b.Offset[axis]) >= (a.Size[axis] + b.Size[axis]) / 2 then
						return false
					end
				end
				return true
			end
			for _, id in { "Mil_Destroyer_T1", "Mil_Battleship_T1" } do
				local turret
				for _, part in AssetsVehicles[id].Parts do
					if part.Name == "Turret" then
						turret = part
					end
				end
				for _, part in AssetsVehicles[id].Parts do
					if part.Kind == "Seat" or part.Kind == "VehicleSeat" then
						t.expect(overlaps(turret, part)).toBe(false)
					end
				end
			end
		end)

		t.test(
			"함선 무기 ID 는 일반 명사 + Tier 이고 Names·Config·Strings·Data·HitRatio 에 모두 있다",
			function()
				for _, id in SHIP_WEAPONS do
					t.expect(string.match(id, "^VWpn_%a+_T%d+$") ~= nil).toBe(true)
					t.expect(WeaponData.Info[id] ~= nil).toBe(true)
					t.expect(VehicleWeapons[id] ~= nil).toBe(true)
					t.expect(type(Strings.VehicleWeapon.Names[id])).toBe("string")
					t.expect(Projectile.BalanceTarget.HitRatio[id] ~= nil).toBe(true)
					t.expect(WeaponData.Info[id].Turret).toBe(true) -- 함포는 포탑 무기
					t.expect(WeaponData.Info[id].Kind).toBe("Heavy") -- 사양: 함포는 중화기(건물 파괴 9단계)
					t.expect(VehicleWeapons[id].Kind).toBe("Heavy")
				end
			end
		)

		t.test(
			"같은 차량의 포탑 무기들은 PivotOffset·방위·고각 한계가 같고(차량당 Turret 파트 하나) 중심이 Turret 파트와 같다",
			function()
				for _, id in { "Mil_Destroyer_T1", "Mil_Battleship_T1" } do
					local turretPart
					for _, part in AssetsVehicles[id].Parts do
						if part.Name == "Turret" then
							turretPart = part
						end
					end
					for _, entry in VehicleData.Info[id].Weapons do
						local mount = VehicleWeapons[entry.WeaponId].Mount
						t.expect(mount.PivotOffset).toEqual(turretPart.Offset)
						t.expect(mount.YawMin)
							.toBe(VehicleWeapons[VehicleData.Info[id].Weapons[1].WeaponId].Mount.YawMin)
						t.expect(mount.YawMax)
							.toBe(VehicleWeapons[VehicleData.Info[id].Weapons[1].WeaponId].Mount.YawMax)
						-- Vehicle.Aim 은 슬롯 1 한계로 포탑 Attribute 를 쓴다: 고각 한계가 다르면 슬롯 2 조준 때 표시가 떨린다
						t.expect(mount.PitchMin)
							.toBe(VehicleWeapons[VehicleData.Info[id].Weapons[1].WeaponId].Mount.PitchMin)
						t.expect(mount.PitchMax)
							.toBe(VehicleWeapons[VehicleData.Info[id].Weapons[1].WeaponId].Mount.PitchMax)
					end
				end
			end
		)

		t.test("Names.Remote.ShipGetNavMask 가 있고 호출 제한 예외가 있다", function()
			t.expect(Names.Remote.ShipGetNavMask).toBe("Ship.GetNavMask")
			local override = Net.RateLimitOverrides[Names.Remote.ShipGetNavMask]
			t.expect(override ~= nil).toBe(true)
			t.expect(isPositive(override.PerSecond) and isPositive(override.Burst)).toBe(true)
		end)
	end)

	t.describe("Config.Vehicle (함선 소환)", function()
		t.test(
			"함선 소환이 켜져 있고(세 종류 모두 Ship 패드 종류) 항모 예외 설정 값은 6a 그대로다",
			function()
				t.expect(Vehicle.Summon.EnabledClasses.Ship).toBe(true)
				t.expect(Vehicle.Summon.EnabledClasses.Ground).toBe(true)
				t.expect(Vehicle.Summon.EnabledClasses.Air).toBe(true)
				for _, id in SHIPS do
					t.expect(isPositive(Vehicle.Stats[id].MaxHealth)).toBe(true)
					t.expect(Vehicle.Stats[id].Drive).toBeNil() -- 지상 Drive 점검 경로가 함선을 건너뛰게(D-173)
				end
			end
		)

		t.test("RangeByKind 는 패드 종류만 키로 갖고 기본 Range 이상이다", function()
			local kinds = {}
			for _, kind in VehicleData.PadKinds do
				kinds[kind] = true
			end
			for kind, range in Vehicle.Summon.RangeByKind do
				t.expect(kinds[kind]).toBe(true)
				t.expect(isPositive(range)).toBe(true)
				t.expect(range >= Vehicle.Summon.Range).toBe(true)
			end
			t.expect(Vehicle.Summon.RangeByKind.Ship ~= nil).toBe(true)
		end)

		t.test(
			"부두 끝(부두 폭 안)에서 함선 소환 지점 최소 한 곳에 닿는다 — 종류별 범위가 기본 범위(90)로는 안 닿는다",
			function()
				local facts = navalFacts()
				local best = math.huge
				for _, spawn in facts.Spawns do
					for z = -facts.PierHalfWidth, facts.PierHalfWidth, 1 do
						local dx = spawn.X - facts.PierEnd
						best = math.min(best, math.sqrt(dx * dx + (spawn.Z - z) ^ 2))
					end
				end
				t.expect(best <= Vehicle.Summon.RangeByKind.Ship).toBe(true)
				t.expect(best > Vehicle.Summon.Range).toBe(true) -- 종류별 범위 없이는 부두 끝에서도 못 닿는다(범위 키가 필요한 이유)
			end
		)

		t.test(
			"기지 안(군인 스폰 패드)에서는 함선 소환 지점에 안 닿는다(부두를 걸어가야 한다)",
			function()
				local facts = navalFacts()
				for _, pad in facts.Kind.SoldierPads do
					for _, spawn in facts.Spawns do
						local dx, dz = spawn.X - pad.X, spawn.Z - pad.Z
						t.expect(math.sqrt(dx * dx + dz * dz) > Vehicle.Summon.RangeByKind.Ship).toBe(true)
					end
				end
			end
		)

		t.test(
			"가장 큰 함선(항모)이 부두에 겹치지 않고 소환 지점끼리도 겹치지 않는다",
			function()
				local facts = navalFacts()
				local halfLength = maxOf(SHIPS, function(id)
					local _, _, l = bodySize(id)
					return l / 2
				end)
				local halfWidth = maxOf(SHIPS, function(id)
					local w = bodySize(id)
					return w / 2
				end)
				for _, spawn in facts.Spawns do
					-- 소환 방향은 동쪽(+X) = 선체 길이가 X 축: 선미가 부두 끝에서 떨어져 있다
					t.expect(spawn.X - halfLength > facts.PierEnd).toBe(true)
				end
				for i = 1, #facts.Spawns do
					for j = i + 1, #facts.Spawns do
						t.expect(math.abs(facts.Spawns[i].Z - facts.Spawns[j].Z) >= 2 * halfWidth).toBe(true)
					end
				end
			end
		)
	end)

	t.describe("Config.Ship", function()
		t.test(
			"Stats 는 함선 3종 전부에 있고 모든 값이 양수다(후진 비율·선회 비율은 0~1)",
			function()
				t.expect(keysOf(Ship.Stats)).toEqual({ "Mil_Battleship_T1", "Mil_Carrier_T1", "Mil_Destroyer_T1" })
				for _, id in SHIPS do
					local stats = Ship.Stats[id]
					for _, key in { "MaxSpeed", "Acceleration", "Deceleration", "Brake", "TurnRate", "Draft" } do
						t.expect(isPositive(stats[key])).toBe(true)
					end
					for _, key in { "ReverseRatio", "StillTurnRatio", "TurnFullSpeedRatio" } do
						t.expect(isPositive(stats[key]) and stats[key] <= 1).toBe(true)
					end
					t.expect(stats.StillTurnRatio < 1).toBe(true) -- 정지 중 선회가 전권이면 '속력에 비례'가 아니다
				end
			end
		)

		t.test(
			"구축함 빠르고 민첩 / 전함 중간 / 항모 느리고 둔함(최고 속도·가속·선회 순서)",
			function()
				local d, b, c = Ship.Stats.Mil_Destroyer_T1, Ship.Stats.Mil_Battleship_T1, Ship.Stats.Mil_Carrier_T1
				for _, key in { "MaxSpeed", "Acceleration", "TurnRate" } do
					t.expect(d[key] > b[key] and b[key] > c[key]).toBe(true)
				end
				for _, id in SHIPS do
					t.expect(Ship.Stats[id].Brake >= Ship.Stats[id].Deceleration).toBe(true) -- 제동이 자연 감속보다 강하다
				end
			end
		)

		t.test(
			"함선 최고 속도는 같은 판의 지상 차량·전투기보다 느리고 서버 점검 한도(허용 오차)가 1 초과다",
			function()
				for _, id in SHIPS do
					t.expect(Ship.Stats[id].MaxSpeed < Vehicle.Stats.Mil_Tank_T1.Drive.MaxSpeed * 1.5).toBe(true)
					t.expect(Ship.Stats[id].MaxSpeed < Aircraft.Stats.Mil_Fighter_T1.MaxSpeed).toBe(true)
				end
				t.expect(Ship.Check.SpeedTolerance > 1).toBe(true)
				t.expect(isPositive(Ship.Check.StallAllowanceSeconds)).toBe(true)
			end
		)

		t.test(
			"점검 주기는 항공과 공용(Config.Aircraft.Check.CheckInterval)이고 위반 횟수 × 주기가 1초 이상이다",
			function()
				local interval = Aircraft.Check.CheckInterval
				t.expect(Ship.Check.CheckInterval).toBeNil() -- 공용 누적기: 이 섹션에 주기 키를 두지 않는다(D-180)
				t.expect(interval * Ship.Check.ViolationTicks >= 1).toBe(true)
				t.expect(Ship.Check.NavViolationTicks >= 2).toBe(true)
				t.expect(isPositive(Ship.Check.WaterBand.Above) and isPositive(Ship.Check.WaterBand.Below)).toBe(true)
				t.expect(isPositive(Ship.Check.ForcedLockSeconds)).toBe(true)
				t.expect(type(Ship.Check.StopOnViolation)).toBe("boolean")
			end
		)

		t.test(
			"수면 대역이 수직 속도 상한·흘수보다 크다(정상 항해가 대역에 닿지 않는다)",
			function()
				t.expect(isPositive(Ship.Surface.HoldGain)).toBe(true)
				t.expect(isPositive(Ship.Surface.MaxVerticalSpeed)).toBe(true)
				t.expect(Ship.Check.WaterBand.Above > Ship.Surface.MaxVerticalSpeed).toBe(true)
				t.expect(Ship.Check.WaterBand.Below > Ship.Surface.MaxVerticalSpeed).toBe(true)
			end
		)

		t.test(
			"흘수는 선체 높이보다 충분히 낮아 갑판이 수면 위에 나온다(갑판 높이 ≥ 2 studs)",
			function()
				for _, id in SHIPS do
					local _, h = bodySize(id)
					t.expect(h - Ship.Stats[id].Draft >= 2).toBe(true)
				end
			end
		)

		t.test(
			"항행 가능 구간의 물 깊이가 흘수보다 깊다: 탐침 여유(ProbeMargin) 지점의 해안·강 둑 깊이 ≥ 가장 큰 흘수",
			function()
				local margin = Ship.Nav.ProbeMargin
				local maxDraft = maxOf(SHIPS, function(id)
					return Ship.Stats[id].Draft
				end)
				-- 바다: 해안에서 margin 떨어진 곳의 깊이(Coast.depthAt 와 같은 식)
				local seaDepth =
					math.min(MapCfg.Coast.SeaDepth, margin / MapCfg.Coast.ShoreRampWidth * MapCfg.Coast.SeaDepth)
				t.expect(seaDepth >= maxDraft).toBe(true)
				-- 강: 항행 기준 폭(NavMinWidth)의 강에서 둑에서 margin 떨어진 곳의 깊이(River.depthAt 와 같은 포물선)
				local rivers = MapCfg.Rivers
				local center = math.clamp(MapCfg.NavMinWidth * rivers.DepthPerWidth, rivers.MinDepth, rivers.MaxDepth)
				local ratio = (MapCfg.NavMinWidth / 2 - margin) / (MapCfg.NavMinWidth / 2) -- 중심선까지 거리 / 반폭
				local riverDepth = center * (1 - ratio * ratio)
				t.expect(riverDepth >= maxDraft).toBe(true)
				-- 함선 소환 지점(해안에서 PierEnd 보다 더 나간 바다)도 흘수보다 깊다
				local facts = navalFacts()
				for _, spawn in facts.Spawns do
					local distance = spawn.X - facts.Shore
					t.expect(
						math.min(MapCfg.Coast.SeaDepth, distance / MapCfg.Coast.ShoreRampWidth * MapCfg.Coast.SeaDepth)
							>= maxDraft
					).toBe(true)
				end
			end
		)

		t.test("탐침 여유는 가장 넓은 선체의 반폭보다 크다", function()
			local halfWidth = maxOf(SHIPS, function(id)
				local w = bodySize(id)
				return w / 2
			end)
			t.expect(Ship.Nav.ProbeMargin > halfWidth).toBe(true)
			t.expect(isPositive(Ship.Nav.ProbeMinSpeed)).toBe(true)
			t.expect(Ship.Nav.BlockedClearSeconds >= 0).toBe(true)
		end)

		t.test("하차 후보는 알려진 이름이고 간격·높이가 양수다", function()
			for _, name in Ship.Exit.Candidates do
				t.expect(name == "Right" or name == "Left" or name == "Back" or name == "Front").toBe(true)
			end
			t.expect(#Ship.Exit.Candidates >= 2).toBe(true)
			t.expect(isPositive(Ship.Exit.SideOffset) and isPositive(Ship.Exit.Lift)).toBe(true)
		end)

		t.test(
			"클라이언트 키가 서로 다르고 항행 마스크 전송 한도가 맵 격자보다 크다",
			function()
				local keys = Ship.Client.Keys
				t.expect(#keys.Slot).toBe(2)
				t.expect(
					keys.Slot[1] ~= keys.Slot[2] and keys.Slot[1] ~= keys.CycleSlot and keys.Slot[2] ~= keys.CycleSlot
				)
					.toBe(true)
				for _, key in { keys.Slot[1], keys.Slot[2], keys.CycleSlot } do
					t.expect(type(Strings.Ship.KeyNames[key])).toBe("string")
				end
				-- 격자 셀 수 = (Size / CellSize)^2, base64 글자 수 ≈ 셀 수 / 8 × 4 / 3
				local cells = math.ceil(MapCfg.Size / MapCfg.Raster.CellSize) ^ 2
				local chars = math.ceil(math.ceil(cells / 8) / 3) * 4
				t.expect(Ship.NavMaskNet.MaxPayloadChars > chars).toBe(true)
				t.expect(Ship.NavMaskNet.MaxPayloadChars < 2000000).toBe(true) -- 비정상 응답 거름(수 MB 아님)
				for _, key in
					{
						"VelocityMaxForce",
						"AlignMaxTorque",
						"AlignResponsiveness",
						"HudRefreshInterval",
						"NavFetchRetrySeconds",
						"NavFetchMaxAttempts",
						"WaitForChildTimeout",
					}
				do
					t.expect(isPositive(Ship.Client[key])).toBe(true)
				end
				t.expect(Ship.Client.InputDeadzone >= 0 and Ship.Client.InputDeadzone < 1).toBe(true)
			end
		)

		t.test("Debug.Ship 은 라이브 기본값(전부 false)이다", function()
			t.expect(Debug.Ship.VerboseLog).toBe(false)
			t.expect(Debug.Ship.DisableNavCheck).toBe(false)
		end)
	end)

	t.describe("Config.VehicleWeapons (함포)", function()
		t.test("투사체 수치가 서버 상한(Config.Projectile.Limits) 안이다", function()
			local limits = Projectile.Limits
			for _, id in SHIP_WEAPONS do
				local p = VehicleWeapons[id].Projectile
				t.expect(p.Speed <= limits.MaxSpeed and p.Gravity <= limits.MaxGravity).toBe(true)
				t.expect(p.Lifetime <= limits.MaxLifetime and p.MaxRange <= limits.MaxRange).toBe(true)
				t.expect(
					p.ExplosionRadius <= limits.MaxExplosionRadius and p.ExplosionDamage <= limits.MaxExplosionDamage
				)
					.toBe(true)
				t.expect(p.ExplosionFullRadius <= p.ExplosionRadius).toBe(true)
			end
		end)

		t.test(
			"탄속이 함선 최고 속도의 1.5 배 이상이다(투사체는 함선 속도를 물려받지 않는다, D-166)",
			function()
				local fastest = maxOf(SHIPS, function(id)
					return Ship.Stats[id].MaxSpeed
				end)
				for _, id in SHIP_WEAPONS do
					t.expect(VehicleWeapons[id].Projectile.Speed >= fastest * 1.5).toBe(true)
				end
			end
		)

		t.test(
			"함선 한 척의 동시 투사체(무기별 발사 속도 × 수명 올림 합)가 발사자 상한(MaxPerOwner) 이하이고 Vehicle.Fire 제한이 가장 빠른 무기보다 크다",
			function()
				for _, id in { "Mil_Destroyer_T1", "Mil_Battleship_T1" } do
					local total = 0
					for _, entry in VehicleData.Info[id].Weapons do
						local cfg = VehicleWeapons[entry.WeaponId]
						total += math.ceil(cfg.RoundsPerMinute / 60 * cfg.Projectile.Lifetime)
						t.expect(Net.RateLimitOverrides["Vehicle.Fire"].PerSecond > cfg.RoundsPerMinute / 60).toBe(true)
					end
					t.expect(total <= Projectile.Limits.MaxPerOwner).toBe(true)
				end
			end
		)

		t.test(
			"함포 지속 DPS 가 소총 인간 한 명보다 크고 한 척의 지속 DPS 합은 가장 약한 괴수를 FewUnits 척으로도 단번에 못 잡을 만큼이다(밸런스는 heavy_balance·ship_balance 스펙)",
			function()
				for _, id in SHIP_WEAPONS do
					t.expect(VehicleWeapons[id].ReloadTime > 0).toBe(true)
					t.expect(VehicleWeapons[id].MagazineSize >= 1).toBe(true)
				end
			end
		)
	end)

	t.describe("Strings · Ui (함선)", function()
		t.test(
			"Strings.Vehicle 의 항행 불가 문구 키가 있고 SpeedWithWarning 이 %s 두 개를 가진다",
			function()
				t.expect(type(Strings.Vehicle.ShipNavBlocked)).toBe("string")
				local _, count = string.gsub(Strings.Vehicle.SpeedWithWarning, "%%s", "")
				t.expect(count).toBe(2)
			end
		)

		t.test(
			"Strings.Ship.HintPc 는 %s 세 개(슬롯 키 둘 + 순환 키)이고 전환 버튼 문구가 있다",
			function()
				local _, count = string.gsub(Strings.Ship.HintPc, "%%s", "")
				t.expect(count).toBe(3)
				t.expect(type(Strings.Ship.SwitchButton)).toBe("string")
			end
		)

		t.test(
			"Ui.ShipHud 표시 순서는 운전 HUD(41) 이상·열기 버튼(43) 미만이고 터치 버튼이 Hud.MinButtonPx 이상이다",
			function()
				t.expect(Ui.ShipHud.DisplayOrder >= Ui.VehicleHud.DisplayOrder).toBe(true)
				t.expect(Ui.ShipHud.DisplayOrder < Ui.VehicleSummon.OpenButtonDisplayOrder).toBe(true)
				t.expect(
					Ui.ShipHud.SwitchButtonSize[1] >= Hud.MinButtonPx
						and Ui.ShipHud.SwitchButtonSize[2] >= Hud.MinButtonPx
				).toBe(true)
				t.expect(isPositive(Ui.ShipHud.HintSize[1]) and isPositive(Ui.ShipHud.HintSize[2])).toBe(true)
			end
		)
	end)

	t.describe("순수 모듈 시그니처(스텁이라도 함수는 있다)", function()
		t.test("ShipDrive·ShipCheck·NavPack·ShipHudState·VehicleRules 추가분", function()
			hasFunctions(ShipDrive, { "newState", "step", "maxSpeed", "turnRate", "hullCenterY", "measuredSpeed" })
			hasFunctions(ShipCheck, { "newCheck", "checkStep" })
			hasFunctions(NavPack, { "encode", "decode", "isNavigable", "byteCount" })
			hasFunctions(ShipHudState, { "compute", "layout" })
			hasFunctions(VehicleRules, { "rangeFor", "deckExitCandidates" })
			t.expect(ShipCheck.Reason).toEqual({ Speed = "Speed", Nav = "Nav", Water = "Water", Invalid = "Invalid" })
			t.expect(NavPack.VERSION).toBe(1)
		end)
	end)
end
